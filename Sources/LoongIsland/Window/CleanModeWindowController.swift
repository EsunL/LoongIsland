import AppKit
import Combine
import SwiftUI

@MainActor
final class CleanModeState: ObservableObject {
    @Published var escCount: Int = 0
    @Published var showUnlockHint: Bool = false
    let requiredEscCount: Int = 3
}

private struct CleanModeOverlayView: View {
    @ObservedObject var overlayState: CleanModeState
    let isPrimary: Bool
    let onUnlock: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if isPrimary {
                VStack(spacing: 14) {
                    if overlayState.escCount > 0 {
                        ZStack {
                            Circle()
                                .stroke(Color.white.opacity(0.14), lineWidth: 2.5)
                                .frame(width: 56, height: 56)

                            Circle()
                                .trim(
                                    from: 0,
                                    to: CGFloat(overlayState.escCount) / CGFloat(overlayState.requiredEscCount)
                                )
                                .stroke(
                                    Color(red: 0.24, green: 0.90, blue: 0.96),
                                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))
                                .frame(width: 56, height: 56)
                                .animation(.easeOut(duration: 0.18), value: overlayState.escCount)

                            Text("\(overlayState.escCount)/\(overlayState.requiredEscCount)")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    } else {
                        Image(systemName: "keyboard")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.white.opacity(overlayState.showUnlockHint ? 0.45 : 0.16))
                    }

                    Text("清洁模式已锁定")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(overlayState.showUnlockHint || overlayState.escCount > 0 ? 0.62 : 0.2))

                    Text("连按 3 次 Esc 解锁")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white.opacity(overlayState.showUnlockHint || overlayState.escCount > 0 ? 0.42 : 0.14))

                    if overlayState.showUnlockHint {
                        Button(action: onUnlock) {
                            Text("立即解锁")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.white.opacity(0.12)))
                                .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                        .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.22), value: overlayState.showUnlockHint)
                .animation(.easeInOut(duration: 0.18), value: overlayState.escCount)
            }
        }
        .contentShape(Rectangle())
    }
}

private final class CleanModeWindow: NSWindow {
    var onKeyEvent: ((NSEvent) -> Void)?
    var onPointerActivity: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        onKeyEvent?(event)
    }

    override func flagsChanged(with event: NSEvent) {
        // Swallow modifier keys during cleaning.
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Swallow shortcuts while in clean mode so wiping keys never triggers app commands.
        if event.keyCode == 53 {
            onKeyEvent?(event)
        }
        return true
    }

    override func mouseMoved(with event: NSEvent) {
        onPointerActivity?()
    }

    override func mouseDown(with event: NSEvent) {
        onPointerActivity?()
    }
}

@MainActor
final class CleanModeWindowController: ObservableObject {
    @Published private(set) var isActive: Bool = false

    private let overlayState = CleanModeState()
    private var windows: [CleanModeWindow] = []
    private var isCursorHidden = false
    private var escResetWorkItem: DispatchWorkItem?
    private var hintHideWorkItem: DispatchWorkItem?
    private var lastEscTime: Date?
    private var keyMonitor: Any?

    func enter() {
        guard !isActive else { return }
        isActive = true
        overlayState.escCount = 0
        overlayState.showUnlockHint = false
        lastEscTime = nil

        let screens = NSScreen.screens
        let primaryScreen = NSScreen.main ?? screens.first

        windows = screens.map { screen in
            let isPrimary = (screen == primaryScreen)
            let window = CleanModeWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.backgroundColor = .black
            window.isOpaque = true
            window.hasShadow = false
            window.acceptsMouseMovedEvents = true
            window.isReleasedWhenClosed = false

            let root = CleanModeOverlayView(
                overlayState: overlayState,
                isPrimary: isPrimary,
                onUnlock: { [weak self] in
                    self?.exit()
                }
            )
            window.contentView = NSHostingView(rootView: root)
            window.onKeyEvent = { [weak self] event in
                self?.handleKeyDown(event)
            }
            window.onPointerActivity = { [weak self] in
                self?.handlePointerActivity()
            }
            window.setFrame(screen.frame, display: true)
            return window
        }

        NSApp.activate(ignoringOtherApps: true)
        for window in windows {
            window.orderFrontRegardless()
        }
        windows.first?.makeKeyAndOrderFront(nil)

        if !isCursorHidden {
            NSCursor.hide()
            isCursorHidden = true
        }

        // Local monitor guarantees Esc detection even if focus shifts briefly inside the app.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isActive else { return event }
            self.handleKeyDown(event)
            return nil
        }
    }

    func exit() {
        escResetWorkItem?.cancel()
        escResetWorkItem = nil
        hintHideWorkItem?.cancel()
        hintHideWorkItem = nil
        lastEscTime = nil

        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }

        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        windows.removeAll()

        if isCursorHidden {
            NSCursor.unhide()
            isCursorHidden = false
        }

        overlayState.escCount = 0
        overlayState.showUnlockHint = false
        isActive = false
    }

    func toggle() {
        if isActive {
            exit()
        } else {
            enter()
        }
    }

    private func handleKeyDown(_ event: NSEvent) {
        guard isActive else { return }
        // Esc keyCode is 53.
        guard event.keyCode == 53 else {
            // Reveal subtle unlock hint on any accidental key tap.
            revealUnlockHint(autoHideAfter: 2.0)
            return
        }

        let now = Date()
        if let last = lastEscTime, now.timeIntervalSince(last) > 2.5 {
            overlayState.escCount = 0
        }
        lastEscTime = now
        overlayState.escCount += 1

        escResetWorkItem?.cancel()
        if overlayState.escCount >= overlayState.requiredEscCount {
            exit()
            return
        }

        let reset = DispatchWorkItem { [weak self] in
            self?.overlayState.escCount = 0
            self?.lastEscTime = nil
        }
        escResetWorkItem = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: reset)
    }

    private func handlePointerActivity() {
        guard isActive else { return }
        if isCursorHidden {
            NSCursor.unhide()
            isCursorHidden = false
        }
        revealUnlockHint(autoHideAfter: 3.0)
    }

    private func revealUnlockHint(autoHideAfter delay: TimeInterval) {
        overlayState.showUnlockHint = true
        hintHideWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isActive else { return }
            self.overlayState.showUnlockHint = false
            if !self.isCursorHidden {
                NSCursor.hide()
                self.isCursorHidden = true
            }
        }
        hintHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    deinit {
        escResetWorkItem?.cancel()
        hintHideWorkItem?.cancel()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if isCursorHidden {
            NSCursor.unhide()
        }
    }
}
