import CoreGraphics
import Foundation

enum IslandExpansionState: String, CaseIterable {
    case collapsed
    case hover
    case expanded
}

enum IslandTab: String, CaseIterable, Identifiable {
    case agent
    case media
    case hud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agent:
            return "任务"
        case .media:
            return "媒体"
        case .hud:
            return "系统"
        }
    }

    var systemImage: String {
        switch self {
        case .agent:
            return "sparkles"
        case .media:
            return "music.note"
        case .hud:
            return "slider.horizontal.3"
        }
    }
}

enum AgentTaskState: String, Codable, Equatable {
    case running
    case done
    case error
    case idle
}

struct AgentActivity: Identifiable, Equatable, Codable {
    var id: String
    var source: String
    var title: String
    var detail: String
    var state: AgentTaskState
    var progress: Double?
    var updatedAt: Date
    var appBundleId: String?
}

struct ActiveDevApp: Identifiable, Equatable {
    var id: String
    var name: String
    var bundleId: String
    var isActive: Bool
}

struct NowPlayingInfo: Equatable {
    var title: String
    var artist: String
    var album: String
    var isPlaying: Bool
    var duration: TimeInterval
    var elapsed: TimeInterval
    var sourceApp: String
    var appBundleId: String?
}

enum SystemHUDKind: String, Equatable {
    case volume
    case mute
    case inputSource
    case audioOutput
    case power
    case desktop
    case battery
}

enum BatteryPowerState: String, Equatable {
    case charging
    case bypassAC
    case discharging
}

struct BatteryTelemetry: Equatable {
    var percent: Int
    var isExternalConnected: Bool
    var isCharging: Bool
    var amperageMA: Int
    var voltageMV: Int
    var cycleCount: Int?
    var designCapacityMAh: Int?
    var nominalMaxCapacityMAh: Int?
    var rawMaxCapacityMAh: Int?
    var healthPercent: Int?
    var temperatureC: Double?
    var systemLoadW: Double?
    var systemPowerInW: Double?
    var batteryPowerW: Double?
    var adapterWatts: Int?
    var adapterName: String?
    var powerState: BatteryPowerState
}

enum HelperInstallState: Equatable {
    case notInstalled
    case awaitingApproval
    case ready
    case unsupported(String)
    case failed(String)
}

enum ChargeLimitStatus: Equatable {
    case disabled
    case idleReadOnly
    case chargingAllowed
    case limitedBypass
    case dischargingToLimit
    case toppingUp
    case verifying(String)
    case conflictBlocked([String])
    case error(String)
}

struct AudioOutputDevice: Identifiable, Equatable {
    var id: UInt32
    var name: String
    var isDefault: Bool
}

struct SystemHUDItem: Identifiable, Equatable {
    var id: UUID
    var kind: SystemHUDKind
    var title: String
    var value: Double?
    var symbolName: String
    var timestamp: Date
}

struct SystemSnapshot: Equatable {
    var volume: Double
    var isMuted: Bool
    var outputDeviceName: String
    var inputSourceName: String
    var batteryLevel: Int
    var isCharging: Bool
    var hasBattery: Bool
    var cpuUsage: Double = 0
    var cpuSystem: Double = 0
    var cpuUser: Double = 0
    var cpuHistory: [Double] = []
    var memoryUsedGB: Double = 0
    var memoryTotalGB: Double = 0
    var memoryAppGB: Double = 0
    var memoryWiredGB: Double = 0
    var memoryCompressedGB: Double = 0
    var memoryPressure: Double = 0
    var storageUsedGB: Double = 0
    var storageTotalGB: Double = 0
    var batteryMaxCapacity: Int? = nil
    var batteryCycleCount: Int? = nil
    var batteryTemperatureC: Double? = nil
    var networkUploadKBps: Double = 0
    var networkDownloadKBps: Double = 0
    var localIPAddress: String? = nil
    var isDesktopHidden: Bool = false
    var batteryTelemetry: BatteryTelemetry? = nil
}

enum IdleIndicatorStyle: String, CaseIterable, Identifiable {
    case field
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .field:
            return "粒子场"
        case .off:
            return "隐藏"
        }
    }

    var systemImage: String {
        switch self {
        case .field:
            return "sparkles"
        case .off:
            return "eye.slash"
        }
    }
}

struct NotchMetrics: Equatable {
    var hasNotch: Bool
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    var screenFrame: CGRect
    var topInset: CGFloat
}
