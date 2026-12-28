import SwiftUI

/// Animated 4-bar audio equalizer waveform shared across collapsed wings and MediaView.
struct AudioWaveformView: View {
    let isPlaying: Bool
    var barWidth: CGFloat = 2.4
    var maxHeight: CGFloat = 12
    var spacing: CGFloat = 1.8
    var color: Color = Color(red: 0.30, green: 0.90, blue: 0.62)

    private let baseHeights: [Double] = [0.42, 0.90, 0.60, 0.78]
    private let speeds: [Double] = [6.4, 7.8, 5.6, 8.2]
    private let phases: [Double] = [0.0, 1.3, 2.5, 3.7]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: spacing) {
                ForEach(0..<3, id: \.self) { index in
                    let factor: CGFloat = {
                        guard isPlaying else { return 0.24 }
                        let wave = (sin(t * speeds[index] + phases[index]) + 1.0) * 0.5
                        return CGFloat(0.28 + 0.72 * (wave * 0.75 + baseHeights[index] * 0.25))
                    }()
                    RoundedRectangle(cornerRadius: barWidth * 0.5, style: .continuous)
                        .fill(color.opacity(isPlaying ? 0.95 : 0.42))
                        .frame(width: barWidth, height: max(3, maxHeight * factor))
                }
            }
            .frame(height: maxHeight)
            .animation(.easeInOut(duration: 0.25), value: isPlaying)
        }
    }
}

/// Crisp, high-contrast GPU-rotated spinner glyph replacing AppKit `ProgressView`
/// (which can render invisible inside a dark `.nonactivatingPanel`).
struct AgentSpinnerGlyph: View {
    var size: CGFloat = 13
    var tint: Color = AntigravityPalette.glacierCyan

    @State private var isSpinning = false

    var body: some View {
        let lineW = max(1.6, size * 0.145)
        ZStack {
            Circle()
                .stroke(tint.opacity(0.24), lineWidth: lineW)

            Circle()
                .trim(from: 0, to: 0.70)
                .stroke(tint, style: StrokeStyle(lineWidth: lineW, lineCap: .round))
                .rotationEffect(.degrees(isSpinning ? 360 : 0))
                .shadow(color: tint.opacity(0.55), radius: 2.5)
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
                isSpinning = true
            }
        }
        .onDisappear {
            isSpinning = false
        }
    }
}

/// Root SwiftUI view hosted inside the borderless NSPanel.
/// v2 Focus: Agent Task Status, Real Media Playback, and Native System HUDs.
/// When nothing is active, the island tucks quietly into the notch (pure black, zero clutter).
struct IslandRootView: View {
    @ObservedObject var state: IslandState
    @ObservedObject var agent: AgentActivityService
    @ObservedObject var media: MediaMonitor
    @ObservedObject var hud: SystemHUDService
    @ObservedObject var cleanMode: CleanModeWindowController
    @ObservedObject var battery: ChargeLimitManager
    let notch: NotchMetrics

    @State private var hoverWorkItem: DispatchWorkItem?
    @FocusState private var isFocused: Bool

    private let islandSpring = Animation.spring(response: 0.34, dampingFraction: 0.84)
    private let orderedTabs: [IslandTab] = [.agent, .media, .hud]

    init(
        state: IslandState,
        agent: AgentActivityService,
        media: MediaMonitor,
        hud: SystemHUDService,
        cleanMode: CleanModeWindowController,
        battery: ChargeLimitManager,
        notch: NotchMetrics
    ) {
        self.state = state
        self.agent = agent
        self.media = media
        self.hud = hud
        self.cleanMode = cleanMode
        self.battery = battery
        self.notch = notch
    }

    private var activeNotch: NotchMetrics {
        state.notchMetrics
    }

    private var hasNotch: Bool {
        activeNotch.hasNotch
    }

    /// Primary highlighted agent activity (running > error > done).
    private var primaryActivity: AgentActivity? {
        if let running = agent.activities.first(where: { $0.state == .running }) {
            return running
        }
        if let errored = agent.activities.first(where: { $0.state == .error }) {
            return errored
        }
        if let done = agent.activities.first(where: { $0.state == .done }) {
            return done
        }
        return nil
    }

    private var isMediaPlaying: Bool {
        media.current?.isPlaying == true
    }

    private var hasActiveHighlight: Bool {
        state.transientHUD != nil || primaryActivity != nil || isMediaPlaying
    }

    /// Rounds to an even integer so `screen.midX` never shifts by 0.5pt (1px jump on Retina).
    private func evenWidth(_ value: CGFloat) -> CGFloat {
        (value / 2.0).rounded() * 2.0
    }

    private var islandWidth: CGFloat {
        let raw: CGFloat = {
            switch state.expansion {
            case .collapsed:
                if state.transientHUD != nil {
                    return hasNotch ? max(activeNotch.notchWidth + 148, 326) : 268
                }
                if primaryActivity != nil || isMediaPlaying {
                    return hasNotch ? max(activeNotch.notchWidth + 88, 260) : 200
                }
                switch state.idleIndicator {
                case .field:
                    return hasNotch ? max(activeNotch.notchWidth + 88, 260) : 100
                case .off:
                    return hasNotch ? max(activeNotch.notchWidth + 16, 192) : 112
                }

            case .hover:
                if hasNotch {
                    return max(activeNotch.notchWidth + 164, 344)
                }
                return 304

            case .expanded:
                return 396
            }
        }()
        return evenWidth(raw)
    }

    private var islandHeight: CGFloat {
        switch state.expansion {
        case .collapsed:
            if state.transientHUD != nil {
                return hasNotch ? max(activeNotch.notchHeight + 22, 56) : 44
            }
            if hasNotch {
                return max(activeNotch.notchHeight, 32)
            }
            return (hasActiveHighlight || state.idleIndicator != .off) ? 32 : 24

        case .hover:
            if hasNotch {
                return max(activeNotch.notchHeight + 24, 58)
            }
            return 52

        case .expanded:
            return hasNotch ? max(316, activeNotch.notchHeight + 280) : 312
        }
    }

    private var topCornerRadius: CGFloat {
        guard hasNotch else { return 0 }
        switch state.expansion {
        case .collapsed: return state.transientHUD != nil ? 10 : 8
        case .hover: return 11
        case .expanded: return 14
        }
    }

    private var bottomCornerRadius: CGFloat {
        switch state.expansion {
        case .collapsed:
            if state.transientHUD != nil { return hasNotch ? 16 : 21 }
            return hasNotch ? 11 : 16
        case .hover:
            return hasNotch ? 18 : 22
        case .expanded:
            return 24
        }
    }

    private var shape: IslandShape {
        IslandShape(
            hasNotch: hasNotch,
            topCornerRadius: topCornerRadius,
            bottomCornerRadius: bottomCornerRadius
        )
    }

    /// Safe horizontal inset so inner content never clips or crowds the concave top ears.
    private var safeInnerPadding: CGFloat {
        hasNotch ? (topCornerRadius + 14) : 16
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                islandBackground
                if state.expansion != .expanded {
                    Color.clear
                        .contentShape(shape)
                        .onTapGesture {
                            handleTap()
                        }
                }
                islandContent
            }
            .frame(width: islandWidth, height: islandHeight, alignment: .top)
            .clipShape(shape)
            .overlay(islandBorder)
            .shadow(
                color: Color.black.opacity(shadowOpacity),
                radius: state.expansion == .expanded ? 22 : (hasNotch ? 0 : 10),
                x: 0,
                y: state.expansion == .expanded ? 10 : (hasNotch ? 0 : 4)
            )
            .contentShape(shape)
            .onHover { hovering in
                handleHoverChange(hovering)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(.escape) {
                if state.expansion != .collapsed {
                    collapseIsland()
                    return .handled
                }
                return .ignored
            }
            .animation(islandSpring, value: state.expansion)
            .animation(islandSpring, value: state.activeTab)
            .animation(islandSpring, value: state.transientHUD?.id)
            .animation(islandSpring, value: hasActiveHighlight)
            .animation(islandSpring, value: state.idleIndicator)
            .animation(.easeInOut(duration: 0.2), value: hasNotch)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, hasNotch ? 0 : 6)
        .onChange(of: state.expansion) { _, newValue in
            if newValue == .expanded {
                isFocused = true
            }
        }
        .onDisappear {
            hoverWorkItem?.cancel()
            hoverWorkItem = nil
        }
    }

    private var shadowOpacity: Double {
        if state.expansion == .expanded { return 0.54 }
        if !hasNotch {
            return hasActiveHighlight || state.expansion == .hover ? 0.36 : 0.24
        }
        return 0.0
    }

    @ViewBuilder
    private var islandBackground: some View {
        if state.expansion == .expanded {
            shape.fill(
                LinearGradient(
                    colors: [
                        Color.black,
                        Color(red: 0.05, green: 0.055, blue: 0.07).opacity(0.98)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        } else {
            shape.fill(Color.black)
        }
    }

    @ViewBuilder
    private var islandBorder: some View {
        if !hasNotch || state.expansion == .expanded {
            shape.stroke(
                LinearGradient(
                    colors: [
                        Color.white.opacity(state.expansion == .expanded ? 0.18 : 0.12),
                        Color.white.opacity(0.04)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
        }
    }

    @ViewBuilder
    private var islandContent: some View {
        switch state.expansion {
        case .collapsed:
            collapsedContent
                .transition(.opacity)
        case .hover:
            hoverPeekContent
                .transition(.opacity)
        case .expanded:
            expandedContent
                .transition(.opacity)
        }
    }

    // MARK: - Collapsed State

    @ViewBuilder
    private var collapsedContent: some View {
        if let hudItem = state.transientHUD {
            hudFlashContent(hudItem)
        } else if let activity = primaryActivity {
            collapsedAgentWings(activity)
        } else if isMediaPlaying {
            collapsedMediaWings
        } else if state.idleIndicator != .off {
            collapsedIdleIndicatorWing
        } else {
            // Pure black minimal idle silhouette — quietly tucked into the notch.
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var collapsedIdleIndicatorWing: some View {
        HStack(spacing: 0) {
            if hasNotch {
                // Keep left wing clear and hardware notch untouched.
                Spacer(minLength: max(activeNotch.notchWidth + 8, 168))
            }

            IdleIndicatorView(
                style: state.idleIndicator,
                cpuUsage: hud.snapshot.cpuUsage,
                compact: true,
                paused: !state.isVisible || cleanMode.isActive,
                batteryPercent: currentBatteryPercent,
                batteryPowerState: currentBatteryPowerState,
                isChargeLimited: isBatteryChargeLimited
            )
            .frame(maxWidth: .infinity, alignment: hasNotch ? .trailing : .center)
        }
        .padding(.leading, hasNotch ? (topCornerRadius + 4) : 12)
        .padding(.trailing, hasNotch ? (topCornerRadius + 6) : 12)
        .frame(height: islandHeight, alignment: .center)
    }

    private var currentBatteryPercent: Int? {
        battery.telemetry?.percent ?? hud.snapshot.batteryTelemetry?.percent ?? (hud.snapshot.hasBattery ? hud.snapshot.batteryLevel : nil)
    }

    private var currentBatteryPowerState: BatteryPowerState? {
        battery.telemetry?.powerState ?? hud.snapshot.batteryTelemetry?.powerState
    }

    private var isBatteryChargeLimited: Bool {
        if case .limitedBypass = battery.limitStatus { return true }
        return battery.isLimitEnabled && currentBatteryPowerState == .bypassAC
    }

    private func hudFlashContent(_ item: SystemHUDItem) -> some View {
        let accent = resolvedHUDAccentColor(for: item)
        return HStack(spacing: 10) {
            Image(systemName: item.symbolName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 18)

            Text(item.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.white)
                .lineLimit(1)

            Spacer(minLength: 6)

            if let value = item.value {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.18))
                            .frame(height: 4)
                        Capsule()
                            .fill(accent)
                            .frame(width: max(4, proxy.size.width * min(1.0, max(0.0, value))), height: 4)
                    }
                }
                .frame(width: 68, height: 4)
            }
        }
        .padding(.horizontal, safeInnerPadding)
        .padding(.top, hasNotch ? max(activeNotch.notchHeight - 2, 24) : 0)
        .padding(.bottom, hasNotch ? 6 : 0)
        .frame(height: islandHeight, alignment: .center)
    }

    private func collapsedAgentWings(_ activity: AgentActivity) -> some View {
        HStack(spacing: 0) {
            // Left wing: crisp 13pt AI task status icon only (pure black when idle)
            HStack(spacing: 0) {
                activityBadgeGlyph(for: activity.state, size: 13)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if hasNotch {
                Spacer(minLength: max(activeNotch.notchWidth - 4, 124))
            } else {
                Spacer(minLength: 8)
            }

            // Right wing: pure full-size JuMi twin eyes (or progress % if explicitly reported)
            HStack(spacing: 0) {
                if let progress = activity.progress, activity.state == .running {
                    Text("\(Int((min(1, max(0, progress)) * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(AntigravityPalette.glacierCyan)
                        .lineLimit(1)
                } else if state.idleIndicator == .field {
                    IslandCrestView(
                        cpuUsage: activity.state == .running ? max(hud.snapshot.cpuUsage, 0.38) : hud.snapshot.cpuUsage,
                        paused: !state.isVisible || cleanMode.isActive,
                        batteryPercent: currentBatteryPercent,
                        batteryPowerState: currentBatteryPowerState,
                        isChargeLimited: isBatteryChargeLimited
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.leading, hasNotch ? (topCornerRadius + 6) : 12)
        .padding(.trailing, hasNotch ? (topCornerRadius + 6) : 12)
        .frame(height: islandHeight, alignment: .center)
    }

    private var collapsedMediaWings: some View {
        HStack(spacing: 0) {
            // Left wing: crisp compact animated 3-bar waveform only
            HStack(spacing: 0) {
                AudioWaveformView(
                    isPlaying: true,
                    barWidth: 2.0,
                    maxHeight: 11,
                    spacing: 1.8,
                    color: Color(red: 0.30, green: 0.90, blue: 0.62)
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if hasNotch {
                Spacer(minLength: max(activeNotch.notchWidth - 4, 124))
            } else {
                Spacer(minLength: 8)
            }

            // Right wing: pure full-size 1.0x JuMi twin eyes
            HStack(spacing: 0) {
                if state.idleIndicator == .field {
                    IslandCrestView(
                        cpuUsage: hud.snapshot.cpuUsage,
                        paused: !state.isVisible || cleanMode.isActive,
                        batteryPercent: currentBatteryPercent,
                        batteryPowerState: currentBatteryPowerState,
                        isChargeLimited: isBatteryChargeLimited
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.leading, hasNotch ? (topCornerRadius + 6) : 12)
        .padding(.trailing, hasNotch ? (topCornerRadius + 6) : 12)
        .frame(height: islandHeight, alignment: .center)
    }

    // MARK: - Hover (Peek) State

    @ViewBuilder
    private var hoverPeekContent: some View {
        if let hudItem = state.transientHUD {
            hudFlashContent(hudItem)
        } else {
            HStack(spacing: 10) {
                if let activity = primaryActivity {
                    activityBadgeGlyph(for: activity.state, size: 12)
                    Text(activity.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if let progress = activity.progress, activity.state == .running {
                        Text("\(Int((min(1, max(0, progress)) * 100).rounded()))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.cyan)
                    } else {
                        Text(activity.source)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.55))
                            .lineLimit(1)
                    }
                } else if let info = media.current, info.isPlaying {
                    AudioWaveformView(
                        isPlaying: true,
                        barWidth: 2.1,
                        maxHeight: 12,
                        spacing: 1.7,
                        color: Color(red: 0.30, green: 0.90, blue: 0.62)
                    )
                    Text(info.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                } else if state.idleIndicator != .off {
                    IdleIndicatorView(
                        style: state.idleIndicator,
                        cpuUsage: hud.snapshot.cpuUsage,
                        compact: true,
                        paused: !state.isVisible || cleanMode.isActive,
                        batteryPercent: currentBatteryPercent,
                        batteryPowerState: currentBatteryPowerState,
                        isChargeLimited: isBatteryChargeLimited
                    )
                    Text("CPU \(Int((hud.snapshot.cpuUsage * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.white)
                        .lineLimit(1)

                    if let pct = currentBatteryPercent {
                        Circle()
                            .fill(Color.white.opacity(0.26))
                            .frame(width: 3, height: 3)

                        hoverBatteryBadge(percent: pct)
                    }
                    Spacer(minLength: 4)
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Text("LoongIsland")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.46))
            }
            .padding(.horizontal, safeInnerPadding)
            .padding(.top, hasNotch ? max(activeNotch.notchHeight - 16, 16) : 0)
            .frame(height: islandHeight, alignment: .center)
        }
    }

    // MARK: - Expanded State

    private var expandedContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(orderedTabs) { tab in
                        tabButton(for: tab)
                    }
                }
                .padding(3)
                .background(Capsule().fill(Color.white.opacity(0.08)))

                Spacer(minLength: 4)

                Button {
                    collapseIsland()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.72))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                }
                .buttonStyle(.plain)
                .help("收起 (Esc)")
            }
            .padding(.horizontal, safeInnerPadding - 2)
            .padding(.top, hasNotch ? max(activeNotch.notchHeight - 6, 22) : 12)
            .padding(.bottom, 8)

            Group {
                switch state.activeTab {
                case .agent:
                    AgentStatusView(agent: agent)
                case .media:
                    MediaView(media: media)
                case .hud:
                    SystemHUDView(
                        hud: hud,
                        battery: battery,
                        idleIndicator: $state.idleIndicator,
                        pauseFieldAnimation: !state.isVisible || state.expansion != .expanded || cleanMode.isActive,
                        onEnterCleanMode: {
                            collapseIsland()
                            cleanMode.enter()
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, safeInnerPadding - 2)

            Capsule()
                .fill(Color.white.opacity(0.16))
                .frame(width: 34, height: 3)
                .padding(.top, 6)
                .padding(.bottom, 8)
        }
    }

    private func tabButton(for tab: IslandTab) -> some View {
        let isSelected = state.activeTab == tab
        return Button {
            withAnimation(islandSpring) {
                state.activeTab = tab
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(tab.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.black : Color.white.opacity(0.72))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    Capsule().fill(Color.white)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    @ViewBuilder
    private func activityBadgeGlyph(for state: AgentTaskState, size: CGFloat) -> some View {
        switch state {
        case .running:
            AgentSpinnerGlyph(size: size, tint: AntigravityPalette.glacierCyan)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(Color(red: 0.30, green: 0.90, blue: 0.60))
        case .error:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.38, blue: 0.36))
        case .idle:
            Circle()
                .fill(Color.white.opacity(0.42))
                .frame(width: size * 0.7, height: size * 0.7)
        }
    }

    private func activityColor(for state: AgentTaskState) -> Color {
        switch state {
        case .running: return Color.cyan
        case .done: return Color(red: 0.30, green: 0.90, blue: 0.60)
        case .error: return Color(red: 1.0, green: 0.38, blue: 0.36)
        case .idle: return Color.white.opacity(0.55)
        }
    }

    private func hoverBatteryBadge(percent: Int) -> some View {
        let bt = battery.telemetry ?? hud.snapshot.batteryTelemetry
        let isCharging = currentBatteryPowerState == .charging
        let isLow = percent <= 20 && currentBatteryPowerState == .discharging
        let tint: Color = {
            if isLow { return Color(red: 1.0, green: 0.42, blue: 0.54) }
            if isCharging { return Color(red: 0.28, green: 0.94, blue: 0.72) }
            if isBatteryChargeLimited { return AntigravityPalette.glacierCyan }
            return Color.white.opacity(0.84)
        }()
        let symbol: String = {
            if isCharging { return "bolt.fill" }
            if isBatteryChargeLimited { return "shield.lefthalf.filled" }
            if isLow { return "battery.25percent" }
            return "battery.100percent"
        }()

        return HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
            Text("\(percent)%")
                .font(.system(size: 10.8, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
            if let powerW = bt?.batteryPowerW, abs(powerW) >= 0.4 {
                Text(String(format: "%.1fW", abs(powerW)))
                    .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.52))
                    .lineLimit(1)
            }
        }
    }

    private func resolvedHUDAccentColor(for item: SystemHUDItem) -> Color {
        let title = item.title
        if title.contains("极低") || title.contains("低电量") {
            return Color(red: 1.0, green: 0.42, blue: 0.54)
        }
        if title.contains("充满完成") {
            return Color(red: 0.28, green: 0.94, blue: 0.72)
        }
        if title.contains("停充") || title.contains("上限") {
            return AntigravityPalette.glacierCyan
        }
        return hudAccentColor(for: item.kind)
    }

    private func hudAccentColor(for kind: SystemHUDKind) -> Color {
        switch kind {
        case .volume: return Color(red: 0.38, green: 0.80, blue: 1.0)
        case .mute: return Color(red: 1.0, green: 0.45, blue: 0.40)
        case .inputSource: return Color(red: 0.72, green: 0.62, blue: 1.0)
        case .audioOutput: return Color(red: 0.32, green: 0.90, blue: 0.68)
        case .power: return Color(red: 0.34, green: 0.92, blue: 0.56)
        case .desktop: return AntigravityPalette.auroraViolet
        case .battery: return AntigravityPalette.glacierCyan
        }
    }

    private func handleHoverChange(_ hovering: Bool) {
        hoverWorkItem?.cancel()
        guard state.expansion != .expanded else { return }

        let delay: TimeInterval = hovering ? 0.08 : 0.22
        let work = DispatchWorkItem { [weak state] in
            guard let state else { return }
            guard state.expansion != .expanded else { return }
            withAnimation(islandSpring) {
                state.setHover(hovering)
            }
        }
        hoverWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func handleTap() {
        hoverWorkItem?.cancel()
        if state.expansion != .expanded {
            withAnimation(islandSpring) {
                state.expand(to: state.activeTab)
            }
        }
    }

    private func collapseIsland() {
        hoverWorkItem?.cancel()
        isFocused = false
        withAnimation(islandSpring) {
            state.collapse()
        }
    }
}
