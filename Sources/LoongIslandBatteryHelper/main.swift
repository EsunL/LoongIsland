import BatteryShared
import Darwin
import Foundation
import Security

final class BatteryHelperService: NSObject, BatteryHelperXPCProtocol {
    private let smc: SMCClient
    private let encoder = JSONEncoder()

    init(smc: SMCClient) {
        self.smc = smc
    }

    func getStatus(reply: @escaping (Data?) -> Void) {
        let status = smc.currentStatus()
        reply(try? encoder.encode(status))
    }

    func setChargingAllowed(_ allowed: Bool, reply: @escaping (Bool, String?) -> Void) {
        let result = smc.setChargingAllowed(allowed)
        reply(result.0, result.1)
    }

    func setForceDischarge(_ enabled: Bool, reply: @escaping (Bool, String?) -> Void) {
        let result = smc.setForceDischarge(enabled)
        reply(result.0, result.1)
    }

    func restoreDefaultCharging(reply: @escaping (Bool, String?) -> Void) {
        let result = smc.restoreDefaultCharging()
        reply(result.0, result.1)
    }
}

final class HelperListenerDelegate: NSObject, NSXPCListenerDelegate {
    private let service: BatteryHelperService

    init(service: BatteryHelperService) {
        self.service = service
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        // Fail-closed verification: require both the canonical /Applications executable path
        // and a valid code signature whose CDHash matches the LaunchDaemon plist pinned at install time.
        let pid = newConnection.processIdentifier
        guard Self.isAuthorizedClient(pid: pid) else {
            let path = Self.executablePath(for: pid) ?? "<unknown>"
            NSLog("[LoongIslandBatteryHelper] Rejected unauthorized XPC connection from pid=%d path=%@", pid, path)
            return false
        }

        newConnection.exportedInterface = NSXPCInterface(with: BatteryHelperXPCProtocol.self)
        newConnection.exportedObject = service
        newConnection.resume()
        return true
    }

    private static let allowedAppBinary = "/Applications/LoongIsland.app/Contents/MacOS/LoongIsland"
    private static let allowedCDHash: String? = {
        let raw = ProcessInfo.processInfo.environment["LOONGISLAND_ALLOWED_CDHASH"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard let raw, !raw.isEmpty else { return nil }
        return raw
    }()

    private static func isAuthorizedClient(pid: pid_t) -> Bool {
        guard pid > 0,
              let expectedHash = allowedCDHash,
              let rawPath = executablePath(for: pid) else {
            return false
        }

        let resolvedPath = URL(fileURLWithPath: rawPath).resolvingSymlinksInPath().path
        guard resolvedPath == allowedAppBinary else {
            return false
        }

        guard let peerHash = signingCDHash(for: pid) else {
            return false
        }

        return peerHash == expectedHash
    }

    private static func signingCDHash(for pid: pid_t) -> String? {
        let attrs = [kSecGuestAttributePid: NSNumber(value: pid)] as CFDictionary
        var guestCode: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &guestCode) == errSecSuccess,
              let code = guestCode else {
            return nil
        }

        guard SecCodeCheckValidity(code, [], nil) == errSecSuccess else {
            return nil
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let sCode = staticCode else {
            return nil
        }

        var infoCF: CFDictionary?
        guard SecCodeCopySigningInformation(sCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let uniqueData = info[kSecCodeInfoUnique as String] as? Data else {
            return nil
        }

        return uniqueData.map { String(format: "%02x", $0) }.joined()
    }

    private static func executablePath(for pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }
}

let smcClient = SMCClient()
let service = BatteryHelperService(smc: smcClient)
let delegate = HelperListenerDelegate(service: service)

// Always restore default charging before exiting on SIGTERM/SIGINT so the Mac is never stuck capped.
let signalQueue = DispatchQueue(label: "com.loongclaw.island.batteryhelper.signals")
let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: signalQueue)
let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: signalQueue)
signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)

let shutdownHandler: () -> Void = {
    _ = smcClient.restoreDefaultCharging()
    exit(0)
}
termSource.setEventHandler(handler: shutdownHandler)
intSource.setEventHandler(handler: shutdownHandler)
termSource.resume()
intSource.resume()

let listener = NSXPCListener(machServiceName: kBatteryHelperMachService)
listener.delegate = delegate
listener.resume()

RunLoop.current.run()
