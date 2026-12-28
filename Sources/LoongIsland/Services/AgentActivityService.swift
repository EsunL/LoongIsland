import AppKit
import Foundation
import Network

@MainActor
final class AgentActivityService: ObservableObject {
    @Published var activities: [AgentActivity] = []
    @Published var runningDevApps: [ActiveDevApp] = []

    var onHighlight: ((AgentActivity) -> Void)?

    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "com.loongclaw.island.agent-http", qos: .utility)
    private var isStarted = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private let maxActivities = 20
    private let port: NWEndpoint.Port = 19820

    private struct DevAppDescriptor {
        let name: String
        let bundleIds: Set<String>
        let exactNames: Set<String>
    }

    private let excludedProcessTokens: [String] = [
        "helper", "renderer", "gpu", "plugin", "crashpad",
        "updater", "shipit", "xpc", "daemon"
    ]

    private let knownDevApps: [DevAppDescriptor] = [
        DevAppDescriptor(
            name: "Antigravity",
            bundleIds: ["com.google.antigravity", "com.google.Antigravity"],
            exactNames: ["antigravity"]
        ),
        DevAppDescriptor(
            name: "WorkBuddy",
            bundleIds: ["com.tencent.workbuddy.mac", "com.tencent.workbuddy", "com.workbuddy.app"],
            exactNames: ["workbuddy"]
        ),
        DevAppDescriptor(
            name: "豆包工作",
            bundleIds: ["com.work.pc.doubao"],
            exactNames: ["doubaowork", "豆包工作", "doubao"]
        ),
        DevAppDescriptor(
            name: "Trae",
            bundleIds: ["cn.trae.app", "com.trae.app"],
            exactNames: ["trae", "trae cn"]
        ),
        DevAppDescriptor(
            name: "Cursor",
            bundleIds: ["com.todesktop.230313mzl4w4u92"],
            exactNames: ["cursor"]
        ),
        DevAppDescriptor(
            name: "VS Code",
            bundleIds: ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"],
            exactNames: ["visual studio code", "vs code", "visual studio code - insiders"]
        ),
        DevAppDescriptor(
            name: "Xcode",
            bundleIds: ["com.apple.dt.Xcode"],
            exactNames: ["xcode"]
        ),
        DevAppDescriptor(
            name: "Terminal",
            bundleIds: ["com.apple.Terminal"],
            exactNames: ["terminal", "终端"]
        ),
        DevAppDescriptor(
            name: "iTerm2",
            bundleIds: ["com.googlecode.iterm2"],
            exactNames: ["iterm2", "iterm"]
        )
    ]

    deinit {
        listener?.cancel()
        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            center.removeObserver(observer)
        }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        refreshRunningDevApps()
        registerWorkspaceObservers()
        startHTTPServer()
    }

    func stop() {
        isStarted = false
        listener?.cancel()
        listener = nil
        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            center.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }

    func activateApp(bundleId: String) {
        guard !bundleId.isEmpty else { return }

        let matching = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == bundleId }
        let preferredApp = matching.first(where: { $0.activationPolicy == .regular }) ?? matching.first

        if let app = preferredApp, app.isHidden {
            app.unhide()
        }

        let targetURL = preferredApp?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
        if let url = targetURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
            return
        }

        preferredApp?.activate(options: [.activateAllWindows])
    }

    func clearFinished() {
        activities.removeAll { $0.state == .done || $0.state == .error || $0.state == .idle }
    }

    func clearAll() {
        activities.removeAll()
    }

    func dismissActivity(id: String) {
        activities.removeAll { $0.id == id }
    }

    func ingestEvent(_ activity: AgentActivity) {
        if let idx = activities.firstIndex(where: { $0.id == activity.id }) {
            activities[idx] = activity
            let moved = activities.remove(at: idx)
            activities.insert(moved, at: 0)
        } else {
            activities.insert(activity, at: 0)
        }

        if activities.count > maxActivities {
            activities.removeLast(activities.count - maxActivities)
        }

        if activity.state == .done || activity.state == .error {
            onHighlight?(activity)
        }
    }

    // MARK: - Dev App Detection

    private func registerWorkspaceObservers() {
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification
        ]

        for name in names {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshRunningDevApps()
                }
            }
            workspaceObservers.append(observer)
        }
    }

    private func refreshRunningDevApps() {
        let running = NSWorkspace.shared.runningApplications
        let frontmostBundleId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        var detected: [ActiveDevApp] = []
        var seenBundleIds = Set<String>()
        var seenCanonicalNames = Set<String>()

        for app in running {
            guard app.activationPolicy == .regular else { continue }
            guard let bundleId = app.bundleIdentifier, !bundleId.isEmpty else { continue }

            let bundleLower = bundleId.lowercased()
            let localizedName = (app.localizedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let localizedLower = localizedName.lowercased()

            let isExcluded = excludedProcessTokens.contains { token in
                bundleLower.contains(token) || localizedLower.contains(token)
            }
            if isExcluded { continue }

            guard let match = knownDevApps.first(where: { desc in
                desc.bundleIds.contains(bundleId) || desc.exactNames.contains(localizedLower)
            }) else {
                continue
            }

            let canonicalKey = match.name.lowercased()
            guard !seenBundleIds.contains(bundleId), !seenCanonicalNames.contains(canonicalKey) else {
                continue
            }

            seenBundleIds.insert(bundleId)
            seenCanonicalNames.insert(canonicalKey)
            detected.append(
                ActiveDevApp(
                    id: bundleId,
                    name: match.name,
                    bundleId: bundleId,
                    isActive: bundleId == frontmostBundleId
                )
            )
        }

        detected.sort { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        runningDevApps = detected
    }

    // MARK: - Loopback HTTP Server (127.0.0.1:19820)

    private struct EventPayload: Decodable {
        let id: String?
        let source: String?
        let title: String
        let detail: String?
        let state: AgentTaskState?
        let progress: Double?
        let appBundleId: String?
    }

    private func startHTTPServer() {
        listener?.cancel()

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)

        do {
            let newListener = try NWListener(using: params)
            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            newListener.stateUpdateHandler = { state in
                if case .failed = state {
                    newListener.cancel()
                }
            }
            newListener.start(queue: listenerQueue)
            listener = newListener
        } catch {
            // Port may already be in use; stay passive without crashing.
            listener = nil
        }
    }

    nonisolated private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: listenerQueue)
        receiveHTTPRequest(on: connection, buffer: Data())
    }

    nonisolated private func receiveHTTPRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let content {
                accumulated.append(content)
            }

            // Cap request size to 256 KB to protect memory.
            if accumulated.count > 262_144 {
                self.sendResponse(on: connection, status: "413 Payload Too Large", body: #"{"error":"payload too large"}"#)
                return
            }

            if let parsed = Self.tryParseHTTPRequest(accumulated) {
                self.routeRequest(method: parsed.method, path: parsed.path, headers: parsed.headers, body: parsed.body, on: connection)
                return
            }

            if isComplete {
                self.sendResponse(on: connection, status: "400 Bad Request", body: #"{"error":"incomplete request"}"#)
                return
            }

            self.receiveHTTPRequest(on: connection, buffer: accumulated)
        }
    }

    nonisolated private static func loadOptionalAPIToken() -> String? {
        let tokenURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/loongisland/token")
        guard let raw = try? String(contentsOf: tokenURL, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    nonisolated private static func isAuthorizedRequest(headers: [String: String]) -> Bool {
        guard let expectedToken = loadOptionalAPIToken() else {
            return true
        }
        if let custom = headers["x-loongisland-token"], custom == expectedToken {
            return true
        }
        if let auth = headers["authorization"],
           auth.lowercased().hasPrefix("bearer ") {
            let candidate = auth.dropFirst("bearer ".count).trimmingCharacters(in: .whitespaces)
            return candidate == expectedToken
        }
        return false
    }

    nonisolated private static func sanitizeBundleId(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmed.count >= 3, trimmed.count <= 128,
              trimmed.contains(".") else {
            return nil
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return trimmed
    }

    nonisolated private func routeRequest(method: String, path: String, headers: [String: String], body: Data, on connection: NWConnection) {
        let cleanPath = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path

        guard Self.isAuthorizedRequest(headers: headers) else {
            sendResponse(on: connection, status: "401 Unauthorized", body: #"{"error":"unauthorized"}"#)
            return
        }

        switch (method.uppercased(), cleanPath) {
        case ("GET", "/api/status"):
            Task { @MainActor [weak self] in
                guard let self else {
                    connection.cancel()
                    return
                }
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                let jsonData = (try? encoder.encode(self.activities)) ?? Data("[]".utf8)
                self.sendResponse(on: connection, status: "200 OK", bodyData: jsonData)
            }

        case ("POST", "/api/event"):
            do {
                let payload = try JSONDecoder().decode(EventPayload.self, from: body)
                let source = (payload.source ?? "agent").trimmingCharacters(in: .whitespacesAndNewlines)
                let safeSource = source.isEmpty ? "agent" : source
                let trimmedTitle = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let safeTitle = trimmedTitle.isEmpty ? "Untitled Task" : trimmedTitle
                let eventId = (payload.id?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                    ?? "\(safeSource):\(safeTitle)"
                let clampedProgress = payload.progress.map { min(1.0, max(0.0, $0)) }
                let safeBundleId = Self.sanitizeBundleId(payload.appBundleId)
                let activity = AgentActivity(
                    id: eventId,
                    source: safeSource,
                    title: safeTitle,
                    detail: payload.detail ?? "",
                    state: payload.state ?? .running,
                    progress: clampedProgress,
                    updatedAt: Date(),
                    appBundleId: safeBundleId
                )

                Task { @MainActor [weak self] in
                    self?.ingestEvent(activity)
                }

                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                let respData = (try? encoder.encode(activity)) ?? Data(#"{"ok":true}"#.utf8)
                sendResponse(on: connection, status: "200 OK", bodyData: respData)
            } catch {
                sendResponse(on: connection, status: "400 Bad Request", body: #"{"error":"invalid json payload"}"#)
            }

        case ("POST", "/api/clear"):
            Task { @MainActor [weak self] in
                self?.clearAll()
            }
            sendResponse(on: connection, status: "200 OK", body: #"{"ok":true}"#)

        default:
            sendResponse(on: connection, status: "404 Not Found", body: #"{"error":"not found"}"#)
        }
    }

    nonisolated private func sendResponse(on connection: NWConnection, status: String, body: String) {
        sendResponse(on: connection, status: status, bodyData: Data(body.utf8))
    }

    nonisolated private func sendResponse(on connection: NWConnection, status: String, bodyData: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(bodyData)

        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    nonisolated private static func tryParseHTTPRequest(_ data: Data) -> (method: String, path: String, headers: [String: String], body: Data)? {
        let delimiter = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: delimiter) else { return nil }

        let headerData = data.subdata(in: 0..<range.lowerBound)
        guard let headerString = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }

        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0])
        let path = String(parts[1])

        var contentLength = 0
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
            if key == "content-length" {
                contentLength = max(0, Int(value) ?? 0)
            }
        }

        let bodyStart = range.upperBound
        let availableBody = data.count - bodyStart
        guard availableBody >= contentLength else { return nil }

        let body = contentLength > 0
            ? data.subdata(in: bodyStart..<(bodyStart + contentLength))
            : Data()
        return (method, path, headers, body)
    }
}
