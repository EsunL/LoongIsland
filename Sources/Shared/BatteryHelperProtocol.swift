import Foundation

public let kBatteryHelperMachService = "com.loongclaw.island.batteryhelper"

@objc public protocol BatteryHelperXPCProtocol {
    func getStatus(reply: @escaping (Data?) -> Void)
    func setChargingAllowed(_ allowed: Bool, reply: @escaping (Bool, String?) -> Void)
    func setForceDischarge(_ enabled: Bool, reply: @escaping (Bool, String?) -> Void)
    func restoreDefaultCharging(reply: @escaping (Bool, String?) -> Void)
}

public struct SMCHelperStatus: Codable, Equatable {
    public var chipModel: String
    public var chargeControlKeys: [String]
    public var dischargeControlKeys: [String]
    public var supportsChargeLimit: Bool
    public var supportsDischarge: Bool
    public var chargingAllowed: Bool?
    public var forceDischargeEnabled: Bool?
    public var lastError: String?

    public init(
        chipModel: String,
        chargeControlKeys: [String],
        dischargeControlKeys: [String],
        supportsChargeLimit: Bool,
        supportsDischarge: Bool,
        chargingAllowed: Bool?,
        forceDischargeEnabled: Bool?,
        lastError: String?
    ) {
        self.chipModel = chipModel
        self.chargeControlKeys = chargeControlKeys
        self.dischargeControlKeys = dischargeControlKeys
        self.supportsChargeLimit = supportsChargeLimit
        self.supportsDischarge = supportsDischarge
        self.chargingAllowed = chargingAllowed
        self.forceDischargeEnabled = forceDischargeEnabled
        self.lastError = lastError
    }
}
