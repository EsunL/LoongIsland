import SwiftUI

/// Ambient aurora particle palette used by the crest glow and expanded hero card.
enum AntigravityPalette {
    static let auroraViolet = Color(red: 124 / 255, green: 123 / 255, blue: 255 / 255) // #7C7BFF
    static let glacierCyan  = Color(red: 61 / 255,  green: 230 / 255, blue: 245 / 255) // #3DE6F5
    static let electricSky  = Color(red: 94 / 255,  green: 168 / 255, blue: 255 / 255) // #5EA8FF
    static let warmAmber    = Color(red: 255 / 255, green: 201 / 255, blue: 107 / 255) // #FFC96B
    static let coralNebula  = Color(red: 255 / 255, green: 143 / 255, blue: 179 / 255) // #FF8FB3

    static let all: [Color] = [
        auroraViolet,
        glacierCyan,
        electricSky,
        warmAmber,
        coralNebula
    ]

    /// Smooth accent tint derived from CPU usage using the Antigravity palette.
    static func accent(for cpu: Double) -> Color {
        let clamped = min(1.0, max(0.0, cpu))
        switch clamped {
        case ..<0.25:
            return glacierCyan
        case ..<0.55:
            return electricSky
        case ..<0.78:
            return warmAmber
        default:
            return coralNebula
        }
    }
}

/// Minimal idle indicator wrapper:
/// - `.field`:
///   - `compact == true`: ultra-lightweight GPU-composited `IslandCrestView` (灵动双光瞳, ~0% idle CPU)
///   - `compact == false`: full interactive `AntigravityFieldView` particle constellation
/// - `.off`: empty (pure black notch)
struct IdleIndicatorView: View {
    let style: IdleIndicatorStyle
    let cpuUsage: Double
    var compact: Bool = true
    var paused: Bool = false
    var batteryPercent: Int? = nil
    var batteryPowerState: BatteryPowerState? = nil
    var isChargeLimited: Bool = false

    static func tint(for cpu: Double) -> Color {
        AntigravityPalette.accent(for: cpu)
    }

    var body: some View {
        switch style {
        case .field:
            if compact {
                IslandCrestView(
                    cpuUsage: cpuUsage,
                    paused: paused,
                    batteryPercent: batteryPercent,
                    batteryPowerState: batteryPowerState,
                    isChargeLimited: isChargeLimited
                )
            } else {
                AntigravityFieldView(cpuUsage: cpuUsage, compact: false, paused: paused)
            }
        case .off:
            Color.clear
        }
    }
}

// MARK: - JuMi 橘秘 × 4 态自动变脸双瞳 (Official Star White + JuMi Orange)

/// Signature JuMi brand companion living inside the pure-black MacBook notch wing.
/// `#F8FAFC` Star White + `#F26A3D` JuMi Orange rounded-square tittle with soft ambient glow
/// (no harsh specular dots, pure GPU-composited SwiftUI animations, zero `cat_*.png` assets).
///
/// Priority order:
/// 1. Low Battery (`<= 20%` discharging): drowsy coral/amber slow pulse
/// 2. High CPU (`> 55%`): focused slanted JuMi Orange + Amber blades + speed streaks
/// 3. Charging: smiling crescent arcs + breathing mint-cyan energy underline
/// 4. Charge-Limit Hold: serene Star White orb + JuMi Orange square linked by a star-bridge
/// 5. Moderate CPU (`25%–55%`): playful alternating hop + faint trailing spark
/// 6. Idle (`< 25%`): curious glance, gentle tilt, natural blink
struct IslandCrestView: View {
    let cpuUsage: Double
    var paused: Bool = false
    var batteryPercent: Int? = nil
    var batteryPowerState: BatteryPowerState? = nil
    var isChargeLimited: Bool = false

    private enum JuMiColors {
        static let white  = Color(red: 248 / 255, green: 250 / 255, blue: 252 / 255) // #F8FAFC
        static let orange = Color(red: 242 / 255, green: 106 / 255, blue: 61 / 255)  // #F26A3D
        static let amber  = Color(red: 255 / 255, green: 198 / 255, blue: 96 / 255)  // #FFC660
        static let mint   = Color(red: 110 / 255, green: 245 / 255, blue: 200 / 255) // #6EF5C8
        static let coral  = Color(red: 255 / 255, green: 107 / 255, blue: 138 / 255) // #FF6B8A
    }

    private enum MoodState: Equatable {
        case lowBattery
        case turbo
        case charging
        case limitedHold
        case moderate
        case idle
    }

    @State private var beat: Int = 0
    @State private var gazeX: CGFloat = 0
    @State private var leftBobY: CGFloat = 0
    @State private var rightBobY: CGFloat = 0
    @State private var headTilt: Double = 0
    @State private var isBlinking: Bool = false
    @State private var pulsePhase: Bool = false
    @State private var animTask: Task<Void, Never>?

    private var clampedCPU: Double {
        min(1.0, max(0.0, cpuUsage))
    }

    private var isCriticalBattery: Bool {
        guard let pct = batteryPercent else { return false }
        return pct <= 10 && batteryPowerState == .discharging
    }

    private var mood: MoodState {
        if let pct = batteryPercent, pct <= 20 && batteryPowerState == .discharging {
            return .lowBattery
        }
        if clampedCPU > 0.55 {
            return .turbo
        }
        if batteryPowerState == .charging {
            return .charging
        }
        if isChargeLimited && batteryPowerState != .discharging {
            return .limitedHold
        }
        if clampedCPU >= 0.25 {
            return .moderate
        }
        return .idle
    }

    private var nextBeatInterval: Double {
        switch mood {
        case .lowBattery:
            return isCriticalBattery ? 0.55 : 1.10
        case .turbo:
            let t = (clampedCPU - 0.55) / 0.45
            return 0.22 - min(1.0, max(0.0, t)) * 0.07
        case .charging:
            return 1.35
        case .limitedHold:
            return 1.75
        case .moderate:
            let t = (clampedCPU - 0.25) / 0.30
            return 0.40 - min(1.0, max(0.0, t)) * 0.14
        case .idle:
            return Double.random(in: 1.30...1.70)
        }
    }

    var body: some View {
        ZStack {
            // Soft ambient aura glow behind the twin eyes
            ambientAura

            switch mood {
            case .lowBattery:
                lowBatteryEyes
            case .turbo:
                turboBladeEyes
            case .charging:
                chargingSmileEyes
            case .limitedHold:
                limitedBridgeEyes
            case .moderate:
                moderateHopEyes
            case .idle:
                idleJuMiEyes
            }
        }
        .frame(width: 34, height: 22)
        .onAppear {
            startAnimLoop()
        }
        .onChange(of: paused) { _, newPaused in
            if newPaused {
                stopAnimLoop()
                resetPose()
            } else {
                startAnimLoop()
            }
        }
        .onDisappear {
            stopAnimLoop()
        }
    }

    // MARK: - Ambient Soft Glow

    private var ambientAura: some View {
        let (leftC, rightC, intensity): (Color, Color, Double) = {
            switch mood {
            case .lowBattery:
                return (JuMiColors.coral, JuMiColors.amber, pulsePhase ? 0.40 : 0.20)
            case .turbo:
                return (JuMiColors.orange, JuMiColors.amber, pulsePhase ? 0.44 : 0.24)
            case .charging:
                return (JuMiColors.white, JuMiColors.mint, pulsePhase ? 0.32 : 0.18)
            case .limitedHold:
                return (JuMiColors.white, JuMiColors.orange, pulsePhase ? 0.34 : 0.20)
            case .moderate, .idle:
                return (JuMiColors.white, JuMiColors.orange, pulsePhase ? 0.28 : 0.16)
            }
        }()

        return Capsule()
            .fill(
                LinearGradient(
                    colors: [leftC.opacity(intensity), rightC.opacity(intensity)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(width: 28, height: 11)
            .blur(radius: 4.8)
            .offset(x: gazeX * 0.45)
    }

    // MARK: - State 1: Idle (#F8FAFC capsule + #F26A3D rounded-square)

    private var idleJuMiEyes: some View {
        HStack(spacing: 5.5) {
            Capsule(style: .continuous)
                .fill(JuMiColors.white)
                .frame(width: 6.4, height: 8.2)
                .shadow(color: JuMiColors.white.opacity(0.45), radius: 2.6)
                .offset(y: leftBobY)

            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(JuMiColors.orange)
                .frame(width: 7.4, height: 7.4)
                .shadow(color: JuMiColors.orange.opacity(0.68), radius: 3.0)
                .offset(y: rightBobY)
        }
        .scaleEffect(y: isBlinking ? 0.12 : 1.0, anchor: .center)
        .rotationEffect(.degrees(headTilt))
        .offset(x: gazeX)
    }

    // MARK: - State 2: Moderate CPU Hop + Trailing Spark

    private var moderateHopEyes: some View {
        ZStack {
            Circle()
                .fill(JuMiColors.orange.opacity(pulsePhase ? 0.72 : 0.22))
                .frame(width: 3.0, height: 3.0)
                .offset(x: pulsePhase ? -13.5 : -9.8, y: pulsePhase ? 1.8 : -1.2)
                .blur(radius: 0.4)

            HStack(spacing: 5.2) {
                Capsule(style: .continuous)
                    .fill(JuMiColors.white)
                    .frame(width: 6.2, height: 8.4)
                    .shadow(color: JuMiColors.white.opacity(0.50), radius: 2.8)
                    .offset(y: leftBobY)

                RoundedRectangle(cornerRadius: 2.4, style: .continuous)
                    .fill(JuMiColors.orange)
                    .frame(width: 7.2, height: 7.2)
                    .shadow(color: JuMiColors.orange.opacity(0.75), radius: 3.2)
                    .offset(y: rightBobY)
            }
            .rotationEffect(.degrees(headTilt))
            .offset(x: gazeX)
        }
    }

    // MARK: - State 3: Charging (Iconic JuMi Eyes + Soft Mint Micro-Pulse LED)

    private var chargingSmileEyes: some View {
        ZStack {
            HStack(spacing: 5.5) {
                Capsule(style: .continuous)
                    .fill(JuMiColors.white)
                    .frame(width: 6.4, height: 8.2)
                    .shadow(color: JuMiColors.mint.opacity(pulsePhase ? 0.62 : 0.28), radius: 3.4)

                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(JuMiColors.orange)
                    .frame(width: 7.4, height: 7.4)
                    .shadow(color: JuMiColors.mint.opacity(pulsePhase ? 0.56 : 0.22), radius: 3.4)
            }
            .offset(y: 0.6)

            // Ultra-refined hardware-LED style mint micro-pulse dot
            Circle()
                .fill(JuMiColors.mint)
                .frame(width: 3.2, height: 3.2)
                .shadow(color: JuMiColors.mint.opacity(pulsePhase ? 0.95 : 0.35), radius: 2.4)
                .opacity(pulsePhase ? 0.96 : 0.32)
                .scaleEffect(pulsePhase ? 1.12 : 0.85)
                .offset(x: -0.3, y: -7.2)
        }
    }

    // MARK: - State 4: 80% Charge-Limit Hold (Star White Orb + Star Bridge + JuMi Orange Square)

    private var limitedBridgeEyes: some View {
        ZStack {
            // Delicate glowing white → orange star-bridge connecting the twin forms
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            JuMiColors.white.opacity(pulsePhase ? 0.85 : 0.35),
                            JuMiColors.orange.opacity(pulsePhase ? 0.90 : 0.40)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: 11, height: 1.8)
                .blur(radius: 0.35)
                .shadow(color: JuMiColors.orange.opacity(0.50), radius: 2.2)

            HStack(spacing: 6.2) {
                Circle()
                    .fill(JuMiColors.white)
                    .frame(width: 7.6, height: 7.6)
                    .shadow(color: JuMiColors.white.opacity(0.52), radius: 2.8)

                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(JuMiColors.orange)
                    .frame(width: 7.4, height: 7.4)
                    .shadow(color: JuMiColors.orange.opacity(0.74), radius: 3.2)
            }
            .offset(y: pulsePhase ? -0.5 : 0.5)
        }
    }

    // MARK: - State 5: High CPU Turbo (Slanted JuMi Orange + Amber Blades + Speed Streaks)

    private var turboBladeEyes: some View {
        ZStack {
            Capsule()
                .fill(JuMiColors.orange.opacity(pulsePhase ? 0.88 : 0.25))
                .frame(width: pulsePhase ? 8.2 : 5.0, height: 1.7)
                .offset(x: pulsePhase ? -13.2 : -10.5, y: -2.8)

            Capsule()
                .fill(JuMiColors.amber.opacity(pulsePhase ? 0.28 : 0.88))
                .frame(width: pulsePhase ? 5.0 : 8.5, height: 1.7)
                .offset(x: pulsePhase ? -10.8 : -13.5, y: 2.6)

            HStack(spacing: 4.4) {
                Capsule(style: .continuous)
                    .fill(JuMiColors.orange)
                    .frame(width: 8.6, height: 3.8)
                    .rotationEffect(.degrees(14))
                    .shadow(color: JuMiColors.orange.opacity(0.88), radius: 3.6)
                    .offset(y: leftBobY)

                Capsule(style: .continuous)
                    .fill(JuMiColors.amber)
                    .frame(width: 8.6, height: 3.8)
                    .rotationEffect(.degrees(-14))
                    .shadow(color: JuMiColors.amber.opacity(0.85), radius: 3.6)
                    .offset(y: rightBobY)
            }
            .rotationEffect(.degrees(headTilt))
            .offset(x: gazeX)
        }
    }

    // MARK: - State 6: Low Battery Drowsy Eyes (Coral + Amber)

    private var lowBatteryEyes: some View {
        HStack(spacing: 5.0) {
            Capsule(style: .continuous)
                .fill(JuMiColors.coral)
                .frame(width: 7.4, height: 3.8)
                .rotationEffect(.degrees(-8))
                .shadow(color: JuMiColors.coral.opacity(pulsePhase ? 0.88 : 0.42), radius: 3.2)

            Capsule(style: .continuous)
                .fill(JuMiColors.amber)
                .frame(width: 7.4, height: 3.8)
                .rotationEffect(.degrees(8))
                .shadow(color: JuMiColors.amber.opacity(pulsePhase ? 0.85 : 0.38), radius: 3.2)
        }
        .rotationEffect(.degrees(headTilt))
        .offset(y: pulsePhase ? 1.0 : 0.0)
    }

    // MARK: - Cooperative Beat Loop

    private func startAnimLoop() {
        guard !paused else { return }
        stopAnimLoop()
        animTask = Task { @MainActor in
            while !Task.isCancelled {
                await performBeat()
                let delay = nextBeatInterval
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                if Task.isCancelled { break }
            }
        }
    }

    private func stopAnimLoop() {
        animTask?.cancel()
        animTask = nil
    }

    private func resetPose() {
        gazeX = 0
        leftBobY = 0
        rightBobY = 0
        headTilt = 0
        isBlinking = false
        pulsePhase = false
    }

    private func performBeat() async {
        beat += 1
        switch mood {
        case .lowBattery:
            withAnimation(.easeInOut(duration: isCriticalBattery ? 0.45 : 0.90)) {
                gazeX = 0
                headTilt = beat % 2 == 0 ? -2.0 : 2.0
                pulsePhase.toggle()
                isBlinking = false
            }

        case .turbo:
            let up = beat % 2 == 0
            withAnimation(.spring(response: 0.14, dampingFraction: 0.68)) {
                gazeX = up ? 2.4 : 1.0
                headTilt = up ? 3.5 : 0.5
                leftBobY = up ? -2.0 : 1.5
                rightBobY = up ? 1.4 : -2.0
                pulsePhase = up
                isBlinking = false
            }

        case .charging:
            withAnimation(.easeInOut(duration: 1.25)) {
                gazeX = 0
                headTilt = 0
                leftBobY = 0
                rightBobY = 0
                pulsePhase.toggle()
                isBlinking = false
            }

        case .limitedHold:
            withAnimation(.easeInOut(duration: 1.60)) {
                gazeX = 0
                headTilt = 0
                leftBobY = 0
                rightBobY = 0
                pulsePhase.toggle()
                isBlinking = false
            }

        case .moderate:
            let up = beat % 2 == 0
            withAnimation(.spring(response: 0.22, dampingFraction: 0.62)) {
                gazeX = 1.0
                headTilt = 4.5
                leftBobY = up ? -2.4 : 1.8
                rightBobY = up ? 1.8 : -2.4
                pulsePhase = up
                isBlinking = false
            }

        case .idle:
            let step = beat % 6
            switch step {
            case 0:
                withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                    gazeX = -2.4
                    headTilt = -5.0
                    leftBobY = -0.6
                    rightBobY = -0.6
                    pulsePhase.toggle()
                }
            case 1:
                await performBlink()
            case 2:
                withAnimation(.spring(response: 0.45, dampingFraction: 0.74)) {
                    gazeX = 0.0
                    headTilt = 0.0
                    leftBobY = 0.7
                    rightBobY = 0.7
                    pulsePhase.toggle()
                }
            case 3:
                withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                    gazeX = 2.4
                    headTilt = 5.0
                    leftBobY = -0.4
                    rightBobY = -0.4
                    pulsePhase.toggle()
                }
            case 4:
                await performBlink()
            default:
                withAnimation(.spring(response: 0.48, dampingFraction: 0.78)) {
                    gazeX = -0.6
                    headTilt = -1.5
                    leftBobY = 0.3
                    rightBobY = 0.3
                    pulsePhase.toggle()
                }
            }
        }
    }

    private func performBlink() async {
        withAnimation(.easeInOut(duration: 0.07)) {
            isBlinking = true
        }
        try? await Task.sleep(nanoseconds: 110_000_000)
        guard !Task.isCancelled, !paused else { return }
        withAnimation(.spring(response: 0.18, dampingFraction: 0.62)) {
            isBlinking = false
        }
    }
}

// MARK: - Antigravity Particle Field (Port of EsunForge/src/components/antigravity-field.ts)

private final class AntigravityFieldEngine {
    struct Particle {
        var x: CGFloat
        var y: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        var r: CGFloat
        var depth: CGFloat
        var phase: Double
        var colorIdx: Int
    }

    struct RippleWave {
        var x: CGFloat
        var y: CGFloat
        var radius: CGFloat
        var alpha: Double
    }

    var particles: [Particle] = []
    var waves: [RippleWave] = []
    var pointer: CGPoint = .zero
    var pointerActive: Bool = false
    private var initializedSize: CGSize = .zero
    private var lastTick: TimeInterval?

    func ensureInitialized(size: CGSize, count: Int, compact: Bool) {
        guard size.width > 1, size.height > 1 else { return }
        if particles.isEmpty || initializedSize == .zero {
            particles = (0..<count).map { i in
                let depth = CGFloat.random(in: 0.45...1.25)
                let baseR: CGFloat = compact ? CGFloat.random(in: 0.85...1.55) : CGFloat.random(in: 1.15...2.25)
                return Particle(
                    x: CGFloat.random(in: 0...size.width),
                    y: CGFloat.random(in: 0...size.height),
                    vx: CGFloat.random(in: -0.22...0.22) * depth,
                    vy: -CGFloat.random(in: 0.18...0.44) * depth,
                    r: baseR * (compact ? (0.68 + depth * 0.25) : (0.62 + depth * 0.34)),
                    depth: depth,
                    phase: Double.random(in: 0...(Double.pi * 2)),
                    colorIdx: i % AntigravityPalette.all.count
                )
            }
            initializedSize = size
            return
        }

        if abs(size.width - initializedSize.width) > 2 || abs(size.height - initializedSize.height) > 2 {
            let sx = size.width / max(1, initializedSize.width)
            let sy = size.height / max(1, initializedSize.height)
            for i in particles.indices {
                particles[i].x *= sx
                particles[i].y *= sy
            }
            initializedSize = size
        }
    }

    func emitRipple(at point: CGPoint, compact: Bool) {
        waves.append(RippleWave(x: point.x, y: point.y, radius: compact ? 3 : 6, alpha: 0.50))
        let maxDist: CGFloat = compact ? 36 : 115
        for i in particles.indices {
            let dx = particles[i].x - point.x
            let dy = particles[i].y - point.y
            let dist = hypot(dx, dy)
            if dist > 1 && dist < maxDist {
                let push = (1 - dist / maxDist) * (compact ? 0.70 : 1.45)
                particles[i].vx += (dx / dist) * push
                particles[i].vy += (dy / dist) * push - 0.28
            }
        }
    }

    func step(to now: TimeInterval, size: CGSize, cpuUsage: Double, compact: Bool) {
        let dtScale: CGFloat
        if let last = lastTick {
            let dt = min(0.16, max(0.016, now - last))
            dtScale = CGFloat(dt * 30.0)
        } else {
            dtScale = 1.0
        }
        lastTick = now

        let cpu = min(1.0, max(0.0, cpuUsage))
        // Unmistakable CPU energy curve:
        // <20% calm gentle float; 20–55% brisk drift; >55% energetic upward surge.
        let cpuBoost: Double
        switch cpu {
        case ..<0.20:
            cpuBoost = 0.65 + (cpu / 0.20) * 0.35
        case ..<0.55:
            cpuBoost = 1.00 + ((cpu - 0.20) / 0.35) * 1.10
        default:
            cpuBoost = 2.10 + ((cpu - 0.55) / 0.45) * 1.85
        }

        let swayScale: CGFloat = compact ? (0.07 + CGFloat(cpu) * 0.08) : (0.12 + CGFloat(cpu) * 0.14)
        let pad: CGFloat = compact ? 6 : 12

        for i in particles.indices {
            particles[i].phase += Double(0.014 * particles[i].depth) * cpuBoost * Double(dtScale)
            let sway = CGFloat(sin(particles[i].phase)) * swayScale * particles[i].depth
            particles[i].x += (particles[i].vx + sway) * dtScale
            particles[i].y += particles[i].vy * dtScale

            // Damped recovery to zero-gravity cruise velocity
            particles[i].vx *= 0.982
            let baseVy = -(compact ? 0.09 : 0.14) - (particles[i].depth - 0.45) * (compact ? 0.14 : 0.22)
            let targetVy = baseVy * CGFloat(cpuBoost)
            particles[i].vy += (targetVy - particles[i].vy) * 0.032 * dtScale

            // Magnetic buoyancy around pointer: push close, orbit mid-range
            if pointerActive && !compact {
                let dx = particles[i].x - pointer.x
                let dy = particles[i].y - pointer.y
                let dist = hypot(dx, dy)
                let outerRadius: CGFloat = 108
                let innerRadius: CGFloat = 42
                if dist > 1 && dist < outerRadius {
                    let norm = 1 - dist / outerRadius
                    if dist < innerRadius {
                        particles[i].vx += (dx / dist) * norm * 0.22 * dtScale
                        particles[i].vy += (dy / dist) * norm * 0.22 * dtScale
                    } else {
                        particles[i].vx += ((-dx / dist) * norm * 0.042 - (dy / dist) * norm * 0.034) * dtScale
                        particles[i].vy += ((-dy / dist) * norm * 0.042 + (dx / dist) * norm * 0.034) * dtScale
                    }
                }
            }

            // Wrap seamlessly around field bounds
            if particles[i].y < -pad {
                particles[i].y = size.height + pad * 0.6
                particles[i].x = CGFloat.random(in: 0...size.width)
            } else if particles[i].y > size.height + pad {
                particles[i].y = -pad * 0.6
            }
            if particles[i].x < -pad {
                particles[i].x = size.width + pad * 0.6
            } else if particles[i].x > size.width + pad {
                particles[i].x = -pad * 0.6
            }
        }

        // Expand & fade weightless click ripples
        for i in waves.indices.reversed() {
            waves[i].radius += (compact ? 1.8 : 3.8) * dtScale
            waves[i].alpha *= pow(0.93, Double(dtScale))
            if waves[i].alpha < 0.015 {
                waves.remove(at: i)
            }
        }
    }
}

struct AntigravityFieldView: View {
    let cpuUsage: Double
    var compact: Bool = true
    var interactive: Bool = false
    var paused: Bool = false

    @State private var engine = AntigravityFieldEngine()

    private var clampedCPU: Double {
        min(1.0, max(0.0, cpuUsage))
    }

    private var particleCount: Int {
        compact ? 11 : 30
    }

    var body: some View {
        // Stronger glow halos & livelier constellation web as CPU rises
        let baseAlpha: Double = (compact ? 0.80 : 0.72) + clampedCPU * 0.22
        let haloFactor: CGFloat = (compact ? 2.4 : 2.9) + CGFloat(clampedCPU) * 0.80
        let haloAlphaMult: Double = 0.18 + clampedCPU * 0.14
        let linkDist: CGFloat = (compact ? 16 : 52) + CGFloat(clampedCPU) * (compact ? 7 : 20)
        let linkAlphaPeak: Double = (compact ? 0.20 : 0.16) + clampedCPU * 0.22
        let pointerLinkDist: CGFloat = 82
        let frameInterval: TimeInterval = compact ? (1.0 / 12.0) : (1.0 / 20.0)

        let canvasView = TimelineView(.animation(minimumInterval: frameInterval, paused: paused)) { timeline in
            Canvas { context, size in
                engine.ensureInitialized(size: size, count: particleCount, compact: compact)
                engine.step(
                    to: timeline.date.timeIntervalSinceReferenceDate,
                    size: size,
                    cpuUsage: clampedCPU,
                    compact: compact
                )

                // 1) Pointer constellation links when hovering hero card
                if interactive && engine.pointerActive && !compact {
                    for p in engine.particles {
                        let dMouse = hypot(p.x - engine.pointer.x, p.y - engine.pointer.y)
                        if dMouse < pointerLinkDist {
                            let col = resolvedColor(for: p.colorIdx)
                            let alpha = Double(1 - dMouse / pointerLinkDist) * 0.34
                            var line = Path()
                            line.move(to: CGPoint(x: p.x, y: p.y))
                            line.addLine(to: engine.pointer)
                            context.stroke(
                                line,
                                with: .color(col.opacity(alpha)),
                                style: StrokeStyle(lineWidth: 0.75)
                            )
                        }
                    }
                }

                // 2) Particle-to-particle constellation web
                for i in 0..<engine.particles.count {
                    let a = engine.particles[i]
                    for j in (i + 1)..<engine.particles.count {
                        let b = engine.particles[j]
                        let d = hypot(a.x - b.x, a.y - b.y)
                        if d < linkDist {
                            let col = resolvedColor(for: a.colorIdx)
                            let alpha = Double(1 - d / linkDist) * linkAlphaPeak
                            var line = Path()
                            line.move(to: CGPoint(x: a.x, y: a.y))
                            line.addLine(to: CGPoint(x: b.x, y: b.y))
                            context.stroke(
                                line,
                                with: .color(col.opacity(alpha)),
                                style: StrokeStyle(lineWidth: compact ? 0.55 : 0.75)
                            )
                        }
                    }
                }

                // 3) Glowing particles (skip extra halo draw on small background particles in compact mode)
                for p in engine.particles {
                    let col = resolvedColor(for: p.colorIdx)
                    let twinkle = 0.68 + sin(p.phase * (1.7 + clampedCPU * 1.1)) * 0.32
                    let a = min(1.0, baseAlpha * twinkle * (0.55 + Double(p.depth) * 0.32))

                    if !compact || p.depth > 0.72 {
                        let haloR = p.r * haloFactor
                        let haloRect = CGRect(x: p.x - haloR, y: p.y - haloR, width: haloR * 2, height: haloR * 2)
                        context.fill(Path(ellipseIn: haloRect), with: .color(col.opacity(a * haloAlphaMult)))
                    }

                    let coreRect = CGRect(x: p.x - p.r, y: p.y - p.r, width: p.r * 2, height: p.r * 2)
                    context.fill(Path(ellipseIn: coreRect), with: .color(col.opacity(a)))
                }

                // 4) Expanding click ripple waves
                let rippleColor = clampedCPU > 0.55
                    ? AntigravityPalette.coralNebula
                    : AntigravityPalette.auroraViolet
                for wave in engine.waves {
                    let rect = CGRect(
                        x: wave.x - wave.radius,
                        y: wave.y - wave.radius,
                        width: wave.radius * 2,
                        height: wave.radius * 2
                    )
                    context.stroke(
                        Path(ellipseIn: rect),
                        with: .color(rippleColor.opacity(wave.alpha)),
                        style: StrokeStyle(lineWidth: compact ? 0.9 : 1.3)
                    )
                }
            }
        }

        if interactive {
            canvasView
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        engine.pointer = location
                        engine.pointerActive = true
                    case .ended:
                        engine.pointerActive = false
                    }
                }
                .onTapGesture(coordinateSpace: .local) { location in
                    engine.emitRipple(at: location, compact: compact)
                }
        } else {
            canvasView
                .frame(width: compact ? 30 : nil, height: compact ? 22 : nil)
        }
    }

    /// Shifts color harmony from cool Aurora/Cyan/Sky toward Warm Amber/Coral as CPU rises.
    private func resolvedColor(for colorIdx: Int) -> Color {
        if clampedCPU > 0.65 {
            switch colorIdx {
            case 1: return AntigravityPalette.warmAmber
            case 2: return AntigravityPalette.coralNebula
            default: break
            }
        } else if clampedCPU > 0.50 {
            if colorIdx == 2 { return AntigravityPalette.warmAmber }
        }
        return AntigravityPalette.all[colorIdx]
    }
}
