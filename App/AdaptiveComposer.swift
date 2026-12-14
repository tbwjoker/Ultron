import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Composer Slot Identification (Stable TextField Structural Identity)

/// Fixed 3-slot identity tag used by `AdaptiveComposerLayout` so switching between single-line
/// and two-row stacked mode never unmounts the underlying `TextField` / IME session.
enum ComposerSlot: Hashable, Sendable {
    case leading
    case field
    case trailing
}

struct ComposerSlotKey: LayoutValueKey {
    static let defaultValue: ComposerSlot = .field
}

// MARK: - Lightweight Native Single-Line Text Width Estimator

enum ComposerTextWidthEstimator {
    private static let maxMeasuredPrefixLength = 240

    /// Estimates the single-line width of `text` in the system `.body` font.
    /// Caps measurement to the first 240 characters so large pastes remain O(1) (< 0.1 ms).
    static func estimatedSingleLineWidth(
        for text: String,
        dynamicTypeSize: DynamicTypeSize
    ) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let firstLine: Substring
        if let newlineIndex = text.firstIndex(where: \.isNewline) {
            firstLine = text[..<newlineIndex]
        } else {
            firstLine = text[...]
        }
        guard !firstLine.isEmpty else { return 0 }
        let sample = String(firstLine.prefix(maxMeasuredPrefixLength))

        #if os(iOS)
        let traits = UITraitCollection(
            preferredContentSizeCategory: uiContentSizeCategory(for: dynamicTypeSize)
        )
        let font = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
        let width = (sample as NSString).size(withAttributes: [.font: font]).width
        return ceil(width)
        #elseif os(macOS)
        let font = NSFont.preferredFont(forTextStyle: .body)
        let width = (sample as NSString).size(withAttributes: [.font: font]).width
        return ceil(width)
        #else
        return CGFloat(sample.count) * 14
        #endif
    }

    #if os(iOS)
    private static func uiContentSizeCategory(for size: DynamicTypeSize) -> UIContentSizeCategory {
        switch size {
        case .xSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .xLarge: return .extraLarge
        case .xxLarge: return .extraExtraLarge
        case .xxxLarge: return .extraExtraExtraLarge
        case .accessibility1: return .accessibilityMedium
        case .accessibility2: return .accessibilityLarge
        case .accessibility3: return .accessibilityExtraLarge
        case .accessibility4: return .accessibilityExtraExtraLarge
        case .accessibility5: return .accessibilityExtraExtraExtraLarge
        @unknown default: return .large
        }
    }
    #endif
}

// MARK: - Zero-Remount Adaptive Composer Layout

/// Custom SwiftUI `Layout` rearranging `[leading | field | trailing]` (single-line) into
/// `[field full-width] / [leading ... trailing]` (two-row stacked) without altering view identity.
struct AdaptiveComposerLayout: Layout {
    let isStacked: Bool
    let hasLeading: Bool
    let horizontalSpacing: CGFloat
    let stackedRowSpacing: CGFloat
    let stackedFieldHorizontalInset: CGFloat
    let stackedTopInset: CGFloat
    let inlineFieldLeadingInset: CGFloat
    let inlineFieldTrailingInset: CGFloat

    init(
        isStacked: Bool,
        hasLeading: Bool = true,
        horizontalSpacing: CGFloat = 7,
        stackedRowSpacing: CGFloat = UltronDockMetrics.composerStackedRowSpacing,
        stackedFieldHorizontalInset: CGFloat = 8,
        stackedTopInset: CGFloat = 4,
        inlineFieldLeadingInset: CGFloat = 0,
        inlineFieldTrailingInset: CGFloat = 0
    ) {
        self.isStacked = isStacked
        self.hasLeading = hasLeading
        self.horizontalSpacing = max(0, horizontalSpacing)
        self.stackedRowSpacing = max(0, stackedRowSpacing)
        self.stackedFieldHorizontalInset = max(0, stackedFieldHorizontalInset)
        self.stackedTopInset = max(0, stackedTopInset)
        self.inlineFieldLeadingInset = max(0, inlineFieldLeadingInset)
        self.inlineFieldTrailingInset = max(0, inlineFieldTrailingInset)
    }

    private func resolveSlots(from subviews: Subviews) -> (
        leading: LayoutSubview?,
        field: LayoutSubview?,
        trailing: LayoutSubview?
    ) {
        var leading: LayoutSubview?
        var field: LayoutSubview?
        var trailing: LayoutSubview?
        for subview in subviews {
            switch subview[ComposerSlotKey.self] {
            case .leading:
                leading = subview
            case .field:
                field = subview
            case .trailing:
                trailing = subview
            }
        }
        return (leading, field, trailing)
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let slots = resolveSlots(from: subviews)
        let leadingSize = (hasLeading ? slots.leading?.sizeThatFits(.unspecified) : nil) ?? .zero
        let trailingSize = slots.trailing?.sizeThatFits(.unspecified) ?? .zero

        if isStacked {
            let actionRowHeight = max(leadingSize.height, trailingSize.height)
            let inset = stackedFieldHorizontalInset

            if let proposedWidth = proposal.width, proposedWidth.isFinite {
                let safeWidth = max(0, proposedWidth)
                let fieldWidth = max(1, safeWidth - inset * 2)
                let fieldSize = slots.field?.sizeThatFits(
                    ProposedViewSize(width: fieldWidth, height: nil)
                ) ?? .zero
                let rowGap: CGFloat = (fieldSize.height > 0 && actionRowHeight > 0) ? stackedRowSpacing : 0
                let totalHeight = stackedTopInset + fieldSize.height + rowGap + actionRowHeight
                return CGSize(width: safeWidth, height: totalHeight)
            } else {
                let fieldSize = slots.field?.sizeThatFits(.unspecified) ?? .zero
                let actionGap: CGFloat = (leadingSize.width > 0 && trailingSize.width > 0) ? horizontalSpacing : 0
                let actionRowWidth = leadingSize.width + trailingSize.width + actionGap
                let totalWidth = max(fieldSize.width + inset * 2, actionRowWidth)
                let rowGap: CGFloat = (fieldSize.height > 0 && actionRowHeight > 0) ? stackedRowSpacing : 0
                let totalHeight = stackedTopInset + fieldSize.height + rowGap + actionRowHeight
                return CGSize(width: totalWidth, height: totalHeight)
            }
        } else {
            let hasVisibleLeading = hasLeading && slots.leading != nil && leadingSize.width > 0
            let hasVisibleTrailing = slots.trailing != nil && trailingSize.width > 0
            let leadingBlock = hasVisibleLeading ? (leadingSize.width + horizontalSpacing) : 0
            let trailingBlock = hasVisibleTrailing ? (trailingSize.width + horizontalSpacing) : 0
            let fieldInsets = inlineFieldLeadingInset + inlineFieldTrailingInset

            if let proposedWidth = proposal.width, proposedWidth.isFinite {
                let safeWidth = max(0, proposedWidth)
                let fieldWidth = max(1, safeWidth - leadingBlock - trailingBlock - fieldInsets)
                let fieldSize = slots.field?.sizeThatFits(
                    ProposedViewSize(width: fieldWidth, height: nil)
                ) ?? .zero
                let totalHeight = max(leadingSize.height, trailingSize.height, fieldSize.height)
                return CGSize(width: safeWidth, height: totalHeight)
            } else {
                let fieldSize = slots.field?.sizeThatFits(.unspecified) ?? .zero
                let totalWidth = leadingBlock + fieldInsets + fieldSize.width + trailingBlock
                let totalHeight = max(leadingSize.height, trailingSize.height, fieldSize.height)
                return CGSize(width: totalWidth, height: totalHeight)
            }
        }
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let slots = resolveSlots(from: subviews)
        let leadingSize = (hasLeading ? slots.leading?.sizeThatFits(.unspecified) : nil) ?? .zero
        let trailingSize = slots.trailing?.sizeThatFits(.unspecified) ?? .zero

        if !hasLeading, let unusedLeading = slots.leading {
            unusedLeading.place(
                at: bounds.origin,
                anchor: .topLeading,
                proposal: ProposedViewSize(width: 0, height: 0)
            )
        }

        if isStacked {
            let actionRowHeight = max(leadingSize.height, trailingSize.height)
            let inset = stackedFieldHorizontalInset
            let fieldWidth = max(1, bounds.width - inset * 2)
            let fieldSize = slots.field?.sizeThatFits(
                ProposedViewSize(width: fieldWidth, height: nil)
            ) ?? .zero

            let fieldOrigin = CGPoint(
                x: bounds.minX + inset,
                y: bounds.minY + stackedTopInset
            )
            slots.field?.place(
                at: fieldOrigin,
                anchor: .topLeading,
                proposal: ProposedViewSize(width: fieldWidth, height: fieldSize.height)
            )

            let rowGap: CGFloat = (fieldSize.height > 0 && actionRowHeight > 0) ? stackedRowSpacing : 0
            let naturalActionTop = bounds.minY + stackedTopInset + fieldSize.height + rowGap
            let actionRowTop = max(naturalActionTop, bounds.maxY - actionRowHeight)
            let actionRowMidY = actionRowTop + actionRowHeight / 2

            if hasLeading, let leading = slots.leading {
                leading.place(
                    at: CGPoint(x: bounds.minX, y: actionRowMidY),
                    anchor: .leading,
                    proposal: ProposedViewSize(leadingSize)
                )
            }

            if let trailing = slots.trailing {
                trailing.place(
                    at: CGPoint(x: bounds.maxX, y: actionRowMidY),
                    anchor: .trailing,
                    proposal: ProposedViewSize(trailingSize)
                )
            }
        } else {
            let hasVisibleLeading = hasLeading && slots.leading != nil && leadingSize.width > 0
            let hasVisibleTrailing = slots.trailing != nil && trailingSize.width > 0
            let leadingBlock = hasVisibleLeading ? (leadingSize.width + horizontalSpacing) : 0
            let trailingBlock = hasVisibleTrailing ? (trailingSize.width + horizontalSpacing) : 0
            let fieldWidth = max(
                1,
                bounds.width - leadingBlock - trailingBlock - inlineFieldLeadingInset - inlineFieldTrailingInset
            )
            let fieldSize = slots.field?.sizeThatFits(
                ProposedViewSize(width: fieldWidth, height: nil)
            ) ?? .zero

            let actionRowHeight = max(leadingSize.height, trailingSize.height)
            let anchorButtonsToBottom = fieldSize.height > actionRowHeight + 4

            if hasLeading, let leading = slots.leading {
                if anchorButtonsToBottom {
                    leading.place(
                        at: CGPoint(x: bounds.minX, y: bounds.maxY),
                        anchor: .bottomLeading,
                        proposal: ProposedViewSize(leadingSize)
                    )
                } else {
                    leading.place(
                        at: CGPoint(x: bounds.minX, y: bounds.midY),
                        anchor: .leading,
                        proposal: ProposedViewSize(leadingSize)
                    )
                }
            }

            if let field = slots.field {
                let fieldX = bounds.minX + leadingBlock + inlineFieldLeadingInset
                field.place(
                    at: CGPoint(x: fieldX, y: bounds.midY),
                    anchor: .leading,
                    proposal: ProposedViewSize(width: fieldWidth, height: fieldSize.height)
                )
            }

            if let trailing = slots.trailing {
                if anchorButtonsToBottom {
                    trailing.place(
                        at: CGPoint(x: bounds.maxX, y: bounds.maxY),
                        anchor: .bottomTrailing,
                        proposal: ProposedViewSize(trailingSize)
                    )
                } else {
                    trailing.place(
                        at: CGPoint(x: bounds.maxX, y: bounds.midY),
                        anchor: .trailing,
                        proposal: ProposedViewSize(trailingSize)
                    )
                }
            }
        }
    }
}

// MARK: - Composer Focus & Voice Breathing Glow Ring

/// Warm vermilion focus rim and breathing voice-capture halo shared across adaptive composers.
struct ComposerWarmGlowRing: View {
    let active: Bool
    let isCancelling: Bool
    let isFocused: Bool
    let cornerRadius: CGFloat
    let palette: UltronPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            if active {
                shape
                    .stroke(
                        isCancelling
                            ? Color.vermilion.opacity(0.68)
                            : Color.vermilion.opacity(reduceMotion ? 0.42 : (breathe ? 0.58 : 0.24)),
                        lineWidth: isCancelling ? 1.5 : 1.25
                    )
                    .shadow(
                        color: Color.vermilion.opacity(
                            reduceMotion ? 0.16 : (breathe ? (palette.isDark ? 0.30 : 0.22) : 0.08)
                        ),
                        radius: breathe ? 10 : 5,
                        x: 0,
                        y: 0
                    )
            } else if isFocused {
                shape
                    .stroke(palette.focusBorder, lineWidth: 1.0)
            }
        }
        .allowsHitTesting(false)
        .onAppear { syncBreathing() }
        .onChange(of: active) { _, _ in syncBreathing() }
        .onChange(of: reduceMotion) { _, _ in syncBreathing() }
    }

    private func syncBreathing() {
        guard active && !reduceMotion else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                breathe = false
            }
            return
        }
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            breathe = false
        }
        withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: true)) {
            breathe = true
        }
    }
}

// MARK: - Quantized Geometry Preference Keys (iOS 17 / macOS 15 Compatible)

private struct ComposerContainerWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct ComposerFieldHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

// MARK: - Isolated Leaf Adaptive Composer Container

/// Self-contained composer leaf managing single-line <-> two-row stacking with hysteresis lock.
/// Keeps all measurement `@State` local so keystrokes never trigger parent view recomputation,
/// and enforces non-interactive fallback glass (`interactive: false, native: false`) on iOS 26+.
struct AdaptiveComposerContainer<Leading: View, Field: View, Trailing: View>: View {
    let text: String
    let sessionIdentity: String
    let hasLeading: Bool
    let leadingReserveWidth: CGFloat
    let trailingTypingReserveWidth: CGFloat
    let cornerRadiusSingle: CGFloat
    let cornerRadiusStacked: CGFloat
    let minHeight: CGFloat
    let isFocused: Bool
    let isVoiceActive: Bool
    let isVoiceCancelling: Bool
    let palette: UltronPalette
    let hysteresis: ComposerStackHysteresis
    let horizontalSpacing: CGFloat
    let stackedRowSpacing: CGFloat
    let stackedFieldHorizontalInset: CGFloat
    let stackedTopInset: CGFloat
    let inlineFieldLeadingInset: CGFloat
    let inlineFieldTrailingInset: CGFloat
    let contentLeadingPadding: CGFloat
    let contentTrailingPadding: CGFloat
    let contentVerticalPadding: CGFloat
    let appliesGlassShell: Bool
    let onStackedChange: ((Bool) -> Void)?
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let field: () -> Field
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var isStacked: Bool = false
    @State private var containerWidth: CGFloat = 0
    @State private var measuredFieldHeight: CGFloat = 0
    @State private var singleLineFieldHeight: CGFloat = 0
    @State private var lastAppliedSessionIdentity: String

    init(
        text: String,
        sessionIdentity: String,
        hasLeading: Bool = true,
        leadingReserveWidth: CGFloat = UltronDockMetrics.composerActionSize,
        trailingTypingReserveWidth: CGFloat = UltronDockMetrics.composerActionSize,
        cornerRadiusSingle: CGFloat = UltronDockMetrics.composerCornerRadius,
        cornerRadiusStacked: CGFloat = UltronDockMetrics.composerExpandedCornerRadius,
        minHeight: CGFloat = UltronDockMetrics.composerMinHeight,
        isFocused: Bool = false,
        isVoiceActive: Bool = false,
        isVoiceCancelling: Bool = false,
        palette: UltronPalette,
        hysteresis: ComposerStackHysteresis = .standard,
        horizontalSpacing: CGFloat = 7,
        stackedRowSpacing: CGFloat = UltronDockMetrics.composerStackedRowSpacing,
        stackedFieldHorizontalInset: CGFloat = 8,
        stackedTopInset: CGFloat = 4,
        inlineFieldLeadingInset: CGFloat? = nil,
        inlineFieldTrailingInset: CGFloat = 0,
        contentLeadingPadding: CGFloat = 8,
        contentTrailingPadding: CGFloat = 7,
        contentVerticalPadding: CGFloat = 7,
        appliesGlassShell: Bool = true,
        onStackedChange: ((Bool) -> Void)? = nil,
        @ViewBuilder leading: @escaping () -> Leading,
        @ViewBuilder field: @escaping () -> Field,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.text = text
        self.sessionIdentity = sessionIdentity
        self.hasLeading = hasLeading
        self.leadingReserveWidth = hasLeading ? max(0, leadingReserveWidth) : 0
        self.trailingTypingReserveWidth = max(0, trailingTypingReserveWidth)
        self.cornerRadiusSingle = cornerRadiusSingle
        self.cornerRadiusStacked = cornerRadiusStacked
        self.minHeight = minHeight
        self.isFocused = isFocused
        self.isVoiceActive = isVoiceActive
        self.isVoiceCancelling = isVoiceCancelling
        self.palette = palette
        self.hysteresis = hysteresis
        self.horizontalSpacing = max(0, horizontalSpacing)
        self.stackedRowSpacing = max(0, stackedRowSpacing)
        self.stackedFieldHorizontalInset = max(0, stackedFieldHorizontalInset)
        self.stackedTopInset = max(0, stackedTopInset)
        self.inlineFieldLeadingInset = max(0, inlineFieldLeadingInset ?? (hasLeading ? 2 : 10))
        self.inlineFieldTrailingInset = max(0, inlineFieldTrailingInset)
        self.contentLeadingPadding = max(0, contentLeadingPadding)
        self.contentTrailingPadding = max(0, contentTrailingPadding)
        self.contentVerticalPadding = max(0, contentVerticalPadding)
        self.appliesGlassShell = appliesGlassShell
        self.onStackedChange = onStackedChange
        self.leading = leading
        self.field = field
        self.trailing = trailing
        self._lastAppliedSessionIdentity = State(initialValue: sessionIdentity)
    }

    private var currentCornerRadius: CGFloat {
        isStacked ? cornerRadiusStacked : cornerRadiusSingle
    }

    private var inlineAvailableWidth: CGFloat {
        ComposerStackHysteresis.inlineAvailableWidth(
            containerWidth: containerWidth,
            hasLeading: hasLeading,
            leadingReserveWidth: leadingReserveWidth,
            trailingTypingReserveWidth: trailingTypingReserveWidth,
            horizontalPadding: contentLeadingPadding + contentTrailingPadding,
            horizontalSpacing: horizontalSpacing,
            fieldHorizontalInset: inlineFieldLeadingInset + inlineFieldTrailingInset
        )
    }

    private var layoutContent: some View {
        AdaptiveComposerLayout(
            isStacked: isStacked,
            hasLeading: hasLeading,
            horizontalSpacing: horizontalSpacing,
            stackedRowSpacing: stackedRowSpacing,
            stackedFieldHorizontalInset: stackedFieldHorizontalInset,
            stackedTopInset: stackedTopInset,
            inlineFieldLeadingInset: inlineFieldLeadingInset,
            inlineFieldTrailingInset: inlineFieldTrailingInset
        ) {
            if hasLeading {
                leading()
                    .layoutValue(key: ComposerSlotKey.self, value: .leading)
            }

            field()
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ComposerFieldHeightKey.self,
                            value: proxy.size.height.rounded()
                        )
                    }
                }
                .layoutValue(key: ComposerSlotKey.self, value: .field)

            trailing()
                .layoutValue(key: ComposerSlotKey.self, value: .trailing)
        }
        .padding(.leading, contentLeadingPadding)
        .padding(.trailing, contentTrailingPadding)
        .padding(.vertical, contentVerticalPadding)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .center)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ComposerContainerWidthKey.self,
                    value: proxy.size.width.rounded()
                )
            }
        }
    }

    var body: some View {
        Group {
            if appliesGlassShell {
                layoutContent
                    .ultronGlass(
                        .regular,
                        in: RoundedRectangle(cornerRadius: currentCornerRadius, style: .continuous),
                        interactive: false,
                        native: false,
                        palette: palette
                    )
                    .overlay {
                        ComposerWarmGlowRing(
                            active: isVoiceActive,
                            isCancelling: isVoiceCancelling,
                            isFocused: isFocused,
                            cornerRadius: currentCornerRadius,
                            palette: palette
                        )
                    }
                    .shadow(
                        color: (isFocused || isVoiceActive) ? palette.focusGlow : .clear,
                        radius: 12,
                        x: 0,
                        y: 2
                    )
            } else {
                layoutContent
            }
        }
        .onPreferenceChange(ComposerContainerWidthKey.self) { newWidth in
            guard newWidth > 0, abs(newWidth - containerWidth) >= 1 else { return }
            let hadPreviousWidth = containerWidth > 0
            containerWidth = newWidth
            captureSingleLineBaselineIfEligible(height: measuredFieldHeight)
            reevaluateStacking(animated: hadPreviousWidth)
        }
        .onPreferenceChange(ComposerFieldHeightKey.self) { newHeight in
            guard newHeight > 0, abs(newHeight - measuredFieldHeight) >= 1 else { return }
            measuredFieldHeight = newHeight
            captureSingleLineBaselineIfEligible(height: newHeight)
            reevaluateStacking(animated: true)
        }
        .onChange(of: text) { _, _ in
            if sessionIdentity != lastAppliedSessionIdentity {
                lastAppliedSessionIdentity = sessionIdentity
                resetStackingForContextChange()
            } else {
                reevaluateStacking(animated: true)
            }
        }
        .onChange(of: sessionIdentity) { _, newIdentity in
            guard newIdentity != lastAppliedSessionIdentity else { return }
            lastAppliedSessionIdentity = newIdentity
            resetStackingForContextChange()
        }
        .onChange(of: dynamicTypeSize) { _, _ in
            singleLineFieldHeight = 0
            reevaluateStacking(animated: false)
        }
        .onAppear {
            reevaluateStacking(animated: false)
        }
    }

    private func captureSingleLineBaselineIfEligible(height: CGFloat) {
        guard height > 0 else { return }
        if singleLineFieldHeight > 0 && height < singleLineFieldHeight {
            singleLineFieldHeight = height
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            singleLineFieldHeight = height
            return
        }
        guard singleLineFieldHeight <= 0,
              !isStacked,
              !text.contains(where: \.isNewline),
              inlineAvailableWidth > hysteresis.minimumInlineWidth else {
            return
        }
        let estimated = ComposerTextWidthEstimator.estimatedSingleLineWidth(
            for: text,
            dynamicTypeSize: dynamicTypeSize
        )
        if estimated < inlineAvailableWidth * 0.55 {
            singleLineFieldHeight = height
        }
    }

    private func reevaluateStacking(animated: Bool) {
        let estimatedWidth = ComposerTextWidthEstimator.estimatedSingleLineWidth(
            for: text,
            dynamicTypeSize: dynamicTypeSize
        )
        let next = hysteresis.nextStackedState(
            currentlyStacked: isStacked,
            text: text,
            inlineAvailableWidth: inlineAvailableWidth,
            estimatedSingleLineWidth: estimatedWidth,
            measuredFieldHeight: measuredFieldHeight,
            singleLineFieldHeight: singleLineFieldHeight
        )
        applyStackedState(next, animated: animated)
    }

    private func resetStackingForContextChange() {
        measuredFieldHeight = 0
        let estimatedWidth = ComposerTextWidthEstimator.estimatedSingleLineWidth(
            for: text,
            dynamicTypeSize: dynamicTypeSize
        )
        let next = hysteresis.nextStackedState(
            currentlyStacked: false,
            text: text,
            inlineAvailableWidth: inlineAvailableWidth,
            estimatedSingleLineWidth: estimatedWidth,
            measuredFieldHeight: 0,
            singleLineFieldHeight: singleLineFieldHeight
        )
        applyStackedState(next, animated: false)
    }

    private func applyStackedState(_ next: Bool, animated: Bool) {
        guard next != isStacked else { return }
        if animated {
            UltronMotion.perform(UltronMotion.composer, reduceMotion: reduceMotion) {
                isStacked = next
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                isStacked = next
            }
        }
        onStackedChange?(next)
    }
}

extension AdaptiveComposerContainer where Leading == EmptyView {
    /// Convenience initializer for composers without a leading slot (e.g. Tasks quick add bar).
    init(
        text: String,
        sessionIdentity: String,
        trailingTypingReserveWidth: CGFloat = UltronDockMetrics.composerActionSize,
        cornerRadiusSingle: CGFloat = UltronDockMetrics.composerCornerRadius,
        cornerRadiusStacked: CGFloat = UltronDockMetrics.composerExpandedCornerRadius,
        minHeight: CGFloat = UltronDockMetrics.composerMinHeight,
        isFocused: Bool = false,
        isVoiceActive: Bool = false,
        isVoiceCancelling: Bool = false,
        palette: UltronPalette,
        hysteresis: ComposerStackHysteresis = .standard,
        horizontalSpacing: CGFloat = 7,
        stackedRowSpacing: CGFloat = UltronDockMetrics.composerStackedRowSpacing,
        stackedFieldHorizontalInset: CGFloat = 8,
        stackedTopInset: CGFloat = 4,
        inlineFieldLeadingInset: CGFloat = 10,
        inlineFieldTrailingInset: CGFloat = 0,
        contentLeadingPadding: CGFloat = 8,
        contentTrailingPadding: CGFloat = 7,
        contentVerticalPadding: CGFloat = 7,
        appliesGlassShell: Bool = true,
        onStackedChange: ((Bool) -> Void)? = nil,
        @ViewBuilder field: @escaping () -> Field,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.init(
            text: text,
            sessionIdentity: sessionIdentity,
            hasLeading: false,
            leadingReserveWidth: 0,
            trailingTypingReserveWidth: trailingTypingReserveWidth,
            cornerRadiusSingle: cornerRadiusSingle,
            cornerRadiusStacked: cornerRadiusStacked,
            minHeight: minHeight,
            isFocused: isFocused,
            isVoiceActive: isVoiceActive,
            isVoiceCancelling: isVoiceCancelling,
            palette: palette,
            hysteresis: hysteresis,
            horizontalSpacing: horizontalSpacing,
            stackedRowSpacing: stackedRowSpacing,
            stackedFieldHorizontalInset: stackedFieldHorizontalInset,
            stackedTopInset: stackedTopInset,
            inlineFieldLeadingInset: inlineFieldLeadingInset,
            inlineFieldTrailingInset: inlineFieldTrailingInset,
            contentLeadingPadding: contentLeadingPadding,
            contentTrailingPadding: contentTrailingPadding,
            contentVerticalPadding: contentVerticalPadding,
            appliesGlassShell: appliesGlassShell,
            onStackedChange: onStackedChange,
            leading: { EmptyView() },
            field: field,
            trailing: trailing
        )
    }
}
