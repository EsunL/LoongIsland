import Foundation
import IOKit

enum BatteryTelemetryService {
    /// Reads full live battery telemetry from `AppleSmartBattery` via public IORegistry APIs.
    /// Correctly handles signed 64-bit two's-complement `NSNumber` values (e.g., negative `Amperage`
    /// and `PowerTelemetryData.BatteryPower` returned as large unsigned 64-bit values on Apple Silicon).
    static func readTelemetry() -> BatteryTelemetry? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer {
            IOObjectRelease(service)
        }

        var rawProperties: Unmanaged<CFMutableDictionary>?
        let status = IORegistryEntryCreateCFProperties(service, &rawProperties, kCFAllocatorDefault, 0)
        guard status == KERN_SUCCESS,
              let dict = rawProperties?.takeRetainedValue() as? [String: Any] else {
            return nil
        }

        let currentCapacity = readSignedInt(dict["CurrentCapacity"])
        let maxCapacity = readSignedInt(dict["MaxCapacity"])
        let percent: Int
        if let cur = currentCapacity, let maxCap = maxCapacity, maxCap > 0 {
            percent = min(100, max(0, Int((Double(cur) / Double(maxCap) * 100.0).rounded())))
        } else if let cur = currentCapacity {
            percent = min(100, max(0, cur))
        } else {
            return nil
        }

        let isExternalConnected = (dict["ExternalConnected"] as? Bool) ?? false
        let isCharging = (dict["IsCharging"] as? Bool) ?? false
        let amperageMA = readSignedInt(dict["Amperage"]) ?? readSignedInt(dict["InstantAmperage"]) ?? 0
        let voltageMV = readSignedInt(dict["Voltage"]) ?? 0
        let cycleCount = readSignedInt(dict["CycleCount"])

        let designCapacityMAh = readSignedInt(dict["DesignCapacity"])
        let nominalMaxCapacityMAh = readSignedInt(dict["NominalChargeCapacity"])
        let rawMaxCapacityMAh = readSignedInt(dict["AppleRawMaxCapacity"])

        let healthPercent: Int?
        if let design = designCapacityMAh, design > 100,
           let nominal = (nominalMaxCapacityMAh ?? rawMaxCapacityMAh), nominal > 0 {
            healthPercent = min(100, max(0, Int((Double(nominal) / Double(design) * 100.0).rounded())))
        } else if let maxCap = maxCapacity, maxCap > 0 && maxCap <= 100 {
            healthPercent = maxCap
        } else {
            healthPercent = nil
        }

        let temperatureC: Double? = readSignedInt(dict["Temperature"]).flatMap { raw in
            let celsius = Double(raw) / 100.0
            return (celsius > 0 && celsius < 95) ? celsius : nil
        }

        var systemLoadW: Double?
        var systemPowerInW: Double?
        var batteryPowerW: Double?
        if let telemetryDict = dict["PowerTelemetryData"] as? [String: Any] {
            if let loadMW = readSignedInt(telemetryDict["SystemLoad"]) {
                systemLoadW = Double(loadMW) / 1000.0
            }
            if let inMW = readSignedInt(telemetryDict["SystemPowerIn"]) {
                systemPowerInW = Double(inMW) / 1000.0
            }
            if let batMW = readSignedInt(telemetryDict["BatteryPower"]) {
                batteryPowerW = Double(batMW) / 1000.0
            }
        }

        // Fallback battery power estimate from V * I when PowerTelemetryData omits it.
        if batteryPowerW == nil && voltageMV > 0 {
            batteryPowerW = (Double(voltageMV) * Double(amperageMA)) / 1_000_000.0
        }

        var adapterWatts: Int?
        var adapterName: String?
        if let adapterDict = dict["AdapterDetails"] as? [String: Any] {
            if let watts = readSignedInt(adapterDict["Watts"]), watts > 0 {
                adapterWatts = watts
            }
            if let name = adapterDict["Name"] as? String {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    adapterName = trimmed
                }
            }
        }

        let powerState: BatteryPowerState
        if isCharging {
            powerState = .charging
        } else if isExternalConnected {
            // External adapter connected and not charging: treat sustained negative flow as discharging.
            if let batW = batteryPowerW, batW < -1.0 {
                powerState = .discharging
            } else if amperageMA < -100 {
                powerState = .discharging
            } else {
                powerState = .bypassAC
            }
        } else {
            powerState = .discharging
        }

        return BatteryTelemetry(
            percent: percent,
            isExternalConnected: isExternalConnected,
            isCharging: isCharging,
            amperageMA: amperageMA,
            voltageMV: voltageMV,
            cycleCount: cycleCount,
            designCapacityMAh: designCapacityMAh,
            nominalMaxCapacityMAh: nominalMaxCapacityMAh,
            rawMaxCapacityMAh: rawMaxCapacityMAh,
            healthPercent: healthPercent,
            temperatureC: temperatureC,
            systemLoadW: systemLoadW,
            systemPowerInW: systemPowerInW,
            batteryPowerW: batteryPowerW,
            adapterWatts: adapterWatts,
            adapterName: adapterName,
            powerState: powerState
        )
    }

    /// Converts an IORegistry numeric value safely into signed `Int`, preserving two's-complement
    /// negative values when AppleSilicon stores signed integers as unsigned 64-bit `NSNumber`s.
    static func readSignedInt(_ value: Any?) -> Int? {
        guard let value else { return nil }
        if let num = value as? NSNumber {
            let signed64 = Int64(bitPattern: num.uint64Value)
            return Int(exactly: signed64)
        }
        if let i = value as? Int {
            return i
        }
        if let i64 = value as? Int64 {
            return Int(exactly: i64)
        }
        if let u64 = value as? UInt64 {
            return Int(exactly: Int64(bitPattern: u64))
        }
        return nil
    }
}
