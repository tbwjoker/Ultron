import SwiftUI
import Observation
import CryptoKit
#if os(iOS)
import UIKit
import SafariServices
#endif
#if canImport(AVFoundation)
import AVFoundation
#endif

struct Item: Identifiable, Codable {
    var id = UUID()
    var text: String
    var done = false
}

enum SyncFailure: Equatable {
    case authExpired
    case mtlsNotConfigured
    case invalidResponse
    case network(String)
    case approvalUnsupported
}

enum SyncState: Equatable {
    case idle
    case syncing(silent: Bool)
    case serverRunning
    case failed(SyncFailure)

    var isSyncing: Bool {
        if case .syncing = self { return true }
        return false
    }

    var isSilentSyncing: Bool {
        if case .syncing(let silent) = self { return silent }
        return false
    }

    var isForegroundSyncing: Bool {
        if case .syncing(let silent) = self { return !silent }
        return false
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}

private enum DeliveryReceipt: Equatable {
    case sending
    case deliveredThinking
    case read
    case needsVerification
}

private enum ComposerActionState: Equatable {
    case voice
    case empty
    case ready
    case queueReady
    case needsSync
    case sending
}

private enum ToastPlacement: Equatable {
    case top
    case bottom
}

private struct ToastNotice: Identifiable, Equatable {
    let id = UUID()
    let icon: String
    let iconColor: Color
    let text: String
    let actionTitle: String?
    let action: (() -> Void)?
    let showsDismissButton: Bool
    let placement: ToastPlacement

    init(
        icon: String,
        iconColor: Color,
        text: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil,
        showsDismissButton: Bool = false,
        placement: ToastPlacement = .top
    ) {
        self.icon = icon
        self.iconColor = iconColor
        self.text = text
        self.actionTitle = actionTitle
        self.action = action
        self.showsDismissButton = showsDismissButton
        self.placement = placement
    }

    static func == (lhs: ToastNotice, rhs: ToastNotice) -> Bool {
        lhs.id == rhs.id
    }
}

private struct MessageLongPressTarget: Equatable {
    let line: Line
    let config: MessageLongPressConfig
    let existingDoc: UltronDocument?
    let isLatestLine: Bool
    let reactionExcerptSource: String

    static func == (lhs: MessageLongPressTarget, rhs: MessageLongPressTarget) -> Bool {
        lhs.config == rhs.config
    }
}

private struct InAppBrowserItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct PresentedDocumentItem: Identifiable, Equatable {
    let id: UUID
    var openRevisionBar: Bool = false
    var sourceMessageID: String? = nil
    var zoomSourceID: String? = nil
}

private struct PresentedWorkspaceItem: Identifiable, Equatable {
    let id = UUID()
    var zoomSourceID: String? = nil
}

private struct DocumentRevisionContext: Equatable {
    let token: UUID
    let documentID: UUID
    let title: String
    let instruction: String
    let baseFingerprint: String
}

private struct RejectedRevisionPayload: Equatable {
    let token: UUID
    let documentID: UUID
    let instruction: String
}

private enum PendingSheetHandoff {
    case openTaskThread(UUID, zoomSourceID: String?)
    case openChannel(String)
    case openDocument(UltronDocument)
    case dispatchTaskToUltron(UltronTask)
    case createChannel
    case createAndOpenDocument
    case openChannelHome
    case openCapabilitiesBridge
    case openSettingsAccountAndNetwork
}

private struct PresentedTaskThreadItem: Identifiable, Equatable {
    let id: UUID
    var zoomSourceID: String? = nil
}

private struct ScrollBottomMetrics: Equatable {
    let offsetYBucket: Int
    let distanceBucket: Int
    let safeViewportBucket: Int
    let isNearBottom: Bool
    let isFarFromBottom: Bool
    let canScroll: Bool
}

@MainActor
@Observable
private final class TimestampRevealModel {
    var offset: CGFloat = 0
    var isDragging = false
    /// 时间标签是否在场；只在手势开始和收回时变，逐帧只有 offset 在变。
    var isRevealing = false

    // Unified single-pan per-row quote swipe state (mutates only the active hit row)
    var quoteLineID: UUID? = nil
    var quoteOffset: CGFloat = 0
    var quoteDidCrossThreshold = false

    func reset(animated: Bool = false, reduceMotion: Bool = false) {
        isDragging = false
        quoteDidCrossThreshold = false
        if animated {
            UltronMotion.perform(UltronMotion.morph, reduceMotion: reduceMotion) {
                offset = 0
                isRevealing = false
                quoteOffset = 0
                quoteLineID = nil
            }
        } else {
            isRevealing = false
            offset = 0
            quoteOffset = 0
            quoteLineID = nil
        }
    }
}

@MainActor
@Observable
private final class DrawerMotionModel {
    var dragOffset: CGFloat = 0
    var isDragging = false
    @ObservationIgnored var dragAnchorX: CGFloat = 0
    @ObservationIgnored var dragRejected = false

    func reset(animated: Bool = false, reduceMotion: Bool = false) {
        isDragging = false
        dragAnchorX = 0
        dragRejected = false
        if animated {
            UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                dragOffset = 0
            }
        } else {
            dragOffset = 0
        }
    }
}

/// Plain non-observed reference box so high-frequency scroll geometry ticks never invalidate `Home.body`.
@MainActor
private final class ScrollMetricsBox {
    var metrics = ScrollBottomMetrics(
        offsetYBucket: 0,
        distanceBucket: 0,
        safeViewportBucket: 0,
        isNearBottom: true,
        isFarFromBottom: false,
        canScroll: false
    )
    /// 对话内容与滚动视图的高度（pt），0 表示还没量到。用来判断内容是否超过一屏。
    var contentHeight: CGFloat = 0
    var viewportHeight: CGFloat = 0
    var pinnedToBottom = true
    var userDragging = false
    var scrollPhaseActive = false
    var programmaticScrollUntil: Date = .distantPast
    var dockLastOffsetY: CGFloat? = nil
    var dockDeltaAccumulator: CGFloat = 0
    var dockMorphSuppressUntil: Date = .distantPast
    var dockLastHubUpdateAt: Date = .distantPast

    func reset() {
        metrics = ScrollBottomMetrics(
            offsetYBucket: 0,
            distanceBucket: 0,
            safeViewportBucket: 0,
            isNearBottom: true,
            isFarFromBottom: false,
            canScroll: false
        )
        pinnedToBottom = true
        userDragging = false
        scrollPhaseActive = false
        programmaticScrollUntil = .distantPast
        dockLastOffsetY = nil
        dockDeltaAccumulator = 0
        dockLastHubUpdateAt = .distantPast
    }
}

/// Plain non-observed frame map for hit-testing a single list-level horizontal quote-swipe recognizer.
@MainActor
private final class MessageRowFrameRegistry {
    private var frames: [UUID: CGRect] = [:]

    func setFrame(_ rect: CGRect, for id: UUID) {
        frames[id] = rect
    }

    func removeFrame(for id: UUID) {
        frames.removeValue(forKey: id)
    }

    func clear() {
        frames.removeAll(keepingCapacity: true)
    }

    func frame(for id: UUID) -> CGRect? {
        frames[id]
    }

    /// Only a touch that lands on a bubble counts; blank space beside it does not.
    func hitTestLineID(atGlobalPoint point: CGPoint) -> UUID? {
        frames.first { $0.value.contains(point) }?.key
    }
}

/// Plain non-observed wrapper so `VoiceCaptureEngine`'s 30–60Hz `audioLevel`/`elapsedSeconds`
/// updates never invalidate `Home.body`; only leaf meter views observe `engine`.
@MainActor
private final class VoiceEngineBox {
    let engine: VoiceCaptureEngine
    init(inMemory: Bool) {
        self.engine = VoiceCaptureEngine(inMemory: inMemory)
    }
}

/// Cached user-message & assistant-document parsing (zero re-scan on scroll or timestamp drag).
enum UltronMessageMemo {
    struct ParsedRevisionRequest: Equatable, Sendable {
        let title: String
        let fromVersion: Int
        let instruction: String
    }

    struct ParsedTaskDispatch: Equatable, Sendable {
        let title: String
    }

    struct ParsedUserPayload {
        let parsed: StructuredUserMessage
        let quote: String?
        let displayBody: String
        let revisionRequest: ParsedRevisionRequest?
        let taskDispatch: ParsedTaskDispatch?
    }

    struct ParsedAssistantPayload: Equatable, Sendable {
        let displayText: String
        let split: DocumentStreamSplitter.SplitResult
        let heuristicCandidate: DocumentStreamSplitter.ExtractedDocDraft?
        let actions: [AssistantAction]
    }

    private final class PayloadBox {
        let value: ParsedUserPayload
        init(_ value: ParsedUserPayload) { self.value = value }
    }

    private final class AssistantPayloadBox {
        let value: ParsedAssistantPayload
        init(_ value: ParsedAssistantPayload) { self.value = value }
    }

    private final class StreamingSlot: @unchecked Sendable {
        private let lock = NSLock()
        private var lineID: UUID?
        private var text: String?
        private var payload: ParsedAssistantPayload?

        func get(lineID: UUID, text: String) -> ParsedAssistantPayload? {
            lock.lock()
            defer { lock.unlock() }
            guard self.lineID == lineID, self.text == text else { return nil }
            return payload
        }

        func set(lineID: UUID, text: String, payload: ParsedAssistantPayload) {
            lock.lock()
            self.lineID = lineID
            self.text = text
            self.payload = payload
            lock.unlock()
        }
    }

    private static let cache: NSCache<NSString, PayloadBox> = {
        let c = NSCache<NSString, PayloadBox>()
        c.countLimit = 512
        c.totalCostLimit = 2 << 20
        return c
    }()

    private static let assistantCache: NSCache<NSString, AssistantPayloadBox> = {
        let c = NSCache<NSString, AssistantPayloadBox>()
        c.countLimit = 512
        c.totalCostLimit = 2 << 20
        return c
    }()

    private static let stableIDCache: NSCache<NSString, NSString> = {
        let c = NSCache<NSString, NSString>()
        c.countLimit = 1024
        return c
    }()

    private static let streamingSlot = StreamingSlot()

    static func userPayload(
        for rawText: String,
        splitQuote: (String) -> (quote: String?, body: String)
    ) -> ParsedUserPayload {
        let key = rawText as NSString
        if let hit = cache.object(forKey: key) {
            return hit.value
        }

        let parsed = StructuredUserMessage.parse(rawText)
        let revisionRequest = parseRevisionRequest(from: parsed.displayText)
            ?? parseRevisionRequest(from: rawText)
        if let req = revisionRequest {
            let cleanSummary = "请求修订文档 · \(req.title)：\(req.instruction)"
            let folded = StructuredUserMessage(
                kind: .plain,
                displayText: cleanSummary,
                attachments: [],
                summaryLabel: nil,
                previewTitle: cleanSummary
            )
            let payload = ParsedUserPayload(
                parsed: folded,
                quote: nil,
                displayBody: cleanSummary,
                revisionRequest: req,
                taskDispatch: nil
            )
            cache.setObject(PayloadBox(payload), forKey: key, cost: rawText.utf8.count)
            return payload
        }

        let split = splitQuote(parsed.displayText)
        let rawDisplayBody = split.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayBody = rawDisplayBody.isEmpty
            ? (parsed.attachments.first?.title ?? parsed.previewTitle)
            : rawDisplayBody
        let taskDispatch: ParsedTaskDispatch? = {
            if let tagged = parsed.taskTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
               !tagged.isEmpty {
                return ParsedTaskDispatch(title: tagged)
            }
            return parseTaskDispatch(from: displayBody)
        }()
        let payload = ParsedUserPayload(
            parsed: parsed,
            quote: split.quote,
            displayBody: displayBody,
            revisionRequest: nil,
            taskDispatch: taskDispatch
        )
        cache.setObject(PayloadBox(payload), forKey: key, cost: rawText.utf8.count)
        return payload
    }

    static func assistantPayload(
        for lineID: UUID,
        text: String,
        isStreaming: Bool
    ) -> ParsedAssistantPayload {
        if isStreaming {
            if let hit = streamingSlot.get(lineID: lineID, text: text) {
                return hit
            }
            let extracted = AssistantActions.extract(text)
            let display = extracted.display
            let split: DocumentStreamSplitter.SplitResult
            if display.utf8.contains(0x3C) {
                split = DocumentStreamSplitter.split(display, isStreaming: true)
            } else {
                split = DocumentStreamSplitter.SplitResult(
                    prose: display,
                    completedDocs: [],
                    streamingDoc: nil,
                    hasAnyDocumentMarkup: false
                )
            }
            let payload = ParsedAssistantPayload(
                displayText: display,
                split: split,
                heuristicCandidate: nil,
                actions: extracted.actions
            )
            streamingSlot.set(lineID: lineID, text: text, payload: payload)
            return payload
        }

        let key = "\(lineID.uuidString):\(text)" as NSString
        if let hit = assistantCache.object(forKey: key) {
            return hit.value
        }
        let extracted = AssistantActions.extract(text)
        let display = extracted.display
        let split = DocumentStreamSplitter.split(display, isStreaming: false)
        let candidate: DocumentStreamSplitter.ExtractedDocDraft? = split.hasAnyDocumentMarkup
            ? nil
            : DocumentStreamSplitter.detectHeuristicCandidate(in: display)
        let payload = ParsedAssistantPayload(
            displayText: display,
            split: split,
            heuristicCandidate: candidate,
            actions: extracted.actions
        )
        assistantCache.setObject(AssistantPayloadBox(payload), forKey: key, cost: text.utf8.count)
        return payload
    }

    /// Deterministic message identity across session restores, snapshot cache reloads, and cross-device sync.
    static func stableMessageID(sessionID: String?, text: String) -> String {
        let trimmedSession = sessionID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let scope = trimmedSession.isEmpty ? "unbound" : trimmedSession
        let cacheKey = "\(scope)\u{0}\(text)" as NSString
        if let hit = stableIDCache.object(forKey: cacheKey) {
            return hit as String
        }
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data("\(scope)\u{0}\(normalized)".utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        let result = "msg-\(hex)"
        stableIDCache.setObject(result as NSString, forKey: cacheKey)
        return result
    }

    struct HistoryIngestionInput: Sendable {
        let id: UUID
        let mine: Bool
        let text: String
    }

    struct HistoryIngestionItem: Sendable {
        let lineID: UUID
        let stableID: String
        let revisionRequestTitle: String?
        let completedDocs: [DocumentStreamSplitter.ExtractedDocDraft]
    }

    static func extractHistoryDocuments(
        lines: [HistoryIngestionInput],
        sessionID: String?
    ) -> [HistoryIngestionItem] {
        var results: [HistoryIngestionItem] = []
        for (idx, line) in lines.enumerated() where !line.mine {
            guard line.text.utf8.contains(0x3C) else { continue }
            let split = DocumentStreamSplitter.split(line.text, isStreaming: false)
            guard !split.completedDocs.isEmpty else { continue }

            var revisionTitle: String? = nil
            if idx > 0 && lines[idx - 1].mine {
                if let revReq = parseRevisionRequest(from: lines[idx - 1].text) {
                    revisionTitle = revReq.title
                }
            }
            let stableID = stableMessageID(sessionID: sessionID, text: line.text)
            results.append(
                HistoryIngestionItem(
                    lineID: line.id,
                    stableID: stableID,
                    revisionRequestTitle: revisionTitle,
                    completedDocs: split.completedDocs
                )
            )
        }
        return results
    }

    static func parseRevisionRequest(from raw: String) -> ParsedRevisionRequest? {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let leadPrefix = "请根据下面的修订指令更新文档「"
        guard normalized.hasPrefix(leadPrefix) else { return nil }
        let afterPrefix = normalized.dropFirst(leadPrefix.count)
        guard let closeTitle = afterPrefix.firstIndex(of: "」") else { return nil }
        let title = String(afterPrefix[..<closeTitle]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        var fromVersion = 1
        let afterTitle = afterPrefix[afterPrefix.index(after: closeTitle)...]
        if let verRange = afterTitle.range(of: "当前 v") {
            let digits = afterTitle[verRange.upperBound...].prefix { $0.isASCII && $0.isNumber }
            if let parsedVer = Int(digits), parsedVer >= 1 {
                fromVersion = parsedVer
            }
        }

        let instruction: String
        if let instHeader = normalized.range(of: "修订指令：") {
            let afterInst = normalized[instHeader.upperBound...]
            let endIdx = afterInst.range(of: "\n\n当前文档正文：")?.lowerBound
                ?? afterInst.range(of: "\n当前文档正文：")?.lowerBound
                ?? afterInst.endIndex
            let extracted = String(afterInst[..<endIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            instruction = extracted.isEmpty ? "请优化并完善这份文档" : extracted
        } else {
            instruction = "请优化并完善这份文档"
        }

        return ParsedRevisionRequest(title: title, fromVersion: fromVersion, instruction: instruction)
    }

    private static func parseTaskDispatch(from text: String) -> ParsedTaskDispatch? {
        let prefix = "帮我一起推进这项任务：「"
        guard text.hasPrefix(prefix) else { return nil }
        let rest = text.dropFirst(prefix.count)
        guard let close = rest.firstIndex(of: "」") else { return nil }
        let title = String(rest[..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return ParsedTaskDispatch(title: title)
    }
}

private enum MainTab: String, CaseIterable, Identifiable, Hashable {
    case chat
    case today
    case memory

    var id: String { rawValue }

    var pageIndex: Int {
        switch self {
        case .chat: return 0
        case .today: return 1
        case .memory: return 2
        }
    }

    var title: String {
        switch self {
        case .chat: return "对话"
        case .today: return "任务"
        case .memory: return "文档与记忆"
        }
    }

    var headerTitle: String {
        switch self {
        case .chat: return "对话"
        case .today: return "任务"
        case .memory: return "文档与记忆"
        }
    }

    var icon: String {
        switch self {
        case .chat: return "message"
        case .today: return "checklist"
        case .memory: return "square.and.pencil"
        }
    }

    var activeIcon: String {
        switch self {
        case .chat: return "message.fill"
        case .today: return "checklist"
        case .memory: return "square.and.pencil"
        }
    }
}

private enum VoiceCaptureTarget: Equatable {
    case chat
    case task
}

private struct PendingChannel: Equatable {
    var name: String
    var icon: String
    var tint: ChannelTint
    var note: String
    var isPrimary: Bool
    var defaultTone: CommunicationTone? = nil
    var channelRules: [String] = []
}

private enum ChannelEditorTarget: Identifiable {
    case create
    case editPending(PendingChannel)
    case editSession(conversation: Conversation, existing: ChannelProfile?)

    var id: String {
        switch self {
        case .create:
            return "create"
        case .editPending(let pending):
            return "pending-\(pending.name)-\(pending.icon)"
        case .editSession(let conversation, let existing):
            return "session-\(conversation.id)-\(existing?.updatedAt.timeIntervalSince1970 ?? 0)"
        }
    }
}

private enum CapabilitiesSheetTarget: String, Identifiable {
    case bridge
    case memory

    var id: String { rawValue }
}

private enum ContextChipPreviewTarget: String, Identifiable {
    case schedule
    case memory

    var id: String { rawValue }
}

enum UltronDeepLink: Equatable, Sendable {
    case inbox

    init?(url: URL) {
        guard url.scheme?.lowercased() == "ultron",
              url.host?.lowercased() == "inbox",
              url.path.isEmpty || url.path == "/" else {
            return nil
        }
        self = .inbox
    }
}

@main struct UltronApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(PushAppDelegate.self) private var pushDelegate
    #endif
    @AppStorage(UltronSettingsKeys.appearance) private var appearanceMode = "system"
    @State private var pendingDeepLink: UltronDeepLink?

    init() {
        #if os(iOS)
        SafeAreaRepair.install()
        #endif
        RoutineNotificationDelegate.install()
    }

    private var preferredColorSchemeOverride: ColorScheme? {
        #if DEBUG
        if PreviewScene.current != nil {
            return nil
        }
        #endif
        switch appearanceMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            Home(pendingDeepLink: $pendingDeepLink)
                .preferredColorScheme(preferredColorSchemeOverride)
                .frame(minWidth: 320, minHeight: 460)
                .onOpenURL { url in
                    if let link = UltronDeepLink(url: url) {
                        pendingDeepLink = link
                    }
                }
        }
        #if os(macOS)
        .defaultSize(width: 560, height: 820)
        .commands { CommandGroup(replacing: .newItem) {} }
        #endif
    }
}

@MainActor struct Home: View {
    @Environment(\.colorScheme) private var theme
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @AppStorage(UltronSettingsKeys.speakReplies) private var speakReplies = false
    @AppStorage(UltronSettingsKeys.linksMode) private var linksMode = "inApp"

    @Namespace private var headerGlassNS
    @Namespace private var dockGlassNS
    @Namespace private var dockSegmentNS
    @Namespace private var documentZoomNS
    @Namespace private var taskThreadDocZoomNS
    @Namespace private var chromeZoomNS

    // Primary tab & scroll-morphing bottom Liquid Glass Dock state
    @State private var selectedTab: MainTab
    @State private var activeTabTransitionPages: Set<MainTab> = []
    @State private var tabTransitionCleanupTask: Task<Void, Never>?
    @State private var dockCollapsedByScroll: Bool
    @State private var memoryAddTrigger = 0

    // Conversation state
    @State private var draft = ""
    @State private var draftsBySession: [String: String] = [:]
    @State private var lines: [Line] = []
    @State private var currentTitle: String?
    @State private var currentSessionDate: Date?
    @State private var switchingToSessionID: String?
    @State private var pendingRestoreSessionID: String?
    @State private var syncTaskSessionID: String?
    @State private var confirmedEmpty = false
    @State private var isSending = false
    @State private var syncState: SyncState = .idle
    @State private var needsSync = false
    @State private var pendingSync = false
    @State private var silentRetryPending = false
    @State private var silentRetrySessionID: String?
    @State private var lastFailedNewChatDraft: String?
    @State private var pendingChoice: String?
    @State private var poll: Task<Void, Never>?
    @State private var syncTask: Task<Void, Never>?
    @State private var syncGeneration = 0
    @State private var probing = false

    #if DEBUG
    @State private var previewSessionID: String?
    @State private var previewMTLSConfiguration: MTLSConfiguration?
    @State private var previewMTLSIdentity: MTLSIdentitySummary?
    @State private var previewExpandPulseDetail = false
    @State private var previewMemoryDisplayMode: MemoryDisplayMode = .chronicle
    #endif

    // Channel metadata & staging state (real Hermes session ID -> lightweight cloud-synced appearance)
    @StateObject private var channels: ChannelStore
    @State private var pendingChannel: PendingChannel?
    @State private var isComposingInUnboundPrimaryChannel = false
    @State private var channelEditorTarget: ChannelEditorTarget?
    @State private var channelEditorInitialExpanded = false
    @State private var channelEditorInitialFocusInstructions = false
    @State private var channelInstructionsTarget: ChannelActionTarget?
    @State private var channelCustomizeTarget: ChannelActionTarget?

    // Cloud sync, read-only context bridge, personal memory, tasks, life rhythm, isolated voice engine, speech & 0ms snapshot cache
    @StateObject private var cloudSync: CloudSyncEngine
    @StateObject private var contextBridge: LocalContextBridge
    @StateObject private var memoryStore: MemoryStore
    @StateObject private var taskStore: TaskStore
    @StateObject private var documentStore: DocumentStore
    @StateObject private var lifeRhythm: LifeRhythmStore
    @StateObject private var routineStore: RoutineStore
    @StateObject private var reminderActionStates: AssistantActionStateStore
    @StateObject private var reactionStore: MessageReactionStore
    @State private var executingReminderActionKey: String? = nil
    @State private var sendFlightLineID: UUID?
    @State private var routineTask: Task<Void, Never>?
    @State private var voiceEngineBox: VoiceEngineBox
    @State private var voiceCaptureState: VoiceCaptureEngine.CaptureState = .idle
    @StateObject private var snapshotCache: SnapshotCache
    @StateObject private var replySpeaker = ReplySpeechSpeaker()
    @State private var attachLocalSchedule = false
    @State private var attachPersonalMemory = false
    @State private var sessionToneOverride: CommunicationTone? = nil
    @State private var taskDraft = ""
    @State private var taskSubmitFoundEmptyDraft = false
    @State private var capabilitiesSheet: CapabilitiesSheetTarget?
    @State private var capabilitiesShortcutsInitialExpanded = false
    @State private var contextPreviewTarget: ContextChipPreviewTarget?
    @State private var isEveningUnloadMode = false
    @State private var voiceDraftPrefix = ""
    @State private var taskVoiceDraftPrefix = ""
    @State private var voiceCaptureTarget: VoiceCaptureTarget = .chat
    @State private var isHoldToTalkActive = false
    @State private var holdToTalkCancelTriggered = false
    @State private var holdDidEngage = false
    @State private var holdPressTask: Task<Void, Never>?
    @State private var draftUsedVoiceCapture = false
    @State private var pendingMemoryCandidate: MemoryCandidate?
    @State private var pendingMemoryCandidateSourceSnippet: String?

    // Truthful protocol-backed delivery/read micro-status, activity lineage, context disclosure, quote reply & PromptQueue
    @State private var pendingUserLineID: UUID?
    @State private var acknowledgedUserLineID: UUID?
    @State private var expandedLineageLineIDs: Set<UUID> = []
    @State private var expandedContextLineIDs: Set<UUID> = []
    @State private var activeApprovalNotice: ApprovalNotice?
    @State private var pendingServerRequests: [ServerRequest] = []
    @State private var isSubmittingServerRequestID: String?
    @State private var snoozedServerRequestIDs: Set<String> = []
    @State private var clarifyDrafts: [String: ClarifyDraftState] = [:]
    @State private var clarifyReviews: [String: ClarifyAnswerSummary] = [:]
    @State private var submittedClarifySummaries: [ClarifyAnswerSummary] = []
    @State private var clarifySummaryAnchors: [String: UUID] = [:]
    @State private var recentlySnoozedClarifyID: String? = nil
    @State private var clarifySnoozeUndoTask: Task<Void, Never>?
    @State private var pendingArchiveConversation: Conversation?
    @State private var archivingConversationID: String?
    @State private var activeTurnTask: Task<Void, Never>?
    @State private var activeTurnGeneration = 0
    /// 引用类型：每个增量写进来不会让根视图重算。
    @State private var streamTail = StreamTailBox()
    @State private var activeReplyQuote: ReplyQuoteContext?
    @State private var longPressTarget: MessageLongPressTarget?
    @State private var selectableTextItem: SelectableTextItem?
    @State private var queuedPrompts: [String] = []
    @State private var queueDrainTask: Task<Void, Never>?
    @State private var timestampReveal = TimestampRevealModel()
    /// 已读旁的小点飞到思考胶囊后，记下是哪条消息。
    @State private var thinkingHandedOffLineID: UUID?
    @Namespace private var thinkingDotNS
    @State private var rowFrameRegistry = MessageRowFrameRegistry()
    @State private var cachedFollowUpLineID: UUID?
    @State private var cachedFollowUpChips: [FollowUpChip] = []
    @State private var newReplyDividerBeforeLineID: UUID?
    @State private var pendingNewReplyDividerForSessionID: String?
    @State private var lastSeenSessionUpdatedAt: [String: Date] = [:]
    @State private var lastSeenSessionCount: [String: Int] = [:]

    // Connection & auth state
    @State private var gateway = Gateway()
    @StateObject private var paths = PathObserver()
    @State private var live = false
    @State private var directLatencyMs: Int?
    @State private var transportConfigRevision = 0
    @State private var authBusy = false
    @State private var authStatus = ""
    @State private var deltas: Int?

    // History drawer & archive state
    @State private var showHistory = false
    @State private var drawerMotion = DrawerMotionModel()
    @State private var history: [Conversation] = []
    @State private var trashHistory: [Conversation] = []
    @State private var historyLoading = false
    @State private var historyIsSilent = false
    @State private var historyTask: Task<Void, Never>?
    @State private var cleanupHistoryTask: Task<Void, Never>?
    @State private var historyTaskGeneration = 0
    @State private var trashLoading = false
    @State private var hasLoadedTrash = false
    @State private var pendingTrashReload = false
    @State private var historyError = ""
    @State private var trashError = ""

    // Sheets, alerts & lightweight UX feedback
    @State private var settings = false
    @State private var settingsInitialDestination: SettingsView.InitialDestination = .root
    @State private var presentedDocument: PresentedDocumentItem?
    @State private var revisingDocumentID: UUID?
    @State private var revisingStatusText: String?
    @State private var activeRevisionToken: UUID?
    @State private var rejectedRevision: RejectedRevisionPayload?
    @State private var isShowingChannelHome = false
    @State private var presentedWorkspace: PresentedWorkspaceItem? = nil
    @State private var presentedTaskThread: PresentedTaskThreadItem?
    @State private var presentedTaskThreadDocument: PresentedDocumentItem?
    @State private var activeDispatchedTaskID: UUID? = nil
    @State private var activeDispatchedTaskSessionID: String? = nil
    @State private var activeDispatchedTurnGeneration: Int? = nil
    @State private var taskPreResolveStatus: [UUID: UltronTaskStatus] = [:]
    @State private var pendingSheetHandoff: PendingSheetHandoff?
    @State private var revisionDocIDByLineID: [UUID: UUID] = [:]
    @State private var taskThreadIDByLineID: [UUID: UUID] = [:]
    @State private var dismissedCandidateLineIDs: Set<UUID> = []
    @State private var inAppBrowserItem: InAppBrowserItem?
    @State private var toastNotice: ToastNotice?
    @State private var toastTask: Task<Void, Never>?

    // Scroll & physical micro-motion state (high-frequency metrics live in non-observed `scrollBox`)
    @State private var scrollBox = ScrollMetricsBox()
    @State private var showScrollToBottom = false
    @State private var hasUnreadBelowBottom = false
    @State private var unreadBelowBottomCount = 0
    @State private var scrollToBottomTrigger = 0
    @State private var scrollDebounceTask: Task<Void, Never>?
    @State private var homeRevealed = false
    @State private var sendPopScale: CGFloat = 1.0
    @State private var hasAppeared = false
    @Binding private var pendingDeepLink: UltronDeepLink?
    @State private var pendingDeepLinkNeedsRoutineRefresh = false

    // Subordinate local-only prototype memory (explicitly separated from Hermes)
    @State private var tasks: [Item] = []
    @State private var notes: [Item] = []

    @FocusState private var typing: Bool
    @FocusState private var typingTask: Bool

    private var voiceEngine: VoiceCaptureEngine { voiceEngineBox.engine }

    init(pendingDeepLink: Binding<UltronDeepLink?> = .constant(nil)) {
        _pendingDeepLink = pendingDeepLink
        #if DEBUG
        let scene = PreviewScene.current
        let inMemory = scene != nil
        let initialTab: MainTab = {
            switch scene {
            case .v11TodayHealth, .v12TodayPanoramic, .v12TodayNoWatch, .v15DuetTasks, .v15CalmEmpty, .v200DuetTasks, .v210TasksBranchDoc, .v220DuetTasks, .routines:
                return .today
            case .v11MemoryTab, .v15DotChronicle, .v200CloudMemory, .v220DuetNotes:
                return .memory
            default:
                return .chat
            }
        }()
        _selectedTab = State(initialValue: initialTab)
        _dockCollapsedByScroll = State(initialValue: scene == .v11ChatScrolled || scene == .v13GlassMorph)
        _showHistory = State(initialValue: scene == .history || scene == .v200DuetDrawer)
        _isShowingChannelHome = State(initialValue: scene == .v210ChannelHub)
        _homeRevealed = State(initialValue: inMemory)
        #else
        let inMemory = false
        _selectedTab = State(initialValue: .chat)
        _dockCollapsedByScroll = State(initialValue: false)
        #endif
        _channels = StateObject(wrappedValue: ChannelStore(inMemory: inMemory))
        _cloudSync = StateObject(wrappedValue: CloudSyncEngine(inMemory: inMemory))
        _contextBridge = StateObject(wrappedValue: LocalContextBridge(inMemory: inMemory))
        _memoryStore = StateObject(wrappedValue: MemoryStore(inMemory: inMemory))
        _taskStore = StateObject(wrappedValue: TaskStore(inMemory: inMemory))
        _documentStore = StateObject(wrappedValue: DocumentStore(inMemory: inMemory))
        _lifeRhythm = StateObject(wrappedValue: LifeRhythmStore(inMemory: inMemory))
        _routineStore = StateObject(wrappedValue: RoutineStore(inMemory: inMemory))
        _reminderActionStates = StateObject(wrappedValue: AssistantActionStateStore(inMemory: inMemory))
        _reactionStore = StateObject(wrappedValue: MessageReactionStore(inMemory: inMemory))
        _voiceEngineBox = State(initialValue: VoiceEngineBox(inMemory: inMemory))
        _snapshotCache = StateObject(wrappedValue: SnapshotCache(inMemory: inMemory))
    }

    private static let deletedDocMessageIDsKey = "app.zhaoxi.ultron.documents.deletedMessageIDs.v1"

    private var palette: UltronPalette { UltronPalette(scheme: theme) }
    private var configured: Bool {
        let _ = transportConfigRevision
        #if DEBUG
        if isPreviewMode { return true }
        #endif
        return MTLSConfigStore.normalizedEndpoint(MTLSConfigStore.load().endpoint) != nil
            || Site.current.isConfigured
    }
    private var requiresClientCertInConfig: Bool {
        let _ = transportConfigRevision
        #if DEBUG
        if isPreviewMode {
            return previewMTLSConfiguration?.requireClientCertificate ?? true
        }
        #endif
        return MTLSConfigStore.load().requireClientCertificate
    }
    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    #if DEBUG
    private var isPreviewMode: Bool { PreviewScene.current != nil }
    #else
    private var isPreviewMode: Bool { false }
    #endif

    private var activeSessionID: String? {
        #if DEBUG
        if isPreviewMode { return previewSessionID }
        #endif
        return pendingRestoreSessionID ?? switchingToSessionID ?? gateway.selected
    }

    private var activeChannelProfile: ChannelProfile? {
        guard let sid = activeSessionID else { return nil }
        return channels.profile(for: sid)
    }

    private var activeChannelTint: ChannelTint {
        if let profile = activeChannelProfile {
            return profile.tint
        }
        if let pending = pendingChannel {
            return pending.tint
        }
        return .vermilion
    }

    private var activeUserBubbleBackground: Color {
        activeCustomChannelAppearance == nil
            ? palette.userBubble
            : activeChannelTint.userBubbleBackground(for: theme)
    }

    private var activeCustomChannelAppearance: (name: String, icon: String, tint: ChannelTint)? {
        if let profile = activeChannelProfile {
            guard !profile.isPrimary else { return nil }
            let resolvedName = profile.trimmedName.isEmpty ? activeTitleText : profile.trimmedName
            return (resolvedName, profile.icon, profile.tint)
        }
        if let pending = pendingChannel, !pending.isPrimary {
            return (pending.name, pending.icon, pending.tint)
        }
        return nil
    }

    private var hasOtherUnreadChannels: Bool {
        channels.unreadChannelIDs.contains { $0 != activeSessionID }
    }

    private var shouldRestrictDrawerToLeftEdge: Bool {
        selectedTab == .today || (selectedTab == .chat && !lines.isEmpty)
    }

    private var shouldSkipDrawerRowEntrance: Bool {
        #if DEBUG
        return PreviewScene.current == .history || PreviewScene.current == .v200DuetDrawer
        #else
        return false
        #endif
    }

    private var cloudSyncDrawerSummary: String {
        if case .synced = cloudSync.status, cloudSync.hasPendingChanges {
            return "等待同步"
        }
        return cloudSync.statusSummary
    }

    private var resolvedPreviewMTLSConfiguration: MTLSConfiguration? {
        #if DEBUG
        return previewMTLSConfiguration
        #else
        return nil
        #endif
    }

    private var resolvedPreviewMTLSIdentity: MTLSIdentitySummary? {
        #if DEBUG
        return previewMTLSIdentity
        #else
        return nil
        #endif
    }

    private var resolvedPreviewExpandPulseDetail: Bool {
        #if DEBUG
        return previewExpandPulseDetail
        #else
        return false
        #endif
    }

    private var resolvedMemoryDisplayMode: MemoryDisplayMode {
        #if DEBUG
        return previewMemoryDisplayMode
        #else
        return .chronicle
        #endif
    }

    private var activeChannelDisplayName: String? {
        if let profile = activeChannelProfile, !profile.trimmedName.isEmpty {
            return profile.trimmedName
        }
        if let pending = pendingChannel {
            let cleaned = pending.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return cleaned }
        }
        if let title = currentTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        return nil
    }

    private var overdueRemindersCount: Int {
        guard contextBridge.remindersAccess == .authorized,
              let snapshot = contextBridge.snapshot else { return 0 }
        if let load = snapshot.scheduleLoad {
            return load.overdueReminderCount
        }
        let startOfToday = Calendar.current.startOfDay(for: Date())
        return snapshot.pendingReminders.filter { reminder in
            guard let due = reminder.dueDate else { return false }
            return due < startOfToday
        }.count
    }

    private func hasSemanticDot(for tab: MainTab) -> Bool {
        switch tab {
        case .chat:
            return channels.hasAnyUnread || !queuedPrompts.isEmpty
        case .today:
            return selectedTab != .today && (taskStore.hasPendingBadge || overdueRemindersCount > 0 || routineStore.hasUnreadInbox)
        case .memory:
            return pendingMemoryCandidate != nil
        }
    }

    private var displayedToneOverride: CommunicationTone? {
        guard let override = sessionToneOverride else { return nil }
        let baseline = activeChannelProfile?.defaultTone ?? pendingChannel?.defaultTone ?? memoryStore.defaultTone
        return override == baseline ? nil : override
    }

    private var effectiveToneForMenu: CommunicationTone {
        sessionToneOverride ?? activeChannelProfile?.defaultTone ?? pendingChannel?.defaultTone ?? memoryStore.defaultTone
    }

    private var trimmedTaskDraft: String {
        taskDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isChatVoiceActive: Bool {
        isVoiceActive && voiceCaptureTarget == .chat
    }

    private var isTaskVoiceActive: Bool {
        isVoiceActive && voiceCaptureTarget == .task
    }

    private var isEveningHour: Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= 18 || hour < 5
    }

    private var currentDraftKey: String {
        if let sid = activeSessionID {
            return "session:\(sid)"
        }
        if let pending = pendingChannel {
            return "pending:\(pending.name):\(pending.icon)"
        }
        return "home:new"
    }

    private var resolvedConversationDate: Date? {
        if let sid = activeSessionID,
           let matchDate = history.first(where: { $0.id == sid })?.date {
            return matchDate
        }
        return currentSessionDate
    }

    private var conversationDateLabel: String? {
        guard let date = resolvedConversationDate else { return nil }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "今天" }
        if cal.isDateInYesterday(date) { return "昨天" }
        if cal.isDate(date, equalTo: Date(), toGranularity: .year) {
            let md = date.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN")))
            let wd = date.formatted(.dateTime.weekday().locale(Locale(identifier: "zh_CN")))
            return "\(md) · \(wd)"
        }
        return date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN")))
    }

    private var isReplyFocusActive: Bool {
        #if os(iOS)
        // 有待处理的审批时退回引用条，避免聚焦层盖住审批卡片
        return selectedTab == .chat && activeReplyQuote != nil
            && pendingServerRequests.isEmpty && activeApprovalNotice == nil
        #else
        return false
        #endif
    }

    /// 收起的追问让位给后面的请求，否则审批会被它挡住。
    private var frontServerRequest: ServerRequest? {
        pendingServerRequests.first { !snoozedServerRequestIDs.contains($0.id) } ?? pendingServerRequests.first
    }

    private var activeSnoozedClarifyRequest: ClarifyRequest? {
        guard !isReplyFocusActive,
              let request = frontServerRequest,
              case .clarify(let clarify) = request,
              snoozedServerRequestIDs.contains(clarify.id) else {
            return nil
        }
        return clarify
    }

    private var hasVisibleSnoozedClarifyBar: Bool {
        activeSnoozedClarifyRequest != nil
    }

    private var hasVisibleServerRequestCard: Bool {
        guard !isReplyFocusActive, let request = frontServerRequest else {
            return false
        }
        if case .clarify(let clarify) = request,
           (snoozedServerRequestIDs.contains(clarify.id) || clarify.questions.count > 1) {
            return false
        }
        return true
    }

    private var inlineClarifyRequest: ClarifyRequest? {
        guard let request = frontServerRequest,
              case .clarify(let clarify) = request,
              clarify.questions.count > 1,
              !snoozedServerRequestIDs.contains(clarify.id) else { return nil }
        return clarify
    }

    private var activeClarifyReview: ClarifyAnswerSummary? {
        guard let request = inlineClarifyRequest,
              let review = clarifyReviews[request.id],
              review.request == request else { return nil }
        return review
    }

    private func resolvedTaskSessionID(for task: UltronTask) -> String? {
        if let cid = task.channelID?.trimmingCharacters(in: .whitespacesAndNewlines), !cid.isEmpty {
            return cid
        }
        return channels.primaryProfile()?.id ?? activeSessionID
    }

    private func clearActiveDispatchedTask(matchingGeneration generation: Int? = nil) {
        if let generation, activeDispatchedTurnGeneration != generation {
            return
        }
        activeDispatchedTaskID = nil
        activeDispatchedTaskSessionID = nil
        activeDispatchedTurnGeneration = nil
    }

    private var activeExecutionTaskIDs: Set<UUID> {
        var ids = Set<UUID>()
        if isSending,
           let dispatchedID = activeDispatchedTaskID,
           (activeDispatchedTaskSessionID == nil || activeSessionID == activeDispatchedTaskSessionID),
           let task = taskStore.tasks.first(where: { $0.id == dispatchedID }),
           task.status != .resolved {
            ids.insert(dispatchedID)
        }
        if let revDocID = revisingDocumentID,
           (isSending || syncState.isSyncing || isPreviewMode),
           let linkedTaskID = documentStore.document(id: revDocID)?.linkedTaskID,
           let task = taskStore.tasks.first(where: { $0.id == linkedTaskID }),
           task.status != .resolved {
            ids.insert(linkedTaskID)
        }
        return ids
    }

    private var runningTaskIDs: Set<UUID> {
        guard pendingServerRequests.isEmpty else { return [] }
        return activeExecutionTaskIDs
    }

    private var pendingInputTaskIDs: Set<UUID> {
        guard !pendingServerRequests.isEmpty else { return [] }
        let executionIDs = activeExecutionTaskIDs
        if !executionIDs.isEmpty {
            return executionIDs
        }
        if let attributedID = latestAttributedTaskIDInActiveSession() {
            return [attributedID]
        }
        return []
    }

    private func latestAttributedTaskIDInActiveSession() -> UUID? {
        guard let lastUserLine = lines.last(where: { $0.mine }) else { return nil }
        if let mappedID = taskThreadIDByLineID[lastUserLine.id],
           let task = taskStore.tasks.first(where: { $0.id == mappedID }),
           task.status != .resolved {
            let expected = resolvedTaskSessionID(for: task)
            if expected == nil || activeSessionID == nil || expected == activeSessionID {
                return mappedID
            }
        }
        if let title = TaskThreadSlicer.parseTaskAttributionTitle(from: lastUserLine.text) {
            let key = TaskThreadSlicer.normalizeTaskTitleKey(title)
            guard !key.isEmpty else { return nil }
            if let matched = taskStore.tasks.first(where: { task in
                guard task.status != .resolved else { return false }
                guard TaskThreadSlicer.normalizeTaskTitleKey(task.trimmedTitle) == key else { return false }
                let expected = resolvedTaskSessionID(for: task)
                return expected == nil || activeSessionID == nil || expected == activeSessionID
            }) {
                return matched.id
            }
        }
        return nil
    }

    private var conversationScrollToBottomPadding: CGFloat {
        let base = showsExpandedDockRow
            ? ClarifyCardMetrics.scrollToBottomExpandedDockPadding
            : ClarifyCardMetrics.scrollToBottomBasePadding
        if hasVisibleSnoozedClarifyBar {
            return base + ClarifyCardMetrics.snoozedBarMinHeight + ClarifyCardMetrics.composerGap + 8
        }
        return base
    }

    private var composerPlaceholder: String {
        if isReplyFocusActive { return "回复此消息" }
        if activeChannelProfile?.isPrimary == true || (activeChannelProfile == nil && pendingChannel == nil) {
            return "给 Ultron 发消息"
        }
        return "消息"
    }

    private var hasActiveConversation: Bool {
        !lines.isEmpty || activeSessionID != nil || pendingChannel != nil || isSending || confirmedEmpty || syncState.isSyncing || {
            if case .failed = syncState { return true }
            return false
        }()
    }

    private var gatewayBusy: Bool {
        isSending || syncState.isSyncing || historyLoading || trashLoading || authBusy || probing || routineStore.isPending
    }

    private var isVoiceActive: Bool {
        voiceCaptureState == .listening || voiceCaptureState == .requesting
    }

    private var requiresExplicitSyncBeforeSend: Bool {
        live && needsSync && !isPreviewMode && (syncState == .serverRunning || syncState.isFailed)
    }

    private var canSendNow: Bool {
        !trimmed.isEmpty && !isSending && !probing && !syncState.isForegroundSyncing && !requiresExplicitSyncBeforeSend && pendingServerRequests.isEmpty && !routineStore.isPending
    }

    private var composerActionState: ComposerActionState {
        if let review = activeClarifyReview {
            return isSubmittingServerRequestID == nil && pendingServerRequests.contains(where: { $0.id == review.id })
                ? .ready : .empty
        }
        if isSending {
            return trimmed.isEmpty ? .sending : .queueReady
        }
        if requiresExplicitSyncBeforeSend && !trimmed.isEmpty { return .needsSync }
        if canSendNow { return .ready }
        if trimmed.isEmpty && !requiresExplicitSyncBeforeSend && !probing && !syncState.isForegroundSyncing {
            return .voice
        }
        return .empty
    }

    private var assistantActivityStatus: String? {
        if let activeRequest = frontServerRequest {
            switch activeRequest {
            case .approval: return "等待您确认"
            case .clarify: return "等待您补充"
            }
        }
        if isSending {
            if let last = lines.last, !last.mine {
                if !last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return "正在撰写"
                }
                if !last.steps.isEmpty {
                    return "正在处理"
                }
                return "正在撰写"
            }
            return "正在仔细思考"
        }
        if case .serverRunning = syncState {
            return "正在续写…"
        }
        return nil
    }

    private var centerMarkMode: MarkMode {
        if isSending {
            return lines.last?.mine == false ? .streaming : .thinking
        }
        switch syncState {
        case .syncing(let silent) where !silent:
            return .thinking
        case .serverRunning:
            return .thinking
        default:
            // 正在打字时顶部图标跟着“分裂又合上”
            let composing = typing && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return composing ? .userTyping : .idle
        }
    }

    private var realTodaySnapshot: TodayBriefSnapshot? {
        guard contextBridge.hasAnyAuthorization,
              let snap = contextBridge.snapshot,
              snap.hasAnyData else { return nil }
        return snap
    }

    private var showScheduleContextChip: Bool {
        guard attachLocalSchedule && contextBridge.hasAnyAuthorization else { return false }
        if let snap = contextBridge.snapshot {
            return snap.hasAnyData || contextBridge.isRefreshing
        }
        return contextBridge.isRefreshing
    }

    private var showMemoryContextChip: Bool {
        attachPersonalMemory && !memoryStore.enabledEntries.isEmpty
    }

    private var hasActiveContextChips: Bool {
        showScheduleContextChip || showMemoryContextChip
    }

    private var shouldShowQuietCapabilitiesEntry: Bool {
        live && !contextBridge.hasAnyAuthorization && memoryStore.entries.isEmpty
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11: return "早上好"
        case 11..<14: return "中午好"
        case 14..<18: return "下午好"
        default: return "晚上好"
        }
    }

    private var todayLabel: String {
        let md = Date().formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN")))
        let wd = Date().formatted(.dateTime.weekday().locale(Locale(identifier: "zh_CN")))
        return "\(md) · \(wd)"
    }

    private var recentQuickItems: [Conversation] {
        Array(history.filter { !$0.isEmpty }.prefix(2))
    }

    private var activeChannelPendingAttentionCount: Int {
        let cid = activeHubChannelID
        return taskStore.tasks.reduce(into: 0) { count, task in
            guard task.status == .awaitingReview else { return }
            if let cid {
                if task.channelID == cid { count += 1 }
            } else {
                count += 1
            }
        }
    }

    private var centerCapsuleSubtitle: (text: String, isAttention: Bool)? {
        if let status = assistantActivityStatus {
            return (status, false)
        }
        if syncState.isForegroundSyncing {
            return ("正在读取", false)
        }
        let pendingCount = activeChannelPendingAttentionCount
        if pendingCount > 0 {
            return ("\(pendingCount) 项待您处理", true)
        }
        return nil
    }

    private var usesModernScrollTracking: Bool {
        if #available(iOS 18.0, macOS 15.0, *) { return true }
        return false
    }

    /// Controls ONLY the dock row below the structurally stable composer — never moves the composer's branch.
    private var showsExpandedDockRow: Bool {
        if isReplyFocusActive { return false }
        if selectedTab == .chat && (typing || isChatVoiceActive) { return false }
        if selectedTab == .today && (typingTask || isTaskVoiceActive) { return false }
        return !dockCollapsedByScroll
    }

    /// Controls ONLY the leading scroll-collapsed droplet beside the structurally stable composer.
    private var showsCollapsedDroplet: Bool {
        if isReplyFocusActive { return false }
        if selectedTab == .chat {
            return dockCollapsedByScroll && !typing && !isChatVoiceActive
        }
        if selectedTab == .today {
            return dockCollapsedByScroll && !typingTask && !isTaskVoiceActive
        }
        return false
    }

    private func showsExpandedDockClearance(for tab: MainTab) -> Bool {
        switch tab {
        case .chat:
            return !isReplyFocusActive && !typing && !isChatVoiceActive && !(selectedTab == .chat && dockCollapsedByScroll)
        case .today:
            return !typingTask && !isTaskVoiceActive && !(selectedTab == .today && dockCollapsedByScroll)
        case .memory:
            return showsExpandedDockRow
        }
    }

    // MARK: - Transitions

    private var dockRowTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .move(edge: .bottom)
            .combined(with: .opacity)
            .combined(with: .scale(scale: 0.92, anchor: .bottom))
    }

    private var homeExitTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .opacity,
            removal: .offset(y: -18)
                .combined(with: .scale(scale: 0.96, anchor: .top))
                .combined(with: .opacity)
        )
    }

    private func messageRowTransition(mine: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        // 对齐 Duet：回复从思考胶囊的大小（61×36）在原位长成气泡；
        // 自己发的消息只展开高度并淡入，不带位移回弹。
        let insertion: AnyTransition = mine
            ? .modifier(
                active: RowGrowModifier(progress: 0, anchor: .bottomTrailing, startWidth: nil, startHeight: 0),
                identity: RowGrowModifier(progress: 1, anchor: .bottomTrailing, startWidth: nil, startHeight: 0)
            )
            : .modifier(
                active: RowGrowModifier(progress: 0, anchor: .bottomLeading, startWidth: 61, startHeight: 46),
                identity: RowGrowModifier(progress: 1, anchor: .bottomLeading, startWidth: 61, startHeight: 46)
            )
        return .asymmetric(insertion: insertion, removal: .opacity)
    }

    private var scrollButtonTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .scale(scale: 0.78)
            .combined(with: .offset(y: 10))
            .combined(with: .opacity)
    }

    private var toastTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .move(edge: .top)
            .combined(with: .scale(scale: 0.94, anchor: .top))
            .combined(with: .opacity)
    }

    private var bottomToastTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .move(edge: .bottom)
            .combined(with: .scale(scale: 0.96, anchor: .bottom))
            .combined(with: .opacity)
    }

    // MARK: - Root Body (Claude Duet Interactive Swipe Drawer + Main Stage)

    var body: some View {
        drawerStageContainer
            .tint(Color.vermilion)
            .onAppear(perform: bootstrap)
            .onReceive(NotificationCenter.default.publisher(for: UltronIntentActionBridge.didReceiveActionNotification)) { _ in
                handlePendingIntentAction()
            }
            .onReceive(voiceEngine.$transcript.removeDuplicates()) { newText in
                guard presentedTaskThread == nil else { return }
                guard voiceCaptureState == .listening else { return }
                syncLiveVoiceTranscript(newText)
            }
            .onReceive(voiceEngine.$state.removeDuplicates()) { newState in
                guard presentedTaskThread == nil else { return }
                let oldState = voiceCaptureState
                guard oldState != newState else { return }
                voiceCaptureState = newState
                handleVoiceEngineStateChange(oldState: oldState, newState: newState)
            }
            .onChange(of: phase) { _, state in
                handleScenePhaseChange(state)
            }
            .onChange(of: pendingDeepLink) { _, link in
                if let link {
                    receiveDeepLink(link)
                }
            }
            .onChange(of: gatewayBusy) { _, busy in
                if !busy {
                    processPendingDeepLink()
                }
            }
            .onChange(of: pendingServerRequests.isEmpty) { _, isEmpty in
                if isEmpty {
                    processPendingDeepLink()
                }
            }
            .onChange(of: paths.revision) { _, _ in
                handlePathRevisionChange()
            }
            .onChange(of: speakReplies) { _, enabled in
                if !enabled {
                    replySpeaker.stop()
                }
            }
            .onChange(of: memoryStore.autoExtractCandidates) { _, enabled in
                if !enabled && pendingMemoryCandidate != nil {
                    UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                        pendingMemoryCandidate = nil
                    }
                }
            }
            .onChange(of: draft) { _, newValue in
                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isVoiceActive {
                    draftUsedVoiceCapture = false
                }
            }
            .onChange(of: contextBridge.hasAnyAuthorization) { _, authorized in
                if !authorized {
                    attachLocalSchedule = false
                }
            }
            .onChange(of: settings) { _, isPresented in
                if isPresented && isVoiceActive {
                    finishVoiceCapture()
                }
            }
            .onChange(of: memoryStore.enabledEntries.count) { _, count in
                if count == 0 {
                    attachPersonalMemory = false
                }
            }
            #if os(iOS)
            // A focused composer hides the dock, so never leave focus behind once the keyboard is gone.
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
                typing = false
                typingTask = false
            }
            #endif
            .onChange(of: typing) { _, focused in
                if focused && selectedTab != .chat {
                    typing = false
                }
            }
            .onChange(of: typingTask) { _, focused in
                if focused && selectedTab != .today {
                    typingTask = false
                }
            }
            .sheet(isPresented: $settings, onDismiss: {
                if !isPreviewMode {
                    settingsInitialDestination = .root
                }
            }) {
                settingsSheetView
            }
            .sheet(item: $capabilitiesSheet, onDismiss: {
                capabilitiesShortcutsInitialExpanded = false
            }) { target in
                capabilitiesSheetView(for: target)
            }
            .sheet(item: $contextPreviewTarget) { target in
                contextChipPreviewSheet(for: target)
            }
            .sheet(item: $channelEditorTarget, onDismiss: {
                channelEditorInitialExpanded = false
                channelEditorInitialFocusInstructions = false
            }) { target in
                channelEditorSheet(for: target)
            }
            .sheet(item: $channelInstructionsTarget) { target in
                channelInstructionsSheet(for: target)
            }
            .sheet(item: $channelCustomizeTarget) { target in
                channelCustomizeSheet(for: target)
            }
            .sheet(item: $presentedDocument, onDismiss: {
                flushPendingSheetHandoff()
            }) { item in
                documentSheetContent(for: item)
            }
            .sheet(item: $presentedWorkspace, onDismiss: {
                flushPendingSheetHandoff()
            }) { item in
                workspaceSheetContent
                    .ultronZoomDestination(id: item.zoomSourceID, in: chromeZoomNS)
            }
            #if os(iOS)
            .fullScreenCover(item: $presentedTaskThread, onDismiss: {
                presentedTaskThreadDocument = nil
                taskPreResolveStatus.removeAll()
                if voiceCaptureState != voiceEngine.state {
                    voiceCaptureState = voiceEngine.state
                }
                flushPendingSheetHandoff()
            }) { item in
                taskThreadSheetContent(for: item)
                    .ultronZoomDestination(id: item.zoomSourceID, in: documentZoomNS)
            }
            #else
            .sheet(item: $presentedTaskThread, onDismiss: {
                presentedTaskThreadDocument = nil
                taskPreResolveStatus.removeAll()
                if voiceCaptureState != voiceEngine.state {
                    voiceCaptureState = voiceEngine.state
                }
                flushPendingSheetHandoff()
            }) { item in
                taskThreadSheetContent(for: item)
            }
            #endif
            .sheet(item: $selectableTextItem) { item in
                SelectableMessageTextSheet(
                    text: item.text,
                    palette: palette,
                    onCopiedAll: {
                        showToast("消息已复制")
                    }
                )
            }
            #if os(iOS)
            .sheet(item: $inAppBrowserItem) { item in
                InAppSafariView(url: item.url)
                    .ignoresSafeArea()
            }
            #endif
            .alert(
                "要归档 #\(pendingArchiveConversation.map { channels.displayName(for: $0) } ?? "") 吗？",
                isPresented: Binding(
                    get: { pendingArchiveConversation != nil },
                    set: { if !$0 { pendingArchiveConversation = nil } }
                ),
                presenting: pendingArchiveConversation
            ) { item in
                Button("取消", role: .cancel) { pendingArchiveConversation = nil }
                Button("归档", role: .destructive) {
                    pendingArchiveConversation = nil
                    performArchiveConversation(item, true)
                }
            } message: { item in
                let count = taskStore.tasks.filter { $0.channelID == item.id && $0.status != .resolved }.count
                Text("此频道还有 \(count) 个未完成任务。归档后频道将从活跃列表隐藏，可随时在「已归档」中恢复。\n\n归档不等于取消任务，也不会自动暂停定时任务。")
            }
    }

    private var drawerStageContainer: some View {
        GeometryReader { geo in
            let drawerWidth = max(260, min(380, floor(geo.size.width * 0.83)))
            // Matches the screen's own corner radius closely enough on every Face ID iPhone.
            let cardRadius: CGFloat = geo.safeAreaInsets.top > 24 ? geo.safeAreaInsets.top : 24

            ZStack(alignment: .leading) {
                palette.drawerPlane.ignoresSafeArea()

                // Left slide-out Channel Drawer (only this leaf observes `drawerMotion` during drag)
                DrawerSidebarContainerView(
                    drawerMotion: drawerMotion,
                    showHistory: showHistory,
                    live: live,
                    drawerWidth: drawerWidth,
                    reduceMotion: reduceMotion,
                    headerCloseGesture: drawerHeaderCloseGesture(width: drawerWidth)
                ) {
                    HistoryPicker(
                        items: history,
                        trashItems: trashHistory,
                        current: activeSessionID,
                        loading: historyLoading,
                        trashLoading: trashLoading || pendingTrashReload,
                        error: historyError,
                        trashError: trashError,
                        channels: channels,
                        select: { item in
                            selectConversation(item)
                        },
                        newChat: openCreateChannelFromDrawer,
                        reload: { loadHistory(silent: false) },
                        loadTrash: loadTrash,
                        archive: archiveConversation,
                        delete: deleteConversation,
                        createChannel: openCreateChannelFromDrawer,
                        editChannel: openEditChannelFromDrawer,
                        setPrimary: setPrimaryFromDrawer,
                        isDrawer: true,
                        animateRowEntrance: !shouldSkipDrawerRowEntrance,
                        onClose: closeDrawer,
                        onEditInstructions: openEditChannelInstructionsFromDrawer,
                        onCustomizeChannel: openCustomizeChannelFromDrawer,
                        unreadIDs: channels.unreadChannelIDs,
                        selectPrimary: selectPrimaryChannelFromDrawer,
                        restoreArchived: { item in archiveConversation(item, false) },
                        syncSummary: cloudSyncDrawerSummary,
                        hasLoadedTrash: hasLoadedTrash,
                        archivingID: archivingConversationID
                    )
                }

                // Main Stage (对话 / 任务 / 记忆与规则 + Persistent Liquid Glass Top & Bottom Chrome)
                ZStack(alignment: .top) {
                    NavigationStack {
                        mainStage(width: geo.size.width, height: geo.size.height)
                            .background(palette.paper.ignoresSafeArea())
                            #if os(iOS)
                            .toolbar(.hidden, for: .navigationBar)
                            #endif
                            .navigationDestination(isPresented: $isShowingChannelHome) {
                                channelHomeDestination
                            }
                    }
                    .environment(\.openURL, OpenURLAction { url in
                        handleConversationLink(url)
                    })

                    if let toastNotice, resolvedToastPlacement(for: toastNotice) == .top {
                        toastPill(toastNotice)
                            .padding(.horizontal, 16)
                            .padding(.top, 72)
                            .transition(toastTransition)
                            .zIndex(20)
                    }

                    // Isolated dim scrim leaf — observes `drawerMotion` without invalidating `Home.body`
                    DrawerDimScrimOverlayView(
                        drawerMotion: drawerMotion,
                        showHistory: showHistory,
                        drawerWidth: drawerWidth,
                        cardRadius: cardRadius,
                        palette: palette,
                        reduceMotion: reduceMotion,
                        onTap: closeDrawer,
                        legacyCloseGesture: closeDrawerGesture(width: drawerWidth)
                    )
                    .zIndex(30)

                    #if os(iOS)
                    if let target = longPressTarget {
                        MessageLongPressOverlay(
                            config: target.config,
                            liveFrame: rowFrameRegistry.frame(for: target.line.id),
                            palette: palette,
                            reduceMotion: reduceMotion,
                            onDismiss: {
                                longPressTarget = nil
                            },
                            onSelectReaction: { emoji in
                                toggleReaction(
                                    emoji: emoji,
                                    for: target.line,
                                    cleanDisplayText: target.reactionExcerptSource
                                )
                            },
                            onReply: {
                                beginReplyQuote(for: target.line)
                            },
                            onCopy: {
                                MessageBody.copy(target.config.copyText)
                                showToast("消息已复制")
                            },
                            onSelectText: {
                                selectableTextItem = SelectableTextItem(text: target.config.selectText)
                            },
                            onCopyRaw: target.config.rawCopyText.map { raw in
                                {
                                    MessageBody.copy(raw)
                                    showToast("完整原文已复制")
                                }
                            },
                            onDocumentAction: target.config.isMine ? nil : {
                                promoteOrOpenAssistantLineDocument(target.line, existingDoc: target.existingDoc)
                            },
                            onCondense: target.config.isMine ? nil : {
                                condenseAssistantReply(target.line, isLatest: target.isLatestLine)
                            },
                            onCreateTask: target.config.isMine ? nil : {
                                createTaskFromAssistantReply(target.line, status: .active)
                            },
                            onMarkAwaitingReview: target.config.isMine ? nil : {
                                createTaskFromAssistantReply(target.line, status: .awaitingReview)
                            }
                        ) {
                            standaloneBubbleView(for: target.line)
                        }
                        .zIndex(40)
                    }
                    #endif
                }
                .modifier(DrawerStagePanModifier(
                    canOpen: live && !showHistory && !isShowingChannelHome && !typing && !typingTask && !isVoiceActive && !isReplyFocusActive && longPressTarget == nil,
                    isOpen: showHistory,
                    restrictToLeftEdge: shouldRestrictDrawerToLeftEdge,
                    timestampReveal: timestampReveal,
                    onBegan: handleNativeDrawerPanBegan,
                    onChanged: { tx in
                        handleNativeDrawerPanChanged(tx, width: drawerWidth)
                    },
                    onEnded: { tx, vx in
                        handleNativeDrawerPanEnded(translationX: tx, velocityX: vx, width: drawerWidth)
                    },
                    onCancelled: handleNativeDrawerPanCancelled,
                    legacyOpenGesture: openDrawerGesture(width: drawerWidth, height: geo.size.height)
                ))
                .modifier(DrawerMainStageTransformModifier(
                    drawerMotion: drawerMotion,
                    showHistory: showHistory,
                    drawerWidth: drawerWidth,
                    cardRadius: cardRadius,
                    palette: palette,
                    reduceMotion: reduceMotion
                ))

                ZStack(alignment: .bottom) {
                    if let toastNotice, resolvedToastPlacement(for: toastNotice) == .bottom {
                        bottomToastBar(toastNotice)
                            .id(toastNotice.id)
                            .frame(maxWidth: 740)
                            .padding(.horizontal, 16)
                            .transition(bottomToastTransition)
                    }
                }
                .padding(.bottom, bottomToastOffset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .animation(UltronMotion.resolve(UltronMotion.drawer, reduceMotion: reduceMotion), value: showHistory)
                .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isShowingChannelHome)
                .animation(UltronMotion.resolve(UltronMotion.morph, reduceMotion: reduceMotion), value: dockCollapsedByScroll)
                .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: hasVisibleServerRequestCard)
                .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: hasVisibleSnoozedClarifyBar)
                .zIndex(50)
            }
            .coordinateSpace(name: "ultron-root")
        }
    }

    private var settingsSheetView: some View {
        let diagnostic: String? = isPreviewMode ? "12:04:18 · dial.mtls_ok" : gateway.lastDiagnosticNote
        let onConfigChanged: (() -> Void)? = isPreviewMode ? nil : {
            handleTransportConfigChanged()
        }
        let onProbe: (() async throws -> Int) = isPreviewMode
            ? { 64 }
            : {
                let ms = try await gateway.probeConnection()
                directLatencyMs = ms
                return ms
            }
        return SettingsView(
            live: live,
            configured: configured,
            authBusy: authBusy,
            authStatus: authStatus,
            deltas: deltas,
            onLogin: performLogin,
            onForget: performForget,
            tasks: $tasks,
            notes: $notes,
            contextBridge: contextBridge,
            memoryStore: memoryStore,
            snapshotCache: snapshotCache,
            lifeRhythm: lifeRhythm,
            voiceEngine: voiceEngine,
            initialDestination: settingsInitialDestination,
            diagnosticNote: diagnostic,
            onTransportConfigChanged: onConfigChanged,
            onProbeConnection: onProbe,
            initialLatencyMs: directLatencyMs,
            previewMTLSConfiguration: resolvedPreviewMTLSConfiguration,
            previewMTLSIdentity: resolvedPreviewMTLSIdentity,
            cloudSync: cloudSync,
            onSyncNow: syncCloudNow
        )
    }

    private func handleVoiceEngineStateChange(
        oldState: VoiceCaptureEngine.CaptureState,
        newState: VoiceCaptureEngine.CaptureState
    ) {
        switch newState {
        case .error(let message):
            showToast(message)
            voiceDraftPrefix = ""
            taskVoiceDraftPrefix = ""
            cancelPendingHoldToTalk()
            if trimmed.isEmpty {
                isEveningUnloadMode = false
            }
        case .idle:
            if oldState == .listening && !voiceEngine.transcript.isEmpty {
                syncLiveVoiceTranscript(voiceEngine.transcript)
            }
            voiceDraftPrefix = ""
            taskVoiceDraftPrefix = ""
            cancelPendingHoldToTalk()
        case .listening, .requesting:
            break
        }
    }

    private func handleScenePhaseChange(_ state: ScenePhase) {
        if state == .background {
            replySpeaker.stop()
            longPressTarget = nil
            drawerMotion.reset()
            timestampReveal.reset()
            clearTabTransitionVisibility()
            cancelPendingHoldToTalk()
            if isVoiceActive {
                finishVoiceCapture()
            }
        }
        guard !isPreviewMode else { return }
        if state == .active {
            lifeRhythm.reloadFromStorage()
            recordNightActiveAnchorIfNeeded(label: "夜间打开 Ultron")
            handlePendingIntentAction()
            if live {
                Task {
                    await gateway.ensureFreshTokenSilently()
                    if live {
                        applyAccountNamespace(authenticated: true)
                    }
                }
                Task { await performCloudSyncPullAndReconcile() }
            }
            if pendingSync && !isSending && !syncState.isSyncing {
                pendingSync = false
                needsSync = true
            }
            if live && (needsSync || silentRetryPending || pendingRestoreSessionID != nil) {
                restore(pendingRestoreSessionID ?? silentRetrySessionID)
            }
            if live {
                refreshRoutines()
            }
            if pendingDeepLink != nil {
                processPendingDeepLink()
            }
            Task(priority: .utility) {
                await contextBridge.refreshAllStatuses()
                if contextBridge.hasAnyAuthorization {
                    let needsRefresh = contextBridge.snapshot.map { Date().timeIntervalSince($0.updatedAt) > 300 } ?? true
                    if needsRefresh {
                        await contextBridge.refreshSnapshot()
                    }
                }
            }
        }
        if state == .background && live {
            poll?.cancel()
            syncTask?.cancel()
            syncTask = nil
            syncTaskSessionID = nil
            syncGeneration += 1
            if syncState.isSyncing {
                syncState = .idle
            }
            queueDrainTask?.cancel()
            cancelSilentHistoryPrewarm()
            routineTask?.cancel()
            routineTask = nil
            needsSync = activeSessionID != nil
            if !isSending {
                clearPendingServerRequests()
                gateway.close()
            } else if !pendingServerRequests.isEmpty {
                cancelActiveTurnIfNeeded(closeGateway: true)
            }
            Task {
                await cloudSync.flush(
                    gateway: gateway,
                    channels: channels,
                    tasks: taskStore,
                    memory: memoryStore,
                    rhythm: lifeRhythm,
                    documents: documentStore
                )
            }
        }
    }

    private func handlePathRevisionChange() {
        guard !isPreviewMode else { return }
        if live && phase == .active {
            gateway.networkChangedDuringOperation()
            if activeSessionID != nil {
                if isSending {
                    // Gateway grace period handles mid-stream transitions without premature teardown.
                } else if pendingRestoreSessionID != nil || silentRetryPending || needsSync {
                    if !gatewayBusy {
                        restore(pendingRestoreSessionID ?? silentRetrySessionID)
                    }
                } else if !gatewayBusy {
                    // Probe quietly without blocking the user interface.
                    probing = true
                    Task {
                        let usable = await gateway.stillConnected()
                        probing = false
                        if !usable {
                            pendingSync = true
                            needsSync = true
                        }
                        if pendingSync && phase == .active && !isSending && !syncState.isSyncing {
                            pendingSync = false
                            let next = pendingChoice
                            pendingChoice = nil
                            restore(next)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Full-Screen Interactive Swipe Drawer Gestures (iOS 18+ UIPan + iOS 17/macOS Fallback)

    private func handleNativeDrawerPanBegan() {
        if !showHistory {
            typing = false
            clearTabTransitionVisibility()
            if history.isEmpty && !isPreviewMode {
                let cached = snapshotCache.loadConversations()
                if !cached.isEmpty {
                    history = cached
                }
            }
        }
        drawerMotion.isDragging = true
    }

    private func handleNativeDrawerPanChanged(_ translationX: CGFloat, width: CGFloat) {
        if !showHistory {
            drawerMotion.dragOffset = min(width, max(0, translationX))
        } else {
            drawerMotion.dragOffset = max(-width, min(0, translationX))
        }
    }

    private func handleNativeDrawerPanCancelled() {
        drawerMotion.reset(animated: true, reduceMotion: reduceMotion)
    }

    private func handleNativeDrawerPanEnded(translationX: CGFloat, velocityX: CGFloat, width: CGFloat) {
        let wasDragging = drawerMotion.isDragging
        drawerMotion.isDragging = false
        drawerMotion.dragRejected = false
        drawerMotion.dragAnchorX = 0
        guard wasDragging else {
            drawerMotion.dragOffset = 0
            return
        }

        let projected = translationX + velocityX * 0.18
        if !showHistory {
            let shouldOpen = translationX > width * 0.28 || projected > width * 0.40
            if shouldOpen {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                    showHistory = true
                    drawerMotion.dragOffset = 0
                }
                if !isPreviewMode {
                    loadHistory(silent: !history.isEmpty)
                }
            } else {
                UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                    drawerMotion.dragOffset = 0
                }
            }
        } else {
            let shouldClose = -translationX > width * 0.24 || -projected > width * 0.36
            if shouldClose {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                    showHistory = false
                    drawerMotion.dragOffset = 0
                }
            } else {
                UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                    drawerMotion.dragOffset = 0
                }
            }
        }
    }

    private func openDrawerGesture(width: CGFloat, height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .named("ultron-root"))
            .onChanged { value in
                guard live && !showHistory && !isShowingChannelHome && !typing && !timestampReveal.isDragging && !isReplyFocusActive && longPressTarget == nil else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if !drawerMotion.isDragging {
                    if drawerMotion.dragRejected { return }
                    if shouldRestrictDrawerToLeftEdge && value.startLocation.x > 36 {
                        drawerMotion.dragRejected = true
                        return
                    }
                    let inSafeVerticalBand = value.startLocation.y >= 54 && value.startLocation.y <= max(140, height - 76)
                    guard inSafeVerticalBand else {
                        drawerMotion.dragRejected = true
                        return
                    }
                    if dx < -4 || (abs(dy) > 10 && abs(dy) * 1.35 >= abs(dx)) {
                        drawerMotion.dragRejected = true
                        return
                    }
                    guard dx > 12 && abs(dx) > abs(dy) * 1.35 else { return }
                    typing = false
                    clearTabTransitionVisibility()
                    if history.isEmpty && !isPreviewMode {
                        let cached = snapshotCache.loadConversations()
                        if !cached.isEmpty {
                            history = cached
                        }
                    }
                    drawerMotion.dragAnchorX = dx
                    drawerMotion.isDragging = true
                }
                drawerMotion.dragOffset = min(width, max(0, dx - drawerMotion.dragAnchorX))
            }
            .onEnded { value in
                let wasDragging = drawerMotion.isDragging
                let anchor = drawerMotion.dragAnchorX
                drawerMotion.isDragging = false
                drawerMotion.dragRejected = false
                drawerMotion.dragAnchorX = 0
                guard wasDragging else { return }

                let dx = max(0, value.translation.width - anchor)
                let predicted = max(0, value.predictedEndTranslation.width - anchor)
                let shouldOpen = dx > width * 0.26 || predicted > width * 0.38
                if shouldOpen {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                        showHistory = true
                        drawerMotion.dragOffset = 0
                    }
                    if !isPreviewMode {
                        loadHistory(silent: !history.isEmpty)
                    }
                } else {
                    UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                        drawerMotion.dragOffset = 0
                    }
                }
            }
    }

    private func closeDrawerGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named("ultron-root"))
            .onChanged { value in
                guard showHistory else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if !drawerMotion.isDragging {
                    if drawerMotion.dragRejected { return }
                    if abs(dy) > abs(dx) * 0.95 || dx > 4 {
                        drawerMotion.dragRejected = true
                        return
                    }
                    guard dx < -6 && abs(dx) > abs(dy) * 1.2 else { return }
                    drawerMotion.dragAnchorX = dx
                    drawerMotion.isDragging = true
                }
                drawerMotion.dragOffset = max(-width, min(0, dx - drawerMotion.dragAnchorX))
            }
            .onEnded { value in
                finishCloseDrawerDrag(value: value, width: width)
            }
    }

    /// Allows dragging left from the drawer header / search strip (above the List)
    /// without ever interfering with List vertical scrolling or row trailing `.swipeActions`.
    private func drawerHeaderCloseGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .named("ultron-root"))
            .onChanged { value in
                guard showHistory else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if !drawerMotion.isDragging {
                    if drawerMotion.dragRejected { return }
                    guard value.startLocation.y < 118 else {
                        drawerMotion.dragRejected = true
                        return
                    }
                    if abs(dy) > abs(dx) * 0.9 || dx > 4 {
                        drawerMotion.dragRejected = true
                        return
                    }
                    guard dx < -8 && abs(dx) > abs(dy) * 1.35 else { return }
                    drawerMotion.dragAnchorX = dx
                    drawerMotion.isDragging = true
                }
                drawerMotion.dragOffset = max(-width, min(0, dx - drawerMotion.dragAnchorX))
            }
            .onEnded { value in
                finishCloseDrawerDrag(value: value, width: width)
            }
    }

    private func finishCloseDrawerDrag(value: DragGesture.Value, width: CGFloat) {
        let wasDragging = drawerMotion.isDragging
        let anchor = drawerMotion.dragAnchorX
        drawerMotion.isDragging = false
        drawerMotion.dragRejected = false
        drawerMotion.dragAnchorX = 0
        guard wasDragging else { return }

        let dx = min(0, value.translation.width - anchor)
        let predicted = min(0, value.predictedEndTranslation.width - anchor)
        let shouldClose = -dx > width * 0.24 || -predicted > width * 0.36
        if shouldClose {
            Haptics.soft()
            UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                showHistory = false
                drawerMotion.dragOffset = 0
            }
        } else {
            UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                drawerMotion.dragOffset = 0
            }
        }
    }

    // MARK: - Top Bar (Claude Duet 3-Point Balanced Liquid Glass + Channel Identity)

    private var topBar: some View {
        UltronGlassContainer(spacing: 10) {
            ZStack {
                HStack(spacing: 10) {
                    Button(action: openHistory) {
                        duetDrawerGlyph
                            .floatingCircleSurface(palette, size: 44)
                            .overlay(alignment: .topTrailing) {
                                if hasOtherUnreadChannels {
                                    Circle()
                                        .fill(Color.vermilion)
                                        .frame(width: 6.5, height: 6.5)
                                        .offset(x: -1, y: 1)
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.92))
                    .ultronGlassID("top-history", in: headerGlassNS)
                    .accessibilityLabel(hasOtherUnreadChannels ? "频道与对话记录（有新回复）" : "频道与对话记录")

                    Spacer(minLength: 8)

                    rightTopControlCluster
                }

                if selectedTab == .chat {
                    centerBrandEmblem
                        .transition(.opacity)
                } else {
                    hubTopTitlePlain
                        .transition(.opacity)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .animation(UltronMotion.resolve(UltronMotion.dockTab, reduceMotion: reduceMotion), value: selectedTab)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: centerCapsuleSubtitle?.text)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: hasOtherUnreadChannels)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: activeCustomChannelAppearance?.icon)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: activeCustomChannelAppearance?.tint)
    }

    private var duetDrawerGlyph: some View {
        VStack(alignment: .leading, spacing: 4) {
            Capsule().frame(width: 17, height: 1.65)
            Capsule().frame(width: 13.5, height: 1.65)
            Capsule().frame(width: 9.5, height: 1.65)
        }
        .foregroundStyle(palette.ink)
        .accessibilityHidden(true)
    }

    private var hubTopTitlePlain: some View {
        Text(selectedTab.headerTitle)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(palette.ink)
            .contentTransition(.opacity)
            .accessibilityAddTraits(.isHeader)
    }

    private var centerAttentionTint: Color {
        palette.isDark
            ? Color(red: 0.90, green: 0.50, blue: 0.40)
            : Color(red: 0.62, green: 0.25, blue: 0.16)
    }

    private var activeHubChannelID: String? {
        if activeChannelProfile?.isPrimary == true {
            return nil
        }
        return activeSessionID
    }

    private var activeHubDocumentCount: Int {
        documentStore.count(forChannelID: activeHubChannelID)
    }

    @ViewBuilder
    private var centerBrandEmblem: some View {
        if let custom = activeCustomChannelAppearance {
            Button {
                openChannelHome()
            } label: {
                customChannelTopCapsule(custom)
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .ultronGlassID("top-center", in: headerGlassNS)
            .ultronGlassTransition(.matchedGeometry)
            .accessibilityLabel("当前频道：\(custom.name)")
            .accessibilityHint("轻点进入频道主页")
        } else if live {
            Button {
                Haptics.soft()
                capabilitiesShortcutsInitialExpanded = false
                capabilitiesSheet = .bridge
            } label: {
                centerEmblemVisual
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .ultronGlassID("top-center", in: headerGlassNS)
            .ultronGlassTransition(.matchedGeometry)
            .accessibilityLabel("Ultron 连接与能力")
        } else {
            Button {
                Haptics.soft()
                settings = true
            } label: {
                centerEmblemVisual
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .ultronGlassID("top-center", in: headerGlassNS)
            .accessibilityLabel("Ultron")
        }
    }

    private var primaryCapsuleTitle: String {
        if activeChannelProfile?.isPrimary == true {
            let customName = activeChannelProfile?.trimmedName ?? ""
            return customName.isEmpty ? ChannelStore.primaryChannelName : customName
        }
        return ChannelStore.primaryChannelName
    }

    private func customChannelTopCapsule(_ custom: (name: String, icon: String, tint: ChannelTint)) -> some View {
        let fg = custom.tint.foreground(for: theme)
        let wash = custom.tint.wash(for: theme)
        return HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(wash)
                Image(systemName: custom.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(fg)
            }
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0.5) {
                Text(verbatim: custom.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)

                if let sub = centerCapsuleSubtitle {
                    Text(verbatim: sub.text)
                        .font(.system(size: 11, weight: sub.isAttention ? .medium : .regular))
                        .foregroundStyle(sub.isAttention ? centerAttentionTint : palette.secondaryInk)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .frame(height: 44)
        .ultronGlass(
            .regular,
            in: Capsule(),
            interactive: true,
            palette: palette
        )
        .contentShape(Capsule())
        .frame(maxWidth: 166)
    }

    @ViewBuilder
    private var centerEmblemVisual: some View {
        AssistantMark(mode: centerMarkMode)
            .frame(width: 32, height: 32)
            .frame(width: 60, height: 60)
            .ultronGlass(.regular, in: Circle(), interactive: true, palette: palette)
            .contentShape(Circle())
    }

    private var rightTopControlCluster: some View {
        let docCount = activeHubDocumentCount
        return HStack(spacing: 2) {
            Menu {
                Section {
                    Button {
                        openChannelHome(fromMenu: true)
                    } label: {
                        Label(
                            docCount > 0 ? "频道主页与文档（\(docCount)）" : "频道主页与文档",
                            systemImage: "square.grid.2x2"
                        )
                    }

                    Button {
                        Haptics.tap()
                        typing = false
                        typingTask = false
                        capabilitiesShortcutsInitialExpanded = false
                        capabilitiesSheet = .bridge
                    } label: {
                        Label("端侧能力与权限", systemImage: "sparkles.rectangle.stack")
                    }
                }

                Section {
                    if live {
                        Button {
                            openCreateChannel()
                        } label: {
                            Label("新建频道", systemImage: "folder.badge.plus")
                        }
                        .disabled(isSending)
                    }

                    Button {
                        createNewDocumentAndOpen()
                    } label: {
                        Label("新建协作文档", systemImage: "doc.badge.plus")
                    }

                    Button {
                        openWorkspaceSheet(zoomSourceID: "top-channel-hub", fromMenu: true)
                    } label: {
                        Label("VPS 工作台与同步", systemImage: "laptopcomputer")
                    }
                }
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(palette.ink)
                    .frame(width: 38, height: 40)
                    .contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.button)
            .buttonStyle(.plain)
            #endif
            .ultronZoomSource(id: "top-channel-hub", in: chromeZoomNS, cornerRadius: 20)
            .accessibilityLabel("频道主页与端侧能力")

            Button {
                Haptics.tap()
                typing = false
                typingTask = false
                settings = true
            } label: {
                duetAvatarBadge
                    .frame(width: 34, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.90))
            .accessibilityLabel("连接与设置")
        }
        .padding(.leading, 4)
        .padding(.trailing, 5)
        .frame(height: 44)
        .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
        .ultronGlassID("top-right-cluster", in: headerGlassNS)
    }

    private var duetAvatarBadge: some View {
        Text("U")
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(palette.ink)
            .frame(width: 28, height: 28)
            .background(
                palette.isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.035),
                in: Circle()
            )
            .overlay(
                Circle()
                    .stroke(palette.hairline.opacity(0.9), lineWidth: 0.6)
            )
    }

    private var activeTitleText: String {
        if let profile = activeChannelProfile, !profile.trimmedName.isEmpty {
            return profile.trimmedName
        }
        if let pending = pendingChannel, !pending.name.isEmpty {
            return pending.name
        }
        if let title = currentTitle, !title.isEmpty { return title }
        if let first = lines.first(where: { $0.mine })?.text,
           let clean = Conversation.clean(first) {
            return String(clean.prefix(24))
        }
        return live ? ChannelStore.primaryChannelName : "Ultron"
    }

    // MARK: - Main Multi-Tab Stage (Persistent Liquid Glass Top Bar & Scroll-Morphing Dock)

    private func mainStage(width: CGFloat, height: CGFloat) -> some View {
        let pageWidth = max(1, width)
        return ZStack {
            chatPage(stageHeight: height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(TabPagerPageModifier(
                    tabIndex: MainTab.chat.pageIndex,
                    selectedIndex: selectedTab.pageIndex,
                    pageWidth: pageWidth,
                    isVisibleInPager: selectedTab == .chat || activeTabTransitionPages.contains(.chat),
                    reduceMotion: reduceMotion
                ))

            todayPage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(TabPagerPageModifier(
                    tabIndex: MainTab.today.pageIndex,
                    selectedIndex: selectedTab.pageIndex,
                    pageWidth: pageWidth,
                    isVisibleInPager: selectedTab == .today || activeTabTransitionPages.contains(.today),
                    reduceMotion: reduceMotion
                ))

            memoryPage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(TabPagerPageModifier(
                    tabIndex: MainTab.memory.pageIndex,
                    selectedIndex: selectedTab.pageIndex,
                    pageWidth: pageWidth,
                    isVisibleInPager: selectedTab == .memory || activeTabTransitionPages.contains(.memory),
                    reduceMotion: reduceMotion
                ))
        }
        .ultronSafeAreaBar(edge: .top, spacing: 0, palette: palette) {
            ZStack {
                topBar
                    .opacity(isReplyFocusActive ? 0 : 1)
                    .blur(radius: (!reduceMotion && isReplyFocusActive) ? 6 : 0)
                    .allowsHitTesting(!isReplyFocusActive)
                    .accessibilityHidden(isReplyFocusActive)

                #if os(iOS)
                if isReplyFocusActive {
                    HStack {
                        Spacer(minLength: 0)
                        ReplyFocusCloseButton(palette: palette) {
                            exitReplyFocusMode()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.84).combined(with: .opacity))
                }
                #endif
            }
            .frame(maxWidth: 740)
            .animation(
                UltronMotion.resolve(ChatInteractionMotion.replyFocus, reduceMotion: reduceMotion),
                value: isReplyFocusActive
            )
        }
        .overlay(alignment: .bottom) {
            persistentDockOverlay
                .frame(maxWidth: 740)
                .frame(maxWidth: .infinity)
        }
    }

    private func chatPage(stageHeight: CGFloat) -> some View {
        let showDockClearance = showsExpandedDockClearance(for: .chat)
        let showDropletInset = (selectedTab == .chat) && showsCollapsedDroplet
        return conversationStage
            .overlay {
                #if os(iOS)
                if isReplyFocusActive {
                    ReplyFocusBackdropView(palette: palette)
                        .transition(.opacity)
                }
                #endif
            }
            .overlay(alignment: .bottom) {
                chatBottomOverlay(
                    showDockClearance: showDockClearance,
                    showDropletInset: showDropletInset,
                    stageHeight: stageHeight
                )
                .frame(maxWidth: 740)
                .frame(maxWidth: .infinity)
                .background(alignment: .bottom) {
                    bottomEdgeFadeBackdrop
                        .padding(.top, -32)
                        .ignoresSafeArea(.container, edges: .bottom)
                        .allowsHitTesting(false)
                }
            }
            .animation(
                UltronMotion.resolve(ChatInteractionMotion.replyFocus, reduceMotion: reduceMotion),
                value: isReplyFocusActive
            )
    }

    private var nextRoutineDue: Date? {
        routineStore.jobs.filter { !$0.isPaused }.compactMap(\.nextRunAt).min()
    }

    private var todayPage: some View {
        let showDockClearance = showsExpandedDockClearance(for: .today)
        let showDropletInset = (selectedTab == .today) && showsCollapsedDroplet
        return TodayHubView(
            bridge: contextBridge,
            memory: memoryStore,
            rhythm: lifeRhythm,
            onStartMorningBrief: triggerMorningBriefFromHub,
            onStartEveningUnload: startEveningUnloadFromHub,
            onDraftBirthdayWish: draftBirthdayWishFromHub,
            onOpenCapabilities: {
                typing = false
                typingTask = false
                capabilitiesShortcutsInitialExpanded = false
                capabilitiesSheet = .bridge
            },
            scrollDisabled: false,
            onScrollMetricsChange: { metrics in
                guard selectedTab == .today else { return }
                handleHubScrollMetrics(metrics)
            },
            isBusy: isSending || syncState.isSyncing || (historyLoading && !historyIsSilent),
            isActiveTab: selectedTab == .today,
            taskStore: taskStore,
            channels: channels,
            history: history,
            onDispatchTaskToUltron: dispatchTaskToUltron,
            onJumpToSession: jumpToSessionFromTasks,
            onShowToast: { message, actionTitle, onAction in
                showToast(
                    message,
                    icon: "checkmark.circle.fill",
                    iconColor: .jade,
                    duration: actionTitle != nil ? 4.2 : 2.0,
                    actionTitle: actionTitle,
                    action: onAction
                )
            },
            previewExpandPulseDetail: resolvedPreviewExpandPulseDetail,
            documentStore: documentStore,
            onOpenDocument: { doc, zoomSourceID in
                openDocumentSheet(doc, zoomSourceID: zoomSourceID)
            },
            onTaskCompletedToast: { task in
                handleTaskCompletedWithUndo(task)
            },
            zoomNamespace: documentZoomNS,
            onReminderCompletedToast: { item in
                handleReminderCompletedWithUndo(item)
            },
            routineStore: routineStore,
            onCreateRoutine: createRoutineFromTasks,
            onToggleRoutinePause: toggleRoutinePauseFromTasks,
            onDeleteRoutine: deleteRoutineFromTasks,
            onOpenRoutineInboxItem: openRoutineInboxItemFromTasks,
            onOpenTask: { task, zoomSourceID in
                openLinkedTask(task, zoomSourceID: zoomSourceID)
            },
            runningTaskIDs: runningTaskIDs,
            pendingInputTaskIDs: pendingInputTaskIDs
        )
        .task(id: "\(nextRoutineDue?.timeIntervalSince1970 ?? -1)|\(selectedTab == .today)|\(phase == .active)") {
            // A run finishes a little after it is due; retry a few times, then wait for the next foreground visit.
            guard let due = nextRoutineDue,
                  !isPreviewMode,
                  phase == .active,
                  selectedTab == .today else { return }
            var retryCount = 0
            while !Task.isCancelled {
                let baseDelay = max(due.timeIntervalSinceNow + 45, 30)
                let delay = due.timeIntervalSinceNow <= 0
                    ? min(baseDelay * Double(1 << retryCount), 300)
                    : baseDelay
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled,
                      live,
                      phase == .active,
                      selectedTab == .today else { return }
                refreshRoutines()
                retryCount += 1
                guard retryCount < 3, nextRoutineDue == due else { return }
            }
        }
        .overlay(alignment: .bottom) {
            todayBottomOverlay(
                showDockClearance: showDockClearance,
                showDropletInset: showDropletInset
            )
            .frame(maxWidth: 740)
            .frame(maxWidth: .infinity)
            .background(alignment: .bottom) {
                bottomEdgeFadeBackdrop
                    .padding(.top, -32)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .allowsHitTesting(false)
            }
        }
    }

    private var memoryPage: some View {
        MemoryHubView(
            memory: memoryStore,
            addRequestTrigger: memoryAddTrigger,
            scrollDisabled: false,
            onScrollMetricsChange: { metrics in
                guard selectedTab == .memory else { return }
                handleHubScrollMetrics(metrics)
            },
            lifeRhythm: lifeRhythm,
            onAskAboutMemory: askAboutMemoryFromHub,
            initialDisplayMode: resolvedMemoryDisplayMode,
            cloudSync: cloudSync,
            onSyncNow: syncCloudNow,
            documentStore: documentStore,
            onOpenDocument: { doc in
                openDocumentSheet(doc, zoomSourceID: nil)
            },
            onCreateDocument: {
                createNewDocumentAndOpen()
            }
        )
        .overlay(alignment: .bottom) {
            Color.clear
                .frame(height: (showsExpandedDockRow ? UltronDockMetrics.barHeight : UltronDockMetrics.dropletSize) + 12)
                .frame(maxWidth: .infinity)
                .background(alignment: .bottom) {
                    bottomEdgeFadeBackdrop
                        .padding(.top, -32)
                        .ignoresSafeArea(.container, edges: .bottom)
                }
                .allowsHitTesting(false)
        }
    }

    private func clearTabTransitionVisibility() {
        tabTransitionCleanupTask?.cancel()
        tabTransitionCleanupTask = nil
        guard !activeTabTransitionPages.isEmpty else { return }
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) {
            activeTabTransitionPages = []
        }
    }

    private func selectTab(_ tab: MainTab, animated: Bool = true) {
        guard selectedTab != tab else {
            if dockCollapsedByScroll {
                setDockCollapsed(false)
            }
            return
        }
        let previousTab = selectedTab
        Haptics.soft()
        if tab != .chat {
            typing = false
            activeReplyQuote = nil
            longPressTarget = nil
        }
        if tab != .today {
            typingTask = false
        }
        if isVoiceActive {
            finishVoiceCapture()
        }
        cancelPendingHoldToTalk()
        scrollBox.dockLastOffsetY = nil
        scrollBox.dockDeltaAccumulator = 0
        scrollBox.dockMorphSuppressUntil = Date().addingTimeInterval(0.32)

        tabTransitionCleanupTask?.cancel()
        tabTransitionCleanupTask = nil

        if !animated {
            var tx = Transaction(animation: nil)
            tx.disablesAnimations = true
            withTransaction(tx) {
                activeTabTransitionPages = []
                selectedTab = tab
                dockCollapsedByScroll = false
            }
        } else {
            if reduceMotion {
                activeTabTransitionPages = []
            } else {
                let lower = min(previousTab.pageIndex, tab.pageIndex)
                let upper = max(previousTab.pageIndex, tab.pageIndex)
                let rangeTabs = MainTab.allCases.filter { $0.pageIndex >= lower && $0.pageIndex <= upper }
                activeTabTransitionPages.formUnion(rangeTabs)
            }

            UltronMotion.perform(UltronMotion.dockTab, reduceMotion: reduceMotion) {
                selectedTab = tab
                dockCollapsedByScroll = false
            }

            if !reduceMotion {
                tabTransitionCleanupTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(480))
                    guard !Task.isCancelled else { return }
                    var tx = Transaction(animation: nil)
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        activeTabTransitionPages = []
                    }
                    tabTransitionCleanupTask = nil
                }
            }
        }
        if tab == .today && !isPreviewMode {
            lifeRhythm.reloadFromStorage()
            if live {
                refreshRoutines()
            }
            Task(priority: .utility) {
                await contextBridge.refreshAllStatuses()
                if contextBridge.hasAnyAuthorization {
                    let stale = contextBridge.snapshot.map { Date().timeIntervalSince($0.updatedAt) > 300 } ?? true
                    if stale {
                        await contextBridge.refreshSnapshot()
                    }
                }
            }
        }
    }

    // MARK: - Full-Canvas Continuous Conversation Stage

    private var conversationStage: some View {
        let lastLineID = lines.last?.id
        let lastUserLineID = lines.last(where: { $0.mine })?.id
        let previousLineByID: [UUID: Line] = {
            guard lines.count > 1 else { return [:] }
            var map: [UUID: Line] = [:]
            map.reserveCapacity(lines.count / 2 + 1)
            for idx in 1..<lines.count where !lines[idx].mine && lines[idx - 1].mine {
                map[lines[idx].id] = lines[idx - 1]
            }
            return map
        }()

        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if lines.isEmpty {
                        emptyOrStateCanvas
                            .transition(homeExitTransition)
                    } else {
                        if let dateLabel = conversationDateLabel {
                            conversationDateDivider(dateLabel)
                                .transition(.opacity)
                        }

                        ForEach(lines) { line in
                            VStack(alignment: .leading, spacing: 14) {
                                if newReplyDividerBeforeLineID == line.id {
                                    newReplyWavyDivider
                                        .transition(.opacity)
                                }
                                messageRow(
                                    line,
                                    previousLine: previousLineByID[line.id],
                                    lastLineID: lastLineID,
                                    lastUserLineID: lastUserLineID
                                )
                                ForEach(submittedClarifySummaries.filter {
                                    $0.request.sessionID == activeSessionID && clarifySummaryAnchors[$0.id] == line.id
                                }) { summary in
                                    ClarifyAnswerSummaryCard(summary: summary, palette: palette)
                                }
                            }
                            // 同一方连续消息贴近（约 6pt），换人时留 16pt
                            .padding(.top, previousLineByID[line.id]?.mine == line.mine ? -10 : 0)
                            .id(line.id)
                            .transition(messageRowTransition(mine: line.mine))
                        }

                        ForEach(submittedClarifySummaries.filter { summary in
                            summary.request.sessionID == activeSessionID
                                && !lines.contains(where: { $0.id == clarifySummaryAnchors[summary.id] })
                        }) { summary in
                            ClarifyAnswerSummaryCard(summary: summary, palette: palette)
                        }
                        if let clarify = inlineClarifyRequest {
                            inlineChatClarifyCard(clarify)
                                .id("inline-clarify-\(clarify.id)")
                        }

                        if let pending = pendingThinkingLineID {
                            if pending == thinkingHandedOffLineID {
                                thinkingIndicator
                                    .transition(.asymmetric(insertion: .identity, removal: .opacity.combined(with: .scale(scale: 0.92, anchor: .leading))))
                            }
                        } else if case .serverRunning = syncState {
                            serverRunningIndicator
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .opacity.combined(with: .offset(y: 6))
                                )
                        }
                    }

                    Color.clear
                        .frame(height: 12)
                        .id("bottom-anchor")
                        .onAppear { handleLegacyBottomAppear() }
                        .onDisappear { handleLegacyBottomDisappear() }
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding(.horizontal, 16)
                .modifier(SwipeRevealOffset(reveal: timestampReveal))
                .task(id: acknowledgedThinkingLineID) {
                    guard let id = acknowledgedThinkingLineID else { return }
                    try? await Task.sleep(for: .seconds(1.2))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.12)) {
                        thinkingHandedOffLineID = id
                    }
                }
                .padding(.top, 12)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                    // 切到长对话时第一次滚动用的还是上一个对话的旧高度，量到真实高度超过一屏后补一次贴底。
                    let overflowed = newHeight > scrollBox.viewportHeight - 206
                    let wasOverflowing = scrollBox.contentHeight > scrollBox.viewportHeight - 206
                    scrollBox.contentHeight = newHeight
                    if overflowed && !wasOverflowing && scrollBox.viewportHeight > 0
                        && scrollBox.pinnedToBottom && !scrollBox.userDragging {
                        scrollToBottomTrigger += 1
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { scrollBox.viewportHeight = $0 }
            .contentMargins(.bottom, 146, for: .scrollContent)
            .ultronScrollEdgeSoft(.top)
            .modifier(BottomScrollAnchorModifier())
            .modifier(ConversationHorizontalPanModifier(
                enabled: selectedTab == .chat && !showHistory && !isShowingChannelHome && !lines.isEmpty && !isReplyFocusActive && longPressTarget == nil,
                reveal: timestampReveal,
                drawerMotion: drawerMotion,
                frameRegistry: rowFrameRegistry,
                reduceMotion: reduceMotion,
                onQuoteLineID: { lineID in
                    if let target = lines.first(where: { $0.id == lineID }) {
                        beginReplyQuote(for: target)
                    }
                }
            ))
            .modifier(ScrollBottomTracker(
                hasLines: !lines.isEmpty,
                onUpdate: handleModernScrollGeometry,
                onUserDragChange: { dragging in
                    guard selectedTab == .chat else { return }
                    handleUserScrollDrag(dragging)
                },
                onScrollPhaseActiveChange: { active in
                    guard selectedTab == .chat else { return }
                    scrollBox.scrollPhaseActive = active
                }
            ))
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .onTapGesture { typing = false }
            .overlay(alignment: .bottom) {
                if showScrollToBottom && !lines.isEmpty && !hasVisibleServerRequestCard {
                    HStack {
                        Spacer()
                        ClarifyScrollToBottomButton(
                            hasUnreadBelowBottom: hasUnreadBelowBottom,
                            unreadCount: unreadBelowBottomCount,
                            palette: palette,
                            action: scrollToBottomFromOverlay
                        )
                    }
                    .frame(maxWidth: 740)
                    .padding(.horizontal, 20)
                    .padding(.bottom, conversationScrollToBottomPadding)
                    .transition(scrollButtonTransition)
                }
            }
            .onAppear { jumpToBottom(scroll) }
            // 换了会话（内容整个换掉）：和第一次出现一样落到最新一条。
            .onChange(of: lines.first?.id) { _, _ in
                scrollBox.pinnedToBottom = true
                jumpToBottom(scroll)
            }
            .onChange(of: lines.isEmpty) { _, empty in
                if empty {
                    rowFrameRegistry.clear()
                    resetScrollIndicators()
                }
            }
            .onChange(of: lines.count) { _, _ in
                if scrollBox.pinnedToBottom || (isSending && lines.last?.mine == true) {
                    scrollToBottom(scroll, animated: true)
                } else if !scrollBox.metrics.isNearBottom && lines.last?.mine == false {
                    UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                        hasUnreadBelowBottom = true
                        unreadBelowBottomCount = max(1, unreadBelowBottomCount + 1)
                    }
                }
            }
            .onChange(of: inlineClarifyRequest?.id) { _, id in
                if id != nil, scrollBox.pinnedToBottom {
                    scrollToBottom(scroll, animated: true)
                }
            }
            .onChange(of: lines.last?.text) { _, _ in
                if scrollBox.pinnedToBottom && !scrollBox.userDragging {
                    scrollToBottom(scroll, animated: isSending)
                } else if !scrollBox.metrics.isNearBottom && lines.last?.mine == false {
                    if !hasUnreadBelowBottom {
                        UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                            hasUnreadBelowBottom = true
                            unreadBelowBottomCount = max(1, unreadBelowBottomCount + 1)
                        }
                    }
                }
            }
            .onChange(of: lines.last?.steps.count) { _, _ in
                if scrollBox.pinnedToBottom && !scrollBox.userDragging {
                    scrollToBottom(scroll, animated: true)
                }
            }
            .onChange(of: cachedFollowUpLineID) { _, id in
                if id != nil, scrollBox.pinnedToBottom, !scrollBox.userDragging {
                    scrollToBottom(scroll, animated: true)
                }
            }
            .onChange(of: scrollToBottomTrigger) { _, _ in
                guard !lines.isEmpty else { return }
                scrollToBottom(scroll, animated: true)
            }
            .animation(UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion), value: showScrollToBottom)
            .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: hasVisibleServerRequestCard)
            .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: hasVisibleSnoozedClarifyBar)
            .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isSending)
        }
    }

    /// LazyVStack 的高度是估出来的，第一次跳不一定到底，80ms 后补一次。
    private func jumpToBottom(_ proxy: ScrollViewProxy) {
        guard !lines.isEmpty else { return }
        DispatchQueue.main.async {
            scrollToBottom(proxy, animated: false)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            guard !lines.isEmpty, scrollBox.pinnedToBottom, !scrollBox.userDragging else { return }
            scrollToBottom(proxy, animated: false)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        scrollBox.programmaticScrollUntil = Date().addingTimeInterval(animated ? 0.45 : 0.20)
        if animated && !reduceMotion {
            withAnimation(UltronMotion.gentle) {
                proxy.scrollTo("bottom-anchor", anchor: .bottom)
            }
        } else {
            // 内容不满一屏时 .bottom 会把短对话推到下半屏，冷启动要滑一下才回到顶部；此时不指定 anchor，已在可视区内就不滚动。
            // 还没量到高度时按旧行为贴底。206 = 底部留白 146 + 顶栏约 60。
            let unmeasured = scrollBox.contentHeight == 0 || scrollBox.viewportHeight == 0
            let overflows = scrollBox.contentHeight > scrollBox.viewportHeight - 206
            proxy.scrollTo("bottom-anchor", anchor: unmeasured || overflows ? .bottom : nil)
        }
    }

    private func scrollToBottomFromOverlay() {
        scrollBox.pinnedToBottom = true
        scrollBox.programmaticScrollUntil = Date().addingTimeInterval(0.45)
        hasUnreadBelowBottom = false
        unreadBelowBottomCount = 0
        setScrollToBottomVisible(false)
        if dockCollapsedByScroll {
            setDockCollapsed(false)
        }
        scrollToBottomTrigger += 1
    }

    private func handleModernScrollGeometry(_ metrics: ScrollBottomMetrics) {
        #if DEBUG
        if PreviewScene.current == .v13GlassMorph && !scrollBox.userDragging && !scrollBox.scrollPhaseActive {
            return
        }
        #endif
        scrollBox.metrics = metrics

        if scrollBox.userDragging && !metrics.isNearBottom {
            scrollBox.pinnedToBottom = false
        } else if metrics.isNearBottom && !scrollBox.userDragging {
            scrollBox.pinnedToBottom = true
        }
        if metrics.isNearBottom && hasUnreadBelowBottom {
            hasUnreadBelowBottom = false
            unreadBelowBottomCount = 0
        }

        if selectedTab == .chat {
            updateDockForScroll(
                offsetY: CGFloat(metrics.offsetYBucket),
                distanceToBottom: CGFloat(metrics.distanceBucket),
                canScroll: metrics.canScroll,
                isUserDriven: scrollBox.userDragging && Date() >= scrollBox.programmaticScrollUntil,
                isChatTab: true
            )
        }

        if !metrics.canScroll || metrics.distanceBucket <= 48 {
            scrollDebounceTask?.cancel()
            scrollDebounceTask = nil
            if showScrollToBottom {
                setScrollToBottomVisible(false)
            }
        } else if metrics.isFarFromBottom && !showScrollToBottom && scrollDebounceTask == nil {
            if !scrollBox.userDragging && Date() < scrollBox.programmaticScrollUntil {
                return
            }
            scrollDebounceTask = Task {
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    scrollDebounceTask = nil
                    if !lines.isEmpty && scrollBox.metrics.canScroll && scrollBox.metrics.isFarFromBottom && (scrollBox.userDragging || Date() >= scrollBox.programmaticScrollUntil) {
                        setScrollToBottomVisible(true)
                    }
                }
            }
        }
    }

    private func handleHubScrollMetrics(_ metrics: HubScrollMetrics) {
        let now = Date()
        if now.timeIntervalSince(scrollBox.dockLastHubUpdateAt) > 0.22 {
            scrollBox.dockLastOffsetY = nil
            scrollBox.dockDeltaAccumulator = 0
        }
        scrollBox.dockLastHubUpdateAt = now

        let maxOffset = max(0, metrics.contentHeight - metrics.viewportHeight)
        let distanceToBottom = max(0, maxOffset - metrics.offsetY)
        let canScroll = maxOffset > 24
        updateDockForScroll(
            offsetY: max(0, metrics.offsetY),
            distanceToBottom: distanceToBottom,
            canScroll: canScroll,
            isUserDriven: true,
            isChatTab: false
        )
    }

    private func updateDockForScroll(
        offsetY: CGFloat,
        distanceToBottom: CGFloat,
        canScroll: Bool,
        isUserDriven: Bool,
        isChatTab: Bool
    ) {
        #if DEBUG
        if isPreviewMode && !scrollBox.userDragging && !scrollBox.scrollPhaseActive {
            return
        }
        #endif

        // Suspend dock scroll-morphing while keyboard focus is active.
        if typing || typingTask {
            scrollBox.dockLastOffsetY = offsetY
            scrollBox.dockDeltaAccumulator = 0
            return
        }

        if !canScroll {
            scrollBox.dockLastOffsetY = offsetY
            scrollBox.dockDeltaAccumulator = 0
            if dockCollapsedByScroll {
                setDockCollapsed(false)
            }
            return
        }

        let now = Date()

        // Chat tab: if a user-initiated flick settles back at the bottom, expand dock cleanly.
        if isChatTab
            && dockCollapsedByScroll
            && distanceToBottom <= 24
            && scrollBox.scrollPhaseActive
            && now >= scrollBox.programmaticScrollUntil
            && now >= scrollBox.dockMorphSuppressUntil {
            scrollBox.dockLastOffsetY = offsetY
            scrollBox.dockDeltaAccumulator = 0
            setDockCollapsed(false)
            return
        }

        // Tasks / Notes tabs: arriving back near top always restores the full dock.
        if !isChatTab
            && dockCollapsedByScroll
            && offsetY <= 14
            && now >= scrollBox.dockMorphSuppressUntil {
            scrollBox.dockLastOffsetY = offsetY
            scrollBox.dockDeltaAccumulator = 0
            setDockCollapsed(false)
            return
        }

        // Strict user-drag guard: never collapse or flip direction on inertia bounce or programmatic scroll.
        if now < scrollBox.dockMorphSuppressUntil || !isUserDriven {
            scrollBox.dockLastOffsetY = offsetY
            scrollBox.dockDeltaAccumulator = 0
            return
        }

        guard let prevY = scrollBox.dockLastOffsetY else {
            scrollBox.dockLastOffsetY = offsetY
            return
        }
        let delta = offsetY - prevY
        scrollBox.dockLastOffsetY = offsetY
        guard delta != 0 else { return }

        if isChatTab {
            // Back near latest messages -> expand dock
            if distanceToBottom <= 24 {
                if dockCollapsedByScroll {
                    scrollBox.dockDeltaAccumulator = 0
                    setDockCollapsed(false)
                    return
                }
                // Ignore bottom rubber-band over-scroll while resting at bottom
                if distanceToBottom <= 6 || delta > 0 {
                    scrollBox.dockDeltaAccumulator = 0
                    return
                }
            }

            // Ignore top rubber-band over-scroll jitter
            if offsetY <= 4 && delta < 0 {
                return
            }

            if (delta > 0 && scrollBox.dockDeltaAccumulator < 0) || (delta < 0 && scrollBox.dockDeltaAccumulator > 0) {
                scrollBox.dockDeltaAccumulator = 0
            }
            scrollBox.dockDeltaAccumulator += delta

            // Finger drags downward (reading older history: offsetY decreases, delta < 0) -> collapse to single-row droplet + composer
            if !dockCollapsedByScroll && scrollBox.dockDeltaAccumulator <= -24 && distanceToBottom > 48 {
                scrollBox.dockDeltaAccumulator = 0
                setDockCollapsed(true)
            }
            // Finger drags upward (returning toward latest messages: offsetY increases, delta > 0) -> expand back to 2-row dock
            else if dockCollapsedByScroll && scrollBox.dockDeltaAccumulator >= 18 {
                scrollBox.dockDeltaAccumulator = 0
                setDockCollapsed(false)
            }
        } else {
            // Tasks / Notes tabs: top-down list browsing
            if offsetY <= 14 {
                scrollBox.dockDeltaAccumulator = 0
                if dockCollapsedByScroll {
                    setDockCollapsed(false)
                }
                return
            }

            // Ignore bottom rubber-band over-scroll
            if distanceToBottom <= 6 && delta > 0 {
                return
            }

            if (delta > 0 && scrollBox.dockDeltaAccumulator < 0) || (delta < 0 && scrollBox.dockDeltaAccumulator > 0) {
                scrollBox.dockDeltaAccumulator = 0
            }
            scrollBox.dockDeltaAccumulator += delta

            // Browsing down list (offsetY increasing >= 28pt, offsetY > 28pt) -> collapse dock
            if !dockCollapsedByScroll && scrollBox.dockDeltaAccumulator >= 28 && offsetY > 28 {
                scrollBox.dockDeltaAccumulator = 0
                setDockCollapsed(true)
            }
            // Pulling back up toward top (offsetY decreasing <= -18pt) -> expand dock
            else if dockCollapsedByScroll && scrollBox.dockDeltaAccumulator <= -18 {
                scrollBox.dockDeltaAccumulator = 0
                setDockCollapsed(false)
            }
        }
    }

    private func setDockCollapsed(_ collapsed: Bool) {
        guard dockCollapsedByScroll != collapsed else { return }
        scrollBox.dockMorphSuppressUntil = Date().addingTimeInterval(0.24)
        UltronMotion.perform(UltronMotion.morph, reduceMotion: reduceMotion) {
            dockCollapsedByScroll = collapsed
        }
    }

    private func handleUserScrollDrag(_ dragging: Bool) {
        scrollBox.userDragging = dragging
        if dragging {
            scrollBox.programmaticScrollUntil = .distantPast
        } else {
            scrollBox.dockDeltaAccumulator = 0
        }
        if dragging && !scrollBox.metrics.isNearBottom {
            scrollBox.pinnedToBottom = false
        } else if !dragging && scrollBox.metrics.isNearBottom {
            scrollBox.pinnedToBottom = true
        }
    }

    private func handleLegacyBottomAppear() {
        guard !usesModernScrollTracking else { return }
        scrollBox.pinnedToBottom = true
        hasUnreadBelowBottom = false
        scrollDebounceTask?.cancel()
        scrollDebounceTask = nil
        if showScrollToBottom {
            setScrollToBottomVisible(false)
        }
    }

    private func handleLegacyBottomDisappear() {
        guard !usesModernScrollTracking, !lines.isEmpty else { return }
        scrollBox.pinnedToBottom = false
        scrollDebounceTask?.cancel()
        scrollDebounceTask = Task {
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                scrollDebounceTask = nil
                if !scrollBox.pinnedToBottom && !lines.isEmpty {
                    setScrollToBottomVisible(true)
                }
            }
        }
    }

    private func setScrollToBottomVisible(_ visible: Bool) {
        guard showScrollToBottom != visible else { return }
        UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
            showScrollToBottom = visible
        }
    }

    private func resetScrollIndicators() {
        scrollDebounceTask?.cancel()
        scrollDebounceTask = nil
        scrollBox.reset()
        showScrollToBottom = false
        hasUnreadBelowBottom = false
        timestampReveal.reset()
        if !isPreviewMode && dockCollapsedByScroll {
            setDockCollapsed(false)
        }
    }

    // MARK: - Editorial Message Rows (Claude Duet Pure Paper Flow)

    private func deliveryReceipt(
        for line: Line,
        lastUserLineID: UUID?,
        isLastLine: Bool
    ) -> DeliveryReceipt? {
        guard line.mine, let lastUserLineID, line.id == lastUserLineID else {
            return nil
        }

        if isLastLine {
            if isSending && pendingUserLineID == line.id {
                return acknowledgedUserLineID == line.id ? .read : .sending
            }
            if case .failed = syncState {
                return .needsVerification
            }
            if case .serverRunning = syncState {
                return .deliveredThinking
            }
            return nil
        }

        if acknowledgedUserLineID == line.id {
            return .read
        }
        return nil
    }

    @ViewBuilder
    private func messageRow(
        _ line: Line,
        previousLine: Line?,
        lastLineID: UUID?,
        lastUserLineID: UUID?
    ) -> some View {
        let isLatestLine = (line.id == lastLineID)
        let swipe = QuoteSwipeRow(lineID: line.id, reveal: timestampReveal, palette: palette)

        if line.mine {
            userMessageRow(line, lastUserLineID: lastUserLineID, isLastLine: isLatestLine)
                .modifier(swipe)
        } else {
            assistantMessageRow(line, previousLine: previousLine, isLatestLine: isLatestLine)
                .modifier(swipe)
        }
    }

    private func swipeTime(_ line: Line, shift: CGFloat) -> SwipeTimeLabel {
        SwipeTimeLabel(
            text: line.at.map(Self.shortTimeFormatter.string(from:)),
            shift: shift,
            reveal: timestampReveal,
            palette: palette
        )
    }

    private func userMessageRow(_ line: Line, lastUserLineID: UUID?, isLastLine: Bool) -> some View {
        let receipt = deliveryReceipt(for: line, lastUserLineID: lastUserLineID, isLastLine: isLastLine)
        let memo = UltronMessageMemo.userPayload(for: line.text, splitQuote: Self.splitQuotedReply)
        let parsed = memo.parsed
        let quotedText = memo.quote
        let displayBody = memo.displayBody
        let bubbleFill = activeUserBubbleBackground
        let bubbleBorder = palette.isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.02)
        let hasAttachments = !parsed.attachments.isEmpty
        let isContextExpanded = expandedContextLineIDs.contains(line.id)
        let reaction = reactionStore.reaction(sessionID: activeSessionID, isMine: true, text: line.text)
        let isLongPressed = (longPressTarget?.line.id == line.id)

        return VStack(alignment: .trailing, spacing: 5) {
            if let quotedText {
                quotedReplyPreviewHeader(quotedText)
                    .padding(.leading, 44)
                    .padding(.trailing, 4)
            }

            HStack {
                Spacer(minLength: 48)
                Text(verbatim: displayBody)
                    .font(.callout)
                    .lineSpacing(1.5)
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .modifier(SendFlightStretch(active: line.id == sendFlightLineID && !reduceMotion) {
                        sendFlightLineID = nil
                    })
                    .background(
                        bubbleFill,
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                    )
                    .background(RowFrameObserver(lineID: line.id, registry: rowFrameRegistry))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(bubbleBorder, lineWidth: 0.6)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if let reaction {
                            MessageReactionBadge(emoji: reaction, palette: palette) {
                                toggleReaction(emoji: reaction, for: line, cleanDisplayText: displayBody)
                            }
                            .offset(x: -8, y: 12)
                            .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .opacity(isLongPressed ? 0 : 1)
                    #if os(iOS)
                    .modifier(BubbleLongPressModifier(
                        enabled: !isReplyFocusActive && !showHistory && longPressTarget == nil,
                        reduceMotion: reduceMotion
                    ) {
                        openLongPressForUserLine(
                            line,
                            displayBody: displayBody,
                            hasRawCopy: hasAttachments || quotedText != nil
                        )
                    })
                    #else
                    .contextMenu {
                        Button {
                            MessageBody.copy(displayBody)
                            showToast("消息已复制")
                        } label: {
                            Label("复制消息", systemImage: "doc.on.doc")
                        }

                        if hasAttachments || quotedText != nil {
                            Button {
                                MessageBody.copy(line.text)
                                showToast("完整原文已复制")
                            } label: {
                                Label("复制完整发送原文", systemImage: "doc.plaintext")
                            }
                        }

                        Button {
                            beginReplyQuote(for: line)
                        } label: {
                            Label("引用回复", systemImage: "arrowshape.turn.up.left")
                        }
                    }
                    #endif
            }
            .padding(.bottom, reaction != nil ? 12 : 0)
            .modifier(swipeTime(line, shift: 52))

            if hasAttachments {
                userContextAttachmentDisclosure(
                    lineID: line.id,
                    summaryLabel: parsed.summaryLabel ?? "已附带端侧上下文",
                    attachments: parsed.attachments,
                    expanded: isContextExpanded
                )
            }

            if let receipt {
                deliveryReceiptLabel(
                    receipt,
                    holdsDot: line.id == pendingThinkingLineID && line.id != thinkingHandedOffLineID
                )
                    .padding(.trailing, 8)
                    .transition(.opacity)
            }
        }
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: receipt)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isContextExpanded)
        .animation(UltronMotion.resolve(ChatInteractionMotion.reactionPop, reduceMotion: reduceMotion), value: reaction)
    }

    private func quotedReplyPreviewHeader(_ quoteText: String) -> some View {
        HStack(alignment: .bottom, spacing: 0) {
            Spacer(minLength: 0)

            Text(verbatim: quoteText)
                .font(.caption)
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(
                    palette.surfaceSoft.opacity(palette.isDark ? 0.78 : 0.92),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(palette.hairline.opacity(0.8), lineWidth: 0.6)
                )

            // Fine Duet-style right-angle connector ┐ linking quote card down into the user bubble
            QuoteElbowConnector()
                .stroke(
                    palette.tertiaryInk.opacity(palette.isDark ? 0.45 : 0.36),
                    style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 14, height: 18)
                .offset(y: 6)
                .padding(.trailing, 12)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("引用消息：\(quoteText)")
    }

    private func userContextAttachmentDisclosure(
        lineID: UUID,
        summaryLabel: String,
        attachments: [StructuredUserMessage.Attachment],
        expanded: Bool
    ) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    if expanded {
                        expandedContextLineIDs.remove(lineID)
                    } else {
                        expandedContextLineIDs.insert(lineID)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryInk)

                    Text(verbatim: summaryLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.horizontal, 10.5)
                .padding(.vertical, 5.5)
                .background(
                    palette.surfaceSoft.opacity(palette.isDark ? 0.66 : 0.84),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .stroke(palette.hairline.opacity(0.82), lineWidth: 0.65)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(summaryLabel)
            .accessibilityHint(expanded ? "轻点收起附带的端侧上下文" : "轻点展开查看附带的脱敏明文")

            if expanded {
                HStack {
                    Spacer(minLength: 36)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(attachments.enumerated()), id: \.element.id) { idx, item in
                            if idx > 0 {
                                Rectangle()
                                    .fill(palette.hairline)
                                    .frame(height: 0.5)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: item.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(palette.ink.opacity(0.84))
                                Text(verbatim: item.body)
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryInk)
                                    .lineSpacing(3.5)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .background(
                        palette.codeSurface,
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .stroke(palette.hairline.opacity(0.85), lineWidth: 0.7)
                    )
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private func assistantMessageRow(
        _ line: Line,
        previousLine: Line?,
        isLatestLine: Bool
    ) -> some View {
        let streamingThis = isSending && isLatestLine
        let hasSteps = !line.steps.isEmpty
        let assistantMemo = UltronMessageMemo.assistantPayload(
            for: line.id,
            text: line.text,
            isStreaming: streamingThis
        )
        let split = assistantMemo.split
        let prevUserMemo: UltronMessageMemo.ParsedUserPayload? = (previousLine?.mine == true)
            ? UltronMessageMemo.userPayload(for: previousLine!.text, splitQuote: Self.splitQuotedReply)
            : nil
        let revisionHeader = resolveRevisionThreadHeader(
            for: line,
            request: prevUserMemo?.revisionRequest,
            isStreaming: streamingThis
        )
        let taskHeader = (revisionHeader == nil)
            ? resolveTaskThreadHeader(for: line, request: prevUserMemo?.taskDispatch)
            : nil

        let ownedDocs: [UltronDocument] = streamingThis
            ? []
            : ownedDocumentsForAssistantLine(line, expectedCount: max(1, split.completedDocs.count))
        let revisionDoc: UltronDocument? = (revisionHeader != nil && !streamingThis)
            ? revisionHeader?.document
            : nil
        let chipDocs: [UltronDocument] = {
            if !ownedDocs.isEmpty { return ownedDocs }
            if let revisionDoc { return [revisionDoc] }
            return []
        }()
        let linkedTasks: [UltronTask] = {
            var items = linkedTasksForDocuments(chipDocs)
            if chipDocs.isEmpty,
               let threadTask = taskHeader?.task,
               !items.contains(where: { $0.id == threadTask.id }) {
                items.append(threadTask)
            }
            return items
        }()
        let cleanProse = split.prose.trimmingCharacters(in: .whitespacesAndNewlines)
        let assistantActions: [AssistantAction] = streamingThis ? [] : assistantMemo.actions
        let showBubbleContent = !cleanProse.isEmpty
            || split.streamingDoc != nil
            || !chipDocs.isEmpty
            || !linkedTasks.isEmpty
        let showHeuristicBanner = isLatestLine
            && !streamingThis
            && !isSending
            && !split.hasAnyDocumentMarkup
            && chipDocs.isEmpty
            && !dismissedCandidateLineIDs.contains(line.id)
        let heuristicCandidate = showHeuristicBanner ? assistantMemo.heuristicCandidate : nil
        let showFollowUps = isLatestLine
            && !streamingThis
            && !isSending
            && pendingServerRequests.isEmpty
            && trimmed.isEmpty
            && !typing
            && !isVoiceActive
            && cachedFollowUpLineID == line.id
            && !cachedFollowUpChips.isEmpty
        let followUps: [FollowUpChip] = showFollowUps ? cachedFollowUpChips : []
        let reaction = reactionStore.reaction(sessionID: activeSessionID, isMine: false, text: line.text)
        let isLongPressed = (longPressTarget?.line.id == line.id)
        let reactionExcerptSource: String = cleanProse.isEmpty
            ? (chipDocs.first?.title ?? assistantMemo.displayText)
            : cleanProse

        let bubbles = ReplyBubbles.split(cleanProse)

        VStack(alignment: .leading, spacing: 10) {
            if let rev = revisionHeader {
                documentThreadHeader(
                    title: rev.title,
                    statusSuffix: rev.statusSuffix,
                    onTap: {
                        if let doc = rev.document {
                            openDocumentSheet(doc)
                        }
                    }
                )
            } else if let taskHead = taskHeader {
                taskThreadHeader(
                    title: taskHead.title,
                    statusSuffix: taskHead.statusSuffix,
                    task: taskHead.task,
                    onTap: {
                        if let task = taskHead.task {
                            openLinkedTask(task)
                        } else {
                            selectTab(.today)
                        }
                    }
                )
            }

            if hasSteps {
                activityLineageCapsule(for: line, isActive: streamingThis)
            }

            if showBubbleContent {
                VStack(alignment: .leading, spacing: 6) {
                // 每段按序号固定身份，新段落出现时旧气泡不换内容（否则动画里两段重叠）
                ForEach(0..<max(bubbles.count, 1), id: \.self) { index in
                let isLastBubble = index >= bubbles.count - 1
                VStack(alignment: .leading, spacing: 10) {
                    if isLastBubble && !streamingThis && chipDocs.isEmpty && !linkedTasks.isEmpty {
                        FlowChipLayout(horizontalSpacing: 10, verticalSpacing: 6) {
                            ForEach(linkedTasks) { task in
                                inlineTaskLinkChip(task: task)
                            }
                        }
                    }

                    if bubbles.indices.contains(index) {
                        AssistantBubbleContent(
                            text: bubbles[index],
                            palette: palette,
                            showCopyFeedback: { showToast($0) }
                        )
                        .equatable()
                    } else if !chipDocs.isEmpty && !streamingThis {
                        Text("已为你整理为协作文档，轻点下方即可查阅与勾选。")
                            .font(.subheadline)
                            .foregroundStyle(palette.secondaryInk)
                    }

                    if isLastBubble, streamingThis, let streamingDoc = split.streamingDoc {
                        StreamingDocumentPillView(
                            title: streamingDoc.title,
                            kind: streamingDoc.kind,
                            palette: palette
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
                    }

                    if isLastBubble && !streamingThis && !chipDocs.isEmpty {
                        FlowChipLayout(horizontalSpacing: 12, verticalSpacing: 6) {
                            ForEach(linkedTasks) { task in
                                inlineTaskLinkChip(task: task)
                            }
                            ForEach(chipDocs) { doc in
                                let zoomID = "chat-\(line.id.uuidString)-\(doc.id.uuidString)"
                                InlineDocumentChipView(document: doc, palette: palette) {
                                    openDocumentSheet(doc, zoomSourceID: zoomID)
                                }
                                .ultronZoomSource(id: zoomID, in: documentZoomNS, cornerRadius: 8)
                            }
                        }
                    }
                }
                .modifier(AssistantBubbleSurface(palette: palette))
                .modifier(swipeTime(line, shift: 64))
                }
                }
                .background(RowFrameObserver(lineID: line.id, registry: rowFrameRegistry))
                .overlay(alignment: .bottomLeading) {
                    if let reaction {
                        MessageReactionBadge(emoji: reaction, palette: palette) {
                            toggleReaction(emoji: reaction, for: line, cleanDisplayText: reactionExcerptSource)
                        }
                        .offset(x: 10, y: 12)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .opacity(isLongPressed ? 0 : 1)
                #if os(iOS)
                .modifier(BubbleLongPressModifier(
                    enabled: !isReplyFocusActive && !showHistory && longPressTarget == nil,
                    reduceMotion: reduceMotion
                ) {
                    openLongPressForAssistantLine(
                        line,
                        split: split,
                        existingDoc: chipDocs.first,
                        isLatestLine: isLatestLine,
                        reactionExcerptSource: reactionExcerptSource
                    )
                })
                #else
                .contextMenu {
                    Button {
                        let copyable = formattedCopyText(for: line, split: split)
                        MessageBody.copy(copyable)
                        showToast("消息已复制")
                    } label: {
                        Label("复制整条消息", systemImage: "doc.on.doc")
                    }

                    Button {
                        beginReplyQuote(for: line)
                    } label: {
                        Label("引用回复", systemImage: "arrowshape.turn.up.left")
                    }

                    Divider()

                    Button {
                        promoteOrOpenAssistantLineDocument(line, existingDoc: chipDocs.first)
                    } label: {
                        Label(
                            chipDocs.first != nil ? "打开协作文档" : "收进协作文档",
                            systemImage: chipDocs.first != nil ? "doc.text" : "doc.badge.plus"
                        )
                    }

                    Button {
                        condenseAssistantReply(line, isLatest: isLatestLine)
                    } label: {
                        Label("精简重述", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    .disabled(isSending || probing || syncState.isForegroundSyncing)

                    Button {
                        createTaskFromAssistantReply(line, status: .active)
                    } label: {
                        Label("转为任务", systemImage: "checklist")
                    }

                    Button {
                        createTaskFromAssistantReply(line, status: .awaitingReview)
                    } label: {
                        Label("标记待审阅", systemImage: "clock.badge.questionmark")
                    }
                }
                #endif
                .padding(.trailing, 12)
                .padding(.bottom, reaction != nil ? 12 : 0)
            }

            if streamingThis {
                TypingIndicatorBubble(palette: palette)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .offset(y: 4))
                    )
            }

            if !assistantActions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(assistantActions) { action in
                        // Keyed by the whole reply so a later identical request gets its own card.
                        let stateKey = AssistantActions.storageKey(
                            sessionID: activeSessionID,
                            rawBlock: assistantMemo.displayText + "\n" + action.rawBlock
                        )
                        let matchedTitle: String? = {
                            if case .createReminder = action.kind { return nil }
                            let title = action.title
                            return AssistantActions.matchReminder(
                                title: title,
                                in: (contextBridge.snapshot?.pendingReminders ?? []).map(ReminderActionItem.init)
                            )?.title
                        }()
                        ReminderActionCardView(
                            action: action,
                            matchedTitle: matchedTitle,
                            status: reminderActionStates.status(forKey: stateKey),
                            isExecuting: executingReminderActionKey == stateKey,
                            palette: palette,
                            onConfirm: {
                                executeReminderAction(action, stateKey: stateKey)
                            },
                            onIgnore: {
                                ignoreReminderAction(stateKey: stateKey)
                            }
                        )
                    }
                }
                .padding(.trailing, 12)
            }

            if let candidate = heuristicCandidate {
                DocumentCandidateBannerView(
                    title: candidate.title,
                    kind: candidate.kind,
                    palette: palette
                ) {
                    promoteAssistantLineToDocument(line, draft: candidate, openImmediately: true)
                }
                .padding(.trailing, 12)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .opacity.combined(with: .offset(y: 4))
                )
            }

            if !followUps.isEmpty {
                followUpChipsRow(followUps, sourceLine: line)
                    .padding(.top, 1)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .offset(y: 4))
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: showFollowUps)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: heuristicCandidate != nil)
        .animation(UltronMotion.resolve(ChatInteractionMotion.reactionPop, reduceMotion: reduceMotion), value: reaction)
    }

    private func toggleReaction(emoji: String, for line: Line, cleanDisplayText: String) {
        Haptics.selection()
        UltronMotion.perform(ChatInteractionMotion.reactionPop, reduceMotion: reduceMotion) {
            _ = reactionStore.toggleReaction(
                emoji: emoji,
                sessionID: activeSessionID,
                isMine: line.mine,
                rawText: line.text,
                cleanDisplayText: cleanDisplayText
            )
        }
    }

    #if os(iOS)
    /// Standalone bubble replica used by Reply Focus Mode and the custom Long-Press overlay.
    @ViewBuilder
    private func standaloneBubbleView(for line: Line) -> some View {
        if line.mine {
            let memo = UltronMessageMemo.userPayload(for: line.text, splitQuote: Self.splitQuotedReply)
            let bubbleBorder = palette.isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.02)
            Text(verbatim: memo.displayBody)
                .font(.callout)
                .lineSpacing(1.5)
                .foregroundStyle(palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    activeUserBubbleBackground,
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(bubbleBorder, lineWidth: 0.6)
                )
        } else {
            let assistantMemo = UltronMessageMemo.assistantPayload(
                for: line.id,
                text: line.text,
                isStreaming: false
            )
            let split = assistantMemo.split
            let cleanProse = split.prose.trimmingCharacters(in: .whitespacesAndNewlines)
            let ownedDocs = ownedDocumentsForAssistantLine(line, expectedCount: max(1, split.completedDocs.count))
            VStack(alignment: .leading, spacing: 10) {
                if !cleanProse.isEmpty {
                    AssistantBubbleContent(
                        text: cleanProse,
                        palette: palette,
                        showCopyFeedback: { showToast($0) }
                    )
                    .equatable()
                } else if !ownedDocs.isEmpty {
                    Text("已为你整理为协作文档，轻点下方即可查阅与勾选。")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                } else {
                    Text(verbatim: assistantMemo.displayText)
                        .font(.callout)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                palette.aiBubbleSurface,
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.aiBubbleBorder, lineWidth: 0.6)
            )
        }
    }

    private func exitReplyFocusMode() {
        Haptics.soft()
        typing = false
        UltronMotion.perform(ChatInteractionMotion.replyFocus, reduceMotion: reduceMotion) {
            activeReplyQuote = nil
        }
    }

    private func openLongPressForUserLine(_ line: Line, displayBody: String, hasRawCopy: Bool) {
        guard !timestampReveal.isDragging,
              !drawerMotion.isDragging,
              !scrollBox.userDragging,
              !showHistory,
              !isReplyFocusActive,
              longPressTarget == nil else { return }
        Haptics.tap()
        typing = false
        let frame = rowFrameRegistry.frame(for: line.id) ?? .zero
        let currentReaction = reactionStore.reaction(sessionID: activeSessionID, isMine: true, text: line.text)
        let config = MessageLongPressConfig(
            lineID: line.id,
            isMine: true,
            initialFrame: frame,
            currentReaction: currentReaction,
            copyText: displayBody,
            selectText: displayBody,
            shareText: displayBody,
            rawCopyText: hasRawCopy ? line.text : nil,
            hasExistingDocument: false,
            canCondense: false
        )
        longPressTarget = MessageLongPressTarget(
            line: line,
            config: config,
            existingDoc: nil,
            isLatestLine: false,
            reactionExcerptSource: displayBody
        )
    }

    private func openLongPressForAssistantLine(
        _ line: Line,
        split: DocumentStreamSplitter.SplitResult,
        existingDoc: UltronDocument?,
        isLatestLine: Bool,
        reactionExcerptSource: String
    ) {
        guard !timestampReveal.isDragging,
              !drawerMotion.isDragging,
              !scrollBox.userDragging,
              !showHistory,
              !isReplyFocusActive,
              longPressTarget == nil else { return }
        Haptics.tap()
        typing = false
        let copyable = formattedCopyText(for: line, split: split)
        let frame = rowFrameRegistry.frame(for: line.id) ?? .zero
        let currentReaction = reactionStore.reaction(sessionID: activeSessionID, isMine: false, text: line.text)
        let config = MessageLongPressConfig(
            lineID: line.id,
            isMine: false,
            initialFrame: frame,
            currentReaction: currentReaction,
            copyText: copyable,
            selectText: copyable,
            shareText: copyable,
            rawCopyText: nil,
            hasExistingDocument: existingDoc != nil,
            canCondense: !(isSending || probing || syncState.isForegroundSyncing)
        )
        longPressTarget = MessageLongPressTarget(
            line: line,
            config: config,
            existingDoc: existingDoc,
            isLatestLine: isLatestLine,
            reactionExcerptSource: reactionExcerptSource
        )
    }
    #endif

    private func inlineTaskLinkChip(task: UltronTask) -> some View {
        let isResolved = (task.status == .resolved)
        let isRunning = runningTaskIDs.contains(task.id)
        let hasPendingInput = pendingInputTaskIDs.contains(task.id)
        let isAwaiting = (task.status == .awaitingReview)
        let textColor = isResolved ? palette.ink : palette.duetLinkBlue
        let indicatorState = TaskIndicatorState.resolve(
            for: task,
            isRunning: isRunning,
            hasPendingInputRequest: hasPendingInput
        )
        let a11yLabel: String = {
            if isResolved { return "已完成任务：\(task.trimmedTitle)" }
            if hasPendingInput { return "需要您输入的任务：\(task.trimmedTitle)" }
            if isRunning { return "进行中的任务：\(task.trimmedTitle)" }
            return "关联任务：\(task.trimmedTitle)"
        }()

        return Button {
            openLinkedTask(task)
        } label: {
            HStack(spacing: 4.5) {
                if isRunning || hasPendingInput {
                    TaskStatusIndicatorView(
                        state: indicatorState,
                        size: .inline,
                        palette: palette,
                        isActive: selectedTab == .chat,
                        phaseSeed: task.id.hashValue
                    )
                } else {
                    Image(systemName: isResolved ? "checkmark" : "circle")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(textColor)
                }

                Text(verbatim: task.trimmedTitle)
                    .font(.subheadline)
                    .foregroundStyle(textColor)
                    .underline(true, color: textColor.opacity(isResolved ? 0.65 : 0.62))
                    .lineLimit(1)

                if isAwaiting && !isRunning && !hasPendingInput {
                    Circle()
                        .fill(Color.vermilion)
                        .frame(width: 5.5, height: 5.5)
                        .padding(.leading, 1)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel(a11yLabel)
    }

    private func documentThreadHeader(
        title: String,
        statusSuffix: String?,
        onTap: @escaping () -> Void
    ) -> some View {
        let label = (statusSuffix?.isEmpty == false) ? "\(title) · \(statusSuffix!)" : title
        return Button(action: onTap) {
            HStack(alignment: .bottom, spacing: 6) {
                ThreadElbowConnector()
                    .stroke(
                        palette.tertiaryInk.opacity(palette.isDark ? 0.45 : 0.40),
                        style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: 14, height: 15)
                    .offset(y: 4)

                HStack(spacing: 5) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(palette.secondaryInk)

                    Text(verbatim: label)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)
                }
                .padding(.bottom, 1)
            }
            .padding(.leading, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel("文档线程：\(label)")
    }

    private func taskThreadHeader(
        title: String,
        statusSuffix: String?,
        task: UltronTask?,
        onTap: @escaping () -> Void
    ) -> some View {
        let label = (statusSuffix?.isEmpty == false) ? "\(title) · \(statusSuffix!)" : title
        let isResolved = task?.status == .resolved
        let isRunning = task.map { runningTaskIDs.contains($0.id) } ?? false
        let hasPendingInput = task.map { pendingInputTaskIDs.contains($0.id) } ?? false
        return Button(action: onTap) {
            HStack(alignment: .bottom, spacing: 6) {
                ThreadElbowConnector()
                    .stroke(
                        palette.tertiaryInk.opacity(palette.isDark ? 0.45 : 0.40),
                        style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: 14, height: 15)
                    .offset(y: 4)

                HStack(spacing: 5) {
                    if let task, isRunning || hasPendingInput {
                        TaskStatusIndicatorView(
                            state: TaskIndicatorState.resolve(
                                for: task,
                                isRunning: isRunning,
                                hasPendingInputRequest: hasPendingInput
                            ),
                            size: .inline,
                            palette: palette,
                            isActive: selectedTab == .chat,
                            phaseSeed: task.id.hashValue
                        )
                    } else {
                        Image(systemName: isResolved ? "checkmark" : "circle")
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(palette.secondaryInk)
                    }

                    Text(verbatim: label)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)
                }
                .padding(.bottom, 1)
            }
            .padding(.leading, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel("任务线程：\(label)")
    }

    private func followUpChipsRow(_ chips: [FollowUpChip], sourceLine: Line?) -> some View {
        FlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(chips) { chip in
                Button {
                    handleFollowUpChip(chip, sourceLine: sourceLine)
                } label: {
                    HStack(spacing: 5.5) {
                        Text("↳")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.ink)
                        Text(verbatim: chip.label)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(palette.surface, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(
                                palette.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.09),
                                lineWidth: 0.75
                            )
                    )
                    .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel("快捷跟进：\(chip.label)")
            }
        }
    }

    private func activityPhaseSummary(for steps: [ActivityStep], isActive: Bool) -> String {
        var phases: [String] = []
        for step in steps {
            let phase = concisePhaseLabel(for: step.title, active: isActive && step.state == .running)
            if phases.last != phase {
                phases.append(phase)
            }
        }
        let compact = Array(phases.prefix(3))
        if compact.isEmpty {
            return isActive ? "处理中 · 已执行 \(steps.count) 步" : "已参考 \(steps.count) 项步骤"
        }
        let chain = compact.joined(separator: " → ")
        if isActive {
            return chain
        }
        return steps.count > 1 ? "\(chain) · \(steps.count) 步" : chain
    }

    private func concisePhaseLabel(for rawTitle: String, active: Bool) -> String {
        let t = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let suffix = active ? "中" : ""
        if ["查", "搜", "读", "获取", "检索", "日历", "提醒", "健康", "search", "read", "fetch", "list"].contains(where: { t.contains($0) }) {
            return "查阅\(suffix)"
        }
        if ["核对", "校验", "分析", "对比", "偏好", "规则", "check", "verify", "analy"].contains(where: { t.contains($0) }) {
            return "核对\(suffix)"
        }
        if ["整理", "生成", "总结", "草稿", "编写", "规划", "梳理", "draft", "summar", "plan"].contains(where: { t.contains($0) }) {
            return "整理\(suffix)"
        }
        if ["写", "保存", "归档", "创建", "执行", "运行", "write", "save", "run", "exec"].contains(where: { t.contains($0) }) {
            return "执行\(suffix)"
        }
        return active ? "处理中" : "已处理"
    }

    private func activityLineageCapsule(for line: Line, isActive: Bool) -> some View {
        let expanded = expandedLineageLineIDs.contains(line.id)
        let steps = line.steps
        let count = steps.count
        let hasFailed = steps.contains { $0.state == .failed }
        let hasPendingPause = !isActive && steps.contains { $0.state == .running }
        let summaryLabel = activityPhaseSummary(for: steps, isActive: isActive)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    if expanded {
                        expandedLineageLineIDs.remove(line.id)
                    } else {
                        expandedLineageLineIDs.insert(line.id)
                    }
                }
            } label: {
                HStack(spacing: 6.5) {
                    if isActive {
                        PulseDot(color: .vermilion, size: 4.5, active: true)
                            .frame(width: 11, height: 11)
                    } else if hasFailed || hasPendingPause {
                        Image(systemName: hasFailed ? "exclamationmark.circle.fill" : "clock.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.amberWarm)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.jade)
                    }

                    Text(summaryLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isActive ? palette.ink : palette.secondaryInk)
                        .contentTransition(.numericText(value: Double(count)))
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.horizontal, 11.5)
                .padding(.vertical, 6.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(summaryLabel)
            .accessibilityHint(expanded ? "轻点收起执行步骤" : "轻点展开执行步骤")

            if expanded {
                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 0.5)
                    .padding(.horizontal, 11.5)

                VStack(alignment: .leading, spacing: 8.5) {
                    ForEach(steps) { step in
                        HStack(alignment: .top, spacing: 8) {
                            activityStepStateIcon(step.state, isActive: isActive)
                                .frame(width: 14, height: 15, alignment: .center)
                                .padding(.top, 0.5)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: step.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.ink.opacity(0.92))
                                    .fixedSize(horizontal: false, vertical: true)

                                if let detail = step.detail, !detail.isEmpty {
                                    Text(verbatim: detail)
                                        .font(.caption2)
                                        .foregroundStyle(palette.secondaryInk)
                                        .lineSpacing(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: expanded ? .infinity : nil, alignment: .leading)
        .background(
            palette.surfaceSoft.opacity(palette.isDark ? 0.68 : 0.80),
            in: RoundedRectangle(cornerRadius: expanded ? 16 : 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: expanded ? 16 : 18, style: .continuous)
                .stroke(palette.hairline.opacity(0.85), lineWidth: 0.7)
        )
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: expanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: steps)
    }

    @ViewBuilder
    private func activityStepStateIcon(_ state: ActivityStep.State, isActive: Bool) -> some View {
        switch state {
        case .running:
            if isActive {
                PulseDot(color: .vermilion, size: 4, active: true)
            } else {
                Image(systemName: "clock.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.amberWarm)
            }
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.jade)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.amberWarm)
        }
    }

    @ViewBuilder
    private func deliveryReceiptLabel(_ receipt: DeliveryReceipt, holdsDot: Bool) -> some View {
        Group {
            switch receipt {
            case .sending, .read:
                HStack(spacing: 2) {
                    if holdsDot {
                        PulseDot(color: .clay, size: 5)
                            .matchedGeometryEffect(id: "thinking-dot", in: thinkingDotNS)
                    }
                    if receipt == .read {
                        ReadBylineText(palette: palette)
                    } else {
                        Text("发送中…")
                    }
                }
                .foregroundStyle(palette.tertiaryInk)
            case .deliveredThinking:
                HStack(spacing: 4) {
                    PulseDot(color: .vermilion, size: 5, active: true)
                    Text("已送达 · 思考中")
                }
                .foregroundStyle(palette.tertiaryInk)
            case .needsVerification:
                HStack(spacing: 3.5) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: 9.5, weight: .medium))
                    Text("待核对")
                }
                .foregroundStyle(Color.amberWarm)
            }
        }
        .font(.caption2)
        .contentTransition(.opacity)
    }

    private func conversationDateDivider(_ label: String) -> some View {
        Text(label)
            .font(.caption2.weight(.medium))
            .foregroundStyle(palette.tertiaryInk)
            .tracking(0.4)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
            .padding(.bottom, 2)
            .accessibilityLabel("对话日期：\(label)")
    }

    private var newReplyWavyDivider: some View {
        HStack(spacing: 12) {
            WavyLineShape(amplitude: 1.4, wavelength: 14)
                .stroke(
                    palette.duetWaveTint,
                    style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
                )
                .frame(height: 6)

            Text("新回复")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.vermilion.opacity(palette.isDark ? 0.88 : 0.78))
                .fixedSize()

            WavyLineShape(amplitude: 1.4, wavelength: 14)
                .stroke(
                    palette.duetWaveTint,
                    style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
                )
                .frame(height: 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("以下为新回复")
    }

    private var thinkingIndicator: some View {
        ThinkingCapsuleView(palette: palette, dotNamespace: thinkingDotNS)
    }

    /// 发出后还没有任何回复的那条消息。
    private var pendingThinkingLineID: UUID? {
        isSending && lines.last?.mine == true ? lines.last?.id : nil
    }

    private var acknowledgedThinkingLineID: UUID? {
        pendingThinkingLineID == acknowledgedUserLineID ? pendingThinkingLineID : nil
    }

    private var serverRunningIndicator: some View {
        TypingIndicatorBubble(palette: palette)
            .padding(.top, 2)
    }

    // MARK: - Distinct Empty / Skeleton Syncing / Disconnected / Confirmed-Empty Canvas

    @ViewBuilder
    private var emptyOrStateCanvas: some View {
        switch syncState {
        case .syncing(let silent) where !silent:
            ConversationSkeletonView(palette: palette)
                .transition(.opacity)

        case .failed(let failure):
            VStack(spacing: 18) {
                Image(systemName: failureIcon(failure))
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(Color.amberWarm)

                VStack(spacing: 6) {
                    Text(failureTitle(failure))
                        .font(.system(size: 21, weight: .medium, design: .serif))
                        .foregroundStyle(palette.ink)
                    Text(failureDetail(failure))
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryInk)
                        .multilineTextAlignment(.center)
                        .lineSpacing(4)
                        .frame(maxWidth: 300)
                }

                HStack(spacing: 10) {
                    switch failure {
                    case .authExpired:
                        Button {
                            Haptics.tap()
                            openSettings(destination: .accountAndNetwork)
                        } label: {
                            Text("重新登录")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 11)
                                .background(Color.vermilion, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle())

                    case .mtlsNotConfigured:
                        Button {
                            Haptics.tap()
                            openSettings(destination: .accountAndNetwork)
                        } label: {
                            Text("去配置连接")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 11)
                                .background(Color.vermilion, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle())

                    case .network, .invalidResponse, .approvalUnsupported:
                        if activeSessionID != nil {
                            Button {
                                Haptics.tap()
                                restore()
                            } label: {
                                Label("重试同步", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 11)
                                    .background(Color.vermilion, in: Capsule())
                            }
                            .buttonStyle(PressScaleStyle())
                        }

                        Button {
                            Haptics.tap()
                            openSettings(destination: .accountAndNetwork)
                        } label: {
                            Text("检查连接")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(activeSessionID == nil ? Color.white : palette.ink)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .background(
                                    activeSessionID == nil ? Color.vermilion : palette.surface,
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            activeSessionID == nil ? Color.clear : palette.hairline,
                                            lineWidth: 0.8
                                        )
                                )
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.top, 4)

                Button("或者回到「全部」频道", action: selectPrimaryChannelFromDrawer)
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
                    .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 96)

        default:
            if let pending = pendingChannel {
                pendingChannelCanvas(pending)
            } else if live && confirmedEmpty && (activeSessionID != nil || isPreviewMode) {
                confirmedEmptyCanvas
            } else {
                welcomeHomeView
            }
        }
    }

    @ViewBuilder
    private var confirmedEmptyCanvas: some View {
        if let custom = activeCustomChannelAppearance {
            let starters = FollowUpEngine.starterChips(for: activeChannelProfile, isPrimary: false)
            VStack(spacing: 18) {
                ChannelIconBadge(
                    icon: custom.icon,
                    tint: custom.tint,
                    size: 64,
                    emphasized: true,
                    isCircular: true,
                    useBubbleWash: true
                )

                VStack(spacing: 6) {
                    Text(verbatim: custom.name)
                        .font(.system(size: 25, weight: .semibold, design: .serif))
                        .foregroundStyle(palette.ink)
                        .multilineTextAlignment(.center)

                    Text("独立主题空间 · 已共享全局记忆与规则")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryInk)
                        .multilineTextAlignment(.center)
                }

                if !starters.isEmpty {
                    starterChipsRow(starters, centered: true)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 56)
        } else {
            let starters = FollowUpEngine.starterChips(for: nil, isPrimary: true)
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text(todayLabel)
                        Text("·")
                        Text("日常与全局")
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.tertiaryInk)

                    Text(greeting)
                        .font(.system(size: 33, weight: .semibold, design: .serif))
                        .foregroundStyle(palette.ink)

                    Text(isEveningHour ? "今晚想慢慢聊点什么？" : "今天想一起处理什么？")
                        .font(.system(size: 22, weight: .regular, design: .serif))
                        .foregroundStyle(palette.secondaryInk)
                }

                if !starters.isEmpty {
                    starterChipsRow(starters, centered: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 44)
        }
    }

    private func starterChipsRow(_ chips: [FollowUpChip], centered: Bool) -> some View {
        let limited = Array(chips.prefix(2))
        return Group {
            if centered {
                VStack(spacing: 8) {
                    FlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(limited) { chip in
                            starterChipButton(chip)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
            } else {
                FlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(limited) { chip in
                        starterChipButton(chip)
                    }
                }
            }
        }
    }

    private func starterChipButton(_ chip: FollowUpChip) -> some View {
        Button {
            handleFollowUpChip(chip, sourceLine: nil)
        } label: {
            HStack(spacing: 5.5) {
                Text("↳")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.tertiaryInk)
                Text(verbatim: chip.label)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.ink.opacity(0.88))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12.5)
            .padding(.vertical, 8)
            .background(palette.surface, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(palette.hairline, lineWidth: 0.75)
            )
            .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(chip.label)
    }

    private func pendingChannelCanvas(_ pending: PendingChannel) -> some View {
        let accent = pending.tint.foreground(for: theme)
        let hasNote = !pending.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let previewProfile = ChannelProfile(
            id: "pending",
            name: pending.name,
            icon: pending.icon,
            tint: pending.tint,
            note: pending.note,
            isPrimary: pending.isPrimary,
            defaultTone: pending.defaultTone,
            channelRules: pending.channelRules
        )
        let starters = FollowUpEngine.starterChips(for: previewProfile, isPrimary: pending.isPrimary)

        return VStack(spacing: 20) {
            VStack(spacing: 14) {
                ChannelIconBadge(
                    icon: pending.icon,
                    tint: pending.tint,
                    size: 64,
                    emphasized: true,
                    isCircular: true,
                    useBubbleWash: true
                )
                .shadow(
                    color: accent.opacity(palette.isDark ? 0.24 : 0.14),
                    radius: 16,
                    x: 0,
                    y: 6
                )

                VStack(spacing: 6) {
                    Text(verbatim: pending.name)
                        .font(.system(size: 26, weight: .semibold, design: .serif))
                        .foregroundStyle(palette.ink)
                        .multilineTextAlignment(.center)

                    if pending.isPrimary {
                        Text("日常与全局 · 发送首条消息后设为主频道")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(pending.tint.wash(for: theme), in: Capsule())
                    } else {
                        Text("独立主题空间 · 已共享全局记忆与规则")
                            .font(.footnote)
                            .foregroundStyle(palette.secondaryInk)
                            .multilineTextAlignment(.center)
                    }
                }
            }

            if hasNote {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "text.alignleft")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                        Text("频道说明")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                        Spacer()
                    }
                    Text(verbatim: pending.note)
                        .font(.subheadline)
                        .foregroundStyle(palette.ink.opacity(0.92))
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
                .frame(maxWidth: 420, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(pending.tint.stroke(for: theme), lineWidth: 0.8)
                )
                .shadow(color: palette.shadow, radius: 12, x: 0, y: 4)

                Button {
                    sendPendingChannelIntro()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.subheadline.weight(.semibold))
                        Text("带入频道说明开始聊")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 11.5)
                    .background(accent, in: Capsule())
                    .shadow(color: accent.opacity(palette.isDark ? 0.28 : 0.22), radius: 10, x: 0, y: 4)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .disabled(isSending)

                Text("也可直接在下方输入首条消息，将自动附上说明并在 Hermes 创建频道。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            } else if !starters.isEmpty {
                starterChipsRow(starters, centered: true)
            } else {
                Text("在下方发送首条消息，即可在 Hermes 创建「\(pending.name)」频道并自动绑定。")
                    .font(.footnote)
                    .foregroundStyle(palette.secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .frame(maxWidth: 300)
            }

            Button {
                openEditPendingChannel()
            } label: {
                Label("编辑频道设置", systemImage: "slider.horizontal.3")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }

    private var welcomeHomeView: some View {
        let primaryStarters = FollowUpEngine.starterChips(for: nil, isPrimary: true)

        return VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(todayLabel)
                    Text("·")
                    Text("日常与全局")
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.tertiaryInk)
                .modifier(HomeStaggerModifier(revealed: homeRevealed, delay: 0.0, reduceMotion: reduceMotion))

                Text(greeting)
                    .font(.system(size: 35, weight: .semibold, design: .serif))
                    .foregroundStyle(palette.ink)
                    .modifier(HomeStaggerModifier(revealed: homeRevealed, delay: 0.05, reduceMotion: reduceMotion))

                Text(isEveningHour ? "今晚想慢慢聊点什么？" : "今天想一起处理什么？")
                    .font(.system(size: 24, weight: .regular, design: .serif))
                    .foregroundStyle(palette.secondaryInk)
                    .modifier(HomeStaggerModifier(revealed: homeRevealed, delay: 0.09, reduceMotion: reduceMotion))
            }
            .padding(.top, 36)

            if live && !primaryStarters.isEmpty {
                starterChipsRow(primaryStarters, centered: false)
                    .modifier(HomeStaggerModifier(revealed: homeRevealed, delay: 0.105, reduceMotion: reduceMotion))
                    .opacity(typing ? 0.55 : 1.0)
            }

            if live, let snapshot = realTodaySnapshot {
                todayBriefCard(snapshot)
                    .modifier(HomeStaggerModifier(revealed: homeRevealed, delay: 0.11, reduceMotion: reduceMotion))
                    .opacity(typing ? 0.62 : 1.0)
            }

            homeCardsSection
                .modifier(HomeStaggerModifier(revealed: homeRevealed, delay: 0.14, reduceMotion: reduceMotion))
                .opacity(typing ? 0.62 : 1.0)

            if shouldShowQuietCapabilitiesEntry {
                quietCapabilitiesEntry
                    .modifier(HomeStaggerModifier(revealed: homeRevealed, delay: 0.17, reduceMotion: reduceMotion))
                    .opacity(typing ? 0.45 : 1.0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if !homeRevealed {
                DispatchQueue.main.async {
                    homeRevealed = true
                }
            }
        }
        .onDisappear {
            homeRevealed = false
        }
    }

    private func todayBriefCard(_ snapshot: TodayBriefSnapshot) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                Haptics.soft()
                typing = false
                contextPreviewTarget = .schedule
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: "sun.horizon.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.vermilion)
                        Text("今日概览")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.secondaryInk)
                    }

                    Text(verbatim: snapshot.compactHeadline)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)

                    if let next = snapshot.nextUpcomingEvent {
                        let dayPrefix = Calendar.current.isDateInToday(next.startDate) ? "下一场" : "明日"
                        HStack(spacing: 4) {
                            Text("\(dayPrefix) \(next.shortStartLabel)")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(Color.vermilion.opacity(0.92))
                            Text(verbatim: "· \(next.title)")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .lineLimit(1)
                        }
                    } else if let firstReminder = snapshot.pendingReminders.first {
                        Text(verbatim: "待办 · \(firstReminder.title)")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("预览本机今日日程与提醒摘要")

            Button {
                sendMorningBrief(using: snapshot)
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                    Text("今日晨报")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 8.5)
                .background(Color.vermilion, in: Capsule())
                .shadow(
                    color: Color.vermilion.opacity(palette.isDark ? 0.28 : 0.20),
                    radius: 8,
                    x: 0,
                    y: 3
                )
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .disabled(isSending || probing || syncState.isForegroundSyncing)
            .accessibilityLabel("生成今日晨报")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.8)
        )
        .shadow(color: palette.shadow, radius: 12, x: 0, y: 4)
    }

    private var quietCapabilitiesEntry: some View {
        Button {
            Haptics.tap()
            typing = false
            capabilitiesSheet = .bridge
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar.badge.plus")
                    .font(.system(size: 11.5, weight: .medium))
                Text("接入日历、提醒或个人偏好")
                    .font(.footnote)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(palette.tertiaryInk)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("接入日历、提醒或个人偏好")
    }

    @ViewBuilder
    private var homeCardsSection: some View {
        if !live {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    AssistantMark(mode: .idle).frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("连接你的 Hermes")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ink)
                        Text("经原生 HTTPS 与 Authentik 安全接入")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                    }
                }

                HStack(spacing: 12) {
                    Button {
                        Haptics.tap()
                        settings = true
                    } label: {
                        Text("开始连接")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Color.vermilion, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle())

                    Text("未连接前仅限本机临时体验")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.8)
            )
            .shadow(color: palette.shadow, radius: 14, x: 0, y: 6)
        } else if !recentQuickItems.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("继续之前的工作")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.tertiaryInk)
                    Spacer()
                    Button(action: openHistory) {
                        HStack(spacing: 3) {
                            Text("全部记录")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                        }
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryInk)
                    }
                    .buttonStyle(.plain)
                }

                ForEach(recentQuickItems) { item in
                    let profile = channels.profile(for: item.id)
                    let displayTitle = channels.displayName(for: item)
                    Button {
                        Haptics.tap()
                        selectConversation(item)
                    } label: {
                        HStack(alignment: .center, spacing: 12) {
                            if let profile {
                                ChannelIconBadge(
                                    icon: profile.icon,
                                    tint: profile.tint,
                                    size: 30,
                                    cornerRadius: 9,
                                    emphasized: profile.isPrimary
                                )
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: displayTitle)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(1)
                                if let detail = item.detail {
                                    Text(verbatim: detail)
                                        .font(.caption)
                                        .foregroundStyle(palette.secondaryInk)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            if let date = item.date {
                                Text(relativeLabel(date))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.tertiaryInk)
                            }
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .padding(.horizontal, 15)
                        .padding(.vertical, 13)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.985))
                }
            }
        } else {
            Button(action: openHistory) {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                    Text("查看历史对话")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.ink)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(palette.surface, in: Capsule())
                .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.8))
            }
            .buttonStyle(PressScaleStyle())
        }
    }

    // MARK: - Bottom Floating Liquid Glass Composer, Recovery Banner & Scroll-Morphing Dock

    private var bottomEdgeFadeBackdrop: some View {
        LinearGradient(
            stops: [
                .init(color: palette.paper.opacity(0.0), location: 0.0),
                .init(color: palette.paper.opacity(0.55), location: 0.34),
                .init(color: palette.paper.opacity(0.92), location: 0.70),
                .init(color: palette.paper, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func chatBottomOverlay(
        showDockClearance: Bool,
        showDropletInset: Bool,
        stageHeight: CGFloat
    ) -> some View {
        VStack(spacing: 8) {
            #if os(iOS)
            if isReplyFocusActive, let quote = activeReplyQuote {
                let targetLine = lines.first(where: { $0.id == quote.lineID })
                    ?? Line(mine: quote.isMine, text: quote.fullText)
                let maxFocusHeight = min(stageHeight * 0.50, max(120, stageHeight - 170))
                ReplyFocusBubbleContainer(
                    isMine: targetLine.mine,
                    maxHeight: maxFocusHeight
                ) {
                    standaloneBubbleView(for: targetLine)
                }
                .transition(
                    reduceMotion
                        ? .opacity
                        : .opacity.combined(
                            with: .scale(
                                scale: 0.96,
                                anchor: targetLine.mine ? .bottomTrailing : .bottomLeading
                            )
                        )
                )
            }
            #endif

            if !isReplyFocusActive {
                if let request = frontServerRequest {
                    if case .clarify(let clarify) = request,
                       snoozedServerRequestIDs.contains(clarify.id) {
                        ClarifySnoozedBar(
                            isUndoWindowActive: recentlySnoozedClarifyID == clarify.id,
                            questionPreview: clarifyQuestionPreview(for: clarify),
                            isSubmitting: isSubmittingServerRequestID == clarify.id,
                            palette: palette,
                            accentColor: activeChannelTint.foreground(for: theme),
                            onRestore: {
                                restoreSnoozedClarifyRequest(clarify)
                            },
                            onSkipToServer: {
                                handleClarify(clarify, answers: nil)
                            }
                        )
                        .id("snoozed-\(clarify.id)")
                        .padding(.horizontal, ClarifyCardMetrics.horizontalOuterPadding)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
                        )
                    } else {
                        VStack(alignment: .trailing, spacing: 8) {
                            if showScrollToBottom && !lines.isEmpty {
                                ClarifyScrollToBottomButton(
                                    hasUnreadBelowBottom: hasUnreadBelowBottom,
                                    palette: palette
                                ) {
                                    scrollToBottomFromOverlay()
                                }
                                .padding(.trailing, 4)
                                .transition(scrollButtonTransition)
                            }

                            if inlineClarifyRequest == nil {
                                serverRequestCard(request)
                                    .id(request.id)
                            }
                        }
                        .padding(.horizontal, ClarifyCardMetrics.horizontalOuterPadding)
                        .animation(
                            UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
                            value: showScrollToBottom
                        )
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
                        )
                    }
                } else if let notice = activeApprovalNotice {
                    approvalNoticeCard(notice)
                        .padding(.horizontal, 16)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
                        )
                } else if !lines.isEmpty, case .failed(let failure) = syncState, failure != .approvalUnsupported {
                    inlineRecoveryBanner(failure)
                        .padding(.horizontal, 16)
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
                        )
                }
            }

            if replySpeaker.isSpeaking {
                speakingReplyCapsule
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95, anchor: .bottom))
                    )
            }

            if let candidate = pendingMemoryCandidate, !isVoiceActive, !isReplyFocusActive {
                memoryCandidateChip(candidate)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95, anchor: .bottom))
                    )
            }

            if isEveningUnloadMode && !isVoiceActive {
                eveningUnloadModeChip
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95, anchor: .bottom))
                    )
            }

            if hasActiveContextChips && !isVoiceActive {
                composerContextChipsBar
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95, anchor: .bottom))
                    )
            }

            if let quote = activeReplyQuote, !isVoiceActive, !isReplyFocusActive {
                replyQuoteComposerBar(quote)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
                    )
            }

            if !queuedPrompts.isEmpty && !isVoiceActive {
                queuedPromptsBar
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
                    )
            }

            if isHoldToTalkActive && voiceCaptureTarget == .chat {
                holdToTalkHintPill
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95, anchor: .bottom))
                    )
            } else if let tone = displayedToneOverride, !isChatVoiceActive {
                sessionToneOverridePill(tone)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95, anchor: .bottom))
                    )
            }

            // Structurally stable chat composer: NEVER changes branch on focus, tab switch, or dock collapse.
            composer
                .frame(maxWidth: .infinity)
                .padding(.leading, showDropletInset ? (UltronDockMetrics.dropletSize + 10) : 0)
                .padding(.horizontal, 16)
        }
        .padding(.top, 6)
        .padding(.bottom, showDockClearance ? (8 + UltronDockMetrics.barHeight + 8) : 8)
    }

    private func todayBottomOverlay(
        showDockClearance: Bool,
        showDropletInset: Bool
    ) -> some View {
        VStack(spacing: 8) {
            if isHoldToTalkActive && voiceCaptureTarget == .task {
                holdToTalkHintPill
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.95, anchor: .bottom))
                    )
            }

            // Structurally stable task composer: NEVER changes branch on focus, tab switch, or dock collapse.
            taskQuickComposer
                .frame(maxWidth: .infinity)
                .padding(.leading, showDropletInset ? (UltronDockMetrics.dropletSize + 10) : 0)
                .padding(.horizontal, 16)
        }
        .padding(.top, 6)
        .padding(.bottom, showDockClearance ? (8 + UltronDockMetrics.barHeight + 8) : 8)
    }

    private var persistentDockOverlay: some View {
        // Liquid Glass matchedGeometry morphing stays strictly on non-editable navigation controls.
        UltronGlassContainer(spacing: 10) {
            if showsExpandedDockRow {
                expandedDockRow
                    .transition(dockRowTransition)
            } else if showsCollapsedDroplet || (selectedTab == .memory && dockCollapsedByScroll) {
                HStack {
                    collapsedDockDropletButton
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .scale(scale: 0.78).combined(with: .opacity)
                        )
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.bottom, 8)
    }

    private var expandedDockRow: some View {
        HStack(spacing: 10) {
            // 1) Continuous single 58pt Liquid Glass segmented capsule (Claude Duet flagship roundness)
            HStack(spacing: 2) {
                ForEach(MainTab.allCases) { tab in
                    dockTabButton(tab)
                }
            }
            .padding(UltronDockMetrics.barInnerPadding)
            .frame(height: UltronDockMetrics.barHeight)
            .ultronGlass(.regular, in: Capsule(), interactive: true, native: false, palette: palette)
            .ultronGlassID("ultron-dock-tabs", in: dockGlassNS)
            .ultronGlassTransition(.matchedGeometry)

            // 2) Equal-height 58×58 standalone circular Liquid Glass quick action button
            dockTrailingActionButton
                .frame(
                    width: UltronDockMetrics.trailingButtonSize,
                    height: UltronDockMetrics.trailingButtonSize
                )
                .ultronGlass(.regular, in: Circle(), interactive: true, native: false, palette: palette)
                .ultronZoomSource(
                    id: "dock-workspace",
                    in: chromeZoomNS,
                    cornerRadius: UltronDockMetrics.trailingButtonSize / 2
                )
                .ultronGlassID("ultron-dock-action", in: dockGlassNS)
                .ultronGlassTransition(.matchedGeometry)
                .transition(
                    reduceMotion
                        ? .opacity
                        : .scale(scale: 0.72).combined(with: .opacity)
                )
        }
        .padding(.horizontal, 16)
    }

    private var collapsedDockDropletButton: some View {
        Button {
            Haptics.soft()
            setDockCollapsed(false)
        } label: {
            Image(systemName: selectedTab.activeIcon)
                .font(.system(size: UltronDockMetrics.dropletIconSize, weight: .semibold))
                .foregroundStyle(palette.ink)
                .contentTransition(.symbolEffect(.replace))
                .frame(
                    width: UltronDockMetrics.dropletSize,
                    height: UltronDockMetrics.dropletSize
                )
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .ultronGlass(.regular, in: Circle(), interactive: true, native: false, palette: palette)
        .ultronGlassID("ultron-dock-tabs", in: dockGlassNS)
        .ultronGlassTransition(.matchedGeometry)
        .accessibilityLabel("展开底部导航栏")
    }

    private func dockTabButton(_ tab: MainTab) -> some View {
        let isSelected = (selectedTab == tab)
        let showAccessibilityText = dynamicTypeSize.isAccessibilitySize
        let showDot = hasSemanticDot(for: tab)
        let dotHint: String = {
            guard showDot else { return tab.title }
            switch tab {
            case .chat: return "\(tab.title)（有新消息或排队）"
            case .today: return "\(tab.title)（有待处理任务）"
            case .memory: return "\(tab.title)（有待确认记忆）"
            }
        }()

        return Button {
            selectTab(tab)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isSelected ? tab.activeIcon : tab.icon)
                    .font(.system(
                        size: showAccessibilityText
                            ? UltronDockMetrics.tabAccessibilityIconSize
                            : UltronDockMetrics.tabIconSize,
                        weight: isSelected ? .semibold : .regular
                    ))
                    .foregroundStyle(
                        isSelected
                            ? palette.ink
                            : palette.ink.opacity(palette.isDark ? 0.72 : 0.78)
                    )
                    .contentTransition(.symbolEffect(.replace))
                    .overlay(alignment: .topTrailing) {
                        if showDot {
                            Circle()
                                .fill(Color.vermilion)
                                .frame(
                                    width: UltronDockMetrics.badgeDotSize,
                                    height: UltronDockMetrics.badgeDotSize
                                )
                                .offset(x: 6, y: -3)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }

                if showAccessibilityText {
                    Text(tab.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? palette.ink : palette.secondaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: UltronDockMetrics.activePillHeight)
            .background {
                if isSelected {
                    Capsule()
                        .fill(palette.dockActivePillFill)
                        .matchedGeometryEffect(id: "dock-active-segment", in: dockSegmentNS)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dotHint)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func sessionToneOverridePill(_ tone: CommunicationTone) -> some View {
        HStack {
            HStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: tone.symbol)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.vermilion)
                    Text(tone.title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                }
                .padding(.leading, 10.5)
                .padding(.trailing, 6)
                .padding(.vertical, 6)

                Rectangle()
                    .fill(palette.hairline)
                    .frame(width: 0.6, height: 12)

                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                        sessionToneOverride = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(palette.secondaryInk)
                        .frame(width: 24, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("恢复默认回复语气")
            }
            .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
            .overlay {
                Capsule()
                    .stroke(palette.hairline.opacity(0.65), lineWidth: 0.6)
                    .allowsHitTesting(false)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
    }

    private var holdToTalkHintPill: some View {
        HStack(spacing: 6) {
            Image(systemName: holdToTalkCancelTriggered ? "mic.slash.fill" : "waveform")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(holdToTalkCancelTriggered ? Color.vermilion : palette.secondaryInk)
            Text(holdToTalkCancelTriggered ? "松手取消语音" : "松手结束 · 上滑取消")
                .font(.caption.weight(.medium))
                .foregroundStyle(holdToTalkCancelTriggered ? Color.vermilion : palette.ink)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 6.5)
        .ultronGlass(
            holdToTalkCancelTriggered ? .tinted(Color.vermilion.opacity(palette.isDark ? 0.28 : 0.16)) : .regular,
            in: Capsule(),
            interactive: false,
            palette: palette
        )
        .overlay {
            Capsule()
                .stroke(
                    holdToTalkCancelTriggered ? Color.vermilion.opacity(0.40) : palette.hairline.opacity(0.65),
                    lineWidth: 0.7
                )
                .allowsHitTesting(false)
        }
    }

    // MARK: - Tasks Tab Floating "添加任务..." Bar (Claude Duet 52pt Full-Round Capsule)

    private var taskQuickComposer: some View {
        Group {
            if isTaskVoiceActive && !isHoldToTalkActive {
                taskVoiceListeningComposer
                    .frame(maxWidth: .infinity, minHeight: UltronDockMetrics.composerMinHeight)
                    .ultronGlass(
                        .regular,
                        in: RoundedRectangle(cornerRadius: UltronDockMetrics.composerCornerRadius, style: .continuous),
                        interactive: false,
                        native: false,
                        palette: palette
                    )
                    .overlay {
                        VoiceWarmGlowRing(
                            active: isTaskVoiceActive,
                            isCancelling: holdToTalkCancelTriggered && voiceCaptureTarget == .task,
                            isFocused: typingTask,
                            cornerRadius: UltronDockMetrics.composerCornerRadius,
                            palette: palette
                        )
                    }
                    .shadow(
                        color: (typingTask || isTaskVoiceActive) ? palette.focusGlow : .clear,
                        radius: 12,
                        x: 0,
                        y: 2
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.97, anchor: .bottom))
                    )
            } else {
                standardTaskQuickComposer
                    .transition(.opacity)
            }
        }
    }

    private var standardTaskQuickComposer: some View {
        let hasText = !trimmedTaskDraft.isEmpty
        let holdingTaskMic = isHoldToTalkActive && voiceCaptureTarget == .task
        let fieldLeadingInset: CGFloat = holdingTaskMic ? 0 : 10
        #if os(iOS)
        let containerText = holdingTaskMic ? "" : taskDraft.trimmingCharacters(in: .newlines)
        #else
        let containerText = holdingTaskMic ? "" : taskDraft
        #endif

        return AdaptiveComposerContainer(
            text: containerText,
            sessionIdentity: "tasks-quick",
            hasLeading: false,
            leadingReserveWidth: 0,
            trailingTypingReserveWidth: UltronDockMetrics.composerActionSize + 40,
            cornerRadiusSingle: UltronDockMetrics.composerCornerRadius,
            cornerRadiusStacked: UltronDockMetrics.composerExpandedCornerRadius,
            minHeight: UltronDockMetrics.composerMinHeight,
            isFocused: typingTask,
            isVoiceActive: isTaskVoiceActive,
            isVoiceCancelling: holdToTalkCancelTriggered && voiceCaptureTarget == .task,
            palette: palette,
            inlineFieldLeadingInset: fieldLeadingInset,
            appliesGlassShell: true,
            leading: {
                EmptyView()
            },
            field: {
                if holdingTaskMic {
                    HStack(spacing: 8) {
                        VoiceLiveWaveformLeaf(engine: voiceEngine, palette: palette)

                        if hasText {
                            Text(verbatim: taskDraft)
                                .font(.subheadline)
                                .foregroundStyle(palette.ink)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ShimmerText("正在聆听任务…", font: .subheadline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        VoiceLiveElapsedLeaf(engine: voiceEngine, palette: palette)
                    }
                    .padding(.leading, 8)
                    .padding(.vertical, 6)
                } else {
                    TextField("添加任务...", text: $taskDraft, axis: .vertical)
                        .font(.body)
                        .foregroundStyle(palette.ink)
                        .lineLimit(1...4)
                        .textFieldStyle(.plain)
                        .focused($typingTask)
                        .padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        #if os(iOS)
                        .submitLabel(.done)
                        .onChange(of: taskDraft) { oldValue, newValue in
                            handleTaskDraftReturnKeyIfNeeded(oldValue: oldValue, newValue: newValue)
                        }
                        #endif
                        .onSubmit {
                            if trimmedTaskDraft.isEmpty { taskSubmitFoundEmptyDraft = true }
                            submitQuickTask()
                        }
                }
            },
            trailing: {
                if hasText && !holdingTaskMic {
                    Button(action: submitQuickTask) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(palette.composerActionForeground)
                            .frame(
                                width: UltronDockMetrics.composerActionSize,
                                height: UltronDockMetrics.composerActionSize
                            )
                            .background(palette.composerActionFill, in: Circle())
                            .contentTransition(.symbolEffect(.replace.downUp))
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.90))
                    .accessibilityLabel("添加任务")
                } else {
                    let micCircleFill: Color = holdingTaskMic
                        ? (holdToTalkCancelTriggered ? palette.surfaceSoft : Color.vermilion)
                        : palette.composerActionFill
                    let micIconColor: Color = holdingTaskMic
                        ? (holdToTalkCancelTriggered ? Color.vermilion : Color.white)
                        : palette.composerActionForeground

                    Image(systemName: holdToTalkCancelTriggered && holdingTaskMic ? "mic.slash.fill" : "waveform")
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(micIconColor)
                        .frame(
                            width: UltronDockMetrics.composerActionSize,
                            height: UltronDockMetrics.composerActionSize
                        )
                        .background(micCircleFill, in: Circle())
                        .scaleEffect(holdingTaskMic && !reduceMotion ? 1.08 : 1.0)
                        .contentShape(Circle())
                        .gesture(holdOrTapVoiceGesture(target: .task))
                        .accessibilityElement(children: .ignore)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("语音口述任务（轻点或按住说话）")
                }
            }
        )
    }

    #if os(iOS)
    private func handleTaskDraftReturnKeyIfNeeded(oldValue: String, newValue: String) {
        let submitFoundEmptyDraft = taskSubmitFoundEmptyDraft
        taskSubmitFoundEmptyDraft = false
        // 外接键盘上拼音还没上屏就按回车时，系统会先清掉未上屏文字再触发 onSubmit，这里把它补回来提交。
        if submitFoundEmptyDraft, newValue.isEmpty, !oldValue.isEmpty {
            taskDraft = oldValue
            submitQuickTask()
            return
        }
        guard typingTask, !isHoldToTalkActive else { return }
        guard let insertedIndex = Self.singleInsertedNewlineIndex(from: oldValue, to: newValue) else {
            return
        }
        var cleaned = newValue
        cleaned.remove(at: insertedIndex)
        taskDraft = cleaned
        if cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            typingTask = false
        } else {
            submitQuickTask()
        }
    }

    private static func singleInsertedNewlineIndex(from oldValue: String, to newValue: String) -> String.Index? {
        guard newValue.count == oldValue.count + 1 else { return nil }
        var oldIdx = oldValue.startIndex
        var newIdx = newValue.startIndex
        while oldIdx < oldValue.endIndex && newIdx < newValue.endIndex {
            if oldValue[oldIdx] == newValue[newIdx] {
                oldIdx = oldValue.index(after: oldIdx)
                newIdx = newValue.index(after: newIdx)
            } else {
                guard newValue[newIdx].isNewline else { return nil }
                let afterNewline = newValue.index(after: newIdx)
                return newValue[afterNewline...] == oldValue[oldIdx...] ? newIdx : nil
            }
        }
        if newIdx < newValue.endIndex && newValue[newIdx].isNewline {
            return newIdx
        }
        return nil
    }
    #endif

    private var taskVoiceListeningComposer: some View {
        VStack(alignment: .leading, spacing: 9) {
            Group {
                if voiceCaptureState == .requesting {
                    ShimmerText("正在准备端侧语音听写…", font: .subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if !trimmedTaskDraft.isEmpty {
                    Text(verbatim: taskDraft)
                        .font(.body)
                        .foregroundStyle(palette.ink)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ShimmerText("直接说出你想记住的任务，如「明早九点前发周报」…", font: .subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 3)
            .frame(minHeight: 24, alignment: .leading)

            HStack(spacing: 12) {
                Button {
                    cancelVoiceCapture()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryInk)
                        .frame(
                            width: UltronDockMetrics.composerActionSize,
                            height: UltronDockMetrics.composerActionSize
                        )
                        .background(palette.surfaceSoft.opacity(palette.isDark ? 0.78 : 0.90), in: Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.90))
                .accessibilityLabel("取消语音口述任务")

                Spacer(minLength: 4)

                VoiceLiveMeterCapsuleLeaf(engine: voiceEngine, palette: palette)

                Spacer(minLength: 4)

                Button {
                    finishVoiceCapture()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(
                            width: UltronDockMetrics.composerActionSize,
                            height: UltronDockMetrics.composerActionSize
                        )
                        .background(Color.vermilion, in: Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.90))
                .accessibilityLabel("完成任务语音听写")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    private var dockTrailingActionButton: some View {
        Button {
            openWorkspaceSheet(zoomSourceID: "dock-workspace")
        } label: {
            Image(systemName: "laptopcomputer")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: UltronDockMetrics.trailingIconSize, weight: .regular))
                .foregroundStyle(palette.ink)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.90))
        .accessibilityLabel("VPS 工作台")
        .accessibilityHint("查看私网 VPS 直连状态、云同步与快捷动作")
    }

    private var speakingReplyCapsule: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.vermilion)

            Text("正在朗读回复")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.ink)

            Spacer(minLength: 4)

            Button {
                Haptics.soft()
                replySpeaker.stop()
            } label: {
                Text("停止朗读")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.surfaceSoft, in: Capsule())
                    .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.6))
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
        }
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
        .padding(.horizontal, 16)
    }

    private func replyQuoteComposerBar(_ quote: ReplyQuoteContext) -> some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.vermilion.opacity(0.85))
                .frame(width: 2.5, height: 24)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 4) {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text("引用 \(quote.senderLabel)")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(palette.secondaryInk)

                Text(verbatim: quote.previewText)
                    .font(.caption)
                    .foregroundStyle(palette.ink.opacity(0.90))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                    activeReplyQuote = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(width: 24, height: 24)
                    .background(palette.surfaceSoft.opacity(0.85), in: Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.90))
            .accessibilityLabel("取消引用回复")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .ultronGlass(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true, palette: palette)
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(palette.hairline.opacity(0.72), lineWidth: 0.65)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 16)
    }

    private var queuedPromptsBar: some View {
        VStack(spacing: 5) {
            ForEach(Array(queuedPrompts.prefix(3).enumerated()), id: \.offset) { index, item in
                let displayPreview = Self.splitQuotedReply(from: item).body
                HStack(spacing: 7) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.vermilion)

                    Text("已排队")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.vermilion)

                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(palette.tertiaryInk)

                    Text(verbatim: displayPreview)
                        .font(.caption)
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if index == 2 && queuedPrompts.count > 3 {
                        Text("+\(queuedPrompts.count - 3)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.secondaryInk)
                    }

                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                            if queuedPrompts.indices.contains(index) {
                                queuedPrompts.remove(at: index)
                            }
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(palette.secondaryInk)
                            .frame(width: 22, height: 22)
                            .background(palette.surfaceSoft.opacity(0.85), in: Circle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.90))
                    .accessibilityLabel("取消这条排队消息")
                }
                .padding(.leading, 12)
                .padding(.trailing, 7)
                .padding(.vertical, 6.5)
                .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
                .overlay {
                    Capsule()
                        .stroke(palette.hairline.opacity(0.70), lineWidth: 0.6)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func approvalNoticeCard(_ notice: ApprovalNotice) -> some View {
        let isClarify = (notice.kind == .clarify)
        let accent: Color = isClarify ? .vermilion : .amberWarm
        let badgeLabel = isClarify ? "需要补充说明" : "需要您确认"
        let iconName = isClarify ? "questionmark.bubble" : "hand.raised"

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: iconName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)
                    .background(
                        accent.opacity(palette.isDark ? 0.20 : 0.12),
                        in: Circle()
                    )

                VStack(alignment: .leading, spacing: 3.5) {
                    Text(badgeLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)

                    Text(verbatim: notice.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(2)

                    if let detail = notice.detail, !detail.isEmpty {
                        Text(verbatim: detail)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                            .lineSpacing(2.5)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    dismissApprovalNoticeWithUndo(notice)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(palette.secondaryInk)
                        .frame(width: 26, height: 26)
                        .background(palette.surfaceSoft, in: Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.90))
                .accessibilityLabel("稍后隐藏此确认卡片")
            }

            Text("当前版本暂不支持手机端直接批准，请在 Hermes 桌面/服务端确认后点击下方同步。")
                .font(.caption2)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                Haptics.tap()
                if isPreviewMode {
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        activeApprovalNotice = nil
                        if syncState == .failed(.approvalUnsupported) {
                            syncState = .idle
                        }
                    }
                    showToast("对话已是最新状态")
                } else {
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        activeApprovalNotice = nil
                    }
                    restore()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                    Text("已确认 · 重新同步")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(palette.isDark ? palette.paper : Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9.5)
                .background(palette.ink, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
            .disabled(isSending || syncState.isForegroundSyncing)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .background(
            palette.surface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .shadow(color: palette.shadow, radius: 14, x: 0, y: 6)
    }

    @ViewBuilder
    private func serverRequestCard(_ request: ServerRequest) -> some View {
        switch request {
        case .approval(let approval):
            ApprovalRequestCard(
                request: approval,
                palette: palette,
                isSubmitting: isSubmittingServerRequestID == approval.id,
                onAppearAck: {
                    handleApprovalCardAppeared(approval)
                },
                onDecision: { choice, reason in
                    handleApprovalDecision(approval, choice: choice, reason: reason)
                }
            )
        case .clarify(let clarify):
            ClarifyRequestCard(
                request: clarify,
                palette: palette,
                accentColor: activeChannelTint.foreground(for: theme),
                presentationStyle: .dockedFloating,
                isSubmitting: isSubmittingServerRequestID == clarify.id,
                draft: clarifyDraftBinding(for: clarify.id),
                onSubmit: { answers in
                    handleClarify(clarify, answers: answers)
                },
                onCancel: {
                    handleClarify(clarify, answers: nil)
                },
                onDismissTemporarily: {
                    snoozeClarifyRequest(clarify)
                }
            )
        }
    }

    private func clarifyDraftBinding(for requestID: String) -> Binding<ClarifyDraftState> {
        Binding(
            get: { clarifyDrafts[requestID] ?? ClarifyDraftState() },
            set: { newDraft in
                if newDraft == ClarifyDraftState() {
                    clarifyDrafts.removeValue(forKey: requestID)
                } else {
                    clarifyDrafts[requestID] = newDraft
                }
            }
        )
    }

    @ViewBuilder
    private func inlineChatClarifyCard(_ clarify: ClarifyRequest) -> some View {
        if let review = activeClarifyReview {
            ClarifyAnswerSummaryCard(
                summary: review,
                palette: palette,
                isSubmitting: isSubmittingServerRequestID == clarify.id,
                onEdit: { editClarifyReview(clarify.id) }
            )
        } else {
            ClarifyRequestCard(
                request: clarify,
                palette: palette,
                accentColor: activeChannelTint.foreground(for: theme),
                presentationStyle: .inlineThread,
                isSubmitting: isSubmittingServerRequestID == clarify.id,
                draft: clarifyDraftBinding(for: clarify.id),
                onSubmit: { answers in
                    typing = false
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        clarifyReviews[clarify.id] = ClarifyAnswerSummary(request: clarify, answers: answers)
                    }
                    scrollToBottomFromOverlay()
                }
            )
            HStack {
                Button("跳过") { handleClarify(clarify, answers: nil) }
                Spacer()
                Button("暂时隐藏") { snoozeClarifyRequest(clarify) }
            }
            .font(.caption)
            .foregroundStyle(palette.secondaryInk)
            .buttonStyle(.plain)
            .disabled(isSubmittingServerRequestID != nil)
        }
    }

    private func editClarifyReview(_ id: String) {
        guard isSubmittingServerRequestID == nil else { return }
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            clarifyReviews.removeValue(forKey: id)
        }
    }

    private func clarifyQuestionPreview(for clarify: ClarifyRequest) -> String {
        guard let raw = clarify.questions.first?.question else { return "" }
        return raw
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private func clearClarifySnoozeUndoTimer() {
        clarifySnoozeUndoTask?.cancel()
        clarifySnoozeUndoTask = nil
    }

    private func clearAllClarifyTransientState() {
        clearClarifySnoozeUndoTimer()
        snoozedServerRequestIDs.removeAll()
        clarifyDrafts.removeAll()
        clarifyReviews.removeAll()
        recentlySnoozedClarifyID = nil
    }

    private func clearClarifyTransientState(for requestID: String) {
        snoozedServerRequestIDs.remove(requestID)
        clarifyDrafts.removeValue(forKey: requestID)
        clarifyReviews.removeValue(forKey: requestID)
        if recentlySnoozedClarifyID == requestID {
            clearClarifySnoozeUndoTimer()
            recentlySnoozedClarifyID = nil
        }
    }

    private func snoozeClarifyRequest(_ clarify: ClarifyRequest) {
        guard isSubmittingServerRequestID != clarify.id else { return }
        clearClarifySnoozeUndoTimer()
        let requestID = clarify.id
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            snoozedServerRequestIDs.insert(requestID)
            recentlySnoozedClarifyID = requestID
        }
        clarifySnoozeUndoTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(ClarifyCardMetrics.snoozeUndoWindowSeconds))
            guard !Task.isCancelled else { return }
            clarifySnoozeUndoTask = nil
            if recentlySnoozedClarifyID == requestID {
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    recentlySnoozedClarifyID = nil
                }
            }
        }
    }

    private func restoreSnoozedClarifyRequest(_ clarify: ClarifyRequest) {
        guard isSubmittingServerRequestID != clarify.id else { return }
        typing = false
        if recentlySnoozedClarifyID == clarify.id {
            clearClarifySnoozeUndoTimer()
        }
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            snoozedServerRequestIDs.remove(clarify.id)
            if recentlySnoozedClarifyID == clarify.id {
                recentlySnoozedClarifyID = nil
            }
        }
    }

    private func clearPendingServerRequests() {
        // 草稿和收起状态按请求 ID 保存，这里不清：切频道或重连后同一请求可接着填。
        guard !pendingServerRequests.isEmpty || isSubmittingServerRequestID != nil || recentlySnoozedClarifyID != nil else { return }
        clearClarifySnoozeUndoTimer()
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            pendingServerRequests.removeAll()
            isSubmittingServerRequestID = nil
            recentlySnoozedClarifyID = nil
        }
    }

    private func cancelActiveTurnIfNeeded(closeGateway: Bool = true) {
        let hadActive = (activeTurnTask != nil || isSending || !pendingServerRequests.isEmpty)
        activeTurnGeneration += 1
        activeTurnTask?.cancel()
        activeTurnTask = nil
        if let tail = streamTail.pending, let index = lines.firstIndex(where: { $0.id == tail.0 }) {
            lines[index].text = tail.1
        }
        streamTail.pending = nil
        clearActiveDispatchedTask()
        clearActiveRevision()
        clearPendingServerRequests()
        if isSending {
            UltronMotion.perform(UltronMotion.crossfade, reduceMotion: reduceMotion) {
                isSending = false
            }
        }
        pendingUserLineID = nil
        if closeGateway && hadActive {
            gateway.close()
        }
    }

    private func cancelActiveTurnFromUser() {
        Haptics.soft()
        #if DEBUG
        if isPreviewMode {
            clearClarifySnoozeUndoTimer()
            clearActiveDispatchedTask()
            clearActiveRevision()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                isSending = false
                pendingServerRequests.removeAll()
                isSubmittingServerRequestID = nil
                snoozedServerRequestIDs.removeAll()
                clarifyDrafts.removeAll()
                recentlySnoozedClarifyID = nil
                pendingUserLineID = nil
            }
            showToast("已取消当前回合", icon: "stop.circle", iconColor: palette.secondaryInk, duration: 1.8)
            return
        }
        #endif
        cancelActiveTurnIfNeeded(closeGateway: true)
        needsSync = activeSessionID != nil
        showToast("已取消当前回合", icon: "stop.circle", iconColor: palette.secondaryInk, duration: 1.8)
    }

    private func handleIncomingServerRequest(_ req: ServerRequest) {
        let existingIndex = pendingServerRequests.firstIndex(where: { $0.id == req.id })
        if !snoozedServerRequestIDs.contains(req.id) {
            typing = false
            Haptics.warning()
        }
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            activeApprovalNotice = nil
            if let idx = existingIndex {
                pendingServerRequests[idx] = req
            } else {
                pendingServerRequests.append(req)
            }
        }
    }

    private func handleServerRequestCancelled(_ cancel: ServerRequestCancel) {
        let existed = pendingServerRequests.contains(where: { $0.id == cancel.id })
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            pendingServerRequests.removeAll { $0.id == cancel.id }
            if isSubmittingServerRequestID == cancel.id {
                isSubmittingServerRequestID = nil
            }
            clearClarifyTransientState(for: cancel.id)
        }
        if existed {
            let reasonLower = cancel.reason?.lowercased() ?? ""
            let msg: String
            let icon: String
            if reasonLower.contains("timeout") {
                msg = "请求已超时取消"
                icon = "clock"
            } else if reasonLower.contains("settled") {
                msg = "请求已在服务端结案"
                icon = "checkmark.circle"
            } else {
                msg = "请求已撤回"
                icon = "clock"
            }
            showToast(msg, icon: icon, iconColor: palette.secondaryInk, duration: 2.2)
        }
    }

    private func handleApprovalCardAppeared(_ approval: ApprovalRequest) {
        #if DEBUG
        if isPreviewMode { return }
        #endif
        Task { @MainActor in
            await gateway.notifyApprovalReceived(approval)
        }
    }

    private func handleApprovalDecision(
        _ approval: ApprovalRequest,
        choice: ApprovalChoice,
        reason: String?
    ) {
        guard isSubmittingServerRequestID == nil else { return }
        #if DEBUG
        if isPreviewMode {
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                pendingServerRequests.removeAll { $0.id == approval.id }
            }
            showToast("预览模式：已选择「\(choice.label)」")
            return
        }
        #endif
        isSubmittingServerRequestID = approval.id
        Task { @MainActor in
            defer {
                if isSubmittingServerRequestID == approval.id {
                    isSubmittingServerRequestID = nil
                }
            }
            do {
                try await gateway.respondToApproval(approval, choice: choice, reason: reason)
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    pendingServerRequests.removeAll { $0.id == approval.id }
                }
                if !isSending && pendingServerRequests.isEmpty && syncState == .serverRunning {
                    scheduleSync(1)
                }
            } catch {
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    pendingServerRequests.removeAll { $0.id == approval.id }
                }
                showToast("连接已断开，未能发送确认", icon: "wifi.slash", iconColor: .amberWarm, duration: 2.8)
                if !isSending {
                    needsSync = activeSessionID != nil
                    scheduleSync(1)
                }
            }
        }
    }

    /// `answers` 为 nil 表示跳过这次追问。
    private func handleClarify(_ clarify: ClarifyRequest, answers: [String: String?]?) {
        guard isSubmittingServerRequestID == nil else { return }
        let summaryAnchor = lines.last?.id
        let finish = {
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                if clarify.questions.count > 1, let answers,
                   !submittedClarifySummaries.contains(where: { $0.id == clarify.id }) {
                    submittedClarifySummaries.append(ClarifyAnswerSummary(request: clarify, answers: answers))
                    clarifySummaryAnchors[clarify.id] = summaryAnchor
                }
                pendingServerRequests.removeAll { $0.id == clarify.id }
                clearClarifyTransientState(for: clarify.id)
            }
        }
        #if DEBUG
        if isPreviewMode {
            finish()
            showToast(answers == nil ? "预览模式：已取消补充说明" : "预览模式：已提交补充说明")
            return
        }
        #endif
        isSubmittingServerRequestID = clarify.id
        Task { @MainActor in
            defer {
                if isSubmittingServerRequestID == clarify.id {
                    isSubmittingServerRequestID = nil
                }
            }
            do {
                try await gateway.respondToClarify(clarify, answers: answers)
                finish()
                if !isSending && pendingServerRequests.isEmpty && syncState == .serverRunning {
                    scheduleSync(1)
                }
            } catch {
                // 网关发送失败后会丢弃这条请求并断开连接，留着卡片再点会被当成已提交。
                // 收起卡片、保留草稿，重连后由服务端重新下发。
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    pendingServerRequests.removeAll { $0.id == clarify.id }
                }
                showToast(answers == nil ? "连接已断开，未能取消追问" : "连接已断开，未能提交回答", icon: "wifi.slash", iconColor: .amberWarm, duration: 2.8)
                if !isSending {
                    scheduleSync(1)
                }
            }
        }
    }

    private func attachResumedOpenRequestsIfNeeded(snapshot: Transcript) {
        guard !snapshot.openRequests.isEmpty else { return }
        let firstIsSnoozed: Bool = {
            guard let first = snapshot.openRequests.first,
                  case .clarify(let clarify) = first else {
                return false
            }
            return snoozedServerRequestIDs.contains(clarify.id)
        }()
        if !firstIsSnoozed {
            typing = false
        }
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            activeApprovalNotice = nil
            pendingServerRequests = snapshot.openRequests
            isSubmittingServerRequestID = nil
        }
        if snapshot.running {
            startContinuingResumedTurn(sessionID: snapshot.stored)
        }
    }

    private func startContinuingResumedTurn(sessionID targetSessionID: String) {
        poll?.cancel()
        activeTurnGeneration += 1
        let turnGen = activeTurnGeneration
        activeTurnTask?.cancel()
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            isSending = true
            syncState = .idle
        }
        activeTurnTask = Task {
            let replyIndex = lines.count
            defer {
                clearActiveDispatchedTask(matchingGeneration: turnGen)
                if turnGen == activeTurnGeneration {
                    activeTurnTask = nil
                    clearPendingServerRequests()
                    finishSendOrSync()
                }
            }
            do {
                try await gateway.continueTurn(
                    update: { text in
                        guard turnGen == activeTurnGeneration else { return }
                        if lines.count == replyIndex {
                            let replyLine = Line(mine: false, text: text)
                            UltronMotion.perform(UltronMotion.messageIn, reduceMotion: reduceMotion) {
                                lines.append(replyLine)
                            }
                        } else if lines.indices.contains(replyIndex) {
                            lines[replyIndex].text = text
                        }
                    },
                    onActivity: { step in
                        guard turnGen == activeTurnGeneration else { return }
                        if lines.count == replyIndex {
                            let replyLine = Line(mine: false, text: "", steps: [step])
                            UltronMotion.perform(UltronMotion.messageIn, reduceMotion: reduceMotion) {
                                lines.append(replyLine)
                            }
                        } else if lines.indices.contains(replyIndex) {
                            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                if let existingIdx = lines[replyIndex].steps.firstIndex(where: { $0.id == step.id }) {
                                    lines[replyIndex].steps[existingIdx] = step
                                } else {
                                    lines[replyIndex].steps.append(step)
                                }
                            }
                        }
                    },
                    onApproval: { notice in
                        guard turnGen == activeTurnGeneration else { return }
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            activeApprovalNotice = notice
                        }
                    },
                    onServerRequest: { req in
                        guard turnGen == activeTurnGeneration else { return }
                        handleIncomingServerRequest(req)
                    },
                    onServerRequestCancel: { cancel in
                        guard turnGen == activeTurnGeneration else { return }
                        handleServerRequestCancelled(cancel)
                    }
                )
                guard turnGen == activeTurnGeneration else { return }
                if lines.indices.contains(replyIndex), !lines[replyIndex].steps.isEmpty {
                    for idx in lines[replyIndex].steps.indices where lines[replyIndex].steps[idx].state == .running {
                        lines[replyIndex].steps[idx].state = .done
                    }
                }
                if lines.indices.contains(replyIndex) {
                    let replyLine = lines[replyIndex]
                    let finalDisplayText = AssistantActions.extract(replyLine.text).display
                    let finalSplit = DocumentStreamSplitter.split(finalDisplayText, isStreaming: false)
                    let cleanReplyPreview = finalSplit.prose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? (finalSplit.completedDocs.first.map { "📄 \($0.title)" } ?? finalDisplayText)
                        : finalSplit.prose
                    ingestCompletedDocuments(
                        from: replyLine,
                        sessionID: targetSessionID,
                        channelName: activeChannelDisplayName
                    )
                    let now = Date()
                    if let idx = history.firstIndex(where: { $0.id == targetSessionID }) {
                        let old = history[idx]
                        history[idx] = Conversation(
                            id: targetSessionID,
                            title: old.title,
                            opening: old.opening,
                            answer: Conversation.clean(cleanReplyPreview) ?? old.answer,
                            date: now,
                            count: max(old.count, lines.count)
                        )
                    } else {
                        history.insert(
                            Conversation(
                                id: targetSessionID,
                                title: currentTitle ?? ChannelStore.primaryChannelName,
                                opening: nil,
                                answer: Conversation.clean(cleanReplyPreview),
                                date: now,
                                count: lines.count
                            ),
                            at: 0
                        )
                    }
                    lastSeenSessionUpdatedAt[targetSessionID] = now
                    lastSeenSessionCount[targetSessionID] = lines.count
                    currentSessionDate = now
                    snapshotCache.saveConversations(history)
                }
                if gateway.selected == targetSessionID {
                    snapshotCache.saveLines(lines, for: targetSessionID)
                }
                needsSync = false
                syncState = .idle
                refreshCachedFollowUpSuggestions(allowWhileSending: true)
                if !queuedPrompts.isEmpty && phase == .active {
                    queueDrainTask?.cancel()
                    queueDrainTask = Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            drainNextQueuedPromptIfReady()
                        }
                    }
                }
            } catch is CancellationError {
                return
            } catch GateError.cancelled {
                guard turnGen == activeTurnGeneration else { return }
                if activeApprovalNotice == nil {
                    activeApprovalNotice = ApprovalNotice(
                        kind: .approval,
                        title: "需要确认操作",
                        detail: nil
                    )
                }
                syncState = .failed(.approvalUnsupported)
            } catch {
                guard turnGen == activeTurnGeneration else { return }
                needsSync = activeSessionID != nil
                syncState = .failed(.network("请求中断"))
                if needsSync && !pendingSync {
                    scheduleSync(1)
                }
            }
        }
    }

    private func dismissApprovalNoticeWithUndo(_ notice: ApprovalNotice) {
        Haptics.soft()
        let hadApprovalFailure = (syncState == .failed(.approvalUnsupported))
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            activeApprovalNotice = nil
            if hadApprovalFailure {
                syncState = .idle
            }
        }
        showToast(
            "已稍后隐藏",
            icon: "clock",
            iconColor: palette.secondaryInk,
            duration: 4.2,
            actionTitle: "撤销"
        ) {
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                activeApprovalNotice = notice
                if hadApprovalFailure {
                    syncState = .failed(.approvalUnsupported)
                }
            }
        }
    }

    private func memoryCandidateChip(_ candidate: MemoryCandidate) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text("✦")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.vermilion)
                .frame(width: 26, height: 26)
                .background(palette.vermilionWash, in: Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("记住这条偏好？")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                Text(verbatim: "「\(candidate.text)」")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button {
                    Haptics.success()
                    let accepted = memoryStore.acceptCandidate(
                        candidate,
                        channelName: activeChannelDisplayName,
                        sourceSnippet: pendingMemoryCandidateSourceSnippet ?? candidate.text
                    )
                    UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                        pendingMemoryCandidate = nil
                        pendingMemoryCandidateSourceSnippet = nil
                    }
                    if let entry = accepted {
                        showToast(
                            "已记住这条偏好",
                            icon: "sparkles",
                            iconColor: .vermilion,
                            duration: 4.2,
                            actionTitle: "撤销"
                        ) {
                            memoryStore.revoke(entry.id)
                            showToast("已撤销刚才的记忆")
                        }
                    } else {
                        showToast("已记住这条偏好")
                    }
                } label: {
                    Text("记住")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(Color.vermilion, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel("记住偏好：\(candidate.text)")

                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                        pendingMemoryCandidate = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(palette.secondaryInk)
                        .frame(width: 26, height: 26)
                        .background(palette.surfaceSoft.opacity(0.85), in: Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.90))
                .accessibilityLabel("忽略这条偏好建议")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .ultronGlass(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true, palette: palette)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.focusBorder.opacity(0.70), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 16)
    }

    private var eveningUnloadModeChip: some View {
        HStack(spacing: 8) {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Color.vermilion)

            Text("晚间语音卸载 · 发送后将结转未完事项并定下明日唯一锚点")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.ink)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                    isEveningUnloadMode = false
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(width: 22, height: 22)
                    .background(palette.surfaceSoft.opacity(0.82), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出晚间语音卸载模式")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
        .overlay {
            Capsule()
                .stroke(palette.hairline.opacity(0.7), lineWidth: 0.6)
                .allowsHitTesting(false)
        }
        .padding(.horizontal, 16)
    }

    private func scheduleChipTitle(for snapshot: TodayBriefSnapshot?) -> String {
        guard let snapshot, snapshot.hasAnyData else {
            return "正在整理日程与提醒…"
        }
        return snapshot.compactHeadline.replacingOccurrences(of: "项待办提醒", with: "项提醒")
    }

    private var composerContextChipsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            UltronGlassContainer(spacing: 7) {
                HStack(spacing: 7) {
                    if showScheduleContextChip {
                        contextAttachmentChip(
                            icon: "calendar",
                            iconColor: .vermilion,
                            title: scheduleChipTitle(for: contextBridge.snapshot),
                            onPreview: {
                                Haptics.soft()
                                typing = false
                                contextPreviewTarget = .schedule
                            },
                            onRemove: {
                                Haptics.soft()
                                UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                                    attachLocalSchedule = false
                                }
                            }
                        )
                    }

                    if showMemoryContextChip {
                        let count = memoryStore.enabledEntries.count
                        contextAttachmentChip(
                            icon: "sparkles",
                            iconColor: .jade,
                            title: "\(count) 条个人偏好",
                            numericValue: Double(count),
                            onPreview: {
                                Haptics.soft()
                                typing = false
                                contextPreviewTarget = .memory
                            },
                            onRemove: {
                                Haptics.soft()
                                UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                                    attachPersonalMemory = false
                                }
                            }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
        }
    }

    private func contextAttachmentChip(
        icon: String,
        iconColor: Color,
        title: String,
        numericValue: Double? = nil,
        onPreview: @escaping () -> Void,
        onRemove: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 0) {
            Button(action: onPreview) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(iconColor)
                    if let numericValue {
                        Text(title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                            .contentTransition(.numericText(value: numericValue))
                    } else {
                        Text(title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, 6)
                .padding(.vertical, 6.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("预览附带内容：\(title)")

            Rectangle()
                .fill(palette.hairline)
                .frame(width: 0.6, height: 13)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(width: 25, height: 27)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除\(title)")
        }
        .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
        .overlay {
            Capsule()
                .stroke(palette.hairline.opacity(0.65), lineWidth: 0.6)
                .allowsHitTesting(false)
        }
    }

    private func inlineRecoveryBanner(_ failure: SyncFailure) -> some View {
        HStack(spacing: 10) {
            Image(systemName: failureIcon(failure))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.amberWarm)

            VStack(alignment: .leading, spacing: 2) {
                Text(failureTitle(failure))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.ink)
                Text(failureShortHint(failure))
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            switch failure {
            case .authExpired:
                Button("去登录") {
                    Haptics.tap()
                    openSettings(destination: .accountAndNetwork)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.vermilion, in: Capsule())
                .buttonStyle(PressScaleStyle(scale: 0.94))

            case .mtlsNotConfigured:
                Button("去配置") {
                    Haptics.tap()
                    openSettings(destination: .accountAndNetwork)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.vermilion, in: Capsule())
                .buttonStyle(PressScaleStyle(scale: 0.94))

            case .network, .invalidResponse:
                if activeSessionID != nil {
                    Button("同步核对") {
                        Haptics.tap()
                        restore()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.vermilion, in: Capsule())
                    .buttonStyle(PressScaleStyle(scale: 0.94))
                } else {
                    HStack(spacing: 6) {
                        if lastFailedNewChatDraft != nil {
                            Button("恢复草稿") {
                                restoreFailedNewChatDraft()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Color.vermilion, in: Capsule())
                            .buttonStyle(PressScaleStyle(scale: 0.94))
                        }

                        Button("检查连接") {
                            Haptics.tap()
                            openSettings(destination: .accountAndNetwork)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(palette.surface.opacity(0.9), in: Capsule())
                        .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.6))
                        .buttonStyle(PressScaleStyle(scale: 0.94))
                    }
                }

            case .approvalUnsupported:
                Button {
                    syncState = .idle
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(6)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .ultronGlass(
            .tinted(Color.amberWarm.opacity(palette.isDark ? 0.28 : 0.18)),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous),
            interactive: true,
            palette: palette
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.amberWarm.opacity(palette.isDark ? 0.34 : 0.26), lineWidth: 0.8)
                .allowsHitTesting(false)
        }
    }

    private var composerQuickMenu: some View {
        Menu {
            Section {
                if live {
                    Button {
                        openCreateChannel()
                    } label: {
                        Label("新建频道", systemImage: "folder.badge.plus")
                    }
                    .disabled(isSending)

                    if activeCustomChannelAppearance != nil || pendingChannel != nil {
                        Button {
                            selectPrimaryChannelFromDrawer()
                        } label: {
                            Label("回到「全部」主频道", systemImage: "sparkles")
                        }
                        .disabled(isSending)
                    }
                }
            }

            Section("回复语气") {
                ForEach(CommunicationTone.allCases) { tone in
                    let isSelected = (effectiveToneForMenu == tone)
                    Button {
                        selectSessionTone(tone)
                    } label: {
                        Label(
                            "\(tone.title) · \(tone.subtitle)",
                            systemImage: isSelected ? "checkmark.circle.fill" : tone.symbol
                        )
                    }
                    .disabled(isSending)
                }
            }

            Section("附带端侧上下文") {
                if contextBridge.hasAnyAuthorization {
                    Button {
                        toggleScheduleAttachment()
                    } label: {
                        Label(
                            attachLocalSchedule ? "已附带今日全景近况" : "附带今日全景近况",
                            systemImage: attachLocalSchedule ? "checkmark.circle.fill" : "calendar"
                        )
                    }
                    .disabled(isSending)
                } else {
                    Button {
                        Haptics.tap()
                        typing = false
                        capabilitiesShortcutsInitialExpanded = false
                        capabilitiesSheet = .bridge
                    } label: {
                        Label("附带今日全景近况（去开启）", systemImage: "calendar.badge.plus")
                    }
                }

                let enabledPrefCount = memoryStore.enabledEntries.count
                if enabledPrefCount > 0 {
                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                            attachPersonalMemory.toggle()
                        }
                    } label: {
                        Label(
                            attachPersonalMemory
                                ? "已附带我的个人偏好（\(enabledPrefCount)）"
                                : "附带我的个人偏好（\(enabledPrefCount)）",
                            systemImage: attachPersonalMemory ? "checkmark.circle.fill" : "sparkles"
                        )
                    }
                    .disabled(isSending)
                } else {
                    Button {
                        Haptics.tap()
                        typing = false
                        capabilitiesSheet = .memory
                    } label: {
                        Label("设置我的个人偏好…", systemImage: "person.text.rectangle")
                    }
                }
            }

            Section {
                if live {
                    if activeSessionID != nil {
                        Button {
                            if isPreviewMode {
                                showToast("对话已是最新状态")
                            } else {
                                restore()
                            }
                        } label: {
                            Label("重新同步", systemImage: "arrow.clockwise")
                        }
                        .disabled(isSending)
                    }
                } else {
                    Button {
                        typing = false
                        settings = true
                    } label: {
                        Label("连接 Hermes", systemImage: "network")
                    }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 19.5, weight: .regular))
                .foregroundStyle(palette.ink.opacity(0.86))
                .frame(width: 36, height: UltronDockMetrics.composerActionSize)
                .contentShape(Rectangle())
        }
        #if os(macOS)
        .menuStyle(.button)
        .buttonStyle(.plain)
        #endif
        .disabled(isSending)
        .opacity(isSending ? 0.45 : 1)
        .accessibilityLabel("快捷操作")
    }

    private var primaryComposerSymbolName: String {
        switch composerActionState {
        case .needsSync: return "arrow.clockwise"
        case .voice: return "mic.fill"
        case .ready, .queueReady, .empty, .sending: return "arrow.up"
        }
    }

    private var primaryComposerIconColor: Color {
        switch composerActionState {
        case .ready, .queueReady, .voice:
            return palette.composerActionForeground
        case .needsSync, .sending:
            return Color.white
        case .empty:
            return palette.tertiaryInk
        }
    }

    private var primaryComposerAccessibilityLabel: String {
        switch composerActionState {
        case .sending: return "取消当前回合"
        case .queueReady: return "加入发送队列"
        case .needsSync: return "先同步当前对话"
        case .ready: return isEveningUnloadMode ? "发送晚间卸载" : "发送"
        case .voice: return "端侧语音速记"
        case .empty: return "发送"
        }
    }

    private var composer: some View {
        Group {
            if isChatVoiceActive && !isHoldToTalkActive {
                voiceListeningComposer
                    .frame(maxWidth: .infinity, minHeight: UltronDockMetrics.composerMinHeight)
                    .ultronGlass(
                        .regular,
                        in: RoundedRectangle(cornerRadius: UltronDockMetrics.composerCornerRadius, style: .continuous),
                        interactive: false,
                        native: false,
                        palette: palette
                    )
                    .overlay {
                        VoiceWarmGlowRing(
                            active: isChatVoiceActive,
                            isCancelling: holdToTalkCancelTriggered && voiceCaptureTarget == .chat,
                            isFocused: typing,
                            cornerRadius: UltronDockMetrics.composerCornerRadius,
                            palette: palette
                        )
                    }
                    .shadow(color: (typing || isChatVoiceActive) ? palette.focusGlow : .clear, radius: 12, x: 0, y: 2)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.97, anchor: .bottom))
                    )
            } else {
                standardComposer
                    .transition(.opacity)
            }
        }
    }

    private var standardComposer: some View {
        let holdingChatMic = isHoldToTalkActive && voiceCaptureTarget == .chat
        let fieldLeadingInset: CGFloat = holdingChatMic ? 0 : 2

        return AdaptiveComposerContainer(
            text: holdingChatMic ? "" : (activeClarifyReview?.prefillText ?? draft),
            sessionIdentity: currentDraftKey,
            hasLeading: !holdingChatMic && activeClarifyReview == nil,
            leadingReserveWidth: 36,
            trailingTypingReserveWidth: UltronDockMetrics.composerActionSize,
            cornerRadiusSingle: UltronDockMetrics.composerCornerRadius,
            cornerRadiusStacked: UltronDockMetrics.composerExpandedCornerRadius,
            minHeight: UltronDockMetrics.composerMinHeight,
            isFocused: typing,
            isVoiceActive: isChatVoiceActive,
            isVoiceCancelling: holdToTalkCancelTriggered && voiceCaptureTarget == .chat,
            palette: palette,
            inlineFieldLeadingInset: fieldLeadingInset,
            appliesGlassShell: true,
            leading: {
                if activeClarifyReview == nil { composerQuickMenu }
            },
            field: {
                if holdingChatMic {
                    HStack(spacing: 8) {
                        VoiceLiveWaveformLeaf(engine: voiceEngine, palette: palette)

                        if !trimmed.isEmpty {
                            Text(verbatim: draft)
                                .font(.subheadline)
                                .foregroundStyle(palette.ink)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            ShimmerText("正在端侧聆听，直接开口说…", font: .subheadline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        VoiceLiveElapsedLeaf(engine: voiceEngine, palette: palette)
                    }
                    .padding(.leading, 8)
                    .padding(.vertical, 6)
                } else if let review = activeClarifyReview {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("此回复由提问卡片整理，请在发送前核对。")
                            .font(.caption2)
                            .foregroundStyle(palette.tertiaryInk)
                        HStack(alignment: .top, spacing: 8) {
                            Text(verbatim: review.prefillText)
                                .font(.subheadline)
                                .foregroundStyle(palette.ink)
                                .lineLimit(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button { editClarifyReview(review.id) } label: {
                                Image(systemName: "pencil")
                                    .frame(width: 32, height: 32)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.secondaryInk)
                            .disabled(isSubmittingServerRequestID != nil)
                            .help("修改回答")
                            .accessibilityLabel("修改回答")
                        }
                    }
                    .padding(.vertical, 6)
                } else {
                    TextField(
                        isReplyFocusActive
                            ? composerPlaceholder
                            : (isSending ? "继续输入，将自动排队发送…" : composerPlaceholder),
                        text: $draft,
                        axis: .vertical
                    )
                    .font(.body)
                    .foregroundStyle(palette.ink)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .focused($typing)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    #if os(macOS)
                    .onSubmit { handlePrimaryComposerAction() }
                    #endif
                }
            },
            trailing: {
                    HStack(spacing: 6) {
                        if !holdingChatMic && composerActionState != .sending && activeClarifyReview == nil {
                        Button {
                            startVoiceCapture(eveningUnload: false, target: .chat)
                        } label: {
                            Image(systemName: "mic")
                                .font(.system(size: 19, weight: .regular))
                                .foregroundStyle(palette.ink.opacity(0.86))
                                .frame(width: 34, height: UltronDockMetrics.composerActionSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.90))
                        .opacity(holdingChatMic ? 0 : 1)
                        .allowsHitTesting(!holdingChatMic)
                        .accessibilityLabel("语音听写")
                        }

                if holdingChatMic || composerActionState == .voice {
                        if holdingChatMic || !isReplyFocusActive {
                            let micFill: Color = holdingChatMic
                                ? (holdToTalkCancelTriggered ? palette.surfaceSoft : Color.vermilion)
                                : palette.composerActionFill
                            let micForeground: Color = holdingChatMic
                                ? (holdToTalkCancelTriggered ? Color.vermilion : Color.white)
                                : palette.composerActionForeground
                            Image(systemName: holdingChatMic
                                ? (holdToTalkCancelTriggered ? "mic.slash.fill" : "mic.fill")
                                : "waveform")
                                .font(.system(size: holdingChatMic ? 16 : 17, weight: .semibold))
                                .foregroundStyle(micForeground)
                                .frame(
                                    width: UltronDockMetrics.composerActionSize,
                                    height: UltronDockMetrics.composerActionSize
                                )
                                .background(micFill, in: Circle())
                                .scaleEffect(holdingChatMic && !reduceMotion ? 1.08 : sendPopScale)
                                .contentShape(Circle())
                                .gesture(holdOrTapVoiceGesture(target: .chat))
                                .accessibilityElement(children: .ignore)
                                .accessibilityAddTraits(.isButton)
                                .accessibilityLabel(holdingChatMic ? "端侧语音速记（按住说话）" : "端侧语音速记（轻点或按住说话）")
                        }
                } else {
                    Button(action: handlePrimaryComposerAction) {
                        ZStack {
                            if let review = activeClarifyReview, isSubmittingServerRequestID == review.id {
                                ProgressView().controlSize(.small).tint(palette.composerActionForeground)
                            } else if composerActionState == .sending {
                                Image(systemName: "stop.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(Color.white)
                                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                            } else {
                                Image(systemName: primaryComposerSymbolName)
                                    .font(.system(size: composerActionState == .needsSync ? 15 : 16, weight: .semibold))
                                    .foregroundStyle(primaryComposerIconColor)
                                    .contentTransition(.symbolEffect(.replace.downUp))
                                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                            }
                        }
                        .frame(
                            width: UltronDockMetrics.composerActionSize,
                            height: UltronDockMetrics.composerActionSize
                        )
                        .background(sendButtonBackground, in: Circle())
                        .scaleEffect(sendPopScale)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.90))
                    .disabled(composerActionState == .empty)
                    .accessibilityLabel(primaryComposerAccessibilityLabel)
                    .animation(UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion), value: composerActionState)
                    .onChange(of: composerActionState) { oldState, newState in
                        if (oldState == .empty || oldState == .voice || oldState == .sending)
                            && (newState == .ready || newState == .queueReady || newState == .needsSync) {
                            Haptics.soft()
                            if !reduceMotion {
                                sendPopScale = 0.86
                                withAnimation(UltronMotion.pop) {
                                    sendPopScale = 1.0
                                }
                            }
                        }
                    }
                }
                    }
            }
        )
    }

    private var voiceListeningComposer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isEveningUnloadMode {
                HStack(spacing: 5.5) {
                    PulseDot(color: .vermilion, size: 4.5, active: voiceCaptureState == .listening)
                        .frame(width: 10, height: 10)
                    Text("晚间 60 秒语音卸载 · 自由口述今日收尾")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.vermilion)
                    Spacer(minLength: 0)
                    Text("端侧转写")
                        .font(.caption2)
                        .foregroundStyle(palette.tertiaryInk)
                }
            }

            Group {
                if voiceCaptureState == .requesting {
                    ShimmerText("正在准备端侧语音听写…", font: .subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if !trimmed.isEmpty {
                    Text(verbatim: draft)
                        .font(.body)
                        .foregroundStyle(palette.ink)
                        .lineSpacing(3.5)
                        .lineLimit(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ShimmerText(
                        isEveningUnloadMode
                            ? "随便说说今天的事，仅在设备端离线转写…"
                            : "正在端侧聆听，直接开口说…",
                        font: .subheadline
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 5)
            .padding(.top, isEveningUnloadMode ? 0 : 4)
            .frame(minHeight: 26, alignment: .leading)

            HStack(spacing: 12) {
                Button {
                    cancelVoiceCapture()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryInk)
                        .frame(
                            width: UltronDockMetrics.composerActionSize,
                            height: UltronDockMetrics.composerActionSize
                        )
                        .background(palette.surfaceSoft.opacity(palette.isDark ? 0.78 : 0.90), in: Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.90))
                .accessibilityLabel("取消语音听写")

                Spacer(minLength: 4)

                VoiceLiveMeterCapsuleLeaf(engine: voiceEngine, palette: palette)

                Spacer(minLength: 4)

                Button {
                    finishVoiceCapture()
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(
                            width: UltronDockMetrics.composerActionSize,
                            height: UltronDockMetrics.composerActionSize
                        )
                        .background(Color.vermilion, in: Circle())
                        .shadow(
                            color: Color.vermilion.opacity(palette.isDark ? 0.30 : 0.22),
                            radius: 8,
                            x: 0,
                            y: 3
                        )
                }
                .buttonStyle(PressScaleStyle(scale: 0.90))
                .accessibilityLabel("完成停止语音听写")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    private var sendButtonBackground: Color {
        if activeClarifyReview != nil { return palette.composerActionFill }
        switch composerActionState {
        case .sending: return Color.vermilion.opacity(0.88)
        case .needsSync: return Color.amberWarm
        case .ready, .queueReady, .voice: return palette.composerActionFill
        case .empty: return palette.surfaceSoft.opacity(palette.isDark ? 0.82 : 0.88)
        }
    }

    private func resolvedToastPlacement(for notice: ToastNotice) -> ToastPlacement {
        guard notice.placement == .bottom else { return .top }
        if !showHistory
            && !isShowingChannelHome
            && selectedTab == .chat
            && (!pendingServerRequests.isEmpty || activeApprovalNotice != nil || isReplyFocusActive) {
            return .top
        }
        return .bottom
    }

    private var bottomToastOffset: CGFloat {
        if showHistory {
            return 16
        }
        if isShowingChannelHome {
            return 10 + UltronDockMetrics.composerMinHeight + 12
        }
        switch selectedTab {
        case .chat:
            if showsExpandedDockClearance(for: .chat) {
                return 8 + UltronDockMetrics.barHeight + 8 + UltronDockMetrics.composerMinHeight + 8
            }
            if showsCollapsedDroplet {
                return 8 + max(UltronDockMetrics.dropletSize, UltronDockMetrics.composerMinHeight) + 8
            }
            return 8 + UltronDockMetrics.composerMinHeight + 8
        case .today:
            if showsExpandedDockClearance(for: .today) {
                return 8 + UltronDockMetrics.barHeight + 8 + UltronDockMetrics.composerMinHeight + 8
            }
            if showsCollapsedDroplet {
                return 8 + max(UltronDockMetrics.dropletSize, UltronDockMetrics.composerMinHeight) + 8
            }
            return 8 + UltronDockMetrics.composerMinHeight + 8
        case .memory:
            if showsExpandedDockRow {
                return 8 + UltronDockMetrics.barHeight + 8
            }
            return 8 + UltronDockMetrics.dropletSize + 8
        }
    }

    private func dismissToastNow() {
        toastTask?.cancel()
        toastTask = nil
        UltronMotion.perform(UltronMotion.crossfade, reduceMotion: reduceMotion) {
            toastNotice = nil
        }
    }

    private func toastPill(_ notice: ToastNotice) -> some View {
        HStack(spacing: 8) {
            Image(systemName: notice.icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(notice.iconColor)

            Text(verbatim: notice.text)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            if let actionTitle = notice.actionTitle {
                Rectangle()
                    .fill(palette.hairline)
                    .frame(width: 0.7, height: 13)

                Button {
                    Haptics.soft()
                    let action = notice.action
                    dismissToastNow()
                    action?()
                } label: {
                    Text(verbatim: actionTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.vermilion)
                }
                .buttonStyle(.plain)
            }

            if notice.showsDismissButton {
                Button {
                    Haptics.soft()
                    dismissToastNow()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提示")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
        .ultronGlass(
            .regular,
            in: Capsule(),
            interactive: notice.actionTitle != nil || notice.showsDismissButton,
            palette: palette
        )
    }

    private func bottomToastBar(_ notice: ToastNotice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: notice.icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(notice.iconColor)

            Text(verbatim: notice.text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let actionTitle = notice.actionTitle {
                Button {
                    Haptics.soft()
                    let action = notice.action
                    dismissToastNow()
                    action?()
                } label: {
                    Text(verbatim: actionTitle)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if notice.showsDismissButton {
                Button {
                    Haptics.soft()
                    dismissToastNow()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭提示")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, (notice.showsDismissButton || notice.actionTitle != nil) ? 8 : 14)
        .frame(minHeight: 44)
        .background(
            palette.surface,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.9)
                .allowsHitTesting(false)
        }
        .shadow(color: palette.shadow, radius: 12, x: 0, y: 4)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Helper Formatting

    private static let shortTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private func refreshCachedFollowUpSuggestions(allowWhileSending: Bool = false) {
        guard (allowWhileSending || !isSending),
              let last = lines.last,
              !last.mine,
              !last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            cachedFollowUpLineID = nil
            cachedFollowUpChips = []
            return
        }
        let assistantMemo = UltronMessageMemo.assistantPayload(
            for: last.id,
            text: last.text,
            isStreaming: false
        )
        let proseTrimmed = assistantMemo.split.prose.trimmingCharacters(in: .whitespacesAndNewlines)
        let suggestionSource = proseTrimmed.isEmpty
            ? assistantMemo.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            : proseTrimmed
        guard !suggestionSource.isEmpty else {
            cachedFollowUpLineID = nil
            cachedFollowUpChips = []
            return
        }
        cachedFollowUpLineID = last.id
        cachedFollowUpChips = FollowUpEngine.suggestions(
            for: suggestionSource,
            channelName: currentTitle
        )
    }

    private func focusChatComposerDeferred() {
        Task { @MainActor in
            await Task.yield()
            guard selectedTab == .chat,
                  !showHistory,
                  !settings,
                  channelEditorTarget == nil,
                  channelInstructionsTarget == nil,
                  channelCustomizeTarget == nil,
                  presentedDocument == nil,
                  !isShowingChannelHome,
                  presentedWorkspace == nil,
                  presentedTaskThread == nil,
                  presentedTaskThreadDocument == nil else { return }
            typing = true
        }
    }

    private func focusTaskComposerDeferred() {
        Task { @MainActor in
            await Task.yield()
            guard selectedTab == .today, !showHistory, !settings else { return }
            typingTask = true
        }
    }

    private static func splitQuotedReply(from text: String) -> (quote: String?, body: String) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let prefix = "[引用消息]\n"
        guard normalized.hasPrefix(prefix) else { return (nil, text) }
        let rest = normalized.dropFirst(prefix.count)
        let rawLines = rest.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var quoteLines: [String] = []
        var idx = 0
        while idx < rawLines.count {
            let line = rawLines[idx]
            if line.hasPrefix("> ") {
                quoteLines.append(String(line.dropFirst(2)))
                idx += 1
            } else if line == ">" {
                quoteLines.append("")
                idx += 1
            } else if line.hasPrefix(">") {
                quoteLines.append(String(line.dropFirst()))
                idx += 1
            } else {
                break
            }
        }
        guard !quoteLines.isEmpty else { return (nil, text) }
        while idx < rawLines.count && rawLines[idx].trimmingCharacters(in: .whitespaces).isEmpty {
            idx += 1
        }
        let body = rawLines[idx...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty else { return (nil, text) }
        return (quote, body.isEmpty ? text : body)
    }

    private func beginReplyQuote(for line: Line) {
        let cleanedSource: String
        if line.mine {
            let memo = UltronMessageMemo.userPayload(for: line.text, splitQuote: Self.splitQuotedReply)
            cleanedSource = memo.displayBody
        } else {
            let assistantMemo = UltronMessageMemo.assistantPayload(
                for: line.id,
                text: line.text,
                isStreaming: false
            )
            let proseTrimmed = assistantMemo.split.prose.trimmingCharacters(in: .whitespacesAndNewlines)
            cleanedSource = proseTrimmed.isEmpty
                ? assistantMemo.displayText
                : proseTrimmed
        }
        let collapsed = cleanedSource
            .replacingOccurrences(of: "```", with: "")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return }
        let preview = collapsed.count > 120 ? String(collapsed.prefix(120)) + "…" : collapsed
        Haptics.soft()
        longPressTarget = nil
        #if os(iOS)
        let focusAnim = ChatInteractionMotion.replyFocus
        #else
        let focusAnim = UltronMotion.chrome
        #endif
        UltronMotion.perform(focusAnim, reduceMotion: reduceMotion) {
            activeReplyQuote = ReplyQuoteContext(
                lineID: line.id,
                senderLabel: line.mine ? "我" : "Ultron",
                previewText: preview,
                isMine: line.mine,
                fullText: line.text
            )
        }
        focusChatComposerDeferred()
    }

    private func openSettings(destination: SettingsView.InitialDestination = .root) {
        typing = false
        settingsInitialDestination = destination
        settings = true
    }

    private func handleConversationLink(_ url: URL) -> OpenURLAction.Result {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return .systemAction
        }
        #if os(iOS)
        if linksMode == "inApp" {
            Haptics.soft()
            typing = false
            inAppBrowserItem = InAppBrowserItem(url: url)
            return .handled
        }
        #endif
        return .systemAction
    }

    private func relativeLabel(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) { return "昨天" }
        return date.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN")))
    }

    private func failureIcon(_ failure: SyncFailure) -> String {
        switch failure {
        case .authExpired: return "person.crop.circle.badge.exclamationmark"
        case .mtlsNotConfigured: return "lock.doc"
        case .invalidResponse: return "exclamationmark.triangle"
        case .network: return "wifi.slash"
        case .approvalUnsupported: return "hand.raised"
        }
    }

    private func failureTitle(_ failure: SyncFailure) -> String {
        switch failure {
        case .authExpired: return "登录状态已过期"
        case .mtlsNotConfigured:
            return requiresClientCertInConfig ? "请先完成连接端点与证书配置" : "请先配置 HTTPS 连接端点"
        case .invalidResponse: return "服务返回异常"
        case .network(let title): return title
        case .approvalUnsupported: return "此操作需要确认"
        }
    }

    private func failureDetail(_ failure: SyncFailure) -> String {
        switch failure {
        case .authExpired: return "刷新登录态未能通过，请前往设置重新通过 Authentik 登录。"
        case .mtlsNotConfigured:
            return requiresClientCertInConfig
                ? "请前往「设置 → 连接与账户」填写合法 HTTPS 端点并导入 .p12 客户端证书（若无需 mTLS 可关闭强制开关）。"
                : "请前往「设置 → 连接与账户」填写合法 HTTPS 端点。"
        case .invalidResponse: return "Hermes 返回的数据格式异常，并非网络连接中断。请稍后同步核对。"
        case .network: return "暂时无法经原生 HTTPS 连上 Hermes。客户端不会重复发送消息，请检查网络或连接设置。"
        case .approvalUnsupported: return "当前版本暂不支持在手机端审批该操作。"
        }
    }

    private func failureShortHint(_ failure: SyncFailure) -> String {
        switch failure {
        case .authExpired: return "重新登录后即可恢复续聊。"
        case .mtlsNotConfigured:
            return requiresClientCertInConfig ? "补齐 HTTPS 端点与客户端证书后即可直连。" : "填写合法 HTTPS 端点后即可直连。"
        case .invalidResponse: return "并非断网，请核对服务端状态或查看诊断。"
        case .network:
            return activeSessionID == nil
                ? "未建立新会话，可恢复草稿或检查连接设置。"
                : "不会重复发送消息，请核对后重试。"
        case .approvalUnsupported: return "当前版本暂不支持操作审批。"
        }
    }

    private func showToast(
        _ text: String,
        icon: String = "checkmark.circle.fill",
        iconColor: Color = .jade,
        duration: Double = 1.8,
        actionTitle: String? = nil,
        showsDismissButton: Bool = false,
        placement: ToastPlacement = .top,
        action: (() -> Void)? = nil
    ) {
        Haptics.soft()
        toastTask?.cancel()
        let notice = ToastNotice(
            icon: icon,
            iconColor: iconColor,
            text: text,
            actionTitle: actionTitle,
            action: action,
            showsDismissButton: showsDismissButton,
            placement: placement
        )
        UltronMotion.perform(UltronMotion.toast, reduceMotion: reduceMotion) {
            toastNotice = notice
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            UltronMotion.perform(UltronMotion.crossfade, reduceMotion: reduceMotion) {
                if toastNotice?.id == notice.id {
                    toastNotice = nil
                }
            }
        }
    }

    // MARK: - Lifecycle & Preview Bootstrapping

    private func bootstrap() {
        guard !hasAppeared else { return }
        hasAppeared = true

        #if DEBUG
        if let scene = PreviewScene.current {
            applyPreviewScene(scene)
            if let link = pendingDeepLink {
                receiveDeepLink(link)
            }
            return
        }
        #endif

        live = gateway.hasCredentials
        applyAccountNamespace(authenticated: live)
        cloudSync.attach(
            gateway: gateway,
            channels: channels,
            tasks: taskStore,
            memory: memoryStore,
            rhythm: lifeRhythm,
            documents: documentStore
        )

        if live {
            Task {
                await gateway.ensureFreshTokenSilently()
                if live {
                    applyAccountNamespace(authenticated: true)
                }
            }
            Task { await performCloudSyncPullAndReconcile() }
            // 0ms instant hydration of cached history list
            let cachedHistory = snapshotCache.loadConversations()
            if !cachedHistory.isEmpty {
                history = cachedHistory
            }

            // Primary-channel priority: enter「全部」primary channel first, else last active session,
            // else quietly stay on「全部」welcome canvas without forcing a blank session.
            let launchSessionID = resolveColdLaunchSessionID(cachedHistory: cachedHistory)
            if let targetID = launchSessionID {
                isComposingInUnboundPrimaryChannel = false
                pendingRestoreSessionID = targetID
                hydrateCachedConversationIfAvailable(for: targetID, historySource: cachedHistory)
                restore(targetID)
            } else {
                currentTitle = ChannelStore.primaryChannelName
                isComposingInUnboundPrimaryChannel = (channels.primaryProfile() == nil)
                // Quietly pre-warm history so the channel drawer is ready on first swipe.
                loadHistory(silent: !history.isEmpty)
            }
            refreshRoutines()
        }
        lifeRhythm.reloadFromStorage()
        recordNightActiveAnchorIfNeeded(label: "夜间打开 Ultron")
        DispatchQueue.main.async {
            handlePendingIntentAction()
        }
        if let link = pendingDeepLink {
            receiveDeepLink(link)
        }
        Task(priority: .utility) {
            await contextBridge.refreshAllStatuses()
            if contextBridge.hasAnyAuthorization {
                await contextBridge.refreshSnapshot()
            }
        }
    }

    private func syncCloudNow() {
        #if DEBUG
        if isPreviewMode {
            cloudSync.seedPreview(status: .synced(Date()), revision: max(4, cloudSync.revision + 1))
            showToast("已同步至 VPS", icon: "checkmark.icloud", iconColor: .jade)
            return
        }
        #endif
        guard live else {
            openSettings(destination: .accountAndNetwork)
            return
        }
        Task {
            await cloudSync.flush(
                gateway: gateway,
                channels: channels,
                tasks: taskStore,
                memory: memoryStore,
                rhythm: lifeRhythm,
                documents: documentStore
            )
            await performCloudSyncPullAndReconcile()
            if case .synced = cloudSync.status, !cloudSync.hasPendingChanges {
                showToast("已同步至 VPS", icon: "checkmark.icloud", iconColor: .jade)
            }
        }
    }

    private func resolvedCloudSyncNamespace(authenticated: Bool? = nil) -> String {
        let isAuthenticated = authenticated ?? live
        let endpointURL = MTLSConfigStore.normalizedEndpoint(MTLSConfigStore.load().endpoint)
            ?? URL(string: Gateway.effectiveAuthRoot)
        let hostPart: String = {
            guard let url = endpointURL, let host = url.host?.lowercased(), !host.isEmpty else {
                return ""
            }
            if let port = url.port {
                return "\(host):\(port)"
            }
            return host
        }()
        guard !hostPart.isEmpty else { return "" }
        guard isAuthenticated else { return hostPart }
        if let accountID = gateway.accountIdentifier, !accountID.isEmpty {
            return "\(hostPart)#\(accountID)"
        }
        return "\(hostPart)#signed-in"
    }

    private func applyAccountNamespace(authenticated: Bool) {
        let ns = resolvedCloudSyncNamespace(authenticated: authenticated)
        documentStore.switchNamespace(ns)
        cloudSync.configureNamespace(ns)
    }

    private func performCloudSyncPullAndReconcile() async {
        guard live, !isPreviewMode else { return }
        await cloudSync.pull(
            gateway: gateway,
            channels: channels,
            tasks: taskStore,
            memory: memoryStore,
            rhythm: lifeRhythm,
            documents: documentStore
        )
        // If this device launched into empty「全部」and the VPS already has a bound primary channel, load it smoothly.
        let archivedIDs = Set(trashHistory.map(\.id))
        if lines.isEmpty,
           activeSessionID == nil,
           pendingChannel == nil,
           !isSending,
           !syncState.isSyncing {
            if let syncedPrimary = channels.primaryProfile(),
               !syncedPrimary.id.isEmpty,
               !archivedIDs.contains(syncedPrimary.id),
               (history.isEmpty || history.contains(where: { $0.id == syncedPrimary.id })) {
                isComposingInUnboundPrimaryChannel = false
                pendingRestoreSessionID = syncedPrimary.id
                hydrateCachedConversationIfAvailable(for: syncedPrimary.id, historySource: history)
                restore(syncedPrimary.id)
            } else if channels.primaryProfile() == nil {
                isComposingInUnboundPrimaryChannel = true
            }
        }
    }

    private func handleTransportConfigChanged() {
        guard !isPreviewMode else { return }
        cancelActiveTurnIfNeeded(closeGateway: false)
        directLatencyMs = nil
        transportConfigRevision += 1
        gateway.reloadTransport()
        applyAccountNamespace(authenticated: live)
        if live && phase == .active {
            Task {
                await gateway.ensureFreshTokenSilently()
                if live {
                    applyAccountNamespace(authenticated: true)
                }
            }
        }
    }

    private func resolveColdLaunchSessionID(cachedHistory: [Conversation]) -> String? {
        let archivedIDs = Set(trashHistory.map(\.id))
        let hasCachedList = !cachedHistory.isEmpty
        let activeCachedIDs = Set(cachedHistory.map(\.id))

        func isValidLaunchTarget(_ id: String) -> Bool {
            guard !id.isEmpty, !archivedIDs.contains(id) else { return false }
            // Never auto-resume an archived or absent session once an active conversation list is cached.
            return !hasCachedList || activeCachedIDs.contains(id)
        }

        if let primary = channels.primaryProfile(), isValidLaunchTarget(primary.id) {
            return primary.id
        }
        if let selected = gateway.selected, isValidLaunchTarget(selected) {
            return selected
        }
        return cachedHistory.first(where: { !$0.isEmpty && !archivedIDs.contains($0.id) })?.id
    }

    private func hydrateCachedConversationIfAvailable(for sessionID: String, historySource: [Conversation]) {
        if snapshotCache.isHot(sessionID),
           let cachedLines = snapshotCache.loadLines(for: sessionID),
           !cachedLines.isEmpty {
            applyHydratedCachedLines(cachedLines, for: sessionID, historySource: historySource)
            return
        }
        // Offload cold disk decode from main actor via `loadLinesAsync(for:)`.
        Task {
            guard let cachedLines = await snapshotCache.loadLinesAsync(for: sessionID),
                  !cachedLines.isEmpty else { return }
            guard !Task.isCancelled, pendingChannel == nil, activeSessionID == sessionID, lines.isEmpty else { return }
            applyHydratedCachedLines(cachedLines, for: sessionID, historySource: historySource)
        }
    }

    private func applyHydratedCachedLines(_ cachedLines: [Line], for sessionID: String, historySource: [Conversation]) {
        lines = cachedLines
        confirmedEmpty = false
        if let profile = channels.profile(for: sessionID), !profile.trimmedName.isEmpty {
            currentTitle = profile.trimmedName
        } else if let match = historySource.first(where: { $0.id == sessionID }) {
            currentTitle = channels.displayName(for: match)
        }
        if let match = historySource.first(where: { $0.id == sessionID }) {
            currentSessionDate = match.date
        }
        refreshCachedFollowUpSuggestions()
        scheduleDocumentIngestion(for: cachedLines, sessionID: sessionID, channelName: currentTitle)
    }

    private func mergeSyncedLines(existing: [Line], incoming: [Line]) -> [Line] {
        var merged: [Line] = []
        merged.reserveCapacity(incoming.count)
        for (idx, item) in incoming.enumerated() {
            if idx < existing.count,
               existing[idx].mine == item.mine,
               existing[idx].text == item.text {
                var kept = existing[idx]
                if !item.steps.isEmpty {
                    kept.steps = item.steps
                }
                merged.append(kept)
            } else {
                merged.append(item)
            }
        }
        return merged
    }

    #if DEBUG
    private func applyPreviewScene(_ scene: PreviewScene) {
        var tx = Transaction(animation: nil)
        tx.disablesAnimations = true
        withTransaction(tx) {
            live = true
            directLatencyMs = 64
            previewMTLSConfiguration = PreviewScene.sampleV13MTLSConfiguration
            previewMTLSIdentity = PreviewScene.sampleV13MTLSIdentity
            settingsInitialDestination = .root
            deltas = 38
            history = PreviewScene.sampleHistory
            trashHistory = PreviewScene.sampleTrash
            hasLoadedTrash = true
            channels.seedPreview(PreviewScene.sampleChannels)
            snapshotCache.seedPreview(
                conversations: PreviewScene.sampleHistory,
                linesBySession: [
                    PreviewScene.primarySessionID: PreviewScene.sampleLongLines,
                    PreviewScene.projectChannelSessionID: PreviewScene.sampleChannelChatLines
                ],
                enabled: true
            )
            contextBridge.seedPreview(
                calendar: .notDetermined,
                reminders: .notDetermined,
                health: .notDetermined,
                notification: .notDetermined,
                contacts: .notDetermined,
                location: .notDetermined,
                snapshot: nil
            )
            memoryStore.seedPreview([])
            taskStore.seedPreview([])
            documentStore.seedPreviewDocuments([])
            lifeRhythm.seedPreview(schedule: SleepSchedule(), signals: [], focusName: nil)
            routineStore.seedPreview(jobs: [], inbox: [])
            voiceEngine.seedPreview(listening: false, transcript: "", audioLevel: 0, elapsedSeconds: 0)
            voiceCaptureState = .idle
            cloudSync.seedPreview(status: .synced(Date()), revision: 4)
            tabTransitionCleanupTask?.cancel()
            tabTransitionCleanupTask = nil
            activeTabTransitionPages = []
            selectedTab = .chat
            dockCollapsedByScroll = false
            scrollBox.reset()
            attachLocalSchedule = false
            attachPersonalMemory = false
            sessionToneOverride = nil
            taskDraft = ""
            previewExpandPulseDetail = false
            previewMemoryDisplayMode = .chronicle
            capabilitiesSheet = nil
            capabilitiesShortcutsInitialExpanded = false
            contextPreviewTarget = nil
            isEveningUnloadMode = false
            voiceDraftPrefix = ""
            taskVoiceDraftPrefix = ""
            voiceCaptureTarget = .chat
            isHoldToTalkActive = false
            holdToTalkCancelTriggered = false
            holdDidEngage = false
            draftUsedVoiceCapture = false
            pendingMemoryCandidate = nil
            pendingMemoryCandidateSourceSnippet = nil
            activeApprovalNotice = nil
            pendingServerRequests = []
            isSubmittingServerRequestID = nil
            clearAllClarifyTransientState()
            activeReplyQuote = nil
            longPressTarget = nil
            selectableTextItem = nil
            reactionStore.clearAll()
            queuedPrompts = []
            toastNotice = nil
            presentedDocument = nil
            clearActiveRevision()
            rejectedRevision = nil
            isShowingChannelHome = false
            presentedWorkspace = nil
            presentedTaskThread = nil
            presentedTaskThreadDocument = nil
            clearActiveDispatchedTask()
            taskPreResolveStatus.removeAll()
            pendingSheetHandoff = nil
            revisionDocIDByLineID = [:]
            taskThreadIDByLineID = [:]
            dismissedCandidateLineIDs = []
            expandedLineageLineIDs = []
            expandedContextLineIDs = []
            newReplyDividerBeforeLineID = nil
            pendingNewReplyDividerForSessionID = nil
            showScrollToBottom = false
            hasUnreadBelowBottom = false
            timestampReveal.reset()
            drawerMotion.reset()
            rowFrameRegistry.clear()
            cachedFollowUpLineID = nil
            cachedFollowUpChips = []
            pendingChannel = nil
            isComposingInUnboundPrimaryChannel = (scene == .home)
            pendingRestoreSessionID = nil
            switchingToSessionID = nil
            syncTaskSessionID = nil
            pendingTrashReload = false
            channelEditorTarget = nil
            channelEditorInitialExpanded = false
            channelEditorInitialFocusInstructions = false
            channelInstructionsTarget = nil
            channelCustomizeTarget = nil
            pendingUserLineID = nil
            acknowledgedUserLineID = nil
            previewSessionID = nil
            currentSessionDate = nil
            homeRevealed = true

            switch scene {
            case .home:
                lines = []
                currentTitle = nil
                syncState = .idle
            case .chat:
                previewSessionID = PreviewScene.primarySessionID
                lines = PreviewScene.sampleLongLines
                currentTitle = "全部"
                currentSessionDate = Date()
                syncState = .idle
            case .thinking:
                let prompt = Line(mine: true, text: "帮我把下周东京出差的交通和会议串成一页轻装清单。")
                previewSessionID = PreviewScene.primarySessionID
                lines = [prompt]
                pendingUserLineID = prompt.id
                currentTitle = "全部"
                currentSessionDate = Date()
                isSending = true
                syncState = .idle
            case .streaming:
                let prompt = Line(mine: true, text: "帮我整理一下本周最重要的三件事，按优先级排一下。")
                previewSessionID = PreviewScene.primarySessionID
                lines = [
                    prompt,
                    Line(mine: false, text: "好的，结合你刚才提到的节点，我先把最紧迫的三件事挑出来：\n\n1. 先确认新版界面的小屏和深色阅读手感，尤其是长回复和代码块的呼吸感")
                ]
                acknowledgedUserLineID = prompt.id
                currentTitle = "全部"
                currentSessionDate = Date()
                isSending = true
                syncState = .idle
            case .offline:
                previewSessionID = PreviewScene.primarySessionID
                lines = Array(PreviewScene.sampleLongLines.prefix(2))
                currentTitle = "全部"
                currentSessionDate = Date()
                needsSync = true
                syncState = .failed(.network("暂时无法连接 Hermes"))
            case .syncing:
                previewSessionID = PreviewScene.projectChannelSessionID
                lines = []
                currentTitle = "东京出差"
                currentSessionDate = history.first(where: { $0.id == PreviewScene.projectChannelSessionID })?.date
                syncState = .syncing(silent: false)
            case .empty:
                previewSessionID = "demo-empty-1"
                lines = []
                currentTitle = "新的话题"
                confirmedEmpty = true
                syncState = .idle
            case .history:
                previewSessionID = PreviewScene.primarySessionID
                lines = PreviewScene.sampleLongLines
                currentTitle = "全部"
                currentSessionDate = Date()
                showHistory = true
            case .settings:
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    snapshot: PreviewScene.sampleTodayHealthSnapshot
                )
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                lines = []
                settings = true
            case .keyboard:
                previewSessionID = PreviewScene.primarySessionID
                lines = Array(PreviewScene.sampleLongLines.prefix(2))
                currentTitle = "全部"
                currentSessionDate = Date()
                draft = "帮我把 11:00 的专注写作往前挪 15 分钟"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    focusChatComposerDeferred()
                }
            case .channelEditor:
                lines = []
                currentTitle = nil
                syncState = .idle
                channelEditorInitialExpanded = true
                channelEditorTarget = .create
            case .channelChat:
                previewSessionID = PreviewScene.projectChannelSessionID
                lines = PreviewScene.sampleChannelChatLines
                currentTitle = "东京出差"
                currentSessionDate = history.first(where: { $0.id == PreviewScene.projectChannelSessionID })?.date ?? Date()
                syncState = .idle
            case .v1Home:
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    snapshot: PreviewScene.sampleTodayBriefSnapshot
                )
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v1ContextChip:
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    snapshot: PreviewScene.sampleTodayBriefSnapshot
                )
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                previewSessionID = PreviewScene.primarySessionID
                lines = Array(PreviewScene.sampleLongLines.prefix(2))
                currentTitle = "全部"
                currentSessionDate = Date()
                attachLocalSchedule = true
                attachPersonalMemory = true
                draft = "结合我今天的日程和专注偏好，帮我重排一下下午的工作节奏"
                syncState = .idle
            case .v1Lineage:
                let lineageLines = PreviewScene.sampleLineageLines
                previewSessionID = PreviewScene.primarySessionID
                lines = lineageLines
                if let lastAssistant = lineageLines.last(where: { !$0.mine }) {
                    expandedLineageLineIDs = [lastAssistant.id]
                }
                activeApprovalNotice = PreviewScene.sampleApprovalNotice
                currentTitle = "全部"
                currentSessionDate = Date()
                syncState = .failed(.approvalUnsupported)
            case .v1Memory:
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                lines = []
                currentTitle = nil
                syncState = .idle
                capabilitiesSheet = .memory
            case .v1Capabilities:
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    snapshot: PreviewScene.sampleTodayHealthSnapshot
                )
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                lines = []
                currentTitle = nil
                syncState = .idle
                capabilitiesSheet = .bridge
            case .v11ChatDock:
                selectedTab = .chat
                dockCollapsedByScroll = false
                previewSessionID = PreviewScene.primarySessionID
                lines = PreviewScene.sampleLongLines
                currentTitle = "全部"
                currentSessionDate = Date()
                syncState = .idle
            case .v11ChatScrolled:
                selectedTab = .chat
                dockCollapsedByScroll = true
                previewSessionID = PreviewScene.primarySessionID
                lines = PreviewScene.sampleLongLines
                currentTitle = "全部"
                currentSessionDate = Date()
                syncState = .idle
            case .v11TodayHealth:
                selectedTab = .today
                dockCollapsedByScroll = false
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    snapshot: PreviewScene.sampleTodayHealthSnapshot
                )
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v11MemoryTab:
                selectedTab = .memory
                dockCollapsedByScroll = false
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v12TodayPanoramic:
                selectedTab = .today
                dockCollapsedByScroll = false
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    contacts: .authorized,
                    location: .authorized,
                    snapshot: PreviewScene.sampleTodayPanoramicSnapshot
                )
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: PreviewScene.samplePanoramicLifeSignals,
                    focusName: "深度工作"
                )
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v12TodayNoWatch:
                selectedTab = .today
                dockCollapsedByScroll = false
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    contacts: .notDetermined,
                    location: .authorized,
                    snapshot: PreviewScene.sampleTodayNoWatchSnapshot
                )
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: PreviewScene.sampleNoWatchLifeSignals,
                    focusName: "专注处理"
                )
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v12Voice:
                selectedTab = .chat
                dockCollapsedByScroll = false
                previewSessionID = PreviewScene.primarySessionID
                lines = Array(PreviewScene.sampleLongLines.prefix(2))
                currentTitle = "全部"
                currentSessionDate = Date()
                draft = PreviewScene.sampleVoiceTranscript
                voiceEngine.seedPreview(
                    listening: true,
                    transcript: PreviewScene.sampleVoiceTranscript,
                    audioLevel: 0.64,
                    elapsedSeconds: 14
                )
                voiceCaptureState = .listening
                syncState = .idle
            case .v12MemoryChip:
                selectedTab = .chat
                dockCollapsedByScroll = false
                previewSessionID = PreviewScene.primarySessionID
                lines = PreviewScene.sampleMemoryChipLines
                currentTitle = "全部"
                currentSessionDate = Date()
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                pendingMemoryCandidate = PreviewScene.sampleMemoryCandidate
                syncState = .idle
            case .v12Capabilities:
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    contacts: .authorized,
                    location: .authorized,
                    snapshot: PreviewScene.sampleTodayPanoramicSnapshot
                )
                memoryStore.seedPreview(PreviewScene.sampleMemoryEntries)
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: PreviewScene.sampleNoWatchLifeSignals,
                    focusName: "深度工作"
                )
                lines = []
                currentTitle = nil
                syncState = .idle
                capabilitiesShortcutsInitialExpanded = true
                capabilitiesSheet = .bridge
            case .v13CollapsedChat:
                let chatLines = PreviewScene.sampleV13CollapsedChatLines
                channels.seedPreview(PreviewScene.sampleV13Channels, unreadIDs: ["demo-3"])
                previewSessionID = PreviewScene.v13DesignChannelSessionID
                lines = chatLines
                if chatLines.indices.contains(2) {
                    expandedContextLineIDs = [chatLines[2].id]
                }
                if chatLines.indices.contains(3) {
                    acknowledgedUserLineID = chatLines[3].id
                }
                currentTitle = "设计系统"
                currentSessionDate = Date()
                isSending = true
                syncState = .idle
            case .v13GlassMorph:
                let chatLines = PreviewScene.sampleLongLines
                selectedTab = .chat
                dockCollapsedByScroll = true
                channels.seedPreview(PreviewScene.sampleV13Channels, unreadIDs: ["demo-2"])
                previewSessionID = PreviewScene.primarySessionID
                lines = chatLines
                currentTitle = "全部"
                currentSessionDate = Date()
                showScrollToBottom = true
                hasUnreadBelowBottom = true
                queuedPrompts = ["顺便帮我把周四上午的青山书店和团队午饭也排进日程"]
                if let lastAssistant = chatLines.last(where: { !$0.mine }) {
                    newReplyDividerBeforeLineID = lastAssistant.id
                }
                toastNotice = ToastNotice(
                    icon: "sparkles",
                    iconColor: .vermilion,
                    text: "已记住这条偏好",
                    actionTitle: "撤销",
                    action: nil
                )
                syncState = .idle
            case .v13SettingsMonochrome:
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    contacts: .authorized,
                    location: .authorized,
                    snapshot: PreviewScene.sampleTodayPanoramicSnapshot
                )
                memoryStore.seedPreview(PreviewScene.sampleV13MemoryEntriesWithRules)
                lifeRhythm.seedPreview(
                    schedule: SleepSchedule(bedtimeMinutes: 0, wakeMinutes: 7 * 60 + 30, gentleReminderEnabled: true),
                    signals: PreviewScene.samplePanoramicLifeSignals,
                    focusName: "深度工作"
                )
                lines = []
                settingsInitialDestination = .root
                settings = true
            case .v13SettingsRules:
                memoryStore.seedPreview(PreviewScene.sampleV13MemoryEntriesWithRules)
                lifeRhythm.seedPreview(
                    schedule: SleepSchedule(bedtimeMinutes: 0, wakeMinutes: 7 * 60 + 30, gentleReminderEnabled: true),
                    signals: [],
                    focusName: nil
                )
                lines = []
                settingsInitialDestination = .rules
                settings = true
            case .v13SettingsMTLS:
                memoryStore.seedPreview(PreviewScene.sampleV13MemoryEntriesWithRules)
                previewMTLSConfiguration = PreviewScene.sampleV13MTLSConfiguration
                previewMTLSIdentity = PreviewScene.sampleV13MTLSIdentity
                directLatencyMs = 64
                lines = []
                settingsInitialDestination = .accountAndNetwork
                settings = true
            case .v15DuetChat:
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV15Tasks)
                previewSessionID = PreviewScene.primarySessionID
                lines = PreviewScene.sampleV15ChatLines
                currentTitle = "全部"
                currentSessionDate = Date()
                sessionToneOverride = .concise
                syncState = .idle
            case .v15DuetTasks:
                selectedTab = .today
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV15Tasks)
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    contacts: .authorized,
                    location: .authorized,
                    snapshot: PreviewScene.sampleV15TodayPulseSnapshot
                )
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: PreviewScene.samplePanoramicLifeSignals,
                    focusName: "深度工作"
                )
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v15DotChronicle:
                selectedTab = .memory
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview([])
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: PreviewScene.samplePanoramicLifeSignals,
                    focusName: "深度工作"
                )
                previewMemoryDisplayMode = .chronicle
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v15CalmEmpty:
                selectedTab = .today
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview([])
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    contacts: .notDetermined,
                    location: .authorized,
                    snapshot: PreviewScene.sampleV15CalmEmptySnapshot
                )
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: [],
                    focusName: nil
                )
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v200DuetChat:
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV15Tasks)
                cloudSync.seedPreview(status: .synced(Date()), revision: 4)
                previewSessionID = PreviewScene.primarySessionID
                lines = PreviewScene.sampleV15ChatLines
                currentTitle = ChannelStore.primaryChannelName
                currentSessionDate = Date()
                syncState = .idle
            case .v200DuetDrawer:
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: ["demo-1"])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV15Tasks)
                cloudSync.seedPreview(status: .synced(Date()), revision: 4)
                previewSessionID = PreviewScene.primarySessionID
                lines = PreviewScene.sampleV15ChatLines
                currentTitle = ChannelStore.primaryChannelName
                currentSessionDate = Date()
                showHistory = true
                syncState = .idle
            case .v200CloudMemory:
                selectedTab = .memory
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV15Tasks)
                cloudSync.seedPreview(status: .synced(Date()), revision: 4)
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: PreviewScene.samplePanoramicLifeSignals,
                    focusName: "深度工作"
                )
                previewMemoryDisplayMode = .chronicle
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v200DuetTasks:
                selectedTab = .today
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV15Tasks)
                cloudSync.seedPreview(status: .synced(Date()), revision: 4)
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    contacts: .authorized,
                    location: .authorized,
                    snapshot: PreviewScene.sampleV15TodayPulseSnapshot
                )
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: PreviewScene.samplePanoramicLifeSignals,
                    focusName: "深度工作"
                )
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v201ReplyFocus:
                let chatLines = PreviewScene.sampleV220DuetChatLines
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV220History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV220Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV220Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV220Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 6)
                previewSessionID = PreviewScene.v15MovingChannelSessionID
                lines = chatLines
                currentTitle = "搬家规划"
                currentSessionDate = Date()
                syncState = .idle
                if let targetAssistant = chatLines.last(where: { !$0.mine }) {
                    let assistantMemo = UltronMessageMemo.assistantPayload(
                        for: targetAssistant.id,
                        text: targetAssistant.text,
                        isStreaming: false
                    )
                    let prose = assistantMemo.split.prose.trimmingCharacters(in: .whitespacesAndNewlines)
                    let collapsed = (prose.isEmpty ? assistantMemo.displayText : prose)
                        .split(whereSeparator: { $0.isWhitespace })
                        .joined(separator: " ")
                    let preview = collapsed.count > 120 ? String(collapsed.prefix(120)) + "…" : collapsed
                    activeReplyQuote = ReplyQuoteContext(
                        lineID: targetAssistant.id,
                        senderLabel: "Ultron",
                        previewText: preview,
                        isMine: false,
                        fullText: targetAssistant.text
                    )
                }
            case .v201LongPress:
                let chatLines = PreviewScene.sampleV220DuetChatLines
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV220History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV220Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV220Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV220Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 6)
                previewSessionID = PreviewScene.v15MovingChannelSessionID
                lines = chatLines
                if let lastUser = chatLines.last(where: { $0.mine }) {
                    acknowledgedUserLineID = lastUser.id
                }
                currentTitle = "搬家规划"
                currentSessionDate = Date()
                syncState = .idle
                if let targetAssistant = chatLines.last(where: { !$0.mine }) {
                    let assistantMemo = UltronMessageMemo.assistantPayload(
                        for: targetAssistant.id,
                        text: targetAssistant.text,
                        isStreaming: false
                    )
                    let prose = assistantMemo.split.prose.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cleanExcerpt = prose.isEmpty ? assistantMemo.displayText : prose
                    reactionStore.seedPreview([
                        (
                            sessionID: PreviewScene.v15MovingChannelSessionID,
                            isMine: false,
                            rawText: targetAssistant.text,
                            cleanDisplayText: cleanExcerpt,
                            emoji: "👍",
                            sent: false
                        )
                    ])
                    #if os(iOS)
                    let copyable = formattedCopyText(for: targetAssistant, split: assistantMemo.split)
                    let config = MessageLongPressConfig(
                        lineID: targetAssistant.id,
                        isMine: false,
                        initialFrame: .zero,
                        currentReaction: "👍",
                        copyText: copyable,
                        selectText: copyable,
                        shareText: copyable,
                        rawCopyText: nil,
                        hasExistingDocument: false,
                        canCondense: true
                    )
                    longPressTarget = MessageLongPressTarget(
                        line: targetAssistant,
                        config: config,
                        existingDoc: nil,
                        isLatestLine: true,
                        reactionExcerptSource: cleanExcerpt
                    )
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                        if let liveRect = rowFrameRegistry.frame(for: targetAssistant.id),
                           liveRect.width > 12,
                           let current = longPressTarget,
                           current.line.id == targetAssistant.id {
                            let updatedConfig = MessageLongPressConfig(
                                lineID: current.config.lineID,
                                isMine: current.config.isMine,
                                initialFrame: liveRect,
                                currentReaction: current.config.currentReaction,
                                copyText: current.config.copyText,
                                selectText: current.config.selectText,
                                shareText: current.config.shareText,
                                rawCopyText: current.config.rawCopyText,
                                hasExistingDocument: current.config.hasExistingDocument,
                                canCondense: current.config.canCondense
                            )
                            longPressTarget = MessageLongPressTarget(
                                line: current.line,
                                config: updatedConfig,
                                existingDoc: current.existingDoc,
                                isLatestLine: current.isLatestLine,
                                reactionExcerptSource: current.reactionExcerptSource
                            )
                        }
                    }
                    #endif
                }
            case .v201Thinking:
                let firstUser = Line(
                    mine: true,
                    text: "帮我把下周东京出差的交通和会议串成一页轻装清单。"
                )
                let firstReply = Line(
                    mine: false,
                    text: "已按羽田落地到入住的通勤节奏整理好周二与周三的安排，需要的话我可以继续补上周四的步行路线。"
                )
                let latestPrompt = Line(
                    mine: true,
                    text: "把周四上午的青山书店和午饭也一起排进去。"
                )
                selectedTab = .chat
                dockCollapsedByScroll = false
                previewSessionID = PreviewScene.primarySessionID
                lines = [firstUser, firstReply, latestPrompt]
                pendingUserLineID = latestPrompt.id
                reactionStore.seedPreview([
                    (
                        sessionID: PreviewScene.primarySessionID,
                        isMine: false,
                        rawText: firstReply.text,
                        cleanDisplayText: firstReply.text,
                        emoji: "❤️",
                        sent: true
                    )
                ])
                currentTitle = "全部"
                currentSessionDate = Date()
                isSending = true
                syncState = .idle
            case .v210DocChat:
                let chatLines = PreviewScene.sampleV210DocChatLines
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV210Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV210Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 5)
                previewSessionID = PreviewScene.v15MovingChannelSessionID
                lines = chatLines
                if let lastReply = chatLines.last(where: { !$0.mine }) {
                    revisionDocIDByLineID[lastReply.id] = PreviewScene.v210MovingChecklistDocID
                }
                currentTitle = "搬家规划"
                currentSessionDate = Date()
                syncState = .idle
            case .v210DocSheet:
                let chatLines = PreviewScene.sampleV210DocChatLines
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV210Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV210Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 5)
                previewSessionID = PreviewScene.v15MovingChannelSessionID
                lines = chatLines
                currentTitle = "搬家规划"
                currentSessionDate = Date()
                syncState = .idle
                presentedDocument = PresentedDocumentItem(
                    id: PreviewScene.v210MovingChecklistDocID,
                    openRevisionBar: true
                )
            case .v210ChannelHub:
                let chatLines = PreviewScene.sampleV210DocChatLines
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV210Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV210Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 5)
                previewSessionID = PreviewScene.v15MovingChannelSessionID
                lines = chatLines
                currentTitle = "搬家规划"
                currentSessionDate = Date()
                syncState = .idle
                isShowingChannelHome = true
            case .v210TasksBranchDoc:
                let chatLines = PreviewScene.sampleV210DocChatLines
                selectedTab = .today
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV15History
                channels.seedPreview(PreviewScene.sampleV15Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV210Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV210Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 5)
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    contacts: .authorized,
                    location: .authorized,
                    snapshot: PreviewScene.sampleV15TodayPulseSnapshot
                )
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: PreviewScene.samplePanoramicLifeSignals,
                    focusName: "深度工作"
                )
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v220DuetChat:
                let chatLines = PreviewScene.sampleV220DuetChatLines
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV220History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV220Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV220Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV220Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 6)
                previewSessionID = PreviewScene.v15MovingChannelSessionID
                lines = chatLines
                if chatLines.count > 2 {
                    newReplyDividerBeforeLineID = chatLines[2].id
                    taskThreadIDByLineID[chatLines[2].id] = PreviewScene.v220PendingTaskID
                }
                if let lastReply = chatLines.last(where: { !$0.mine }) {
                    cachedFollowUpLineID = lastReply.id
                    cachedFollowUpChips = PreviewScene.sampleV220FollowUpChips
                }
                currentTitle = "搬家规划"
                currentSessionDate = Date()
                syncState = .idle
            case .v220DuetTasks:
                let chatLines = PreviewScene.sampleV220DuetChatLines
                selectedTab = .today
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV220History
                channels.seedPreview(PreviewScene.sampleV220Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV220Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV220Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 6)
                previewSessionID = PreviewScene.v15MovingChannelSessionID
                lines = []
                currentTitle = "搬家规划"
                syncState = .idle
            case .v220DuetDocSheet:
                let chatLines = PreviewScene.sampleV220DuetChatLines
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV220History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV220Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV220Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV220Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 6)
                previewSessionID = PreviewScene.v15MovingChannelSessionID
                lines = chatLines
                currentTitle = "搬家规划"
                currentSessionDate = Date()
                syncState = .idle
                presentedDocument = PresentedDocumentItem(
                    id: PreviewScene.v210MovingChecklistDocID,
                    openRevisionBar: true
                )
            case .v220DuetNotes:
                let chatLines = PreviewScene.sampleV220DuetChatLines
                selectedTab = .memory
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV220History
                channels.seedPreview(PreviewScene.sampleV220Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV220Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV220Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 6)
                lifeRhythm.seedPreview(
                    schedule: PreviewScene.sampleSleepSchedule,
                    signals: PreviewScene.samplePanoramicLifeSignals,
                    focusName: "深度工作"
                )
                previewMemoryDisplayMode = .chronicle
                lines = []
                currentTitle = nil
                syncState = .idle
            case .v220DuetWorkspace:
                let chatLines = PreviewScene.sampleV220DuetChatLines
                selectedTab = .chat
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV220History
                trashHistory = PreviewScene.sampleTrash
                channels.seedPreview(PreviewScene.sampleV220Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV220Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV220Documents(for: chatLines))
                cloudSync.seedPreview(status: .synced(Date()), revision: 6)
                directLatencyMs = 42
                previewSessionID = PreviewScene.v15MovingChannelSessionID
                lines = chatLines
                currentTitle = "搬家规划"
                currentSessionDate = Date()
                syncState = .idle
                presentedWorkspace = PresentedWorkspaceItem()
            case .approvalCard:
                let lineageLines = PreviewScene.sampleLineageLines
                previewSessionID = PreviewScene.primarySessionID
                lines = lineageLines
                pendingServerRequests = [.approval(PreviewScene.sampleApprovalRequest)]
                currentTitle = "全部"
                currentSessionDate = Date()
                isSending = true
                syncState = .idle
            case .clarifyCard:
                previewSessionID = PreviewScene.primarySessionID
                lines = Array(PreviewScene.sampleLongLines.prefix(2))
                pendingServerRequests = [.clarify(PreviewScene.sampleClarifyRequest)]
                currentTitle = "全部"
                currentSessionDate = Date()
                isSending = true
                syncState = .idle
            case .routines:
                let chatLines = PreviewScene.sampleV220DuetChatLines
                selectedTab = .today
                dockCollapsedByScroll = false
                history = PreviewScene.sampleV220History
                channels.seedPreview(PreviewScene.sampleV220Channels, unreadIDs: [])
                memoryStore.seedPreview(PreviewScene.sampleV15ChronicleEntries, defaultTone: .warm)
                taskStore.seedPreview(PreviewScene.sampleV220Tasks)
                documentStore.seedPreviewDocuments(PreviewScene.sampleV220Documents(for: chatLines))
                routineStore.seedPreview(
                    jobs: PreviewScene.sampleRoutineJobs,
                    inbox: PreviewScene.sampleRoutineInbox
                )
                contextBridge.seedPreview(
                    calendar: .authorized,
                    reminders: .authorized,
                    health: .authorized,
                    notification: .authorized,
                    contacts: .authorized,
                    location: .authorized,
                    snapshot: PreviewScene.sampleV15TodayPulseSnapshot
                )
                cloudSync.seedPreview(status: .synced(Date()), revision: 6)
                previewSessionID = PreviewScene.primarySessionID
                lines = []
                currentTitle = nil
                syncState = .idle
            }
            if cachedFollowUpChips.isEmpty {
                refreshCachedFollowUpSuggestions()
            }
        }
    }
    #endif

    // MARK: - On-Device Context Sheets & Morning Brief Helpers

    @ViewBuilder
    private func capabilitiesSheetView(for target: CapabilitiesSheetTarget) -> some View {
        NavigationStack {
            switch target {
            case .bridge:
                LocalDataBridgeView(
                    bridge: contextBridge,
                    memory: memoryStore,
                    rhythm: lifeRhythm,
                    voiceEngine: voiceEngine,
                    initialShortcutsExpanded: capabilitiesShortcutsInitialExpanded
                )
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") {
                                Haptics.tap()
                                capabilitiesSheet = nil
                            }
                            .fontWeight(.medium)
                            .foregroundStyle(Color.vermilion)
                        }
                    }
            case .memory:
                PersonalMemoryView(memory: memoryStore)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("完成") {
                                Haptics.tap()
                                capabilitiesSheet = nil
                            }
                            .fontWeight(.medium)
                            .foregroundStyle(palette.secondaryInk)
                        }
                    }
            }
        }
        .tint(Color.vermilion)
        .presentationDragIndicator(.visible)
        .modifier(UltronSheetCornerModifier())
        .frame(minWidth: 320, minHeight: 440)
    }

    @ViewBuilder
    private func contextChipPreviewSheet(for target: ContextChipPreviewTarget) -> some View {
        let isSchedule = (target == .schedule)
        let titleText = isSchedule ? "端侧上下文明文预览" : "个人偏好明文预览"
        let sectionHeader = isSchedule ? "[本机脱敏全景上下文]" : "[我的个人偏好]"
        let bodyText: String = isSchedule
            ? (contextBridge.snapshot?.formattedPanoramicSummary(rhythm: lifeRhythm) ?? "")
            : (memoryStore.activeContextSnippet() ?? "")
        let fullPreview = bodyText.isEmpty ? "" : "\(sectionHeader)\n\(bodyText)"
        let isAttached = isSchedule ? attachLocalSchedule : attachPersonalMemory

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: isSchedule ? "calendar" : "sparkles")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isSchedule ? Color.vermilion : Color.jade)
                            .frame(width: 32, height: 32)
                            .background(
                                isSchedule ? palette.vermilionWash : palette.jadeWash,
                                in: RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                            )

                        VStack(alignment: .leading, spacing: 2.5) {
                            Text(isAttached ? "发送下一条消息时将附带以下明文" : "本机脱敏摘要预览")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.ink)
                            Text("所见即所得 · 不会后台偷传，发送后自动清空本次附带")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                        }
                    }

                    if fullPreview.isEmpty {
                        Text(isSchedule ? "今明暂无可附带的日程或提醒。" : "当前没有已启用的个人偏好条目。")
                            .font(.footnote)
                            .foregroundStyle(palette.tertiaryInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(palette.hairline, lineWidth: 0.7)
                            )
                    } else {
                        Text(verbatim: fullPreview)
                            .font(.footnote)
                            .foregroundStyle(palette.ink.opacity(0.92))
                            .lineSpacing(4.5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(palette.codeSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(palette.hairline, lineWidth: 0.7)
                            )
                    }

                    HStack(spacing: 10) {
                        Button {
                            Haptics.tap()
                            contextPreviewTarget = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                capabilitiesSheet = isSchedule ? .bridge : .memory
                            }
                        } label: {
                            Label(isSchedule ? "管理端侧桥接" : "编辑个人偏好", systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.ink)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(palette.surface, in: Capsule())
                                .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.75))
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))

                        if isAttached {
                            Button {
                                Haptics.soft()
                                UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                                    if isSchedule {
                                        attachLocalSchedule = false
                                    } else {
                                        attachPersonalMemory = false
                                    }
                                }
                                contextPreviewTarget = nil
                            } label: {
                                Text("移除本次附带")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color.vermilion)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(palette.vermilionWash, in: Capsule())
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.96))
                        } else if !fullPreview.isEmpty {
                            Button {
                                Haptics.soft()
                                UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                                    if isSchedule {
                                        attachLocalSchedule = true
                                    } else {
                                        attachPersonalMemory = true
                                    }
                                }
                                contextPreviewTarget = nil
                            } label: {
                                Text("附带到输入框")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 15)
                                    .padding(.vertical, 10)
                                    .background(Color.vermilion, in: Capsule())
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.96))
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .ultronScrollEdgeSoft(.vertical)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle(titleText)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        Haptics.tap()
                        contextPreviewTarget = nil
                    }
                    .fontWeight(.medium)
                    .foregroundStyle(Color.vermilion)
                }
            }
        }
        .tint(Color.vermilion)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .modifier(UltronSheetCornerModifier())
    }

    private func toggleScheduleAttachment() {
        Haptics.soft()
        if attachLocalSchedule {
            UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                attachLocalSchedule = false
            }
            return
        }
        guard contextBridge.hasAnyAuthorization else {
            typing = false
            capabilitiesSheet = .bridge
            return
        }
        if let snap = contextBridge.snapshot, snap.hasAnyData {
            UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                attachLocalSchedule = true
            }
            return
        }
        guard !contextBridge.inMemory else {
            showToast("今明暂无可附带的日程或提醒")
            return
        }
        UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
            attachLocalSchedule = true
        }
        Task {
            await contextBridge.refreshSnapshot()
            if contextBridge.snapshot?.hasAnyData != true {
                UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                    attachLocalSchedule = false
                }
                showToast("今明暂无可附带的日程或提醒")
            }
        }
    }

    private func triggerMorningBriefFromHub() {
        let snapshot = contextBridge.snapshot ?? TodayBriefSnapshot()
        sendMorningBrief(using: snapshot)
    }

    private func startEveningUnloadFromHub() {
        if selectedTab != .chat {
            selectTab(.chat)
        }
        startVoiceCapture(eveningUnload: true)
    }

    private func draftBirthdayWishFromHub(_ birthday: UpcomingBirthdayDigest) {
        guard !isSending && !probing && !syncState.isForegroundSyncing else { return }
        let calendarKind = birthday.isLunar ? "农历" : "公历"
        let orgHint = birthday.organization.map { "（\($0)）" } ?? ""
        let prompt = "「\(birthday.displayName)」\(orgHint)的\(calendarKind)生日在\(birthday.relativeDayLabel)（\(birthday.dateLabel)）。请帮我拟 2–3 条自然真诚、不油腻的简短生日祝福草稿，供我挑选微调。"
        sendInPrimaryOrActiveChannel(prompt: prompt, titleHint: "\(birthday.displayName)生日祝福")
    }

    private func sendMorningBrief(using snapshot: TodayBriefSnapshot) {
        guard !isSending && !probing && !syncState.isForegroundSyncing else { return }
        let prompt = snapshot.morningBriefPrompt(
            preferencesSnippet: memoryStore.activeContextSnippet(),
            rhythm: lifeRhythm
        )
        sendInPrimaryOrActiveChannel(prompt: prompt, titleHint: "今日晨报")
    }

    private func sendInPrimaryOrActiveChannel(
        prompt: String,
        titleHint: String,
        fromVoice: Bool = false,
        draftToClearOnSuccess: String? = nil,
        draftKeyToClearOnSuccess: String? = nil
    ) -> Bool {
        sendInChannel(
            targetID: activeSessionID ?? channels.primaryProfile()?.id,
            prompt: prompt,
            titleHint: titleHint,
            fromVoice: fromVoice,
            draftToClearOnSuccess: draftToClearOnSuccess,
            draftKeyToClearOnSuccess: draftKeyToClearOnSuccess
        )
    }

    @discardableResult
    private func sendInChannel(
        targetID explicitTargetID: String?,
        prompt: String,
        titleHint: String,
        fromVoice: Bool = false,
        switchToChatTab: Bool = true,
        attachContextChips: Bool = false,
        revisionContext: DocumentRevisionContext? = nil,
        dispatchedTaskID: UUID? = nil,
        allowFallbackToPrimary: Bool = true,
        restoreDraftOnFailure: Bool = false,
        draftToClearOnSuccess: String? = nil,
        draftKeyToClearOnSuccess: String? = nil
    ) -> Bool {
        if historyLoading && historyIsSilent {
            cancelSilentHistoryPrewarm()
        }
        guard !isSending && !probing && !syncState.isForegroundSyncing && !(historyLoading && !historyIsSilent) && !trashLoading && !routineStore.isPending else {
            if let revisionContext {
                clearRevisionIfMatching(token: revisionContext.token)
            }
            return false
        }
        if !attachContextChips {
            UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                attachLocalSchedule = false
                attachPersonalMemory = false
            }
        }
        if switchToChatTab && selectedTab != .chat {
            selectTab(.chat)
        }

        #if DEBUG
        if isPreviewMode {
            if !allowFallbackToPrimary && explicitTargetID == nil {
                guard (pendingChannel != nil && previewSessionID == nil)
                    || (pendingChannel == nil && previewSessionID == nil && channels.primaryProfile() == nil) else {
                    if let revisionContext {
                        clearRevisionIfMatching(token: revisionContext.token)
                    }
                    return false
                }
                if pendingChannel == nil && previewSessionID == nil && channels.primaryProfile() == nil {
                    isComposingInUnboundPrimaryChannel = true
                }
                return send(
                    overrideText: prompt,
                    attachContextChips: attachContextChips,
                    titleHint: titleHint,
                    fromVoice: fromVoice,
                    revisionContext: revisionContext,
                    dispatchedTaskID: dispatchedTaskID,
                    draftToClearOnSuccess: draftToClearOnSuccess,
                    draftKeyToClearOnSuccess: draftKeyToClearOnSuccess
                )
            }
            let resolvedPreviewID = explicitTargetID ?? previewSessionID ?? PreviewScene.primarySessionID
            if previewSessionID != resolvedPreviewID {
                if let prevID = previewSessionID {
                    snapshotCache.saveLines(lines, for: prevID)
                }
                clearActiveDispatchedTask()
                revisionDocIDByLineID.removeAll()
                taskThreadIDByLineID.removeAll()
                clearPendingServerRequests()
                activeReplyQuote = nil
                longPressTarget = nil
                let previousDraftKey = currentDraftKey
                saveCurrentDraft(for: previousDraftKey)
                previewSessionID = resolvedPreviewID
                restoreDraft(for: "session:\(resolvedPreviewID)")
                if let profile = channels.profile(for: resolvedPreviewID), !profile.trimmedName.isEmpty {
                    currentTitle = profile.trimmedName
                } else if let match = history.first(where: { $0.id == resolvedPreviewID }) {
                    currentTitle = channels.displayName(for: match)
                } else {
                    currentTitle = "全部"
                }
                currentSessionDate = Date()
                if let cached = snapshotCache.loadLines(for: resolvedPreviewID), !cached.isEmpty {
                    lines = cached
                } else if resolvedPreviewID == PreviewScene.projectChannelSessionID {
                    lines = PreviewScene.sampleChannelChatLines
                } else if resolvedPreviewID == PreviewScene.v15MovingChannelSessionID {
                    lines = PreviewScene.sampleV220DuetChatLines
                } else {
                    lines = PreviewScene.sampleLongLines
                }
            }
            return send(
                overrideText: prompt,
                attachContextChips: attachContextChips,
                titleHint: titleHint,
                fromVoice: fromVoice,
                revisionContext: revisionContext,
                dispatchedTaskID: dispatchedTaskID,
                draftToClearOnSuccess: draftToClearOnSuccess,
                draftKeyToClearOnSuccess: draftKeyToClearOnSuccess
            )
        }
        #endif

        if !live {
            guard allowFallbackToPrimary else {
                if let revisionContext {
                    clearRevisionIfMatching(token: revisionContext.token)
                }
                return false
            }
            return send(
                overrideText: prompt,
                attachContextChips: attachContextChips,
                titleHint: titleHint,
                fromVoice: fromVoice,
                revisionContext: revisionContext,
                dispatchedTaskID: dispatchedTaskID,
                draftToClearOnSuccess: draftToClearOnSuccess,
                draftKeyToClearOnSuccess: draftKeyToClearOnSuccess
            )
        }

        // Route into specified channel, current active channel, or Primary Channel (when fallback is allowed)
        let targetID: String?
        if allowFallbackToPrimary {
            targetID = explicitTargetID ?? activeSessionID ?? channels.primaryProfile()?.id
        } else if let explicitTargetID, !explicitTargetID.isEmpty {
            targetID = explicitTargetID
        } else if pendingChannel != nil && activeSessionID == nil {
            targetID = nil
        } else if pendingChannel == nil && activeSessionID == nil && channels.primaryProfile() == nil {
            targetID = nil
        } else {
            if let revisionContext {
                clearRevisionIfMatching(token: revisionContext.token)
            }
            return false
        }

        guard let targetID, !targetID.isEmpty else {
            if pendingChannel == nil && activeSessionID == nil && channels.primaryProfile() == nil {
                isComposingInUnboundPrimaryChannel = true
            }
            return send(
                overrideText: prompt,
                attachContextChips: attachContextChips,
                titleHint: titleHint,
                fromVoice: fromVoice,
                revisionContext: revisionContext,
                dispatchedTaskID: dispatchedTaskID,
                draftToClearOnSuccess: draftToClearOnSuccess,
                draftKeyToClearOnSuccess: draftKeyToClearOnSuccess
            )
        }

        if gateway.selected == targetID && activeSessionID == targetID && pendingRestoreSessionID == nil && !syncState.isSilentSyncing && !requiresExplicitSyncBeforeSend {
            isComposingInUnboundPrimaryChannel = false
            return send(
                overrideText: prompt,
                attachContextChips: attachContextChips,
                titleHint: nil,
                fromVoice: fromVoice,
                revisionContext: revisionContext,
                dispatchedTaskID: dispatchedTaskID,
                draftToClearOnSuccess: draftToClearOnSuccess,
                draftKeyToClearOnSuccess: draftKeyToClearOnSuccess
            )
        }

        cancelSilentHistoryPrewarm()
        poll?.cancel()
        syncTask?.cancel()
        syncGeneration += 1
        let gen = syncGeneration

        isComposingInUnboundPrimaryChannel = false
        let previousActiveID = activeSessionID
        let previousDraftKey = currentDraftKey
        if previousActiveID != targetID {
            saveCurrentDraft(for: previousDraftKey)
        }
        pendingRestoreSessionID = targetID
        switchingToSessionID = targetID
        syncTaskSessionID = targetID

        if previousActiveID != targetID {
            clearActiveDispatchedTask()
            revisionDocIDByLineID.removeAll()
            taskThreadIDByLineID.removeAll()
            let hotCachedLines = snapshotCache.isHot(targetID) ? snapshotCache.loadLines(for: targetID) : nil
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                pendingChannel = nil
                lines = (hotCachedLines?.isEmpty == false) ? (hotCachedLines ?? []) : []
                confirmedEmpty = false
                restoreDraft(for: "session:\(targetID)")
                if let profile = channels.profile(for: targetID), !profile.trimmedName.isEmpty {
                    currentTitle = profile.trimmedName
                } else if let matched = history.first(where: { $0.id == targetID }) {
                    currentTitle = channels.displayName(for: matched)
                }
                currentSessionDate = history.first(where: { $0.id == targetID })?.date ?? Date()
                activeApprovalNotice = nil
                pendingServerRequests.removeAll()
                isSubmittingServerRequestID = nil
                pendingMemoryCandidate = nil
                pendingMemoryCandidateSourceSnippet = nil
                sessionToneOverride = nil
                activeReplyQuote = nil
                longPressTarget = nil
                queuedPrompts.removeAll()
                queueDrainTask?.cancel()
                expandedLineageLineIDs.removeAll()
                expandedContextLineIDs.removeAll()
                newReplyDividerBeforeLineID = nil
                cachedFollowUpLineID = nil
                cachedFollowUpChips = []
            }
            channels.clearUnread(targetID)
            resetScrollIndicators()
        } else if lines.isEmpty {
            hydrateCachedConversationIfAvailable(for: targetID, historySource: history)
        }

        let silent = !lines.isEmpty
        needsSync = true
        syncState = .syncing(silent: silent)
        let predecessor = cleanupHistoryTask

        syncTask = Task {
            var handedOffRevisionToSend = false
            var handedOffPromptToSend = false
            var didRestorePromptDraft = false

            @MainActor func restorePromptDraftIfNeeded(toastMessage: String?) {
                guard restoreDraftOnFailure, !handedOffPromptToSend, !didRestorePromptDraft else { return }
                didRestorePromptDraft = true
                restoreUnsentDraft(prompt, forSessionID: targetID, toastMessage: toastMessage)
            }

            defer {
                if let revisionContext, !handedOffRevisionToSend {
                    clearRevisionIfMatching(token: revisionContext.token)
                }
                restorePromptDraftIfNeeded(toastMessage: nil)
                if gen == syncGeneration {
                    if syncTaskSessionID == targetID {
                        syncTask = nil
                        syncTaskSessionID = nil
                    }
                    switchingToSessionID = nil
                }
            }
            guard !Task.isCancelled && gen == syncGeneration else {
                if let revisionContext {
                    restoreRejectedRevision(revisionContext, toastMessage: nil)
                }
                return
            }
            if let predecessor {
                await predecessor.value
                if cleanupHistoryTask == predecessor {
                    cleanupHistoryTask = nil
                }
            }
            guard !Task.isCancelled && gen == syncGeneration else {
                if let revisionContext {
                    restoreRejectedRevision(revisionContext, toastMessage: nil)
                }
                return
            }
            if lines.isEmpty {
                let asyncCached = await snapshotCache.loadLinesAsync(for: targetID)
                guard !Task.isCancelled && gen == syncGeneration else {
                    if let revisionContext {
                        restoreRejectedRevision(revisionContext, toastMessage: nil)
                    }
                    return
                }
                if let asyncCached, !asyncCached.isEmpty {
                    lines = asyncCached
                    syncState = .syncing(silent: true)
                }
            }
            guard !Task.isCancelled && gen == syncGeneration else {
                if let revisionContext {
                    restoreRejectedRevision(revisionContext, toastMessage: nil)
                }
                return
            }
            do {
                let resumed = try await gateway.resume(targetID)
                guard !Task.isCancelled && gen == syncGeneration else {
                    if let revisionContext {
                        restoreRejectedRevision(revisionContext, toastMessage: nil)
                    }
                    return
                }
                guard resumed.stored == targetID && gateway.selected == targetID else {
                    throw GateError.invalid
                }
                pendingRestoreSessionID = nil
                switchingToSessionID = nil
                silentRetryPending = false
                silentRetrySessionID = nil
                snapshotCache.saveLines(resumed.lines, for: resumed.stored)
                let merged = mergeSyncedLines(existing: lines, incoming: resumed.lines)
                if merged != lines {
                    UltronMotion.perform(UltronMotion.crossfade, reduceMotion: reduceMotion) {
                        lines = merged
                        confirmedEmpty = merged.isEmpty && !resumed.running
                    }
                } else {
                    confirmedEmpty = merged.isEmpty && !resumed.running
                }
                refreshCachedFollowUpSuggestions()
                scheduleDocumentIngestion(for: merged, sessionID: resumed.stored, channelName: currentTitle)
                needsSync = resumed.running || !resumed.openRequests.isEmpty
                if !resumed.openRequests.isEmpty {
                    syncState = resumed.running ? .serverRunning : .idle
                    if let revisionContext {
                        restoreRejectedRevision(revisionContext, toastMessage: "目标频道有待处理的确认请求，已保留修订指令")
                    } else if restoreDraftOnFailure {
                        restorePromptDraftIfNeeded(toastMessage: "当前频道有待处理的确认请求，已保留草稿")
                    } else if dispatchedTaskID != nil {
                        showToast("目标频道有待处理的确认请求，消息未发出")
                    } else {
                        showToast("当前频道有待处理的确认请求")
                    }
                    attachResumedOpenRequestsIfNeeded(snapshot: resumed)
                } else if resumed.running {
                    syncState = .serverRunning
                    if let revisionContext {
                        restoreRejectedRevision(revisionContext, toastMessage: "目标频道仍在生成回复，已保留修订指令")
                    } else if restoreDraftOnFailure {
                        restorePromptDraftIfNeeded(toastMessage: "当前频道仍在生成回复，已保留草稿")
                    } else if dispatchedTaskID != nil {
                        showToast("目标频道仍在生成回复，消息未发出")
                    } else {
                        showToast("主频道仍在生成回复，稍后再试")
                    }
                    scheduleSync(1)
                } else {
                    if syncTaskSessionID == targetID {
                        syncTask = nil
                        syncTaskSessionID = nil
                    }
                    syncState = .idle
                    let accepted = send(
                        overrideText: prompt,
                        attachContextChips: attachContextChips,
                        titleHint: nil,
                        fromVoice: fromVoice,
                        revisionContext: revisionContext,
                        dispatchedTaskID: dispatchedTaskID,
                        draftToClearOnSuccess: draftToClearOnSuccess,
                        draftKeyToClearOnSuccess: draftKeyToClearOnSuccess
                    )
                    if accepted {
                        handedOffRevisionToSend = true
                        handedOffPromptToSend = true
                    } else if let revisionContext {
                        restoreRejectedRevision(revisionContext, toastMessage: "当前无法发起修订，已保留指令")
                    } else if restoreDraftOnFailure {
                        restorePromptDraftIfNeeded(toastMessage: "当前暂无法发送，已保留草稿")
                    } else if dispatchedTaskID != nil {
                        showToast("当前暂无法发送，请稍后再试")
                    }
                }
            } catch is CancellationError {
                if let revisionContext {
                    restoreRejectedRevision(revisionContext, toastMessage: nil)
                }
                return
            } catch GateError.denied {
                guard gen == syncGeneration else { return }
                syncState = .failed(.authExpired)
                if let revisionContext {
                    restoreRejectedRevision(revisionContext, toastMessage: "登录已过期，已保留修订指令")
                } else if restoreDraftOnFailure {
                    restorePromptDraftIfNeeded(toastMessage: "登录已过期，已保留草稿")
                } else if dispatchedTaskID != nil {
                    showToast("登录已过期，消息未发出")
                }
            } catch GateError.mtlsNotConfigured {
                guard gen == syncGeneration else { return }
                syncState = .failed(.mtlsNotConfigured)
                if let revisionContext {
                    restoreRejectedRevision(revisionContext, toastMessage: "连接配置未就绪，已保留修订指令")
                } else if restoreDraftOnFailure {
                    restorePromptDraftIfNeeded(toastMessage: "连接配置未就绪，已保留草稿")
                } else if dispatchedTaskID != nil {
                    showToast("连接配置未就绪，消息未发出")
                }
            } catch GateError.invalid {
                guard gen == syncGeneration else { return }
                syncState = .failed(.invalidResponse)
                if let revisionContext {
                    restoreRejectedRevision(revisionContext, toastMessage: "服务返回异常，已保留修订指令")
                } else if restoreDraftOnFailure {
                    restorePromptDraftIfNeeded(toastMessage: "服务返回异常，已保留草稿")
                } else if dispatchedTaskID != nil {
                    showToast("服务返回异常，消息未发出")
                }
            } catch {
                guard !Task.isCancelled && gen == syncGeneration else {
                    if let revisionContext {
                        restoreRejectedRevision(revisionContext, toastMessage: nil)
                    }
                    return
                }
                syncState = .failed(.network("请求未能发出"))
                if let revisionContext {
                    restoreRejectedRevision(revisionContext, toastMessage: "切换频道失败，已保留修订指令")
                } else if restoreDraftOnFailure {
                    restorePromptDraftIfNeeded(toastMessage: "频道同步失败，已保留草稿")
                } else if dispatchedTaskID != nil {
                    showToast("切换频道失败，消息未发出")
                }
            }
        }
        return true
    }

    private func restoreUnsentDraft(_ text: String, forSessionID sessionID: String, toastMessage: String?) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let key = "session:\(sessionID)"
        if activeSessionID == sessionID {
            let current = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            if current.isEmpty {
                draft = cleaned
            } else if current != cleaned {
                draft = "\(draft)\n\(cleaned)"
            }
            draftsBySession[key] = draft
        } else {
            let existing = (draftsBySession[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if existing.isEmpty {
                draftsBySession[key] = cleaned
            } else if existing != cleaned {
                draftsBySession[key] = "\(existing)\n\(cleaned)"
            }
        }
        if let toastMessage, !toastMessage.isEmpty {
            showToast(
                toastMessage,
                icon: "exclamationmark.circle",
                iconColor: .amberWarm,
                duration: 3.2,
                placement: .bottom
            )
        }
    }

    // MARK: - v1.5.0 Task Entry, Dispatch, Session Jump, Follow-Up, Tone & Memory Reflection

    private func submitQuickTask() {
        let raw = trimmedTaskDraft
        guard !raw.isEmpty else { return }
        let linkedChannelID = activeSessionID
        let linkedChannelName = activeChannelDisplayName

        guard let created = taskStore.addTask(
            title: raw,
            channelID: linkedChannelID,
            channelName: linkedChannelName
        ) else { return }

        Haptics.success()
        taskDraft = ""
        typingTask = false
        showToast(
            "已加入重要任务",
            icon: "checkmark.circle.fill",
            iconColor: .jade,
            duration: 4.0,
            actionTitle: "撤销"
        ) {
            taskStore.remove(created.id)
            showToast("已撤销刚才的任务")
        }
    }

    private func dispatchTaskToUltron(_ task: UltronTask) {
        let title = task.trimmedTitle
        guard !title.isEmpty else { return }
        var segments: [String] = ["帮我一起推进这项任务：「\(title)」"]
        if let due = task.dueLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !due.isEmpty {
            segments.append("时间要求：\(due)")
        }
        if let note = task.trimmedNote {
            segments.append("补充背景：\(note)")
        }
        let prompt = segments.joined(separator: "，") + "。请直接给我清晰可执行的下一步建议。"
        let preferredChannelID = resolvedTaskSessionID(for: task)
        let trackedID: UUID? = taskStore.tasks.contains(where: { $0.id == task.id }) ? task.id : nil
        sendInChannel(
            targetID: preferredChannelID,
            prompt: prompt,
            titleHint: String(title.prefix(24)),
            dispatchedTaskID: trackedID
        )
    }

    private func jumpToSessionFromTasks(_ sessionID: String) {
        let cleaned = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        Haptics.tap()
        if let matched = history.first(where: { $0.id == cleaned }) {
            selectConversation(matched)
            return
        }
        let fallbackTitle = channels.profile(for: cleaned)?.trimmedName
        let stub = Conversation(
            id: cleaned,
            title: fallbackTitle,
            opening: nil,
            answer: nil,
            date: channels.profile(for: cleaned)?.updatedAt,
            count: 0
        )
        selectConversation(stub)
    }

    private func askAboutMemoryFromHub(_ entry: MemoryEntry) {
        let text = entry.trimmedText
        guard !text.isEmpty else { return }
        let prompt = "关于我之前记下的这条\(entry.category.rawValue)：「\(text)」，结合最近的沟通情况，你觉得这条偏好现在还合适吗，或者有什么可以微调的地方？"
        let primaryID = channels.primaryProfile()?.id ?? activeSessionID
        sendInChannel(targetID: primaryID, prompt: prompt, titleHint: "记忆回顾")
    }

    private func selectSessionTone(_ tone: CommunicationTone) {
        Haptics.soft()
        let baseline = activeChannelProfile?.defaultTone ?? pendingChannel?.defaultTone ?? memoryStore.defaultTone
        UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
            if tone == baseline {
                sessionToneOverride = nil
            } else {
                sessionToneOverride = tone
            }
        }
    }

    private func handleFollowUpChip(_ chip: FollowUpChip, sourceLine: Line?) {
        switch chip.action {
        case .sendPrompt(let prompt):
            Haptics.tap()
            send(overrideText: prompt, attachContextChips: false)

        case .createTask(let title, let note):
            let preview = sourceLine.map { Self.compactLinePreview(AssistantActions.extract($0.text).display) }
            guard let created = taskStore.addTask(
                title: title,
                note: note,
                status: .active,
                channelID: activeSessionID,
                channelName: activeChannelDisplayName,
                sourceLinePreview: preview
            ) else { return }
            Haptics.success()
            showToast(
                "已加入重要任务",
                icon: "checkmark.circle.fill",
                iconColor: .jade,
                duration: 4.0,
                actionTitle: "撤销"
            ) {
                taskStore.remove(created.id)
                showToast("已撤销刚才的任务")
            }

        case .prefillInput(let prefix):
            Haptics.soft()
            draft = prefix
            focusChatComposerDeferred()
        }
    }

    private func condenseAssistantReply(_ line: Line, isLatest: Bool) {
        guard !isSending && !probing && !syncState.isForegroundSyncing else { return }
        Haptics.tap()
        if isLatest {
            send(
                overrideText: "请把你刚才的回复精简重述成 3 条以内核心要点，结论先行、去掉冗余。",
                attachContextChips: false
            )
        } else {
            let displayText = AssistantActions.extract(line.text).display
            let preview = Self.compactLinePreview(displayText, limit: 110)
            let prompt = "[引用消息]\n> \(preview)\n\n请把上面这条回复精简重述成 3 条以内核心要点，结论先行。"
            send(overrideText: prompt, attachContextChips: false)
        }
    }

    private func createTaskFromAssistantReply(_ line: Line, status: UltronTaskStatus) {
        let displayText = AssistantActions.extract(line.text).display
        let draftTask = Self.extractTaskFromReply(displayText, channelName: activeChannelDisplayName)
        let preview = Self.compactLinePreview(displayText)
        guard let created = taskStore.addTask(
            title: draftTask.title,
            note: draftTask.note,
            status: status,
            channelID: activeSessionID,
            channelName: activeChannelDisplayName,
            sourceLinePreview: preview
        ) else { return }

        Haptics.success()
        let toastText = status == .awaitingReview ? "已标记为待审阅" : "已转为重要任务"
        let toastIcon = status == .awaitingReview ? "clock.badge.questionmark" : "checkmark.circle.fill"
        let toastColor: Color = status == .awaitingReview ? .amberWarm : .jade
        showToast(
            toastText,
            icon: toastIcon,
            iconColor: toastColor,
            duration: 4.0,
            actionTitle: "撤销"
        ) {
            taskStore.remove(created.id)
            showToast("已撤销")
        }
    }

    private static func compactLinePreview(_ text: String, limit: Int = 140) -> String {
        let collapsed = text
            .replacingOccurrences(of: "```", with: "")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "#", with: "")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        if collapsed.count <= limit {
            return collapsed
        }
        return String(collapsed.prefix(limit - 1)) + "…"
    }

    private static func extractTaskFromReply(_ text: String, channelName: String?) -> (title: String, note: String?) {
        let rawLines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") && $0 != "---" }

        func clean(_ line: String) -> String {
            var s = line
            while s.hasPrefix("#") {
                s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
            for prefix in ["- ", "* ", "• ", "· ", "> "] where s.hasPrefix(prefix) {
                s = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                break
            }
            if let first = s.first, first.isNumber {
                let rest = s.drop(while: { $0.isNumber })
                if rest.hasPrefix(".") || rest.hasPrefix("、") || rest.hasPrefix(")") || rest.hasPrefix("）") {
                    s = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
            }
            return s
                .replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "__", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let firstAction = rawLines.first { line in
            line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ")
                || (line.first?.isNumber == true && (line.contains(".") || line.contains("、")))
        } ?? rawLines.first ?? ""

        let cleaned = clean(firstAction)
        let title: String
        if cleaned.count >= 4 {
            let cutSet = CharacterSet(charactersIn: "。！？；")
            let clause: String
            if let idx = cleaned.rangeOfCharacter(from: cutSet),
               cleaned.distance(from: cleaned.startIndex, to: idx.lowerBound) >= 6 {
                clause = String(cleaned[..<idx.lowerBound])
            } else {
                clause = cleaned
            }
            title = clause.count <= 36 ? clause : String(clause.prefix(35)) + "…"
        } else if let channelName, !channelName.isEmpty {
            title = "跟进「\(channelName)」回复"
        } else {
            title = "跟进 Ultron 回复要点"
        }

        let summary = compactLinePreview(text, limit: 150)
        return (title, summary.isEmpty ? nil : summary)
    }

    // MARK: - On-Device Voice Capture (Tap-to-Toggle + Hold-to-Talk), AppIntents Bridge & Late-Night Rhythm Anchor

    private func holdOrTapVoiceGesture(target: VoiceCaptureTarget) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if holdPressTask == nil && !holdDidEngage {
                    holdPressTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(230))
                        guard !Task.isCancelled else { return }
                        holdDidEngage = true
                        UltronMotion.perform(UltronMotion.composer, reduceMotion: reduceMotion) {
                            isHoldToTalkActive = true
                            holdToTalkCancelTriggered = false
                        }
                        if !isVoiceActive {
                            startVoiceCapture(eveningUnload: false, target: target)
                        }
                    }
                }

                if holdDidEngage {
                    let upwardDistance = max(0, -value.translation.height)
                    let shouldCancel = upwardDistance > 48
                    if shouldCancel != holdToTalkCancelTriggered {
                        if shouldCancel {
                            Haptics.warning()
                        } else {
                            Haptics.selection()
                        }
                        UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                            holdToTalkCancelTriggered = shouldCancel
                        }
                    }
                }
            }
            .onEnded { _ in
                holdPressTask?.cancel()
                holdPressTask = nil

                if holdDidEngage {
                    let shouldCancel = holdToTalkCancelTriggered
                    holdDidEngage = false
                    UltronMotion.perform(UltronMotion.composer, reduceMotion: reduceMotion) {
                        isHoldToTalkActive = false
                        holdToTalkCancelTriggered = false
                    }
                    if shouldCancel {
                        cancelVoiceCapture()
                        showToast("已取消语音录入", icon: "mic.slash", iconColor: palette.secondaryInk, duration: 1.4)
                    } else {
                        finishVoiceCapture()
                    }
                } else {
                    if isVoiceActive {
                        finishVoiceCapture()
                    } else {
                        startVoiceCapture(eveningUnload: false, target: target)
                    }
                }
            }
    }

    private func cancelPendingHoldToTalk() {
        holdPressTask?.cancel()
        holdPressTask = nil
        holdDidEngage = false
        if isHoldToTalkActive || holdToTalkCancelTriggered {
            isHoldToTalkActive = false
            holdToTalkCancelTriggered = false
        }
    }

    private func startVoiceCapture(eveningUnload: Bool, target: VoiceCaptureTarget = .chat) {
        guard !isVoiceActive else { return }
        Haptics.tap()
        voiceCaptureTarget = target
        typing = false
        typingTask = false
        if target == .task {
            taskVoiceDraftPrefix = trimmedTaskDraft
            UltronMotion.perform(UltronMotion.composer, reduceMotion: reduceMotion) {
                isEveningUnloadMode = false
            }
        } else {
            voiceDraftPrefix = trimmed
            UltronMotion.perform(UltronMotion.composer, reduceMotion: reduceMotion) {
                isEveningUnloadMode = eveningUnload
                pendingMemoryCandidate = nil
                pendingMemoryCandidateSourceSnippet = nil
            }
        }

        #if DEBUG
        if isPreviewMode {
            let demoText: String
            if target == .task {
                demoText = "明早九点前把设计评审材料发给大家"
            } else {
                demoText = eveningUnload
                    ? "今天把核心方案收口了，明天上午只需要确认测试反馈并把发布说明整理出来"
                    : PreviewScene.sampleVoiceTranscript
            }
            voiceEngine.seedPreview(listening: true, transcript: demoText, audioLevel: 0.60, elapsedSeconds: 1)
            syncLiveVoiceTranscript(demoText)
            return
        }
        #endif

        Task {
            await voiceEngine.start(localeIdentifier: "zh-CN")
        }
    }

    private func syncLiveVoiceTranscript(_ spoken: String) {
        let cleaned = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        switch voiceCaptureTarget {
        case .chat:
            draftUsedVoiceCapture = true
            if voiceDraftPrefix.isEmpty {
                draft = cleaned
            } else {
                draft = "\(voiceDraftPrefix)\n\(cleaned)"
            }
        case .task:
            if taskVoiceDraftPrefix.isEmpty {
                taskDraft = cleaned
            } else {
                taskDraft = "\(taskVoiceDraftPrefix) \(cleaned)"
            }
        }
    }

    private func finishVoiceCapture() {
        Haptics.soft()
        let finalSpoken = voiceEngine.stop()
        if !finalSpoken.isEmpty {
            syncLiveVoiceTranscript(finalSpoken)
        }
        cancelPendingHoldToTalk()
        switch voiceCaptureTarget {
        case .chat:
            voiceDraftPrefix = ""
            if trimmed.isEmpty {
                draftUsedVoiceCapture = false
                UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                    isEveningUnloadMode = false
                }
            }
        case .task:
            taskVoiceDraftPrefix = ""
        }
    }

    private func cancelVoiceCapture() {
        Haptics.soft()
        voiceEngine.cancel()
        cancelPendingHoldToTalk()
        switch voiceCaptureTarget {
        case .chat:
            draft = voiceDraftPrefix
            voiceDraftPrefix = ""
            draftUsedVoiceCapture = false
            UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
                isEveningUnloadMode = false
            }
        case .task:
            taskDraft = taskVoiceDraftPrefix
            taskVoiceDraftPrefix = ""
        }
    }

    private func recordNightActiveAnchorIfNeeded(label: String) {
        guard !isPreviewMode else { return }
        let now = Date()
        guard lifeRhythm.schedule.isWithinLateNightWindow(now) else { return }
        if let latest = lifeRhythm.signals.first(where: { $0.kind == .nightActive }),
           now.timeIntervalSince(latest.timestamp) < 1800 {
            return
        }
        lifeRhythm.record(kind: .nightActive, label: label, at: now)
    }

    private func handlePendingIntentAction() {
        guard !isPreviewMode else { return }
        lifeRhythm.reloadFromStorage()
        guard let action = UltronIntentActionBridge.consumePending() else { return }

        closeDrawer()
        isShowingChannelHome = false
        settings = false
        capabilitiesSheet = nil
        presentedWorkspace = nil

        switch action {
        case .quickAsk(let text, let sendImmediately):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return }
            if selectedTab != .chat {
                selectTab(.chat)
            }
            if sendImmediately && !isSending && !probing && !syncState.isSyncing {
                sendInPrimaryOrActiveChannel(prompt: cleaned, titleHint: String(cleaned.prefix(24)))
            } else {
                draft = cleaned
                focusChatComposerDeferred()
            }

        case .openMorningBrief:
            selectTab(.today)
            Task(priority: .utility) {
                await contextBridge.refreshAllStatuses()
                if contextBridge.hasAnyAuthorization {
                    await contextBridge.refreshSnapshot()
                }
            }

        case .openVoiceCapture:
            if selectedTab != .chat {
                selectTab(.chat)
            }
            startVoiceCapture(eveningUnload: false)

        case .openEveningUnload:
            startEveningUnloadFromHub()
        }
    }

    // MARK: - Channel Management & Per-Session Draft Cache

    private func saveCurrentDraft(for key: String? = nil) {
        let resolvedKey = key ?? currentDraftKey
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draftsBySession.removeValue(forKey: resolvedKey)
        } else {
            draftsBySession[resolvedKey] = draft
        }
    }

    private func restoreDraft(for key: String) {
        draft = draftsBySession[key] ?? ""
    }

    @ViewBuilder
    private func channelEditorSheet(for target: ChannelEditorTarget) -> some View {
        switch target {
        case .create:
            ChannelEditorView(
                isEditing: false,
                initialIcon: channelEditorInitialExpanded ? "airplane" : "sparkles",
                initialTint: channelEditorInitialExpanded ? .slate : .vermilion,
                initialPickerExpanded: channelEditorInitialExpanded,
                onSaveResult: { result in
                    enterPendingChannel(
                        PendingChannel(
                            name: result.name,
                            icon: result.icon,
                            tint: result.tint,
                            note: result.note,
                            isPrimary: result.isPrimary,
                            defaultTone: result.defaultTone,
                            channelRules: result.channelRules
                        )
                    )
                }
            )

        case .editPending(let pending):
            ChannelEditorView(
                isEditing: true,
                title: "编辑频道",
                initialName: pending.name,
                initialIcon: pending.icon,
                initialTint: pending.tint,
                initialNote: pending.note,
                initialIsPrimary: pending.isPrimary,
                initialDefaultTone: pending.defaultTone,
                initialChannelRules: pending.channelRules,
                initialPickerExpanded: channelEditorInitialExpanded,
                initialFocusInstructions: channelEditorInitialFocusInstructions,
                onSaveResult: { result in
                    let previousKey = currentDraftKey
                    saveCurrentDraft(for: previousKey)
                    let updated = PendingChannel(
                        name: result.name,
                        icon: result.icon,
                        tint: result.tint,
                        note: result.note,
                        isPrimary: result.isPrimary,
                        defaultTone: result.defaultTone,
                        channelRules: result.channelRules
                    )
                    pendingChannel = updated
                    currentTitle = updated.name
                    if let saved = draftsBySession.removeValue(forKey: previousKey) {
                        draftsBySession["pending:\(updated.name):\(updated.icon)"] = saved
                        draft = saved
                    }
                    showToast("已更新频道设置")
                },
                onRemove: {
                    let previousKey = currentDraftKey
                    draftsBySession.removeValue(forKey: previousKey)
                    isShowingChannelHome = false
                    pendingChannel = nil
                    currentTitle = nil
                    isComposingInUnboundPrimaryChannel = (activeSessionID == nil && channels.primaryProfile() == nil)
                    restoreDraft(for: "home:new")
                    showToast("已取消新建频道")
                }
            )

        case .editSession(let conversation, let existing):
            if let existing {
                ChannelEditorView(
                    profile: existing,
                    initialPickerExpanded: channelEditorInitialExpanded,
                    initialFocusInstructions: channelEditorInitialFocusInstructions,
                    onSaveResult: { result in
                        let updated = ChannelProfile(
                            id: conversation.id,
                            name: result.name,
                            icon: result.icon,
                            tint: result.tint,
                            note: result.note,
                            isPrimary: result.isPrimary,
                            updatedAt: Date(),
                            defaultTone: result.defaultTone,
                            channelRules: result.channelRules
                        )
                        channels.upsert(updated)
                        if activeSessionID == conversation.id {
                            currentTitle = updated.trimmedName
                        }
                        showToast(result.isPrimary && !existing.isPrimary ? "已设为主频道" : "已更新频道")
                    },
                    onRemove: {
                        channels.remove(id: conversation.id)
                        if activeSessionID == conversation.id {
                            currentTitle = conversation.label
                        }
                        showToast("已移出频道")
                    }
                )
            } else {
                ChannelEditorView(
                    isEditing: true,
                    title: channelEditorInitialFocusInstructions ? "频道说明与指令" : "设为频道",
                    initialName: conversation.label,
                    initialIcon: "sparkles",
                    initialTint: .vermilion,
                    initialNote: "",
                    initialIsPrimary: false,
                    initialPickerExpanded: channelEditorInitialExpanded,
                    initialFocusInstructions: channelEditorInitialFocusInstructions,
                    onSaveResult: { result in
                        let created = ChannelProfile(
                            id: conversation.id,
                            name: result.name,
                            icon: result.icon,
                            tint: result.tint,
                            note: result.note,
                            isPrimary: result.isPrimary,
                            updatedAt: Date(),
                            defaultTone: result.defaultTone,
                            channelRules: result.channelRules
                        )
                        channels.upsert(created)
                        if activeSessionID == conversation.id {
                            currentTitle = created.trimmedName
                        }
                        showToast(result.isPrimary ? "已设为主频道" : "已归类为频道")
                    },
                    onRemove: nil
                )
            }
        }
    }

    private func openCreateChannel() {
        guard live else {
            settings = true
            return
        }
        Haptics.tap()
        typing = false
        channelEditorInitialExpanded = false
        channelEditorInitialFocusInstructions = false
        channelEditorTarget = .create
    }

    private func openCreateChannelFromDrawer() {
        closeDrawer()
        openCreateChannel()
    }

    private func openEditChannelFromDrawer(_ item: Conversation) {
        typing = false
        channelEditorInitialExpanded = false
        channelEditorInitialFocusInstructions = false
        channelEditorTarget = .editSession(
            conversation: item,
            existing: channels.profile(for: item.id)
        )
    }

    private func channelInstructionsSheet(for target: ChannelActionTarget) -> some View {
        let existing = channels.profile(for: target.conversation.id) ?? target.profile
        let isPrimary = existing?.isPrimary == true
        let displayName: String = {
            if let existing, !existing.trimmedName.isEmpty {
                return existing.trimmedName
            }
            return isPrimary ? ChannelStore.primaryChannelName : target.conversation.label
        }()

        return ChannelInstructionsSheetView(
            channelName: displayName,
            tint: existing?.tint ?? .vermilion,
            initialNote: existing?.note ?? "",
            initialDefaultTone: existing?.defaultTone,
            initialRules: existing?.channelRules ?? []
        ) { note, defaultTone, rules in
            let latest = channels.profile(for: target.conversation.id) ?? existing
            let resolvedIsPrimary = latest?.isPrimary ?? false
            let resolvedName: String = {
                if let latest, !latest.trimmedName.isEmpty {
                    return latest.trimmedName
                }
                return resolvedIsPrimary ? ChannelStore.primaryChannelName : target.conversation.label
            }()
            let updated = ChannelProfile(
                id: target.conversation.id,
                name: resolvedName,
                icon: latest?.icon ?? "sparkles",
                tint: latest?.tint ?? .vermilion,
                note: note,
                isPrimary: resolvedIsPrimary,
                updatedAt: Date(),
                defaultTone: defaultTone,
                channelRules: rules,
                isArchived: latest?.isArchived ?? false
            )
            channels.upsert(updated)
            showToast("已保存频道指令", placement: showHistory ? .bottom : .top)
        }
    }

    private func channelCustomizeSheet(for target: ChannelActionTarget) -> some View {
        let existing = channels.profile(for: target.conversation.id) ?? target.profile
        let isPrimary = existing?.isPrimary == true
        let initialName: String = {
            if isPrimary {
                return ChannelStore.primaryChannelName
            }
            if let existing, !existing.trimmedName.isEmpty {
                return existing.trimmedName
            }
            return target.conversation.label
        }()

        return ChannelCustomizeSheetView(
            initialName: initialName,
            initialIcon: existing?.icon ?? "sparkles",
            initialTint: existing?.tint ?? .vermilion,
            isPrimary: isPrimary
        ) { name, icon, tint in
            let latest = channels.profile(for: target.conversation.id) ?? existing
            let resolvedIsPrimary = latest?.isPrimary ?? false
            let resolvedName = resolvedIsPrimary ? ChannelStore.primaryChannelName : name
            let updated = ChannelProfile(
                id: target.conversation.id,
                name: resolvedName,
                icon: icon,
                tint: tint,
                note: latest?.note ?? "",
                isPrimary: resolvedIsPrimary,
                updatedAt: Date(),
                defaultTone: latest?.defaultTone,
                channelRules: latest?.channelRules ?? [],
                isArchived: latest?.isArchived ?? false
            )
            channels.upsert(updated)
            if activeSessionID == target.conversation.id {
                currentTitle = updated.trimmedName
            }
            showToast("已更新频道外观", placement: showHistory ? .bottom : .top)
        }
    }

    private func openChannelInstructions(for item: Conversation) {
        typing = false
        channelInstructionsTarget = ChannelActionTarget(
            conversation: item,
            profile: channels.profile(for: item.id)
        )
    }

    private func openChannelCustomize(for item: Conversation) {
        typing = false
        channelCustomizeTarget = ChannelActionTarget(
            conversation: item,
            profile: channels.profile(for: item.id)
        )
    }

    private func openEditChannelInstructionsFromDrawer(_ item: Conversation) {
        openChannelInstructions(for: item)
    }

    private func openCustomizeChannelFromDrawer(_ item: Conversation) {
        openChannelCustomize(for: item)
    }

    private func openEditCurrentChannel(expandPicker: Bool = false, focusInstructions: Bool = false) {
        guard let sid = activeSessionID else { return }
        typing = false
        channelEditorInitialExpanded = expandPicker
        channelEditorInitialFocusInstructions = focusInstructions
        channelEditorTarget = .editSession(
            conversation: activeConversationSnapshot(for: sid),
            existing: channels.profile(for: sid)
        )
    }

    private func openEditPendingChannel(expandPicker: Bool = false, focusInstructions: Bool = false) {
        guard let pending = pendingChannel else { return }
        typing = false
        channelEditorInitialExpanded = expandPicker
        channelEditorInitialFocusInstructions = focusInstructions
        channelEditorTarget = .editPending(pending)
    }

    private func setPrimaryFromDrawer(_ item: Conversation) {
        channels.setPrimary(sessionID: item.id, fallbackTitle: item.label)
        Haptics.success()
        showToast("已设为主频道")
    }

    private func setCurrentAsPrimary() {
        guard let sid = activeSessionID else { return }
        channels.setPrimary(sessionID: sid, fallbackTitle: activeTitleText)
        Haptics.success()
        showToast("已设为主频道")
    }

    private func enterPendingChannel(_ pending: PendingChannel) {
        isShowingChannelHome = false
        if selectedTab != .chat {
            selectTab(.chat)
        }
        saveCurrentDraft()
        replySpeaker.stop()
        queueDrainTask?.cancel()
        queuedPrompts.removeAll()
        activeReplyQuote = nil
        longPressTarget = nil
        lastFailedNewChatDraft = nil
        silentRetryPending = false
        silentRetrySessionID = nil
        newReplyDividerBeforeLineID = nil
        pendingNewReplyDividerForSessionID = nil
        sessionToneOverride = nil
        pendingMemoryCandidate = nil
        pendingMemoryCandidateSourceSnippet = nil
        revisionDocIDByLineID.removeAll()
        taskThreadIDByLineID.removeAll()
        dismissedCandidateLineIDs.removeAll()
        cancelPendingHoldToTalk()

        #if DEBUG
        if isPreviewMode {
            cancelActiveTurnIfNeeded(closeGateway: false)
            UltronMotion.perform(UltronMotion.morph, reduceMotion: reduceMotion) {
                previewSessionID = nil
                pendingChannel = pending
                isComposingInUnboundPrimaryChannel = false
                lines = []
                currentTitle = pending.name
                currentSessionDate = nil
                confirmedEmpty = false
                syncState = .idle
                needsSync = false
                pendingUserLineID = nil
                acknowledgedUserLineID = nil
                activeApprovalNotice = nil
                expandedLineageLineIDs.removeAll()
                expandedContextLineIDs.removeAll()
                restoreDraft(for: "pending:\(pending.name):\(pending.icon)")
            }
            resetScrollIndicators()
            showToast("频道「\(pending.name)」已就绪")
            return
        }
        #endif

        do {
            cancelActiveTurnIfNeeded(closeGateway: false)
            syncGeneration += 1
            syncTask?.cancel()
            syncTask = nil
            syncTaskSessionID = nil
            poll?.cancel()
            cancelSilentHistoryPrewarm()
            pendingRestoreSessionID = nil
            switchingToSessionID = nil
            isComposingInUnboundPrimaryChannel = false
            if live { try gateway.newChat() }
            UltronMotion.perform(UltronMotion.morph, reduceMotion: reduceMotion) {
                pendingChannel = pending
                lines = []
                currentTitle = pending.name
                currentSessionDate = nil
                confirmedEmpty = false
                syncState = .idle
                deltas = nil
                needsSync = false
                pendingSync = false
                pendingUserLineID = nil
                acknowledgedUserLineID = nil
                activeApprovalNotice = nil
                expandedLineageLineIDs.removeAll()
                expandedContextLineIDs.removeAll()
                restoreDraft(for: "pending:\(pending.name):\(pending.icon)")
            }
            resetScrollIndicators()
            showToast("频道「\(pending.name)」已就绪")
        } catch {
            syncState = .failed(.network("无法更新本机登录记录"))
        }
    }

    private func sendPendingChannelIntro() {
        guard let pending = pendingChannel else { return }
        let note = pending.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { return }
        let lead = trimmed.isEmpty ? "开始在「\(pending.name)」频道交流" : trimmed
        let body = "\(lead)\n\n【频道背景 · \(pending.name)】\n\(note)"
        let draftSnapshot = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        send(
            overrideText: body,
            draftToClearOnSuccess: draftSnapshot.isEmpty ? nil : draftSnapshot,
            draftKeyToClearOnSuccess: currentDraftKey
        )
    }

    private func bindPendingChannelIfNeeded(
        _ staged: PendingChannel?,
        firstPrompt: String,
        replyPreview: String? = nil
    ) {
        guard let staged, pendingChannel == staged else { return }
        guard let realID = gateway.selected, !realID.isEmpty else { return }

        let profile = ChannelProfile(
            id: realID,
            name: staged.name,
            icon: staged.icon,
            tint: staged.tint,
            note: staged.note,
            isPrimary: staged.isPrimary,
            updatedAt: Date(),
            defaultTone: staged.defaultTone,
            channelRules: staged.channelRules
        )
        channels.upsert(profile)
        pendingChannel = nil
        currentTitle = profile.trimmedName
        currentSessionDate = Date()

        let opening = Conversation.clean(firstPrompt)
        let answer = Conversation.clean(replyPreview)
        if let idx = history.firstIndex(where: { $0.id == realID }) {
            let old = history[idx]
            history[idx] = Conversation(
                id: realID,
                title: old.title ?? profile.trimmedName,
                opening: old.opening ?? opening,
                answer: answer ?? old.answer,
                date: Date(),
                count: max(old.count, lines.count)
            )
        } else {
            history.insert(
                Conversation(
                    id: realID,
                    title: profile.trimmedName,
                    opening: opening,
                    answer: answer,
                    date: Date(),
                    count: lines.count
                ),
                at: 0
            )
        }
    }

    private func selectConversation(_ item: Conversation) {
        let wasDrawerOpen = showHistory
        closeDrawer()
        isShowingChannelHome = false
        if selectedTab != .chat {
            selectTab(.chat, animated: !wasDrawerOpen)
        }
        guard item.id != activeSessionID else { return }

        cancelActiveTurnIfNeeded(closeGateway: !isPreviewMode)
        isComposingInUnboundPrimaryChannel = false
        let wasUnread = channels.isUnread(item.id)
        channels.clearUnread(item.id)
        replySpeaker.stop()
        queueDrainTask?.cancel()
        queuedPrompts.removeAll()
        activeReplyQuote = nil
        longPressTarget = nil
        lastFailedNewChatDraft = nil
        draftUsedVoiceCapture = false
        sessionToneOverride = nil
        pendingMemoryCandidateSourceSnippet = nil
        revisionDocIDByLineID.removeAll()
        taskThreadIDByLineID.removeAll()
        dismissedCandidateLineIDs.removeAll()
        cancelPendingHoldToTalk()

        #if DEBUG
        if isPreviewMode {
            saveCurrentDraft()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                pendingChannel = nil
                previewSessionID = item.id
                currentTitle = channels.displayName(for: item)
                currentSessionDate = item.date ?? Date()
                confirmedEmpty = item.isEmpty
                syncState = .idle
                needsSync = false
                pendingUserLineID = nil
                acknowledgedUserLineID = nil
                activeApprovalNotice = nil
                pendingServerRequests.removeAll()
                isSubmittingServerRequestID = nil
                pendingMemoryCandidate = nil
                isEveningUnloadMode = false
                expandedLineageLineIDs.removeAll()
                expandedContextLineIDs.removeAll()
                if item.isEmpty {
                    lines = []
                } else if item.id == PreviewScene.projectChannelSessionID {
                    lines = PreviewScene.sampleChannelChatLines
                } else {
                    lines = PreviewScene.sampleLongLines
                }
                newReplyDividerBeforeLineID = wasUnread ? lines.last(where: { !$0.mine })?.id : nil
                restoreDraft(for: "session:\(item.id)")
            }
            refreshCachedFollowUpSuggestions()
            resetScrollIndicators()
            return
        }
        #endif

        pendingNewReplyDividerForSessionID = wasUnread ? item.id : nil
        if !wasUnread {
            newReplyDividerBeforeLineID = nil
        }
        currentTitle = channels.displayName(for: item)
        currentSessionDate = item.date
        restore(item.id)
    }

    private func selectPrimaryChannelFromDrawer() {
        let wasDrawerOpen = showHistory
        closeDrawer()
        if selectedTab != .chat {
            selectTab(.chat, animated: !wasDrawerOpen)
        }
        let archivedIDs = Set(trashHistory.map(\.id))
        if let primary = channels.primaryProfile(),
           !primary.id.isEmpty,
           !archivedIDs.contains(primary.id) {
            if let matched = history.first(where: { $0.id == primary.id }) {
                selectConversation(matched)
                return
            }
            if history.isEmpty && (historyLoading || !historyError.isEmpty) {
                let stub = Conversation(
                    id: primary.id,
                    title: primary.trimmedName.isEmpty ? ChannelStore.primaryChannelName : primary.trimmedName,
                    opening: nil,
                    answer: nil,
                    date: primary.updatedAt,
                    count: 0
                )
                selectConversation(stub)
                return
            }
            if !history.isEmpty {
                channels.detachSession(primary.id)
            }
        }
        enterEmptyPrimaryChannel()
    }

    private func enterEmptyPrimaryChannel() {
        isShowingChannelHome = false
        cancelActiveTurnIfNeeded(closeGateway: !isPreviewMode)
        replySpeaker.stop()
        queueDrainTask?.cancel()
        queuedPrompts.removeAll()
        activeReplyQuote = nil
        longPressTarget = nil
        lastFailedNewChatDraft = nil
        silentRetryPending = false
        silentRetrySessionID = nil
        newReplyDividerBeforeLineID = nil
        pendingNewReplyDividerForSessionID = nil
        draftUsedVoiceCapture = false
        sessionToneOverride = nil
        pendingMemoryCandidate = nil
        pendingMemoryCandidateSourceSnippet = nil
        revisionDocIDByLineID.removeAll()
        taskThreadIDByLineID.removeAll()
        dismissedCandidateLineIDs.removeAll()
        cancelPendingHoldToTalk()
        if isVoiceActive {
            cancelVoiceCapture()
        }
        saveCurrentDraft()

        #if DEBUG
        if isPreviewMode {
            previewSessionID = nil
            pendingChannel = nil
            isComposingInUnboundPrimaryChannel = (channels.primaryProfile() == nil)
            lines = []
            currentTitle = ChannelStore.primaryChannelName
            currentSessionDate = nil
            confirmedEmpty = false
            syncState = .idle
            needsSync = false
            pendingUserLineID = nil
            acknowledgedUserLineID = nil
            activeApprovalNotice = nil
            isEveningUnloadMode = false
            expandedLineageLineIDs.removeAll()
            expandedContextLineIDs.removeAll()
            cachedFollowUpLineID = nil
            cachedFollowUpChips = []
            restoreDraft(for: "home:new")
            resetScrollIndicators()
            return
        }
        #endif

        syncGeneration += 1
        syncTask?.cancel()
        syncTask = nil
        syncTaskSessionID = nil
        poll?.cancel()
        cancelSilentHistoryPrewarm()
        pendingRestoreSessionID = nil
        switchingToSessionID = nil
        clearActiveDispatchedTask()
        clearActiveRevision()
        revisionDocIDByLineID.removeAll()
        taskThreadIDByLineID.removeAll()
        if live && gateway.selected != nil {
            try? gateway.newChat()
        }
        pendingChannel = nil
        isComposingInUnboundPrimaryChannel = (channels.primaryProfile() == nil)
        lines = []
        currentTitle = ChannelStore.primaryChannelName
        currentSessionDate = nil
        confirmedEmpty = false
        restoreDraft(for: "home:new")
        syncState = .idle
        deltas = nil
        needsSync = false
        pendingSync = false
        pendingUserLineID = nil
        acknowledgedUserLineID = nil
        activeApprovalNotice = nil
        isEveningUnloadMode = false
        expandedLineageLineIDs.removeAll()
        expandedContextLineIDs.removeAll()
        cachedFollowUpLineID = nil
        cachedFollowUpChips = []
        resetScrollIndicators()
    }

    // MARK: - Actions & Non-Blocking State Machine

    private func openHistory() {
        Haptics.tap()
        typing = false
        longPressTarget = nil
        if isReplyFocusActive {
            activeReplyQuote = nil
        }
        clearTabTransitionVisibility()
        if isVoiceActive {
            finishVoiceCapture()
        }
        if live {
            if history.isEmpty && !isPreviewMode {
                let cached = snapshotCache.loadConversations()
                if !cached.isEmpty {
                    history = cached
                }
            }
            drawerMotion.reset()
            UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
                showHistory = true
            }
            if !isPreviewMode {
                loadHistory(silent: !history.isEmpty)
            }
        } else {
            settings = true
        }
    }

    private func closeDrawer() {
        guard showHistory || drawerMotion.dragOffset != 0 else { return }
        Haptics.soft()
        drawerMotion.isDragging = false
        drawerMotion.dragAnchorX = 0
        drawerMotion.dragRejected = false
        UltronMotion.perform(UltronMotion.drawer, reduceMotion: reduceMotion) {
            showHistory = false
            drawerMotion.dragOffset = 0
        }
    }

    private func compose() {
        Haptics.tap()
        isShowingChannelHome = false
        cancelActiveTurnIfNeeded(closeGateway: !isPreviewMode)
        replySpeaker.stop()
        queueDrainTask?.cancel()
        queuedPrompts.removeAll()
        activeReplyQuote = nil
        longPressTarget = nil
        lastFailedNewChatDraft = nil
        silentRetryPending = false
        silentRetrySessionID = nil
        newReplyDividerBeforeLineID = nil
        pendingNewReplyDividerForSessionID = nil
        draftUsedVoiceCapture = false
        sessionToneOverride = nil
        pendingMemoryCandidate = nil
        pendingMemoryCandidateSourceSnippet = nil
        revisionDocIDByLineID.removeAll()
        taskThreadIDByLineID.removeAll()
        dismissedCandidateLineIDs.removeAll()
        cancelPendingHoldToTalk()
        if isVoiceActive {
            cancelVoiceCapture()
        }
        if selectedTab != .chat {
            selectTab(.chat)
        }
        let previousKey = currentDraftKey
        let wasHomeNew = (previousKey == "home:new")
        if !wasHomeNew {
            saveCurrentDraft(for: previousKey)
        }

        #if DEBUG
        if isPreviewMode {
            previewSessionID = nil
            pendingChannel = nil
            isComposingInUnboundPrimaryChannel = (channels.primaryProfile() == nil)
            lines = []
            currentTitle = ChannelStore.primaryChannelName
            currentSessionDate = nil
            confirmedEmpty = false
            syncState = .idle
            needsSync = false
            pendingUserLineID = nil
            acknowledgedUserLineID = nil
            activeApprovalNotice = nil
            pendingMemoryCandidate = nil
            isEveningUnloadMode = false
            expandedLineageLineIDs.removeAll()
            expandedContextLineIDs.removeAll()
            cachedFollowUpLineID = nil
            cachedFollowUpChips = []
            if !wasHomeNew {
                restoreDraft(for: "home:new")
            }
            resetScrollIndicators()
            focusChatComposerDeferred()
            return
        }
        #endif

        do {
            syncGeneration += 1
            syncTask?.cancel()
            syncTask = nil
            syncTaskSessionID = nil
            poll?.cancel()
            cancelSilentHistoryPrewarm()
            pendingRestoreSessionID = nil
            switchingToSessionID = nil
            if live { try gateway.newChat() }
            pendingChannel = nil
            isComposingInUnboundPrimaryChannel = (channels.primaryProfile() == nil)
            lines = []
            currentTitle = ChannelStore.primaryChannelName
            currentSessionDate = nil
            confirmedEmpty = false
            if !wasHomeNew {
                restoreDraft(for: "home:new")
            }
            syncState = .idle
            deltas = nil
            needsSync = false
            pendingSync = false
            pendingUserLineID = nil
            acknowledgedUserLineID = nil
            activeApprovalNotice = nil
            pendingMemoryCandidate = nil
            isEveningUnloadMode = false
            expandedLineageLineIDs.removeAll()
            expandedContextLineIDs.removeAll()
            cachedFollowUpLineID = nil
            cachedFollowUpChips = []
            resetScrollIndicators()
            focusChatComposerDeferred()
            if live && history.isEmpty && !gatewayBusy {
                loadHistory(silent: true)
            }
        } catch {
            syncState = .failed(.network("无法更新本机登录记录"))
        }
    }

    private func handlePrimaryComposerAction() {
        if let review = activeClarifyReview {
            handleClarify(review.request, answers: review.answers)
            return
        }
        switch composerActionState {
        case .voice:
            startVoiceCapture(eveningUnload: false)
        case .needsSync:
            Haptics.tap()
            if activeSessionID != nil {
                restore()
            } else {
                openSettings(destination: .accountAndNetwork)
            }
        case .ready:
            send()
        case .queueReady:
            enqueueCurrentDraft()
        case .sending:
            cancelActiveTurnFromUser()
        case .empty:
            break
        }
    }

    private func formatQuotedUserBody(_ raw: String, quote: ReplyQuoteContext?) -> String {
        guard let quote else { return raw }
        let quotedLines = quote.previewText
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { "> \($0)" }
            .joined(separator: "\n")
        return "[引用消息]\n\(quotedLines)\n\n\(raw)"
    }

    private func enqueueCurrentDraft() {
        let raw = trimmed
        guard !raw.isEmpty else { return }
        let queuedText = formatQuotedUserBody(raw, quote: activeReplyQuote)
        let draftKeyToClear = currentDraftKey
        Haptics.soft()
        UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
            queuedPrompts.append(queuedText)
            draft = ""
            draftsBySession.removeValue(forKey: draftKeyToClear)
            activeReplyQuote = nil
            draftUsedVoiceCapture = false
        }
    }

    private func drainNextQueuedPromptIfReady() {
        guard !queuedPrompts.isEmpty,
              !isSending,
              pendingServerRequests.isEmpty,
              !probing,
              !syncState.isForegroundSyncing,
              syncState == .idle,
              !requiresExplicitSyncBeforeSend,
              phase == .active else { return }
        let nextPrompt = UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
            queuedPrompts.removeFirst()
        }
        if !send(overrideText: nextPrompt, attachContextChips: false) {
            queuedPrompts.insert(nextPrompt, at: 0)
        }
    }

    private func restoreFailedNewChatDraft() {
        guard let saved = lastFailedNewChatDraft else { return }
        Haptics.soft()
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            if gateway.selected == nil && lines.count == 1 && lines[0].mine {
                lines.removeAll()
                currentTitle = nil
                currentSessionDate = nil
            }
            draft = saved
            lastFailedNewChatDraft = nil
            syncState = .idle
            needsSync = false
        }
        focusChatComposerDeferred()
    }

    private func cancelSilentHistoryPrewarm() {
        guard historyLoading && historyIsSilent else { return }
        let task = historyTask
        historyTaskGeneration += 1
        historyTask = nil
        historyLoading = false
        historyIsSilent = false
        task?.cancel()
        gateway.close()
        cleanupHistoryTask = task
    }

    private func awaitCleanupPredecessor(_ predecessor: Task<Void, Never>?) async {
        guard let predecessor else { return }
        await predecessor.value
        if cleanupHistoryTask == predecessor {
            cleanupHistoryTask = nil
        }
    }

    @discardableResult
    private func send(
        overrideText: String? = nil,
        attachContextChips: Bool = true,
        titleHint: String? = nil,
        fromVoice: Bool = false,
        revisionContext: DocumentRevisionContext? = nil,
        dispatchedTaskID: UUID? = nil,
        draftToClearOnSuccess: String? = nil,
        draftKeyToClearOnSuccess: String? = nil
    ) -> Bool {
        let preservesDraft = overrideText != nil
        let draftClearSnapshot = draftToClearOnSuccess?.trimmingCharacters(in: .whitespacesAndNewlines)
        let draftClearKey = draftKeyToClearOnSuccess ?? currentDraftKey
        // 失败时把没发出去的文字放回输入框；晚间卸载的原话还在框里，不回填展开后的提示词。
        let restoresOnFailure = revisionContext == nil && dispatchedTaskID == nil && draftClearSnapshot == nil
        let raw = (overrideText ?? trimmed).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty && !isSending && pendingServerRequests.isEmpty && !probing && !syncState.isForegroundSyncing && !(historyLoading && !historyIsSilent) && !trashLoading && !routineStore.isPending else {
            if let revisionContext {
                clearRevisionIfMatching(token: revisionContext.token)
            }
            return false
        }
        if requiresExplicitSyncBeforeSend {
            if let revisionContext {
                clearRevisionIfMatching(token: revisionContext.token)
            }
            return false
        }

        replySpeaker.stop()

        if overrideText == nil && isEveningUnloadMode {
            let unloadTranscript = raw
            let wasVoiceUnload = draftUsedVoiceCapture
            let draftKey = currentDraftKey
            let snapshot = contextBridge.snapshot ?? TodayBriefSnapshot()
            let unloadPrompt = snapshot.eveningUnloadPrompt(
                transcript: unloadTranscript,
                preferencesSnippet: memoryStore.activeContextSnippet(),
                rhythm: lifeRhythm
            )
            return sendInPrimaryOrActiveChannel(
                prompt: unloadPrompt,
                titleHint: "晚间卸载",
                fromVoice: wasVoiceUnload,
                draftToClearOnSuccess: unloadTranscript,
                draftKeyToClearOnSuccess: draftKey
            )
        }

        let shouldSpeakReply = speakReplies && !isPreviewMode && (fromVoice || (overrideText == nil && draftUsedVoiceCapture))
        if !preservesDraft {
            draftUsedVoiceCapture = false
        }

        cancelSilentHistoryPrewarm()
        poll?.cancel()
        recordNightActiveAnchorIfNeeded(label: "夜间与 Ultron 对话")

        let detectedMemoryCandidate: MemoryCandidate? = (overrideText == nil)
            ? memoryStore.extractCandidate(from: raw)
            : nil

        let stagedChannel = pendingChannel
        // Lock the intended session target before any state changes so a cached channel switch can never route into the old session.
        let targetSessionID: String? = (stagedChannel == nil) ? activeSessionID : nil
        let shouldBindUnboundPrimary = isComposingInUnboundPrimaryChannel
            && stagedChannel == nil
            && targetSessionID == nil
            && channels.primaryProfile() == nil

        let inFlightRestoreTask: Task<Void, Never>?
        if let targetSessionID, let existingSync = syncTask, syncTaskSessionID == targetSessionID {
            // Preserve the in-flight attachment to the displayed channel and await confirmation before submitting.
            inFlightRestoreTask = existingSync
        } else {
            inFlightRestoreTask = nil
            if syncState.isSilentSyncing || syncTask != nil {
                syncTask?.cancel()
                syncTask = nil
                syncTaskSessionID = nil
                syncGeneration += 1
                if syncState.isSilentSyncing {
                    syncState = .idle
                }
            }
        }
        let quoteForSend = (overrideText == nil) ? activeReplyQuote : nil
        let leadUserText = formatQuotedUserBody(raw, quote: quoteForSend)

        // User body FIRST + "\n\n" + context attachments AFTER so server previews always display clean human prose.
        var composedSections: [String] = [leadUserText]
        if overrideText == nil,
           let staged = stagedChannel,
           !staged.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            composedSections.append("【频道背景 · \(staged.name)】\n\(staged.note.trimmingCharacters(in: .whitespacesAndNewlines))")
        }

        var attachedLocalScheduleContext = false
        if attachContextChips {
            if attachLocalSchedule && contextBridge.hasAnyAuthorization,
               let summary = contextBridge.snapshot?.formattedPanoramicSummary(rhythm: lifeRhythm),
               !summary.isEmpty {
                composedSections.append("[本机脱敏全景上下文]\n\(summary)")
                attachedLocalScheduleContext = true
            }
            if attachPersonalMemory {
                if !memoryStore.enabledPreferenceEntries.isEmpty,
                   let prefs = memoryStore.activeContextSnippet(),
                   !prefs.isEmpty {
                    composedSections.append("[我的个人偏好]\n\(prefs)")
                } else if let rules = memoryStore.activeRulesSnippet(), !rules.isEmpty {
                    composedSections.append(rules)
                }
            }
        }

        // Auto-inject effective communication tone & channel-scoped rules (silently folded by StructuredUserMessage.parse).
        let toneOverrideForSend = sessionToneOverride ?? activeChannelProfile?.defaultTone ?? stagedChannel?.defaultTone
        if !leadUserText.contains("[沟通风格]"),
           let toneSnippet = memoryStore.effectiveToneSnippet(override: toneOverrideForSend),
           !toneSnippet.isEmpty {
            composedSections.append(toneSnippet)
        }
        if !leadUserText.contains("[频道专属规则]") {
            let targetChannelProfile = targetSessionID.flatMap { channels.profile(for: $0) }
            let channelInstructionsSnippet: String? = targetChannelProfile?.resolvedInstructionsSnippet()
                ?? stagedChannel.flatMap { pending in
                    let noteAlreadyAttached = (overrideText == nil && !pending.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        || leadUserText.contains("【频道背景")
                    return ChannelProfile(
                        id: "pending",
                        name: pending.name,
                        icon: pending.icon,
                        tint: pending.tint,
                        note: noteAlreadyAttached ? "" : pending.note,
                        isPrimary: pending.isPrimary,
                        defaultTone: pending.defaultTone,
                        channelRules: pending.channelRules
                    ).resolvedInstructionsSnippet()
                }
            if let channelInstructionsSnippet, !channelInstructionsSnippet.isEmpty {
                composedSections.append(channelInstructionsSnippet)
            }
        }
        let didAttachLocalSchedule = attachedLocalScheduleContext
            || leadUserText.contains("[本机脱敏")
            || leadUserText.contains("[本机今明上下文参考]")
        if revisionContext == nil,
           AssistantActions.shouldAppendReminderInstructions(
               remindersAuthorized: contextBridge.remindersAccess == .authorized,
               attachedLocalSchedule: didAttachLocalSchedule,
               userText: raw
           ) {
            let instruction = AssistantActions.buildReminderInstruction(
                reminders: contextBridge.snapshot?.pendingReminders ?? []
            )
            composedSections.append(instruction)
        }
        if revisionContext == nil, raw.contains("频道"), !raw.contains(AssistantActions.instructionHeader) {
            if composedSections.last?.hasPrefix(AssistantActions.instructionHeader) == true {
                composedSections[composedSections.count - 1] += "\n" + AssistantActions.channelInstruction
            } else {
                composedSections.append(AssistantActions.instructionHeader + "\n" + AssistantActions.channelInstruction)
            }
        }
        var pendingReactionKeys: [String] = []
        if overrideText == nil,
           let reactionPayload = reactionStore.formattedPendingBlock(forSessionID: targetSessionID) {
            composedSections.append(reactionPayload.block)
            pendingReactionKeys = reactionPayload.keys
        }
        let s = composedSections.joined(separator: "\n\n")

        Haptics.tap()
        let wasEmpty = lines.isEmpty
        let userLine = Line(mine: true, text: s)
        sendFlightLineID = userLine.id
        let sendNow = Date()
        if let dispatchedTaskID {
            taskThreadIDByLineID[userLine.id] = dispatchedTaskID
        }

        if !preservesDraft {
            let draftKeyToClear = currentDraftKey
            draft = ""
            draftsBySession.removeValue(forKey: draftKeyToClear)
            if activeReplyQuote != nil {
                UltronMotion.perform(ChatInteractionMotion.replyFocus, reduceMotion: reduceMotion) {
                    activeReplyQuote = nil
                }
            }
            lastFailedNewChatDraft = nil
        }
        newReplyDividerBeforeLineID = nil
        if attachContextChips {
            attachLocalSchedule = false
            attachPersonalMemory = false
        }
        typing = false
        confirmedEmpty = false
        activeApprovalNotice = nil
        UltronMotion.perform(UltronMotion.chrome, reduceMotion: reduceMotion) {
            pendingMemoryCandidate = detectedMemoryCandidate
            pendingMemoryCandidateSourceSnippet = detectedMemoryCandidate != nil ? Self.compactLinePreview(raw, limit: 140) : nil
        }
        syncState = .idle
        silentRetryPending = false
        silentRetrySessionID = nil
        currentSessionDate = sendNow
        scrollBox.pinnedToBottom = true
        hasUnreadBelowBottom = false
        cachedFollowUpLineID = nil
        cachedFollowUpChips = []
        setScrollToBottomVisible(false)

        if live || isPreviewMode {
            pendingUserLineID = userLine.id
            acknowledgedUserLineID = nil
        } else {
            pendingUserLineID = nil
            acknowledgedUserLineID = nil
        }

        UltronMotion.perform(wasEmpty ? UltronMotion.departure : UltronMotion.messageIn, reduceMotion: reduceMotion) {
            lines.append(userLine)
            if currentTitle == nil {
                if let titleHint, !titleHint.isEmpty {
                    currentTitle = titleHint
                } else if let clean = Conversation.clean(raw) {
                    currentTitle = String(clean.prefix(28))
                }
            }
        }

        #if DEBUG
        if isPreviewMode {
            if let staged = stagedChannel {
                let previewID = "preview-ch-\(UUID().uuidString.prefix(6))"
                let profile = ChannelProfile(
                    id: previewID,
                    name: staged.name,
                    icon: staged.icon,
                    tint: staged.tint,
                    note: staged.note,
                    isPrimary: staged.isPrimary,
                    updatedAt: Date(),
                    defaultTone: staged.defaultTone,
                    channelRules: staged.channelRules
                )
                channels.upsert(profile)
                previewSessionID = previewID
                pendingChannel = nil
                currentTitle = profile.trimmedName
                history.insert(
                    Conversation(
                        id: previewID,
                        title: profile.trimmedName,
                        opening: Conversation.clean(s),
                        answer: "已收到（预览模式演示回复）。",
                        date: Date(),
                        count: 2
                    ),
                    at: 0
                )
            }
            if let rev = revisionContext {
                reactionStore.markSent(keys: pendingReactionKeys, composedAt: sendNow)
                Task { @MainActor in
                    defer {
                        clearRevisionIfMatching(token: rev.token)
                    }
                    try? await Task.sleep(for: .milliseconds(450))
                    let existingDoc = documentStore.document(id: rev.documentID)
                    let baseContent = existingDoc?.content ?? ""
                    let appendedLine = "\n- [ ] \(rev.instruction)"
                    let updatedContent = baseContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? "- [ ] \(rev.instruction)"
                        : baseContent + appendedLine
                    let wrapped = """
                    已按你的要求修订「\(rev.title)」。

                    <ultron_doc title="\(rev.title)" kind="\(existingDoc?.kind.rawValue ?? "checklist")">
                    \(updatedContent)
                    </ultron_doc>
                    """
                    let demoReply = Line(mine: false, text: wrapped)
                    UltronMotion.perform(UltronMotion.messageIn, reduceMotion: reduceMotion) {
                        acknowledgedUserLineID = userLine.id
                        pendingUserLineID = nil
                        lines.append(demoReply)
                    }
                    completeDocumentRevision(
                        context: rev,
                        replyLineID: demoReply.id,
                        rawReply: wrapped
                    )
                    refreshCachedFollowUpSuggestions()
                }
                return true
            }
            let demoReply = Line(mine: false, text: "已收到（预览模式演示回复）。实际使用时将经原生 HTTPS 发往你的 Hermes。")
            if let dispatchedTaskID {
                taskThreadIDByLineID[demoReply.id] = dispatchedTaskID
            }
            reactionStore.markSent(keys: pendingReactionKeys, composedAt: sendNow)
            UltronMotion.perform(UltronMotion.messageIn, reduceMotion: reduceMotion) {
                acknowledgedUserLineID = userLine.id
                pendingUserLineID = nil
                lines.append(demoReply)
            }
            refreshCachedFollowUpSuggestions()
            return true
        }
        #endif

        if !live {
            if let rev = revisionContext {
                lines.removeAll { $0.id == userLine.id }
                clearRevisionIfMatching(token: rev.token)
                showToast("请先连接 Hermes 后再请 Ultron 修订文档", icon: "wifi.slash", iconColor: .amberWarm)
                return false
            }
            if dispatchedTaskID != nil {
                lines.removeAll { $0.id == userLine.id }
                taskThreadIDByLineID.removeValue(forKey: userLine.id)
                showToast("请先连接 Hermes 后再发送回复", icon: "wifi.slash", iconColor: .amberWarm)
                return false
            }
            let remember = s.hasPrefix("记住")
            let value = String(s.dropFirst(remember ? 2 : 0)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                if remember { notes.append(Item(text: value)) }
                else { tasks.append(Item(text: value)) }
            }
            let demoReply = Line(
                mine: false,
                text: value.isEmpty
                    ? "当前是本机预览模式。连接你的 Hermes 后即可开始真实对话。"
                    : (remember ? "已暂存到本机演示记忆（退出即清空）。" : "已暂存到本机演示待办（退出即清空）。")
            )
            reactionStore.markSent(keys: pendingReactionKeys, composedAt: sendNow)
            UltronMotion.perform(UltronMotion.messageIn, reduceMotion: reduceMotion) {
                lines.append(demoReply)
            }
            refreshCachedFollowUpSuggestions()
            return true
        }

        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            isSending = true
        }
        deltas = nil
        let predecessor = cleanupHistoryTask
        activeTurnGeneration += 1
        let turnGen = activeTurnGeneration
        activeTurnTask?.cancel()
        if let dispatchedTaskID {
            activeDispatchedTaskID = dispatchedTaskID
            activeDispatchedTaskSessionID = targetSessionID ?? gateway.selected
            activeDispatchedTurnGeneration = turnGen
        } else {
            clearActiveDispatchedTask()
        }

        activeTurnTask = Task {
            var replyIndex = lines.count
            var pendingStreamText: String? = nil
            var didStartTurn = false
            var handedOffOpenRequests = false
            var didBindPendingChannel = (stagedChannel == nil)
            var didBindUnboundPrimary = !shouldBindUnboundPrimary

            @MainActor func clearAcceptedDraft() {
            if let draftClearSnapshot {
                let isCurrentDraft = currentDraftKey == draftClearKey
                let canClearCurrentDraft = isCurrentDraft
                    && draft.trimmingCharacters(in: .whitespacesAndNewlines) == draftClearSnapshot
                if canClearCurrentDraft {
                    draft = ""
                    draftsBySession.removeValue(forKey: draftClearKey)
                    activeReplyQuote = nil
                } else if !isCurrentDraft {
                    draftsBySession.removeValue(forKey: draftClearKey)
                }
                if canClearCurrentDraft || !isCurrentDraft {
                    draftUsedVoiceCapture = false
                    if isEveningUnloadMode {
                        isEveningUnloadMode = false
                    }
                }
            }
            }

            @MainActor func rollbackUnsentUserLine() {
                lines.removeAll { $0.id == userLine.id }
                taskThreadIDByLineID.removeValue(forKey: userLine.id)
                clearActiveDispatchedTask(matchingGeneration: turnGen)
                pendingUserLineID = nil
                acknowledgedUserLineID = nil
                if restoresOnFailure && draft != raw {
                    draft = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? raw : "\(draft)\n\(raw)"
                }
            }

            @MainActor func bindSessionIdentityOnceIfNeeded(replyPreview: String? = nil) {
                if activeDispatchedTurnGeneration == turnGen,
                   activeDispatchedTaskSessionID == nil,
                   let realID = gateway.selected,
                   !realID.isEmpty {
                    activeDispatchedTaskSessionID = realID
                }
                if !didBindPendingChannel {
                    if let realID = gateway.selected, !realID.isEmpty {
                        didBindPendingChannel = true
                        bindPendingChannelIfNeeded(stagedChannel, firstPrompt: s, replyPreview: replyPreview)
                    }
                }
                if !didBindUnboundPrimary {
                    if let realID = gateway.selected, !realID.isEmpty {
                        didBindUnboundPrimary = true
                        isComposingInUnboundPrimaryChannel = false
                        if let ensured = channels.ensurePrimaryChannel(binding: realID), ensured.id == realID {
                            let resolvedName = ensured.trimmedName.isEmpty ? ChannelStore.primaryChannelName : ensured.trimmedName
                            if currentTitle != resolvedName {
                                currentTitle = resolvedName
                            }
                        }
                    }
                }
            }

            @MainActor func updateRevisionStreamStatusIfNeeded(forLineID lineID: UUID, text: String) {
                guard let rev = revisionContext,
                      activeRevisionToken == rev.token,
                      revisingStatusText != "正在写入新版内容…",
                      text.utf8.contains(0x3C) else { return }
                let split = UltronMessageMemo.assistantPayload(
                    for: lineID,
                    text: text,
                    isStreaming: true
                ).split
                if split.streamingDoc != nil || !split.completedDocs.isEmpty {
                    revisingStatusText = "正在写入新版内容…"
                }
            }

            @MainActor func publishStreamText(_ text: String) {
                if lines.count == replyIndex {
                    let replyLine = Line(mine: false, text: text)
                    if let dispatchedTaskID {
                        taskThreadIDByLineID[replyLine.id] = dispatchedTaskID
                    }
                    UltronMotion.perform(UltronMotion.messageIn, reduceMotion: reduceMotion) {
                        acknowledgedUserLineID = userLine.id
                        pendingUserLineID = nil
                        clearAcceptedDraft()
                        lines.append(replyLine)
                    }
                } else if lines.indices.contains(replyIndex), lines[replyIndex].text != text {
                    UltronMotion.perform(UltronMotion.messageIn, reduceMotion: reduceMotion) {
                        lines[replyIndex].text = text
                    }
                }
            }

            /// 写完一段才刷新界面；没写完的部分留在 pendingStreamText / streamTail。
            @MainActor func receiveStreamText(_ text: String) {
                publishStreamText(ReplyBubbles.completed(text))
                pendingStreamText = text
                if lines.indices.contains(replyIndex) {
                    streamTail.pending = (lines[replyIndex].id, text)
                    updateRevisionStreamStatusIfNeeded(forLineID: lines[replyIndex].id, text: text)
                }
            }

            @MainActor func flushPendingStreamText() {
                guard let pending = pendingStreamText else { return }
                pendingStreamText = nil
                streamTail.pending = nil
                publishStreamText(pending)
                if lines.indices.contains(replyIndex) {
                    updateRevisionStreamStatusIfNeeded(forLineID: lines[replyIndex].id, text: pending)
                }
            }

            defer {
                clearActiveDispatchedTask(matchingGeneration: turnGen)
                if turnGen == activeTurnGeneration {
                    flushPendingStreamText()
                    if let rev = revisionContext {
                        clearRevisionIfMatching(token: rev.token)
                    }
                    activeTurnTask = nil
                    if !handedOffOpenRequests {
                        clearPendingServerRequests()
                    }
                    finishSendOrSync()
                } else if let rev = revisionContext {
                    clearRevisionIfMatching(token: rev.token)
                }
            }
            await awaitCleanupPredecessor(predecessor)
            guard !Task.isCancelled && turnGen == activeTurnGeneration else { return }
            var didTriggerFirstDeltaHaptic = false
            do {
                // Guarantee the gateway is attached to the displayed target session before submitting any prompt.
                if let targetSessionID {
                    if let inFlightRestoreTask {
                        await inFlightRestoreTask.value
                        if !pendingServerRequests.isEmpty || syncState == .serverRunning {
                            let hasOpenRequests = !pendingServerRequests.isEmpty
                            handedOffOpenRequests = hasOpenRequests
                            rollbackUnsentUserLine()
                            if let rev = revisionContext {
                                restoreRejectedRevision(
                                    rev,
                                    toastMessage: hasOpenRequests
                                        ? "当前频道有待处理的确认请求，已保留修订指令"
                                        : "当前频道仍在生成回复，已保留修订指令"
                                )
                            } else {
                                showToast(hasOpenRequests ? "当前频道有待处理的确认请求" : "当前频道仍在生成回复，稍后再试")
                            }
                            return
                        }
                        if case .failed = syncState,
                           gateway.selected != targetSessionID || pendingRestoreSessionID != nil {
                            rollbackUnsentUserLine()
                            if let rev = revisionContext {
                                restoreRejectedRevision(rev, toastMessage: "频道同步失败，已保留修订指令")
                            }
                            return
                        }
                    }

                    if gateway.selected != targetSessionID || pendingRestoreSessionID != nil {
                        poll?.cancel()
                        let resumed = try await gateway.resume(targetSessionID)
                        guard resumed.stored == targetSessionID, gateway.selected == targetSessionID else {
                            throw GateError.invalid
                        }
                        pendingRestoreSessionID = nil
                        switchingToSessionID = nil
                        silentRetryPending = false
                        silentRetrySessionID = nil
                        snapshotCache.saveLines(resumed.lines, for: resumed.stored)

                        let existingWithoutPending = lines.filter { $0.id != userLine.id }
                        if !resumed.openRequests.isEmpty || resumed.running {
                            let merged = mergeSyncedLines(existing: existingWithoutPending, incoming: resumed.lines)
                            lines = merged
                            confirmedEmpty = false
                            taskThreadIDByLineID.removeValue(forKey: userLine.id)
                            clearActiveDispatchedTask(matchingGeneration: turnGen)
                            pendingUserLineID = nil
                            acknowledgedUserLineID = nil
                            if restoresOnFailure && draft != raw {
                                draft = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? raw : "\(draft)\n\(raw)"
                            }
                            needsSync = true
                            syncState = resumed.running ? .serverRunning : .idle
                            if let rev = revisionContext {
                                restoreRejectedRevision(
                                    rev,
                                    toastMessage: resumed.openRequests.isEmpty
                                        ? "当前频道仍在生成回复，已保留修订指令"
                                        : "当前频道有待处理的确认请求，已保留修订指令"
                                )
                            } else if !resumed.openRequests.isEmpty {
                                showToast("当前频道有待处理的确认请求")
                            } else {
                                showToast("当前频道仍在生成回复，稍后再试")
                            }
                            if !resumed.openRequests.isEmpty {
                                handedOffOpenRequests = true
                                attachResumedOpenRequestsIfNeeded(snapshot: resumed)
                            } else {
                                scheduleSync(1)
                            }
                            return
                        } else {
                            var merged = mergeSyncedLines(existing: existingWithoutPending, incoming: resumed.lines)
                            merged.append(userLine)
                            lines = merged
                            confirmedEmpty = false
                            scheduleDocumentIngestion(
                                for: merged,
                                sessionID: resumed.stored,
                                channelName: activeChannelDisplayName
                            )
                        }
                    }

                    guard gateway.selected == targetSessionID, pendingRestoreSessionID == nil else {
                        throw GateError.invalid
                    }
                } else if gateway.selected != nil {
                    try gateway.newChat()
                }

                replyIndex = lines.count
                didStartTurn = true

                try await gateway.turn(
                    s,
                    update: { text in
                        guard turnGen == activeTurnGeneration else { return }
                        if !didBindPendingChannel || !didBindUnboundPrimary {
                            bindSessionIdentityOnceIfNeeded(replyPreview: text)
                        }
                        if !didTriggerFirstDeltaHaptic && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            didTriggerFirstDeltaHaptic = true
                            Haptics.selection()
                        }
                        receiveStreamText(text)
                    },
                    onAccepted: {
                        guard turnGen == activeTurnGeneration else { return }
                        UltronMotion.perform(UltronMotion.messageIn, reduceMotion: reduceMotion) {
                            acknowledgedUserLineID = userLine.id
                        }
                    },
                    onActivity: { step in
                        guard turnGen == activeTurnGeneration else { return }
                        if !didBindPendingChannel || !didBindUnboundPrimary {
                            bindSessionIdentityOnceIfNeeded()
                        }
                        if lines.count == replyIndex {
                            let replyLine = Line(mine: false, text: "", steps: [step])
                            if let dispatchedTaskID {
                                taskThreadIDByLineID[replyLine.id] = dispatchedTaskID
                            }
                            UltronMotion.perform(UltronMotion.messageIn, reduceMotion: reduceMotion) {
                                acknowledgedUserLineID = userLine.id
                                pendingUserLineID = nil
                                clearAcceptedDraft()
                                lines.append(replyLine)
                            }
                        } else if lines.indices.contains(replyIndex) {
                            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                if let existingIdx = lines[replyIndex].steps.firstIndex(where: { $0.id == step.id }) {
                                    lines[replyIndex].steps[existingIdx] = step
                                } else {
                                    lines[replyIndex].steps.append(step)
                                }
                            }
                        }
                    },
                    onApproval: { notice in
                        guard turnGen == activeTurnGeneration else { return }
                        let sessionID = targetSessionID ?? gateway.selected ?? activeSessionID
                        let channelLabel = activeChannelDisplayName
                        taskStore.addTask(
                            title: notice.title,
                            note: notice.detail ?? (notice.kind == .clarify ? "等待补充说明后继续处理" : "等待在 Hermes 桌面端确认批准"),
                            status: .awaitingReview,
                            channelID: sessionID,
                            channelName: channelLabel,
                            sourceLinePreview: notice.detail
                        )
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            activeApprovalNotice = notice
                        }
                    },
                    onServerRequest: { req in
                        guard turnGen == activeTurnGeneration else { return }
                        if !didBindPendingChannel || !didBindUnboundPrimary {
                            bindSessionIdentityOnceIfNeeded()
                        }
                        handleIncomingServerRequest(req)
                    },
                    onServerRequestCancel: { cancel in
                        guard turnGen == activeTurnGeneration else { return }
                        handleServerRequestCancelled(cancel)
                    }
                )
                guard turnGen == activeTurnGeneration else { return }
                // 回合成功才算送达；中途失败时回应留待下次发送
                reactionStore.markSent(keys: pendingReactionKeys, composedAt: sendNow)
                clearAcceptedDraft()
                flushPendingStreamText()
                if lines.indices.contains(replyIndex), !lines[replyIndex].steps.isEmpty {
                    for idx in lines[replyIndex].steps.indices where lines[replyIndex].steps[idx].state == .running {
                        lines[replyIndex].steps[idx].state = .done
                    }
                }
                let replyLine: Line? = lines.indices.contains(replyIndex)
                    ? lines[replyIndex]
                    : lines.last(where: { !$0.mine })
                let finalReplyText = replyLine?.text ?? ""
                let finalDisplayText = AssistantActions.extract(finalReplyText).display
                let finalSplit = DocumentStreamSplitter.split(finalDisplayText, isStreaming: false)
                let cleanReplyPreview = finalSplit.prose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? (finalSplit.completedDocs.first.map { "📄 \($0.title)" } ?? finalDisplayText)
                    : finalSplit.prose
                bindSessionIdentityOnceIfNeeded(replyPreview: cleanReplyPreview)
                let verifiedSessionID: String? = {
                    if let targetSessionID {
                        return (gateway.selected == targetSessionID) ? targetSessionID : nil
                    }
                    return gateway.selected
                }()
                if let rev = revisionContext {
                    completeDocumentRevision(
                        context: rev,
                        replyLineID: replyLine?.id,
                        rawReply: finalReplyText
                    )
                } else if let replyLine {
                    ingestCompletedDocuments(
                        from: replyLine,
                        sessionID: verifiedSessionID ?? activeSessionID,
                        channelName: activeChannelDisplayName
                    )
                }
                if let realID = verifiedSessionID, !realID.isEmpty {
                    let now = Date()
                    if let idx = history.firstIndex(where: { $0.id == realID }) {
                        let old = history[idx]
                        history[idx] = Conversation(
                            id: realID,
                            title: old.title,
                            opening: old.opening ?? Conversation.clean(s),
                            answer: Conversation.clean(cleanReplyPreview) ?? old.answer,
                            date: now,
                            count: max(old.count, lines.count)
                        )
                    } else {
                        history.insert(
                            Conversation(
                                id: realID,
                                title: currentTitle ?? ChannelStore.primaryChannelName,
                                opening: Conversation.clean(s),
                                answer: Conversation.clean(cleanReplyPreview),
                                date: now,
                                count: lines.count
                            ),
                            at: 0
                        )
                    }
                    lastSeenSessionUpdatedAt[realID] = now
                    lastSeenSessionCount[realID] = lines.count
                    snapshotCache.saveLines(lines, for: realID)
                    if !history.isEmpty {
                        snapshotCache.saveConversations(history)
                    }
                }
                if acknowledgedUserLineID == nil {
                    acknowledgedUserLineID = userLine.id
                }
                pendingUserLineID = nil
                deltas = gateway.deltaCount
                needsSync = false
                silentRetryPending = false
                silentRetrySessionID = nil
                syncState = .idle
                refreshCachedFollowUpSuggestions(allowWhileSending: true)
                Haptics.soft()

                let speakableText = finalSplit.prose.trimmingCharacters(in: .whitespacesAndNewlines)
                if shouldSpeakReply && speakReplies && phase == .active && !speakableText.isEmpty {
                    replySpeaker.speak(speakableText)
                }

                if !queuedPrompts.isEmpty && phase == .active {
                    queueDrainTask?.cancel()
                    queueDrainTask = Task {
                        try? await Task.sleep(for: .milliseconds(250))
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            drainNextQueuedPromptIfReady()
                        }
                    }
                }
            } catch is CancellationError {
                return
            } catch GateError.denied {
                guard turnGen == activeTurnGeneration else { return }
                if !didStartTurn {
                    rollbackUnsentUserLine()
                    if let targetSessionID { pendingRestoreSessionID = targetSessionID }
                } else {
                    bindSessionIdentityOnceIfNeeded()
                    pendingUserLineID = nil
                    if restoresOnFailure && gateway.selected == nil { lastFailedNewChatDraft = raw }
                }
                syncState = .failed(.authExpired)
                if let rev = revisionContext {
                    restoreRejectedRevision(rev, toastMessage: "登录已过期，已保留修订指令")
                }
            } catch GateError.mtlsNotConfigured {
                guard turnGen == activeTurnGeneration else { return }
                if !didStartTurn {
                    rollbackUnsentUserLine()
                    if let targetSessionID { pendingRestoreSessionID = targetSessionID }
                } else {
                    bindSessionIdentityOnceIfNeeded()
                    pendingUserLineID = nil
                    if restoresOnFailure && gateway.selected == nil { lastFailedNewChatDraft = raw }
                }
                syncState = .failed(.mtlsNotConfigured)
                if let rev = revisionContext {
                    restoreRejectedRevision(rev, toastMessage: "连接配置未就绪，已保留修订指令")
                }
            } catch GateError.invalid {
                guard turnGen == activeTurnGeneration else { return }
                if !didStartTurn {
                    rollbackUnsentUserLine()
                    if let targetSessionID { pendingRestoreSessionID = targetSessionID }
                    needsSync = targetSessionID != nil
                } else {
                    bindSessionIdentityOnceIfNeeded()
                    pendingUserLineID = nil
                    needsSync = gateway.selected != nil
                    if restoresOnFailure && gateway.selected == nil { lastFailedNewChatDraft = raw }
                }
                syncState = .failed(.invalidResponse)
                if let rev = revisionContext {
                    restoreRejectedRevision(rev, toastMessage: "服务返回异常，已保留修订指令")
                }
            } catch GateError.cancelled {
                guard turnGen == activeTurnGeneration else { return }
                if !didStartTurn {
                    rollbackUnsentUserLine()
                    if let targetSessionID { pendingRestoreSessionID = targetSessionID }
                } else {
                    bindSessionIdentityOnceIfNeeded()
                    pendingUserLineID = nil
                }
                if activeApprovalNotice == nil {
                    activeApprovalNotice = ApprovalNotice(
                        kind: .approval,
                        title: "需要确认操作",
                        detail: nil
                    )
                }
                syncState = .failed(.approvalUnsupported)
                if let rev = revisionContext {
                    restoreRejectedRevision(rev, toastMessage: "修订未能自动完成，已保留指令")
                }
            } catch {
                guard !Task.isCancelled && turnGen == activeTurnGeneration else { return }
                if !didStartTurn {
                    rollbackUnsentUserLine()
                    if let targetSessionID {
                        pendingRestoreSessionID = targetSessionID
                        needsSync = true
                    }
                    syncState = .failed(.network("暂时无法切换到该频道，消息未发出"))
                } else {
                    bindSessionIdentityOnceIfNeeded()
                    pendingUserLineID = nil
                    needsSync = gateway.selected != nil
                    if restoresOnFailure && gateway.selected == nil {
                        lastFailedNewChatDraft = raw
                    }
                    syncState = .failed(.network("请求中断"))
                    if needsSync && !pendingSync {
                        scheduleSync(1)
                    }
                }
                if let rev = revisionContext {
                    restoreRejectedRevision(rev, toastMessage: "修订请求中断，已保留指令")
                }
            }
        }
        return true
    }

    private func restore(_ choice: String? = nil, attempt: Int = 0) {
        guard !isPreviewMode else { return }
        guard live, let id = choice ?? pendingRestoreSessionID ?? gateway.selected else { return }
        guard !isSending && !probing && !(historyLoading && !historyIsSilent) && !trashLoading && !routineStore.isPending else {
            pendingSync = true
            if let choice { pendingChoice = choice }
            return
        }
        pendingChoice = nil

        cancelSilentHistoryPrewarm()

        poll?.cancel()
        syncTask?.cancel()
        syncGeneration += 1
        let gen = syncGeneration

        isComposingInUnboundPrimaryChannel = false
        let hotCachedLines = snapshotCache.isHot(id) ? snapshotCache.loadLines(for: id) : nil
        let previousActiveID = activeSessionID
        let previousDraftKey = currentDraftKey
        let switching = (choice != nil && choice != previousActiveID)
        if switching {
            saveCurrentDraft(for: previousDraftKey)
        }
        pendingRestoreSessionID = id
        syncTaskSessionID = id
        if switching {
            clearActiveDispatchedTask()
            clearActiveRevision()
            revisionDocIDByLineID.removeAll()
            taskThreadIDByLineID.removeAll()
            replySpeaker.stop()
            queueDrainTask?.cancel()
            queuedPrompts.removeAll()
            activeReplyQuote = nil
            lastFailedNewChatDraft = nil
            silentRetryPending = false
            silentRetrySessionID = nil
            channels.clearUnread(id)
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                pendingChannel = nil
                switchingToSessionID = id
                if let hotCachedLines, !hotCachedLines.isEmpty {
                    lines = hotCachedLines
                } else {
                    lines = []
                }
                confirmedEmpty = false
                restoreDraft(for: "session:\(id)")
                if let profile = channels.profile(for: id), !profile.trimmedName.isEmpty {
                    currentTitle = profile.trimmedName
                    currentSessionDate = history.first(where: { $0.id == id })?.date
                } else if let matched = history.first(where: { $0.id == id }) {
                    currentTitle = channels.displayName(for: matched)
                    currentSessionDate = matched.date
                } else {
                    currentSessionDate = nil
                }
                deltas = nil
                pendingUserLineID = nil
                acknowledgedUserLineID = nil
                activeApprovalNotice = nil
                pendingServerRequests.removeAll()
                isSubmittingServerRequestID = nil
                pendingMemoryCandidate = nil
                isEveningUnloadMode = false
                expandedLineageLineIDs.removeAll()
                expandedContextLineIDs.removeAll()
                cachedFollowUpLineID = nil
                cachedFollowUpChips = []
                if pendingNewReplyDividerForSessionID == id {
                    newReplyDividerBeforeLineID = lines.last(where: { !$0.mine })?.id
                } else {
                    newReplyDividerBeforeLineID = nil
                }
            }
            refreshCachedFollowUpSuggestions()
            resetScrollIndicators()
        } else if lines.isEmpty, let hotCachedLines, !hotCachedLines.isEmpty {
            lines = hotCachedLines
            confirmedEmpty = false
            if let profile = channels.profile(for: id), !profile.trimmedName.isEmpty {
                currentTitle = profile.trimmedName
            } else if let matched = history.first(where: { $0.id == id }) {
                currentTitle = channels.displayName(for: matched)
                currentSessionDate = matched.date
            }
            refreshCachedFollowUpSuggestions()
        }

        // Silent sync whenever messages are already displayed (in-memory or 0ms cache); only cold uncached sessions show skeleton
        var isSilentSync = !lines.isEmpty
        needsSync = true
        syncState = .syncing(silent: isSilentSync)
        let predecessor = cleanupHistoryTask

        syncTask = Task {
            defer {
                if gen == syncGeneration {
                    if syncTaskSessionID == id {
                        syncTask = nil
                        syncTaskSessionID = nil
                    }
                    switchingToSessionID = nil
                    finishSyncAfterRestore()
                }
            }
            guard !Task.isCancelled && gen == syncGeneration else { return }
            await awaitCleanupPredecessor(predecessor)
            guard !Task.isCancelled && gen == syncGeneration else { return }
            if lines.isEmpty {
                let asyncCached = await snapshotCache.loadLinesAsync(for: id)
                guard !Task.isCancelled && gen == syncGeneration else { return }
                if let asyncCached, !asyncCached.isEmpty {
                    lines = asyncCached
                    confirmedEmpty = false
                    if pendingNewReplyDividerForSessionID == id {
                        newReplyDividerBeforeLineID = asyncCached.last(where: { !$0.mine })?.id
                    }
                    refreshCachedFollowUpSuggestions()
                    isSilentSync = true
                    syncState = .syncing(silent: true)
                }
            }
            guard !Task.isCancelled && gen == syncGeneration else { return }
            do {
                let snapshot = try await gateway.resume(id)
                guard !Task.isCancelled && gen == syncGeneration else { return }
                guard snapshot.stored == id && gateway.selected == id else {
                    throw GateError.invalid
                }
                pendingRestoreSessionID = nil
                switchingToSessionID = nil
                silentRetryPending = false
                silentRetrySessionID = nil
                snapshotCache.saveLines(snapshot.lines, for: snapshot.stored)
                let pendingLine: Line? = isSending
                    ? pendingUserLineID.flatMap { pid in lines.first(where: { $0.id == pid }) }
                    : nil
                if !isSending {
                    pendingUserLineID = nil
                    acknowledgedUserLineID = nil
                    activeApprovalNotice = nil
                    if snapshot.openRequests.isEmpty {
                        pendingServerRequests.removeAll()
                        isSubmittingServerRequestID = nil
                    }
                }
                let baseLines = pendingLine == nil ? lines : lines.filter { $0.id != pendingLine?.id }
                var merged = mergeSyncedLines(existing: baseLines, incoming: snapshot.lines)
                if let pendingLine, !snapshot.running {
                    merged.append(pendingLine)
                }
                if merged != lines {
                    UltronMotion.perform(UltronMotion.crossfade, reduceMotion: reduceMotion) {
                        lines = merged
                        confirmedEmpty = merged.isEmpty && !snapshot.running
                    }
                } else {
                    confirmedEmpty = merged.isEmpty && !snapshot.running
                }
                if pendingNewReplyDividerForSessionID == snapshot.stored {
                    newReplyDividerBeforeLineID = merged.last(where: { !$0.mine })?.id
                    pendingNewReplyDividerForSessionID = nil
                }
                if let profile = channels.profile(for: snapshot.stored), !profile.trimmedName.isEmpty {
                    currentTitle = profile.trimmedName
                } else if currentTitle == nil {
                    if let matched = history.first(where: { $0.id == snapshot.stored }) {
                        currentTitle = channels.displayName(for: matched)
                    } else if let firstUser = snapshot.lines.first(where: { $0.mine })?.text,
                              let clean = Conversation.clean(firstUser) {
                        currentTitle = String(clean.prefix(28))
                    }
                }
                if let matched = history.first(where: { $0.id == snapshot.stored }) {
                    currentSessionDate = matched.date
                    if let d = matched.date {
                        lastSeenSessionUpdatedAt[snapshot.stored] = d
                    }
                }
                lastSeenSessionCount[snapshot.stored] = merged.count
                needsSync = snapshot.running || !snapshot.openRequests.isEmpty
                if !snapshot.openRequests.isEmpty {
                    syncState = snapshot.running ? .serverRunning : .idle
                    attachResumedOpenRequestsIfNeeded(snapshot: snapshot)
                } else if snapshot.running {
                    syncState = .serverRunning
                    if attempt < 6 { scheduleSync(attempt + 1) }
                } else {
                    syncState = .idle
                }
                refreshCachedFollowUpSuggestions()
                scheduleDocumentIngestion(
                    for: merged,
                    sessionID: snapshot.stored,
                    channelName: currentTitle
                )
            } catch is CancellationError {
                return
            } catch GateError.denied {
                guard gen == syncGeneration else { return }
                silentRetryPending = false
                syncState = .failed(.authExpired)
            } catch GateError.mtlsNotConfigured {
                guard gen == syncGeneration else { return }
                silentRetryPending = false
                syncState = .failed(.mtlsNotConfigured)
            } catch GateError.invalid {
                guard !Task.isCancelled && gen == syncGeneration else { return }
                silentRetryPending = false
                if isSilentSync {
                    syncState = .idle
                } else {
                    syncState = .failed(.invalidResponse)
                }
            } catch {
                guard !Task.isCancelled && gen == syncGeneration else { return }
                if isSilentSync {
                    // Zero-noise background recovery: never flash red/yellow warnings over cached messages.
                    // Keep `pendingRestoreSessionID = id` so sending still confirms attachment to `id`.
                    syncState = .idle
                    silentRetryPending = true
                    silentRetrySessionID = id
                    if attempt < 3 {
                        scheduleSilentRestoreBackoff(sessionID: id, attempt: attempt)
                    }
                } else {
                    silentRetryPending = false
                    silentRetrySessionID = nil
                    syncState = .failed(.network("暂时无法连接 Hermes"))
                    if choice == nil && attempt < 2 {
                        scheduleSync(attempt + 1)
                    }
                    if choice != nil && gateway.selected == nil {
                        needsSync = false
                    }
                }
            }
        }
    }

    private func scheduleSilentRestoreBackoff(sessionID: String, attempt: Int) {
        let delays = [2, 5, 12]
        let delaySeconds = delays[min(attempt, delays.count - 1)]
        poll?.cancel()
        poll = Task {
            do { try await Task.sleep(for: .seconds(delaySeconds)) } catch { return }
            guard !Task.isCancelled else { return }
            if phase == .active && !isSending && !showHistory && !settings && silentRetryPending {
                restore(sessionID, attempt: attempt + 1)
            }
        }
    }

    private func scheduleSync(_ attempt: Int) {
        poll?.cancel()
        poll = Task {
            do { try await Task.sleep(for: .seconds(min(attempt * 2, 10))) } catch { return }
            if phase == .active && !isSending && pendingServerRequests.isEmpty && !showHistory && !settings {
                restore(attempt: attempt)
            }
        }
    }

    private func finishSendOrSync() {
        clearActiveDispatchedTask()
        UltronMotion.perform(UltronMotion.crossfade, reduceMotion: reduceMotion) {
            isSending = false
        }
        if cachedFollowUpLineID != lines.last?.id || cachedFollowUpChips.isEmpty {
            refreshCachedFollowUpSuggestions()
        }
        if phase == .background && live {
            gateway.close()
            needsSync = activeSessionID != nil
        }
        if pendingSync && phase == .active && !syncState.isSyncing {
            pendingSync = false
            let next = pendingChoice
            pendingChoice = nil
            restore(next)
        } else if pendingTrashReload && phase == .active && !gatewayBusy {
            pendingTrashReload = false
            loadTrash()
        } else if !isPreviewMode && live && phase == .active && !needsSync && queuedPrompts.isEmpty && pendingServerRequests.isEmpty && !gatewayBusy {
            refreshRoutines()
        }
    }

    private func finishSyncAfterRestore() {
        if phase == .background && live && !isSending {
            gateway.close()
            needsSync = activeSessionID != nil
        }
        if !isSending && pendingSync && phase == .active && !syncState.isSyncing {
            pendingSync = false
            let next = pendingChoice
            pendingChoice = nil
            restore(next)
        } else if pendingTrashReload && phase == .active && !gatewayBusy {
            pendingTrashReload = false
            loadTrash()
        } else if pendingDeepLink != nil && phase == .active && !gatewayBusy {
            processPendingDeepLink()
        } else if !isPreviewMode && live && phase == .active && selectedTab == .today && !gatewayBusy {
            refreshRoutines()
        }
    }

    // MARK: - Scheduled Routines & Inbox Operations (Single-Socket Serialized)

    private func refreshRoutines() {
        guard !isPreviewMode,
              live,
              !gatewayBusy,
              pendingServerRequests.isEmpty,
              cleanupHistoryTask == nil else {
            return
        }
        routineTask?.cancel()
        routineTask = Task {
            defer {
                routineTask = nil
                finishRoutineOperation()
            }
            guard !Task.isCancelled, !gatewayBusy, pendingServerRequests.isEmpty else { return }
            await routineStore.refresh(using: gateway)
            if !Task.isCancelled {
                pendingDeepLinkNeedsRoutineRefresh = false
            }
        }
    }

    private func finishRoutineOperation() {
        if pendingSync && phase == .active && !gatewayBusy {
            pendingSync = false
            let next = pendingChoice
            pendingChoice = nil
            restore(next)
        } else if pendingTrashReload && phase == .active && !gatewayBusy {
            pendingTrashReload = false
            loadTrash()
        } else if pendingDeepLink != nil {
            processPendingDeepLink()
        }
    }

    private func createRoutineFromTasks(
        prompt: String,
        date: Date,
        repeatKind: RoutineRepeatKind
    ) async -> String? {
        #if DEBUG
        if isPreviewMode {
            let error = await routineStore.addRoutine(
                prompt: prompt,
                date: date,
                repeatKind: repeatKind,
                using: gateway
            )
            if error == nil {
                showToast("已新建定时任务")
            }
            return error
        }
        #endif
        guard live else {
            return "请先连接 Hermes 后再新建定时任务"
        }
        guard !gatewayBusy, pendingServerRequests.isEmpty, cleanupHistoryTask == nil else {
            return RoutineError.busy.localizedDescription
        }
        defer { finishRoutineOperation() }
        let error = await routineStore.addRoutine(
            prompt: prompt,
            date: date,
            repeatKind: repeatKind,
            using: gateway
        )
        if error == nil {
            showToast("已新建定时任务")
        }
        return error
    }

    private func toggleRoutinePauseFromTasks(_ job: RoutineJob) {
        #if DEBUG
        if isPreviewMode {
            Task {
                _ = await routineStore.togglePause(job, using: gateway)
                showToast(job.isPaused ? "已继续定时任务" : "已暂停定时任务")
            }
            return
        }
        #endif
        guard live else {
            showToast("请先连接 Hermes", icon: "wifi.slash", iconColor: .amberWarm)
            return
        }
        guard !gatewayBusy, pendingServerRequests.isEmpty, cleanupHistoryTask == nil else {
            showToast(RoutineError.busy.localizedDescription, icon: "clock", iconColor: .amberWarm)
            return
        }
        Task {
            defer { finishRoutineOperation() }
            if let error = await routineStore.togglePause(job, using: gateway) {
                showToast(error, icon: "exclamationmark.circle", iconColor: .amberWarm, duration: 3.0)
            } else {
                showToast(job.isPaused ? "已继续定时任务" : "已暂停定时任务")
            }
        }
    }

    private func deleteRoutineFromTasks(_ job: RoutineJob) {
        #if DEBUG
        if isPreviewMode {
            Task {
                _ = await routineStore.remove(job, using: gateway)
                showToast("已删除定时任务")
            }
            return
        }
        #endif
        guard live else {
            showToast("请先连接 Hermes", icon: "wifi.slash", iconColor: .amberWarm)
            return
        }
        guard !gatewayBusy, pendingServerRequests.isEmpty, cleanupHistoryTask == nil else {
            showToast(RoutineError.busy.localizedDescription, icon: "clock", iconColor: .amberWarm)
            return
        }
        Task {
            defer { finishRoutineOperation() }
            if let error = await routineStore.remove(job, using: gateway) {
                showToast(error, icon: "exclamationmark.circle", iconColor: .amberWarm, duration: 3.0)
            } else {
                showToast("已删除定时任务")
            }
        }
    }

    private func openRoutineInboxItemFromTasks(_ item: RoutineInboxItem) {
        #if DEBUG
        if isPreviewMode {
            routineStore.markInboxReadLocally(item.sessionID)
            jumpToSessionFromTasks(item.sessionID)
            return
        }
        #endif
        guard live else {
            jumpToSessionFromTasks(item.sessionID)
            return
        }
        guard !gatewayBusy, pendingServerRequests.isEmpty, cleanupHistoryTask == nil else {
            showToast(RoutineError.busy.localizedDescription, icon: "clock", iconColor: .amberWarm)
            return
        }
        Task {
            await routineStore.markInboxRead(sessionID: item.sessionID, using: gateway)
            finishRoutineOperation()
            jumpToSessionFromTasks(item.sessionID)
        }
    }

    private func receiveDeepLink(_ link: UltronDeepLink) {
        guard hasAppeared else { return }
        switch link {
        case .inbox:
            // Cold launch and background wake both need a fresh inbox fetch so the new Bark item is visible.
            pendingDeepLinkNeedsRoutineRefresh = !isPreviewMode && live
            processPendingDeepLink()
        }
    }

    private func processPendingDeepLink() {
        guard hasAppeared, let link = pendingDeepLink else { return }
        guard isPreviewMode || phase == .active else { return }

        switch link {
        case .inbox:
            if !isPreviewMode && live {
                if pendingDeepLinkNeedsRoutineRefresh {
                    if routineTask != nil || routineStore.isLoading {
                        return
                    }
                    guard !gatewayBusy, pendingServerRequests.isEmpty, cleanupHistoryTask == nil else {
                        return
                    }
                    refreshRoutines()
                    return
                }
                guard !gatewayBusy, pendingServerRequests.isEmpty, cleanupHistoryTask == nil else {
                    return
                }
            }

            pendingDeepLink = nil
            pendingDeepLinkNeedsRoutineRefresh = false
            executeInboxDeepLink()
        }
    }

    private func executeInboxDeepLink() {
        closeDrawer()
        isShowingChannelHome = false
        settings = false
        capabilitiesSheet = nil
        contextPreviewTarget = nil
        channelEditorTarget = nil
        channelInstructionsTarget = nil
        channelCustomizeTarget = nil
        presentedDocument = nil
        presentedWorkspace = nil
        presentedTaskThread = nil
        presentedTaskThreadDocument = nil
        pendingSheetHandoff = nil
        selectableTextItem = nil
        inAppBrowserItem = nil
        longPressTarget = nil

        if let latestUnread = routineStore.unreadInboxItems.first {
            openRoutineInboxItemFromTasks(latestUnread)
        } else if selectedTab != .chat {
            selectTab(.chat)
        }
    }

    // MARK: - History & Archive Operations

    private func loadHistory(silent: Bool) {
        guard !isPreviewMode else { return }
        if !silent && historyLoading && historyIsSilent {
            // Promote an in-flight silent prewarm to foreground refresh instead of duplicating work.
            historyIsSilent = false
            historyError = ""
            return
        }
        let routineRefresh = routineTask
        guard !gatewayBusy || (routineRefresh != nil && !isSending && !syncState.isSyncing
            && !historyLoading && !trashLoading && !authBusy && !probing) else { return }

        historyTaskGeneration += 1
        let gen = historyTaskGeneration
        historyLoading = true
        historyIsSilent = silent
        if !silent { historyError = "" }
        // Capture predecessor BEFORE creating the new task to prevent cancelled-before-start self-await deadlock.
        let predecessor = cleanupHistoryTask

        historyTask = Task {
            defer {
                if gen == historyTaskGeneration {
                    historyLoading = false
                    historyIsSilent = false
                    historyTask = nil
                    if pendingSync && phase == .active && !gatewayBusy {
                        pendingSync = false
                        let next = pendingChoice
                        pendingChoice = nil
                        restore(next)
                    } else if pendingTrashReload && phase == .active && !gatewayBusy {
                        pendingTrashReload = false
                        loadTrash()
                    }
                }
            }
            guard !Task.isCancelled && gen == historyTaskGeneration else { return }
            await awaitCleanupPredecessor(predecessor)
            await routineRefresh?.value
            guard !Task.isCancelled && gen == historyTaskGeneration else { return }
            do {
                let rows = try await gateway.list(archived: false)
                guard !Task.isCancelled && gen == historyTaskGeneration else { return }
                let hadBaseline = !lastSeenSessionUpdatedAt.isEmpty
                for row in rows {
                    if hadBaseline,
                       row.id != activeSessionID,
                       channels.profile(for: row.id) != nil,
                       let rowDate = row.date,
                       let prevDate = lastSeenSessionUpdatedAt[row.id],
                       rowDate > prevDate,
                       row.count > (lastSeenSessionCount[row.id] ?? row.count) {
                        channels.markUnread(row.id)
                    }
                    if let rowDate = row.date {
                        lastSeenSessionUpdatedAt[row.id] = rowDate
                    }
                    if row.count >= 0 {
                        lastSeenSessionCount[row.id] = row.count
                    }
                }
                history = rows
                historyError = ""
                snapshotCache.saveConversations(rows)
                snapshotCache.prefetchLines(for: rows.prefix(6).map(\.id))
                if let sid = activeSessionID,
                   let match = rows.first(where: { $0.id == sid }) {
                    currentTitle = channels.displayName(for: match)
                    currentSessionDate = match.date
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled && gen == historyTaskGeneration else { return }
                if !historyIsSilent {
                    historyError = "暂时无法读取对话，请检查连接设置或重新登录。"
                }
            }
        }
    }

    private func loadTrash() {
        guard !isPreviewMode else { return }
        guard !trashLoading else { return }
        if gatewayBusy {
            // Queue instead of silently dropping when colliding with history prewarm or pull-to-refresh.
            pendingTrashReload = true
            return
        }
        pendingTrashReload = false
        trashLoading = true
        trashError = ""

        Task {
            defer {
                trashLoading = false
                if pendingSync && phase == .active && !gatewayBusy {
                    pendingSync = false
                    let next = pendingChoice
                    pendingChoice = nil
                    restore(next)
                } else if pendingTrashReload && phase == .active && !gatewayBusy {
                    pendingTrashReload = false
                    loadTrash()
                }
            }
            do {
                let archivedRows = try await gateway.list(archived: true)
                trashHistory = archivedRows
                hasLoadedTrash = true
                if let primary = channels.primaryProfile(),
                   archivedRows.contains(where: { $0.id == primary.id }) {
                    channels.markArchived(primary.id)
                }
            } catch {
                trashError = "暂时无法读取已归档频道，请稍后再试。"
            }
        }
    }

    private func resetAfterRemovingCurrentConversation() {
        isShowingChannelHome = false
        poll?.cancel()
        syncTask?.cancel()
        syncTask = nil
        syncTaskSessionID = nil
        syncGeneration += 1
        queueDrainTask?.cancel()
        replySpeaker.stop()
        pendingRestoreSessionID = nil
        switchingToSessionID = nil
        clearActiveDispatchedTask()
        clearActiveRevision()
        revisionDocIDByLineID.removeAll()
        taskThreadIDByLineID.removeAll()
        if live && gateway.selected != nil {
            try? gateway.newChat()
        }
        pendingChannel = nil
        isComposingInUnboundPrimaryChannel = (channels.primaryProfile() == nil)
        pendingSync = false
        needsSync = false
        silentRetryPending = false
        silentRetrySessionID = nil
        lines = []
        currentTitle = ChannelStore.primaryChannelName
        currentSessionDate = nil
        confirmedEmpty = false
        syncState = .idle
        deltas = nil
        pendingUserLineID = nil
        acknowledgedUserLineID = nil
        activeApprovalNotice = nil
        pendingServerRequests.removeAll()
        isSubmittingServerRequestID = nil
        activeReplyQuote = nil
        longPressTarget = nil
        queuedPrompts.removeAll()
        expandedLineageLineIDs.removeAll()
        expandedContextLineIDs.removeAll()
        newReplyDividerBeforeLineID = nil
        cachedFollowUpLineID = nil
        cachedFollowUpChips = []
        restoreDraft(for: "home:new")
        resetScrollIndicators()
    }

    /// Archives first (which closes the live session and is recoverable), then deletes for good.
    private func deleteConversation(_ item: Conversation) {
        let name = channels.displayName(for: item)
        #if DEBUG
        if isPreviewMode {
            history.removeAll { $0.id == item.id }
            trashHistory.removeAll { $0.id == item.id }
            channels.detachSession(item.id)
            showToast("已删除 #\(name)", icon: "trash", iconColor: palette.secondaryInk, showsDismissButton: true, placement: .bottom)
            return
        }
        #endif

        cancelSilentHistoryPrewarm()
        guard !gatewayBusy else {
            showToast(
                "当前有请求正在进行，请稍后再试",
                icon: "clock",
                iconColor: .amberWarm,
                duration: 3.0,
                showsDismissButton: true,
                placement: .bottom
            )
            return
        }
        let isCurrent = activeSessionID == item.id
        historyLoading = true

        Task {
            defer {
                historyLoading = false
                finishSyncAfterRestore()
            }
            var archivedOnly = false
            do {
                try await gateway.setArchived(item.id, true)
                archivedOnly = true
                draftsBySession.removeValue(forKey: "session:\(item.id)")
                channels.markArchived(item.id)
                if isCurrent { resetAfterRemovingCurrentConversation() }
                snapshotCache.removeLines(for: item.id)
                history.removeAll { $0.id == item.id }
                snapshotCache.saveConversations(history)
                try await gateway.deleteSession(item.id)
                channels.detachSession(item.id)
                trashHistory.removeAll { $0.id == item.id }
                showToast(
                    "已删除 #\(name)",
                    icon: "trash",
                    iconColor: palette.secondaryInk,
                    duration: 2.4,
                    showsDismissButton: true,
                    placement: .bottom
                )
            } catch {
                if archivedOnly && !trashHistory.contains(where: { $0.id == item.id }) {
                    trashHistory.insert(item, at: 0)
                }
                showToast(
                    archivedOnly ? "没删掉，已放进「已归档」" : "删除失败，请稍后再试",
                    icon: "exclamationmark.triangle",
                    iconColor: .amberWarm,
                    duration: 4.0,
                    showsDismissButton: true,
                    placement: .bottom
                )
            }
        }
    }

    private func archiveConversation(_ item: Conversation, _ archived: Bool) {
        if archived && taskStore.tasks.contains(where: { $0.channelID == item.id && $0.status != .resolved }) {
            pendingArchiveConversation = item
            return
        }
        performArchiveConversation(item, archived)
    }

    private func performArchiveConversation(_ item: Conversation, _ archived: Bool) {
        let rawName = channels.displayName(for: item).trimmingCharacters(in: .whitespacesAndNewlines)
        let shortName = rawName.isEmpty
            ? "频道"
            : (rawName.count > 18 ? String(rawName.prefix(17)) + "…" : rawName)

        #if DEBUG
        if isPreviewMode {
            if archived {
                history.removeAll { $0.id == item.id }
                if !trashHistory.contains(where: { $0.id == item.id }) {
                    trashHistory.insert(item, at: 0)
                }
                draftsBySession.removeValue(forKey: "session:\(item.id)")
                channels.markArchived(item.id)
                if previewSessionID == item.id {
                    isShowingChannelHome = false
                    clearActiveDispatchedTask()
                    clearActiveRevision()
                    revisionDocIDByLineID.removeAll()
                    taskThreadIDByLineID.removeAll()
                    previewSessionID = nil
                    pendingChannel = nil
                    isComposingInUnboundPrimaryChannel = (channels.primaryProfile() == nil)
                    lines = []
                    currentTitle = ChannelStore.primaryChannelName
                    currentSessionDate = nil
                    pendingUserLineID = nil
                    acknowledgedUserLineID = nil
                    activeApprovalNotice = nil
                    pendingServerRequests.removeAll()
                    isSubmittingServerRequestID = nil
                    activeReplyQuote = nil
                    queuedPrompts.removeAll()
                    expandedLineageLineIDs.removeAll()
                    expandedContextLineIDs.removeAll()
                    newReplyDividerBeforeLineID = nil
                    restoreDraft(for: "home:new")
                }
                showToast(
                    "已归档 #\(shortName)",
                    icon: "archivebox",
                    iconColor: palette.secondaryInk,
                    duration: 4.5,
                    actionTitle: "撤销",
                    placement: .bottom
                ) {
                    archiveConversation(item, false)
                }
            } else {
                trashHistory.removeAll { $0.id == item.id }
                if !history.contains(where: { $0.id == item.id }) {
                    history.insert(item, at: 0)
                }
                channels.markUnarchived(item.id)
                showToast(
                    "已取消归档 #\(shortName)",
                    icon: "archivebox",
                    iconColor: palette.secondaryInk,
                    duration: 3.8,
                    showsDismissButton: true,
                    placement: .bottom
                )
            }
            return
        }
        #endif

        cancelSilentHistoryPrewarm()
        guard !gatewayBusy else {
            showToast(
                archived ? "当前有请求正在进行，请稍后再归档" : "当前有请求正在进行，请稍后在「已归档」中恢复",
                icon: "clock",
                iconColor: .amberWarm,
                duration: 3.2,
                showsDismissButton: true,
                placement: .bottom
            )
            return
        }
        let isCurrent = activeSessionID == item.id
        archivingConversationID = item.id
        if archived { historyLoading = true } else { trashLoading = true }

        Task {
            defer {
                archivingConversationID = nil
                historyLoading = false
                trashLoading = false
                finishSyncAfterRestore()
            }
            var serverMutated = false
            do {
                try await gateway.setArchived(item.id, archived)
                serverMutated = true
                if archived {
                    draftsBySession.removeValue(forKey: "session:\(item.id)")
                    channels.markArchived(item.id)
                    if isCurrent {
                        resetAfterRemovingCurrentConversation()
                    }
                    snapshotCache.removeLines(for: item.id)
                    history = try await gateway.list(archived: false)
                    snapshotCache.saveConversations(history)
                    if history.contains(where: { $0.id == item.id }) {
                        channels.markUnarchived(item.id)
                        historyError = "归档状态尚未同步，请下拉刷新核对。"
                        showToast(
                            "归档状态尚未确认，请下拉刷新核对",
                            icon: "exclamationmark.triangle",
                            iconColor: .amberWarm,
                            duration: 3.6,
                            showsDismissButton: true,
                            placement: .bottom
                        )
                    } else {
                        historyError = ""
                        if !trashHistory.contains(where: { $0.id == item.id }) {
                            trashHistory.insert(item, at: 0)
                        }
                        showToast(
                            "已归档 #\(shortName)",
                            icon: "archivebox",
                            iconColor: palette.secondaryInk,
                            duration: 4.5,
                            actionTitle: "撤销",
                            placement: .bottom
                        ) {
                            archiveConversation(item, false)
                        }
                    }
                } else {
                    channels.markUnarchived(item.id)
                    trashHistory = try await gateway.list(archived: true)
                    hasLoadedTrash = true
                    if let updatedRecent = try? await gateway.list(archived: false) {
                        history = updatedRecent
                        snapshotCache.saveConversations(updatedRecent)
                    }
                    if trashHistory.contains(where: { $0.id == item.id }) {
                        channels.markArchived(item.id)
                        trashError = "恢复结果待确认，请下拉刷新核对。"
                        showToast(
                            "取消归档尚未确认，请下拉刷新核对",
                            icon: "exclamationmark.triangle",
                            iconColor: .amberWarm,
                            duration: 3.6,
                            showsDismissButton: true,
                            placement: .bottom
                        )
                    } else {
                        trashError = ""
                        if !history.contains(where: { $0.id == item.id }) {
                            history.insert(item, at: 0)
                            snapshotCache.saveConversations(history)
                        }
                        showToast(
                            "已取消归档 #\(shortName)",
                            icon: "archivebox",
                            iconColor: palette.secondaryInk,
                            duration: 3.8,
                            showsDismissButton: true,
                            placement: .bottom
                        )
                    }
                }
            } catch {
                if archived {
                    historyError = serverMutated
                        ? "已归档，但列表同步失败，请下拉刷新核对。"
                        : "归档失败，请稍后重试或下拉刷新核对。"
                    showToast(
                        serverMutated ? "已归档，但列表同步失败，请下拉刷新核对" : "归档失败，请稍后重试",
                        icon: "exclamationmark.triangle",
                        iconColor: .amberWarm,
                        duration: 3.6,
                        showsDismissButton: true,
                        placement: .bottom
                    )
                } else {
                    trashError = serverMutated
                        ? "已取消归档，但列表同步失败，请下拉刷新核对。"
                        : "取消归档失败，请稍后重试或下拉刷新核对。"
                    showToast(
                        serverMutated ? "已取消归档，但列表同步失败，请下拉刷新核对" : "取消归档失败，请稍后重试",
                        icon: "exclamationmark.triangle",
                        iconColor: .amberWarm,
                        duration: 3.6,
                        showsDismissButton: true,
                        placement: .bottom
                    )
                }
            }
        }
    }

    // MARK: - Living Documents, Revision Loop, Channel Hub & Task Confirmation

    private struct RevisionThreadHeaderInfo {
        let title: String
        let statusSuffix: String
        let document: UltronDocument?
    }

    private struct TaskThreadHeaderInfo {
        let title: String
        let statusSuffix: String?
        let task: UltronTask?
    }

    private func documentSheetContent(
        for item: PresentedDocumentItem,
        zoomNamespace: Namespace.ID? = nil
    ) -> some View {
        let matchingRejected = (rejectedRevision?.documentID == item.id) ? rejectedRevision : nil
        return DocumentSheetView(
            documentID: item.id,
            documentStore: documentStore,
            taskStore: taskStore,
            palette: palette,
            isRevising: revisingDocumentID == item.id,
            revisionStatusText: revisingDocumentID == item.id ? revisingStatusText : nil,
            initialShowRevisionBar: item.openRevisionBar,
            restoredRevisionToken: matchingRejected?.token,
            restoredRevisionInstruction: matchingRejected?.instruction,
            onConsumeRestoredRevision: {
                if rejectedRevision?.token == matchingRejected?.token {
                    rejectedRevision = nil
                }
            },
            onRequestRevision: { doc, instruction in
                requestDocumentRevision(document: doc, instruction: instruction)
            },
            onCreateTaskFromLine: { lineText, doc in
                createTaskFromDocumentLine(lineText: lineText, document: doc)
            },
            onOpenTask: { task in
                openLinkedTask(task)
            },
            onDelete: { id in
                handleDeleteDocument(id: id, fallbackSourceMessageID: item.sourceMessageID)
            }
        )
        .ultronZoomDestination(id: item.zoomSourceID, in: zoomNamespace ?? documentZoomNS)
    }

    private func activeConversationSnapshot(for sessionID: String) -> Conversation {
        history.first(where: { $0.id == sessionID })
            ?? Conversation(
                id: sessionID,
                title: currentTitle,
                opening: lines.first(where: { $0.mine })?.text,
                answer: lines.last(where: { !$0.mine })?.text,
                date: resolvedConversationDate,
                count: lines.count
            )
    }

    private var channelHomeDestination: some View {
        let isPending = (activeSessionID == nil && pendingChannel != nil)
        let isPrimary = !isPending && (activeCustomChannelAppearance == nil)
        let homeChannelID: String? = activeHubChannelID
        let homeSendSessionID: String? = {
            if isPending { return nil }
            if let sid = activeSessionID { return sid }
            return isPrimary ? channels.primaryProfile()?.id : nil
        }()
        let homeName: String = {
            if let custom = activeCustomChannelAppearance {
                return custom.name
            }
            return primaryCapsuleTitle
        }()
        let homeIcon: String = {
            if let custom = activeCustomChannelAppearance {
                return custom.icon
            }
            return activeChannelProfile?.icon ?? "sparkles"
        }()
        let homeTint: ChannelTint = {
            if let custom = activeCustomChannelAppearance {
                return custom.tint
            }
            return activeChannelTint
        }()
        let homeNote: String? = {
            let raw = activeChannelProfile?.trimmedNote
                ?? pendingChannel?.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if let raw, !raw.isEmpty {
                return raw
            }
            return nil
        }()
        let homeRulesCount = ChannelProfile.sanitizeRules(
            activeChannelProfile?.channelRules ?? pendingChannel?.channelRules ?? []
        ).count
        let homeTone = activeChannelProfile?.defaultTone ?? pendingChannel?.defaultTone
        let canArchive = !isPrimary && !isPending && activeSessionID != nil && (live || isPreviewMode)
        let isGenerating = isSending || syncState == .serverRunning
        let canSetPrimary = !isPrimary && !isPending && activeSessionID != nil && (live || isPreviewMode)
        let canResync = !isPending && activeSessionID != nil && (live || isPreviewMode)

        return ChannelHomeView(
            channelID: homeChannelID,
            channelName: homeName,
            channelIcon: homeIcon,
            channelTint: homeTint,
            isPrimaryChannel: isPrimary,
            channelNote: homeNote,
            channelRulesCount: homeRulesCount,
            channelTone: homeTone,
            canArchiveChannel: canArchive,
            isChannelGenerating: isGenerating,
            runningTaskIDs: runningTaskIDs,
            pendingInputTaskIDs: pendingInputTaskIDs,
            recentLines: lines,
            documentStore: documentStore,
            taskStore: taskStore,
            palette: palette,
            zoomNamespace: documentZoomNS,
            onBack: {
                isShowingChannelHome = false
            },
            onOpenInstructions: {
                openInstructionsFromChannelHome()
            },
            onOpenCustomize: {
                openCustomizeFromChannelHome()
            },
            onSetPrimary: canSetPrimary ? {
                guard !isSending else {
                    showToast("当前正在生成回复，请稍后再试", icon: "clock", iconColor: .amberWarm, placement: .bottom)
                    return
                }
                setCurrentAsPrimary()
            } : nil,
            onResyncChannel: canResync ? {
                if isSending {
                    showToast("当前正在生成回复，请稍后再试", icon: "clock", iconColor: .amberWarm, placement: .bottom)
                } else if isPreviewMode {
                    showToast("对话已是最新状态", placement: .bottom)
                } else {
                    restore()
                }
            } : nil,
            onArchiveChannel: canArchive ? {
                archiveCurrentChannelFromHome()
            } : nil,
            onCreateDocument: {
                createNewDocumentAndOpen()
            },
            onOpenDocument: { doc in
                openDocumentSheet(doc, zoomSourceID: "hub-\(doc.id.uuidString)")
            },
            onToggleTaskComplete: { task in
                handleToggleTaskFromHub(task)
            },
            onRestoreTask: { task in
                handleToggleTaskFromHub(task)
            },
            onOpenTask: { task in
                openLinkedTask(task)
            },
            onSubmitQuestion: { text in
                submitQuestionFromChannelHome(
                    text,
                    targetSessionID: homeSendSessionID,
                    isPendingChannel: isPending,
                    channelName: homeName
                )
            },
            onStartVoiceQuestion: {
                startVoiceQuestionFromChannelHome()
            }
        )
    }

    private func openInstructionsFromChannelHome() {
        if let sid = activeSessionID {
            openChannelInstructions(for: activeConversationSnapshot(for: sid))
        } else if pendingChannel != nil {
            openEditPendingChannel(focusInstructions: true)
        } else if let primaryID = channels.primaryProfile()?.id, !primaryID.isEmpty {
            openChannelInstructions(for: activeConversationSnapshot(for: primaryID))
        } else {
            showToast("发送首条消息建立会话后即可设置频道指令", placement: .bottom)
        }
    }

    private func openCustomizeFromChannelHome() {
        if let sid = activeSessionID {
            openChannelCustomize(for: activeConversationSnapshot(for: sid))
        } else if pendingChannel != nil {
            openEditPendingChannel(expandPicker: true)
        } else if let primaryID = channels.primaryProfile()?.id, !primaryID.isEmpty {
            openChannelCustomize(for: activeConversationSnapshot(for: primaryID))
        } else {
            showToast("发送首条消息建立会话后即可自定义频道", placement: .bottom)
        }
    }

    private func archiveCurrentChannelFromHome() {
        guard let sid = activeSessionID else { return }
        let conversation = activeConversationSnapshot(for: sid)
        archiveConversation(conversation, true)
    }

    @discardableResult
    private func submitQuestionFromChannelHome(
        _ text: String,
        targetSessionID: String?,
        isPendingChannel: Bool,
        channelName: String
    ) -> Bool {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }

        guard live || isPreviewMode else {
            showToast(
                "请先连接 Hermes 后再在频道内提问",
                icon: "wifi.slash",
                iconColor: .amberWarm,
                placement: .bottom
            )
            return false
        }

        guard !isSending && !probing && !syncState.isForegroundSyncing && !(historyLoading && !historyIsSilent) && !trashLoading && !routineStore.isPending else {
            showToast(
                "当前频道正忙，已保留草稿",
                icon: "clock",
                iconColor: .amberWarm,
                placement: .bottom
            )
            return false
        }

        guard pendingServerRequests.isEmpty else {
            showToast(
                "当前频道有待处理的确认请求，已保留草稿",
                icon: "exclamationmark.circle",
                iconColor: .amberWarm,
                placement: .bottom
            )
            return false
        }

        if isPendingChannel {
            guard pendingChannel != nil, activeSessionID == nil else {
                showToast(
                    "当前频道状态已变化，已保留草稿",
                    icon: "exclamationmark.circle",
                    iconColor: .amberWarm,
                    placement: .bottom
                )
                return false
            }
        } else if let targetSessionID, !targetSessionID.isEmpty {
            let matchesCurrent = (activeSessionID == targetSessionID)
            let matchesPrimaryFallback = (activeSessionID == nil && pendingChannel == nil && channels.primaryProfile()?.id == targetSessionID)
            guard matchesCurrent || matchesPrimaryFallback else {
                showToast(
                    "当前频道状态已变化，已保留草稿",
                    icon: "exclamationmark.circle",
                    iconColor: .amberWarm,
                    placement: .bottom
                )
                return false
            }
            if matchesCurrent && requiresExplicitSyncBeforeSend {
                showToast(
                    "当前频道需先重新同步，已保留草稿",
                    icon: "arrow.clockwise",
                    iconColor: .amberWarm,
                    placement: .bottom
                )
                return false
            }
        } else {
            guard pendingChannel == nil, activeSessionID == nil, channels.primaryProfile() == nil else {
                showToast(
                    "当前频道状态已变化，已保留草稿",
                    icon: "exclamationmark.circle",
                    iconColor: .amberWarm,
                    placement: .bottom
                )
                return false
            }
        }

        let accepted = sendInChannel(
            targetID: isPendingChannel ? nil : targetSessionID,
            prompt: cleaned,
            titleHint: channelName,
            fromVoice: false,
            switchToChatTab: true,
            attachContextChips: false,
            allowFallbackToPrimary: false,
            restoreDraftOnFailure: true
        )
        guard accepted else {
            showToast(
                "当前暂无法发送，已保留草稿",
                icon: "exclamationmark.circle",
                iconColor: .amberWarm,
                placement: .bottom
            )
            return false
        }
        isShowingChannelHome = false
        return true
    }

    private func startVoiceQuestionFromChannelHome() {
        isShowingChannelHome = false
        if selectedTab != .chat {
            selectTab(.chat)
        }
        startVoiceCapture(eveningUnload: false, target: .chat)
    }

    private func makeTaskThreadSlice(
        for task: UltronTask
    ) -> (slice: TaskThreadSlice, sessionMatches: Bool, expectedSessionID: String?) {
        let expectedSessionID = resolvedTaskSessionID(for: task)
        let loadedSessionID = activeSessionID
        let sessionMatches: Bool = (expectedSessionID == nil)
            ? (loadedSessionID == nil)
            : (loadedSessionID == expectedSessionID)

        if sessionMatches {
            let isTaskRunning = runningTaskIDs.contains(task.id)
            let isTaskPendingInput = pendingInputTaskIDs.contains(task.id)
            let isSyncing = syncState.isSyncing && (lines.isEmpty || switchingToSessionID == expectedSessionID)
            let slice = TaskThreadSlicer.slice(
                for: task,
                from: lines,
                loadedSessionID: loadedSessionID,
                expectedSessionID: expectedSessionID,
                taskIDByLineID: taskThreadIDByLineID,
                activeDispatchedTaskID: isTaskRunning ? task.id : activeDispatchedTaskID,
                isSessionGenerating: isTaskRunning,
                hasPendingClarify: !pendingServerRequests.isEmpty || isTaskPendingInput,
                isSyncingSession: isSyncing,
                candidateDocuments: documentStore.documents,
                pendingUserLineID: pendingUserLineID,
                acknowledgedUserLineID: acknowledgedUserLineID
            )
            return (slice, true, expectedSessionID)
        }

        let isSyncingTarget = syncState.isSyncing && syncTaskSessionID == expectedSessionID
        if let expectedSessionID,
           snapshotCache.isHot(expectedSessionID),
           let cachedLines = snapshotCache.loadLines(for: expectedSessionID) {
            let slice = TaskThreadSlicer.slice(
                for: task,
                from: cachedLines,
                loadedSessionID: expectedSessionID,
                expectedSessionID: expectedSessionID,
                taskIDByLineID: [:],
                activeDispatchedTaskID: nil,
                isSessionGenerating: false,
                hasPendingClarify: false,
                isSyncingSession: isSyncingTarget,
                candidateDocuments: documentStore.documents,
                pendingUserLineID: nil,
                acknowledgedUserLineID: nil
            )
            return (slice, false, expectedSessionID)
        }

        let emptySlice = TaskThreadSlice(
            sessionID: expectedSessionID,
            entries: [],
            assistantUpdateCount: 0,
            isSyncingSession: isSyncingTarget,
            isGeneratingForThisTask: false,
            latestMatchedSteps: [],
            latestActivityAt: nil
        )
        return (emptySlice, false, expectedSessionID)
    }

    private func taskThreadSheetContent(for item: PresentedTaskThreadItem) -> some View {
        let task = taskStore.tasks.first(where: { $0.id == item.id })
        let sliceInfo: (slice: TaskThreadSlice, sessionMatches: Bool, expectedSessionID: String?) = {
            if let task {
                return makeTaskThreadSlice(for: task)
            }
            return (.empty, false, nil)
        }()
        let expectedSessionID = sliceInfo.expectedSessionID
        let sessionMatches = sliceInfo.sessionMatches

        let resolvedChannelName: String? = {
            if let expectedSessionID,
               let profile = channels.profile(for: expectedSessionID) {
                let name = profile.trimmedName
                if !name.isEmpty { return name }
                if profile.isPrimary { return primaryCapsuleTitle }
            }
            if let stored = task?.channelName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !stored.isEmpty {
                return stored
            }
            if let expectedSessionID,
               expectedSessionID == channels.primaryProfile()?.id {
                return primaryCapsuleTitle
            }
            return nil
        }()
        let resolvedChannelTint: ChannelTint = expectedSessionID
            .flatMap { channels.profile(for: $0)?.tint }
            ?? activeChannelTint

        let threadClarifyRequest: ClarifyRequest? = {
            guard let task,
                  task.status != .resolved,
                  sessionMatches,
                  switchingToSessionID == nil,
                  pendingRestoreSessionID == nil,
                  let head = frontServerRequest,
                  case .clarify(let clarify) = head else {
                return nil
            }
            if let dispatchedID = activeDispatchedTaskID,
               dispatchedID != task.id {
                return nil
            }
            return clarify
        }()

        return TaskThreadSheetView(
            taskID: item.id,
            taskStore: taskStore,
            documentStore: documentStore,
            resolvedChannelName: resolvedChannelName,
            channelTint: resolvedChannelTint,
            palette: palette,
            slice: sliceInfo.slice,
            liveContext: nil,
            pendingClarifyRequest: threadClarifyRequest,
            clarifyDraft: threadClarifyRequest.map { clarifyDraftBinding(for: $0.id) },
            isClarifySnoozed: threadClarifyRequest.map { snoozedServerRequestIDs.contains($0.id) } ?? false,
            isClarifyUndoWindowActive: threadClarifyRequest.map { recentlySnoozedClarifyID == $0.id } ?? false,
            isSubmittingClarify: threadClarifyRequest.map { isSubmittingServerRequestID == $0.id } ?? false,
            isLiveConnected: live || isPreviewMode,
            voiceEngine: voiceEngine,
            attachLocalSchedule: contextBridge.hasAnyAuthorization ? $attachLocalSchedule : nil,
            attachPersonalMemory: !memoryStore.enabledEntries.isEmpty ? $attachPersonalMemory : nil,
            documentZoomNamespace: taskThreadDocZoomNS,
            onDismiss: {
                presentedTaskThread = nil
            },
            onToggleComplete: { toggledTask in
                handleToggleTaskFromThread(toggledTask)
            },
            onToggleStar: { starredTask in
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    taskStore.toggleStar(starredTask.id)
                }
            },
            onUpdateTask: { id, title, note, dueLabel in
                _ = taskStore.updateTask(id: id, title: title, note: note, dueLabel: dueLabel)
            },
            onDispatchToUltron: { dispatchedTask in
                _ = sendTaskThreadReply(
                    task: dispatchedTask,
                    text: "请结合这项任务的背景，直接给我清晰可执行的下一步建议。",
                    fromVoice: false
                )
            },
            onSendReply: { replyTask, text, fromVoice in
                sendTaskThreadReply(task: replyTask, text: text, fromVoice: fromVoice)
            },
            onStartVoiceInput: nil,
            onOpenDocument: { doc in
                openDocumentSheet(
                    doc,
                    inTaskThread: true,
                    zoomSourceID: TaskThreadSheetView.documentZoomSourceID(for: doc.id)
                )
            },
            onOpenChannel: { channelID in
                pendingSheetHandoff = .openChannel(channelID)
                presentedTaskThread = nil
            },
            onSubmitClarify: { request, answers in
                handleClarify(request, answers: answers)
            },
            onDismissClarifyTemporarily: { request in
                snoozeClarifyRequest(request)
            },
            onRestoreClarify: { request in
                restoreSnoozedClarifyRequest(request)
            },
            onCancelClarify: { request in
                handleClarify(request, answers: nil)
            },
            channelDestinations: channels.profiles.values
                .filter { !$0.isArchived && !$0.trimmedName.isEmpty }
                .sorted { $0.isPrimary != $1.isPrimary ? $0.isPrimary : $0.trimmedName < $1.trimmedName }
                .map { TaskChannelDestination(id: $0.id, name: $0.trimmedName) }
        )
        .sheet(item: $presentedTaskThreadDocument, onDismiss: {
            flushPendingSheetHandoff()
        }) { docItem in
            documentSheetContent(for: docItem, zoomNamespace: taskThreadDocZoomNS)
        }
    }

    private func presentTaskThread(taskID: UUID, zoomSourceID: String?) {
        if isVoiceActive {
            finishVoiceCapture()
        }
        presentedTaskThread = PresentedTaskThreadItem(id: taskID, zoomSourceID: zoomSourceID)

        guard let task = taskStore.tasks.first(where: { $0.id == taskID }),
              let targetSessionID = resolvedTaskSessionID(for: task),
              !targetSessionID.isEmpty else {
            return
        }

        #if DEBUG
        if isPreviewMode {
            if !isSending && previewSessionID != targetSessionID {
                if let prevID = previewSessionID {
                    snapshotCache.saveLines(lines, for: prevID)
                }
                clearActiveDispatchedTask()
                revisionDocIDByLineID.removeAll()
                taskThreadIDByLineID.removeAll()
                clearPendingServerRequests()
                previewSessionID = targetSessionID
                if let profile = channels.profile(for: targetSessionID), !profile.trimmedName.isEmpty {
                    currentTitle = profile.trimmedName
                } else if let match = history.first(where: { $0.id == targetSessionID }) {
                    currentTitle = channels.displayName(for: match)
                }
                if let cached = snapshotCache.loadLines(for: targetSessionID), !cached.isEmpty {
                    lines = cached
                } else if targetSessionID == PreviewScene.projectChannelSessionID {
                    lines = PreviewScene.sampleChannelChatLines
                } else if targetSessionID == PreviewScene.v15MovingChannelSessionID {
                    lines = PreviewScene.sampleV220DuetChatLines
                } else {
                    lines = PreviewScene.sampleLongLines
                }
            }
            return
        }
        #endif

        guard live else { return }
        let needsAttach = (activeSessionID != targetSessionID)
            || (gateway.selected != targetSessionID && pendingRestoreSessionID != targetSessionID)
            || (lines.isEmpty && !confirmedEmpty)
        if needsAttach,
           !isSending,
           !probing,
           !syncState.isSyncing,
           !(historyLoading && !historyIsSilent),
           !trashLoading,
           !routineStore.isPending {
            restore(targetSessionID)
        }
    }

    private func sendTaskThreadReply(
        task: UltronTask,
        text: String,
        fromVoice: Bool
    ) -> Bool {
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return false }
        guard let liveTask = taskStore.tasks.first(where: { $0.id == task.id }) else { return false }

        guard live || isPreviewMode else {
            showToast("请先连接 Hermes 后再发送回复", icon: "wifi.slash", iconColor: .amberWarm)
            return false
        }

        guard !isSending,
              !probing,
              !syncState.isForegroundSyncing,
              !(historyLoading && !historyIsSilent),
              !trashLoading,
              !routineStore.isPending else {
            return false
        }

        let sliceInfo = makeTaskThreadSlice(for: liveTask)
        let targetSessionID = sliceInfo.expectedSessionID
        if sliceInfo.sessionMatches {
            guard pendingServerRequests.isEmpty else { return false }
            guard !requiresExplicitSyncBeforeSend else { return false }
        } else if live, let targetSessionID {
            // 跨频道发送是异步的，失败时线程里的草稿已清空；先载入频道，让用户再点一次。
            restore(targetSessionID)
            return false
        }

        let prompt = TaskThreadSlicer.composeReplyPrompt(
            for: liveTask,
            replyText: cleanText,
            includeTaskMetadata: sliceInfo.slice.entries.isEmpty
        )
        guard !prompt.isEmpty else { return false }

        return sendInChannel(
            targetID: targetSessionID,
            prompt: prompt,
            titleHint: String(liveTask.trimmedTitle.prefix(24)),
            fromVoice: fromVoice,
            switchToChatTab: false,
            attachContextChips: true,
            dispatchedTaskID: liveTask.id
        )
    }

    private func handleToggleTaskFromThread(_ task: UltronTask) {
        guard let liveTask = taskStore.tasks.first(where: { $0.id == task.id }) else { return }
        if liveTask.status == .resolved {
            let restoreTarget = taskPreResolveStatus.removeValue(forKey: liveTask.id) ?? .active
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                taskStore.restoreStatus(liveTask.id, to: restoreTarget)
            }
        } else {
            let previous: UltronTaskStatus? = UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                taskStore.markResolved(liveTask.id)
            }
            if let previous, previous != .resolved {
                taskPreResolveStatus[liveTask.id] = previous
            }
        }
    }

    private func flushPendingSheetHandoff() {
        guard presentedDocument == nil,
              presentedWorkspace == nil,
              presentedTaskThread == nil,
              presentedTaskThreadDocument == nil,
              let handoff = pendingSheetHandoff else { return }
        pendingSheetHandoff = nil
        switch handoff {
        case .openTaskThread(let taskID, let zoomSourceID):
            presentTaskThread(taskID: taskID, zoomSourceID: zoomSourceID)
        case .openChannel(let channelID):
            jumpToSessionFromTasks(channelID)
        case .openDocument(let doc):
            openDocumentSheet(doc, zoomSourceID: nil)
        case .dispatchTaskToUltron(let task):
            dispatchTaskToUltron(task)
        case .createChannel:
            openCreateChannel()
        case .createAndOpenDocument:
            createNewDocumentAndOpen()
        case .openChannelHome:
            openChannelHome()
        case .openCapabilitiesBridge:
            typing = false
            typingTask = false
            capabilitiesShortcutsInitialExpanded = false
            capabilitiesSheet = .bridge
        case .openSettingsAccountAndNetwork:
            openSettings(destination: .accountAndNetwork)
        }
    }

    private func openWorkspaceSheet(zoomSourceID: String? = nil, fromMenu: Bool = false) {
        Haptics.tap()
        typing = false
        typingTask = false
        let item = PresentedWorkspaceItem(zoomSourceID: zoomSourceID)
        if fromMenu {
            DispatchQueue.main.async {
                presentedWorkspace = item
            }
        } else {
            presentedWorkspace = item
        }
    }

    private var workspaceEndpointHost: String {
        #if DEBUG
        if isPreviewMode {
            if let ep = previewMTLSConfiguration?.endpoint,
               let host = URL(string: ep)?.host, !host.isEmpty {
                return host
            }
            return "hermes.example.internal"
        }
        #endif
        if let url = MTLSConfigStore.normalizedEndpoint(MTLSConfigStore.load().endpoint),
           let host = url.host, !host.isEmpty {
            return host
        }
        if let url = URL(string: Gateway.effectiveAuthRoot),
           let host = url.host, !host.isEmpty {
            return host
        }
        return "私有 Hermes 端点"
    }

    private var workspaceSheetContent: some View {
        let onProbe: (() async throws -> Int) = isPreviewMode
            ? { 42 }
            : {
                let ms = try await gateway.probeConnection()
                directLatencyMs = ms
                return ms
            }
        let channelLabel = activeCustomChannelAppearance?.name ?? primaryCapsuleTitle
        return VPSWorkspaceSheet(
            live: live,
            configured: configured,
            endpointHost: workspaceEndpointHost,
            latencyMs: directLatencyMs,
            isSending: isSending || probing || syncState.isForegroundSyncing,
            activeChannelName: channelLabel,
            activeChannelDocCount: activeHubDocumentCount,
            cloudSync: cloudSync,
            palette: palette,
            onProbeConnection: onProbe,
            onSyncNow: syncCloudNow,
            onOpenSettings: {
                pendingSheetHandoff = .openSettingsAccountAndNetwork
                presentedWorkspace = nil
            },
            onCreateChannel: {
                pendingSheetHandoff = .createChannel
                presentedWorkspace = nil
            },
            onCreateDocument: {
                pendingSheetHandoff = .createAndOpenDocument
                presentedWorkspace = nil
            },
            onStartMorningBrief: {
                presentedWorkspace = nil
                triggerMorningBriefFromHub()
            },
            onOpenChannelHome: {
                pendingSheetHandoff = .openChannelHome
                presentedWorkspace = nil
            },
            onOpenCapabilities: {
                pendingSheetHandoff = .openCapabilitiesBridge
                presentedWorkspace = nil
            }
        )
    }

    private func openDocumentSheet(
        _ doc: UltronDocument,
        openRevisionBar: Bool = false,
        inTaskThread: Bool = false,
        zoomSourceID: String? = nil
    ) {
        Haptics.soft()
        typing = false
        typingTask = false
        let item = PresentedDocumentItem(
            id: doc.id,
            openRevisionBar: openRevisionBar,
            sourceMessageID: doc.sourceMessageID,
            zoomSourceID: zoomSourceID
        )
        if inTaskThread || presentedTaskThread != nil {
            presentedTaskThreadDocument = item
        } else {
            presentedDocument = item
        }
    }

    private func openChannelHome(fromMenu: Bool = false) {
        Haptics.tap()
        typing = false
        typingTask = false
        longPressTarget = nil
        cancelPendingHoldToTalk()
        if isVoiceActive {
            finishVoiceCapture()
        }
        if fromMenu {
            DispatchQueue.main.async {
                isShowingChannelHome = true
            }
        } else {
            isShowingChannelHome = true
        }
    }

    private func createNewDocumentAndOpen() {
        let targetChannelID = activeSessionID
        let targetChannelName = activeChannelDisplayName ?? primaryCapsuleTitle
        let doc = documentStore.createManual(
            title: "新建协作清单",
            kind: .checklist,
            content: "## 待办要点\n- [ ] 第一项内容",
            channelID: targetChannelID,
            channelName: targetChannelName
        )
        Haptics.success()
        openDocumentSheet(doc, zoomSourceID: nil)
    }

    private func openLinkedTask(_ task: UltronTask, zoomSourceID: String? = nil) {
        Haptics.soft()
        typing = false
        typingTask = false
        if let activeThread = presentedTaskThread {
            if activeThread.id == task.id {
                presentedTaskThreadDocument = nil
                return
            }
            pendingSheetHandoff = .openTaskThread(task.id, zoomSourceID: nil)
            presentedTaskThreadDocument = nil
            presentedTaskThread = nil
        } else if presentedDocument != nil {
            pendingSheetHandoff = .openTaskThread(task.id, zoomSourceID: zoomSourceID)
            presentedDocument = nil
        } else if presentedWorkspace != nil {
            pendingSheetHandoff = .openTaskThread(task.id, zoomSourceID: zoomSourceID)
            presentedWorkspace = nil
        } else {
            presentTaskThread(taskID: task.id, zoomSourceID: zoomSourceID)
        }
    }

    private func handleTaskCompletedWithUndo(_ task: UltronTask, previousStatus: UltronTaskStatus? = nil) {
        let resolvedPrevious = previousStatus ?? task.status
        let restoreStatus: UltronTaskStatus = (resolvedPrevious == .resolved) ? .active : resolvedPrevious
        let title = task.trimmedTitle
        let displayTitle = title.count > 18 ? String(title.prefix(17)) + "…" : title
        showToast(
            "已完成「\(displayTitle)」",
            icon: "checkmark.circle.fill",
            iconColor: .jade,
            duration: 4.2,
            actionTitle: "撤销"
        ) {
            Haptics.soft()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                taskStore.restoreStatus(task.id, to: restoreStatus)
            }
            showToast("已恢复任务")
        }
    }

    private func handleReminderCompletedWithUndo(_ item: ReminderDigest) {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = title.count > 18 ? String(title.prefix(17)) + "…" : title
        showToast(
            "已完成「\(displayTitle)」",
            icon: "checkmark.circle.fill",
            iconColor: .jade,
            duration: 4.2,
            actionTitle: "撤销"
        ) {
            Haptics.soft()
            Task { @MainActor in
                let restored = await contextBridge.setReminderCompleted(item, completed: false)
                if restored {
                    showToast("已恢复提醒事项")
                } else {
                    showToast(
                        "恢复提醒失败，请稍后重试",
                        icon: "exclamationmark.circle",
                        iconColor: .amberWarm,
                        duration: 2.8
                    )
                }
            }
        }
    }

    private func handleToggleTaskFromHub(_ task: UltronTask) {
        guard let liveTask = taskStore.tasks.first(where: { $0.id == task.id }) else { return }
        if liveTask.status == .resolved {
            Haptics.soft()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                taskStore.restoreStatus(liveTask.id, to: .active)
            }
            showToast("已重新打开任务")
        } else {
            guard let previous = taskStore.markResolved(liveTask.id),
                  previous != .resolved else { return }
            var snapshot = liveTask
            snapshot.status = previous
            handleTaskCompletedWithUndo(snapshot, previousStatus: previous)
        }
    }

    private func beginRevisionTracking(context: DocumentRevisionContext) {
        activeRevisionToken = context.token
        revisingDocumentID = context.documentID
        revisingStatusText = "Ultron 正在按你的要求修订文档…"
    }

    private func clearRevisionIfMatching(token: UUID) {
        guard activeRevisionToken == token else { return }
        activeRevisionToken = nil
        revisingDocumentID = nil
        revisingStatusText = nil
    }

    private func clearActiveRevision() {
        activeRevisionToken = nil
        revisingDocumentID = nil
        revisingStatusText = nil
    }

    private func restoreRejectedRevision(_ context: DocumentRevisionContext, toastMessage: String?) {
        rejectedRevision = RejectedRevisionPayload(
            token: UUID(),
            documentID: context.documentID,
            instruction: context.instruction
        )
        if let toastMessage, !toastMessage.isEmpty {
            showToast(toastMessage, icon: "exclamationmark.circle", iconColor: .amberWarm, duration: 3.0)
        }
    }

    private func requestDocumentRevision(document: UltronDocument, instruction: String) -> Bool {
        let cleanInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanInstruction.isEmpty else { return false }

        guard !isSending && !probing && !syncState.isForegroundSyncing && !(historyLoading && !historyIsSilent) && !trashLoading else {
            showToast("当前正在生成回复，请稍后再修订", icon: "clock", iconColor: .amberWarm)
            return false
        }

        if !live && !isPreviewMode {
            showToast("请先连接 Hermes 后再请 Ultron 修订文档", icon: "wifi.slash", iconColor: .amberWarm)
            return false
        }

        let liveDoc = documentStore.document(id: document.id) ?? document
        let targetsOtherChannel: Bool = {
            guard let docChannelID = liveDoc.channelID, !docChannelID.isEmpty else { return false }
            return docChannelID != activeSessionID
        }()

        if !targetsOtherChannel && requiresExplicitSyncBeforeSend {
            let reason = (syncState == .serverRunning)
                ? "当前频道仍在生成回复，请稍后再修订"
                : "当前频道尚未同步就绪，请先重试同步后再修订"
            showToast(reason, icon: "exclamationmark.circle", iconColor: .amberWarm)
            return false
        }

        let baseFingerprint = DocumentStore.contentFingerprint(
            title: liveDoc.title,
            content: liveDoc.content
        )
        let prompt = DocumentBlockParser.buildRevisionPrompt(
            document: liveDoc,
            instruction: cleanInstruction
        )
        let context = DocumentRevisionContext(
            token: UUID(),
            documentID: liveDoc.id,
            title: liveDoc.title,
            instruction: cleanInstruction,
            baseFingerprint: baseFingerprint
        )
        if rejectedRevision?.documentID == liveDoc.id {
            rejectedRevision = nil
        }
        beginRevisionTracking(context: context)

        let accepted: Bool
        if targetsOtherChannel, let docChannelID = liveDoc.channelID {
            accepted = sendInChannel(
                targetID: docChannelID,
                prompt: prompt,
                titleHint: liveDoc.title,
                fromVoice: false,
                switchToChatTab: false,
                revisionContext: context
            )
        } else {
            accepted = send(
                overrideText: prompt,
                attachContextChips: false,
                titleHint: liveDoc.title,
                fromVoice: false,
                revisionContext: context
            )
        }

        if !accepted {
            clearRevisionIfMatching(token: context.token)
            showToast("当前无法发起修订，请稍后重试", icon: "exclamationmark.circle", iconColor: .amberWarm)
        }
        return accepted
    }

    private func completeDocumentRevision(
        context: DocumentRevisionContext,
        replyLineID: UUID?,
        rawReply: String
    ) {
        let split = DocumentStreamSplitter.split(rawReply, isStreaming: false)
        guard let revised = split.completedDocs.first,
              revised.isComplete,
              !revised.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast(
                "Ultron 给出的是说明文字，未覆盖原文档",
                icon: "exclamationmark.circle",
                iconColor: .amberWarm,
                duration: 3.2
            )
            return
        }

        guard let currentDoc = documentStore.document(id: context.documentID) else { return }
        let currentFingerprint = DocumentStore.contentFingerprint(
            title: currentDoc.title,
            content: currentDoc.content
        )
        let hadConcurrentLocalEdit = (currentFingerprint != context.baseFingerprint)
        let summaryLabel = hadConcurrentLocalEdit
            ? "修订期间含本地修改 · \(context.instruction)"
            : context.instruction

        let updated: UltronDocument
        do {
            guard let result = try documentStore.tryUpdateContent(
                id: context.documentID,
                title: revised.title,
                kind: revised.kind,
                content: revised.content,
                summary: summaryLabel,
                recordVersion: true
            ) else { return }
            updated = result
        } catch let saveError as DocumentStore.DocumentSaveError {
            switch saveError {
            case .exceedsSizeLimit(_, let maxBytes):
                let maxKB = max(1, maxBytes / 1000)
                showToast(
                    "修订结果超出 \(maxKB) KB 同步上限，未覆盖原文档",
                    icon: "exclamationmark.triangle.fill",
                    iconColor: .amberWarm,
                    duration: 3.8
                )
            }
            return
        } catch {
            showToast("未能应用修订内容，原文档保持不变", icon: "exclamationmark.circle", iconColor: .amberWarm)
            return
        }

        if let replyLineID {
            revisionDocIDByLineID[replyLineID] = updated.id
        }
        Haptics.success()
        let updatedID = updated.id
        if updated.version == currentDoc.version {
            showToast("文档已是最新内容")
            return
        }
        if hadConcurrentLocalEdit {
            showToast(
                "文档在修订期间有本地修改，已将你的版本存入历史",
                icon: "exclamationmark.triangle.fill",
                iconColor: .amberWarm,
                duration: 5.5,
                actionTitle: "撤销"
            ) {
                if let reverted = documentStore.undoLastVersion(documentID: updatedID) {
                    showToast("已撤销并回到 v\(reverted.version)")
                }
            }
        } else {
            showToast(
                "已更新至 v\(updated.version)",
                icon: "checkmark.circle.fill",
                iconColor: .jade,
                duration: 4.5,
                actionTitle: "撤销"
            ) {
                if let reverted = documentStore.undoLastVersion(documentID: updatedID) {
                    showToast("已撤销并回到 v\(reverted.version)")
                }
            }
        }
    }

    private func createTaskFromDocumentLine(lineText: String, document: UltronDocument) {
        var cleaned = lineText.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["- [ ] ", "- [x] ", "- [X] ", "* [ ] ", "* [x] ", "- ", "* ", "• "] where cleaned.hasPrefix(prefix) {
            cleaned = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        guard !cleaned.isEmpty else { return }

        guard let created = taskStore.addTask(
            title: cleaned,
            note: "来自文档「\(document.title)」",
            status: .active,
            channelID: document.channelID ?? activeSessionID,
            channelName: document.channelName ?? activeChannelDisplayName,
            sourceLinePreview: document.title
        ) else { return }

        documentStore.linkToTask(documentID: document.id, taskID: created.id)
        Haptics.success()
        let docID = document.id
        showToast(
            "已加入任务",
            icon: "checkmark.circle.fill",
            iconColor: .jade,
            duration: 4.0,
            actionTitle: "撤销"
        ) {
            taskStore.remove(created.id)
            if documentStore.document(id: docID)?.linkedTaskID == created.id {
                documentStore.linkToTask(documentID: docID, taskID: nil)
            }
            showToast("已撤销刚才的任务")
        }
    }

    private func handleDeleteDocument(id: UUID, fallbackSourceMessageID: String? = nil) {
        _ = fallbackSourceMessageID
        documentStore.delete(id: id)
        if presentedDocument?.id == id {
            presentedDocument = nil
        }
        if presentedTaskThreadDocument?.id == id {
            presentedTaskThreadDocument = nil
        }
        if revisingDocumentID == id {
            clearActiveRevision()
        }
        if rejectedRevision?.documentID == id {
            rejectedRevision = nil
        }
        Haptics.soft()
        showToast("已删除文档")
    }

    private func promoteOrOpenAssistantLineDocument(_ line: Line, existingDoc: UltronDocument?) {
        if let existingDoc {
            openDocumentSheet(existingDoc)
            return
        }
        let assistantMemo = UltronMessageMemo.assistantPayload(
            for: line.id,
            text: line.text,
            isStreaming: false
        )
        if let completed = assistantMemo.split.completedDocs.first {
            promoteAssistantLineToDocument(line, draft: completed, openImmediately: true)
            return
        }
        if let candidate = assistantMemo.heuristicCandidate {
            promoteAssistantLineToDocument(line, draft: candidate, openImmediately: true)
            return
        }
        let cleanedBody = assistantMemo.split.prose.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedBody.isEmpty else { return }
        let kind: DocumentKind = (cleanedBody.contains("- [ ]") || cleanedBody.contains("- [x]"))
            ? .checklist
            : (cleanedBody.contains("```") ? .code : .note)
        let extracted = Self.extractTaskFromReply(cleanedBody, channelName: activeChannelDisplayName)
        let title = extracted.title.count <= 22 ? extracted.title : String(extracted.title.prefix(22))
        let draft = DocumentStreamSplitter.ExtractedDocDraft(
            title: title,
            kind: kind,
            content: cleanedBody,
            isComplete: true
        )
        promoteAssistantLineToDocument(line, draft: draft, openImmediately: true)
    }

    private func promoteAssistantLineToDocument(
        _ line: Line,
        draft: DocumentStreamSplitter.ExtractedDocDraft,
        openImmediately: Bool
    ) {
        let stableID = UltronMessageMemo.stableMessageID(sessionID: activeSessionID, text: line.text)
        let doc = documentStore.upsertFromMessage(
            title: draft.title,
            kind: draft.kind,
            content: draft.content,
            channelID: activeSessionID,
            channelName: activeChannelDisplayName,
            sourceMessageID: stableID
        )
        dismissedCandidateLineIDs.insert(line.id)
        Haptics.success()
        if openImmediately {
            openDocumentSheet(doc)
        } else {
            showToast("已收进协作文档")
        }
    }

    private func ingestCompletedDocuments(
        from line: Line,
        sessionID: String?,
        channelName: String?
    ) {
        guard !line.mine else { return }
        let split = UltronMessageMemo.assistantPayload(
            for: line.id,
            text: line.text,
            isStreaming: false
        ).split
        guard !split.completedDocs.isEmpty else { return }
        let stableID = UltronMessageMemo.stableMessageID(sessionID: sessionID, text: line.text)

        for (idx, draft) in split.completedDocs.enumerated() {
            _ = documentStore.ingestFromMessage(
                title: draft.title,
                kind: draft.kind,
                content: draft.content,
                channelID: sessionID,
                channelName: channelName,
                sourceMessageID: stableID,
                sourceIndex: idx
            )
        }
    }

    private func scheduleDocumentIngestion(
        for snapshotLines: [Line],
        sessionID: String?,
        channelName: String?
    ) {
        guard !isPreviewMode, !snapshotLines.isEmpty else { return }
        let capturedNamespace = resolvedCloudSyncNamespace(authenticated: live)
        let inputs = snapshotLines.map {
            UltronMessageMemo.HistoryIngestionInput(id: $0.id, mine: $0.mine, text: $0.text)
        }
        Task { @MainActor in
            let parsedItems = await Task.detached(priority: .utility) {
                UltronMessageMemo.extractHistoryDocuments(lines: inputs, sessionID: sessionID)
            }.value
            guard !Task.isCancelled, !parsedItems.isEmpty else { return }
            await documentStore.ensureLoaded()
            guard !Task.isCancelled,
                  live,
                  resolvedCloudSyncNamespace(authenticated: true) == capturedNamespace else { return }

            for item in parsedItems {
                if let revTitle = item.revisionRequestTitle {
                    if let existing = findMatchingDocument(title: revTitle, channelID: sessionID)
                        ?? item.completedDocs.first.flatMap({ findMatchingDocument(title: $0.title, channelID: sessionID) }) {
                        revisionDocIDByLineID[item.lineID] = existing.id
                    }
                    // Revision replies must never recreate or duplicate a deleted/renamed document from history.
                    continue
                }

                for (docIdx, draft) in item.completedDocs.enumerated() {
                    _ = documentStore.ingestFromMessage(
                        title: draft.title,
                        kind: draft.kind,
                        content: draft.content,
                        channelID: sessionID,
                        channelName: channelName,
                        sourceMessageID: item.stableID,
                        sourceIndex: docIdx
                    )
                }
            }
        }
    }

    private func ownedDocumentsForAssistantLine(_ line: Line, expectedCount: Int = 1) -> [UltronDocument] {
        guard !documentStore.documents.isEmpty else { return [] }
        let stableID = UltronMessageMemo.stableMessageID(sessionID: activeSessionID, text: line.text)
        if expectedCount > 0 {
            var matchedByKey: [UltronDocument] = []
            matchedByKey.reserveCapacity(expectedCount)
            for idx in 0..<expectedCount {
                if let doc = documentStore.document(forSourceKey: "\(stableID)#\(idx)") {
                    matchedByKey.append(doc)
                }
            }
            if !matchedByKey.isEmpty {
                return matchedByKey
            }
        }
        let byStable = documentStore.documents(forMessageID: stableID)
        if !byStable.isEmpty { return byStable }
        return documentStore.documents(forMessageID: line.id.uuidString)
    }

    private func linkedTasksForDocuments(_ docs: [UltronDocument]) -> [UltronTask] {
        guard !docs.isEmpty else { return [] }
        var seen = Set<UUID>()
        var matched: [UltronTask] = []
        for doc in docs {
            guard let taskID = doc.linkedTaskID, seen.insert(taskID).inserted else { continue }
            if let task = taskStore.tasks.first(where: { $0.id == taskID }) {
                matched.append(task)
            }
        }
        return matched
    }

    private func findMatchingDocument(title: String, channelID: String?) -> UltronDocument? {
        let key = Self.normalizeLookupKey(title)
        guard !key.isEmpty else { return nil }
        if let channelID, !channelID.isEmpty,
           let channelMatch = documentStore.documents(forChannelID: channelID).first(where: {
               Self.normalizeLookupKey($0.title) == key
           }) {
            return channelMatch
        }
        return documentStore.documents.first(where: { Self.normalizeLookupKey($0.title) == key })
    }

    private func resolveRevisionThreadHeader(
        for line: Line,
        request: UltronMessageMemo.ParsedRevisionRequest?,
        isStreaming: Bool
    ) -> RevisionThreadHeaderInfo? {
        if let mappedDocID = revisionDocIDByLineID[line.id],
           let doc = documentStore.document(id: mappedDocID) {
            let suffix = isStreaming ? "正在修订…" : "已更新至 v\(doc.version)"
            return RevisionThreadHeaderInfo(title: doc.title, statusSuffix: suffix, document: doc)
        }
        guard let request else { return nil }
        let matched = findMatchingDocument(title: request.title, channelID: activeSessionID)
        let title = matched?.title ?? request.title
        let suffix: String
        if isStreaming {
            suffix = "正在修订…"
        } else if let matched {
            suffix = "已更新至 v\(matched.version)"
        } else {
            suffix = "已更新至 v\(request.fromVersion + 1)"
        }
        return RevisionThreadHeaderInfo(title: title, statusSuffix: suffix, document: matched)
    }

    private func taskThreadStatusSuffix(for task: UltronTask?) -> String? {
        guard let task else { return nil }
        if task.status == .resolved {
            return "已完成"
        }
        if pendingInputTaskIDs.contains(task.id) {
            return "需要您输入"
        }
        if runningTaskIDs.contains(task.id) {
            return "进行中"
        }
        switch task.status {
        case .awaitingReview: return "需要您输入"
        case .resolved: return "已完成"
        case .active: return nil
        }
    }

    private func resolveTaskThreadHeader(
        for line: Line,
        request: UltronMessageMemo.ParsedTaskDispatch?
    ) -> TaskThreadHeaderInfo? {
        if let mappedTaskID = taskThreadIDByLineID[line.id],
           let task = taskStore.tasks.first(where: { $0.id == mappedTaskID }) {
            return TaskThreadHeaderInfo(
                title: task.trimmedTitle,
                statusSuffix: taskThreadStatusSuffix(for: task),
                task: task
            )
        }
        guard let request else { return nil }
        let key = Self.normalizeLookupKey(request.title)
        let channelMatch = taskStore.tasks.first(where: {
            $0.channelID == activeSessionID && Self.normalizeLookupKey($0.trimmedTitle) == key
        })
        let globalMatch = channelMatch ?? taskStore.tasks.first(where: {
            Self.normalizeLookupKey($0.trimmedTitle) == key
        })
        return TaskThreadHeaderInfo(
            title: globalMatch?.trimmedTitle ?? request.title,
            statusSuffix: taskThreadStatusSuffix(for: globalMatch),
            task: globalMatch
        )
    }

    private func executeReminderAction(_ action: AssistantAction, stateKey: String) {
        guard executingReminderActionKey == nil else { return }
        // 失败状态不持久化，允许重试。
        guard reminderActionStates.status(forKey: stateKey)?.shouldPersist != true else { return }
        Haptics.tap()
        executingReminderActionKey = stateKey
        Task { @MainActor in
            defer {
                if executingReminderActionKey == stateKey {
                    executingReminderActionKey = nil
                }
            }
            let nextStatus: AssistantActionStatus
            switch action.kind {
            case .createChannel(let title):
                enterPendingChannel(
                    PendingChannel(name: title, icon: "sparkles", tint: .vermilion, note: "", isPrimary: false)
                )
                nextStatus = .created
                Haptics.success()
            case .completeReminder(let title):
                switch await contextBridge.completeReminder(matchingTitle: title) {
                case .completed:
                    nextStatus = .completed
                    Haptics.success()
                case .notFound:
                    nextStatus = .notFound
                    Haptics.warning()
                case .noPermission:
                    nextStatus = .noPermission
                    Haptics.warning()
                case .failed:
                    nextStatus = .failed
                    Haptics.warning()
                }
            case .deleteReminder(let title):
                switch await contextBridge.deleteReminder(matchingTitle: title) {
                case .deleted:
                    nextStatus = .deleted
                    Haptics.success()
                case .notFound:
                    nextStatus = .notFound
                    Haptics.warning()
                case .noPermission:
                    nextStatus = .noPermission
                    Haptics.warning()
                case .failed:
                    nextStatus = .failed
                    Haptics.warning()
                }
            case .createReminder(let title, let dueDate, let hasDueTime):
                switch await contextBridge.createReminder(
                    title: title,
                    dueDate: dueDate,
                    includeTime: hasDueTime
                ) {
                case .created:
                    nextStatus = .created
                    Haptics.success()
                case .noPermission:
                    nextStatus = .noPermission
                    Haptics.warning()
                case .failed:
                    nextStatus = .failed
                    Haptics.warning()
                }
            }
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                reminderActionStates.setStatus(nextStatus, forKey: stateKey)
            }
        }
    }

    private func ignoreReminderAction(stateKey: String) {
        guard executingReminderActionKey != stateKey else { return }
        Haptics.soft()
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            reminderActionStates.setStatus(.ignored, forKey: stateKey)
        }
    }

    private func formattedCopyText(
        for line: Line,
        split: DocumentStreamSplitter.SplitResult
    ) -> String {
        let displayText = AssistantActions.extract(line.text).display
        guard split.hasAnyDocumentMarkup else { return displayText }
        var parts: [String] = []
        let cleanProse = split.prose.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanProse.isEmpty {
            parts.append(cleanProse)
        }
        for draft in split.completedDocs {
            parts.append("# \(draft.title)\n\n\(draft.content)")
        }
        return parts.isEmpty ? displayText : parts.joined(separator: "\n\n")
    }

    private static func normalizeLookupKey(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()
    }

    // MARK: - Authentik & Account Settings Operations

    private func performLogin() {
        guard !authBusy else { return }
        authBusy = true
        authStatus = ""

        Task {
            defer { authBusy = false }
            let previousNamespace = resolvedCloudSyncNamespace(authenticated: live)
            do {
                try await gateway.login()
                cancelActiveTurnIfNeeded(closeGateway: false)
                gateway.close()
                replySpeaker.stop()
                queueDrainTask?.cancel()
                queuedPrompts.removeAll()
                lines = []
                currentTitle = ChannelStore.primaryChannelName
                currentSessionDate = nil
                pendingRestoreSessionID = nil
                switchingToSessionID = nil
                syncTaskSessionID = nil
                pendingChannel = nil
                pendingTrashReload = false
                confirmedEmpty = false
                draft = ""
                draftsBySession.removeAll()
                let nextNamespace = resolvedCloudSyncNamespace(authenticated: true)
                if previousNamespace != nextNamespace {
                    history = []
                    trashHistory = []
                    hasLoadedTrash = false
                    lastSeenSessionUpdatedAt.removeAll()
                    lastSeenSessionCount.removeAll()
                    channels.clearAllUnread()
                    snapshotCache.purgeAll()
                    routineTask?.cancel()
                    routineTask = nil
                    routineStore.reset()
                }
                live = true
                documentStore.switchNamespace(nextNamespace)
                cloudSync.configureNamespace(nextNamespace)
                settings = false
                showHistory = false
                channelInstructionsTarget = nil
                channelCustomizeTarget = nil
                presentedDocument = nil
                clearActiveRevision()
                rejectedRevision = nil
                isShowingChannelHome = false
                presentedWorkspace = nil
                presentedTaskThread = nil
                presentedTaskThreadDocument = nil
                clearActiveDispatchedTask()
                taskPreResolveStatus.removeAll()
                pendingSheetHandoff = nil
                revisionDocIDByLineID.removeAll()
                taskThreadIDByLineID.removeAll()
                dismissedCandidateLineIDs.removeAll()
                drawerMotion.reset()
                timestampReveal.reset()
                rowFrameRegistry.clear()
                cachedFollowUpLineID = nil
                cachedFollowUpChips = []
                needsSync = false
                silentRetryPending = false
                silentRetrySessionID = nil
                lastFailedNewChatDraft = nil
                syncState = .idle
                pendingUserLineID = nil
                acknowledgedUserLineID = nil
                activeApprovalNotice = nil
                activeReplyQuote = nil
                longPressTarget = nil
                selectableTextItem = nil
                expandedLineageLineIDs.removeAll()
                expandedContextLineIDs.removeAll()
                newReplyDividerBeforeLineID = nil
                pendingNewReplyDividerForSessionID = nil
                attachLocalSchedule = false
                attachPersonalMemory = false
                capabilitiesSheet = nil
                capabilitiesShortcutsInitialExpanded = false
                contextPreviewTarget = nil
                pendingMemoryCandidate = nil
                pendingMemoryCandidateSourceSnippet = nil
                sessionToneOverride = nil
                isEveningUnloadMode = false
                draftUsedVoiceCapture = false
                cancelPendingHoldToTalk()
                if isVoiceActive { voiceEngine.cancel() }
                resetScrollIndicators()
                Haptics.success()
                isComposingInUnboundPrimaryChannel = (channels.primaryProfile() == nil)
                Task {
                    await performCloudSyncPullAndReconcile()
                    guard live,
                          activeSessionID == nil,
                          pendingChannel == nil,
                          !isSending,
                          !syncState.isSyncing else { return }
                    if let targetID = resolveColdLaunchSessionID(cachedHistory: history) {
                        isComposingInUnboundPrimaryChannel = false
                        pendingRestoreSessionID = targetID
                        restore(targetID)
                    } else {
                        isComposingInUnboundPrimaryChannel = (channels.primaryProfile() == nil)
                        loadHistory(silent: true)
                    }
                }
            } catch GateError.mtlsNotConfigured {
                authStatus = MTLSConfigStore.load().requireClientCertificate
                    ? "请先在上方填写合法 HTTPS 端点并导入 .p12 客户端证书（或关闭强制 mTLS），再完成 Authentik 登录。"
                    : "请先在上方填写合法 HTTPS 端点，再完成 Authentik 登录。"
            } catch GateError.cancelled {
                authStatus = "已取消 Authentik 登录。"
            } catch {
                authStatus = "未完成登录，请先确认 HTTPS 连接与证书配置就绪并检查钥匙串权限。"
            }
        }
    }

    private func performForget() {
        cancelActiveTurnIfNeeded(closeGateway: false)
        if gateway.forget() {
            syncGeneration += 1
            poll?.cancel()
            syncTask?.cancel()
            syncTask = nil
            syncTaskSessionID = nil
            queueDrainTask?.cancel()
            replySpeaker.stop()
            historyTaskGeneration += 1
            let oldHistory = historyTask
            historyTask = nil
            historyLoading = false
            historyIsSilent = false
            pendingTrashReload = false
            oldHistory?.cancel()
            cleanupHistoryTask = oldHistory
            history = []
            trashHistory = []
            hasLoadedTrash = false
            lastSeenSessionUpdatedAt.removeAll()
            lastSeenSessionCount.removeAll()
            channels.clearAllUnread()
            snapshotCache.purgeAll()
            documentStore.resetForLogout()
            cloudSync.reset()
            routineTask?.cancel()
            routineTask = nil
            routineStore.reset()
            pendingDeepLink = nil
            pendingDeepLinkNeedsRoutineRefresh = false
            needsSync = false
            pendingSync = false
            silentRetryPending = false
            silentRetrySessionID = nil
            lastFailedNewChatDraft = nil
            pendingChoice = nil
            live = false
            lines = []
            currentTitle = nil
            currentSessionDate = nil
            pendingRestoreSessionID = nil
            switchingToSessionID = nil
            pendingChannel = nil
            isComposingInUnboundPrimaryChannel = false
            confirmedEmpty = false
            draft = ""
            draftsBySession.removeAll()
            syncState = .idle
            pendingUserLineID = nil
            acknowledgedUserLineID = nil
            activeApprovalNotice = nil
            pendingServerRequests = []
            isSubmittingServerRequestID = nil
            clearAllClarifyTransientState()
            activeReplyQuote = nil
            longPressTarget = nil
            selectableTextItem = nil
            reactionStore.clearAll()
            queuedPrompts.removeAll()
            expandedLineageLineIDs.removeAll()
            expandedContextLineIDs.removeAll()
            newReplyDividerBeforeLineID = nil
            pendingNewReplyDividerForSessionID = nil
            cachedFollowUpLineID = nil
            cachedFollowUpChips = []
            rowFrameRegistry.clear()
            attachLocalSchedule = false
            attachPersonalMemory = false
            capabilitiesSheet = nil
            capabilitiesShortcutsInitialExpanded = false
            contextPreviewTarget = nil
            pendingMemoryCandidate = nil
            pendingMemoryCandidateSourceSnippet = nil
            sessionToneOverride = nil
            taskDraft = ""
            isEveningUnloadMode = false
            draftUsedVoiceCapture = false
            cancelPendingHoldToTalk()
            if isVoiceActive { voiceEngine.cancel() }
            clearTabTransitionVisibility()
            selectedTab = .chat
            dockCollapsedByScroll = false
            showHistory = false
            channelInstructionsTarget = nil
            channelCustomizeTarget = nil
            presentedDocument = nil
            clearActiveRevision()
            rejectedRevision = nil
            isShowingChannelHome = false
            presentedWorkspace = nil
            presentedTaskThread = nil
            presentedTaskThreadDocument = nil
            clearActiveDispatchedTask()
            taskPreResolveStatus.removeAll()
            pendingSheetHandoff = nil
            revisionDocIDByLineID.removeAll()
            taskThreadIDByLineID.removeAll()
            dismissedCandidateLineIDs.removeAll()
            UserDefaults.standard.removeObject(forKey: Self.deletedDocMessageIDsKey)
            drawerMotion.reset()
            timestampReveal.reset()
            resetScrollIndicators()
            settings = false
            showToast("已清除本机登录与缓存")
        } else {
            authStatus = "无法移除本机凭据。"
        }
    }
}

// MARK: - Isolated On-Device Voice Leaf Views (Zero Home.body Invalidation During Capture)

private struct VoiceLiveWaveformLeaf: View {
    @ObservedObject var engine: VoiceCaptureEngine
    let palette: UltronPalette

    var body: some View {
        VoiceWaveformBarsView(
            level: engine.audioLevel,
            active: engine.isListening,
            palette: palette
        )
    }
}

private struct VoiceLiveElapsedLeaf: View {
    @ObservedObject var engine: VoiceCaptureEngine
    let palette: UltronPalette

    var body: some View {
        Text(engine.formattedElapsed)
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(palette.secondaryInk)
            .contentTransition(.numericText(value: Double(engine.elapsedSeconds)))
    }
}

private struct VoiceLiveMeterCapsuleLeaf: View {
    @ObservedObject var engine: VoiceCaptureEngine
    let palette: UltronPalette

    var body: some View {
        HStack(spacing: 10) {
            VoiceWaveformBarsView(
                level: engine.audioLevel,
                active: engine.isListening,
                palette: palette
            )

            Text(engine.formattedElapsed)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(palette.secondaryInk)
                .contentTransition(.numericText(value: Double(engine.elapsedSeconds)))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6.5)
        .background(palette.surfaceSoft.opacity(palette.isDark ? 0.55 : 0.75), in: Capsule())
    }
}

// MARK: - On-Device Voice Waveform Bars (5 Breathing Vermilion / Ink Bars)

private struct VoiceWaveformBarsView: View {
    let level: CGFloat
    let active: Bool
    let palette: UltronPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let weights: [CGFloat] = [0.46, 0.80, 1.00, 0.84, 0.50]
    private static let phaseOffsets: [Double] = [0.0, 0.85, 1.70, 2.55, 3.40]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !active || reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let clamped = max(0.08, min(1.0, level))

            HStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { idx in
                    let weight = Self.weights[idx]
                    let modulation: CGFloat = (active && !reduceMotion)
                        ? CGFloat(0.74 + 0.26 * sin(t * 6.8 + Self.phaseOffsets[idx]))
                        : 1.0
                    let barHeight = max(5, min(22, 5 + 17 * clamped * weight * modulation))
                    let barColor: Color = (idx == 1 || idx == 2 || idx == 3)
                        ? Color.vermilion
                        : palette.ink.opacity(palette.isDark ? 0.72 : 0.62)

                    Capsule()
                        .fill(barColor)
                        .frame(width: 3.5, height: barHeight)
                }
            }
            .frame(height: 22)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Minimalist Native VPS Workspace Sheet (Bottom-Right [💻] Action)

private struct VPSWorkspaceSheet: View {
    let live: Bool
    let configured: Bool
    let endpointHost: String
    let latencyMs: Int?
    let isSending: Bool
    let activeChannelName: String
    let activeChannelDocCount: Int
    @ObservedObject var cloudSync: CloudSyncEngine
    let palette: UltronPalette
    let onProbeConnection: () async throws -> Int
    let onSyncNow: () -> Void
    let onOpenSettings: () -> Void
    let onCreateChannel: () -> Void
    let onCreateDocument: () -> Void
    let onStartMorningBrief: () -> Void
    let onOpenChannelHome: () -> Void
    let onOpenCapabilities: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var probing = false
    @State private var measuredLatencyMs: Int? = nil
    @State private var probeErrorText: String? = nil

    private var effectiveLatencyMs: Int? {
        measuredLatencyMs ?? latencyMs
    }

    private var connectionDetailText: String {
        if probing {
            return "\(endpointHost) · 正在测速…"
        }
        if let probeErrorText, !probeErrorText.isEmpty {
            return probeErrorText
        }
        if live {
            if let ms = effectiveLatencyMs {
                return "\(endpointHost) · 直连正常 · \(ms) ms"
            }
            return "\(endpointHost) · 已直连"
        }
        if configured {
            return "\(endpointHost) · 未连接，请检查凭据或网络"
        }
        return "尚未配置私网 Hermes 端点"
    }

    private var cloudSyncHeadline: String {
        if cloudSync.revision > 0, case .synced = cloudSync.status, !cloudSync.hasPendingChanges {
            return "\(cloudSync.statusSummary) · r\(cloudSync.revision)"
        }
        return cloudSync.statusSummary
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "laptopcomputer")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(palette.ink)
                        Text("VPS 工作台")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(palette.ink)
                    }

                    Spacer(minLength: 8)

                    Button {
                        Haptics.soft()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.secondaryInk)
                            .frame(width: 30, height: 30)
                            .background(palette.surfaceSoft, in: Circle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.92))
                    .accessibilityLabel("关闭工作台")
                }
                .padding(.top, 4)

                // Status & Cloud Sync (Borderless flat rows)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center, spacing: 12) {
                        Circle()
                            .fill(live ? Color.jade : palette.tertiaryInk.opacity(0.6))
                            .frame(width: 8, height: 8)

                        VStack(alignment: .leading, spacing: 2.5) {
                            Text("私网 VPS（Hermes）直连")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.ink)
                            Text(verbatim: connectionDetailText)
                                .font(.caption)
                                .foregroundStyle(probeErrorText != nil ? Color.amberWarm : palette.secondaryInk)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if live {
                            Button {
                                runConnectionProbe()
                            } label: {
                                Group {
                                    if probing {
                                        ProgressView()
                                            .controlSize(.mini)
                                            .frame(minWidth: 40)
                                    } else {
                                        Text("测速")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(palette.ink)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(palette.surfaceSoft, in: Capsule())
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.94))
                            .disabled(probing)
                            .accessibilityLabel("测试私网 VPS 直连延迟")
                        } else {
                            Button {
                                Haptics.tap()
                                onOpenSettings()
                            } label: {
                                Text("去连接")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.composerActionForeground)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(palette.composerActionFill, in: Capsule())
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.94))
                        }
                    }
                    .padding(.vertical, 13)

                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 0.5)

                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: cloudSync.status == .offline ? "icloud.slash" : "icloud")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(cloudSync.status == .offline ? Color.amberWarm : palette.secondaryInk)
                            .frame(width: 16)

                        VStack(alignment: .leading, spacing: 2.5) {
                            Text(verbatim: cloudSyncHeadline)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.ink)
                            Text("Google Drive 每日加密备份 · VPS 自动归档")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Button {
                            Haptics.tap()
                            onSyncNow()
                        } label: {
                            Group {
                                if cloudSync.status == .syncing {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .frame(minWidth: 48)
                                } else {
                                    Text("立即同步")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(live ? palette.ink : palette.tertiaryInk)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(palette.surfaceSoft, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.94))
                        .disabled(!live || cloudSync.status == .syncing)
                    }
                    .padding(.vertical, 13)
                }

                // Minimalist borderless quick actions list
                VStack(alignment: .leading, spacing: 4) {
                    Text("快捷动作")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.bottom, 4)

                    workspaceActionRow(
                        icon: "folder.badge.plus",
                        title: "新建频道",
                        subtitle: "为独立主题建立专属对话与指令",
                        disabled: isSending || !live,
                        action: onCreateChannel
                    )
                    hairlineDivider
                    workspaceActionRow(
                        icon: "doc.badge.plus",
                        title: "新建协作文档",
                        subtitle: "在「\(activeChannelName)」中新建可勾选文档",
                        disabled: false,
                        action: onCreateDocument
                    )
                    hairlineDivider
                    workspaceActionRow(
                        icon: "sparkles",
                        title: "生成今日晨报",
                        subtitle: "结合本机日程与偏好梳理今日重点",
                        disabled: isSending || !live,
                        action: onStartMorningBrief
                    )
                    hairlineDivider
                    workspaceActionRow(
                        icon: "square.grid.2x2",
                        title: "打开频道主页",
                        subtitle: activeChannelDocCount > 0
                            ? "\(activeChannelName) · \(activeChannelDocCount) 份协作文档"
                            : "查看「\(activeChannelName)」任务与文档",
                        disabled: false,
                        action: onOpenChannelHome
                    )
                    hairlineDivider
                    workspaceActionRow(
                        icon: "slider.horizontal.3",
                        title: "端侧能力与权限",
                        subtitle: "管理日历、提醒、健康与语音听写边界",
                        disabled: false,
                        action: onOpenCapabilities
                    )
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .background(palette.paper.ignoresSafeArea())
        .modifier(UltronSheetCornerModifier())
        #if os(iOS)
        .presentationDetents([.fraction(0.66), .large])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: 420, idealWidth: 460, minHeight: 460, idealHeight: 540)
        #endif
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(palette.hairline)
            .frame(height: 0.5)
            .padding(.leading, 32)
    }

    private func workspaceActionRow(
        icon: String,
        title: String,
        subtitle: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15.5, weight: .regular))
                    .foregroundStyle(disabled ? palette.tertiaryInk : palette.ink)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(disabled ? palette.tertiaryInk : palette.ink)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.tertiaryInk)
            }
            .padding(.vertical, 12.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
    }

    private func runConnectionProbe() {
        guard !probing else { return }
        Haptics.soft()
        probing = true
        probeErrorText = nil
        Task {
            do {
                let ms = try await onProbeConnection()
                measuredLatencyMs = ms
                Haptics.success()
            } catch {
                probeErrorText = "测速失败，请检查网络连接"
                Haptics.warning()
            }
            probing = false
        }
    }
}

// MARK: - Scroll Geometry Tracker (iOS 18+ / macOS 15+ Precision, iOS 17 Fallback)

private struct ScrollBottomTracker: ViewModifier {
    let hasLines: Bool
    let onUpdate: (ScrollBottomMetrics) -> Void
    let onUserDragChange: (Bool) -> Void
    let onScrollPhaseActiveChange: (Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content
                .onScrollGeometryChange(for: ScrollBottomMetrics.self) { geo in
                    let normalizedTop = max(0, geo.contentOffset.y + geo.contentInsets.top)
                    let bottomEdgeOfSafeViewport = geo.visibleRect.maxY - geo.contentInsets.bottom
                    let distance = max(0, geo.contentSize.height - bottomEdgeOfSafeViewport)
                    let safeViewportHeight = max(0, geo.containerSize.height)
                    let canScroll = geo.contentSize.height > (safeViewportHeight + 8)
                    return ScrollBottomMetrics(
                        offsetYBucket: Int(normalizedTop / 4) * 4,
                        distanceBucket: Int(distance / 8) * 8,
                        safeViewportBucket: Int(safeViewportHeight / 8) * 8,
                        isNearBottom: distance <= 32,
                        isFarFromBottom: distance > 80,
                        canScroll: canScroll
                    )
                } action: { _, metrics in
                    guard hasLines else { return }
                    onUpdate(metrics)
                }
                .onScrollPhaseChange { _, newPhase in
                    onUserDragChange(newPhase == .interacting)
                    onScrollPhaseActiveChange(newPhase == .interacting || newPhase == .decelerating)
                }
        } else {
            content
        }
    }
}

// MARK: - Bottom Size-Change Scroll Anchor (iOS 18+ / macOS 15+)

private struct BottomScrollAnchorModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                // 消息不满一屏时从顶部往下排，和 Duet 一致；贴底会让短对话悬在半空，数据到达时锚点切换还可能把内容推出可视区。
                .defaultScrollAnchor(.top, for: .alignment)
        } else {
            content
        }
    }
}

// MARK: - Isolated Drawer Motion Leaf Views (Zero Home.body Invalidation + Zero Steady-State Offscreen Mask/Shadow)

private struct DrawerSidebarContainerView<HeaderGesture: Gesture, Content: View>: View {
    let drawerMotion: DrawerMotionModel
    let showHistory: Bool
    let live: Bool
    let drawerWidth: CGFloat
    let reduceMotion: Bool
    let headerCloseGesture: HeaderGesture
    @ViewBuilder let content: () -> Content

    var body: some View {
        let rawOffset = (showHistory ? drawerWidth : 0) + drawerMotion.dragOffset
        let drawerOffset = min(drawerWidth, max(0, rawOffset))
        let progress = drawerWidth > 0 ? drawerOffset / drawerWidth : 0
        let drawerActive = showHistory || progress > 0.002

        if live && drawerActive {
            content()
                .frame(width: drawerWidth)
                .offset(x: reduceMotion ? 0 : (-drawerWidth * 0.24 * (1 - progress)))
                .opacity(0.35 + 0.65 * progress)
                .allowsHitTesting(showHistory && !drawerMotion.isDragging)
                .accessibilityHidden(!showHistory)
                .simultaneousGesture(headerCloseGesture)
        }
    }
}

private struct DrawerDimScrimOverlayView<CloseGesture: Gesture>: View {
    let drawerMotion: DrawerMotionModel
    let showHistory: Bool
    let drawerWidth: CGFloat
    let cardRadius: CGFloat
    let palette: UltronPalette
    let reduceMotion: Bool
    let onTap: () -> Void
    let legacyCloseGesture: CloseGesture

    var body: some View {
        let rawOffset = (showHistory ? drawerWidth : 0) + drawerMotion.dragOffset
        let drawerOffset = min(drawerWidth, max(0, rawOffset))
        let progress = drawerWidth > 0 ? drawerOffset / drawerWidth : 0

        RoundedRectangle(cornerRadius: progress > 0.001 ? cardRadius : 0, style: .continuous)
            .fill(Color.black.opacity((palette.isDark ? 0.45 : 0.60) * progress))
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .allowsHitTesting(showHistory)
            .accessibilityHidden(!showHistory)
            .accessibilityLabel("关闭频道列表")
            .accessibilityAddTraits(.isButton)
            .onTapGesture(perform: onTap)
            .modifier(LegacyCloseDrawerScrimModifier(closeGesture: legacyCloseGesture))
    }
}

/// Everything outside the card's rounded corners. Painting the plane colour over the
/// corners rounds the whole conversation without an offscreen mask on the scroll view.
private struct CardCornerCutout: Shape {
    var radius: CGFloat
    /// Margin around the card that also counts as "outside", so a mask can keep its shadow.
    var outset: CGFloat = 0

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addPath(Path(roundedRect: rect.insetBy(dx: outset, dy: outset), cornerRadius: radius, style: .continuous))
        return path
    }
}

private struct DrawerMainStageTransformModifier: ViewModifier {
    let drawerMotion: DrawerMotionModel
    let showHistory: Bool
    let drawerWidth: CGFloat
    let cardRadius: CGFloat
    let palette: UltronPalette
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let rawOffset = (showHistory ? drawerWidth : 0) + drawerMotion.dragOffset
        let drawerOffset = min(drawerWidth, max(0, rawOffset))
        let progress = drawerWidth > 0 ? drawerOffset / drawerWidth : 0
        let isTransformed = progress > 0.001
        // The card keeps the screen's radius for the whole travel, so it reads as a
        // separate front layer from the first point of movement.
        let radius: CGFloat = isTransformed ? cardRadius : 0

        // Single structural branch preserves `mainStage` identity across drawer open/close.
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(palette.paper)
                    .ignoresSafeArea()
            }
            .overlay {
                if isTransformed {
                    CardCornerCutout(radius: radius)
                        .fill(palette.drawerPlane, style: FillStyle(eoFill: true))
                        .overlay {
                            if palette.isDark {
                                RoundedRectangle(cornerRadius: radius, style: .continuous)
                                    .stroke(Color.white.opacity(0.10 * progress), lineWidth: 0.7)
                            }
                        }
                        .ignoresSafeArea()
                        .allowsHitTesting(false)

                    // Drawn after the cutout so the shadow stays unbroken around the corners.
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(Color.black)
                        .shadow(color: Color.black.opacity((palette.isDark ? 0.60 : 0.22) * progress), radius: 24, x: -6)
                        .mask {
                            CardCornerCutout(radius: radius, outset: 80)
                                .fill(style: FillStyle(eoFill: true))
                                .padding(-80)
                        }
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
            }
            // The card also recedes slightly, leaving the plane visible above and below it.
            .scaleEffect(reduceMotion ? 1 : 1 - 0.04 * progress, anchor: .leading)
            .offset(x: drawerOffset)
            .animation(
                drawerMotion.isDragging
                    ? nil
                    : UltronMotion.resolve(UltronMotion.drawer, reduceMotion: reduceMotion),
                value: showHistory
            )
    }
}

// MARK: - Full-Screen Swipe Drawer Gesture (iOS 18+ Native UIPan + iOS 17/macOS Fallback)

private struct DrawerStagePanModifier<LegacyGesture: Gesture>: ViewModifier {
    let canOpen: Bool
    let isOpen: Bool
    let restrictToLeftEdge: Bool
    let timestampReveal: TimestampRevealModel
    let onBegan: () -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: (_ translationX: CGFloat, _ velocityX: CGFloat) -> Void
    let onCancelled: () -> Void
    let legacyOpenGesture: LegacyGesture

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            content
                .gesture(
                    FullScreenDrawerPanGesture(
                        canOpen: canOpen,
                        isOpen: isOpen,
                        restrictToLeftEdge: restrictToLeftEdge,
                        timestampReveal: timestampReveal,
                        onBegan: onBegan,
                        onChanged: onChanged,
                        onEnded: onEnded,
                        onCancelled: onCancelled
                    )
                )
        } else {
            content.simultaneousGesture(legacyOpenGesture)
        }
        #else
        content.simultaneousGesture(legacyOpenGesture)
        #endif
    }
}

private struct LegacyCloseDrawerScrimModifier<CloseGesture: Gesture>: ViewModifier {
    let closeGesture: CloseGesture

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            // iOS 18+ FullScreenDrawerPanGesture on the Main Stage handles both opening and closing drags smoothly.
            content
        } else {
            content.gesture(closeGesture)
        }
        #else
        content.gesture(closeGesture)
        #endif
    }
}

#if os(iOS)
@available(iOS 18.0, *)
private struct FullScreenDrawerPanGesture: UIGestureRecognizerRepresentable {
    var canOpen: Bool
    var isOpen: Bool
    var restrictToLeftEdge: Bool
    var timestampReveal: TimestampRevealModel
    var onBegan: () -> Void
    var onChanged: (CGFloat) -> Void
    var onEnded: (_ translationX: CGFloat, _ velocityX: CGFloat) -> Void
    var onCancelled: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.canOpen = canOpen
        context.coordinator.isOpen = isOpen
        context.coordinator.restrictToLeftEdge = restrictToLeftEdge
        context.coordinator.timestampReveal = timestampReveal
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let referenceView = recognizer.view?.window ?? recognizer.view?.superview ?? recognizer.view
        let translationX = recognizer.translation(in: referenceView).x
        switch recognizer.state {
        case .began:
            onBegan()
            onChanged(translationX)
        case .changed:
            onChanged(translationX)
        case .ended:
            let velocityX = recognizer.velocity(in: referenceView).x
            onEnded(translationX, velocityX)
        case .cancelled, .failed:
            onCancelled()
        default:
            break
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canOpen = false
        var isOpen = false
        var restrictToLeftEdge = false
        weak var timestampReveal: TimestampRevealModel?

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else { return false }

            if timestampReveal?.isDragging == true {
                return false
            }

            let referenceView = view.window ?? view.superview ?? view
            let velocity = pan.velocity(in: referenceView)
            let translation = pan.translation(in: referenceView)
            let vx = velocity.x
            let vy = velocity.y
            let dx = translation.x
            let dy = translation.y

            if !isOpen {
                guard canOpen else { return false }

                let loc = pan.location(in: view)
                if restrictToLeftEdge && loc.x > 36 {
                    return false
                }
                let safeBottom = max(140, view.bounds.height - 76)
                guard loc.y >= 54 && loc.y <= safeBottom else { return false }

                let velocityDominant = vx > 24 && abs(vx) > abs(vy) * 1.35
                let translationDominant = dx > 12 && abs(dx) > abs(dy) * 1.35
                guard velocityDominant || translationDominant else { return false }

                // Yield to horizontally scrollable code blocks / tables / filter bars when they still have content scrolled left.
                if let hit = view.hitTest(loc, with: nil) {
                    var cursor: UIView? = hit
                    while let current = cursor {
                        if let scrollView = current as? UIScrollView,
                           scrollView.isScrollEnabled,
                           scrollView.contentSize.width > scrollView.bounds.width + 2 {
                            let minOffsetX = -scrollView.adjustedContentInset.left
                            if scrollView.contentOffset.x > minOffsetX + 2 {
                                return false
                            }
                        }
                        cursor = current.superview
                    }
                }
                return true
            } else {
                let velocityDominant = vx < -20 && abs(vx) > abs(vy) * 1.2
                let translationDominant = dx < -10 && abs(dx) > abs(dy) * 1.2
                return velocityDominant || translationDominant
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard let sv = otherGestureRecognizer.view as? UIScrollView,
                  !(sv is UITextView),
                  otherGestureRecognizer === sv.panGestureRecognizer else {
                return false
            }
            return sv.contentSize.width <= sv.bounds.width + 2
        }
    }
}
#endif

// MARK: - Unified List-Level Conversation Horizontal Pan (Left: Timestamp Reveal, Right: Hit-Tested Quote Reply)

private struct RowFrameObserver: View {
    let lineID: UUID
    let registry: MessageRowFrameRegistry

    var body: some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            Color.clear
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { rect in
                    registry.setFrame(rect, for: lineID)
                }
                .onDisappear {
                    registry.removeFrame(for: lineID)
                }
        } else {
            GeometryReader { geo in
                let rect = geo.frame(in: .global)
                Color.clear
                    .onAppear { registry.setFrame(rect, for: lineID) }
                    .onChange(of: rect) { _, next in registry.setFrame(next, for: lineID) }
                    .onDisappear { registry.removeFrame(for: lineID) }
            }
        }
    }
}

/// 右滑引用：只有被划的那一行会动。
private struct QuoteSwipeRow: ViewModifier {
    let lineID: UUID
    let reveal: TimestampRevealModel
    let palette: UltronPalette

    private var quoteTriggerThreshold: CGFloat { 46 }

    func body(content: Content) -> some View {
        let isQuoteTarget = (reveal.quoteLineID == lineID)
        let quoteOffset = isQuoteTarget ? reveal.quoteOffset : 0
        let quoteProgress = min(1.0, max(0.0, quoteOffset / quoteTriggerThreshold))
        let crossed = isQuoteTarget && reveal.quoteDidCrossThreshold

        ZStack(alignment: .leading) {
            // Pre-mounted quote reply indicator (zero tree insertion/removal during swipe)
            Image(systemName: "arrowshape.turn.up.left.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(crossed ? Color.vermilion : palette.secondaryInk)
                .frame(width: 30, height: 30)
                .background(
                    crossed ? palette.vermilionWash : palette.surfaceSoft,
                    in: Circle()
                )
                .overlay(
                    Circle()
                        .stroke(
                            crossed ? Color.vermilion.opacity(0.35) : palette.hairline,
                            lineWidth: 0.7
                        )
                )
                .scaleEffect(0.65 + 0.35 * quoteProgress)
                .opacity(quoteOffset > 2 ? Double(quoteProgress) : 0)
                .offset(x: min(10, quoteOffset * 0.22))
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            content
                .offset(x: quoteOffset)
        }
    }
}

/// 左滑看时间：整列消息一起左移，逐帧只有这一层刷新。
private struct SwipeRevealOffset: ViewModifier {
    let reveal: TimestampRevealModel

    func body(content: Content) -> some View {
        content.offset(x: -reveal.offset)
    }
}

/// 左滑时在气泡右侧露出发送时间。
private struct SwipeTimeLabel: ViewModifier {
    let text: String?
    let shift: CGFloat
    let reveal: TimestampRevealModel
    let palette: UltronPalette

    func body(content: Content) -> some View {
        let showing = reveal.isRevealing
        content
            .frame(maxWidth: showing ? .infinity : nil, alignment: .leading)
            .overlay(alignment: .trailing) {
                if let text {
                    Text(verbatim: text)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .frame(width: 44, alignment: .trailing)
                        .offset(x: shift)
                        .opacity(showing ? 1 : 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

private struct ConversationHorizontalPanModifier: ViewModifier {
    let enabled: Bool
    let reveal: TimestampRevealModel
    let drawerMotion: DrawerMotionModel
    let frameRegistry: MessageRowFrameRegistry
    let reduceMotion: Bool
    let onQuoteLineID: (UUID) -> Void

    @State private var fallbackMode: FallbackHorizontalMode = .none
    @State private var fallbackRejected = false

    private enum FallbackHorizontalMode {
        case none
        case timestampReveal
        case quote(UUID)
    }

    private static let quoteTriggerThreshold: CGFloat = 46

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            content
                .gesture(
                    ConversationHorizontalPanGesture(
                        enabled: enabled,
                        reveal: reveal,
                        drawerMotion: drawerMotion,
                        frameRegistry: frameRegistry,
                        reduceMotion: reduceMotion,
                        onQuoteLineID: onQuoteLineID
                    )
                )
        } else {
            content.simultaneousGesture(fallbackGesture)
        }
        #else
        content.simultaneousGesture(fallbackGesture)
        #endif
    }

    private var fallbackGesture: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { value in
                guard enabled && !drawerMotion.isDragging else { return }
                let dx = value.translation.width
                let dy = value.translation.height

                if case .none = fallbackMode {
                    if fallbackRejected { return }
                    if abs(dy) > 8 && abs(dx) <= abs(dy) * 1.6 {
                        fallbackRejected = true
                        return
                    }
                    if dx < -12 && abs(dx) > abs(dy) * 1.6 {
                        fallbackMode = .timestampReveal
                        reveal.isDragging = true
                        reveal.isRevealing = true
                    } else if dx > 12 && abs(dx) > abs(dy) * 1.6 {
                        guard value.startLocation.x > 36,
                              let hitID = frameRegistry.hitTestLineID(atGlobalPoint: value.startLocation) else {
                            fallbackRejected = true
                            return
                        }
                        fallbackMode = .quote(hitID)
                        reveal.isDragging = true
                        reveal.quoteLineID = hitID
                    } else {
                        return
                    }
                }

                switch fallbackMode {
                case .none:
                    break
                case .timestampReveal:
                    let raw = max(0, -dx - 10) * 0.72
                    reveal.offset = min(56, raw)
                case .quote(let lineID):
                    let raw = max(0, dx - 10) * 0.78
                    let damped = raw <= 54 ? raw : 54 + (raw - 54) * 0.22
                    let clamped = min(68, damped)
                    reveal.quoteLineID = lineID
                    reveal.quoteOffset = clamped
                    let crossed = clamped >= Self.quoteTriggerThreshold
                    if crossed && !reveal.quoteDidCrossThreshold {
                        reveal.quoteDidCrossThreshold = true
                        Haptics.soft()
                    } else if !crossed && reveal.quoteDidCrossThreshold {
                        reveal.quoteDidCrossThreshold = false
                    }
                }
            }
            .onEnded { _ in
                let mode = fallbackMode
                fallbackMode = .none
                fallbackRejected = false
                switch mode {
                case .none:
                    break
                case .timestampReveal:
                    reveal.reset(animated: true, reduceMotion: reduceMotion)
                case .quote(let lineID):
                    let shouldTrigger = reveal.quoteOffset >= Self.quoteTriggerThreshold
                    reveal.reset(animated: true, reduceMotion: reduceMotion)
                    if shouldTrigger {
                        onQuoteLineID(lineID)
                    }
                }
            }
    }
}

#if os(iOS)
@available(iOS 18.0, *)
private struct ConversationHorizontalPanGesture: UIGestureRecognizerRepresentable {
    var enabled: Bool
    var reveal: TimestampRevealModel
    var drawerMotion: DrawerMotionModel
    var frameRegistry: MessageRowFrameRegistry
    var reduceMotion: Bool
    var onQuoteLineID: (UUID) -> Void

    private static let quoteTriggerThreshold: CGFloat = 46

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.drawerMotion = drawerMotion
        context.coordinator.frameRegistry = frameRegistry
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let referenceView = recognizer.view?.window ?? recognizer.view?.superview ?? recognizer.view
        // 从识别成功处起算，否则一开始会跳一下。
        if recognizer.state == .began {
            recognizer.setTranslation(.zero, in: referenceView)
        }
        let dx = recognizer.translation(in: referenceView).x
        let mode = context.coordinator.activeMode

        switch recognizer.state {
        case .began, .changed:
            switch mode {
            case .none:
                break
            case .timestampReveal:
                if !reveal.isRevealing {
                    reveal.isDragging = true
                    reveal.isRevealing = true
                }
                let raw = max(0, -dx) * 0.75
                let clamped = raw <= 52 ? raw : 52 + (raw - 52) * 0.18
                reveal.offset = min(58, clamped)
            case .quote(let lineID):
                if !reveal.isDragging {
                    reveal.isDragging = true
                }
                let raw = max(0, dx) * 0.78
                let damped = raw <= 54 ? raw : 54 + (raw - 54) * 0.22
                let clamped = min(68, damped)
                reveal.quoteLineID = lineID
                reveal.quoteOffset = clamped
                let crossed = clamped >= Self.quoteTriggerThreshold
                if crossed && !reveal.quoteDidCrossThreshold {
                    reveal.quoteDidCrossThreshold = true
                    Haptics.soft()
                } else if !crossed && reveal.quoteDidCrossThreshold {
                    reveal.quoteDidCrossThreshold = false
                }
            }

        case .ended:
            context.coordinator.activeMode = .none
            switch mode {
            case .none:
                reveal.reset(animated: true, reduceMotion: reduceMotion)
            case .timestampReveal:
                reveal.reset(animated: true, reduceMotion: reduceMotion)
            case .quote(let lineID):
                let shouldTrigger = reveal.quoteOffset >= Self.quoteTriggerThreshold
                reveal.reset(animated: true, reduceMotion: reduceMotion)
                if shouldTrigger {
                    onQuoteLineID(lineID)
                }
            }

        case .cancelled, .failed:
            // Strict cancellation hygiene: cleanly reset offset without ever firing quote or focus.
            context.coordinator.activeMode = .none
            reveal.reset(animated: true, reduceMotion: reduceMotion)

        default:
            break
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        enum PanMode {
            case none
            case timestampReveal
            case quote(UUID)
        }

        var enabled = false
        weak var drawerMotion: DrawerMotionModel?
        weak var frameRegistry: MessageRowFrameRegistry?
        var activeMode: PanMode = .none

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            activeMode = .none
            guard enabled,
                  drawerMotion?.isDragging != true,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else { return false }

            let referenceView = view.window ?? view.superview ?? view
            let velocity = pan.velocity(in: referenceView)
            let translation = pan.translation(in: referenceView)
            let vx = velocity.x
            let vy = velocity.y
            let dx = translation.x
            let dy = translation.y

            let isLeftSwipe = (vx < -22 && abs(vx) > abs(vy) * 1.6) || (dx < -10 && abs(dx) > abs(dy) * 1.6)
            let isRightSwipe = (vx > 22 && abs(vx) > abs(vy) * 1.6) || (dx > 10 && abs(dx) > abs(dy) * 1.6)
            guard isLeftSwipe || isRightSwipe else { return false }

            let localLoc = pan.location(in: view)
            if isLeftSwipe {
                // Yield to horizontally scrollable code blocks / tables when they can still scroll right.
                if let hit = view.hitTest(localLoc, with: nil) {
                    var cursor: UIView? = hit
                    while let current = cursor {
                        if let scrollView = current as? UIScrollView,
                           scrollView.isScrollEnabled,
                           scrollView.contentSize.width > scrollView.bounds.width + 2 {
                            let maxOffsetX = scrollView.contentSize.width - scrollView.bounds.width + scrollView.adjustedContentInset.right
                            if scrollView.contentOffset.x < maxOffsetX - 2 {
                                return false
                            }
                        }
                        cursor = current.superview
                    }
                }
                activeMode = .timestampReveal
                return true
            }

            // Right swipe -> hit-test a single message row, keeping leading 36pt edge reserved for the drawer.
            let windowPoint = pan.location(in: referenceView)
            guard windowPoint.x > 36 else { return false }
            if let hit = view.hitTest(localLoc, with: nil) {
                var cursor: UIView? = hit
                while let current = cursor {
                    if let scrollView = current as? UIScrollView,
                       scrollView.isScrollEnabled,
                       scrollView.contentSize.width > scrollView.bounds.width + 2 {
                        let minOffsetX = -scrollView.adjustedContentInset.left
                        if scrollView.contentOffset.x > minOffsetX + 2 {
                            return false
                        }
                    }
                    cursor = current.superview
                }
            }
            guard let targetLineID = frameRegistry?.hitTestLineID(atGlobalPoint: windowPoint) else {
                return false
            }
            activeMode = .quote(targetLineID)
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard let sv = otherGestureRecognizer.view as? UIScrollView,
                  !(sv is UITextView),
                  otherGestureRecognizer === sv.panGestureRecognizer else {
                return false
            }
            return sv.contentSize.width <= sv.bounds.width + 2
        }
    }
}
#endif

// MARK: - Duet Quote Elbow Connector ┐ & Thread Connector ╭

private struct QuoteElbowConnector: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let start = CGPoint(x: rect.minX, y: rect.minY + 6)
        let corner = CGPoint(x: rect.maxX - 3, y: rect.minY + 6)
        let end = CGPoint(x: rect.maxX - 3, y: rect.maxY)
        path.move(to: start)
        path.addLine(to: CGPoint(x: corner.x - 5, y: corner.y))
        path.addQuadCurve(to: CGPoint(x: corner.x, y: corner.y + 5), control: corner)
        path.addLine(to: end)
        return path
    }
}

private struct ThreadElbowConnector: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let bottom = CGPoint(x: rect.minX + 3, y: rect.maxY)
        let corner = CGPoint(x: rect.minX + 3, y: rect.minY + 6)
        let right = CGPoint(x: rect.maxX, y: rect.minY + 6)
        path.move(to: bottom)
        path.addLine(to: CGPoint(x: corner.x, y: corner.y + 5))
        path.addQuadCurve(to: CGPoint(x: corner.x + 5, y: corner.y), control: corner)
        path.addLine(to: right)
        return path
    }
}

// MARK: - On-Device Gentle Reply Speech Synthesizer (Voice-Sent Turns Only)

@MainActor
private final class ReplySpeechSpeaker: NSObject, ObservableObject {
    @Published private(set) var isSpeaking = false

    #if canImport(AVFoundation)
    private let synthesizer = AVSpeechSynthesizer()
    private var activeUtterance: AVSpeechUtterance?
    #endif

    override init() {
        super.init()
        #if canImport(AVFoundation)
        synthesizer.delegate = self
        #endif
    }

    func speak(_ rawText: String) {
        let spoken = Self.cleanForSpeech(rawText)
        guard !spoken.isEmpty else { return }
        #if canImport(AVFoundation)
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        #if os(iOS)
        deactivateAudioSession()
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        #endif
        let utterance = AVSpeechUtterance(string: spoken)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.98
        utterance.pitchMultiplier = 1.0
        activeUtterance = utterance
        isSpeaking = true
        synthesizer.speak(utterance)
        #endif
    }

    func stop() {
        #if canImport(AVFoundation)
        activeUtterance = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        #if os(iOS)
        deactivateAudioSession()
        #endif
        #endif
        if isSpeaking {
            isSpeaking = false
        }
    }

    #if os(iOS)
    private func deactivateAudioSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    #endif

    private static let speechCodeFenceRegex = try? NSRegularExpression(pattern: "```[\\s\\S]*?```")
    private static let speechMarkdownLinkRegex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^)]+\\)")

    private static func cleanForSpeech(_ raw: String) -> String {
        // Bound input length before regex work so huge replies never stall speech setup.
        var text = String(raw.prefix(4000))
        // Strip fenced code blocks so speech reads natural prose only.
        if let codeRegex = speechCodeFenceRegex {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = codeRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "（代码片段略）")
        }
        // Convert markdown links [label](url) -> label.
        if let linkRegex = speechMarkdownLinkRegex {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = linkRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1")
        }
        let cleaned = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "> ", with: "")
            .replacingOccurrences(of: "|", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(cleaned.prefix(900))
    }
}

#if canImport(AVFoundation)
extension ReplySpeechSpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.activeUtterance === utterance else { return }
            self.activeUtterance = nil
            self.isSpeaking = false
            #if os(iOS)
            self.deactivateAudioSession()
            #endif
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self, self.activeUtterance === utterance else { return }
            self.activeUtterance = nil
            self.isSpeaking = false
            #if os(iOS)
            self.deactivateAudioSession()
            #endif
        }
    }
}
#endif

// MARK: - In-App Native SFSafariViewController Sheet (iOS)

#if os(iOS)
private struct InAppSafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.entersReaderIfAvailable = false
        config.barCollapsingEnabled = true
        let vc = SFSafariViewController(url: url, configuration: config)
        vc.dismissButtonStyle = .done
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
#endif

// MARK: - Horizontal Tab Pager Page Modifier

private struct TabPagerPageModifier: ViewModifier {
    let tabIndex: Int
    let selectedIndex: Int
    let pageWidth: CGFloat
    let isVisibleInPager: Bool
    let reduceMotion: Bool

    private var isSelected: Bool { tabIndex == selectedIndex }

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(isSelected)
            .accessibilityHidden(!isSelected)
            .zIndex(isSelected ? 1 : 0)
            .animation(nil) { view in
                view.opacity(reduceMotion || isVisibleInPager ? 1 : 0)
            }
            .animation(reduceMotion ? UltronMotion.reduced : nil) { view in
                view.opacity(reduceMotion ? (isSelected ? 1 : 0) : 1)
            }
            .offset(x: reduceMotion ? 0 : CGFloat(tabIndex - selectedIndex) * pageWidth)
    }
}

// MARK: - Sent Bubble Flight

/// A just-sent bubble starts about as wide as the composer it left and settles to its own size.
private struct SendFlightStretch: ViewModifier {
    let onLanded: () -> Void
    @State private var width: CGFloat?

    init(active: Bool, onLanded: @escaping () -> Void) {
        self.onLanded = onLanded
        _width = State(initialValue: active ? 270 : nil)
    }

    func body(content: Content) -> some View {
        content
            .frame(minWidth: width, alignment: .leading)
            .onAppear {
                guard width != nil else { return }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                    width = 0
                }
                onLanded()
            }
    }
}

// MARK: - Home Greeting Stagger Modifier

private struct HomeStaggerModifier: ViewModifier {
    let revealed: Bool
    let delay: Double
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: (revealed || reduceMotion) ? 0 : 10)
            .animation(
                reduceMotion
                    ? UltronMotion.reduced
                    : UltronMotion.entrance.delay(delay),
                value: revealed
            )
    }
}

// MARK: - Sheet Corner Modifier (iOS 26 Native / iOS 17-18 Rounded Fallback)

private struct UltronSheetCornerModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
        } else {
            content.presentationCornerRadius(28)
        }
        #else
        content
        #endif
    }
}

// MARK: - Compact Wrapping Flow Layout for Follow-Up & Starter Chips

struct FlowChipLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    struct Cache {
        var measuredWidth: CGFloat = -1
        var sizes: [CGSize] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache()
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.measuredWidth = -1
        cache.sizes.removeAll(keepingCapacity: true)
    }

    private func resolvedSizes(for subviews: Subviews, maxWidth: CGFloat, cache: inout Cache) -> [CGSize] {
        let keyWidth = maxWidth.isFinite ? maxWidth : .greatestFiniteMagnitude
        if cache.sizes.count == subviews.count && abs(cache.measuredWidth - keyWidth) < 0.5 {
            return cache.sizes
        }
        let proposal = ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil)
        let measured = subviews.map { $0.sizeThatFits(proposal) }
        cache.measuredWidth = keyWidth
        cache.sizes = measured
        return measured
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let sizes = resolvedSizes(for: subviews, maxWidth: maxWidth, cache: &cache)
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for size in sizes {
            if currentX > 0 && currentX + size.width > maxWidth + 0.5 {
                currentY += rowHeight + verticalSpacing
                currentX = 0
                rowHeight = 0
            }
            totalWidth = max(totalWidth, currentX + size.width)
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }

        let totalHeight = rowHeight > 0 ? (currentY + rowHeight) : 0
        let finalWidth = maxWidth.isFinite ? min(maxWidth, totalWidth) : totalWidth
        return CGSize(width: finalWidth, height: totalHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) {
        let maxWidth = bounds.width
        let sizes = resolvedSizes(for: subviews, maxWidth: maxWidth, cache: &cache)
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let size = sizes[index]
            if currentX > bounds.minX && currentX + size.width > bounds.maxX + 0.5 {
                currentY += rowHeight + verticalSpacing
                currentX = bounds.minX
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(width: min(size.width, maxWidth), height: size.height)
            )
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }
    }
}

// MARK: - Subtle Warm Breathing Glow Ring for Active Voice Capture

private struct VoiceWarmGlowRing: View {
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
            breathe = false
            return
        }
        breathe = false
        withAnimation(.easeInOut(duration: 1.25).repeatForever(autoreverses: true)) {
            breathe = true
        }
    }
}

private struct AssistantBubbleSurface: ViewModifier {
    let palette: UltronPalette

    func body(content: Content) -> some View {
        content
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(palette.aiBubbleSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.aiBubbleBorder, lineWidth: 0.6)
            )
    }
}

private final class StreamTailBox {
    var pending: (UUID, String)?
}

// MARK: - Warm-Stone AI Bubble Markdown Content (Cached via MarkdownRenderCache, Equatable, Single Outer ContextMenu)

private struct AssistantBubbleContent: View, Equatable {
    let text: String
    let palette: UltronPalette
    var showCopyFeedback: ((String) -> Void)? = nil

    /// Ignore copy-feedback closure so SwiftUI skips unchanged message bubbles via `.equatable()`.
    static func == (lhs: AssistantBubbleContent, rhs: AssistantBubbleContent) -> Bool {
        lhs.palette == rhs.palette && lhs.text == rhs.text
    }

    private var innerCardSurface: Color {
        palette.isDark
            ? Color(red: 0.112, green: 0.108, blue: 0.102)
            : Color(red: 0.985, green: 0.982, blue: 0.974)
    }

    private var cardHeaderTint: Color {
        palette.isDark
            ? Color.white.opacity(0.035)
            : Color.black.opacity(0.025)
    }

    private var strongHairline: Color {
        palette.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.11)
    }

    private func inline(_ raw: String) -> Text {
        if let attributed = MarkdownRenderCache.inlineAttributed(raw) {
            return Text(attributed)
        }
        return Text(verbatim: raw)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(MarkdownPart.parse(text).enumerated()), id: \.offset) { _, part in
                switch part {
                case .paragraph(let value):
                    proseView(value)
                case .code(let language, let code):
                    AssistantCodeBlockCard(
                        language: language,
                        code: code,
                        background: innerCardSurface,
                        headerTint: cardHeaderTint,
                        palette: palette,
                        onCopy: {
                            MessageBody.copy(code)
                            showCopyFeedback?("代码已复制")
                        }
                    )
                case .table(let rows):
                    tableView(rows)
                }
            }
        }
    }

    @ViewBuilder
    private func proseView(_ value: String) -> some View {
        let blocks = ProseBlock.split(value)
        VStack(alignment: .leading, spacing: 8.5) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                switch block {
                case .heading(let level, let content):
                    inline(content)
                        .font(headingFont(level))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, idx == 0 ? 0 : 4)
                case .quote(let content):
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color.vermilion.opacity(0.50))
                            .frame(width: 2.5)
                        inline(content)
                            .font(.callout)
                            .foregroundStyle(palette.secondaryInk)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 3)
                    .padding(.trailing, 2)
                case .bullet(let content):
                    HStack(alignment: .firstTextBaseline, spacing: 8.5) {
                        Circle()
                            .fill(palette.secondaryInk.opacity(0.70))
                            .frame(width: 4.8, height: 4.8)
                            .offset(y: -2)
                        inline(content)
                            .font(.callout)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, 2)
                case .numbered(let prefix, let content):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(prefix)
                            .font(.subheadline.monospacedDigit().weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                            .frame(minWidth: 18, alignment: .trailing)
                        inline(content)
                            .font(.callout)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                case .rule:
                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 0.75)
                        .padding(.vertical, 3)
                case .text(let content):
                    inline(content)
                        .font(.callout)
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.weight(.semibold)
        case 2: return .headline.weight(.semibold)
        default: return .subheadline.weight(.semibold)
        }
    }

    private func tableView(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if rows.count > 24 {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows.indices, id: \.self) { i in
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(rows[i].indices, id: \.self) { j in
                                inline(rows[i][j])
                                    .font(i == 0 ? .footnote.weight(.semibold) : .subheadline)
                                    .foregroundStyle(i == 0 ? palette.ink : palette.ink.opacity(0.90))
                                    .lineSpacing(3.5)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(width: 148, alignment: .leading)
                                    .padding(.vertical, i == 0 ? 9 : 8.5)
                            }
                        }
                        if i == 0 {
                            Rectangle()
                                .fill(strongHairline)
                                .frame(height: 0.85)
                        } else if i < rows.count - 1 {
                            Rectangle()
                                .fill(palette.hairline.opacity(0.65))
                                .frame(height: 0.5)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 0) {
                    ForEach(rows.indices, id: \.self) { i in
                        GridRow {
                            ForEach(rows[i].indices, id: \.self) { j in
                                inline(rows[i][j])
                                    .font(i == 0 ? .footnote.weight(.semibold) : .subheadline)
                                    .foregroundStyle(i == 0 ? palette.ink : palette.ink.opacity(0.90))
                                    .lineSpacing(3.5)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: 220, alignment: .leading)
                                    .padding(.vertical, i == 0 ? 9 : 8.5)
                            }
                        }
                        if i == 0 {
                            Rectangle()
                                .fill(strongHairline)
                                .frame(height: 0.85)
                                .gridCellUnsizedAxes(.horizontal)
                        } else if i < rows.count - 1 {
                            Rectangle()
                                .fill(palette.hairline.opacity(0.65))
                                .frame(height: 0.5)
                                .gridCellUnsizedAxes(.horizontal)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 2)
            }
        }
        .background {
            ZStack(alignment: .top) {
                innerCardSurface
                cardHeaderTint.frame(height: 36)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        )
    }
}

private struct AssistantCodeBlockCard: View {
    let language: String
    let code: String
    let background: Color
    let headerTint: Color
    let palette: UltronPalette
    let onCopy: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? "code" : language.lowercased())
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
                Spacer()
                Button {
                    onCopy()
                    resetTask?.cancel()
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.26, dampingFraction: 0.72)) {
                        copied = true
                    }
                    resetTask = Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            withAnimation(reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 0.82)) {
                                copied = false
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(copied ? "已复制" : "复制")
                            .font(.caption.weight(.medium))
                            .contentTransition(.opacity)
                    }
                    .foregroundStyle(copied ? Color.jade : palette.secondaryInk)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(copied ? palette.jadeWash : Color.clear)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "代码已复制" : "复制代码")
            }
            .padding(.horizontal, 12)
            .padding(.top, 7.5)
            .padding(.bottom, 6.5)
            .background(headerTint)

            Rectangle().fill(palette.hairline).frame(height: 0.7)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.system(.footnote, design: .monospaced))
                    .lineSpacing(4)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10.5)
            }
        }
        .background(background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        )
        .onDisappear {
            resetTask?.cancel()
        }
    }
}

// MARK: - Subordinate Local Prototype Editor

struct Editor: View {
    @Environment(\.dismiss) private var dismiss
    @State var item: Item
    let save: (Item) -> Void

    var body: some View {
        VStack(spacing: 22) {
            Text("编辑").font(.title3.weight(.semibold))
            TextField("内容", text: $item.text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("移除", role: .destructive) {
                    item.text = ""
                    save(item)
                    dismiss()
                }
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    save(item)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(minWidth: 290, minHeight: 200)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}
