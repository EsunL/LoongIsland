import SwiftUI

/// Native system telemetry + HUD control card for the `系统` tab.
/// Ultra-minimal hero card features the live interactive `AntigravityFieldView`
/// (hover to part/link particles, click for weightless ripple) and a single
/// discreet icon toggle button (`sparkles` / `eye.slash`) in the top-right corner.
struct SystemHUDView: View {
    @ObservedObject var hud: SystemHUDService
    @ObservedObject var battery: ChargeLimitManager
    @Binding var idleIndicator: IdleIndicatorStyle
    var pauseFieldAnimation: Bool = false
    var onEnterCleanMode: () -> Void = {}

    @State private var showAudioPicker: Bool = false
    @State private var showBatteryDetail: Bool = false

    private var snap: SystemSnapshot {
        hud.snapshot
    }

    private var cpuFraction: Double {
        min(1.0, max(0.0, snap.cpuUsage))
    }

    private var cpuIdlePercent: Int {
        let used = snap.cpuSystem + snap.cpuUser
        let base = used > 0 ? used : cpuFraction
        return max(0, min(100, Int(((1.0 - min(1.0, max(0.0, base))) * 100).rounded())))
    }

    private var memoryFraction: Double {
        guard snap.memoryTotalGB > 0 else { return 0 }
        return min(1.0, max(0.0, snap.memoryUsedGB / snap.memoryTotalGB))
    }

    private var storageFraction: Double {
        guard snap.storageTotalGB > 0 else { return 0 }
        return min(1.0, max(0.0, snap.storageUsedGB / snap.storageTotalGB))
    }

    private var volumeBinding: Binding<Double> {
        Binding(
            get: { snap.isMuted ? 0 : snap.volume },
            set: { newValue in
                hud.setVolume(newValue)
            }
        )
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if showBatteryDetail {
                BatteryDetailView(
                    battery: battery,
                    hud: hud,
                    onBack: {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                            showBatteryDetail = false
                        }
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 5) {
                        cpuHeroCard
                        metricsGrid
                        nativeControlsStrip
                        quickTogglesRow
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity.combined(with: .move(edge: .leading)))

                if showAudioPicker {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.16)) {
                                showAudioPicker = false
                            }
                        }

                    audioPickerPopover
                        .padding(.bottom, 34)
                        .transition(.opacity.combined(with: .move(edge: .bottom)).combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.24, dampingFraction: 0.82), value: showAudioPicker)
        .animation(.spring(response: 0.26, dampingFraction: 0.82), value: showBatteryDetail)
    }

    // MARK: - Top CPU Hero Card (Interactive Antigravity Field + Single Toggle Icon)

    private var cpuHeroCard: some View {
        ZStack {
            if idleIndicator == .field {
                AntigravityFieldView(
                    cpuUsage: snap.cpuUsage,
                    compact: false,
                    interactive: true,
                    paused: pauseFieldAnimation
                )
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            cpuHeroHeader
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
        }
        .frame(minHeight: 46)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.05, green: 0.06, blue: 0.11).opacity(0.92),
                            Color.white.opacity(0.05)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var cpuHeroHeader: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("CPU \(Int((cpuFraction * 100).rounded()))%")
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(cpuTint)
                    .lineLimit(1)

                cpuBreakdownText
            }
            .allowsHitTesting(false)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                activityMonitorButton
                fieldToggleButton
            }
        }
    }

    private var activityMonitorButton: some View {
        Button {
            hud.openActivityMonitor()
        } label: {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.76))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .overlay(
                    Circle().stroke(Color.white.opacity(0.11), lineWidth: 0.7)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("打开活动监视器")
    }

    private var cpuBreakdownText: some View {
        let sysPct = Int((snap.cpuSystem * 100).rounded())
        let usrPct = Int((snap.cpuUser * 100).rounded())
        return Text("系统 \(sysPct)% · 用户 \(usrPct)% · 空闲 \(cpuIdlePercent)%")
            .font(.system(size: 8.8, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(Color.white.opacity(0.62))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    private var fieldToggleButton: some View {
        let isFieldOn = idleIndicator == .field
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                idleIndicator = isFieldOn ? .off : .field
            }
        } label: {
            Image(systemName: isFieldOn ? "sparkles" : "eye.slash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isFieldOn ? cpuTint : Color.white.opacity(0.45))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(isFieldOn ? cpuTint.opacity(0.16) : Color.white.opacity(0.08))
                )
                .overlay(
                    Circle()
                        .stroke(isFieldOn ? cpuTint.opacity(0.32) : Color.white.opacity(0.10), lineWidth: 0.7)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("切换粒子场显示 / 隐藏")
    }

    // MARK: - Compact 2x2 Metrics Grid

    private var metricsGrid: some View {
        let columns = [
            GridItem(.flexible(), spacing: 6),
            GridItem(.flexible(), spacing: 6)
        ]
        return LazyVGrid(columns: columns, spacing: 5) {
            metricBox(
                icon: "memorychip",
                title: "内存",
                value: "\(Int((memoryFraction * 100).rounded()))%",
                tint: AntigravityPalette.auroraViolet
            ) {
                Text(
                    String(
                        format: "压力 %d%% · App %.1fG",
                        Int((min(1.0, max(0.0, snap.memoryPressure)) * 100).rounded()),
                        snap.memoryAppGB
                    )
                )
                .font(.system(size: 8.2, weight: .medium, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.52))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }

            metricBox(
                icon: "internaldrive.fill",
                title: "存储",
                value: snap.storageTotalGB > 0 ? "\(Int((storageFraction * 100).rounded()))%" : "—",
                tint: AntigravityPalette.electricSky
            ) {
                VStack(alignment: .leading, spacing: 2.5) {
                    if snap.storageTotalGB > 0 {
                        Text(String(format: "%.0f / %.0f GB", snap.storageUsedGB, snap.storageTotalGB))
                            .font(.system(size: 8.2, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.52))
                            .lineLimit(1)
                        slimBar(fraction: storageFraction, tint: AntigravityPalette.electricSky)
                    } else {
                        Text("读取中…")
                            .font(.system(size: 8.2))
                            .foregroundStyle(Color.white.opacity(0.42))
                    }
                }
            }

            Button {
                showAudioPicker = false
                withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                    showBatteryDetail = true
                }
            } label: {
                batteryCardBox
                    .contentShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("查看电池健康与充电限制")

            metricBox(
                icon: "network",
                title: "网络",
                value: formatRate(snap.networkDownloadKBps),
                valuePrefix: "↓",
                tint: AntigravityPalette.glacierCyan
            ) {
                HStack(spacing: 4) {
                    Text("↑ \(formatRate(snap.networkUploadKBps))")
                        .font(.system(size: 8.2, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.56))
                        .lineLimit(1)
                    if let ip = snap.localIPAddress, !ip.isEmpty {
                        Text("· \(ip)")
                            .font(.system(size: 8.0, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.44))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            }
        }
    }

    private var batteryCardBox: some View {
        let bt = battery.telemetry ?? snap.batteryTelemetry
        let badge: (String, Color)? = {
            guard let bt else { return nil }
            switch bt.powerState {
            case .charging: return ("充电", AntigravityPalette.glacierCyan)
            case .bypassAC: return ("旁路", AntigravityPalette.electricSky)
            case .discharging: return ("放电", AntigravityPalette.warmAmber)
            }
        }()

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: batteryIcon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(batteryColor)
                Text("电池")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.55))

                if let badge {
                    Text(badge.0)
                        .font(.system(size: 7.4, weight: .bold))
                        .foregroundStyle(badge.1)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(badge.1.opacity(0.16)))
                }

                Spacer(minLength: 2)

                Text(snap.hasBattery ? "\(snap.batteryLevel)%" : "AC")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.95))
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.38))
            }

            HStack(spacing: 4) {
                Text(batteryDetailLine)
                    .font(.system(size: 8.1, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.52))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                Spacer(minLength: 2)
                if let powerW = bt?.batteryPowerW ?? bt?.systemLoadW {
                    Text(String(format: "%.1fW", abs(powerW)))
                        .font(.system(size: 8.0, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.62))
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .fill(Color.white.opacity(0.058))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.7)
        )
    }

    private func metricBox<Detail: View>(
        icon: String,
        title: String,
        value: String,
        valuePrefix: String? = nil,
        tint: Color,
        @ViewBuilder detail: () -> Detail
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer(minLength: 2)
                HStack(spacing: 1) {
                    if let valuePrefix {
                        Text(valuePrefix)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(tint)
                    }
                    Text(value)
                        .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.95))
                        .lineLimit(1)
                }
            }

            detail()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .fill(Color.white.opacity(0.058))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .stroke(Color.white.opacity(0.068), lineWidth: 0.7)
        )
    }

    // MARK: - Bottom Native Controls Strip

    private var nativeControlsStrip: some View {
        HStack(spacing: 6) {
            Button {
                hud.toggleMute()
            } label: {
                Image(systemName: volumeIcon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(
                        snap.isMuted
                            ? AntigravityPalette.coralNebula
                            : AntigravityPalette.glacierCyan
                    )
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.white.opacity(0.09)))
            }
            .buttonStyle(.plain)
            .help(snap.isMuted ? "取消静音" : "静音")

            IslandCapsuleSlider(
                value: volumeBinding,
                range: 0...1,
                step: nil,
                gradientColors: snap.isMuted
                    ? [Color.white.opacity(0.28), Color.white.opacity(0.20)]
                    : [AntigravityPalette.glacierCyan, AntigravityPalette.electricSky]
            )
            .frame(minWidth: 74)

            Text(snap.isMuted ? "静音" : "\(Int((snap.volume * 100).rounded()))%")
                .font(.system(size: 9.2, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.76))
                .frame(width: 28, alignment: .trailing)

            Spacer(minLength: 2)

            controlChip(
                icon: "globe",
                text: shortLabel(snap.inputSourceName.isEmpty ? "输入" : snap.inputSourceName, maxLen: 6),
                tint: AntigravityPalette.auroraViolet
            )
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.058))
        )
    }

    // MARK: - One Switch 3-Toggle Quick Row

    private var quickTogglesRow: some View {
        HStack(spacing: 6) {
            audioOutputMenu
            cleanModeButton
            hideDesktopButton
        }
    }

    private var audioOutputMenu: some View {
        let iconName = audioOutputIcon(for: snap.outputDeviceName)
        let labelText = compactAudioOutputName(snap.outputDeviceName)

        return Button {
            if !showAudioPicker {
                hud.refreshOutputDevices()
            }
            withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                showAudioPicker.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: iconName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(showAudioPicker ? Color.black : AntigravityPalette.glacierCyan)
                Text(labelText)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(showAudioPicker ? Color.black : Color.white.opacity(0.88))
                    .lineLimit(1)
                Image(systemName: showAudioPicker ? "chevron.down" : "chevron.up")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(showAudioPicker ? Color.black.opacity(0.70) : Color.white.opacity(0.46))
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(showAudioPicker ? AntigravityPalette.glacierCyan : Color.white.opacity(0.068))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(
                        showAudioPicker ? AntigravityPalette.glacierCyan.opacity(0.9) : Color.white.opacity(0.08),
                        lineWidth: 0.7
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("切换音频输出设备")
    }

    private var audioPickerPopover: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("选择音频输出")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.55))
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showAudioPicker = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .frame(width: 16, height: 16)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 4)

            if hud.outputDevices.isEmpty {
                Text("未检测到硬件音频输出设备")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.white.opacity(0.48))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            } else {
                ForEach(hud.outputDevices) { device in
                    Button {
                        hud.setOutputDevice(device)
                        withAnimation(.easeOut(duration: 0.16)) {
                            showAudioPicker = false
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: audioOutputIcon(for: device.name))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(device.isDefault ? AntigravityPalette.glacierCyan : Color.white.opacity(0.65))
                                .frame(width: 14)

                            Text(device.name)
                                .font(.system(size: 10.5, weight: device.isDefault ? .semibold : .regular))
                                .foregroundStyle(Color.white.opacity(device.isDefault ? 0.96 : 0.78))
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if device.isDefault {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundStyle(AntigravityPalette.glacierCyan)
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(device.isDefault ? AntigravityPalette.glacierCyan.opacity(0.14) : Color.white.opacity(0.05))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if hud.outputDevices.count == 1 {
                    Text("暂无其他已连接的硬件音频设备")
                        .font(.system(size: 9))
                        .foregroundStyle(Color.white.opacity(0.40))
                        .padding(.horizontal, 6)
                        .padding(.top, 2)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: 260, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(red: 0.08, green: 0.09, blue: 0.13).opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.55), radius: 14, x: 0, y: 6)
    }

    private func audioOutputIcon(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods")
            || lower.contains("耳机")
            || lower.contains("headphone")
            || lower.contains("beats")
            || lower.contains("bose")
            || lower.contains("sony")
        {
            return "headphones"
        }
        return "speaker.wave.2.fill"
    }

    private func compactAudioOutputName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "音频输出" }
        let lower = trimmed.lowercased()
        if lower.contains("macbook") && (trimmed.contains("扬声器") || lower.contains("speaker")) {
            return "扬声器"
        }
        if lower.contains("airpods") {
            return "AirPods"
        }
        if trimmed.contains("耳机") || lower.contains("headphone") {
            return "耳机"
        }
        return shortLabel(trimmed, maxLen: 7)
    }

    private var cleanModeButton: some View {
        Button {
            onEnterCleanMode()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "keyboard")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(AntigravityPalette.electricSky)
                Text("清洁模式")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(0.068))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 0.7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("锁定键盘与屏幕，连按 3 次 Esc 解锁")
    }

    private var hideDesktopButton: some View {
        let isHidden = snap.isDesktopHidden
        return Button {
            hud.toggleDesktopVisibility()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isHidden ? "eye.slash.fill" : "desktopcomputer")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isHidden ? Color.black : AntigravityPalette.auroraViolet)
                Text(isHidden ? "桌面已隐" : "隐藏桌面")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isHidden ? Color.black : Color.white.opacity(0.88))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHidden ? AntigravityPalette.auroraViolet : Color.white.opacity(0.068))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isHidden ? AntigravityPalette.auroraViolet.opacity(0.9) : Color.white.opacity(0.08), lineWidth: 0.7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(isHidden ? "恢复显示桌面图标" : "隐藏桌面图标")
    }

    private func controlChip(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 8.8, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.82))
                .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }

    private func slimBar(fraction: Double, tint: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.12))
                    .frame(height: 3)
                Capsule()
                    .fill(tint)
                    .frame(width: max(3, proxy.size.width * fraction), height: 3)
                    .animation(.easeInOut(duration: 0.3), value: fraction)
            }
        }
        .frame(height: 3)
    }

    // MARK: - Formatting Helpers

    private var batteryDetailLine: String {
        guard snap.hasBattery else { return "外接电源供电" }
        var parts: [String] = []
        if let maxCap = snap.batteryMaxCapacity {
            parts.append("健康\(maxCap)%")
        } else {
            parts.append(snap.isCharging ? "充电中" : "电池")
        }
        if let cycles = snap.batteryCycleCount {
            parts.append("\(cycles)次")
        }
        if let tempC = snap.batteryTemperatureC {
            parts.append(String(format: "%.1f°C", tempC))
        }
        return parts.joined(separator: " · ")
    }

    private func formatRate(_ kbps: Double) -> String {
        let safe = max(0, kbps)
        if safe >= 1024 {
            return String(format: "%.1f MB/s", safe / 1024.0)
        }
        if safe >= 100 {
            return String(format: "%.0f KB/s", safe)
        }
        return String(format: "%.1f KB/s", safe)
    }

    private func shortLabel(_ value: String, maxLen: Int) -> String {
        if value.count <= maxLen { return value }
        return String(value.prefix(maxLen)) + "…"
    }

    private var cpuTint: Color {
        AntigravityPalette.accent(for: cpuFraction)
    }

    private var volumeIcon: String {
        if snap.isMuted || snap.volume <= 0.001 { return "speaker.slash.fill" }
        if snap.volume < 0.34 { return "speaker.wave.1.fill" }
        if snap.volume < 0.68 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private var batteryIcon: String {
        guard snap.hasBattery else { return "powerplug.fill" }
        if snap.isCharging { return "battery.100.bolt" }
        switch snap.batteryLevel {
        case 80...100: return "battery.100"
        case 55..<80: return "battery.75"
        case 30..<55: return "battery.50"
        case 12..<30: return "battery.25"
        default: return "battery.0"
        }
    }

    private var batteryColor: Color {
        guard snap.hasBattery else { return AntigravityPalette.glacierCyan }
        if snap.isCharging { return AntigravityPalette.glacierCyan }
        if snap.batteryLevel <= 20 { return AntigravityPalette.coralNebula }
        return Color(red: 0.34, green: 0.90, blue: 0.62)
    }
}
