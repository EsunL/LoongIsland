import AppKit
import Combine
import SwiftUI

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
final class IslandPanel: NSPanel {
    private let state: IslandState
    private var cancellables = Set<AnyCancellable>()
    private var localKeyMonitor: Any?
    private var globalClickMonitor: Any?
    private var trackingArea: NSTrackingArea?
    private var lastTrackingBounds: CGRect = .zero
    private var pendingShrinkWorkItem: DispatchWorkItem?

    init<Content: View>(state: IslandState, rootView: Content) {
        self.state = state

        let initialFrame = Self.targetFrame(
            for: state.expansion,
            notch: state.notchMetrics,
            hasTransientHUD: state.transientHUD != nil,
            idleIndicator: state.idleIndicator
        )
        super.init(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        titleVisibility = .hidden
        titlebarAppearsTransparent = true

        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.frame = CGRect(origin: .zero, size: initialFrame.size)
        hostingView.autoresizingMask = [.width, .height]
        contentView = hostingView

        installTrackingArea()
        bindState()
        installEventMonitors()
        setFrame(initialFrame, display: true)
    }

    deinit {
        pendingShrinkWorkItem?.cancel()
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
        }
    }

    override var canBecomeKey: Bool {
        state.expansion == .expanded
    }

    override var canBecomeMain: Bool {
        false
    }

    func tearDown() {
        pendingShrinkWorkItem?.cancel()
        pendingShrinkWorkItem = nil
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
        cancellables.removeAll()
        orderOut(nil)
    }

    private func bindState() {
        Publishers.CombineLatest4(
            state.$expansion,
            state.$notchMetrics,
            state.$transientHUD.map { $0 != nil }.removeDuplicates(),
            state.$idleIndicator
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] expansion, notch, hasHUD, idleIndicator in
            self?.updatePanelFrame(
                for: expansion,
                notch: notch,
                hasTransientHUD: hasHUD,
                idleIndicator: idleIndicator,
                animated: true
            )
        }
        .store(in: &cancellables)

        state.$isVisible
            .receive(on: RunLoop.main)
            .sink { [weak self] visible in
                guard let self else { return }
                if visible {
                    self.updatePanelFrame(
                        for: self.state.expansion,
                        notch: self.state.notchMetrics,
                        hasTransientHUD: self.state.transientHUD != nil,
                        idleIndicator: self.state.idleIndicator,
                        animated: false
                    )
                    self.orderFrontRegardless()
                } else {
                    self.orderOut(nil)
                }
            }
            .store(in: &cancellables)
    }

    private func installEventMonitors() {
        // Collapse when pressing Escape while expanded.
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 && self.state.expansion == .expanded {
                self.state.collapse()
                return nil
            }
            return event
        }

        // Collapse when clicking outside the expanded panel.
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                guard self.state.expansion == .expanded else { return }
                let mouseLocation = NSEvent.mouseLocation
                if self.frame.contains(mouseLocation) { return }
                // Ignore clicks hitting any popup/menu window owned by this app.
                let hitAppWindow = NSApp.windows.contains { win in
                    win.isVisible && win !== self && win.frame.contains(mouseLocation)
                }
                if !hitAppWindow {
                    self.state.collapse()
                }
            }
        }
    }

    private func installTrackingArea() {
        guard let contentView else { return }
        let bounds = contentView.bounds
        guard bounds != lastTrackingBounds || trackingArea == nil else { return }
        if let existing = trackingArea {
            contentView.removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        contentView.addTrackingArea(area)
        trackingArea = area
        lastTrackingBounds = bounds
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        state.setHover(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        // Guard against spurious exit events fired during instant NSPanel canvas snaps.
        let mouseLocation = NSEvent.mouseLocation
        if frame.insetBy(dx: 2, dy: 2).contains(mouseLocation) {
            return
        }
        state.setHover(false)
    }

    func updatePanelFrame(
        for expansion: IslandExpansionState,
        notch: NotchMetrics,
        hasTransientHUD: Bool,
        idleIndicator: IdleIndicatorStyle,
        animated: Bool
    ) {
        pendingShrinkWorkItem?.cancel()
        pendingShrinkWorkItem = nil

        let target = Self.targetFrame(
            for: expansion,
            notch: notch,
            hasTransientHUD: hasTransientHUD,
            idleIndicator: idleIndicator
        )
        guard frame != target else { return }

        if !animated {
            setFrame(target, display: false)
            installTrackingArea()
            return
        }

        let isGrowing = target.width > frame.width || target.height > frame.height
        if isGrowing {
            // Snap transparent canvas immediately on frame 0 so SwiftUI springs cleanly
            // from the locked top-center anchor with zero double-animation jump.
            setFrame(target, display: false)
            installTrackingArea()
        } else {
            // Defer shrinking until SwiftUI's spring settles so nothing clips mid-flight.
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingShrinkWorkItem = nil
                if self.frame != target {
                    self.setFrame(target, display: false)
                    self.installTrackingArea()
                }
            }
            pendingShrinkWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.36, execute: work)
        }
    }

    /// Computes a tight screen-space rect anchored flush to the top center of the screen
    /// with even-integer width so midX never shifts by 0.5pt (1px jump on Retina).
    static func targetFrame(
        for expansion: IslandExpansionState,
        notch: NotchMetrics,
        hasTransientHUD: Bool = false,
        idleIndicator: IdleIndicatorStyle = .field
    ) -> CGRect {
        let screen = notch.screenFrame
        let size = panelSize(
            for: expansion,
            notch: notch,
            hasTransientHUD: hasTransientHUD,
            idleIndicator: idleIndicator
        )
        let evenWidth = (size.width / 2.0).rounded() * 2.0
        let roundedHeight = size.height.rounded()
        let originX = (screen.midX - (evenWidth / 2.0)).rounded()

        let topMargin: CGFloat = notch.hasNotch ? 0 : 8
        let originY = (screen.maxY - topMargin - roundedHeight).rounded()

        return CGRect(
            x: originX,
            y: originY,
            width: evenWidth,
            height: roundedHeight
        )
    }

    static func panelSize(
        for expansion: IslandExpansionState,
        notch: NotchMetrics,
        hasTransientHUD: Bool = false,
        idleIndicator: IdleIndicatorStyle = .field
    ) -> CGSize {
        // Generous horizontal buffer for symmetrical concave top ears + soft shadow.
        let earPadding: CGFloat = notch.hasNotch ? 44 : 28
        let bottomShadow: CGFloat = 14

        switch expansion {
        case .collapsed:
            if hasTransientHUD {
                let baseW = notch.hasNotch ? max(notch.notchWidth + 168, 344) : 292
                let baseH = notch.hasNotch ? max(notch.notchHeight + 22, 56) : 44
                return CGSize(width: baseW + earPadding, height: baseH + bottomShadow)
            }
            switch idleIndicator {
            case .field:
                let baseW = notch.hasNotch ? max(notch.notchWidth + 88, 260) : 200
                let baseH = notch.hasNotch ? max(notch.notchHeight, 34) : 34
                return CGSize(width: baseW + earPadding, height: baseH + bottomShadow)
            case .off:
                let baseW = notch.hasNotch ? max(notch.notchWidth + 92, 272) : 210
                let baseH = notch.hasNotch ? max(notch.notchHeight, 34) : 32
                return CGSize(width: baseW + earPadding, height: baseH + bottomShadow)
            }

        case .hover:
            let baseW = notch.hasNotch ? max(notch.notchWidth + 168, 356) : 316
            let baseH = notch.hasNotch ? max(notch.notchHeight + 24, 58) : 52
            return CGSize(width: baseW + earPadding, height: baseH + bottomShadow)

        case .expanded:
            let baseW: CGFloat = 416
            let baseH: CGFloat = notch.hasNotch ? max(316, notch.notchHeight + 280) : 312
            return CGSize(width: baseW + earPadding, height: baseH + bottomShadow)
        }
    }
}
