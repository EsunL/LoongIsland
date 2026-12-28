import AppKit
import BatteryShared
import Foundation

@MainActor
final class ChargeLimitManager: ObservableObject {
    // MARK: - Persisted Settings

    @Published var isLimitEnabled: Bool {
        didSet {
            defaults.set(isLimitEnabled, forKey: Keys.isLimitEnabled)
            lastCommandFailedAt = nil
            if !isLimitEnabled {
                pendingVerification = nil
                if helperState == .ready && conflictingHelpers.isEmpty && lastIssuedAction != nil {
                    restoreDefaultAsync()
                }
            }
            if let telemetry {
                evaluateDecision(telemetry: telemetry)
            } else {
                limitStatus = isLimitEnabled ? .idleReadOnly : .disabled
            }
        }
    }

    @Published var chargeLimitPercent: Int {
        didSet {
            let clamped = min(100, max(50, chargeLimitPercent))
            if chargeLimitPercent != clamped {
                chargeLimitPercent = clamped
                return
            }
            defaults.set(chargeLimitPercent, forKey: Keys.chargeLimitPercent)
            lastCommandFailedAt = nil
            if let telemetry {
                evaluateDecision(telemetry: telemetry)
            }
        }
    }

    @Published var hysteresisPercent: Int {
        didSet {
            let clamped = min(10, max(3, hysteresisPercent))
            if hysteresisPercent != clamped {
                hysteresisPercent = clamped
                return
            }
            defaults.set(hysteresisPercent, forKey: Keys.hysteresisPercent)
            lastCommandFailedAt = nil
            if let telemetry {
                evaluateDecision(telemetry: telemetry)
            }
        }
    }

    @Published var allowDischargeAboveLimit: Bool {
        didSet {
            defaults.set(allowDischargeAboveLimit, forKey: Keys.allowDischargeAboveLimit)
            lastCommandFailedAt = nil
            if let telemetry {
                evaluateDecision(telemetry: telemetry)
            }
        }
    }

    @Published var keepLimitDuringSleep: Bool {
        didSet {
            defaults.set(keepLimitDuringSleep, forKey: Keys.keepLimitDuringSleep)
        }
    }

    @Published var isTopUpActive: Bool {
        didSet {
            defaults.set(isTopUpActive, forKey: Keys.isTopUpActive)
            lastCommandFailedAt = nil
            if let telemetry {
                evaluateDecision(telemetry: telemetry)
            }
        }
    }

    // MARK: - Live Published State

    @Published var helperState: HelperInstallState = .notInstalled
    @Published var helperStatus: SMCHelperStatus?
    @Published var limitStatus: ChargeLimitStatus = .disabled
    @Published var conflictingHelpers: [String] = []
    @Published var telemetry: BatteryTelemetry?

    var onBatteryHUD: ((SystemHUDItem) -> Void)?

    // MARK: - Private

    private enum Keys {
        static let isLimitEnabled = "battery.isLimitEnabled"
        static let chargeLimitPercent = "battery.chargeLimitPercent"
        static let hysteresisPercent = "battery.hysteresisPercent"
        static let allowDischargeAboveLimit = "battery.allowDischargeAboveLimit"
        static let keepLimitDuringSleep = "battery.keepLimitDuringSleep"
        static let isTopUpActive = "battery.isTopUpActive"
    }

    private enum IssuedAction: Equatable {
        case allowCharging
        case stopCharging
        case forceDischarge
    }

    private enum VerificationTarget {
        case stopCharge
        case forceDischarge
    }

    private struct PendingVerification {
        let target: VerificationTarget
        let label: String
        let startedAt: Date
    }

    private let defaults = UserDefaults.standard
    private let helperClient = SMCHelperClient()
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var isCommandInFlight = false
    private var lastIssuedAction: IssuedAction?
    private var pendingVerification: PendingVerification?
    private var lastCommandFailedAt: Date?
    private let verificationWindowSeconds: TimeInterval = 8.0
    private let commandErrorCooldownSeconds: TimeInterval = 30.0

    // One-shot milestone alert guards (prevent repeated HUD spam).
    private var didAlertLow20 = false
    private var didAlertLow10 = false
    private var didAlertLimitReached = false
    private var didAlertFullTopUp = false

    init() {
        self.isLimitEnabled = defaults.object(forKey: Keys.isLimitEnabled) as? Bool ?? false
        let storedLimit = defaults.object(forKey: Keys.chargeLimitPercent) as? Int ?? 80
        self.chargeLimitPercent = min(100, max(50, storedLimit))
        let storedHysteresis = defaults.object(forKey: Keys.hysteresisPercent) as? Int ?? 5
        self.hysteresisPercent = min(10, max(3, storedHysteresis))
        self.allowDischargeAboveLimit = defaults.object(forKey: Keys.allowDischargeAboveLimit) as? Bool ?? false
        self.keepLimitDuringSleep = defaults.object(forKey: Keys.keepLimitDuringSleep) as? Bool ?? true
        self.isTopUpActive = defaults.object(forKey: Keys.isTopUpActive) as? Bool ?? false

        self.conflictingHelpers = Self.scanConflictingHelpers()
        self.helperState = helperClient.currentRegistrationState()
        if !conflictingHelpers.isEmpty {
            self.limitStatus = .conflictBlocked(conflictingHelpers)
        } else {
            self.limitStatus = isLimitEnabled ? .idleReadOnly : .disabled
        }

        registerPowerObservers()
        if self.helperState == .ready {
            Task { [weak self] in
                await self?.fetchRemoteHelperStatus()
            }
        }
    }

    deinit {
        let center = NSWorkspace.shared.notificationCenter
        if let sleepObserver { center.removeObserver(sleepObserver) }
        if let wakeObserver { center.removeObserver(wakeObserver) }
    }

    // MARK: - Public Actions

    func refreshHelperStatus() {
        refreshEnvironment()
    }

    func refreshEnvironment() {
        lastCommandFailedAt = nil
        conflictingHelpers = Self.scanConflictingHelpers()
        let regState = helperClient.currentRegistrationState()
        helperState = regState

        if !conflictingHelpers.isEmpty {
            limitStatus = .conflictBlocked(conflictingHelpers)
            return
        }

        if regState == .ready {
            Task { [weak self] in
                await self?.fetchRemoteHelperStatus()
            }
        } else {
            helperStatus = nil
            if let telemetry {
                evaluateDecision(telemetry: telemetry)
            } else {
                limitStatus = isLimitEnabled ? .idleReadOnly : .disabled
            }
        }
    }

    func installHelper() {
        conflictingHelpers = Self.scanConflictingHelpers()
        guard conflictingHelpers.isEmpty else {
            limitStatus = .conflictBlocked(conflictingHelpers)
            return
        }

        let newState = helperClient.install()
        helperState = newState
        if newState == .ready {
            Task { [weak self] in
                await self?.fetchRemoteHelperStatus()
            }
        }
    }

    func openLoginItemsSettings() {
        helperClient.openLoginItemsSettings()
    }

    func uninstallAndRestore() {
        pendingVerification = nil
        isLimitEnabled = false
        isTopUpActive = false

        Task { [weak self] in
            guard let self else { return }
            if self.helperState == .ready {
                _ = await self.helperClient.restoreDefaultCharging()
            }
            self.lastIssuedAction = nil
            self.helperStatus = nil
            self.helperState = await self.helperClient.uninstall()
            self.limitStatus = .disabled
        }
    }

    func toggleTopUp() {
        isTopUpActive.toggle()
    }

    func restoreDefaultOnExitIfNeeded() {
        guard lastIssuedAction == .stopCharging || lastIssuedAction == .forceDischarge else {
            return
        }
        helperClient.restoreDefaultChargingFireAndForget()
        lastIssuedAction = nil
    }

    /// Called directly from `SystemHUDService`'s existing timer tick (zero extra timers).
    func update(telemetry newTelemetry: BatteryTelemetry) {
        self.telemetry = newTelemetry
        let previousStatus = limitStatus
        evaluateDecision(telemetry: newTelemetry)
        evaluateMilestones(
            telemetry: newTelemetry,
            previousStatus: previousStatus,
            currentStatus: limitStatus
        )
    }

    private func evaluateMilestones(
        telemetry: BatteryTelemetry,
        previousStatus: ChargeLimitStatus,
        currentStatus: ChargeLimitStatus
    ) {
        // Reset low-battery flags when plugged in or recovered above hysteresis margin.
        if telemetry.isExternalConnected || telemetry.percent > 24 {
            didAlertLow20 = false
        }
        if telemetry.isExternalConnected || telemetry.percent > 14 {
            didAlertLow10 = false
        }

        // Reset limit-reached flag when disabled or below resume threshold.
        if !isLimitEnabled || telemetry.percent < max(0, chargeLimitPercent - hysteresisPercent) {
            didAlertLimitReached = false
        }

        // Reset top-up completion flag when battery drops below 95%.
        if telemetry.percent < 95 {
            didAlertFullTopUp = false
        }

        // Low-battery alerts while discharging (single most urgent alert per tick).
        if !telemetry.isExternalConnected && telemetry.powerState == .discharging {
            if telemetry.percent <= 10 && !didAlertLow10 {
                didAlertLow10 = true
                didAlertLow20 = true
                emitBatteryHUD(
                    title: "电量极低 · \(telemetry.percent)%",
                    value: Double(telemetry.percent) / 100.0,
                    symbolName: "battery.0percent"
                )
            } else if telemetry.percent <= 20 && !didAlertLow20 {
                didAlertLow20 = true
                emitBatteryHUD(
                    title: "低电量 · \(telemetry.percent)%",
                    value: Double(telemetry.percent) / 100.0,
                    symbolName: "battery.25percent"
                )
            }
        }

        // Charge-limit reached transition alert.
        if currentStatus == .limitedBypass && previousStatus != .limitedBypass && !didAlertLimitReached {
            didAlertLimitReached = true
            emitBatteryHUD(
                title: "已达上限停充 · \(telemetry.percent)%",
                value: Double(telemetry.percent) / 100.0,
                symbolName: "shield.lefthalf.filled"
            )
        }
    }

    private func emitBatteryHUD(title: String, value: Double?, symbolName: String) {
        let item = SystemHUDItem(
            id: UUID(),
            kind: .battery,
            title: title,
            value: value,
            symbolName: symbolName,
            timestamp: Date()
        )
        onBatteryHUD?(item)
    }

    // MARK: - Helper Status

    private func fetchRemoteHelperStatus() async {
        let result = await helperClient.fetchStatus()
        switch result {
        case .success(let status):
            self.helperStatus = status
            if !status.supportsChargeLimit {
                self.helperState = .unsupported("当前机型未探测到可用的 SMC 充电控制键（\(status.chipModel)）")
            } else {
                self.helperState = .ready
            }
        case .failure(let error):
            self.helperStatus = nil
            self.helperState = .failed(error.localizedDescription)
        }

        if let telemetry {
            evaluateDecision(telemetry: telemetry)
        }
    }

    // MARK: - Core Decision Engine

    private func evaluateDecision(telemetry: BatteryTelemetry) {
        // 1. Conflict safety lock — never write SMC when another battery tool is present.
        if !conflictingHelpers.isEmpty {
            pendingVerification = nil
            limitStatus = .conflictBlocked(conflictingHelpers)
            return
        }

        // 2. Disabled — strictly read-only, zero writes.
        guard isLimitEnabled else {
            pendingVerification = nil
            limitStatus = .disabled
            return
        }

        // 3. Helper capability check.
        guard helperState == .ready, let status = helperStatus, status.supportsChargeLimit else {
            pendingVerification = nil
            limitStatus = .idleReadOnly
            return
        }

        // 4. Advance any active 8-second hardware verification window first.
        if let pending = pendingVerification {
            let verified: Bool
            switch pending.target {
            case .stopCharge:
                verified = !telemetry.isCharging && (telemetry.batteryPowerW ?? 0) <= 1.0 && telemetry.amperageMA <= 120
            case .forceDischarge:
                verified = telemetry.powerState == .discharging || (telemetry.batteryPowerW ?? 0) < -0.5 || telemetry.amperageMA < -100
            }

            if verified {
                pendingVerification = nil
            } else if Date().timeIntervalSince(pending.startedAt) >= verificationWindowSeconds {
                pendingVerification = nil
                let message = pending.target == .stopCharge
                    ? "停止充电指令已下发，但 8 秒后电池仍在充电"
                    : "强制放电指令已下发，但 8 秒后未检测到放电电流"
                limitStatus = .error(message)
                return
            } else {
                limitStatus = .verifying(pending.label)
                return
            }
        }

        // 5. Top-up override (auto-clears at >= 99%).
        if isTopUpActive {
            if telemetry.percent >= 99 {
                let shouldEmitTopUp = !didAlertFullTopUp
                didAlertFullTopUp = true
                isTopUpActive = false
                if shouldEmitTopUp {
                    emitBatteryHUD(
                        title: "临时充满完成 · \(telemetry.percent)%",
                        value: 1.0,
                        symbolName: "checkmark.seal.fill"
                    )
                }
            } else {
                if lastIssuedAction != .allowCharging {
                    issueAction(.allowCharging, verify: nil)
                }
                limitStatus = .toppingUp
                return
            }
        }

        let lowerThreshold = max(0, chargeLimitPercent - hysteresisPercent)

        // 6. Decide target state with sailing-mode hysteresis.
        if telemetry.percent >= chargeLimitPercent {
            let canDischarge = allowDischargeAboveLimit
                && status.supportsDischarge
                && telemetry.isExternalConnected
                && telemetry.percent > chargeLimitPercent + 1

            if canDischarge {
                if lastIssuedAction != .forceDischarge {
                    issueAction(.forceDischarge, verify: .forceDischarge, label: "校验强制放电状态…")
                } else {
                    limitStatus = .dischargingToLimit
                }
            } else {
                if lastIssuedAction != .stopCharging {
                    issueAction(.stopCharging, verify: .stopCharge, label: "校验旁路供电状态…")
                } else {
                    limitStatus = .limitedBypass
                }
            }
        } else if telemetry.percent <= lowerThreshold {
            if lastIssuedAction != .allowCharging {
                issueAction(.allowCharging, verify: nil)
            }
            limitStatus = .chargingAllowed
        } else {
            // Inside hysteresis band: preserve current charging/bypass state.
            switch lastIssuedAction {
            case .stopCharging:
                limitStatus = .limitedBypass
            case .forceDischarge:
                if telemetry.percent <= chargeLimitPercent {
                    issueAction(.stopCharging, verify: .stopCharge, label: "校验旁路供电状态…")
                } else {
                    limitStatus = .dischargingToLimit
                }
            case .allowCharging, .none:
                limitStatus = .chargingAllowed
            }
        }
    }

    private func issueAction(_ action: IssuedAction, verify: VerificationTarget?, label: String? = nil) {
        guard !isCommandInFlight else { return }
        if let failedAt = lastCommandFailedAt, Date().timeIntervalSince(failedAt) < commandErrorCooldownSeconds {
            return
        }
        isCommandInFlight = true

        if let verify, let label {
            pendingVerification = PendingVerification(target: verify, label: label, startedAt: Date())
            limitStatus = .verifying(label)
        }

        let hadForceDischarge = (lastIssuedAction == .forceDischarge)

        Task { [weak self] in
            guard let self else { return }
            defer { self.isCommandInFlight = false }

            let result: Result<Void, SMCHelperError>
            switch action {
            case .allowCharging:
                // Always restore CHIE/charging FIRST before clearing CH0J on Apple Silicon.
                let chgResult = await self.helperClient.setChargingAllowed(true)
                if case .failure(let err) = chgResult {
                    result = .failure(err)
                } else if hadForceDischarge || self.allowDischargeAboveLimit {
                    let disResult = await self.helperClient.setForceDischarge(false)
                    if case .failure(let err) = disResult, self.helperStatus?.supportsDischarge == true {
                        result = .failure(err)
                    } else {
                        result = .success(())
                    }
                } else {
                    result = .success(())
                }
            case .stopCharging:
                if hadForceDischarge {
                    _ = await self.helperClient.setForceDischarge(false)
                }
                result = await self.helperClient.setChargingAllowed(false)
            case .forceDischarge:
                let chgResult = await self.helperClient.setChargingAllowed(false)
                if case .failure(let err) = chgResult {
                    result = .failure(err)
                } else {
                    result = await self.helperClient.setForceDischarge(true)
                }
            }

            switch result {
            case .success:
                self.lastCommandFailedAt = nil
                self.lastIssuedAction = action
            case .failure(let error):
                self.lastCommandFailedAt = Date()
                self.pendingVerification = nil
                self.limitStatus = .error(error.localizedDescription)
            }
        }
    }

    private func restoreDefaultAsync() {
        guard !isCommandInFlight else { return }
        isCommandInFlight = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isCommandInFlight = false }
            let result = await self.helperClient.restoreDefaultCharging()
            if case .success = result {
                self.lastIssuedAction = nil
            }
        }
    }

    // MARK: - Sleep / Wake

    private func registerPowerObservers() {
        let center = NSWorkspace.shared.notificationCenter

        sleepObserver = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.keepLimitDuringSleep && self.isLimitEnabled && self.helperState == .ready {
                    self.pendingVerification = nil
                    self.restoreDefaultAsync()
                }
            }
        }

        wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self else { return }
                if let telemetry = BatteryTelemetryService.readTelemetry() {
                    self.update(telemetry: telemetry)
                }
            }
        }
    }

    // MARK: - Conflict Detection

    static func scanConflictingHelpers() -> [String] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates: [(path: String, label: String)] = [
            ("/Library/PrivilegedHelperTools/com.apphousekitchen.aldente-pro.helper", "AlDente Helper"),
            ("/Library/LaunchDaemons/com.apphousekitchen.aldente-pro.helper.plist", "AlDente LaunchDaemon"),
            ("/Library/LaunchDaemons/cc.chlc.batt.plist", "batt LaunchDaemon"),
            ("/usr/local/bin/batt", "batt CLI"),
            ("/opt/homebrew/bin/batt", "batt CLI"),
            ("\(home)/Library/LaunchAgents/com.actuallymentor.battery.plist", "actuallymentor/battery"),
            ("/Applications/battery.app", "actuallymentor/battery")
        ]

        var found: [String] = []
        var seen = Set<String>()
        for entry in candidates where fm.fileExists(atPath: entry.path) {
            if !seen.contains(entry.label) {
                seen.insert(entry.label)
                found.append(entry.label)
            }
        }
        return found
    }
}
