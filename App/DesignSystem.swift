import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Brand Accents

extension Color {
    static let vermilion = Color(red: 0.725, green: 0.361, blue: 0.251)
    /// 等待小点用的浅陶土色（Duet 的 --cds-clay #d97757）；vermilion 是文字用的深一档。
    static let clay = Color(red: 0.851, green: 0.467, blue: 0.341)
    static let jade = Color(red: 0.23, green: 0.43, blue: 0.395)
    static let amberWarm = Color(red: 0.78, green: 0.49, blue: 0.16)
}

// MARK: - Warm Paper & Charcoal Ink Palette

struct UltronPalette: Equatable, Sendable {
    let scheme: ColorScheme

    var isDark: Bool { scheme == .dark }

    /// Warm paper canvas (light) / warm charcoal ink (dark)
    var paper: Color {
        isDark
            ? Color(red: 0.039, green: 0.039, blue: 0.039)
            : Color(red: 0.976, green: 0.976, blue: 0.969)
    }

    /// The plane behind the conversation card when the channel drawer is open
    var drawerPlane: Color {
        isDark
            ? Color(red: 0.039, green: 0.039, blue: 0.039)
            : Color(red: 0.902, green: 0.898, blue: 0.886)
    }

    /// Current row on the drawer plane
    var drawerSelection: Color {
        isDark
            ? Color(red: 0.150, green: 0.144, blue: 0.137)
            : Color(red: 0.820, green: 0.816, blue: 0.800)
    }

    /// Elevated card, matte list rows, sheets
    var surface: Color {
        isDark
            ? Color(red: 0.145, green: 0.139, blue: 0.133)
            : Color.white
    }

    /// Secondary grouped container or recessed pill
    var surfaceSoft: Color {
        isDark
            ? Color(red: 0.182, green: 0.175, blue: 0.167)
            : Color(red: 0.929, green: 0.929, blue: 0.925)
    }

    /// Gentle warm blush-apricot bubble for user messages (#FECEBA light, sampled from a Duet recording)
    var userBubble: Color {
        isDark
            ? Color(red: 0.275, green: 0.184, blue: 0.180)
            : Color(red: 0.996, green: 0.808, blue: 0.729)
    }

    /// Ultra-soft warm-stone rounded bubble surface for AI replies (#F0EFED light / #1E1E1D dark).
    var aiBubbleSurface: Color {
        isDark
            ? Color(red: 0.118, green: 0.118, blue: 0.114)
            : Color(red: 0.941, green: 0.937, blue: 0.929)
    }

    /// Nearly invisible stroke around AI replies for Duet's borderless stone air-cushion feel
    var aiBubbleBorder: Color {
        isDark
            ? Color.white.opacity(0.095)
            : Color.clear
    }

    /// Code block & table surface
    var codeSurface: Color {
        isDark
            ? Color(red: 0.130, green: 0.125, blue: 0.119)
            : Color(red: 0.952, green: 0.946, blue: 0.933)
    }

    /// Primary warm ink
    var ink: Color {
        isDark
            ? Color(red: 0.935, green: 0.925, blue: 0.906)
            : Color(red: 0.082, green: 0.078, blue: 0.067)
    }

    /// Secondary warm gray
    var secondaryInk: Color {
        isDark
            ? Color(red: 0.655, green: 0.635, blue: 0.605)
            : Color(red: 0.329, green: 0.325, blue: 0.314)
    }

    /// Subtle metadata & placeholders
    var tertiaryInk: Color {
        isDark
            ? Color(red: 0.470, green: 0.452, blue: 0.428)
            : Color(red: 0.482, green: 0.478, blue: 0.455)
    }

    /// Crisp 1px-feeling hairline stroke
    var hairline: Color {
        isDark
            ? Color.white.opacity(0.085)
            : Color.black.opacity(0.075)
    }

    /// Soft shadow color
    var shadow: Color {
        isDark
            ? Color.black.opacity(0.32)
            : Color(red: 0.20, green: 0.16, blue: 0.12).opacity(0.07)
    }

    /// Quiet accent tint washes
    var vermilionWash: Color {
        Color.vermilion.opacity(isDark ? 0.18 : 0.10)
    }

    var jadeWash: Color {
        Color.jade.opacity(isDark ? 0.22 : 0.12)
    }

    var amberWash: Color {
        Color.amberWarm.opacity(isDark ? 0.20 : 0.11)
    }

    // MARK: Liquid Glass Fallback & Specular Tokens

    /// Warm translucent wash layered over `.ultraThinMaterial` on OS < 26
    var glassWarmWash: Color {
        isDark
            ? surface.opacity(0.50)
            : Color.white.opacity(0.42)
    }

    /// Lighter translucent wash for `.clear` glass style on OS < 26
    var glassClearWash: Color {
        isDark
            ? surface.opacity(0.28)
            : Color.white.opacity(0.22)
    }

    /// High-contrast opaque fallback surface for Reduce Transparency (contrast >= 4.5:1)
    var glassSolidFallback: Color {
        isDark
            ? Color(red: 0.175, green: 0.168, blue: 0.160)
            : Color(red: 0.996, green: 0.994, blue: 0.988)
    }

    /// Crisp border used under Reduce Transparency
    var glassSolidBorder: Color {
        isDark
            ? Color.white.opacity(0.20)
            : Color.black.opacity(0.14)
    }

    /// 135-degree directional specular rim highlight for fallback glass
    var glassSpecularStroke: LinearGradient {
        if isDark {
            return LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.26), location: 0.0),
                    .init(color: Color.white.opacity(0.04), location: 0.50),
                    .init(color: Color.white.opacity(0.12), location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                stops: [
                    .init(color: Color.white.opacity(0.85), location: 0.0),
                    .init(color: Color.black.opacity(0.06), location: 0.50),
                    .init(color: Color.white.opacity(0.32), location: 1.0)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    /// Tight contact shadow for floating glass controls
    var contactShadow: Color {
        isDark
            ? Color.black.opacity(0.18)
            : Color(red: 0.22, green: 0.17, blue: 0.12).opacity(0.04)
    }

    /// Soft ambient elevation shadow for floating glass controls
    var ambientShadow: Color {
        isDark
            ? Color.black.opacity(0.28)
            : Color(red: 0.22, green: 0.17, blue: 0.12).opacity(0.07)
    }

    /// Focused composer warm vermilion rim & subtle halo
    var focusBorder: Color {
        Color.vermilion.opacity(isDark ? 0.38 : 0.30)
    }

    var focusGlow: Color {
        Color.vermilion.opacity(isDark ? 0.15 : 0.10)
    }

    /// Active tab indicator pill inside the floating Liquid Glass Dock (borderless soft oval, 1:1 Claude Duet)
    var dockActivePillFill: Color {
        isDark
            ? Color.white.opacity(0.135)
            : Color.black.opacity(0.068)
    }

    var dockActivePillStroke: Color {
        .clear
    }

    /// Claude Duet inline underlined link blue (documents & active tasks)
    var duetLinkBlue: Color {
        isDark
            ? Color(red: 0.47, green: 0.67, blue: 0.95)
            : Color(red: 0.286, green: 0.435, blue: 0.604)
    }

    /// Whisper-light warm rose-terracotta tint for the Duet wavy "新回复" divider
    var duetWaveTint: Color {
        isDark
            ? Color(red: 0.84, green: 0.56, blue: 0.48).opacity(0.42)
            : Color(red: 0.82, green: 0.58, blue: 0.52).opacity(0.46)
    }

    /// Claude Duet solid primary action circle fill in floating composers (deep ink in light, warm white in dark)
    var composerActionFill: Color {
        isDark
            ? Color(red: 0.955, green: 0.946, blue: 0.928)
            : Color(red: 0.095, green: 0.092, blue: 0.088)
    }

    /// Foreground symbol color inside `composerActionFill`
    var composerActionForeground: Color {
        isDark
            ? Color(red: 0.094, green: 0.090, blue: 0.086)
            : Color.white
    }
}

// MARK: - Claude Duet Flagship Floating Dock & Composer Geometry

enum UltronDockMetrics {
    /// Bottom 3-tab Liquid Glass capsule height (full round pill)
    static let barHeight: CGFloat = 58
    /// Inner inset around the active pill inside the 58pt dock capsule (yields 50pt borderless active pill)
    static let barInnerPadding: CGFloat = 4
    /// Selected inner pill height (`barHeight - 2 * barInnerPadding`)
    static let activePillHeight: CGFloat = 50
    /// Plush rounded icon point size inside the 3-tab dock
    static let tabIconSize: CGFloat = 21.5
    /// Accessibility-size icon point size when text label is also displayed
    static let tabAccessibilityIconSize: CGFloat = 16
    /// Standalone equal-height circular quick action button on the bottom right
    static let trailingButtonSize: CGFloat = 58
    /// Icon point size inside the trailing circular quick button
    static let trailingIconSize: CGFloat = 21
    /// Scroll-collapsed circular droplet button
    static let dropletSize: CGFloat = 54
    /// Icon point size inside the scroll-collapsed droplet
    static let dropletIconSize: CGFloat = 20
    /// Refined terracotta semantic notification dot diameter
    static let badgeDotSize: CGFloat = 6
    /// Floating Chat & Tasks composer capsule minimum height (34pt action + 7pt top/bottom padding)
    static let composerMinHeight: CGFloat = 52
    /// Full-round corner radius for the 48pt single-line composer capsule
    static let composerCornerRadius: CGFloat = 26
    /// Softened continuous corner radius when the composer expands into two-row stacked layout
    static let composerExpandedCornerRadius: CGFloat = 20
    /// Solid circular mic/waveform/send action button diameter inside the floating composer
    static let composerActionSize: CGFloat = 34
    /// Vertical gap between the full-width text row and the bottom action row in stacked mode
    static let composerStackedRowSpacing: CGFloat = 6
}

// MARK: - Semantic Physical Motion Tokens

enum UltronMotion {
    /// Unhurried editorial entrance (home greeting stagger)
    static let entrance = Animation.spring(response: 0.50, dampingFraction: 0.88)

    /// Gentle spatial transition (focus tightening, diagnostics disclosure, sheet content)
    static let gentle = Animation.spring(response: 0.38, dampingFraction: 0.86)

    /// Soft upward exit (home greeting departure into active chat)
    static let departure = Animation.spring(response: 0.34, dampingFraction: 0.90)

    /// Top bar Liquid Glass morph & control cluster transitions
    static let morph = Animation.spring(response: 0.36, dampingFraction: 0.82)

    /// Liquid Glass Dock active tab indicator & horizontal tab pager slide (critically damped, Claude Duet timing)
    static let dockTab = Animation.spring(response: 0.28, dampingFraction: 1.0)

    /// Side channel drawer open/close slide (critically damped ~0.3s, no bounce, Claude Duet timing)
    static let drawer = Animation.spring(response: 0.30, dampingFraction: 1.0)

    /// Drawer channel row staggered fade-in (smooth non-bouncy dissolve)
    static let drawerRowFade = Animation.easeOut(duration: 0.10)

    /// Message row float-in spring
    // Duet message-fade-up：1.1s 弹簧，先冲过头约 1.6pt 再落定。
    static let messageIn = Animation.spring(response: 0.5, dampingFraction: 0.7)

    /// Floating chrome appear/dismiss (scroll-to-bottom button, numeric badges)
    static let chrome = Animation.spring(response: 0.30, dampingFraction: 0.78)

    /// Composer multiline resize & focus glow
    static let composer = Animation.spring(response: 0.30, dampingFraction: 0.84)

    /// Top glass toast slide
    static let toast = Animation.spring(response: 0.34, dampingFraction: 0.80)

    /// Crisp tactile pop (send button activation, copy checkmark)
    static let pop = Animation.spring(response: 0.28, dampingFraction: 0.68)

    /// Immediate press-down feedback
    static let press = Animation.spring(response: 0.22, dampingFraction: 0.68)

    /// Smooth non-bouncy crossfade (streaming plain -> formatted Markdown)
    static let crossfade = Animation.easeOut(duration: 0.22)

    /// Reduce Motion safe dissolve
    static let reduced = Animation.easeOut(duration: 0.18)

    /// Returns `animation` when motion is allowed, or `fallback` under Reduce Motion.
    static func resolve(
        _ animation: Animation,
        reduceMotion: Bool,
        fallback: Animation? = reduced
    ) -> Animation? {
        reduceMotion ? fallback : animation
    }

    /// Imperative `withAnimation` wrapper honoring Reduce Motion.
    @discardableResult
    static func perform<Result>(
        _ animation: Animation,
        reduceMotion: Bool,
        fallback: Animation? = reduced,
        _ body: () throws -> Result
    ) rethrows -> Result {
        try withAnimation(resolve(animation, reduceMotion: reduceMotion, fallback: fallback), body)
    }

    /// Stagger delay helper (collapses to 0 under Reduce Motion).
    static func staggerDelay(step: Int, base: Double = 0.045, reduceMotion: Bool) -> Double {
        reduceMotion ? 0 : Double(max(0, step)) * base
    }

    /// Top-to-bottom stagger delay for drawer channel rows (~0.15s start, 50ms interval, finishes within 0.40s).
    static func drawerRowDelay(index: Int, reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 0 }
        return min(0.285, 0.135 + Double(max(0, index)) * 0.05)
    }
}

// MARK: - Cross-Version Liquid Glass Adapter Layer

enum UltronGlassStyle: Equatable, Sendable {
    case regular
    case clear
    case tinted(Color)
}

enum UltronGlassTransitionKind: Equatable, Sendable {
    case matchedGeometry
    case materialize
    case identity
}

struct UltronGlassContainer<Content: View>: View {
    let spacing: CGFloat?
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

private struct UltronGlassModifier<S: Shape>: ViewModifier {
    let style: UltronGlassStyle
    let shape: S
    let interactive: Bool
    let native: Bool
    let palette: UltronPalette

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            reducedTransparencyBody(content)
        } else if native, #available(iOS 26.0, macOS 26.0, *) {
            content
                .glassEffect(nativeGlass, in: shape)
        } else if !native {
            // Plain material has no rim of its own on a light background.
            fallbackGlassBody(content)
                .overlay { shape.stroke(palette.hairline, lineWidth: 0.6).allowsHitTesting(false) }
        } else {
            fallbackGlassBody(content)
        }
    }

    @available(iOS 26.0, macOS 26.0, *)
    private var nativeGlass: Glass {
        let base: Glass
        switch style {
        case .regular:
            base = .regular
        case .clear:
            base = .clear
        case .tinted(let color):
            base = .regular.tint(color)
        }
        return base.interactive(interactive)
    }

    @ViewBuilder
    private func reducedTransparencyBody(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape
                        .fill(palette.glassSolidFallback)
                        .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
                        .shadow(color: palette.ambientShadow, radius: 12, x: 0, y: 5)
                    if case .tinted(let color) = style {
                        shape.fill(color.opacity(palette.isDark ? 0.22 : 0.12))
                    }
                }
            }
            .overlay {
                shape.stroke(palette.glassSolidBorder, lineWidth: 1.0)
            }
    }

    @ViewBuilder
    private func fallbackGlassBody(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape
                        .fill(.ultraThinMaterial)
                        .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
                        .shadow(color: palette.ambientShadow, radius: 16, x: 0, y: 8)
                    switch style {
                    case .regular:
                        shape.fill(palette.glassWarmWash)
                    case .clear:
                        shape.fill(palette.glassClearWash)
                    case .tinted(let color):
                        shape.fill(palette.isDark ? palette.surface.opacity(0.42) : Color.white.opacity(0.32))
                        shape.fill(color.opacity(palette.isDark ? 0.22 : 0.14))
                    }
                }
            }
            .overlay {
                shape.stroke(palette.glassSpecularStroke, lineWidth: 0.8)
            }
    }
}

private struct UltronFallbackSafeAreaBar<BarContent: View>: View {
    let edge: VerticalEdge
    let alignment: HorizontalAlignment
    let palette: UltronPalette
    let barContent: BarContent

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var frameAlignment: Alignment {
        switch alignment {
        case .leading: return .leading
        case .trailing: return .trailing
        default: return .center
        }
    }

    var body: some View {
        barContent
            .frame(maxWidth: .infinity, alignment: frameAlignment)
            .background {
                featheredBackdrop
                    .padding(edge == .top ? .bottom : .top, edge == .top ? -28 : -34)
                    .ignoresSafeArea(.container, edges: edge == .top ? .top : .bottom)
                    .allowsHitTesting(false)
            }
    }

    private var featheredBackdrop: some View {
        let start: UnitPoint = edge == .top ? .top : .bottom
        let end: UnitPoint = edge == .top ? .bottom : .top
        let stops: [Gradient.Stop] = reduceTransparency
            ? [
                .init(color: palette.paper, location: 0.0),
                .init(color: palette.paper.opacity(0.96), location: 0.72),
                .init(color: palette.paper.opacity(0.0), location: 1.0)
            ]
            : [
                .init(color: palette.paper.opacity(0.92), location: 0.0),
                .init(color: palette.paper.opacity(0.68), location: 0.56),
                .init(color: palette.paper.opacity(0.22), location: 0.84),
                .init(color: palette.paper.opacity(0.0), location: 1.0)
            ]
        return LinearGradient(stops: stops, startPoint: start, endPoint: end)
    }
}

extension View {
    /// Unified Liquid Glass surface across iOS 26+ / macOS 26+ and earlier OS versions.
    /// Automatically falls back to high-contrast solid surface under Reduce Transparency.
    func ultronGlass(
        _ style: UltronGlassStyle = .regular,
        in shape: some Shape = Capsule(),
        interactive: Bool = false,
        native: Bool = true,
        palette: UltronPalette
    ) -> some View {
        modifier(UltronGlassModifier(style: style, shape: shape, interactive: interactive, native: native, palette: palette))
    }

    @ViewBuilder
    func ultronGlassID(
        _ id: some Hashable & Sendable,
        in namespace: Namespace.ID
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func ultronGlassUnion(
        id: some Hashable & Sendable,
        namespace: Namespace.ID
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffectUnion(id: id, namespace: namespace)
        } else {
            self
        }
    }

    @ViewBuilder
    func ultronGlassTransition(_ kind: UltronGlassTransitionKind) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            switch kind {
            case .matchedGeometry:
                self.glassEffectTransition(.matchedGeometry)
            case .materialize:
                self.glassEffectTransition(.materialize)
            case .identity:
                self.glassEffectTransition(.identity)
            }
        } else {
            self
        }
    }

    @ViewBuilder
    func ultronScrollEdgeSoft(_ edges: Edge.Set = .vertical) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            self
        }
    }

    @ViewBuilder
    func ultronSafeAreaBar(
        edge: VerticalEdge,
        alignment: HorizontalAlignment = .center,
        spacing: CGFloat? = 0,
        palette: UltronPalette,
        @ViewBuilder content: () -> some View
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            self.safeAreaBar(edge: edge, alignment: alignment, spacing: spacing, content: content)
        } else {
            self.safeAreaInset(edge: edge, alignment: alignment, spacing: spacing) {
                UltronFallbackSafeAreaBar(
                    edge: edge,
                    alignment: alignment,
                    palette: palette,
                    barContent: content()
                )
            }
        }
    }

    func floatingCircleSurface(_ palette: UltronPalette, size: CGFloat = 40) -> some View {
        self
            .frame(width: size, height: size)
            .ultronGlass(.regular, in: Circle(), interactive: true, palette: palette)
    }
}

// MARK: - Haptics

enum Haptics {
    private static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: UltronSettingsKeys.hapticsEnabled) as? Bool ?? true
    }

    static func tap() {
        guard isEnabled else { return }
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
    }

    static func soft() {
        guard isEnabled else { return }
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        #endif
    }

    static func selection() {
        guard isEnabled else { return }
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }

    static func success() {
        guard isEnabled else { return }
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }

    static func warning() {
        guard isEnabled else { return }
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
    }
}

// MARK: - Delicate Wavy Divider Shape (Claude Duet "New Replies" Line)

struct WavyLineShape: Shape {
    var amplitude: CGFloat = 1.6
    var wavelength: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 1 else { return path }
        let midY = rect.midY
        let step: CGFloat = 1.5
        let safeWavelength = max(4, wavelength)
        path.move(to: CGPoint(x: rect.minX, y: midY))
        var x = rect.minX + step
        while x <= rect.maxX {
            let phase = (x - rect.minX) / safeWavelength * .pi * 2
            let y = midY + sin(phase) * amplitude
            path.addLine(to: CGPoint(x: x, y: y))
            x += step
        }
        return path
    }
}

// MARK: - Tactile & Status Primitives

struct PressScaleStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        PressScaleBody(configuration: configuration, scale: scale)
    }

    private struct PressScaleBody: View {
        let configuration: Configuration
        let scale: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(!reduceMotion && configuration.isPressed ? scale : 1)
                .opacity(configuration.isPressed ? 0.86 : 1)
                .animation(
                    UltronMotion.resolve(UltronMotion.press, reduceMotion: reduceMotion),
                    value: configuration.isPressed
                )
        }
    }
}

struct PulseDot: View {
    var color: Color = .jade
    var size: CGFloat = 7
    var active: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        ZStack {
            if active {
                Circle()
                    .fill(color.opacity(0.30))
                    .frame(width: size * 2.1, height: size * 2.1)
                    .scaleEffect(reduceMotion ? 1.0 : (pulse ? 1.2 : 0.72))
                    .opacity(reduceMotion ? 0.35 : (pulse ? 0.08 : 0.65))
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 2.2, height: size * 2.2)
        .onAppear {
            syncPulse()
        }
        .onChange(of: active) { _, _ in
            syncPulse()
        }
        .onChange(of: reduceMotion) { _, _ in
            syncPulse()
        }
    }

    private func syncPulse() {
        guard active && !reduceMotion else {
            pulse = false
            return
        }
        withAnimation(.easeInOut(duration: 1.45).repeatForever(autoreverses: true)) {
            pulse = true
        }
    }
}

/// Gentle diagonal shimmer sweep for thinking / organizing status copy.
struct ShimmerText: View {
    let text: String
    var font: Font
    var baseColor: Color?
    var highlightColor: Color?
    var duration: Double
    var active: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        _ text: String,
        font: Font = .subheadline,
        baseColor: Color? = nil,
        highlightColor: Color? = nil,
        duration: Double = 1.7,
        active: Bool = true
    ) {
        self.text = text
        self.font = font
        self.baseColor = baseColor
        self.highlightColor = highlightColor
        self.duration = duration
        self.active = active
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    var body: some View {
        let base = baseColor ?? palette.secondaryInk
        let highlight = highlightColor ?? (
            palette.isDark
                ? Color(red: 0.99, green: 0.97, blue: 0.93)
                : palette.ink.opacity(0.92)
        )

        if active && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
                let cycle = max(duration, 0.5)
                let raw = (context.date.timeIntervalSinceReferenceDate / cycle)
                    .truncatingRemainder(dividingBy: 1.0)
                let progress = raw < 0 ? raw + 1.0 : raw
                let span: CGFloat = 0.56
                let startX = -span + CGFloat(progress) * (1.0 + span * 2.0)

                Text(text)
                    .font(font)
                    .foregroundStyle(base.opacity(0.48))
                    .overlay {
                        Text(text)
                            .font(font)
                            .foregroundStyle(highlight)
                            .mask {
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.0),
                                        .init(color: .white, location: 0.5),
                                        .init(color: .clear, location: 1.0)
                                    ],
                                    startPoint: UnitPoint(x: startX, y: 0.15),
                                    endPoint: UnitPoint(x: startX + span, y: 0.85)
                                )
                            }
                    }
            }
            .accessibilityLabel(text)
        } else {
            Text(text)
                .font(font)
                .foregroundStyle(base)
        }
    }
}

/// Soft Claude Duet style skeleton shimmer bars for cold-launch / session-switch sync.
struct ConversationSkeletonView: View {
    var palette: UltronPalette?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(palette: UltronPalette? = nil) {
        self.palette = palette
    }

    private var resolvedPalette: UltronPalette {
        palette ?? UltronPalette(scheme: scheme)
    }

    var body: some View {
        let p = resolvedPalette
        skeletonRows(p, solidMask: false)
            .overlay {
                if !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: false)) { context in
                        let cycle = 1.85
                        let raw = (context.date.timeIntervalSinceReferenceDate / cycle)
                            .truncatingRemainder(dividingBy: 1.0)
                        let progress = raw < 0 ? raw + 1.0 : raw
                        let span: CGFloat = 0.48
                        let startX = -span + CGFloat(progress) * (1.0 + span * 2.0)

                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(
                                    color: p.isDark
                                        ? Color.white.opacity(0.11)
                                        : Color.white.opacity(0.58),
                                    location: 0.5
                                ),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: UnitPoint(x: startX, y: 0.12),
                            endPoint: UnitPoint(x: startX + span, y: 0.88)
                        )
                    }
                    .mask(skeletonRows(p, solidMask: true))
                    .allowsHitTesting(false)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("正在同步对话内容")
    }

    private func skeletonRows(_ p: UltronPalette, solidMask: Bool) -> some View {
        let bubbleFill: Color = solidMask
            ? .white
            : p.userBubble.opacity(p.isDark ? 0.58 : 0.65)
        let textFill: Color = solidMask
            ? .white
            : (p.isDark
                ? Color.white.opacity(0.085)
                : Color(red: 0.875, green: 0.855, blue: 0.820).opacity(0.60))

        return VStack(alignment: .leading, spacing: 26) {
            // Turn 1: user bubble right + editorial assistant reply left
            bar(widthFraction: 0.60, height: 38, cornerRadius: 19, alignment: .trailing, fill: bubbleFill)

            VStack(alignment: .leading, spacing: 11) {
                bar(widthFraction: 0.92, height: 13, cornerRadius: 6.5, alignment: .leading, fill: textFill)
                bar(widthFraction: 0.84, height: 13, cornerRadius: 6.5, alignment: .leading, fill: textFill)
                bar(widthFraction: 0.56, height: 13, cornerRadius: 6.5, alignment: .leading, fill: textFill)
            }

            // Turn 2: shorter user follow-up right + assistant reply left
            bar(widthFraction: 0.44, height: 34, cornerRadius: 17, alignment: .trailing, fill: bubbleFill)

            VStack(alignment: .leading, spacing: 11) {
                bar(widthFraction: 0.88, height: 13, cornerRadius: 6.5, alignment: .leading, fill: textFill)
                bar(widthFraction: 0.70, height: 13, cornerRadius: 6.5, alignment: .leading, fill: textFill)
            }
        }
        .padding(.top, 8)
    }

    private func bar(
        widthFraction: CGFloat,
        height: CGFloat,
        cornerRadius: CGFloat,
        alignment: Alignment,
        fill: Color
    ) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: alignment) {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(fill)
                        .frame(width: max(36, geo.size.width * widthFraction), height: height)
                        .frame(maxWidth: .infinity, alignment: alignment)
                }
            }
    }
}
