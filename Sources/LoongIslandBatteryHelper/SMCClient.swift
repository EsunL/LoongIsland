import BatteryShared
import Foundation
import IOKit

/// Original Swift AppleSMC IOKit client for macOS Apple Silicon battery control.
/// Uses strictly read-only probing on startup; never writes until explicitly requested.
final class SMCClient {
    private static let smcUserClientSelector: UInt32 = 2
    private static let kSMCReadKey: UInt8 = 5
    private static let kSMCWriteKey: UInt8 = 6
    private static let kSMCGetKeyInfo: UInt8 = 9
    private static let commandBufferSize = 80

    private static let chargeKeyGroupA = ["CH0B", "CH0C"]
    private static let chargeKeyGroupB = ["CHTE"]
    private static let chargeKeyGroupC = ["CHIE"]
    private static let dischargeCandidateKeys = ["CH0I", "CH0J"]

    private var connection: io_connect_t = 0
    private var isOpen = false
    private var keySizeCache: [String: UInt32] = [:]

    private(set) var chargeControlKeys: [String] = []
    private(set) var dischargeControlKeys: [String] = []
    private(set) var chipModel: String = SMCClient.readChipModel()
    private(set) var lastError: String?

    init() {
        openIfNeeded()
        probeSupportedKeys()
    }

    deinit {
        close()
    }

    var supportsChargeLimit: Bool {
        !chargeControlKeys.isEmpty
    }

    var supportsDischarge: Bool {
        !dischargeControlKeys.isEmpty
    }

    func currentStatus() -> SMCHelperStatus {
        let chargingAllowed = readChargingAllowed()
        let forceDischarge = readForceDischargeEnabled()
        return SMCHelperStatus(
            chipModel: chipModel,
            chargeControlKeys: chargeControlKeys,
            dischargeControlKeys: dischargeControlKeys,
            supportsChargeLimit: supportsChargeLimit,
            supportsDischarge: supportsDischarge,
            chargingAllowed: chargingAllowed,
            forceDischargeEnabled: forceDischarge,
            lastError: lastError
        )
    }

    func setChargingAllowed(_ allowed: Bool) -> (Bool, String?) {
        guard openIfNeeded() else {
            return (false, lastError ?? "无法连接 AppleSMC")
        }
        guard !chargeControlKeys.isEmpty else {
            let msg = "当前芯片未检测到可用的充电控制键"
            lastError = msg
            return (false, msg)
        }

        for key in chargeControlKeys {
            guard let size = keySizeCache[key] else { continue }
            let targetBytes: [UInt8]
            if key == "CHTE", size == 4 {
                targetBytes = allowed ? [0x00, 0x00, 0x00, 0x00] : [0x01, 0x00, 0x00, 0x00]
            } else if key == "CHIE", size == 1 {
                targetBytes = allowed ? [0x00] : [0x08]
            } else if size == 1 {
                targetBytes = allowed ? [0x00] : [0x02]
            } else {
                continue
            }

            let writeResult = writeKey(key, bytes: targetBytes)
            if !writeResult.ok {
                lastError = writeResult.error
                return (false, writeResult.error)
            }

            // Readback verification before claiming success.
            if let readback = readKey(key) {
                let matches = zip(targetBytes, readback).allSatisfy { $0 == $1 }
                if !matches {
                    let msg = "SMC 键 \(key) 回读校验不一致"
                    lastError = msg
                    return (false, msg)
                }
            }
        }

        lastError = nil
        return (true, nil)
    }

    func setForceDischarge(_ enabled: Bool) -> (Bool, String?) {
        guard openIfNeeded() else {
            return (false, lastError ?? "无法连接 AppleSMC")
        }
        guard !dischargeControlKeys.isEmpty else {
            let msg = "当前芯片未检测到可用的强制放电控制键"
            lastError = msg
            return (false, msg)
        }

        // On M3 (Mac15,12), firmware drives CH0J while CHIE=0x08 inhibits the adapter,
        // so clearing CH0J reads back non-zero. Skip until CHIE is restored to 0x00.
        if !enabled && chargeControlKeys.contains("CHIE") && readChargingAllowed() == false {
            lastError = nil
            return (true, nil)
        }

        for key in dischargeControlKeys {
            guard let size = keySizeCache[key], size == 1 else { continue }
            let targetBytes: [UInt8] = enabled ? [0x01] : [0x00]
            let writeResult = writeKey(key, bytes: targetBytes)
            if !writeResult.ok {
                lastError = writeResult.error
                return (false, writeResult.error)
            }

            if let readback = readKey(key), let first = readback.first, first != targetBytes[0] {
                let msg = "SMC 键 \(key) 放电状态回读校验不一致"
                lastError = msg
                return (false, msg)
            }
        }

        lastError = nil
        return (true, nil)
    }

    func restoreDefaultCharging() -> (Bool, String?) {
        var firstError: String?
        // Clear CHIE / charge inhibit FIRST so CH0J can reset cleanly on Mac15,12.
        if supportsChargeLimit {
            let chargeResult = setChargingAllowed(true)
            if !chargeResult.0 {
                firstError = chargeResult.1
            }
        }
        if supportsDischarge {
            let dischargeResult = setForceDischarge(false)
            if !dischargeResult.0 {
                firstError = firstError ?? dischargeResult.1
            }
        }
        if let firstError {
            lastError = firstError
            return (false, firstError)
        }
        lastError = nil
        return (true, nil)
    }

    // MARK: - Probing

    private func probeSupportedKeys() {
        chargeControlKeys = []
        dischargeControlKeys = []
        guard openIfNeeded() else { return }

        // Probe Group A: CH0B / CH0C (1-byte control keys)
        var foundGroupA: [String] = []
        for key in Self.chargeKeyGroupA {
            if let size = getKeySize(key), size == 1, readKey(key) != nil {
                foundGroupA.append(key)
            }
        }
        if !foundGroupA.isEmpty {
            chargeControlKeys = foundGroupA
        } else {
            // Probe Group B: CHTE (4-byte control key on newer Apple Silicon)
            var foundGroupB: [String] = []
            for key in Self.chargeKeyGroupB {
                if let size = getKeySize(key), size == 4, readKey(key) != nil {
                    foundGroupB.append(key)
                }
            }
            if !foundGroupB.isEmpty {
                chargeControlKeys = foundGroupB
            } else {
                // Probe Group C: CHIE (1-byte hex_ inhibit key on M3 Mac15,12; 0x00 allow, 0x08 inhibit)
                for key in Self.chargeKeyGroupC {
                    if let size = getKeySize(key), size == 1, readKey(key) != nil {
                        chargeControlKeys.append(key)
                    }
                }
            }
        }

        // Probe discharge keys: CH0I / CH0J (1-byte)
        for key in Self.dischargeCandidateKeys {
            if let size = getKeySize(key), size == 1, readKey(key) != nil {
                dischargeControlKeys.append(key)
            }
        }
    }

    private func readChargingAllowed() -> Bool? {
        guard let firstKey = chargeControlKeys.first,
              let bytes = readKey(firstKey) else { return nil }
        if firstKey == "CHTE", bytes.count >= 1 {
            return bytes[0] == 0x00
        }
        if firstKey == "CHIE", let first = bytes.first {
            return first == 0x00
        }
        if let first = bytes.first {
            return first == 0x00
        }
        return nil
    }

    private func readForceDischargeEnabled() -> Bool? {
        guard let firstKey = dischargeControlKeys.first,
              let bytes = readKey(firstKey),
              let first = bytes.first else { return nil }
        return first != 0x00
    }

    // MARK: - IOKit Connection & Low-Level ABI-Exact 80-Byte Buffer

    @discardableResult
    private func openIfNeeded() -> Bool {
        if isOpen { return true }

        guard let matching = IOServiceMatching("AppleSMC") else {
            lastError = "无法创建 AppleSMC 匹配字典"
            return false
        }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else {
            lastError = "未找到 AppleSMC 服务"
            return false
        }
        defer { IOObjectRelease(service) }

        let result = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard result == kIOReturnSuccess else {
            lastError = "打开 AppleSMC 失败 (0x\(String(result, radix: 16)))"
            return false
        }
        isOpen = true
        return true
    }

    private func close() {
        if isOpen {
            IOServiceClose(connection)
            connection = 0
            isOpen = false
        }
    }

    private func getKeySize(_ key: String) -> UInt32? {
        if let cached = keySizeCache[key] { return cached }
        guard let keyCode = Self.fourCharCode(key) else { return nil }

        var input = [UInt8](repeating: 0, count: Self.commandBufferSize)
        var output = [UInt8](repeating: 0, count: Self.commandBufferSize)
        Self.writeUInt32(keyCode, into: &input, at: 0)
        input[42] = Self.kSMCGetKeyInfo

        guard callSMC(input: input, output: &output) else { return nil }
        let size = Self.readUInt32(from: output, at: 28)
        guard size > 0 && size <= 32 else { return nil }
        keySizeCache[key] = size
        return size
    }

    private func readKey(_ key: String) -> [UInt8]? {
        guard let keyCode = Self.fourCharCode(key),
              let size = getKeySize(key) else { return nil }

        var input = [UInt8](repeating: 0, count: Self.commandBufferSize)
        var output = [UInt8](repeating: 0, count: Self.commandBufferSize)
        Self.writeUInt32(keyCode, into: &input, at: 0)
        Self.writeUInt32(size, into: &input, at: 28)
        input[42] = Self.kSMCReadKey

        guard callSMC(input: input, output: &output) else { return nil }
        return Array(output[48..<(48 + Int(size))])
    }

    private func writeKey(_ key: String, bytes: [UInt8]) -> (ok: Bool, error: String?) {
        guard let keyCode = Self.fourCharCode(key),
              let size = getKeySize(key) else {
            return (false, "SMC 键 \(key) 不可用")
        }
        guard bytes.count == Int(size) else {
            return (false, "SMC 键 \(key) 数据长度不匹配")
        }

        var input = [UInt8](repeating: 0, count: Self.commandBufferSize)
        var output = [UInt8](repeating: 0, count: Self.commandBufferSize)
        Self.writeUInt32(keyCode, into: &input, at: 0)
        Self.writeUInt32(size, into: &input, at: 28)
        input[42] = Self.kSMCWriteKey
        for (idx, value) in bytes.enumerated() {
            input[48 + idx] = value
        }

        let kr = invokeStructMethod(input: input, output: &output)
        if kr != kIOReturnSuccess {
            return (false, "写入 \(key) 失败 (0x\(String(kr, radix: 16)))，需要特权 Helper 权限")
        }
        let status = output[40]
        if status != 0 {
            return (false, "AppleSMC 拒绝写入 \(key) (result=0x\(String(status, radix: 16)))")
        }
        return (true, nil)
    }

    private func callSMC(input: [UInt8], output: inout [UInt8]) -> Bool {
        let kr = invokeStructMethod(input: input, output: &output)
        return kr == kIOReturnSuccess && output[40] == 0
    }

    private func invokeStructMethod(input: [UInt8], output: inout [UInt8]) -> kern_return_t {
        var outSize = output.count
        return input.withUnsafeBytes { inBuf in
            output.withUnsafeMutableBytes { outBuf in
                IOConnectCallStructMethod(
                    connection,
                    Self.smcUserClientSelector,
                    inBuf.baseAddress,
                    inBuf.count,
                    outBuf.baseAddress,
                    &outSize
                )
            }
        }
    }

    // MARK: - Helpers

    private static func fourCharCode(_ key: String) -> UInt32? {
        let utf8 = Array(key.utf8)
        guard utf8.count == 4 else { return nil }
        return (UInt32(utf8[0]) << 24)
            | (UInt32(utf8[1]) << 16)
            | (UInt32(utf8[2]) << 8)
            | UInt32(utf8[3])
    }

    private static func writeUInt32(_ value: UInt32, into buffer: inout [UInt8], at offset: Int) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { raw in
            for i in 0..<4 {
                buffer[offset + i] = raw[i]
            }
        }
    }

    private static func readUInt32(from buffer: [UInt8], at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        withUnsafeMutableBytes(of: &value) { raw in
            for i in 0..<4 {
                raw[i] = buffer[offset + i]
            }
        }
        return UInt32(littleEndian: value)
    }

    private static func readChipModel() -> String {
        var size: size_t = 0
        if sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 1 {
            var buffer = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 {
                return String(cString: buffer)
            }
        }
        return "Apple Silicon"
    }
}
