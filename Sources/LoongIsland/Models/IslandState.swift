import Combine
import Foundation

@MainActor
final class IslandState: ObservableObject {
    private static let idleIndicatorKey = "idleIndicatorV3"

    @Published var expansion: IslandExpansionState = .collapsed
    @Published var activeTab: IslandTab = .agent
    @Published var notchMetrics: NotchMetrics
    @Published var isVisible: Bool = true
    @Published var transientHUD: SystemHUDItem?
    @Published var idleIndicator: IdleIndicatorStyle {
        didSet {
            UserDefaults.standard.set(idleIndicator.rawValue, forKey: Self.idleIndicatorKey)
        }
    }

    private var hudClearWorkItem: DispatchWorkItem?

    init(notchMetrics: NotchMetrics) {
        self.notchMetrics = notchMetrics
        if let raw = UserDefaults.standard.string(forKey: Self.idleIndicatorKey),
           let stored = IdleIndicatorStyle(rawValue: raw) {
            self.idleIndicator = stored
        } else {
            self.idleIndicator = .field
        }
    }

    func expand(to tab: IslandTab? = nil) {
        if let tab {
            activeTab = tab
        }
        expansion = .expanded
    }

    func collapse() {
        expansion = .collapsed
    }

    func setHover(_ hovering: Bool) {
        guard expansion != .expanded else { return }
        expansion = hovering ? .hover : .collapsed
    }

    func toggleExpanded() {
        if expansion == .expanded {
            collapse()
        } else {
            expand(to: activeTab)
        }
    }

    func showHUD(_ item: SystemHUDItem, duration: TimeInterval = 2.2) {
        hudClearWorkItem?.cancel()
        transientHUD = item

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.transientHUD?.id == item.id else { return }
            self.transientHUD = nil
        }
        hudClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    func clearHUD() {
        hudClearWorkItem?.cancel()
        hudClearWorkItem = nil
        transientHUD = nil
    }

    deinit {
        hudClearWorkItem?.cancel()
    }
}
