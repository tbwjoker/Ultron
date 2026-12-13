import SwiftUI

enum MarkMode: Equatable, Sendable {
    case idle
    case thinking
    case streaming
}

struct AssistantMark: View {
    let mode: MarkMode

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var transitionStart: Date?
    @State private var fromMode: MarkMode = .idle
    @State private var isSettling = false
    @State private var settleTask: Task<Void, Never>?
    @State private var reducedBreath = false

    private static let settleDuration: TimeInterval = 0.45

    init(mode: MarkMode) {
        self.mode = mode
    }

    init(breathing: Bool = false) {
        self.mode = breathing ? .thinking : .idle
    }

    private var sealColor: Color {
        Color(red: 1, green: 0.47, blue: 0.28)
    }

    private var inkColor: Color {
        scheme == .dark
            ? Color(red: 0.94, green: 0.93, blue: 0.91)
            : Color(red: 0.13, green: 0.125, blue: 0.12)
    }

    private var timelinePaused: Bool {
        reduceMotion || (mode == .idle && !isSettling)
    }

    var body: some View {
        TimelineView(.animation(paused: timelinePaused)) { context in
            let now = context.date
            let weights = modeWeights(at: now)
            let t = now.timeIntervalSinceReferenceDate
            let thinkPulse = 0.5 + 0.5 * sin(t * (2 * .pi / 1.5))
            let thinkPulseLag = 0.5 + 0.5 * sin(t * (2 * .pi / 1.5) - 0.95)
            let streamPulse = 0.5 + 0.5 * sin(t * (2 * .pi / 2.0))

            ZStack {
                if reduceMotion {
                    if mode != .idle {
                        Circle()
                            .fill(sealColor.opacity(scheme == .dark ? 0.24 : 0.18))
                            .scaleEffect(1.12)
                            .opacity(reducedBreath ? 0.65 : 0.28)
                    }
                } else {
                    if weights.thinking > 0.005 {
                        // Outer diffused warm halo
                        Circle()
                            .fill(sealColor.opacity((scheme == .dark ? 0.22 : 0.16) * weights.thinking))
                            .scaleEffect(0.92 + 0.36 * thinkPulse)
                            .opacity(0.85 - 0.65 * thinkPulse)

                        // Inner phase-lagged warm aura
                        Circle()
                            .fill(sealColor.opacity((scheme == .dark ? 0.30 : 0.22) * weights.thinking))
                            .scaleEffect(0.84 + 0.24 * thinkPulseLag)
                            .opacity(0.75 - 0.45 * thinkPulseLag)
                    }

                    if weights.streaming > 0.005 {
                        Circle()
                            .fill(sealColor.opacity((scheme == .dark ? 0.18 : 0.13) * weights.streaming))
                            .scaleEffect(0.94 + 0.16 * streamPulse)
                            .opacity(0.60 - 0.30 * streamPulse)
                    }
                }

                Canvas { c, size in
                    c.scaleBy(x: size.width / 100, y: size.height / 100)
                    c.fill(
                        Path(ellipseIn: CGRect(x: 19, y: 19, width: 62, height: 62)),
                        with: .color(sealColor)
                    )

                    let wave = wavePath(
                        time: t,
                        thinkingWeight: reduceMotion ? 0 : weights.thinking,
                        streamingWeight: reduceMotion ? 0 : weights.streaming
                    )
                    c.stroke(wave, with: .color(inkColor), style: .init(lineWidth: 7.2, lineCap: .round))
                }
                .scaleEffect(reduceMotion ? 1.0 : (1.0 + 0.032 * weights.thinking * thinkPulse + 0.012 * weights.streaming * streamPulse))
            }
        }
        .accessibilityHidden(true)
        .onAppear {
            fromMode = mode
            updateReducedMotionBreath(active: reduceMotion && mode != .idle)
        }
        .onChange(of: mode) { oldValue, newValue in
            handleModeChange(from: oldValue, to: newValue)
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced {
                settleTask?.cancel()
                isSettling = false
                transitionStart = nil
                fromMode = mode
            }
            updateReducedMotionBreath(active: reduced && mode != .idle)
        }
        .onDisappear {
            settleTask?.cancel()
        }
    }

    private func handleModeChange(from oldValue: MarkMode, to newValue: MarkMode) {
        settleTask?.cancel()
        updateReducedMotionBreath(active: reduceMotion && newValue != .idle)

        guard !reduceMotion else {
            fromMode = newValue
            transitionStart = nil
            isSettling = false
            return
        }

        fromMode = oldValue
        transitionStart = Date()

        if newValue == .idle && oldValue != .idle {
            isSettling = true
            settleTask = Task {
                try? await Task.sleep(for: .seconds(Self.settleDuration + 0.04))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    isSettling = false
                    fromMode = .idle
                    transitionStart = nil
                }
            }
        } else {
            isSettling = false
        }
    }

    private func updateReducedMotionBreath(active: Bool) {
        if active {
            withAnimation(.easeInOut(duration: 1.75).repeatForever(autoreverses: true)) {
                reducedBreath = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                reducedBreath = false
            }
        }
    }

    private func modeWeights(at now: Date) -> (thinking: Double, streaming: Double) {
        let target = targetWeights(for: mode)
        guard let start = transitionStart else { return target }

        let elapsed = max(0, now.timeIntervalSince(start))
        if elapsed >= Self.settleDuration {
            return target
        }

        let u = elapsed / Self.settleDuration
        let eased = u * u * (3 - 2 * u) // smoothstep
        let origin = targetWeights(for: fromMode)
        return (
            thinking: origin.thinking + (target.thinking - origin.thinking) * eased,
            streaming: origin.streaming + (target.streaming - origin.streaming) * eased
        )
    }

    private func targetWeights(for m: MarkMode) -> (thinking: Double, streaming: Double) {
        switch m {
        case .idle: return (0, 0)
        case .thinking: return (1, 0)
        case .streaming: return (0, 1)
        }
    }

    private func wavePath(time t: TimeInterval, thinkingWeight: Double, streamingWeight: Double) -> Path {
        // Resting hand-drawn curve (preserved verbatim at idle)
        var wave = Path()
        guard thinkingWeight > 0.001 || streamingWeight > 0.001 else {
            wave.move(to: .init(x: 6, y: 57))
            wave.addCurve(to: .init(x: 56, y: 41), control1: .init(x: 20, y: 73), control2: .init(x: 39, y: 28))
            wave.addCurve(to: .init(x: 94, y: 43), control1: .init(x: 69, y: 53), control2: .init(x: 81, y: 68))
            return wave
        }

        let omegaThink = 2 * Double.pi / 1.5
        let omegaStream = 2 * Double.pi / 2.0

        func offsetY(at x: Double, scale: Double) -> CGFloat {
            let phaseX = (x / 100.0) * 1.65 * Double.pi
            let thinkWave =
                sin(omegaThink * t - phaseX) * 7.8 +
                sin(omegaThink * 0.5 * t + phaseX * 0.7) * 1.4
            let streamWave = sin(omegaStream * t - phaseX * 1.15) * 4.0
            let combined = (thinkWave * thinkingWeight + streamWave * streamingWeight) * scale
            return CGFloat(combined)
        }

        func offsetX(at x: Double, scale: Double) -> CGFloat {
            let phaseX = (x / 100.0) * 1.4 * Double.pi
            let sway = cos(omegaThink * t - phaseX) * 1.8 * thinkingWeight
                + cos(omegaStream * t - phaseX) * 0.8 * streamingWeight
            return CGFloat(sway * scale)
        }

        let p0 = CGPoint(x: 6, y: 57 + offsetY(at: 6, scale: 0.34))
        let c1 = CGPoint(x: 20 + offsetX(at: 20, scale: 0.7), y: 73 + offsetY(at: 20, scale: 0.96))
        let c2 = CGPoint(x: 39 + offsetX(at: 39, scale: 0.9), y: 28 + offsetY(at: 39, scale: 1.0))
        let p1 = CGPoint(x: 56 + offsetX(at: 56, scale: 0.6), y: 41 + offsetY(at: 56, scale: 0.84))
        let c3 = CGPoint(x: 69 + offsetX(at: 69, scale: 0.9), y: 53 + offsetY(at: 69, scale: 1.0))
        let c4 = CGPoint(x: 81 + offsetX(at: 81, scale: 0.7), y: 68 + offsetY(at: 81, scale: 0.92))
        let p2 = CGPoint(x: 94, y: 43 + offsetY(at: 94, scale: 0.34))

        wave.move(to: p0)
        wave.addCurve(to: p1, control1: c1, control2: c2)
        wave.addCurve(to: p2, control1: c3, control2: c4)
        return wave
    }
}
