import BatteryShared
import Foundation
import ServiceManagement

enum SMCHelperError: LocalizedError {
    case connectionFailed(String)
    case remoteError(String)
    case invalidPayload

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let msg): return msg
        case .remoteError(let msg): return msg
        case .invalidPayload: return "Helper 返回了无效的数据格式"
        }
    }
}

/// Manages `SMAppService` registration and privileged XPC calls to `LoongIslandBatteryHelper`.
final class SMCHelperClient {
    static let daemonPlistName = "com.loongclaw.island.batteryhelper.plist"
    static let installedHelperPath = "/Library/PrivilegedHelperTools/com.loongclaw.island.batteryhelper"
    static let installedPlistPath = "/Library/LaunchDaemons/com.loongclaw.island.batteryhelper.plist"

    private let service: SMAppService

    init() {
        self.service = SMAppService.daemon(plistName: Self.daemonPlistName)
    }

    var isStandaloneDaemonInstalled: Bool {
        FileManager.default.fileExists(atPath: Self.installedHelperPath)
    }

    var isBundledPlistPresent: Bool {
        let plistURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LaunchDaemons/\(Self.daemonPlistName)")
        return FileManager.default.fileExists(atPath: plistURL.path)
    }

    func currentRegistrationState() -> HelperInstallState {
        if isStandaloneDaemonInstalled {
            return .ready
        }

        switch service.status {
        case .enabled:
            return .ready
        case .requiresApproval:
            return .awaitingApproval
        case .notRegistered:
            return .notInstalled
        case .notFound:
            if isBundledPlistPresent {
                return .unsupported("当前为本地 ad-hoc 签名，macOS 15 不允许 SMAppService 自动注册；请运行 scripts/install_battery_helper.sh 安装本机 Helper")
            }
            return .unsupported("应用包中未找到 Battery Helper 描述文件")
        @unknown default:
            return .failed("未知的 SMAppService 状态")
        }
    }

    func install() -> HelperInstallState {
        if isStandaloneDaemonInstalled {
            return .ready
        }

        do {
            try service.register()
            return currentRegistrationState()
        } catch {
            let nsError = error as NSError
            if nsError.domain == "SMAppServiceErrorDomain" && nsError.code == 1 {
                return .awaitingApproval
            }
            let message = localizedInstallError(nsError)
            return .failed(message)
        }
    }

    func uninstall() async -> HelperInstallState {
        if isStandaloneDaemonInstalled {
            return .failed("当前为本机 LaunchDaemon 安装模式，请在终端运行 bash scripts/uninstall_battery_helper.sh 卸载并恢复默认充电")
        }

        do {
            try await service.unregister()
            return currentRegistrationState()
        } catch {
            let nsError = error as NSError
            return .failed("卸载 Helper 失败：\(nsError.localizedDescription)")
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    // MARK: - XPC Calls

    func fetchStatus() async -> Result<SMCHelperStatus, SMCHelperError> {
        await callHelper { proxy, finish in
            proxy.getStatus { data in
                guard let data else {
                    finish(.failure(.invalidPayload))
                    return
                }
                do {
                    let status = try JSONDecoder().decode(SMCHelperStatus.self, from: data)
                    finish(.success(status))
                } catch {
                    finish(.failure(.invalidPayload))
                }
            }
        }
    }

    func setChargingAllowed(_ allowed: Bool) async -> Result<Void, SMCHelperError> {
        await callHelper { proxy, finish in
            proxy.setChargingAllowed(allowed) { ok, errorMessage in
                if ok {
                    finish(.success(()))
                } else {
                    finish(.failure(.remoteError(errorMessage ?? "设置充电状态失败")))
                }
            }
        }
    }

    func setForceDischarge(_ enabled: Bool) async -> Result<Void, SMCHelperError> {
        await callHelper { proxy, finish in
            proxy.setForceDischarge(enabled) { ok, errorMessage in
                if ok {
                    finish(.success(()))
                } else {
                    finish(.failure(.remoteError(errorMessage ?? "设置强制放电状态失败")))
                }
            }
        }
    }

    func restoreDefaultCharging() async -> Result<Void, SMCHelperError> {
        await callHelper { proxy, finish in
            proxy.restoreDefaultCharging { ok, errorMessage in
                if ok {
                    finish(.success(()))
                } else {
                    finish(.failure(.remoteError(errorMessage ?? "恢复默认充电失败")))
                }
            }
        }
    }

    /// Best-effort synchronous restore used on app termination so the XPC reply finishes
    /// before the process exits (capped by a short timeout so quit never hangs).
    func restoreDefaultChargingFireAndForget(timeout: TimeInterval = 1.5) {
        let semaphore = DispatchSemaphore(value: 0)
        let connection = makeConnection()
        let finishOnce = ResumeOnce<Void> {
            connection.invalidate()
            semaphore.signal()
        }

        connection.interruptionHandler = { finishOnce.finish(()) }
        connection.invalidationHandler = { finishOnce.finish(()) }
        connection.resume()

        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in
            finishOnce.finish(())
        }) as? BatteryHelperXPCProtocol else {
            finishOnce.finish(())
            return
        }

        proxy.restoreDefaultCharging { _, _ in
            finishOnce.finish(())
        }

        _ = semaphore.wait(timeout: .now() + timeout)
    }

    // MARK: - Private

    private func makeConnection() -> NSXPCConnection {
        let connection = NSXPCConnection(
            machServiceName: kBatteryHelperMachService,
            options: .privileged
        )
        connection.remoteObjectInterface = NSXPCInterface(with: BatteryHelperXPCProtocol.self)
        return connection
    }

    private func callHelper<T>(
        _ body: @escaping (BatteryHelperXPCProtocol, @escaping (Result<T, SMCHelperError>) -> Void) -> Void
    ) async -> Result<T, SMCHelperError> {
        await withCheckedContinuation { continuation in
            let connection = makeConnection()
            let guardBox = ResumeOnce<Result<T, SMCHelperError>> { result in
                connection.invalidate()
                continuation.resume(returning: result)
            }

            connection.interruptionHandler = {
                guardBox.finish(.failure(.connectionFailed("与 Battery Helper 的连接中断")))
            }
            connection.invalidationHandler = {
                guardBox.finish(.failure(.connectionFailed("无法连接到 Battery Helper（请确认已在系统设置批准）")))
            }
            connection.resume()

            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
                guardBox.finish(.failure(.connectionFailed("XPC 调用失败：\(error.localizedDescription)")))
            }) as? BatteryHelperXPCProtocol else {
                guardBox.finish(.failure(.connectionFailed("无法创建 Helper XPC 代理")))
                return
            }

            body(proxy) { result in
                guardBox.finish(result)
            }
        }
    }

    private func localizedInstallError(_ error: NSError) -> String {
        let desc = error.localizedDescription
        if desc.localizedCaseInsensitiveContains("signature") ||
            desc.localizedCaseInsensitiveContains("codesign") ||
            desc.localizedCaseInsensitiveContains("not permitted") {
            return "当前为 ad-hoc 签名构建，macOS 可能拒绝注册特权 Helper（\(desc)）。建议先使用只读遥测模式，或使用 Apple Developer ID 签名后重试。"
        }
        return "注册 Helper 失败：\(desc)"
    }
}

private final class ResumeOnce<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false
    private let handler: (Value) -> Void

    init(_ handler: @escaping (Value) -> Void) {
        self.handler = handler
    }

    func finish(_ value: Value) {
        lock.lock()
        guard !completed else {
            lock.unlock()
            return
        }
        completed = true
        lock.unlock()
        handler(value)
    }
}
