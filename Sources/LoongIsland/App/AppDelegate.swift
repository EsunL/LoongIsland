import AppKit
import Combine
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var notchGeometry: NotchGeometry!
    private var state: IslandState!
    private var agentService: AgentActivityService!
    private var mediaMonitor: MediaMonitor!
    private var hudService: SystemHUDService!
    private var cleanModeController: CleanModeWindowController!
    private var chargeLimitManager: ChargeLimitManager!

    private var islandPanel: IslandPanel!
    private var statusItem: NSStatusItem!
    private var toggleMenuItem: NSMenuItem?
    private var expandMenuItem: NSMenuItem?
    private var fieldToggleMenuItem: NSMenuItem?
    private var hideDesktopMenuItem: NSMenuItem?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let geometry = NotchGeometry()
        notchGeometry = geometry

        let islandState = IslandState(notchMetrics: geometry.current)
        state = islandState

        agentService = AgentActivityService()
        mediaMonitor = MediaMonitor()
        hudService = SystemHUDService()
        cleanModeController = CleanModeWindowController()
        chargeLimitManager = ChargeLimitManager()

        geometry.onChange = { [weak islandState] metrics in
            islandState?.notchMetrics = metrics
        }

        hudService.onHUD = { [weak islandState] item in
            islandState?.showHUD(item, duration: 2.2)
        }

        hudService.onBatteryTelemetry = { [weak chargeLimitManager] telemetry in
            chargeLimitManager?.update(telemetry: telemetry)
        }

        chargeLimitManager.onBatteryHUD = { [weak islandState] item in
            islandState?.showHUD(item, duration: 2.6)
        }

        let rootView = IslandRootView(
            state: state,
            agent: agentService,
            media: mediaMonitor,
            hud: hudService,
            cleanMode: cleanModeController,
            battery: chargeLimitManager,
            notch: state.notchMetrics
        )

        islandPanel = IslandPanel(state: state, rootView: rootView)
        islandPanel.orderFrontRegardless()

        setupStatusItem()
        bindMenuState()
        configureNotificationsIfBundled()

        agentService.start()
        mediaMonitor.start()
        hudService.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        chargeLimitManager?.restoreDefaultOnExitIfNeeded()
        cleanModeController?.exit()
        notchGeometry?.stop()
        agentService?.stop()
        mediaMonitor?.stop()
        hudService?.stop()
        islandPanel?.tearDown()
    }

    // MARK: - Menu Bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = Self.makeBrandStatusImage()
            button.image?.isTemplate = true
            button.toolTip = "LoongIsland"
        }

        let menu = NSMenu()

        let expandItem = NSMenuItem(
            title: "展开面板",
            action: #selector(toggleExpandCollapse),
            keyEquivalent: "e"
        )
        expandItem.keyEquivalentModifierMask = [.command, .shift]
        expandItem.target = self
        expandMenuItem = expandItem
        menu.addItem(expandItem)

        let toggleItem = NSMenuItem(
            title: "隐藏灵动岛",
            action: #selector(toggleIslandVisibility),
            keyEquivalent: "i"
        )
        toggleItem.keyEquivalentModifierMask = [.command, .shift]
        toggleItem.target = self
        toggleMenuItem = toggleItem
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let fieldItem = NSMenuItem(
            title: "显示粒子场",
            action: #selector(toggleParticleField),
            keyEquivalent: ""
        )
        fieldItem.target = self
        fieldItem.state = state.idleIndicator == .field ? .on : .off
        fieldToggleMenuItem = fieldItem
        menu.addItem(fieldItem)

        let hideDesktopItem = NSMenuItem(
            title: "隐藏桌面图标",
            action: #selector(toggleHideDesktop),
            keyEquivalent: ""
        )
        hideDesktopItem.target = self
        hideDesktopItem.state = hudService.snapshot.isDesktopHidden ? .on : .off
        hideDesktopMenuItem = hideDesktopItem
        menu.addItem(hideDesktopItem)

        let cleanModeItem = NSMenuItem(
            title: "进入清洁模式",
            action: #selector(enterCleanMode),
            keyEquivalent: ""
        )
        cleanModeItem.target = self
        menu.addItem(cleanModeItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 LoongIsland",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private static func makeBrandStatusImage() -> NSImage {
        let size = NSSize(width: 22, height: 14)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.labelColor.setStroke()
            NSColor.labelColor.setFill()

            // Sleek hollow rounded capsule outline (22x14 logical canvas).
            let pillRect = NSRect(x: 1.0, y: 1.5, width: 20.0, height: 11.0)
            let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 5.5, yRadius: 5.5)
            pillPath.lineWidth = 1.35
            pillPath.stroke()

            // Two crisp twin-orb dots inside representing Glacier Cyan & Aurora Violet eyes.
            let leftDot = NSRect(x: 6.2, y: 5.1, width: 3.8, height: 3.8)
            let rightDot = NSRect(x: 12.0, y: 5.1, width: 3.8, height: 3.8)
            NSBezierPath(ovalIn: leftDot).fill()
            NSBezierPath(ovalIn: rightDot).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "LoongIsland"
        return image
    }

    private func bindMenuState() {
        state.$isVisible
            .receive(on: RunLoop.main)
            .sink { [weak self] visible in
                self?.toggleMenuItem?.title = visible ? "隐藏灵动岛" : "显示灵动岛"
            }
            .store(in: &cancellables)

        state.$expansion
            .receive(on: RunLoop.main)
            .sink { [weak self] expansion in
                self?.expandMenuItem?.title = expansion == .expanded ? "收起面板" : "展开面板"
                self?.hudService?.setExpanded(expansion == .expanded)
            }
            .store(in: &cancellables)

        state.$idleIndicator
            .receive(on: RunLoop.main)
            .sink { [weak self] selected in
                self?.fieldToggleMenuItem?.state = (selected == .field) ? .on : .off
            }
            .store(in: &cancellables)

        hudService.$snapshot
            .map(\.isDesktopHidden)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] hidden in
                self?.hideDesktopMenuItem?.state = hidden ? .on : .off
            }
            .store(in: &cancellables)
    }

    // MARK: - Actions

    @objc private func toggleParticleField() {
        state.idleIndicator = (state.idleIndicator == .field) ? .off : .field
    }

    @objc private func toggleHideDesktop() {
        hudService.toggleDesktopVisibility()
    }

    @objc private func enterCleanMode() {
        state.collapse()
        cleanModeController.enter()
    }

    @objc private func toggleIslandVisibility() {
        state.isVisible.toggle()
        if state.isVisible {
            islandPanel.orderFrontRegardless()
        } else {
            state.collapse()
            islandPanel.orderOut(nil)
        }
    }

    @objc private func toggleExpandCollapse() {
        if !state.isVisible {
            state.isVisible = true
            islandPanel.orderFrontRegardless()
        }
        state.toggleExpanded()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - Notifications

    private static var isRunningInAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    private func configureNotificationsIfBundled() {
        guard Self.isRunningInAppBundle else { return }
        UNUserNotificationCenter.current().delegate = self
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
