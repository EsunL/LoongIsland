import AppKit
import SwiftUI

/// Simple left-aligned wrapping chip layout so app pills never clip on edges.
private struct LeadingFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + lineSpacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, currentX + size.width)
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }

        return CGSize(
            width: maxWidth.isFinite ? maxWidth : usedWidth,
            height: currentY + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Live AI Agent & Task status panel.
/// Displays pushed `AgentActivity` events from `127.0.0.1:19820/api/event`.
/// When empty, shows passively detected running dev/AI apps + a clean copy-command hint.
struct AgentStatusView: View {
    @ObservedObject var agent: AgentActivityService

    @State private var copiedHint = false
    @State private var copyResetWorkItem: DispatchWorkItem?

    private var hasFinishedActivities: Bool {
        agent.activities.contains { $0.state == .done || $0.state == .error }
    }

    private let sampleCommand = """
    curl -X POST http://127.0.0.1:19820/api/event -H 'Content-Type: application/json' -d '{"id":"demo","source":"Agent","title":"构建完成","detail":"全部测试通过","state":"done"}'
    """

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text("AI 任务与状态")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.70))

                if !agent.activities.isEmpty {
                    Text("\(agent.activities.count)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.cyan)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.cyan.opacity(0.16)))
                }

                Spacer()

                if hasFinishedActivities {
                    Button {
                        agent.clearFinished()
                    } label: {
                        Text("清除已完成")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.62))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.white.opacity(0.09)))
                    }
                    .buttonStyle(.plain)
                }
            }

            if agent.activities.isEmpty {
                emptyStateView
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(agent.activities) { item in
                            activityRow(item)
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)

                if !agent.runningDevApps.isEmpty {
                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 0.75)
                        .padding(.vertical, 2)

                    runningToolsSection(maxHeight: 68)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onDisappear {
            copyResetWorkItem?.cancel()
            copyResetWorkItem = nil
        }
    }

    private func runningToolsSection(maxHeight: CGFloat? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("运行中的开发 / AI 工具")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.42))

            ScrollView(.vertical, showsIndicators: false) {
                LeadingFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(agent.runningDevApps) { app in
                        Button {
                            agent.activateApp(bundleId: app.bundleId)
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(
                                        app.isActive
                                            ? Color(red: 0.30, green: 0.90, blue: 0.62)
                                            : Color.white.opacity(0.40)
                                    )
                                    .frame(width: 5.5, height: 5.5)
                                Text(app.name)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.88))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(Color.white.opacity(app.isActive ? 0.14 : 0.08))
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: maxHeight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyStateView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !agent.runningDevApps.isEmpty {
                runningToolsSection()
            } else {
                Spacer(minLength: 2)
                VStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.white.opacity(0.30))
                    Text("当前没有活跃的 AI 任务")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }

            Spacer(minLength: 2)

            // Subtle footer caption + one-click copy command action
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(red: 0.30, green: 0.90, blue: 0.62).opacity(0.75))
                    .frame(width: 4.5, height: 4.5)
                Text("127.0.0.1:19820/api/event")
                    .font(.system(size: 9.2, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.38))
                    .lineLimit(1)

                Spacer()

                Button {
                    copyConnectCommand()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: copiedHint ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(copiedHint ? "已复制" : "复制接入命令")
                            .font(.system(size: 9.2, weight: .medium))
                    }
                    .foregroundStyle(
                        copiedHint
                            ? Color(red: 0.30, green: 0.90, blue: 0.62)
                            : Color.white.opacity(0.52)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func copyConnectCommand() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(sampleCommand, forType: .string)

        copyResetWorkItem?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            copiedHint = true
        }
        let work = DispatchWorkItem {
            withAnimation(.easeInOut(duration: 0.2)) {
                copiedHint = false
            }
        }
        copyResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func activityRow(_ item: AgentActivity) -> some View {
        let tint = stateColor(item.state)
        return HStack(spacing: 9) {
            stateIcon(item.state)
                .frame(width: 18, height: 18)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.94))
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    Text(item.source)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(tint.opacity(0.16)))
                }

                if !item.detail.isEmpty {
                    Text(item.detail)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1)
                }

                if let progress = item.progress, item.state == .running {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.12))
                                .frame(height: 3)
                            Capsule()
                                .fill(tint)
                                .frame(width: max(4, proxy.size.width * min(1, max(0, progress))), height: 3)
                        }
                    }
                    .frame(height: 3)
                }
            }

            Button {
                agent.dismissActivity(id: item.id)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.42))
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .help("移除")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.065))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(tint.opacity(item.state == .running ? 0.28 : 0.08), lineWidth: 0.75)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if let bundleId = item.appBundleId, !bundleId.isEmpty {
                agent.activateApp(bundleId: bundleId)
            }
        }
    }

    @ViewBuilder
    private func stateIcon(_ state: AgentTaskState) -> some View {
        switch state {
        case .running:
            AgentSpinnerGlyph(size: 13, tint: AntigravityPalette.glacierCyan)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(red: 0.30, green: 0.90, blue: 0.60))
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(red: 1.0, green: 0.38, blue: 0.36))
        case .idle:
            Image(systemName: "circle.dashed")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.45))
        }
    }

    private func stateColor(_ state: AgentTaskState) -> Color {
        switch state {
        case .running: return Color.cyan
        case .done: return Color(red: 0.30, green: 0.90, blue: 0.60)
        case .error: return Color(red: 1.0, green: 0.38, blue: 0.36)
        case .idle: return Color.white.opacity(0.55)
        }
    }
}
