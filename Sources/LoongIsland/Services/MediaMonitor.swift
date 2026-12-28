import AppKit
import Foundation

@MainActor
final class MediaMonitor: ObservableObject {
    @Published var current: NowPlayingInfo? = nil

    private var timer: Timer?
    private var isStarted = false
    private var isPolling = false
    private var unsupportedScriptBundleIds = Set<String>()
    private let scriptQueue = DispatchQueue(label: "com.loongclaw.island.media-script", qos: .utility)

    private struct SupportedPlayer {
        let name: String
        let bundleId: String
        let durationInMillis: Bool
        let isPrimaryScriptable: Bool
    }

    private let players: [SupportedPlayer] = [
        SupportedPlayer(
            name: "Music",
            bundleId: "com.apple.Music",
            durationInMillis: false,
            isPrimaryScriptable: true
        ),
        SupportedPlayer(
            name: "Spotify",
            bundleId: "com.spotify.client",
            durationInMillis: true,
            isPrimaryScriptable: true
        ),
        SupportedPlayer(
            name: "网易云音乐",
            bundleId: "com.netease.163music",
            durationInMillis: true,
            isPrimaryScriptable: false
        ),
        SupportedPlayer(
            name: "QQ音乐",
            bundleId: "com.tencent.QQMusicMac",
            durationInMillis: true,
            isPrimaryScriptable: false
        )
    ]

    deinit {
        timer?.invalidate()
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        poll()

        let newTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.poll()
            }
        }
        newTimer.tolerance = 0.5
        timer = newTimer
    }

    func stop() {
        isStarted = false
        timer?.invalidate()
        timer = nil
    }

    func togglePlayPause() {
        guard var info = current, let bundleId = info.appBundleId else { return }
        info.isPlaying.toggle()
        current = info
        runControlCommand(bundleId: bundleId, command: "playpause")
    }

    func nextTrack() {
        guard let bundleId = current?.appBundleId else { return }
        runControlCommand(bundleId: bundleId, command: "next track")
    }

    func previousTrack() {
        guard let bundleId = current?.appBundleId else { return }
        runControlCommand(bundleId: bundleId, command: "previous track")
    }

    func activateSourceApp() {
        guard let bundleId = current?.appBundleId else { return }
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleId }) {
            app.activate()
        }
    }

    // MARK: - Private

    private func poll() {
        guard isStarted, !isPolling else { return }

        let runningBundleIds = Set(
            NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .compactMap(\.bundleIdentifier)
        )
        let candidates = players.filter {
            runningBundleIds.contains($0.bundleId) && !unsupportedScriptBundleIds.contains($0.bundleId)
        }

        // Clear unsupported cache for apps that are no longer running.
        unsupportedScriptBundleIds = unsupportedScriptBundleIds.intersection(runningBundleIds)

        guard !candidates.isEmpty else {
            if current != nil {
                current = nil
            }
            return
        }

        isPolling = true
        scriptQueue.async { [weak self] in
            var playingResult: NowPlayingInfo?
            var pausedResult: NowPlayingInfo?
            var newlyUnsupported = Set<String>()

            for player in candidates {
                let query = Self.queryPlayer(player)
                if query.scriptUnsupported {
                    newlyUnsupported.insert(player.bundleId)
                    continue
                }
                if let info = query.info {
                    if info.isPlaying {
                        playingResult = info
                        break
                    } else if pausedResult == nil {
                        pausedResult = info
                    }
                }
            }

            let resolved = playingResult ?? pausedResult

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isPolling = false
                if !newlyUnsupported.isEmpty {
                    self.unsupportedScriptBundleIds.formUnion(newlyUnsupported)
                }
                guard self.isStarted else { return }
                if self.current != resolved {
                    self.current = resolved
                }
            }
        }
    }

    private func runControlCommand(bundleId: String, command: String) {
        guard players.contains(where: { $0.bundleId == bundleId }) else { return }
        guard !unsupportedScriptBundleIds.contains(bundleId) else { return }

        let source = "tell application id \"\(bundleId)\" to \(command)"
        scriptQueue.async { [weak self] in
            _ = Self.executeAppleScript(source)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                Task { @MainActor [weak self] in
                    self?.poll()
                }
            }
        }
    }

    nonisolated private static func executeAppleScript(_ source: String) -> (value: String?, errorCode: Int?) {
        guard let script = NSAppleScript(source: source) else { return (nil, -1) }
        var errorDict: NSDictionary?
        let result = script.executeAndReturnError(&errorDict)
        if let errorDict {
            let code = errorDict[NSAppleScript.errorNumber] as? Int
            return (nil, code)
        }
        return (result.stringValue, nil)
    }

    nonisolated private static func queryPlayer(_ player: SupportedPlayer) -> (info: NowPlayingInfo?, scriptUnsupported: Bool) {
        let sep = "\u{001F}"
        let script: String
        if player.bundleId == "com.apple.Music" || player.bundleId == "com.spotify.client" {
            let appName = player.bundleId == "com.apple.Music" ? "Music" : "Spotify"
            script = """
            tell application "\(appName)"
                set pState to player state as string
                if pState is "stopped" then
                    return ""
                end if
                try
                    set tName to name of current track
                    set tArtist to artist of current track
                    set tAlbum to album of current track
                    set tDur to duration of current track
                    set tPos to player position
                    return pState & "\(sep)" & tName & "\(sep)" & tArtist & "\(sep)" & tAlbum & "\(sep)" & (tDur as string) & "\(sep)" & (tPos as string)
                on error
                    return ""
                end try
            end tell
            """
        } else {
            // Best-effort probe for Chinese players; never throws or launches them.
            script = """
            tell application id "\(player.bundleId)"
                try
                    set pState to player state as string
                    if pState is "stopped" then
                        return ""
                    end if
                    set tName to name of current track
                    set tArtist to artist of current track
                    set tAlbum to album of current track
                    set tDur to duration of current track
                    set tPos to player position
                    return pState & "\(sep)" & tName & "\(sep)" & tArtist & "\(sep)" & tAlbum & "\(sep)" & (tDur as string) & "\(sep)" & (tPos as string)
                on error
                    return ""
                end try
            end tell
            """
        }

        let response = executeAppleScript(script)
        if let code = response.errorCode {
            // -1743 user denied Automation permission; cache to avoid 2.5s retry spam.
            // -2741 syntax / missing dictionary, -1708 not handled, -1728 can't get object
            let deniedPermission = (code == -1743)
            let isUnsupported = deniedPermission || (!player.isPrimaryScriptable && (code == -2741 || code == -1708 || code == -1728))
            return (nil, isUnsupported)
        }

        guard let raw = response.value, !raw.isEmpty else {
            return (nil, false)
        }

        let parsed = parseTrackResponse(
            raw,
            separator: sep,
            sourceApp: player.name,
            appBundleId: player.bundleId,
            durationInMillis: player.durationInMillis
        )
        return (parsed, false)
    }

    nonisolated private static func parseTrackResponse(
        _ raw: String,
        separator: String,
        sourceApp: String,
        appBundleId: String,
        durationInMillis: Bool
    ) -> NowPlayingInfo? {
        let parts = raw.components(separatedBy: separator)
        guard parts.count >= 6 else { return nil }

        let state = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let title = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artist = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let album = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        let rawDuration = parseLocalizedDouble(parts[4]) ?? 0
        let duration = durationInMillis ? (rawDuration / 1000.0) : rawDuration
        let elapsed = max(0, parseLocalizedDouble(parts[5]) ?? 0)

        return NowPlayingInfo(
            title: title,
            artist: artist,
            album: album,
            isPlaying: state == "playing",
            duration: max(0, duration),
            elapsed: duration > 0 ? min(elapsed, duration) : elapsed,
            sourceApp: sourceApp,
            appBundleId: appBundleId
        )
    }

    nonisolated private static func parseLocalizedDouble(_ string: String) -> Double? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Double(trimmed) {
            return value
        }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }
}
