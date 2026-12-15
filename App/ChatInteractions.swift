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

// MARK: - Reply Quote Context

struct ReplyQuoteContext: Equatable {
    let lineID: UUID
    let senderLabel: String
    let previewText: String
    let isMine: Bool
    let fullText: String
}

// MARK: - Message Reactions (Persistent + Real Assistant Prompt Injection)

struct MessageReactionRecord: Codable, Equatable, Sendable {
    let key: String
    let sessionID: String
    let isMine: Bool
    let emoji: String
    let excerpt: String
    var sentToAssistant: Bool
    let updatedAt: Date
}

@MainActor
final class MessageReactionStore: ObservableObject {
    static let availableEmojis: [String] = ["❤️", "👍", "👎", "😂", "‼️", "❓"]
    private static let storageKey = "app.zhaoxi.ultron.messageReactions.v1"

    @Published private(set) var records: [String: MessageReactionRecord] = [:]
    private let inMemory: Bool

    init(inMemory: Bool = false) {
        self.inMemory = inMemory
        if !inMemory {
            loadFromDefaults()
        }
    }

    static func normalizedScope(_ sessionID: String?) -> String {
        let trimmed = sessionID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "unbound" : trimmed
    }

    /// Deterministic SHA256 key based on sessionID + role + normalized message text.
    static func messageKey(sessionID: String?, isMine: Bool, text: String) -> String {
        let scope = normalizedScope(sessionID)
        let role = isMine ? "user" : "assistant"
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = "\(scope)\u{0}\(role)\u{0}\(normalized)"
        let digest = SHA256.hash(data: Data(payload.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func makeExcerpt(from cleanText: String, limit: Int = 60) -> String {
        let collapsed = cleanText
            .replacingOccurrences(of: "```", with: "")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return "（消息内容）" }
        if collapsed.count <= limit {
            return collapsed
        }
        return String(collapsed.prefix(limit)) + "…"
    }

    func reaction(sessionID: String?, isMine: Bool, text: String) -> String? {
        let key = Self.messageKey(sessionID: sessionID, isMine: isMine, text: text)
        return records[key]?.emoji
    }

    @discardableResult
    func toggleReaction(
        emoji: String,
        sessionID: String?,
        isMine: Bool,
        rawText: String,
        cleanDisplayText: String
    ) -> String? {
        let key = Self.messageKey(sessionID: sessionID, isMine: isMine, text: rawText)
        let result: String?
        if records[key]?.emoji == emoji {
            records.removeValue(forKey: key)
            result = nil
        } else {
            let record = MessageReactionRecord(
                key: key,
                sessionID: Self.normalizedScope(sessionID),
                isMine: isMine,
                emoji: emoji,
                excerpt: Self.makeExcerpt(from: cleanDisplayText),
                sentToAssistant: false,
                updatedAt: Date()
            )
            records[key] = record
            result = emoji
        }
        persistIfNeeded()
        return result
    }

    func pendingReactions(forSessionID sessionID: String?) -> [MessageReactionRecord] {
        let scope = Self.normalizedScope(sessionID)
        return records.values
            .filter { $0.sessionID == scope && !$0.sentToAssistant }
            .sorted { $0.updatedAt < $1.updatedAt }
    }

    func formattedPendingBlock(forSessionID sessionID: String?) -> (block: String, keys: [String])? {
        let pending = pendingReactions(forSessionID: sessionID)
        guard !pending.isEmpty else { return nil }
        let items = pending.map { record -> String in
            let targetLabel = record.isMine ? "我的消息" : "你的回复"
            return "- \(record.emoji) 针对\(targetLabel)：「\(record.excerpt)」"
        }
        let block = "[表情回应]\n" + items.joined(separator: "\n")
        return (block, pending.map(\.key))
    }

    /// 只标记组稿时已存在的回应；回合进行中改过的表情下次再发。
    func markSent(keys: [String], composedAt: Date) {
        guard !keys.isEmpty else { return }
        var changed = false
        for key in keys {
            if var record = records[key], !record.sentToAssistant, record.updatedAt <= composedAt {
                record.sentToAssistant = true
                records[key] = record
                changed = true
            }
        }
        if changed {
            persistIfNeeded()
        }
    }

    func clearAll() {
        records.removeAll()
        if !inMemory {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
        }
    }

    #if DEBUG
    func seedPreview(
        _ items: [(sessionID: String, isMine: Bool, rawText: String, cleanDisplayText: String, emoji: String, sent: Bool)]
    ) {
        var next: [String: MessageReactionRecord] = [:]
        let now = Date()
        for (idx, item) in items.enumerated() {
            let key = Self.messageKey(sessionID: item.sessionID, isMine: item.isMine, text: item.rawText)
            next[key] = MessageReactionRecord(
                key: key,
                sessionID: Self.normalizedScope(item.sessionID),
                isMine: item.isMine,
                emoji: item.emoji,
                excerpt: Self.makeExcerpt(from: item.cleanDisplayText),
                sentToAssistant: item.sent,
                updatedAt: now.addingTimeInterval(Double(idx))
            )
        }
        records = next
    }
    #endif

    private func loadFromDefaults() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([String: MessageReactionRecord].self, from: data) else {
            return
        }
        records = decoded
    }

    private func persistIfNeeded() {
        guard !inMemory else { return }
        if records.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
            return
        }
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - Bubble Corner Reaction Pill Badge

struct MessageReactionBadge: View {
    let emoji: String
    let palette: UltronPalette
    let onTap: () -> Void

    var body: some View {
        Button {
            Haptics.soft()
            onTap()
        } label: {
            Text(emoji)
                .font(.system(size: 13.5))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(palette.surface, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(palette.hairline, lineWidth: 0.7)
                )
                .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
                .shadow(color: palette.ambientShadow.opacity(0.65), radius: 6, x: 0, y: 2)
        }
        .buttonStyle(PressScaleStyle(scale: 0.90))
        .accessibilityLabel("表情回应：\(emoji)，轻点取消")
    }
}

// MARK: - Reply Focus Mode Views (iOS Claude Duet Focus Reply)

struct ReplyFocusBackdropView: View {
    let palette: UltronPalette

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if !reduceTransparency {
                Rectangle()
                    .fill(.ultraThinMaterial)
            }
            palette.paper.opacity(reduceTransparency ? 0.98 : 0.90)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
    }
}

struct ReplyFocusCloseButton: View {
    let palette: UltronPalette
    let action: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(palette.ink)
                .frame(width: 40, height: 40)
                .background {
                    if reduceTransparency {
                        Circle()
                            .fill(palette.glassSolidFallback)
                    } else {
                        ZStack {
                            Circle().fill(.regularMaterial)
                            Circle().fill(palette.glassWarmWash.opacity(0.55))
                        }
                    }
                }
                .overlay {
                    Circle()
                        .stroke(
                            reduceTransparency ? palette.glassSolidBorder : palette.hairline,
                            lineWidth: reduceTransparency ? 1.0 : 0.7
                        )
                }
                .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
                .shadow(color: palette.ambientShadow, radius: 10, x: 0, y: 4)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.90))
        .accessibilityLabel("退出回复聚焦模式")
    }
}

struct ReplyFocusBubbleContainer<BubbleContent: View>: View {
    let isMine: Bool
    let maxHeight: CGFloat
    @ViewBuilder let bubble: () -> BubbleContent

    var body: some View {
        let clampedMax = max(100, maxHeight)
        ViewThatFits(in: .vertical) {
            alignedBubble
            ScrollView(.vertical, showsIndicators: true) {
                alignedBubble
            }
            .frame(maxHeight: clampedMax)
        }
        .frame(maxWidth: .infinity, maxHeight: clampedMax, alignment: isMine ? .bottomTrailing : .bottomLeading)
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
    }

    private var alignedBubble: some View {
        HStack(spacing: 0) {
            if isMine {
                Spacer(minLength: 48)
                bubble()
            } else {
                bubble()
                    .padding(.trailing, 12)
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Non-Interfering Bubble Long-Press Modifier (iOS)

struct BubbleLongPressModifier: ViewModifier {
    let enabled: Bool
    let reduceMotion: Bool
    let onTrigger: () -> Void

    @State private var isPressing = false

    func body(content: Content) -> some View {
        #if os(iOS)
        // 用 onLongPressGesture：simultaneousGesture(LongPressGesture) 会让从气泡起手的滑动无法滚动列表
        content
            .scaleEffect(enabled && !reduceMotion && isPressing ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isPressing)
            .onLongPressGesture(minimumDuration: 0.36, maximumDistance: 10) {
                guard enabled else { return }
                onTrigger()
            } onPressingChanged: { pressing in
                isPressing = enabled && pressing
            }
        #else
        content
        #endif
    }
}

// MARK: - Custom Long-Press Floating Overlay (iOS Claude Duet)

struct MessageLongPressConfig: Equatable {
    let lineID: UUID
    let isMine: Bool
    let initialFrame: CGRect
    let currentReaction: String?
    let copyText: String
    let selectText: String
    let shareText: String
    let rawCopyText: String?
    let hasExistingDocument: Bool
    let canCondense: Bool
}

struct MessageLongPressOverlay<BubbleContent: View>: View {
    let config: MessageLongPressConfig
    let liveFrame: CGRect?
    let palette: UltronPalette
    let reduceMotion: Bool
    let onDismiss: () -> Void
    let onSelectReaction: (String) -> Void
    let onReply: () -> Void
    let onCopy: () -> Void
    let onSelectText: () -> Void
    let onCopyRaw: (() -> Void)?
    let onDocumentAction: (() -> Void)?
    let onCondense: (() -> Void)?
    let onCreateTask: (() -> Void)?
    let onMarkAwaitingReview: (() -> Void)?
    @ViewBuilder let bubble: () -> BubbleContent

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var appeared = false
    @State private var isDismissing = false
    @State private var measuredBubbleHeight: CGFloat = 0
    @State private var measuredMenuHeight: CGFloat = 0

    private let reactionBarHeight: CGFloat = 48
    private let reactionBarWidth: CGFloat = 264
    private let menuWidth: CGFloat = 204
    private let verticalGap: CGFloat = 10
    private let edgeInset: CGFloat = 16

    private var estimatedMenuHeight: CGFloat {
        CGFloat(3) * 41.5 + 12
    }

    private var springAnimation: Animation {
        UltronMotion.resolve(ChatInteractionMotion.longPress, reduceMotion: reduceMotion) ?? .easeOut(duration: 0.16)
    }

    private var windowSafeAreaInsets: EdgeInsets {
        #if os(iOS)
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        let insets = window?.safeAreaInsets ?? .zero
        return EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
        #else
        return EdgeInsets()
        #endif
    }

    var body: some View {
        GeometryReader { geo in
            let overlayGlobal = geo.frame(in: .global)
            let screenWidth = geo.size.width
            let screenHeight = geo.size.height
            // ignoresSafeArea 之后 geo.safeAreaInsets 为 0，改从窗口读取，避免表情条压到状态栏
            let insets = windowSafeAreaInsets
            let safeTop = max(geo.safeAreaInsets.top, insets.top) + 10
            let safeBottom = screenHeight - max(geo.safeAreaInsets.bottom, insets.bottom) - 12
            let availableH = max(240, safeBottom - safeTop)

            let rawGlobal = resolvedSourceFrame(overlayGlobal: overlayGlobal, screenWidth: screenWidth, safeTop: safeTop, availableH: availableH)
            let localBubble = CGRect(
                x: rawGlobal.minX - overlayGlobal.minX,
                y: rawGlobal.minY - overlayGlobal.minY,
                width: min(rawGlobal.width, screenWidth - 32),
                height: rawGlobal.height
            )

            let rawMenuHeight = measuredMenuHeight > 12 ? measuredMenuHeight : estimatedMenuHeight
            let menuDisplayHeight = min(rawMenuHeight, max(160, availableH - reactionBarHeight - verticalGap * 2 - 96))
            let maxBubbleHeight = max(92, availableH - reactionBarHeight - verticalGap * 2 - menuDisplayHeight)
            let intrinsicBubbleHeight = measuredBubbleHeight > 12 ? measuredBubbleHeight : max(44, localBubble.height)
            let displayBubbleHeight = min(intrinsicBubbleHeight, maxBubbleHeight)
            let isBubbleCapped = intrinsicBubbleHeight > maxBubbleHeight + 1

            let minBubbleY = safeTop + reactionBarHeight + verticalGap
            let maxBubbleY = safeBottom - menuDisplayHeight - verticalGap - displayBubbleHeight
            let finalBubbleY: CGFloat = minBubbleY <= maxBubbleY
                ? min(max(localBubble.minY, minBubbleY), maxBubbleY)
                : minBubbleY

            let bubbleX = clampedHorizontalOrigin(
                desired: localBubble.minX,
                width: localBubble.width,
                screenWidth: screenWidth
            )
            let bubbleTrailingX = bubbleX + localBubble.width

            let reactionX = clampedHorizontalOrigin(
                desired: config.isMine ? (bubbleTrailingX - reactionBarWidth) : bubbleX,
                width: reactionBarWidth,
                screenWidth: screenWidth
            )
            let menuX = clampedHorizontalOrigin(
                desired: config.isMine ? (bubbleTrailingX - menuWidth) : bubbleX,
                width: menuWidth,
                screenWidth: screenWidth
            )

            let bubbleCorner: CGFloat = config.isMine ? 22 : 20
            let reactionY = finalBubbleY - verticalGap - reactionBarHeight
            let menuY = finalBubbleY + displayBubbleHeight + verticalGap

            ZStack(alignment: .topLeading) {
                // Full-screen dim scrim (~20% light / ~32% dark)
                Color.black
                    .opacity(appeared ? (palette.isDark ? 0.34 : 0.20) : 0.0)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        dismissAnimated()
                    }
                    .accessibilityLabel("关闭操作菜单")
                    .accessibilityAddTraits(.isButton)

                // Floated target bubble (lifted ~1.02x, full brightness, height-capped & scrollable if needed)
                Group {
                    if isBubbleCapped {
                        ScrollView(.vertical, showsIndicators: false) {
                            measuredBubble
                                .frame(width: localBubble.width, alignment: config.isMine ? .trailing : .leading)
                        }
                        .frame(width: localBubble.width, height: displayBubbleHeight)
                        .clipShape(RoundedRectangle(cornerRadius: bubbleCorner, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: bubbleCorner, style: .continuous)
                                .stroke(config.isMine
                                    ? (palette.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.03))
                                    : palette.aiBubbleBorder,
                                    lineWidth: 0.6)
                        )
                    } else {
                        measuredBubble
                            .frame(width: localBubble.width, alignment: config.isMine ? .trailing : .leading)
                    }
                }
                .onPreferenceChange(LongPressBubbleHeightKey.self) { height in
                    if height > 12 && abs(measuredBubbleHeight - height) > 0.5 {
                        measuredBubbleHeight = height
                    }
                }
                .shadow(color: Color.black.opacity(palette.isDark ? 0.42 : 0.14), radius: 18, x: 0, y: 8)
                .scaleEffect(appeared && !reduceMotion ? 1.02 : 1.0)
                .position(
                    x: bubbleX + localBubble.width / 2,
                    y: finalBubbleY + displayBubbleHeight / 2
                )
                .allowsHitTesting(isBubbleCapped)

                // Reaction capsule bar above bubble
                reactionPillBar
                    .frame(width: reactionBarWidth, height: reactionBarHeight)
                    .scaleEffect(
                        appeared || reduceMotion ? 1.0 : 0.62,
                        anchor: config.isMine ? .bottomTrailing : .bottomLeading
                    )
                    .opacity(appeared ? 1.0 : 0.0)
                    .position(
                        x: reactionX + reactionBarWidth / 2,
                        y: reactionY + reactionBarHeight / 2
                    )

                // Material action menu below bubble
                actionMenuCard(maxHeight: menuDisplayHeight)
                    .frame(width: menuWidth)
                    .onPreferenceChange(LongPressMenuHeightKey.self) { height in
                        if height > 12 && abs(measuredMenuHeight - height) > 0.5 {
                            measuredMenuHeight = height
                        }
                    }
                    .scaleEffect(
                        appeared || reduceMotion ? 1.0 : 0.86,
                        anchor: config.isMine ? .topTrailing : .topLeading
                    )
                    .opacity(appeared ? 1.0 : 0.0)
                    .position(
                        x: menuX + menuWidth / 2,
                        y: menuY + menuDisplayHeight / 2
                    )
            }
            .animation(springAnimation, value: appeared)
        }
        .ignoresSafeArea()
        .onAppear {
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(ChatInteractionMotion.longPress) {
                    appeared = true
                }
            }
        }
    }

    private var measuredBubble: some View {
        bubble()
            // 引用竖线等可伸展内容会撑满整屏，按内容固有高度排版
            .fixedSize(horizontal: false, vertical: true)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: LongPressBubbleHeightKey.self, value: proxy.size.height)
                }
            )
    }

    private func resolvedSourceFrame(
        overlayGlobal: CGRect,
        screenWidth: CGFloat,
        safeTop: CGFloat,
        availableH: CGFloat
    ) -> CGRect {
        if let liveFrame, liveFrame.width > 12, liveFrame.height > 12 {
            return liveFrame
        }
        if config.initialFrame.width > 12, config.initialFrame.height > 12 {
            return config.initialFrame
        }
        let fallbackWidth = config.isMine
            ? min(260, max(160, screenWidth - 88))
            : min(screenWidth - 52, 680)
        let fallbackX = config.isMine
            ? overlayGlobal.minX + screenWidth - 20 - fallbackWidth
            : overlayGlobal.minX + 20
        let fallbackY = overlayGlobal.minY + safeTop + min(140, availableH * 0.24)
        return CGRect(x: fallbackX, y: fallbackY, width: fallbackWidth, height: 112)
    }

    private func clampedHorizontalOrigin(desired: CGFloat, width: CGFloat, screenWidth: CGFloat) -> CGFloat {
        let maxX = max(edgeInset, screenWidth - edgeInset - width)
        return min(max(desired, edgeInset), maxX)
    }

    private var reactionPillBar: some View {
        HStack(spacing: 2) {
            ForEach(MessageReactionStore.availableEmojis, id: \.self) { emoji in
                let isSelected = (config.currentReaction == emoji)
                Button {
                    Haptics.selection()
                    dismissAnimated {
                        onSelectReaction(emoji)
                    }
                } label: {
                    Text(emoji)
                        .font(.system(size: 22))
                        .frame(width: 40, height: 40)
                        .background {
                            if isSelected {
                                Circle()
                                    .fill(palette.vermilionWash)
                                    .overlay(
                                        Circle()
                                            .stroke(Color.vermilion.opacity(0.32), lineWidth: 0.8)
                                    )
                            }
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.84))
                .accessibilityLabel(isSelected ? "取消回应 \(emoji)" : "回应 \(emoji)")
            }
        }
        .padding(.horizontal, 6)
        .frame(height: reactionBarHeight)
        .background(
            palette.isDark ? palette.surface : Color.white,
            in: Capsule()
        )
        .overlay(
            Capsule()
                .stroke(palette.hairline, lineWidth: 0.7)
        )
        .shadow(color: palette.contactShadow, radius: 4, x: 0, y: 2)
        .shadow(color: Color.black.opacity(palette.isDark ? 0.36 : 0.12), radius: 14, x: 0, y: 6)
    }

    private func actionMenuCard(maxHeight: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return ViewThatFits(in: .vertical) {
            menuItemsStack
            ScrollView(.vertical, showsIndicators: false) {
                menuItemsStack
            }
            .frame(maxHeight: maxHeight)
        }
        .background {
            if reduceTransparency {
                shape.fill(palette.glassSolidFallback)
            } else {
                ZStack {
                    shape.fill(.regularMaterial)
                    shape.fill(palette.isDark ? palette.surface.opacity(0.24) : Color.white.opacity(0.32))
                }
            }
        }
        .clipShape(shape)
        .overlay {
            shape
                .stroke(
                    reduceTransparency ? palette.glassSolidBorder : palette.hairline,
                    lineWidth: reduceTransparency ? 1.0 : 0.7
                )
        }
        .shadow(color: palette.contactShadow, radius: 4, x: 0, y: 2)
        .shadow(color: Color.black.opacity(palette.isDark ? 0.40 : 0.14), radius: 18, x: 0, y: 8)
    }

    private var menuItemsStack: some View {
        VStack(spacing: 0) {
            menuButton(title: "回复", systemImage: "arrowshape.turn.up.left") {
                dismissAnimated { onReply() }
            }

            menuButton(title: "复制", systemImage: "doc.on.doc") {
                dismissAnimated { onCopy() }
            }

            Menu {
                Button {
                    dismissAnimated { onSelectText() }
                } label: {
                    Label("选择文本", systemImage: "selection.pin.in.out")
                }
                ShareLink(item: config.shareText) {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
                if config.isMine {
                    if let onCopyRaw {
                        Button {
                            dismissAnimated { onCopyRaw() }
                        } label: {
                            Label("复制完整发送原文", systemImage: "doc.plaintext")
                        }
                    }
                } else {
                    if let onDocumentAction {
                        Button {
                            dismissAnimated { onDocumentAction() }
                        } label: {
                            Label(
                                config.hasExistingDocument ? "打开协作文档" : "收进协作文档",
                                systemImage: config.hasExistingDocument ? "doc.text" : "doc.badge.plus"
                            )
                        }
                    }
                    if let onCondense {
                        Button {
                            dismissAnimated { onCondense() }
                        } label: {
                            Label("精简重述", systemImage: "text.line.first.and.arrowtriangle.forward")
                        }
                        .disabled(!config.canCondense)
                    }
                    if let onCreateTask {
                        Button {
                            dismissAnimated { onCreateTask() }
                        } label: {
                            Label("转为任务", systemImage: "checklist")
                        }
                    }
                    if let onMarkAwaitingReview {
                        Button {
                            dismissAnimated { onMarkAwaitingReview() }
                        } label: {
                            Label("标记待审阅", systemImage: "clock.badge.questionmark")
                        }
                    }
                }
            } label: {
                menuRowLabel(title: "更多操作", systemImage: "ellipsis", disabled: false)
            }
            .buttonStyle(LongPressMenuRowButtonStyle(palette: palette))
        }
        .padding(.vertical, 6)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: LongPressMenuHeightKey.self, value: proxy.size.height)
            }
        )
    }

    private func menuButton(
        title: String,
        systemImage: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.soft()
            action()
        } label: {
            menuRowLabel(title: title, systemImage: systemImage, disabled: disabled)
        }
        .buttonStyle(LongPressMenuRowButtonStyle(palette: palette))
        .disabled(disabled)
    }

    private func menuRowLabel(title: String, systemImage: String, disabled: Bool) -> some View {
        HStack(spacing: 11) {
            Image(systemName: systemImage)
                .font(.system(size: 14.5, weight: .regular))
                .foregroundStyle(disabled ? palette.tertiaryInk : palette.ink)
                .frame(width: 20, alignment: .center)

            Text(title)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(disabled ? palette.tertiaryInk : palette.ink)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 41.5)
        .contentShape(Rectangle())
    }

    private func dismissAnimated(_ completion: (() -> Void)? = nil) {
        guard !isDismissing else { return }
        isDismissing = true
        if reduceMotion {
            appeared = false
            onDismiss()
            completion?()
            return
        }
        withAnimation(.easeOut(duration: 0.14)) {
            appeared = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
            onDismiss()
            completion?()
        }
    }
}

private struct LongPressBubbleHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

private struct LongPressMenuHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

private struct LongPressMenuRowButtonStyle: ButtonStyle {
    let palette: UltronPalette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                configuration.isPressed
                    ? (palette.isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))
                    : Color.clear
            )
    }
}

// MARK: - Selectable Full-Text Sheet ("选择文本")

struct SelectableTextItem: Identifiable, Equatable {
    let id = UUID()
    let text: String
}

struct SelectableMessageTextSheet: View {
    let text: String
    let palette: UltronPalette
    let onCopiedAll: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                #if os(iOS)
                SelectableReadOnlyTextView(
                    text: text,
                    textColor: UIColor(palette.ink)
                )
                #else
                ScrollView(.vertical) {
                    Text(verbatim: text)
                        .font(.body)
                        .foregroundStyle(palette.ink)
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                }
                #endif
            }
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle("选择文本")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("复制全部") {
                        Haptics.soft()
                        MessageBody.copy(text)
                        onCopiedAll()
                        dismiss()
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.vermilion)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        Haptics.tap()
                        dismiss()
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                }
            }
        }
        .tint(Color.vermilion)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #if os(iOS)
        .modifier(SelectableSheetCornerModifier())
        #endif
    }
}

#if os(iOS)
private struct SelectableSheetCornerModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.presentationCornerRadius(28)
        }
    }
}

private struct SelectableReadOnlyTextView: UIViewRepresentable {
    let text: String
    let textColor: UIColor

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = true
        tv.alwaysBounceVertical = true
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 16, left: 18, bottom: 28, right: 18)
        tv.textContainer.lineFragmentPadding = 0
        tv.adjustsFontForContentSizeCategory = true
        tv.dataDetectorTypes = [.link]
        applyStyledText(to: tv)
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        applyStyledText(to: uiView)
    }

    private func applyStyledText(to tv: UITextView) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.preferredFont(forTextStyle: .body),
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]
        if tv.attributedText?.string != text {
            tv.attributedText = NSAttributedString(string: text, attributes: attrs)
        } else {
            tv.textColor = textColor
        }
    }
}
#endif

// MARK: - Thinking Capsule (Two-Dot Orbital Fusion + Gray Copy)

struct ThinkingCapsuleView: View {
    let palette: UltronPalette
    /// 与「已读」旁的小点配对：点先飞过来，边框和文字再从它周围长出来。
    let dotNamespace: Namespace.ID

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var framed = false
    /// Duet 实测时间线：先是小点加「正在准备」，弹出后 2.2s 文字淡出，胶囊 0.3s 收窄成三点起伏。
    @State private var waitingSince: TimeInterval?

    private var waiting: Bool { waitingSince != nil }

    var body: some View {
        HStack(spacing: 5) {
            ThinkingWaveDots(
                palette: palette,
                reduceMotion: reduceMotion,
                waitingSince: waitingSince,
                dotNamespace: dotNamespace
            )

            if !waiting {
                Text("正在准备")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .transition(.opacity)
                    .opacity(framed ? 1 : 0)
                    // Duet 的文字是从点那一侧横着滑出来的，不是从下面冒出来。
                    .offset(x: framed || reduceMotion ? 0 : -10)
            }
        }
        .padding(.leading, waiting ? 15 : 6)
        .padding(.trailing, waiting ? 15 : 13)
        .padding(.vertical, 14.2) // 总高 46pt，与 Duet 实测一致
        .clipShape(Capsule())
        .background {
            // Duet 的胶囊是纯色 5% 灰底，没有描边；从约 18pt 小圆弹开并略微过冲回落。
            Capsule()
                .fill(palette.ink.opacity(palette.isDark ? 0.09 : 0.05))
                .scaleEffect(
                    x: framed || reduceMotion ? 1 : 0.17,
                    y: framed || reduceMotion ? 1 : 0.4,
                    anchor: .leading
                )
                .opacity(framed ? 1 : 0)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(waiting ? "正在仔细思考" : "正在准备")
        .task {
            try? await Task.sleep(for: .seconds(0.3))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.45, bounce: 0.25)) { framed = true }
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .snappy(duration: 0.3)) {
                waitingSince = Date.timeIntervalSinceReferenceDate
            }
        }
    }
}

/// 三个 7pt 灰点依次起伏（Duet：缩放 .777、60% 黑、错相上抬）。
/// 准备阶段只显示第一个陶土小点（保留「已读」旁飞入配对），进入等待后原地变灰缩小，右侧淡入另两点。
private struct ThinkingWaveDots: View {
    let palette: UltronPalette
    let reduceMotion: Bool
    let waitingSince: TimeInterval?
    let dotNamespace: Namespace.ID

    private static let dotSize: CGFloat = 7
    private static let dotScale: CGFloat = 0.777

    private var waiting: Bool { waitingSince != nil }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !waiting || reduceMotion)) { context in
            let elapsed = waitingSince.map { max(0, context.date.timeIntervalSinceReferenceDate - $0) } ?? 0
            // 第一点从静止平滑并入波形，避免切入瞬间跳变。
            let blend = reduceMotion ? 1.0 : min(1.0, elapsed / 0.25)
            let wave0 = wave(at: elapsed, index: 0)

            HStack(spacing: 4.5) {
                PulseDot(
                    color: waiting ? palette.ink.opacity(0.6) : .clay,
                    size: waiting ? Self.dotSize * Self.dotScale : 8,
                    active: !waiting
                )
                .frame(width: waiting ? Self.dotSize : 17.6, height: 17.6)
                .matchedGeometryEffect(id: "thinking-dot", in: dotNamespace)
                .opacity(waiting ? (1.0 - blend + blend * (0.45 + 0.55 * wave0)) : 1.0)
                .offset(y: waiting ? (-4.5 * wave0 * blend) : 0)

                if waiting {
                    ForEach(1..<3, id: \.self) { idx in
                        let w = wave(at: elapsed, index: idx)
                        Circle()
                            .fill(palette.ink.opacity(0.6))
                            .frame(width: Self.dotSize, height: Self.dotSize)
                            .scaleEffect(Self.dotScale)
                            .opacity(0.45 + 0.55 * w)
                            .offset(y: -4.5 * w)
                            .transition(.opacity)
                    }
                }
            }
            .frame(height: 17.6)
        }
    }

    private func wave(at elapsed: TimeInterval, index: Int) -> Double {
        let raw = 0.5 + 0.5 * sin(2 * Double.pi / 1.2 * elapsed - Double.pi / 2 - Double(index) * 0.9)
        return reduceMotion ? 0.5 : raw * raw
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

// MARK: - Read Byline Pulse (Duet byline-sent-pulse)

/// 「已读」出现时：强调色保持 0.31s（Duet 0.9s 动画的前 35%）后淡回原色，同时放大 5% 弹一下（0.28s）。
struct ReadBylineText: View {
    let palette: UltronPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    @State private var bumped = false

    var body: some View {
        Text("已读")
            .foregroundStyle(settled ? palette.tertiaryInk : Color(red: 0.09, green: 0.34, blue: 0.67))
            .scaleEffect(bumped && !reduceMotion ? 1.05 : 1)
            .task {
                withAnimation(.easeOut(duration: 0.14)) { bumped = true }
                try? await Task.sleep(for: .seconds(0.14))
                withAnimation(.easeIn(duration: 0.14)) { bumped = false }
                try? await Task.sleep(for: .seconds(0.17))
                withAnimation(.easeOut(duration: 0.59)) { settled = true }
            }
    }
}

// MARK: - Row Grow-In (Duet wait-bubble morph / expand-rows)

/// 用一块遮罩从起始尺寸长到整行：回复从思考胶囊的大小（约 61×36）长成气泡，
/// 自己发的消息从高度 0 展开（宽度不变）。宽度先按 easeOut 快速到位，高度随进度慢展；遮罩锚在气泡所属的一侧，内容稍晚淡入。
struct RowGrowModifier: ViewModifier, Animatable {
    var progress: Double
    var anchor: Alignment
    /// nil 表示起始宽度就是整行宽度（只展开高度）。
    var startWidth: CGFloat?
    var startHeight: CGFloat

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let p = max(0, progress)
        // Duet 实测（846ms 动画）：高度进度 .31/.64/.86 时宽度约 .57/.91/.99，即 1-(1-p)^2.2；内容在高度走到约 60%、宽度已基本到位时才淡入，更早会露出被遮罩裁掉一半的文字。
        let wp = 1 - pow(1 - min(1, p), 2.2)
        content
            .opacity(min(1, max(0, (p - 0.6) / 0.37)))
            .mask(alignment: anchor) {
                GeometryReader { g in
                    let w = (startWidth ?? g.size.width) + (g.size.width - (startWidth ?? g.size.width)) * wp
                    let h = startHeight + (g.size.height - startHeight) * p
                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .frame(width: max(0, w), height: max(0, h))
                        .frame(width: g.size.width, height: g.size.height, alignment: anchor)
                }
            }
    }
}
