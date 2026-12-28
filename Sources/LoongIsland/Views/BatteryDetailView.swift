import AppKit
import SwiftUI

/// In-panel dark-glass Battery Health & Charge Limit detail view.
/// Opened by clicking the 电池 card in `SystemHUDView` (no 4th tab).
struct BatteryDetailView: View {
    @ObservedObject var battery: ChargeLimitManager
    @ObservedObject var hud: SystemHUDService
    let onBack: () -> Void

    private var telemetry: BatteryTelemetry? {
        battery.telemetry ?? hud.snapshot.batteryTelemetry
    }

    private var canControlCharging: Bool {
        if case .ready = battery.helperState,
           battery.conflictingHelpers.isEmpty,
           battery.helperStatus?.supportsChargeLimit == true
        {
            return true
        }
        return false
    }

    private var supportsDischarge: Bool {
        battery.helperStatus?.supportsDischarge == true
    }

    private var limitSliderBinding: Binding<Double> {
        Binding(
            get: { Double(battery.chargeLimitPercent) },
            set: { battery.chargeLimitPercent = min(100, max(50, Int($0.rounded()))) }
        )
    }

    private var hysteresisBinding: Binding<Double> {
        Binding(
            get: { Double(battery.hysteresisPercent) },
            set: { battery.hysteresisPercent = min(10, max(3, Int($0.rounded()))) }
        )
    }

    var body: some View {
        VStack(spacing: 6) {
            headerBar

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    if !battery.conflictingHelpers.isEmpty {
                        conflictBanner
                    }

                    telemetryCard
                    helperStatusCard
                    controlsCard
                    statusFooter
                }
                .padding(.bottom, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 6) {
            Button {
                onBack()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("返回")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(Color.white.opacity(0.86))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(Color.white.opacity(0.09)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Text("电池健康与充电限制")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.76))

            Spacer()

            if let t = telemetry {
                stateBadge(for: t.powerState)
            }
        }
    }

    // MARK: - 1. Conflict Alert Banner

    private var conflictBanner: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AntigravityPalette.coralNebula)
                Text("检测到冲突的充电控制工具，已禁用写入")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(AntigravityPalette.coralNebula)
            }
            Text(battery.conflictingHelpers.joined(separator: "、"))
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.65))
                .lineLimit(2)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AntigravityPalette.coralNebula.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(AntigravityPalette.coralNebula.opacity(0.35), lineWidth: 0.75)
        )
    }

    // MARK: - 2. Real Power Telemetry Card

    private var telemetryCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let t = telemetry {
                HStack(spacing: 8) {
                    Text("\(t.percent)%")
                        .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.white)

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 5) {
                            Text(powerSummaryText(t))
                                .font(.system(size: 8.8, weight: .medium, design: .rounded).monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.76))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        Text(healthSummaryText(t))
                            .font(.system(size: 8.4, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.52))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }

                    Spacer(minLength: 2)
                }

                if let adapterName = t.adapterName, !adapterName.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "powerplug.fill")
                            .font(.system(size: 8.2))
                            .foregroundStyle(AntigravityPalette.glacierCyan)
                        Text(adapterName + (t.adapterWatts.map { " · \($0)W" } ?? ""))
                            .font(.system(size: 8.3))
                            .foregroundStyle(Color.white.opacity(0.52))
                            .lineLimit(1)
                    }
                }
            } else {
                Text("正在读取 AppleSmartBattery 遥测数据…")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Color.white.opacity(0.50))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    // MARK: - 3. Helper Status & SMC Capability Card

    private var helperStatusCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(helperStatusColor)
                    .frame(width: 6, height: 6)
                Text(helperStatusTitle)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.88))
                Spacer()
                if let status = battery.helperStatus {
                    Text(status.chipModel)
                        .font(.system(size: 8.2, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .lineLimit(1)
                }
            }

            if let status = battery.helperStatus {
                let chargeKeys = status.chargeControlKeys.isEmpty ? "无" : status.chargeControlKeys.joined(separator: ",")
                let dischargeKeys = status.dischargeControlKeys.isEmpty ? "无" : status.dischargeControlKeys.joined(separator: ",")
                Text("SMC 限充键: \(chargeKeys) · 放电键: \(dischargeKeys)")
                    .font(.system(size: 8.2, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.48))
                    .lineLimit(1)
            } else if case .failed(let msg) = battery.helperState {
                Text(msg)
                    .font(.system(size: 8.2))
                    .foregroundStyle(AntigravityPalette.coralNebula.opacity(0.92))
                    .lineLimit(2)
            } else if case .unsupported(let msg) = battery.helperState {
                Text(msg)
                    .font(.system(size: 8.2))
                    .foregroundStyle(AntigravityPalette.warmAmber.opacity(0.92))
                    .lineLimit(2)
            }

            HStack(spacing: 5) {
                switch battery.helperState {
                case .notInstalled, .failed:
                    smallActionButton(title: "安装/启用 Helper", tint: AntigravityPalette.glacierCyan) {
                        battery.installHelper()
                    }
                case .awaitingApproval:
                    smallActionButton(title: "打开登录项设置", tint: AntigravityPalette.warmAmber) {
                        openLoginItemsSettings()
                    }
                case .ready:
                    smallActionButton(title: "卸载并恢复默认", tint: AntigravityPalette.coralNebula) {
                        battery.uninstallAndRestore()
                    }
                case .unsupported:
                    EmptyView()
                }

                smallActionButton(title: "刷新检测", tint: Color.white.opacity(0.76)) {
                    battery.refreshHelperStatus()
                }

                Spacer()
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    // MARK: - 4. Charge Limit Controls Card

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("启用充电限制")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(canControlCharging ? 0.92 : 0.45))
                Spacer()
                Toggle("", isOn: $battery.isLimitEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .tint(AntigravityPalette.glacierCyan)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("充电上限")
                        .font(.system(size: 9.0, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.65))
                    Spacer()
                    Text("\(battery.chargeLimitPercent)%")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(AntigravityPalette.glacierCyan)
                }
                IslandCapsuleSlider(
                    value: limitSliderBinding,
                    range: 50...100,
                    step: 1,
                    gradientColors: [
                        AntigravityPalette.glacierCyan,
                        AntigravityPalette.electricSky
                    ],
                    isDisabled: !canControlCharging
                )
            }

            VStack(alignment: .leading, spacing: 2) {
                let resumeAt = max(40, battery.chargeLimitPercent - battery.hysteresisPercent)
                HStack {
                    Text("滞回区间（低于 \(resumeAt)% 恢复充电）")
                        .font(.system(size: 8.8, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.60))
                    Spacer()
                    Text("\(battery.hysteresisPercent)%")
                        .font(.system(size: 9.0, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(AntigravityPalette.auroraViolet)
                }
                IslandCapsuleSlider(
                    value: hysteresisBinding,
                    range: 3...10,
                    step: 1,
                    gradientColors: [
                        AntigravityPalette.auroraViolet,
                        AntigravityPalette.glacierCyan
                    ],
                    isDisabled: !canControlCharging
                )
            }

            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("允许高于上限时放电")
                        .font(.system(size: 9.2, weight: .medium))
                        .foregroundStyle(Color.white.opacity(supportsDischarge ? 0.85 : 0.42))
                    if !supportsDischarge {
                        Text("当前机型未检测到 SMC 放电控制键")
                            .font(.system(size: 7.8))
                            .foregroundStyle(Color.white.opacity(0.36))
                    }
                }
                Spacer()
                Toggle("", isOn: $battery.allowDischargeAboveLimit)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .disabled(!supportsDischarge)
            }

            HStack {
                Text("睡眠时保持限充")
                    .font(.system(size: 9.2, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.85))
                Spacer()
                Toggle("", isOn: $battery.keepLimitDuringSleep)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }

            Button {
                battery.isTopUpActive.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: battery.isTopUpActive ? "arrow.uturn.backward.circle.fill" : "bolt.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(battery.isTopUpActive ? "恢复限充" : "临时充满至 100%")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(battery.isTopUpActive ? Color.black : AntigravityPalette.warmAmber)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(battery.isTopUpActive ? AntigravityPalette.warmAmber : AntigravityPalette.warmAmber.opacity(0.14))
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .disabled(!canControlCharging)
        .opacity(canControlCharging ? 1.0 : 0.62)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .overlay(cardBorder)
    }

    // MARK: - 5. Live Status / Error Footer

    private var statusFooter: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(limitStatusColor)
                .frame(width: 5, height: 5)
            Text(limitStatusMessage)
                .font(.system(size: 8.6, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.68))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.045))
        )
    }

    // MARK: - Helpers

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.white.opacity(0.058))
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(Color.white.opacity(0.075), lineWidth: 0.7)
    }

    private func smallActionButton(title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 8.6, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    Capsule().fill(tint.opacity(0.14))
                )
                .overlay(
                    Capsule().stroke(tint.opacity(0.28), lineWidth: 0.65)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func stateBadge(for state: BatteryPowerState) -> some View {
        let (label, color): (String, Color) = {
            switch state {
            case .charging: return ("充电中", AntigravityPalette.glacierCyan)
            case .bypassAC: return ("旁路供电", AntigravityPalette.electricSky)
            case .discharging: return ("放电中", AntigravityPalette.warmAmber)
            }
        }()
        return Text(label)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.16)))
    }

    private func powerSummaryText(_ t: BatteryTelemetry) -> String {
        var parts: [String] = []
        if let load = t.systemLoadW { parts.append(String(format: "负载 %.1fW", load)) }
        if let pIn = t.systemPowerInW { parts.append(String(format: "适配器 %.1fW", pIn)) }
        if let batt = t.batteryPowerW {
            let sign = batt >= 0 ? "+" : ""
            parts.append(String(format: "电池 %@%.1fW", sign, batt))
        } else {
            parts.append("\(t.amperageMA)mA")
        }
        return parts.joined(separator: " · ")
    }

    private func healthSummaryText(_ t: BatteryTelemetry) -> String {
        var parts: [String] = []
        if let h = t.healthPercent { parts.append("健康 \(h)%") }
        if let c = t.cycleCount { parts.append("\(c) 次循环") }
        if let temp = t.temperatureC { parts.append(String(format: "%.1f°C", temp)) }
        return parts.isEmpty ? "电压 \(t.voltageMV)mV" : parts.joined(separator: " · ")
    }

    private var helperStatusTitle: String {
        switch battery.helperState {
        case .notInstalled: return "Helper 未安装（当前为只读遥测模式）"
        case .awaitingApproval: return "等待系统设置批准登录项"
        case .ready: return "特权 Helper 已就绪"
        case .unsupported: return "当前环境暂不支持写入"
        case .failed: return "Helper 状态异常"
        }
    }

    private var helperStatusColor: Color {
        switch battery.helperState {
        case .ready: return Color(red: 0.30, green: 0.90, blue: 0.62)
        case .awaitingApproval: return AntigravityPalette.warmAmber
        case .notInstalled: return Color.white.opacity(0.45)
        case .unsupported: return AntigravityPalette.warmAmber
        case .failed: return AntigravityPalette.coralNebula
        }
    }

    private var limitStatusMessage: String {
        switch battery.limitStatus {
        case .disabled:
            return "充电限制已关闭（系统默认充电策略）"
        case .idleReadOnly:
            return "只读遥测模式：安装并批准 Helper 后可启用限充"
        case .chargingAllowed:
            if isCHIEOnly {
                return "当前允许充电（M3 CHIE 恢复 AC 握手约需 30–60 秒），达到 \(battery.chargeLimitPercent)% 后将停充"
            }
            return "当前允许充电，达到 \(battery.chargeLimitPercent)% 后将切换为旁路供电"
        case .limitedBypass:
            let resumeAt = max(40, battery.chargeLimitPercent - battery.hysteresisPercent)
            if isCHIEOnly {
                return "已停充（断开适配器），低于 \(resumeAt)% 自动恢复（恢复握手约需 30–60 秒）"
            }
            return "当前已达上限，已停止充电（旁路供电保护电池）"
        case .dischargingToLimit:
            return "高于上限，正在受控放电至目标电量"
        case .toppingUp:
            return "临时充满模式：达到 99%+ 后将自动恢复限充"
        case .verifying(let detail):
            return "正在验证硬件响应：\(detail)"
        case .conflictBlocked(let names):
            return "已阻断写入（检测到冲突工具：\(names.joined(separator: ", "))）"
        case .error(let message):
            return "错误：\(message)"
        }
    }

    private var isCHIEOnly: Bool {
        battery.helperStatus?.chargeControlKeys == ["CHIE"]
    }

    private var limitStatusColor: Color {
        switch battery.limitStatus {
        case .limitedBypass, .chargingAllowed: return AntigravityPalette.glacierCyan
        case .dischargingToLimit, .toppingUp, .verifying: return AntigravityPalette.warmAmber
        case .conflictBlocked, .error: return AntigravityPalette.coralNebula
        case .disabled, .idleReadOnly: return Color.white.opacity(0.40)
        }
    }

    private func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Custom dark-glass capsule slider styled to match the obsidian Dynamic Island aesthetic.
/// Shared across `SystemHUDView` (Volume) and `BatteryDetailView` (Charge Limit / Hysteresis).
struct IslandCapsuleSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let gradientColors: [Color]
    var isDisabled: Bool = false

    @State private var isDragging: Bool = false

    private var fraction: Double {
        let span = max(0.0001, range.upperBound - range.lowerBound)
        return min(1.0, max(0.0, (value - range.lowerBound) / span))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let thumbBase: CGFloat = 12
            let thumbSize: CGFloat = isDragging ? 14 : thumbBase
            let travel = max(0, width - thumbBase)
            let fillWidth = max(4, thumbBase * 0.5 + travel * fraction)
            let thumbX = travel * fraction + thumbBase * 0.5

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.14))
                    .frame(height: 4)

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: gradientColors,
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: min(width, fillWidth), height: 4)

                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: Color.black.opacity(0.45), radius: 3, x: 0, y: 1)
                    .shadow(
                        color: (gradientColors.first ?? .white).opacity(isDragging ? 0.65 : 0.25),
                        radius: isDragging ? 5 : 2,
                        x: 0,
                        y: 0
                    )
                    .position(x: thumbX, y: proxy.size.height * 0.5)
                    .animation(.spring(response: 0.18, dampingFraction: 0.72), value: isDragging)
            }
            .frame(height: 22)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard !isDisabled else { return }
                        isDragging = true
                        let raw = min(1.0, max(0.0, Double((gesture.location.x - thumbBase * 0.5) / max(1, travel))))
                        let unstepped = range.lowerBound + raw * (range.upperBound - range.lowerBound)
                        let finalValue: Double
                        if let step, step > 0 {
                            finalValue = (unstepped / step).rounded() * step
                        } else {
                            finalValue = unstepped
                        }
                        value = min(range.upperBound, max(range.lowerBound, finalValue))
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
        }
        .frame(height: 22)
        .opacity(isDisabled ? 0.40 : 1.0)
    }
}
