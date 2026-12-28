import AppKit
import AudioToolbox
import Carbon
import CoreAudio
import Darwin
import Foundation
import IOKit
import IOKit.ps

@MainActor
final class SystemHUDService: ObservableObject {
    @Published var snapshot = SystemSnapshot(
        volume: 0,
        isMuted: false,
        outputDeviceName: "扬声器",
        inputSourceName: "ABC",
        batteryLevel: 0,
        isCharging: false,
        hasBattery: false,
        cpuUsage: 0,
        memoryUsedGB: 0,
        memoryTotalGB: Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    )
    @Published var recentHUDs: [SystemHUDItem] = []
    @Published var outputDevices: [AudioOutputDevice] = []

    var onHUD: ((SystemHUDItem) -> Void)?
    var onBatteryTelemetry: ((BatteryTelemetry) -> Void)?

    private var timer: Timer?
    private var isStarted = false
    private var isExpanded = false
    private var hasInitialSnapshot = false
    private var lastLowBatteryAlerted = false
    private var isTogglingDesktop = false
    private var lastOutputDeviceId: AudioObjectID?
    private let processQueue = DispatchQueue(label: "com.loongclaw.island.system-process", qos: .utility)
    private var inputSourceObserver: NSObjectProtocol?
    private var distributedObservers: [NSObjectProtocol] = []
    private var workspaceWakeObserver: NSObjectProtocol?
    private var suppressInputHUDUntil: Date = .distantPast
    private var previousCPUTicks: [UInt64]?
    private var cpuHistory: [Double] = []
    private var previousNetworkBytes: (inBytes: UInt64, outBytes: UInt64)?
    private var lastNetworkSampleTime: Date?
    private var lastMetricsSampleTime: Date = .distantPast
    private var lastSlowSampleTime: Date = .distantPast
    private let expandedTimerInterval: TimeInterval = 0.5
    private let collapsedTimerInterval: TimeInterval = 1.0
    private var metricsSampleInterval: TimeInterval { isExpanded ? 1.5 : 2.5 }
    private let slowSampleInterval: TimeInterval = 30.0
    private let maxCPUHistoryCount = 24
    private let maxRecentHUDs = 5

    deinit {
        timer?.invalidate()
        let distributedCenter = DistributedNotificationCenter.default()
        if let observer = inputSourceObserver {
            distributedCenter.removeObserver(observer)
        }
        for observer in distributedObservers {
            distributedCenter.removeObserver(observer)
        }
        if let wakeObserver = workspaceWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        refresh(emitChanges: false)
        refreshOutputDevices()
        refreshDesktopVisibility()
        hasInitialSnapshot = true

        let center = DistributedNotificationCenter.default()
        inputSourceObserver = center.addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleInputSourceChanged()
            }
        }

        let lockEvents = ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"]
        for eventName in lockEvents {
            let observer = center.addObserver(
                forName: NSNotification.Name(eventName),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.suppressInputSourceHUD(for: 3.0)
                }
            }
            distributedObservers.append(observer)
        }

        workspaceWakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.suppressInputSourceHUD(for: 3.0)
            }
        }

        scheduleTimer()
    }

    func setExpanded(_ expanded: Bool) {
        guard isExpanded != expanded else { return }
        isExpanded = expanded
        if isStarted {
            scheduleTimer()
            if expanded {
                refresh(emitChanges: true)
            }
        }
    }

    func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let interval = isExpanded ? expandedTimerInterval : collapsedTimerInterval
        let newTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh(emitChanges: true)
            }
        }
        newTimer.tolerance = isExpanded ? 0.1 : 0.2
        timer = newTimer
    }

    func stop() {
        isStarted = false
        timer?.invalidate()
        timer = nil
        previousCPUTicks = nil
        cpuHistory.removeAll()
        previousNetworkBytes = nil
        lastNetworkSampleTime = nil
        lastOutputDeviceId = nil
        lastMetricsSampleTime = .distantPast
        lastSlowSampleTime = .distantPast
        let distributedCenter = DistributedNotificationCenter.default()
        if let observer = inputSourceObserver {
            distributedCenter.removeObserver(observer)
            inputSourceObserver = nil
        }
        for observer in distributedObservers {
            distributedCenter.removeObserver(observer)
        }
        distributedObservers.removeAll()
        if let wakeObserver = workspaceWakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            workspaceWakeObserver = nil
        }
        suppressInputHUDUntil = .distantPast
    }

    func setVolume(_ value: Double) {
        let clamped = min(1.0, max(0.0, value))
        guard let deviceId = defaultOutputDeviceID() else { return }

        var volume = Float32(clamped)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        if AudioObjectHasProperty(deviceId, &address) {
            let status = AudioObjectSetPropertyData(
                deviceId,
                &address,
                0,
                nil,
                UInt32(MemoryLayout<Float32>.size),
                &volume
            )
            if status == noErr {
                if clamped > 0 && snapshot.isMuted {
                    setMute(false, deviceId: deviceId)
                }
                refresh(emitChanges: true)
                return
            }
        }

        // Fallback: set stereo channels 1 and 2 if virtual main volume is unavailable.
        for channel: UInt32 in [1, 2] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: channel
            )
            if AudioObjectHasProperty(deviceId, &chAddr) {
                AudioObjectSetPropertyData(
                    deviceId,
                    &chAddr,
                    0,
                    nil,
                    UInt32(MemoryLayout<Float32>.size),
                    &volume
                )
            }
        }
        refresh(emitChanges: true)
    }

    func toggleMute() {
        guard let deviceId = defaultOutputDeviceID() else { return }
        setMute(!snapshot.isMuted, deviceId: deviceId)
        refresh(emitChanges: true)
    }

    private let allowedAudioTransports: Set<UInt32> = [
        kAudioDeviceTransportTypeBuiltIn,
        kAudioDeviceTransportTypeBluetooth,
        kAudioDeviceTransportTypeBluetoothLE,
        kAudioDeviceTransportTypeUSB
    ]

    private let excludedAudioNameTokens: [String] = [
        "虚拟", "virtual", "blackhole", "aggregate", "聚合",
        "多输出", "multi-output", "录音", "tffaudio", "oray",
        "soundflower", "loopback", "vb-cable", "obs"
    ]

    func refreshOutputDevices() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == noErr, dataSize > 0 else {
            outputDevices = []
            return
        }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        var deviceIds = [AudioObjectID](repeating: 0, count: deviceCount)
        let fetchStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceIds
        )
        guard fetchStatus == noErr else { return }

        let currentDefault = defaultOutputDeviceID()
        lastOutputDeviceId = currentDefault

        var devices: [AudioOutputDevice] = []
        for deviceId in deviceIds where hasOutputStreams(deviceId: deviceId) {
            guard let transport = readTransportType(deviceId: deviceId),
                  allowedAudioTransports.contains(transport) else {
                continue
            }

            let name = readDeviceName(deviceId: deviceId)
            let nameLower = name.lowercased()
            if excludedAudioNameTokens.contains(where: { nameLower.contains($0) }) {
                continue
            }

            devices.append(
                AudioOutputDevice(
                    id: deviceId,
                    name: name,
                    isDefault: deviceId == currentDefault
                )
            )
        }

        devices.sort { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        if outputDevices != devices {
            outputDevices = devices
        }
    }

    private func readTransportType(deviceId: AudioObjectID) -> UInt32? {
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceId, &address) else { return nil }
        let status = AudioObjectGetPropertyData(deviceId, &address, 0, nil, &size, &transport)
        guard status == noErr else { return nil }
        return transport
    }

    func setOutputDevice(_ device: AudioOutputDevice) {
        var deviceId = device.id
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioObjectID>.size),
            &deviceId
        )
        guard status == noErr else { return }

        refreshOutputDevices()
        refresh(emitChanges: true)
    }

    func refreshDesktopVisibility() {
        processQueue.async { [weak self] in
            let hidden = Self.readFinderCreateDesktopHidden()
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.snapshot.isDesktopHidden != hidden {
                    self.snapshot.isDesktopHidden = hidden
                }
            }
        }
    }

    func toggleDesktopVisibility() {
        guard !isTogglingDesktop else { return }
        isTogglingDesktop = true
        let targetHidden = !snapshot.isDesktopHidden
        let targetCreateDesktop = targetHidden ? "false" : "true"

        processQueue.async { [weak self] in
            let writeOK = Self.runCommand("/usr/bin/defaults", arguments: [
                "write", "com.apple.finder", "CreateDesktop", "-bool", targetCreateDesktop
            ])
            if writeOK {
                _ = Self.runCommand("/usr/bin/killall", arguments: ["Finder"])
            }

            let actualHidden = writeOK ? targetHidden : Self.readFinderCreateDesktopHidden()

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isTogglingDesktop = false
                if self.snapshot.isDesktopHidden != actualHidden {
                    self.snapshot.isDesktopHidden = actualHidden
                }
                if writeOK {
                    self.emitHUD(
                        kind: .desktop,
                        title: actualHidden ? "桌面已隐藏" : "桌面已显示",
                        value: nil,
                        symbolName: actualHidden ? "eye.slash" : "desktopcomputer"
                    )
                }
            }
        }
    }

    private func hasOutputStreams(deviceId: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceId, &address, 0, nil, &dataSize)
        guard sizeStatus == noErr, dataSize >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return false
        }

        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuffer.deallocate() }

        let status = AudioObjectGetPropertyData(deviceId, &address, 0, nil, &dataSize, rawBuffer)
        guard status == noErr else { return false }

        let bufferList = rawBuffer.assumingMemoryBound(to: AudioBufferList.self)
        return bufferList.pointee.mNumberBuffers > 0
    }

    nonisolated private static func readFinderCreateDesktopHidden() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        task.arguments = ["read", "com.apple.finder", "CreateDesktop"]
        let outPipe = Pipe()
        task.standardOutput = outPipe
        task.standardError = Pipe()

        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            return false
        }

        guard task.terminationStatus == 0 else {
            return false
        }

        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        let raw = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        return raw == "0" || raw == "false"
    }

    nonisolated private static func runCommand(_ path: String, arguments: [String]) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        task.standardOutput = Pipe()
        task.standardError = Pipe()

        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Private

    private func setMute(_ muted: Bool, deviceId: AudioObjectID) {
        var muteVal: UInt32 = muted ? 1 : 0
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceId, &address) else { return }
        AudioObjectSetPropertyData(
            deviceId,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &muteVal
        )
    }

    private func refresh(emitChanges: Bool) {
        let deviceId = defaultOutputDeviceID()
        let newVolume = deviceId.map { readVolume(deviceId: $0) } ?? snapshot.volume
        let newMuted = deviceId.map { readMute(deviceId: $0) } ?? snapshot.isMuted
        let newOutputName = deviceId.map { readDeviceName(deviceId: $0) } ?? snapshot.outputDeviceName
        let newInputName = readCurrentInputSourceName()
        let battery = readBatteryStatus()

        let previous = snapshot
        var newCPU = previous.cpuUsage
        var newCPUSystem = previous.cpuSystem
        var newCPUUser = previous.cpuUser
        var newMemUsedGB = previous.memoryUsedGB
        var newMemTotalGB = previous.memoryTotalGB
        var newMemAppGB = previous.memoryAppGB
        var newMemWiredGB = previous.memoryWiredGB
        var newMemCompressedGB = previous.memoryCompressedGB
        var newMemPressure = previous.memoryPressure
        var newStorageUsedGB = previous.storageUsedGB
        var newStorageTotalGB = previous.storageTotalGB
        var newBatteryMaxCap = previous.batteryMaxCapacity
        var newBatteryCycles = previous.batteryCycleCount
        var newBatteryTempC = previous.batteryTemperatureC
        var newBatteryTelemetry = previous.batteryTelemetry
        var newNetUpKBps = previous.networkUploadKBps
        var newNetDownKBps = previous.networkDownloadKBps
        var newLocalIP = previous.localIPAddress

        let now = Date()
        if !hasInitialSnapshot || now.timeIntervalSince(lastMetricsSampleTime) >= metricsSampleInterval {
            lastMetricsSampleTime = now
            let cpu = readCPUBreakdown()
            newCPU = cpu.total
            newCPUSystem = cpu.system
            newCPUUser = cpu.user

            if hasInitialSnapshot {
                cpuHistory.append(newCPU)
                if cpuHistory.count > maxCPUHistoryCount {
                    cpuHistory.removeFirst(cpuHistory.count - maxCPUHistoryCount)
                }
            }

            let memory = readMemoryBreakdown()
            newMemUsedGB = memory.usedGB
            newMemTotalGB = memory.totalGB
            newMemAppGB = memory.appGB
            newMemWiredGB = memory.wiredGB
            newMemCompressedGB = memory.compressedGB
            newMemPressure = memory.pressure

            let net = readNetworkSpeed(now: now)
            newNetUpKBps = net.uploadKBps
            newNetDownKBps = net.downloadKBps
            newLocalIP = net.localIP

            if let liveTelemetry = BatteryTelemetryService.readTelemetry() {
                newBatteryTelemetry = liveTelemetry
                newBatteryTempC = liveTelemetry.temperatureC
                newBatteryCycles = liveTelemetry.cycleCount
                newBatteryMaxCap = liveTelemetry.healthPercent
            }
        }

        if !hasInitialSnapshot || now.timeIntervalSince(lastSlowSampleTime) >= slowSampleInterval {
            lastSlowSampleTime = now
            let storage = readStorageUsage()
            newStorageUsedGB = storage.usedGB
            newStorageTotalGB = storage.totalGB

            if newBatteryTelemetry == nil {
                let batteryExtras = readBatteryExtras()
                newBatteryMaxCap = batteryExtras.maxCapacityPercent
                newBatteryCycles = batteryExtras.cycleCount
                newBatteryTempC = batteryExtras.temperatureC
            }
        }

        let updated = SystemSnapshot(
            volume: newVolume,
            isMuted: newMuted,
            outputDeviceName: newOutputName,
            inputSourceName: newInputName,
            batteryLevel: battery.level,
            isCharging: battery.isCharging,
            hasBattery: battery.hasBattery,
            cpuUsage: newCPU,
            cpuSystem: newCPUSystem,
            cpuUser: newCPUUser,
            cpuHistory: cpuHistory,
            memoryUsedGB: newMemUsedGB,
            memoryTotalGB: newMemTotalGB,
            memoryAppGB: newMemAppGB,
            memoryWiredGB: newMemWiredGB,
            memoryCompressedGB: newMemCompressedGB,
            memoryPressure: newMemPressure,
            storageUsedGB: newStorageUsedGB,
            storageTotalGB: newStorageTotalGB,
            batteryMaxCapacity: newBatteryMaxCap,
            batteryCycleCount: newBatteryCycles,
            batteryTemperatureC: newBatteryTempC,
            networkUploadKBps: newNetUpKBps,
            networkDownloadKBps: newNetDownKBps,
            localIPAddress: newLocalIP,
            isDesktopHidden: previous.isDesktopHidden,
            batteryTelemetry: newBatteryTelemetry
        )

        if updated != previous {
            snapshot = updated
        }

        if let newBatteryTelemetry {
            onBatteryTelemetry?(newBatteryTelemetry)
        }

        if let deviceId, deviceId != lastOutputDeviceId {
            refreshOutputDevices()
        }

        guard emitChanges && hasInitialSnapshot else {
            if battery.hasBattery {
                lastLowBatteryAlerted = (!battery.isCharging && battery.level > 0 && battery.level <= 20)
            }
            return
        }

        if newOutputName != previous.outputDeviceName {
            emitHUD(
                kind: .audioOutput,
                title: newOutputName,
                value: nil,
                symbolName: symbolForOutputDevice(newOutputName)
            )
        } else if newMuted != previous.isMuted {
            emitHUD(
                kind: .mute,
                title: newMuted ? "已静音" : "取消静音",
                value: newMuted ? 0 : newVolume,
                symbolName: newMuted ? "speaker.slash.fill" : symbolForVolume(newVolume)
            )
        } else if abs(newVolume - previous.volume) >= 0.015 {
            emitHUD(
                kind: .volume,
                title: "音量 \(Int((newVolume * 100).rounded()))%",
                value: newVolume,
                symbolName: symbolForVolume(newVolume)
            )
        }

        if newInputName != previous.inputSourceName && Date() >= suppressInputHUDUntil {
            emitHUD(
                kind: .inputSource,
                title: newInputName,
                value: nil,
                symbolName: "keyboard"
            )
        }

        if battery.hasBattery && previous.hasBattery {
            let powerWattsSuffix: String = {
                if let loadW = newBatteryTelemetry?.systemLoadW, newBatteryTelemetry?.powerState == .bypassAC {
                    return String(format: " · %.1fW", loadW)
                }
                if let batW = newBatteryTelemetry?.batteryPowerW {
                    return String(format: " · %.1fW", abs(batW))
                }
                return ""
            }()

            if battery.isCharging != previous.isCharging ||
                (newBatteryTelemetry?.powerState != previous.batteryTelemetry?.powerState &&
                 newBatteryTelemetry?.isExternalConnected == previous.batteryTelemetry?.isExternalConnected) {
                if let state = newBatteryTelemetry?.powerState {
                    switch state {
                    case .charging:
                        emitHUD(
                            kind: .power,
                            title: "正在充电 \(battery.level)%\(powerWattsSuffix)",
                            value: Double(battery.level) / 100.0,
                            symbolName: "battery.100.bolt"
                        )
                    case .bypassAC:
                        emitHUD(
                            kind: .power,
                            title: "旁路供电 \(battery.level)%\(powerWattsSuffix)",
                            value: Double(battery.level) / 100.0,
                            symbolName: "powerplug.fill"
                        )
                    case .discharging:
                        emitHUD(
                            kind: .power,
                            title: "电池供电 \(battery.level)%\(powerWattsSuffix)",
                            value: Double(battery.level) / 100.0,
                            symbolName: "battery.75"
                        )
                    }
                } else {
                    emitHUD(
                        kind: .power,
                        title: battery.isCharging ? "正在充电 \(battery.level)%" : "已拔出电源 \(battery.level)%",
                        value: Double(battery.level) / 100.0,
                        symbolName: battery.isCharging ? "battery.100.bolt" : "battery.75"
                    )
                }
            } else if !battery.isCharging && battery.level > 0 && battery.level <= 20 && !lastLowBatteryAlerted {
                lastLowBatteryAlerted = true
                emitHUD(
                    kind: .power,
                    title: "低电量 \(battery.level)%",
                    value: Double(battery.level) / 100.0,
                    symbolName: "battery.25"
                )
            } else if battery.isCharging || battery.level > 22 {
                lastLowBatteryAlerted = false
            }
        }
    }

    private func suppressInputSourceHUD(for duration: TimeInterval) {
        suppressInputHUDUntil = max(suppressInputHUDUntil, Date().addingTimeInterval(duration))
    }

    private func handleInputSourceChanged() {
        refresh(emitChanges: true)
    }

    private func emitHUD(kind: SystemHUDKind, title: String, value: Double?, symbolName: String) {
        let item = SystemHUDItem(
            id: UUID(),
            kind: kind,
            title: title,
            value: value,
            symbolName: symbolName,
            timestamp: Date()
        )
        recentHUDs.insert(item, at: 0)
        if recentHUDs.count > maxRecentHUDs {
            recentHUDs.removeLast(recentHUDs.count - maxRecentHUDs)
        }
        onHUD?(item)
    }

    private func symbolForVolume(_ volume: Double) -> String {
        if volume <= 0.01 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func symbolForOutputDevice(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods") { return "airpodspro" }
        if lower.contains("headphone") || lower.contains("耳机") || lower.contains("beats") { return "headphones" }
        if lower.contains("display") || lower.contains("monitor") || lower.contains("hdmi") { return "display" }
        return "hifispeaker.fill"
    }

    // MARK: - CoreAudio

    private func defaultOutputDeviceID() -> AudioObjectID? {
        var deviceId = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceId
        )
        guard status == noErr, deviceId != kAudioObjectUnknown else { return nil }
        return deviceId
    }

    private func readVolume(deviceId: AudioObjectID) -> Double {
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        if AudioObjectHasProperty(deviceId, &address) {
            let status = AudioObjectGetPropertyData(deviceId, &address, 0, nil, &size, &volume)
            if status == noErr {
                return min(1.0, max(0.0, Double(volume)))
            }
        }

        // Fallback to channel 1 / 2 average.
        var sum: Double = 0
        var count: Double = 0
        for channel: UInt32 in [1, 2] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: channel
            )
            if AudioObjectHasProperty(deviceId, &chAddr) {
                var chVol: Float32 = 0
                var chSize = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectGetPropertyData(deviceId, &chAddr, 0, nil, &chSize, &chVol) == noErr {
                    sum += Double(chVol)
                    count += 1
                }
            }
        }
        return count > 0 ? min(1.0, max(0.0, sum / count)) : snapshot.volume
    }

    private func readMute(deviceId: AudioObjectID) -> Bool {
        var mute: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceId, &address) else { return false }
        let status = AudioObjectGetPropertyData(deviceId, &address, 0, nil, &size, &mute)
        return status == noErr && mute != 0
    }

    private func readDeviceName(deviceId: AudioObjectID) -> String {
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(deviceId, &address, 0, nil, &size, &cfName)
        guard status == noErr, let name = cfName?.takeRetainedValue() as String?, !name.isEmpty else {
            return "扬声器"
        }
        return name
    }

    // MARK: - Carbon Input Source

    private func readCurrentInputSourceName() -> String {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return snapshot.inputSourceName
        }
        if let rawPtr = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) {
            let name = Unmanaged<CFString>.fromOpaque(rawPtr).takeUnretainedValue() as String
            if !name.isEmpty {
                return name
            }
        }
        return snapshot.inputSourceName
    }

    // MARK: - IOKit Power

    private func readBatteryStatus() -> (level: Int, isCharging: Bool, hasBattery: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              !sources.isEmpty else {
            return (0, false, false)
        }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            guard let type = description[kIOPSTypeKey as String] as? String,
                  type == (kIOPSInternalBatteryType as String) else {
                continue
            }

            let currentCapacity = description[kIOPSCurrentCapacityKey as String] as? Int ?? 0
            let maxCapacity = description[kIOPSMaxCapacityKey as String] as? Int ?? 100
            let level = maxCapacity > 0
                ? min(100, max(0, Int((Double(currentCapacity) / Double(maxCapacity) * 100.0).rounded())))
                : 0
            let isCharging = (description[kIOPSIsChargingKey as String] as? Bool) ?? false
            return (level, isCharging, true)
        }

        return (0, false, false)
    }

    // MARK: - CPU, Memory, Storage, Battery Extras, Network (Public APIs)

    private func readCPUBreakdown() -> (total: Double, system: Double, user: Double) {
        var processorCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &processorCount,
            &cpuInfo,
            &numCPUInfo
        )

        guard result == KERN_SUCCESS, let info = cpuInfo else {
            return (snapshot.cpuUsage, snapshot.cpuSystem, snapshot.cpuUser)
        }

        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        let coreCount = Int(processorCount)
        let stateCount = Int(CPU_STATE_MAX)
        var currentTicks = [UInt64](repeating: 0, count: coreCount * stateCount)

        for core in 0..<coreCount {
            let base = core * stateCount
            for state in 0..<stateCount {
                let raw = info[base + state]
                currentTicks[base + state] = UInt64(bitPattern: Int64(raw)) & 0xFFFF_FFFF
            }
        }

        defer {
            previousCPUTicks = currentTicks
        }

        guard let previous = previousCPUTicks, previous.count == currentTicks.count else {
            return (snapshot.cpuUsage, snapshot.cpuSystem, snapshot.cpuUser)
        }

        var userDelta: Double = 0
        var systemDelta: Double = 0
        var totalDelta: Double = 0

        for core in 0..<coreCount {
            let base = core * stateCount
            let user = tickDelta(currentTicks[base + Int(CPU_STATE_USER)], previous[base + Int(CPU_STATE_USER)])
            let system = tickDelta(currentTicks[base + Int(CPU_STATE_SYSTEM)], previous[base + Int(CPU_STATE_SYSTEM)])
            let nice = tickDelta(currentTicks[base + Int(CPU_STATE_NICE)], previous[base + Int(CPU_STATE_NICE)])
            let idle = tickDelta(currentTicks[base + Int(CPU_STATE_IDLE)], previous[base + Int(CPU_STATE_IDLE)])

            let activeUser = user + nice
            userDelta += Double(activeUser)
            systemDelta += Double(system)
            totalDelta += Double(activeUser + system + idle)
        }

        guard totalDelta > 0 else {
            return (snapshot.cpuUsage, snapshot.cpuSystem, snapshot.cpuUser)
        }

        let sysRatio = min(1.0, max(0.0, systemDelta / totalDelta))
        let usrRatio = min(1.0, max(0.0, userDelta / totalDelta))
        let totRatio = min(1.0, max(0.0, sysRatio + usrRatio))
        return (totRatio, sysRatio, usrRatio)
    }

    private func tickDelta(_ current: UInt64, _ previous: UInt64) -> UInt64 {
        current >= previous ? (current - previous) : 0
    }

    private func readMemoryBreakdown() -> (usedGB: Double, totalGB: Double, appGB: Double, wiredGB: Double, compressedGB: Double, pressure: Double) {
        let totalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )

        let kr = withUnsafeMutablePointer(to: &vmStats) { statsPtr in
            statsPtr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else {
            return (
                snapshot.memoryUsedGB,
                totalGB,
                snapshot.memoryAppGB,
                snapshot.memoryWiredGB,
                snapshot.memoryCompressedGB,
                snapshot.memoryPressure
            )
        }

        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let bytesPerGB = 1_073_741_824.0
        let pageBytes = Double(pageSize)

        let appPages = vmStats.internal_page_count >= vmStats.purgeable_count
            ? (vmStats.internal_page_count - vmStats.purgeable_count)
            : 0
        let appGB = max(0, Double(appPages) * pageBytes / bytesPerGB)
        let wiredGB = max(0, Double(vmStats.wire_count) * pageBytes / bytesPerGB)
        let compressedGB = max(0, Double(vmStats.compressor_page_count) * pageBytes / bytesPerGB)
        let usedGB = min(totalGB, max(0, appGB + wiredGB + compressedGB))
        let pressure = totalGB > 0 ? min(1.0, max(0.0, usedGB / totalGB)) : 0

        return (usedGB, totalGB, appGB, wiredGB, compressedGB, pressure)
    }

    private func readStorageUsage() -> (usedGB: Double, totalGB: Double) {
        let rootURL = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]

        guard let values = try? rootURL.resourceValues(forKeys: keys),
              let totalBytes = values.volumeTotalCapacity,
              totalBytes > 0 else {
            return (snapshot.storageUsedGB, snapshot.storageTotalGB)
        }

        let availableBytes: Int64
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            availableBytes = important
        } else {
            availableBytes = Int64(values.volumeAvailableCapacity ?? 0)
        }

        let usedBytes = max(0, Int64(totalBytes) - availableBytes)
        let bytesPerGB = 1_000_000_000.0
        return (Double(usedBytes) / bytesPerGB, Double(totalBytes) / bytesPerGB)
    }

    private func readBatteryExtras() -> (maxCapacityPercent: Int?, cycleCount: Int?, temperatureC: Double?) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else {
            return (nil, nil, nil)
        }
        defer {
            IOObjectRelease(service)
        }

        func readInt(_ key: String) -> Int? {
            guard let cfVal = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
                return nil
            }
            if let num = cfVal as? NSNumber {
                return num.intValue
            }
            return nil
        }

        let cycleCount = readInt("CycleCount")
        let designCapacity = readInt("DesignCapacity")
        let nominalCapacity = readInt("NominalChargeCapacity") ?? readInt("AppleRawMaxCapacity")
        let rawMaxCapacity = readInt("MaxCapacity")
        let temperatureC: Double? = readInt("Temperature").flatMap { raw in
            let celsius = Double(raw) / 100.0
            return (celsius > 0 && celsius < 95) ? celsius : nil
        }

        var healthPercent: Int?
        if let design = designCapacity, design > 100, let nominal = nominalCapacity, nominal > 0 {
            healthPercent = min(100, max(0, Int((Double(nominal) / Double(design) * 100.0).rounded())))
        } else if let maxCap = rawMaxCapacity, maxCap > 0 && maxCap <= 100 {
            healthPercent = maxCap
        }

        return (healthPercent, cycleCount, temperatureC)
    }

    private func readNetworkSpeed(now: Date) -> (uploadKBps: Double, downloadKBps: Double, localIP: String?) {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return (0, 0, snapshot.localIPAddress)
        }
        defer {
            freeifaddrs(ifaddrPointer)
        }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var primaryIP: String?
        var fallbackIP: String?

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let addr = cursor {
            defer { cursor = addr.pointee.ifa_next }

            guard let sa = addr.pointee.ifa_addr else { continue }
            let family = sa.pointee.sa_family
            let name = String(cString: addr.pointee.ifa_name)
            // Skip loopback and virtual tunnel/peer-to-peer interfaces to avoid double-counting VPN traffic.
            if name == "lo0"
                || name.hasPrefix("utun")
                || name.hasPrefix("ppp")
                || name.hasPrefix("ipsec")
                || name.hasPrefix("awdl")
                || name.hasPrefix("llw")
                || name.hasPrefix("bridge") {
                continue
            }

            if family == UInt8(AF_LINK) {
                guard let dataPtr = addr.pointee.ifa_data else { continue }
                let networkData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                totalIn &+= UInt64(networkData.ifi_ibytes)
                totalOut &+= UInt64(networkData.ifi_obytes)
            } else if family == UInt8(AF_INET) && name.hasPrefix("en") && primaryIP == nil {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    sa,
                    socklen_t(sa.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: hostname)
                    if !ip.isEmpty && !ip.hasPrefix("169.254.") {
                        if name == "en0" {
                            primaryIP = ip
                        } else if fallbackIP == nil {
                            fallbackIP = ip
                        }
                    }
                }
            }
        }

        let resolvedIP = primaryIP ?? fallbackIP

        defer {
            previousNetworkBytes = (totalIn, totalOut)
            lastNetworkSampleTime = now
        }

        guard let previous = previousNetworkBytes, let prevTime = lastNetworkSampleTime else {
            return (0, 0, resolvedIP)
        }

        let elapsed = now.timeIntervalSince(prevTime)
        guard elapsed > 0.1 else {
            return (snapshot.networkUploadKBps, snapshot.networkDownloadKBps, resolvedIP)
        }

        let inDelta = tickDelta(totalIn, previous.inBytes)
        let outDelta = tickDelta(totalOut, previous.outBytes)

        let downKBps = (Double(inDelta) / 1024.0) / elapsed
        let upKBps = (Double(outDelta) / 1024.0) / elapsed
        return (max(0, upKBps), max(0, downKBps), resolvedIP)
    }
}
