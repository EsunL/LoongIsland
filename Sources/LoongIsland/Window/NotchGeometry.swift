import AppKit
import Foundation

@MainActor
final class NotchGeometry {
    var onChange: ((NotchMetrics) -> Void)?
    private(set) var current: NotchMetrics
    private var observer: NSObjectProtocol?

    init(screen: NSScreen? = nil) {
        let targetScreen = screen ?? Self.preferredScreen()
        self.current = Self.metrics(for: targetScreen)
        startObserving()
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func refresh() {
        let updated = Self.metrics(for: Self.preferredScreen())
        guard updated != current else { return }
        current = updated
        onChange?(updated)
    }

    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
    }

    private func startObserving() {
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    static func preferredScreen() -> NSScreen? {
        // Prefer a built-in/notched display if available, otherwise primary main screen.
        if let notched = NSScreen.screens.first(where: { screenHasNotch($0) }) {
            return notched
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    static func screenHasNotch(_ screen: NSScreen) -> Bool {
        guard let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea,
              screen.safeAreaInsets.top > 0 else {
            return false
        }
        let gap = right.minX - left.maxX
        return gap > 0
    }

    static func metrics(for screen: NSScreen?) -> NotchMetrics {
        guard let screen else {
            return NotchMetrics(
                hasNotch: false,
                notchWidth: 184,
                notchHeight: 32,
                screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                topInset: 0
            )
        }

        let frame = screen.frame
        let topInset = screen.safeAreaInsets.top

        if let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea,
           topInset > 0 {
            let gapWidth = max(0, right.minX - left.maxX)
            if gapWidth > 0 {
                let menuBarHeight = max(0, frame.maxY - screen.visibleFrame.maxY)
                let flushHeight = min(max(max(topInset, menuBarHeight), 32), 44)
                return NotchMetrics(
                    hasNotch: true,
                    notchWidth: gapWidth,
                    notchHeight: flushHeight,
                    screenFrame: frame,
                    topInset: topInset
                )
            }
        }

        // Graceful fallback for non-notched / external displays: floating pill centered near top.
        return NotchMetrics(
            hasNotch: false,
            notchWidth: 184,
            notchHeight: 34,
            screenFrame: frame,
            topInset: topInset
        )
    }
}
