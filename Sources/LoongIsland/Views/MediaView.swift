import SwiftUI

/// Real media playback panel (zero fake demo tracks).
/// Shows an honest minimal empty state when `media.current` is `nil`.
struct MediaView: View {
    @ObservedObject var media: MediaMonitor

    var body: some View {
        if let info = media.current {
            activeMediaContent(info)
        } else {
            emptyState
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note.list")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Color.white.opacity(0.32))

            Text("当前没有正在播放的媒体")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.76))

            Text("支持 Apple Music、Spotify · 不自动拉起后台播放器")
                .font(.system(size: 10))
                .foregroundStyle(Color.white.opacity(0.40))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func activeMediaContent(_ info: NowPlayingInfo) -> some View {
        let progress: Double = {
            guard info.duration > 0 else { return 0 }
            return min(1.0, max(0.0, info.elapsed / info.duration))
        }()

        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                artworkTile(isPlaying: info.isPlaying)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(info.title.isEmpty ? "未知曲目" : info.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if !info.sourceApp.isEmpty {
                            Button {
                                media.activateSourceApp()
                            } label: {
                                Text(info.sourceApp)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.30, green: 0.90, blue: 0.62))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule()
                                            .fill(Color(red: 0.30, green: 0.90, blue: 0.62).opacity(0.16))
                                    )
                            }
                            .buttonStyle(.plain)
                            .help("切换到播放器")
                        }
                    }

                    if !info.artist.isEmpty {
                        Text(info.artist)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.65))
                            .lineLimit(1)
                    }

                    if !info.album.isEmpty {
                        Text(info.album)
                            .font(.system(size: 10))
                            .foregroundStyle(Color.white.opacity(0.38))
                            .lineLimit(1)
                    }
                }

                AudioWaveformView(
                    isPlaying: info.isPlaying,
                    barWidth: 2.5,
                    maxHeight: 20,
                    spacing: 2.1,
                    color: Color(red: 0.30, green: 0.90, blue: 0.62)
                )
            }

            // Progress bar
            if info.duration > 0 {
                VStack(spacing: 4) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.14))
                                .frame(height: 4)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.25, green: 0.88, blue: 0.60),
                                            Color(red: 0.45, green: 0.92, blue: 0.80)
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(4, proxy.size.width * progress), height: 4)
                        }
                    }
                    .frame(height: 4)

                    HStack {
                        Text(formatDuration(info.elapsed))
                            .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.50))
                        Spacer()
                        Text(formatDuration(info.duration))
                            .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.50))
                    }
                }
            }

            // Playback controls
            HStack(spacing: 28) {
                transportButton(systemImage: "backward.fill", size: 15) {
                    media.previousTrack()
                }

                Button {
                    media.togglePlayPause()
                } label: {
                    Image(systemName: info.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.black)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.white))
                }
                .buttonStyle(.plain)

                transportButton(systemImage: "forward.fill", size: 15) {
                    media.nextTrack()
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func artworkTile(isPlaying: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: isPlaying
                            ? [
                                Color(red: 0.14, green: 0.42, blue: 0.38),
                                Color(red: 0.08, green: 0.22, blue: 0.32)
                            ]
                            : [
                                Color(red: 0.16, green: 0.18, blue: 0.24),
                                Color(red: 0.10, green: 0.11, blue: 0.14)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: isPlaying ? "waveform.circle.fill" : "music.note")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.92))
        }
        .frame(width: 52, height: 52)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
        )
    }

    private func transportButton(systemImage: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.86))
                .frame(width: 30, height: 30)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
