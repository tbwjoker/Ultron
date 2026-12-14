import SwiftUI

enum MarkMode: Equatable, Sendable {
    case idle
    case userTyping
    case thinking
    case streaming
}

struct AssistantMark: View {
    let mode: MarkMode

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var transitionStart: Date?
    @State private var fromMode: MarkMode = .idle
    @State private var fromBlobSplit: Double = 0
    @State private var fromBlobAngle: Double = 0
    @State private var fromBlobRadius: Double = 31
    @State private var userTypingStart: Date?
    @State private var isSettling = false
    @State private var settleTask: Task<Void, Never>?
    @State private var reducedBreath = false

    private static let settleDuration: TimeInterval = 0.45
    private static let inkLineWidth: CGFloat = 7.2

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
            let transition = reduceMotion ? nil : transitionState(at: now, currentMode: mode)
            let blob = currentBlobParameters(at: now, currentMode: mode, transition: transition)
            let line = inkLineStroke(at: now, currentMode: mode, transition: transition)

            ZStack {
                if reduceMotion, mode != .idle {
                    Circle()
                        .fill(sealColor.opacity(scheme == .dark ? 0.24 : 0.18))
                        .scaleEffect(1.12)
                        .opacity(reducedBreath ? 0.65 : 0.28)
                }

                Canvas { c, size in
                    c.scaleBy(x: size.width / 100, y: size.height / 100)

                    let seal = coralBlobPath(
                        splitProgress: blob.split,
                        angle: blob.angle,
                        singleRadius: blob.singleRadius
                    )
                    c.fill(seal, with: .color(sealColor))

                    if let line {
                        c.stroke(
                            line.path,
                            with: .color(inkColor),
                            style: .init(lineWidth: line.lineWidth, lineCap: .round, lineJoin: .round)
                        )
                    }
                }
            }
        }
        .accessibilityHidden(true)
        .onAppear {
            fromMode = mode
            fromBlobRadius = targetDotRadius(for: mode)
            if mode == .userTyping {
                userTypingStart = Date()
            }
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
                fromBlobSplit = 0
                fromBlobAngle = 0
                fromBlobRadius = 31
            } else if mode == .userTyping && userTypingStart == nil {
                userTypingStart = Date()
            }
            updateReducedMotionBreath(active: reduced && mode != .idle)
        }
        .onDisappear {
            settleTask?.cancel()
        }
    }

    private func handleModeChange(from oldValue: MarkMode, to newValue: MarkMode) {
        guard oldValue != newValue else { return }

        settleTask?.cancel()
        updateReducedMotionBreath(active: reduceMotion && newValue != .idle)

        guard !reduceMotion else {
            fromMode = newValue
            transitionStart = nil
            isSettling = false
            fromBlobSplit = 0
            fromBlobAngle = 0
            fromBlobRadius = 31
            return
        }

        let now = Date()
        let activeTransition = transitionState(at: now, currentMode: oldValue)
        let snapshot = currentBlobParameters(at: now, currentMode: oldValue, transition: activeTransition)

        fromBlobSplit = snapshot.split
        fromBlobAngle = snapshot.angle
        fromBlobRadius = snapshot.singleRadius
        fromMode = oldValue
        transitionStart = now

        if newValue == .userTyping {
            userTypingStart = now.addingTimeInterval(Self.settleDuration * 0.5)
        } else {
            userTypingStart = nil
        }

        if newValue == .idle {
            isSettling = true
            settleTask = Task {
                try? await Task.sleep(for: .seconds(Self.settleDuration + 0.04))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    isSettling = false
                    fromMode = .idle
                    transitionStart = nil
                    fromBlobSplit = 0
                    fromBlobAngle = 0
                    fromBlobRadius = 31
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

    // MARK: - Transition & Animation State

    private struct TransitionState {
        let from: MarkMode
        let to: MarkMode
        let progress: Double
    }

    private func transitionState(at now: Date, currentMode: MarkMode) -> TransitionState? {
        guard let start = transitionStart, fromMode != currentMode else { return nil }
        let elapsed = max(0, now.timeIntervalSince(start))
        guard elapsed < Self.settleDuration else { return nil }
        return TransitionState(from: fromMode, to: currentMode, progress: elapsed / Self.settleDuration)
    }

    private func targetDotRadius(for m: MarkMode) -> Double {
        switch m {
        case .idle, .userTyping:
            return 31.0
        case .thinking, .streaming:
            return 27.0
        }
    }

    private func hasInkLine(_ m: MarkMode) -> Bool {
        m != .userTyping
    }

    private func currentBlobParameters(
        at now: Date,
        currentMode: MarkMode,
        transition: TransitionState?
    ) -> (split: Double, angle: Double, singleRadius: Double) {
        if reduceMotion {
            return (0, 0, 31.0)
        }

        if let tr = transition {
            let targetRadius = targetDotRadius(for: tr.to)
            let radiusT = smoothstep(min(1.0, tr.progress / 0.7))
            let radius = lerp(fromBlobRadius, targetRadius, radiusT)

            if tr.progress < 0.5 {
                let p = smoothstep(tr.progress / 0.5)
                return (
                    split: fromBlobSplit * (1.0 - p),
                    angle: fromBlobAngle * (1.0 - p),
                    singleRadius: radius
                )
            }

            if tr.to == .userTyping {
                let elapsed = userTypingStart.map { max(0, now.timeIntervalSince($0)) } ?? 0
                let state = userTypingBlobState(elapsed: elapsed)
                return (state.split, state.angle, radius)
            }

            return (0, 0, radius)
        }

        if currentMode == .userTyping {
            let elapsed = userTypingStart.map { max(0, now.timeIntervalSince($0)) } ?? 0
            let state = userTypingBlobState(elapsed: elapsed)
            return (state.split, state.angle, 31.0)
        }

        return (0, 0, targetDotRadius(for: currentMode))
    }

    private func userTypingBlobState(elapsed: TimeInterval) -> (split: Double, angle: Double) {
        guard elapsed > 0 else { return (0, 0) }

        // ~2.6s cycle: split (0.80s) -> hold separated (0.80s) -> merge (0.75s) -> brief rest (0.25s)
        let cycleDuration = 2.6
        let phase = elapsed.truncatingRemainder(dividingBy: cycleDuration)

        let split: Double
        if phase < 0.80 {
            split = smoothstep(phase / 0.80)
        } else if phase < 1.60 {
            split = 1.0
        } else if phase < 2.35 {
            split = 1.0 - smoothstep((phase - 1.60) / 0.75)
        } else {
            split = 0.0
        }

        // Slow tilt oscillation between -12° and +12°
        let maxAngle = 12.0 * Double.pi / 180.0
        let anglePeriod = 4.6
        let angle = maxAngle * sin(elapsed * (2.0 * Double.pi / anglePeriod) + 0.35)

        return (split, angle)
    }

    private func inkLineStroke(
        at now: Date,
        currentMode: MarkMode,
        transition: TransitionState?
    ) -> (path: Path, lineWidth: CGFloat)? {
        if reduceMotion {
            return (idleWavePath(), Self.inkLineWidth)
        }

        let t = now.timeIntervalSinceReferenceDate

        if let tr = transition {
            if tr.progress < 0.5 {
                guard hasInkLine(tr.from) else { return nil }
                let raw = tr.progress / 0.5
                let p = smoothstep(raw)
                guard p < 0.992 else { return nil }

                // Unwind loops smoothly while the line retracts left-to-right into a vanishing dot
                let loopOpen = (1.0 - raw) * (1.0 - raw)
                let fullPath = linePath(for: tr.from, time: t, loopOpen: loopOpen)
                let trimmed = fullPath.trimmedPath(from: CGFloat(p), to: 1.0)
                let widthScale = p > 0.80 ? smoothstep((0.992 - p) / 0.192) : 1.0
                return (trimmed, Self.inkLineWidth * CGFloat(widthScale))
            } else {
                guard hasInkLine(tr.to) else { return nil }
                let raw = (tr.progress - 0.5) / 0.5
                let q = smoothstep(raw)
                guard q > 0.008 else { return nil }

                let fullPath = linePath(for: tr.to, time: t, loopOpen: 1.0)
                let trimmed = fullPath.trimmedPath(from: 0.0, to: CGFloat(q))
                let widthScale = q < 0.20 ? smoothstep((q - 0.008) / 0.192) : 1.0
                return (trimmed, Self.inkLineWidth * CGFloat(widthScale))
            }
        }

        guard hasInkLine(currentMode) else { return nil }
        return (linePath(for: currentMode, time: t, loopOpen: 1.0), Self.inkLineWidth)
    }

    // MARK: - Coral Blob Geometry (Analytical Metaball)

    private func coralBlobPath(
        splitProgress: Double,
        angle: Double,
        singleRadius: Double
    ) -> Path {
        let p = max(0.0, min(1.0, splitProgress))
        if p <= 0.001 {
            let r = CGFloat(singleRadius)
            return Path(ellipseIn: CGRect(x: 50 - r, y: 50 - r, width: 2 * r, height: 2 * r))
        }

        let separatedRadius = 17.0
        let maxHalfDistance = 18.0 // centers 36 apart when split
        let sh = 1.0 - pow(1.0 - p, 1.8)
        let sr = 1.0 - pow(1.0 - p, 1.5)
        let h = maxHalfDistance * sh
        let r = singleRadius - (singleRadius - separatedRadius) * sr

        let k = h / r
        let kPinch = 1.04
        let transform = CGAffineTransform(translationX: 50, y: 50)
            .rotated(by: CGFloat(angle))

        let u = k < 1.0 ? acos(k) : 0.0
        let w: Double
        if k <= 1.0 {
            w = 1.0
        } else if k < kPinch {
            w = 1.0 - smoothstep((k - 1.0) / (kPinch - 1.0))
        } else {
            w = 0.0
        }

        let beta = u + (Double.pi * 0.5 - u) * (0.46 * w)

        if k >= kPinch || beta < 0.015 {
            var separated = Path()
            let cr = CGFloat(r)
            let ch = CGFloat(h)
            separated.addEllipse(in: CGRect(x: -ch - cr, y: -cr, width: 2 * cr, height: 2 * cr))
            separated.addEllipse(in: CGRect(x: ch - cr, y: -cr, width: 2 * cr, height: 2 * cr))
            return separated.applying(transform)
        }

        let sinB = sin(beta)
        let cosB = cos(beta)
        let x1 = h - r * cosB
        let y1 = r * sinB

        let lMaxX = x1 / sinB
        let lMaxY = cosB > 1e-6 ? (y1 / cosB) : Double.infinity
        let handle = min(0.92 * lMaxX, lMaxY)

        let dx = handle * sinB
        let dy = handle * cosB

        var metaball = Path()
        // Right outer arc: bottom-left -> right -> top-left (decreasing angle = clockwise: true in SwiftUI)
        metaball.addArc(
            center: CGPoint(x: h, y: 0),
            radius: CGFloat(r),
            startAngle: .radians(Double.pi - beta),
            endAngle: .radians(-Double.pi + beta),
            clockwise: true
        )
        // Top concave liquid neck: right circle -> left circle
        metaball.addCurve(
            to: CGPoint(x: -x1, y: -y1),
            control1: CGPoint(x: x1 - dx, y: -y1 + dy),
            control2: CGPoint(x: -x1 + dx, y: -y1 + dy)
        )
        // Left outer arc: top-right -> left -> bottom-right
        metaball.addArc(
            center: CGPoint(x: -h, y: 0),
            radius: CGFloat(r),
            startAngle: .radians(-beta),
            endAngle: .radians(-2.0 * Double.pi + beta),
            clockwise: true
        )
        // Bottom concave liquid neck: left circle -> right circle
        metaball.addCurve(
            to: CGPoint(x: x1, y: y1),
            control1: CGPoint(x: -x1 + dx, y: y1 - dy),
            control2: CGPoint(x: x1 - dx, y: y1 - dy)
        )
        metaball.closeSubpath()

        return metaball.applying(transform)
    }

    // MARK: - Ink Line Paths

    private func linePath(for m: MarkMode, time t: TimeInterval, loopOpen: Double) -> Path {
        switch m {
        case .idle, .userTyping:
            return idleWavePath()
        case .thinking:
            return thinkingLoopPath(time: t, loopOpen: loopOpen)
        case .streaming:
            return streamingLoopPath(time: t, loopOpen: loopOpen)
        }
    }

    private func idleWavePath() -> Path {
        // Resting hand-drawn curve (preserved verbatim at idle)
        var wave = Path()
        wave.move(to: .init(x: 6, y: 57))
        wave.addCurve(to: .init(x: 56, y: 41), control1: .init(x: 20, y: 73), control2: .init(x: 39, y: 28))
        wave.addCurve(to: .init(x: 94, y: 43), control1: .init(x: 69, y: 53), control2: .init(x: 81, y: 68))
        return wave
    }

    private func thinkingLoopPath(time t: TimeInterval, loopOpen: Double) -> Path {
        let omega = 2.0 * Double.pi / 1.6
        let breath = 0.5 + 0.5 * sin(omega * t)
        let loopHeight = (14.0 + 16.0 * breath) * loopOpen

        let baseY = 60.0 + 1.5 * sin(omega * t - 0.5) * loopOpen
        let yStart = baseY + 1.0 * sin(omega * t + 0.4) * loopOpen
        let yEnd = baseY + 1.0 * sin(omega * t - 0.9) * loopOpen

        let cx = 50.0
        let entryOffset = 16.0
        let xEntry = cx - entryOffset
        let xExit = cx + entryOffset

        let cBottom = 13.5 + 1.5 * breath
        let cTop = 12.0 + 1.2 * breath
        let slant = (1.4 + 0.6 * cos(omega * t)) * loopOpen

        let topX = cx + slant
        let topY = baseY - loopHeight

        let c1X = lerp(xEntry + entryOffset / 3.0, cx + cBottom, loopOpen)
        let c2X = lerp(xEntry + entryOffset * 2.0 / 3.0, topX + cTop, loopOpen)
        let c3X = lerp(cx + entryOffset / 3.0, topX - cTop, loopOpen)
        let c4X = lerp(cx + entryOffset * 2.0 / 3.0, cx - cBottom, loopOpen)

        var path = Path()
        path.move(to: CGPoint(x: 6, y: yStart))
        path.addCurve(
            to: CGPoint(x: xEntry, y: baseY),
            control1: CGPoint(x: 16, y: yStart),
            control2: CGPoint(x: 24, y: baseY)
        )
        path.addCurve(
            to: CGPoint(x: topX, y: topY),
            control1: CGPoint(x: c1X, y: baseY),
            control2: CGPoint(x: c2X, y: topY)
        )
        path.addCurve(
            to: CGPoint(x: xExit, y: baseY),
            control1: CGPoint(x: c3X, y: topY),
            control2: CGPoint(x: c4X, y: baseY)
        )
        path.addCurve(
            to: CGPoint(x: 94, y: yEnd),
            control1: CGPoint(x: 76, y: baseY),
            control2: CGPoint(x: 84, y: yEnd)
        )
        return path
    }

    private func streamingLoopPath(time t: TimeInterval, loopOpen: Double) -> Path {
        let omega = 2.0 * Double.pi / 1.25
        let phase1 = sin(omega * t)
        let phase2 = sin(omega * t - 1.15)

        let h1 = (22.0 + 4.8 * phase1) * loopOpen
        let h2 = (22.0 + 4.8 * phase2) * loopOpen

        let baseY = 60.0
        let yStart = baseY + 1.2 * sin(omega * t + 0.9) * loopOpen
        let yEntry1 = baseY + 1.4 * sin(omega * t + 0.3) * loopOpen
        let yMid = baseY + 1.5 * sin(omega * t - 0.55) * loopOpen
        let yExit2 = baseY + 1.4 * sin(omega * t - 1.4) * loopOpen
        let yEnd = baseY + 1.2 * sin(omega * t - 2.0) * loopOpen

        let cx1 = 36.5
        let cx2 = 63.5
        let entryOffset = 13.5
        let xEntry1 = cx1 - entryOffset // 23.0
        let xMid = 50.0                 // cx1 + entryOffset == cx2 - entryOffset
        let xExit2 = cx2 + entryOffset  // 77.0

        let cBot1 = 11.4 + 0.6 * phase1
        let cTop1 = 10.4 + 0.5 * phase1
        let slant1 = (1.3 + 0.6 * cos(omega * t)) * loopOpen
        let top1X = cx1 + slant1
        let top1Y = 0.5 * (yEntry1 + yMid) - h1

        let cBot2 = 11.4 + 0.6 * phase2
        let cTop2 = 10.4 + 0.5 * phase2
        let slant2 = (1.3 + 0.6 * cos(omega * t - 1.15)) * loopOpen
        let top2X = cx2 + slant2
        let top2Y = 0.5 * (yMid + yExit2) - h2

        var path = Path()
        path.move(to: CGPoint(x: 6, y: yStart))
        // Left wing
        path.addCurve(
            to: CGPoint(x: xEntry1, y: yEntry1),
            control1: CGPoint(x: 12, y: yStart),
            control2: CGPoint(x: 17, y: yEntry1)
        )
        // First cursive loop (ℓ)
        path.addCurve(
            to: CGPoint(x: top1X, y: top1Y),
            control1: CGPoint(x: lerp(cx1 - 9.0, cx1 + cBot1, loopOpen), y: yEntry1),
            control2: CGPoint(x: lerp(cx1 - 4.5, top1X + cTop1, loopOpen), y: top1Y)
        )
        path.addCurve(
            to: CGPoint(x: xMid, y: yMid),
            control1: CGPoint(x: lerp(cx1 + 4.5, top1X - cTop1, loopOpen), y: top1Y),
            control2: CGPoint(x: lerp(cx1 + 9.0, cx1 - cBot1, loopOpen), y: yMid)
        )
        // Second cursive loop (ℓ)
        path.addCurve(
            to: CGPoint(x: top2X, y: top2Y),
            control1: CGPoint(x: lerp(cx2 - 9.0, cx2 + cBot2, loopOpen), y: yMid),
            control2: CGPoint(x: lerp(cx2 - 4.5, top2X + cTop2, loopOpen), y: top2Y)
        )
        path.addCurve(
            to: CGPoint(x: xExit2, y: yExit2),
            control1: CGPoint(x: lerp(cx2 + 4.5, top2X - cTop2, loopOpen), y: top2Y),
            control2: CGPoint(x: lerp(cx2 + 9.0, cx2 - cBot2, loopOpen), y: yExit2)
        )
        // Right wing
        path.addCurve(
            to: CGPoint(x: 94, y: yEnd),
            control1: CGPoint(x: 83, y: yExit2),
            control2: CGPoint(x: 88, y: yEnd)
        )
        return path
    }

    // MARK: - Math Helpers

    private func smoothstep(_ x: Double) -> Double {
        let clamped = max(0.0, min(1.0, x))
        return clamped * clamped * (3.0 - 2.0 * clamped)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }
}
