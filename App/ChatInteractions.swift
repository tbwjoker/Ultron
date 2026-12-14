import SwiftUI
import CryptoKit
#if os(iOS)
import UIKit
#endif

// MARK: - Chat Interaction Motion Tokens

enum ChatInteractionMotion {
    /// Reply Focus Mode enter / exit (~0.2s critically damped Duet feel)
    static let replyFocus = Animation.spring(response: 0.22, dampingFraction: 0.92)
    /// Long-press overlay scrim, bubble lift, reaction pill & menu spring (~0.2s)
    static let longPress = Animation.spring(response: 0.22, dampingFraction: 0.84)
    /// Reaction badge pop onto bubble corner
    static let reactionPop = Animation.spring(response: 0.24, dampingFraction: 0.72)
}

// MARK: - Thinking Capsule (Two-Dot Orbital Fusion + Gray Copy)

struct ThinkingCapsuleView: View {
    let palette: UltronPalette
    var label: String = "正在仔细思考"

    var body: some View {
        HStack(spacing: 8) {
            ThinkingOrbitDotsView()
                .frame(width: 16, height: 16)

            Text(label)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
        }
        .padding(.horizontal, 12.5)
        .padding(.vertical, 7.5)
        .background(
            palette.surface.opacity(palette.isDark ? 0.80 : 0.94),
            in: Capsule()
        )
        .overlay(
            Capsule()
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.7)
        )
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }
}

/// Two orange dots orbiting from horizontal -> diagonal -> vertical -> fusing into one metaball -> separating (~1.6s loop).
struct ThinkingOrbitDotsView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let cycleDuration: TimeInterval = 1.6

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { context in
            let state = animationState(at: context.date)
            Canvas { c, size in
                c.scaleBy(x: size.width / 100, y: size.height / 100)
                let path = metaballPath(split: state.split, angle: state.angle, singleRadius: state.singleRadius)
                c.fill(path, with: .color(.vermilion))
            }
        }
        .accessibilityHidden(true)
    }

    private func animationState(at date: Date) -> (split: Double, angle: Double, singleRadius: Double) {
        guard !reduceMotion else {
            return (split: 1.0, angle: 0.0, singleRadius: 23.0)
        }
        let raw = (date.timeIntervalSinceReferenceDate / Self.cycleDuration)
            .truncatingRemainder(dividingBy: 1.0)
        let phase = raw < 0 ? raw + 1.0 : raw

        // 0.00..0.42: horizontal (0) -> diagonal (π/4) -> vertical (π/2), separated
        // 0.42..0.66: converge & fuse into one blob at center
        // 0.66..0.76: brief fused pulse at center
        // 0.76..1.00: split back apart to horizontal (π == 0 by 180° symmetry)
        if phase < 0.42 {
            let t = smoothstep(phase / 0.42)
            return (split: 1.0, angle: Double.pi * 0.5 * t, singleRadius: 23.5)
        } else if phase < 0.66 {
            let t = smoothstep((phase - 0.42) / 0.24)
            return (split: 1.0 - t, angle: Double.pi * (0.5 + 0.22 * t), singleRadius: 23.5)
        } else if phase < 0.76 {
            let t = smoothstep((phase - 0.66) / 0.10)
            let pulse = sin(t * Double.pi) * 2.0
            return (split: 0.0, angle: Double.pi * (0.72 + 0.13 * t), singleRadius: 23.5 + pulse)
        } else {
            let t = smoothstep((phase - 0.76) / 0.24)
            return (split: t, angle: Double.pi * (0.85 + 0.15 * t), singleRadius: 23.5)
        }
    }

    private func metaballPath(split: Double, angle: Double, singleRadius: Double) -> Path {
        let p = max(0.0, min(1.0, split))
        if p <= 0.005 {
            let r = CGFloat(singleRadius)
            return Path(ellipseIn: CGRect(x: 50 - r, y: 50 - r, width: 2 * r, height: 2 * r))
        }

        let separatedRadius = 16.5
        let maxHalfDistance = 25.0
        let sh = 1.0 - pow(1.0 - p, 1.65)
        let sr = 1.0 - pow(1.0 - p, 1.45)
        let h = maxHalfDistance * sh
        let r = singleRadius - (singleRadius - separatedRadius) * sr

        let k = h / max(r, 0.001)
        let kPinch = 1.06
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
        let beta = u + (Double.pi * 0.5 - u) * (0.48 * w)

        if k >= kPinch || beta < 0.02 {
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
        metaball.addArc(
            center: CGPoint(x: h, y: 0),
            radius: CGFloat(r),
            startAngle: .radians(Double.pi - beta),
            endAngle: .radians(-Double.pi + beta),
            clockwise: true
        )
        metaball.addCurve(
            to: CGPoint(x: -x1, y: -y1),
            control1: CGPoint(x: x1 - dx, y: -y1 + dy),
            control2: CGPoint(x: -x1 + dx, y: -y1 + dy)
        )
        metaball.addArc(
            center: CGPoint(x: -h, y: 0),
            radius: CGFloat(r),
            startAngle: .radians(-beta),
            endAngle: .radians(-2.0 * Double.pi + beta),
            clockwise: true
        )
        metaball.addCurve(
            to: CGPoint(x: x1, y: y1),
            control1: CGPoint(x: -x1 + dx, y: y1 - dy),
            control2: CGPoint(x: x1 - dx, y: y1 - dy)
        )
        metaball.closeSubpath()
        return metaball.applying(transform)
    }

    private func smoothstep(_ x: Double) -> Double {
        let clamped = max(0.0, min(1.0, x))
        return clamped * clamped * (3.0 - 2.0 * clamped)
    }
}

// MARK: - Assistant Typing Indicator Bubble (Three-Dot Wave)

struct TypingIndicatorBubble: View {
    let palette: UltronPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let cycleDuration: TimeInterval = 1.15

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5.5) {
                ForEach(0..<3, id: \.self) { idx in
                    let wave = dotWave(at: now, index: idx)
                    Circle()
                        .fill(palette.secondaryInk)
                        .frame(width: 6.5, height: 6.5)
                        .scaleEffect(reduceMotion ? 1.0 : (0.76 + 0.36 * wave))
                        .opacity(reduceMotion ? 0.58 : (0.34 + 0.64 * wave))
                        .offset(y: reduceMotion ? 0 : (-1.8 * wave))
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12.5)
            .background(
                palette.aiBubbleSurface,
                in: RoundedRectangle(cornerRadius: 19, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .stroke(palette.aiBubbleBorder, lineWidth: 0.6)
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("助手正在输入")
    }

    private func dotWave(at time: TimeInterval, index: Int) -> Double {
        let omega = 2.0 * Double.pi / Self.cycleDuration
        let phaseShift = Double(index) * 0.95
        let raw = 0.5 + 0.5 * sin(omega * time - phaseShift)
        return raw * raw
    }
}
