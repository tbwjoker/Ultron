import Foundation
import CryptoKit

// MARK: - Task Thread Pure Models & Strict Attribution Slicer (Testable Under SESSION_TEST)

/// 任务线程流中的单条已归属消息条目（纯值模型，便于跨平台与单测验证）。
struct TaskThreadEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let line: Line
    /// 用户消息经 `StructuredUserMessage` 剥离上下文块后的干净正文；
    /// 助手消息经 `AssistantActions` 与 `DocumentStreamSplitter` 剥离协议标签后的可读正文。
    let displayText: String
    /// 用户消息附带的非空折叠上下文块（保留原始元数据，便于按需展开）。
    let attachments: [StructuredUserMessage.Attachment]
    /// 用户消息附带上下文块的聚合摘要标签。
    let summaryLabel: String?
    /// 该条助手回复产出或直接关联的真实协作文档（流式生成期间为空，避免闪烁）。
    let linkedDocuments: [UltronDocument]
    /// 流式生成中尚未闭合的 `<ultron_doc>` 标题（仅 `isStreaming == true` 时可能非空）。
    let streamingDocumentTitle: String?
    /// 流式生成中尚未闭合的 `<ultron_doc>` 类型。
    let streamingDocumentKind: DocumentKind?
    /// 调用方传入的真实消息时间戳（缺省为 `nil`，绝不伪造）。
    let timestamp: Date?
    /// 该条助手回复是否正在流式输出中。
    let isStreaming: Bool
    /// 是否展示「已读」回执（仅当调用方确认该末条用户消息已被服务端回执时为 `true`）。
    let showReadReceipt: Bool
    /// 是否处于刚发出等待服务端确认的发送态。
    let isPendingSend: Bool

    init(
        id: UUID,
        line: Line,
        displayText: String,
        attachments: [StructuredUserMessage.Attachment] = [],
        summaryLabel: String? = nil,
        linkedDocuments: [UltronDocument] = [],
        streamingDocumentTitle: String? = nil,
        streamingDocumentKind: DocumentKind? = nil,
        timestamp: Date? = nil,
        isStreaming: Bool = false,
        showReadReceipt: Bool = false,
        isPendingSend: Bool = false
    ) {
        self.id = id
        self.line = line
        self.displayText = displayText
        self.attachments = attachments
        self.summaryLabel = summaryLabel
        self.linkedDocuments = linkedDocuments
        self.streamingDocumentTitle = streamingDocumentTitle
        self.streamingDocumentKind = streamingDocumentKind
        self.timestamp = timestamp
        self.isStreaming = isStreaming
        self.showReadReceipt = showReadReceipt
        self.isPendingSend = isPendingSend
    }
}

/// 基于真实频道会话按任务归属筛选出的只读消息切片。
struct TaskThreadSlice: Equatable, Sendable {
    let sessionID: String?
    let entries: [TaskThreadEntry]
    let assistantUpdateCount: Int
    let isSyncingSession: Bool
    let isGeneratingForThisTask: Bool
    let latestMatchedSteps: [ActivityStep]
    let latestActivityAt: Date?

    init(
        sessionID: String? = nil,
        entries: [TaskThreadEntry] = [],
        assistantUpdateCount: Int = 0,
        isSyncingSession: Bool = false,
        isGeneratingForThisTask: Bool = false,
        latestMatchedSteps: [ActivityStep] = [],
        latestActivityAt: Date? = nil
    ) {
        self.sessionID = sessionID
        self.entries = entries
        self.assistantUpdateCount = max(0, assistantUpdateCount)
        self.isSyncingSession = isSyncingSession
        self.isGeneratingForThisTask = isGeneratingForThisTask
        self.latestMatchedSteps = latestMatchedSteps
        self.latestActivityAt = latestActivityAt
    }

    static let empty = TaskThreadSlice()
}

/// 任务线程页顶栏副标状态机（严格基于真实状态与真实更新计数，绝不编造「0 条更新」）。
enum TaskThreadSubtitleState: Equatable, Sendable {
    case inProgress(updates: Int)
    case needsInput(updates: Int)
    case awaitingReview(updates: Int)
    case reviewContent
    case channelBound(name: String)
    case idle

    var displayText: String? {
        switch self {
        case .inProgress(let updates):
            return updates > 0 ? "进行中 · \(updates) 条更新" : "进行中"
        case .needsInput(let updates):
            return updates > 0 ? "需要您输入 · \(updates) 条更新" : "需要您输入"
        case .awaitingReview(let updates):
            return updates > 0 ? "待审阅 · \(updates) 条更新" : "待审阅"
        case .reviewContent:
            return "回顾此任务的内容"
        case .channelBound(let name):
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : "# \(clean)"
        case .idle:
            return nil
        }
    }

    var showsRunningSpinner: Bool {
        if case .inProgress = self { return true }
        return false
    }

    static func resolve(
        taskStatus: UltronTaskStatus,
        isGeneratingForThisTask: Bool,
        hasPendingClarify: Bool,
        hasInputCue: Bool,
        assistantUpdateCount: Int,
        channelName: String?
    ) -> TaskThreadSubtitleState {
        let updates = max(0, assistantUpdateCount)
        if taskStatus == .resolved {
            return .reviewContent
        }
        if hasPendingClarify || (taskStatus == .awaitingReview && hasInputCue) {
            return .needsInput(updates: updates)
        }
        if taskStatus == .awaitingReview {
            return .awaitingReview(updates: updates)
        }
        if isGeneratingForThisTask {
            return .inProgress(updates: updates)
        }
        if updates > 0 {
            return .reviewContent
        }
        if let rawChannel = channelName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawChannel.isEmpty {
            return .channelBound(name: rawChannel)
        }
        return .idle
    }
}

/// 纯逻辑任务线程归属解析与消息切片器（零 UI 依赖，无归属证据的消息一律不收）。
enum TaskThreadSlicer {
    static let legacyDispatchPrefix = "帮我一起推进这项任务：「"

    /// 与 `TaskStore` / `DocumentStore` 一致的标题归一化键（忽略大小写与空白差异）。
    static func normalizeTaskTitleKey(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()
    }

    /// 仅从明确的任务线程标记块 `[任务线程 · <title>]` 或旧任务派发前缀
    /// `"帮我一起推进这项任务：「<title>」"` 提取归属任务标题；普通文本一律返回 `nil`。
    static func parseTaskAttributionTitle(from rawText: String) -> String? {
        let parsed = StructuredUserMessage.parse(rawText)
        if let tagged = parsed.taskTitle {
            let clean = tagged.components(separatedBy: " · id:").first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? tagged
            if !clean.isEmpty {
                return clean
            }
        }
        if let fromDisplay = parseLegacyTaskDispatchTitle(from: parsed.displayText) {
            return fromDisplay
        }
        return parseLegacyTaskDispatchTitle(from: rawText)
    }

    /// 构造可被 `StructuredUserMessage.parse(_:)` 自动折叠的任务线程回复 Prompt。
    /// - Parameters:
    ///   - task: 目标任务
    ///   - replyText: 用户输入的纯正文
    ///   - includeTaskMetadata: 首次派发或线程尚无历史对话时传 `true`，一并附带真实备注/时间提示
    static func composeReplyPrompt(
        for task: UltronTask,
        replyText: String,
        includeTaskMetadata: Bool
    ) -> String {
        let cleanReply = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanReply.isEmpty else { return "" }
        guard let contextBlock = StructuredUserMessage.formatTaskThreadContext(
            title: task.trimmedTitle,
            note: includeTaskMetadata ? task.trimmedNote : nil,
            dueLabel: includeTaskMetadata ? task.dueLabel : nil,
            taskID: task.id
        ) else {
            return cleanReply
        }
        return "\(cleanReply)\n\n\(contextBlock)"
    }

    /// Extracts the immutable task ID carried by new task-thread context blocks.
    /// Older messages omit it and continue through title matching below.
    static func parseTaskAttributionID(from rawText: String) -> UUID? {
        StructuredUserMessage.parse(rawText).taskID
    }

    /// 与主工程会话文档索引一致的确定性消息指纹（便于跨重启/重载后精准挂回文档卡）。
    static func stableMessageID(sessionID: String?, text: String) -> String {
        let trimmedSession = sessionID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let scope = trimmedSession.isEmpty ? "unbound" : trimmedSession
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data("\(scope)\u{0}\(normalized)".utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        return "msg-\(hex)"
    }

    /// 按严格归属证据从频道消息集合 `[Line]` 筛选属于 `task` 的消息切片。
    ///
    /// 归属规则（宁缺毋滥，没有明确归属证据的消息一律不收）：
    /// 1. 若调用方同时提供 `loadedSessionID` 与期望会话 ID（`expectedSessionID ?? task.channelID`）且二者不一致，
    ///    直接返回空切片，杜绝异步切频道期间串入其他频道消息。
    /// 2. 显式映射 `taskIDByLineID[line.id]` 优先级最高：等于 `task.id` 则收录；等于其他任务 ID 则明确排除且中断当前回合继承。
    /// 3. 用户消息（`line.mine == true`）未命中其他任务 ID 时，仅当存在 `[任务线程 · <title>]` 或
    ///    `"帮我一起推进这项任务：「<title>」"` 且归一化标题等于 `task.trimmedTitle` 才收录。
    /// 4. 助手消息（`line.mine == false`）仅当显式映射等于 `task.id`，或紧邻在已命中本任务的用户消息之后且未映射给其他任务时才收录。
    static func slice(
        for task: UltronTask,
        from lines: [Line],
        loadedSessionID: String? = nil,
        expectedSessionID: String? = nil,
        taskIDByLineID: [UUID: UUID] = [:],
        activeDispatchedTaskID: UUID? = nil,
        isSessionGenerating: Bool = false,
        hasPendingClarify: Bool = false,
        isSyncingSession: Bool = false,
        documentsByLineID: [UUID: [UltronDocument]] = [:],
        candidateDocuments: [UltronDocument] = [],
        timestampsByLineID: [UUID: Date] = [:],
        pendingUserLineID: UUID? = nil,
        acknowledgedUserLineID: UUID? = nil
    ) -> TaskThreadSlice {
        let resolvedExpectedSession = trimmedNonEmpty(expectedSessionID) ?? trimmedNonEmpty(task.channelID)
        let resolvedLoadedSession = trimmedNonEmpty(loadedSessionID)
        let effectiveSessionID = resolvedExpectedSession ?? resolvedLoadedSession

        if let expected = resolvedExpectedSession,
           let loaded = resolvedLoadedSession,
           expected != loaded {
            return TaskThreadSlice(
                sessionID: effectiveSessionID,
                entries: [],
                assistantUpdateCount: 0,
                isSyncingSession: isSyncingSession,
                isGeneratingForThisTask: false,
                latestMatchedSteps: [],
                latestActivityAt: nil
            )
        }

        let targetTitleKey = normalizeTaskTitleKey(task.trimmedTitle)

        var matchedIndices: [Int] = []
        matchedIndices.reserveCapacity(min(lines.count, 16))
        var parsedUserByIndex: [Int: StructuredUserMessage] = [:]
        var activeTurnBelongsToTask = false

        for (index, line) in lines.enumerated() {
            let mappedTaskID = taskIDByLineID[line.id]

            if line.mine {
                if let mappedTaskID {
                    if mappedTaskID == task.id {
                        parsedUserByIndex[index] = StructuredUserMessage.parse(line.text)
                        matchedIndices.append(index)
                        activeTurnBelongsToTask = true
                    } else {
                        activeTurnBelongsToTask = false
                    }
                    continue
                }

                if let attributedTaskID = parseTaskAttributionID(from: line.text) {
                    if attributedTaskID == task.id {
                        parsedUserByIndex[index] = StructuredUserMessage.parse(line.text)
                        matchedIndices.append(index)
                        activeTurnBelongsToTask = true
                    } else {
                        activeTurnBelongsToTask = false
                    }
                    continue
                }

                let parsed = StructuredUserMessage.parse(line.text)
                let extractedTitle = extractUserAttributionTitle(parsed: parsed, rawText: line.text)
                if let extractedTitle,
                   !targetTitleKey.isEmpty,
                   normalizeTaskTitleKey(extractedTitle) == targetTitleKey {
                    parsedUserByIndex[index] = parsed
                    matchedIndices.append(index)
                    activeTurnBelongsToTask = true
                } else {
                    activeTurnBelongsToTask = false
                }
            } else {
                if let mappedTaskID {
                    if mappedTaskID == task.id {
                        matchedIndices.append(index)
                        activeTurnBelongsToTask = true
                    } else {
                        activeTurnBelongsToTask = false
                    }
                    continue
                }

                if activeTurnBelongsToTask {
                    matchedIndices.append(index)
                }
            }
        }

        let lastSourceIndex = lines.indices.last
        let lastSourceLineMatched = (lastSourceIndex != nil) && (matchedIndices.last == lastSourceIndex)

        let isGeneratingForThisTask: Bool = {
            guard task.status != .resolved else { return false }
            guard isSessionGenerating && !hasPendingClarify else { return false }
            if let activeDispatchedTaskID {
                return activeDispatchedTaskID == task.id
            }
            return lastSourceLineMatched
        }()

        let docIndex = buildDocumentLookupIndex(from: candidateDocuments)
        let lastMatchedUserID: UUID? = matchedIndices.reversed().compactMap { idx in
            lines[idx].mine ? lines[idx].id : nil
        }.first
        let lastMatchedLineID: UUID? = matchedIndices.last.map { lines[$0].id }

        var entries: [TaskThreadEntry] = []
        entries.reserveCapacity(matchedIndices.count)
        var assistantUpdateCount = 0
        var latestMatchedSteps: [ActivityStep] = []
        var latestActivityAt: Date? = nil

        for idx in matchedIndices {
            let line = lines[idx]
            let timestamp = timestampsByLineID[line.id]
            if let timestamp {
                latestActivityAt = maxDate(latestActivityAt, timestamp)
            }

            if line.mine {
                let parsed = parsedUserByIndex[idx] ?? StructuredUserMessage.parse(line.text)
                let cleanDisplay = resolveUserDisplayText(parsed: parsed, rawText: line.text)
                let isLastUser = (line.id == lastMatchedUserID)
                let isLastEntry = (line.id == lastMatchedLineID)
                let showReadReceipt = isLastUser && acknowledgedUserLineID == line.id
                let isPendingSend = isLastEntry
                    && pendingUserLineID == line.id
                    && acknowledgedUserLineID != line.id
                    && isGeneratingForThisTask

                entries.append(
                    TaskThreadEntry(
                        id: line.id,
                        line: line,
                        displayText: cleanDisplay,
                        attachments: parsed.attachments,
                        summaryLabel: parsed.summaryLabel,
                        linkedDocuments: [],
                        streamingDocumentTitle: nil,
                        streamingDocumentKind: nil,
                        timestamp: timestamp,
                        isStreaming: false,
                        showReadReceipt: showReadReceipt,
                        isPendingSend: isPendingSend
                    )
                )
            } else {
                let entryIsStreaming = isGeneratingForThisTask && (idx == lastSourceIndex)
                let extracted = AssistantActions.extract(line.text)
                let split = DocumentStreamSplitter.split(extracted.display, isStreaming: entryIsStreaming)
                let cleanProse = split.prose.trimmingCharacters(in: .whitespacesAndNewlines)

                let ownedDocs: [UltronDocument]
                if entryIsStreaming {
                    ownedDocs = []
                } else if let explicit = documentsByLineID[line.id], !explicit.isEmpty {
                    ownedDocs = explicit
                } else {
                    ownedDocs = resolveOwnedDocuments(
                        for: line,
                        sessionID: effectiveSessionID,
                        expectedCount: max(1, split.completedDocs.count),
                        index: docIndex
                    )
                }

                let streamingDocTitle = entryIsStreaming ? split.streamingDoc?.title : nil
                let streamingDocKind = entryIsStreaming ? split.streamingDoc?.kind : nil

                if !cleanProse.isEmpty
                    || !ownedDocs.isEmpty
                    || !line.steps.isEmpty
                    || streamingDocTitle != nil {
                    assistantUpdateCount += 1
                }

                if !line.steps.isEmpty {
                    latestMatchedSteps = line.steps
                    for step in line.steps {
                        latestActivityAt = maxDate(latestActivityAt, step.timestamp)
                    }
                }

                entries.append(
                    TaskThreadEntry(
                        id: line.id,
                        line: line,
                        displayText: cleanProse,
                        attachments: [],
                        summaryLabel: nil,
                        linkedDocuments: ownedDocs,
                        streamingDocumentTitle: streamingDocTitle,
                        streamingDocumentKind: streamingDocKind,
                        timestamp: timestamp,
                        isStreaming: entryIsStreaming,
                        showReadReceipt: false,
                        isPendingSend: false
                    )
                )
            }
        }

        return TaskThreadSlice(
            sessionID: effectiveSessionID,
            entries: entries,
            assistantUpdateCount: assistantUpdateCount,
            isSyncingSession: isSyncingSession,
            isGeneratingForThisTask: isGeneratingForThisTask,
            latestMatchedSteps: latestMatchedSteps,
            latestActivityAt: latestActivityAt
        )
    }

    // MARK: - Private Pure Helpers

    private struct DocumentLookupIndex {
        let bySourceKey: [String: UltronDocument]
        let byMessageID: [String: [UltronDocument]]

        var isEmpty: Bool {
            bySourceKey.isEmpty && byMessageID.isEmpty
        }
    }

    private static func buildDocumentLookupIndex(from docs: [UltronDocument]) -> DocumentLookupIndex {
        guard !docs.isEmpty else {
            return DocumentLookupIndex(bySourceKey: [:], byMessageID: [:])
        }
        var bySourceKey: [String: UltronDocument] = [:]
        var byMessageID: [String: [UltronDocument]] = [:]
        for doc in docs {
            if let key = trimmedNonEmpty(doc.sourceKey), bySourceKey[key] == nil {
                bySourceKey[key] = doc
            }
            if let msgID = trimmedNonEmpty(doc.sourceMessageID) {
                byMessageID[msgID, default: []].append(doc)
            }
        }
        return DocumentLookupIndex(bySourceKey: bySourceKey, byMessageID: byMessageID)
    }

    private static func resolveOwnedDocuments(
        for line: Line,
        sessionID: String?,
        expectedCount: Int,
        index: DocumentLookupIndex
    ) -> [UltronDocument] {
        guard !index.isEmpty else { return [] }
        let stableID = stableMessageID(sessionID: sessionID, text: line.text)
        if expectedCount > 0 {
            var matched: [UltronDocument] = []
            matched.reserveCapacity(expectedCount)
            for docIdx in 0..<expectedCount {
                if let doc = index.bySourceKey["\(stableID)#\(docIdx)"] {
                    matched.append(doc)
                }
            }
            if !matched.isEmpty {
                return matched
            }
        }
        if let byStable = index.byMessageID[stableID], !byStable.isEmpty {
            return byStable
        }
        if let byLineID = index.byMessageID[line.id.uuidString], !byLineID.isEmpty {
            return byLineID
        }
        return []
    }

    private static func extractUserAttributionTitle(
        parsed: StructuredUserMessage,
        rawText: String
    ) -> String? {
        if let tagged = trimmedNonEmpty(parsed.taskTitle) {
            return tagged
        }
        if let fromDisplay = parseLegacyTaskDispatchTitle(from: parsed.displayText) {
            return fromDisplay
        }
        return parseLegacyTaskDispatchTitle(from: rawText)
    }

    private static func parseLegacyTaskDispatchTitle(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(legacyDispatchPrefix) else { return nil }
        let rest = trimmed.dropFirst(legacyDispatchPrefix.count)
        guard let closeIndex = rest.firstIndex(of: "」") else { return nil }
        let title = String(rest[..<closeIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    private static func resolveUserDisplayText(
        parsed: StructuredUserMessage,
        rawText: String
    ) -> String {
        let primary = parsed.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty {
            return primary
        }
        if let firstAttachment = parsed.attachments.first?.title.trimmingCharacters(in: .whitespacesAndNewlines),
           !firstAttachment.isEmpty {
            return firstAttachment
        }
        let preview = parsed.previewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !preview.isEmpty {
            return preview
        }
        return rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func trimmedNonEmpty(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func maxDate(_ lhs: Date?, _ rhs: Date) -> Date {
        guard let lhs else { return rhs }
        return max(lhs, rhs)
    }
}

#if !SESSION_TEST
import SwiftUI

// MARK: - Task Thread Sheet View (Item 3: Task-Level Focused Conversation Thread)

/// 独立任务线程页（纯数据驱动，基于 `task.channelID` 真实会话的任务归属切片）：
/// - 顶栏：左 `<` 返回圆钮，中无外框双行标题与动态状态副标（点按直接 `.sheet` 弹出 `TaskDetailSheetView(openedFromThread: true)`），右可逆 `✓` 完成切换钮；
/// - 顶部内联任务摘要与实时执行步骤：复用 `TaskOperationsSummarySection(style: .inlineHeader, ...)`；
/// - 线程消息流：用户气泡 + 左对齐助手富文本（`MessageBody`）+ 折叠工具步骤行 + 大号白纸文档预览卡；
/// - 内联提问卡片：复用 `ClarifyRequestCard(presentationStyle: .inlineThread, ...)`，暂隐后底栏挂载 `ClarifySnoozedBar`；
/// - 底部回复框：复用 `AdaptiveComposerContainer` + `UltronDockMetrics`（非交互降级玻璃），空态仅麦克风无黑底声波钮，有内容切发送钮。
@MainActor
struct TaskThreadSheetView: View {
    let taskID: UUID
    @ObservedObject var taskStore: TaskStore
    @ObservedObject var documentStore: DocumentStore
    let resolvedChannelName: String?
    let channelTint: ChannelTint
    let palette: UltronPalette
    let slice: TaskThreadSlice
    let liveContextOverride: TaskDetailLiveContext?
    let pendingClarifyRequest: ClarifyRequest?
    private let clarifyDraft: Binding<ClarifyDraftState>?
    let isClarifySnoozed: Bool
    let isClarifyUndoWindowActive: Bool
    let isSubmittingClarify: Bool
    let isLiveConnected: Bool
    let voiceEngine: VoiceCaptureEngine?
    private let attachLocalSchedule: Binding<Bool>?
    private let attachPersonalMemory: Binding<Bool>?
    let documentZoomNamespace: Namespace.ID?

    let onDismiss: () -> Void
    let onToggleComplete: (UltronTask) -> Void
    let onToggleStar: ((UltronTask) -> Void)?
    let onUpdateTask: ((_ id: UUID, _ title: String, _ note: String?, _ dueLabel: String?) -> Void)?
    let onDispatchToUltron: ((UltronTask) -> Void)?
    let onSendReply: (_ task: UltronTask, _ text: String, _ fromVoice: Bool) -> Bool
    let onStartVoiceInput: (() -> Void)?
    let onOpenDocument: (UltronDocument) -> Void
    let onOpenChannel: ((String) -> Void)?
    let channelDestinations: [TaskChannelDestination]
    let onSubmitClarify: (_ request: ClarifyRequest, _ answers: [String: String?]) -> Void
    let onDismissClarifyTemporarily: ((ClarifyRequest) -> Void)?
    let onRestoreClarify: ((ClarifyRequest) -> Void)?
    let onCancelClarify: (ClarifyRequest) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var replyDraft: String = ""
    @State private var usedVoiceForDraft: Bool = false
    @State private var showTaskDetail: Bool = false
    @State private var pendingDetailHandoff: PendingDetailHandoff?
    @State private var isViewVisible: Bool = false
    @State private var expandedActivityLineIDs: Set<UUID> = []
    @State private var expandedAttachmentLineIDs: Set<UUID> = []
    @State private var scrollViewportHeight: CGFloat = 0
    @State private var bottomAnchorMaxY: CGFloat = 0
    @State private var isNearBottom: Bool = true
    @State private var hasUnreadBelowBottom: Bool = false
    @State private var scrollRequestID: Int = 0
    @State private var localNotice: LocalNotice?
    @State private var localNoticeTask: Task<Void, Never>?
    @State private var completionBurstStart: Date?

    // Isolated local on-device voice dictation state (used when `onStartVoiceInput == nil && voiceEngine != nil`)
    @State private var isLocalVoiceActive: Bool = false
    @State private var voiceBaseDraft: String = ""
    @State private var voiceSessionTask: Task<Void, Never>?

    @FocusState private var isReplyFocused: Bool

    private enum PendingDetailHandoff {
        case openDocument(UltronDocument)
        case openChannel(String)
        case dispatchTask(UltronTask)
    }

    private struct LocalNotice: Identifiable, Equatable {
        let id = UUID()
        let icon: String
        let iconColor: Color
        let text: String
        let undoTaskID: UUID?
    }

    init(
        taskID: UUID,
        taskStore: TaskStore,
        documentStore: DocumentStore,
        resolvedChannelName: String? = nil,
        channelTint: ChannelTint = .vermilion,
        palette: UltronPalette,
        slice: TaskThreadSlice,
        liveContext: TaskDetailLiveContext? = nil,
        pendingClarifyRequest: ClarifyRequest? = nil,
        clarifyDraft: Binding<ClarifyDraftState>? = nil,
        isClarifySnoozed: Bool = false,
        isClarifyUndoWindowActive: Bool = false,
        isSubmittingClarify: Bool = false,
        isLiveConnected: Bool = true,
        voiceEngine: VoiceCaptureEngine? = nil,
        attachLocalSchedule: Binding<Bool>? = nil,
        attachPersonalMemory: Binding<Bool>? = nil,
        documentZoomNamespace: Namespace.ID? = nil,
        onDismiss: @escaping () -> Void,
        onToggleComplete: @escaping (UltronTask) -> Void,
        onToggleStar: ((UltronTask) -> Void)? = nil,
        onUpdateTask: ((_ id: UUID, _ title: String, _ note: String?, _ dueLabel: String?) -> Void)? = nil,
        onDispatchToUltron: ((UltronTask) -> Void)? = nil,
        onSendReply: @escaping (_ task: UltronTask, _ text: String, _ fromVoice: Bool) -> Bool,
        onStartVoiceInput: (() -> Void)? = nil,
        onOpenDocument: @escaping (UltronDocument) -> Void,
        onOpenChannel: ((String) -> Void)? = nil,
        onSubmitClarify: @escaping (_ request: ClarifyRequest, _ answers: [String: String?]) -> Void,
        onDismissClarifyTemporarily: ((ClarifyRequest) -> Void)? = nil,
        onRestoreClarify: ((ClarifyRequest) -> Void)? = nil,
        onCancelClarify: @escaping (ClarifyRequest) -> Void,
        channelDestinations: [TaskChannelDestination] = []
    ) {
        self.channelDestinations = channelDestinations
        self.taskID = taskID
        self._taskStore = ObservedObject(wrappedValue: taskStore)
        self._documentStore = ObservedObject(wrappedValue: documentStore)
        self.resolvedChannelName = resolvedChannelName
        self.channelTint = channelTint
        self.palette = palette
        self.slice = slice
        self.liveContextOverride = liveContext
        self.pendingClarifyRequest = pendingClarifyRequest
        self.clarifyDraft = clarifyDraft
        self.isClarifySnoozed = isClarifySnoozed
        self.isClarifyUndoWindowActive = isClarifyUndoWindowActive
        self.isSubmittingClarify = isSubmittingClarify
        self.isLiveConnected = isLiveConnected
        self.voiceEngine = voiceEngine
        self.attachLocalSchedule = attachLocalSchedule
        self.attachPersonalMemory = attachPersonalMemory
        self.documentZoomNamespace = documentZoomNamespace
        self.onDismiss = onDismiss
        self.onToggleComplete = onToggleComplete
        self.onToggleStar = onToggleStar
        self.onUpdateTask = onUpdateTask
        self.onDispatchToUltron = onDispatchToUltron
        self.onSendReply = onSendReply
        self.onStartVoiceInput = onStartVoiceInput
        self.onOpenDocument = onOpenDocument
        self.onOpenChannel = onOpenChannel
        self.onSubmitClarify = onSubmitClarify
        self.onDismissClarifyTemporarily = onDismissClarifyTemporarily
        self.onRestoreClarify = onRestoreClarify
        self.onCancelClarify = onCancelClarify
    }

    static func documentZoomSourceID(for documentID: UUID) -> String {
        "task-thread-doc-\(documentID.uuidString)"
    }

    // MARK: - Derived Properties

    private var task: UltronTask? {
        taskStore.tasks.first(where: { $0.id == taskID })
    }

    private var effectiveChannelID: String? {
        if let cid = slice.sessionID?.trimmingCharacters(in: .whitespacesAndNewlines), !cid.isEmpty {
            return cid
        }
        if let cid = task?.channelID?.trimmingCharacters(in: .whitespacesAndNewlines), !cid.isEmpty {
            return cid
        }
        return nil
    }

    private var effectiveChannelName: String? {
        if let resolved = resolvedChannelName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !resolved.isEmpty {
            return resolved
        }
        if let stored = task?.channelName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !stored.isEmpty {
            return stored
        }
        return nil
    }

    private var clarifyAccentColor: Color {
        channelTint.foreground(for: palette.scheme)
    }

    private var effectiveLiveContext: TaskDetailLiveContext {
        if let liveContextOverride {
            return liveContextOverride
        }
        let isRunning = slice.isGeneratingForThisTask
            && pendingClarifyRequest == nil
            && task?.status != .resolved
        return TaskDetailLiveContext(
            matchedSteps: slice.latestMatchedSteps,
            isActivelyRunning: isRunning,
            pendingClarifyQuestion: pendingClarifyRequest?.questions.first?.question,
            liveUpdatedAt: slice.latestActivityAt
        )
    }

    private func subtitleState(for task: UltronTask) -> TaskThreadSubtitleState {
        TaskThreadSubtitleState.resolve(
            taskStatus: task.status,
            isGeneratingForThisTask: slice.isGeneratingForThisTask,
            hasPendingClarify: pendingClarifyRequest != nil,
            hasInputCue: TaskIndicatorState.hasInputPromptCue(for: task),
            assistantUpdateCount: slice.assistantUpdateCount,
            channelName: effectiveChannelName
        )
    }

    private var showsInlineClarifyCard: Bool {
        pendingClarifyRequest != nil && !isClarifySnoozed
    }

    private var showsSnoozedClarifyBar: Bool {
        pendingClarifyRequest != nil && isClarifySnoozed
    }

    private var showsWaitingTypingBubble: Bool {
        guard slice.isGeneratingForThisTask else { return false }
        guard let last = slice.entries.last else { return true }
        if last.line.mine {
            return true
        }
        return last.displayText.isEmpty && last.streamingDocumentTitle == nil
    }

    private var showsStreamingProcessingFooter: Bool {
        guard slice.isGeneratingForThisTask, !showsWaitingTypingBubble else { return false }
        return true
    }

    private var showScrollToBottomButton: Bool {
        !isNearBottom && (!slice.entries.isEmpty || showsInlineClarifyCard)
    }

    private var canTriggerVoiceInput: Bool {
        onStartVoiceInput != nil || voiceEngine != nil
    }

    // MARK: - Body

    var body: some View {
        Group {
            if let task {
                activeThreadBody(for: task)
            } else {
                removedTaskBody
            }
        }
        .background(palette.paper.ignoresSafeArea())
        .overlay {
            if let completionBurstStart, !reduceMotion {
                TaskCompletionBurst(startDate: completionBurstStart)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .navigationBarBackButtonHidden(true)
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 640, minHeight: 540, idealHeight: 720)
        .onExitCommand {
            if isLocalVoiceActive, let engine = voiceEngine {
                cancelLocalVoiceDictation(engine: engine)
            } else {
                onDismiss()
            }
        }
        #endif
        .onAppear {
            isViewVisible = true
        }
        .onDisappear {
            isViewVisible = false
            localNoticeTask?.cancel()
            localNoticeTask = nil
            voiceSessionTask?.cancel()
            voiceSessionTask = nil
            if isLocalVoiceActive {
                voiceEngine?.cancel()
                isLocalVoiceActive = false
            }
        }
    }

    // MARK: - Active Thread Layout

    private func activeThreadBody(for task: UltronTask) -> some View {
        let subtitle = subtitleState(for: task)
        let entryDocIDs = Set(slice.entries.flatMap { $0.linkedDocuments.map(\.id) })
        let standaloneDocs = documentStore.documents(forTaskID: task.id).filter { !entryDocIDs.contains($0.id) }
        let streamingSignature = slice.entries.last.map { "\($0.id.uuidString):\($0.displayText.count):\($0.line.steps.count)" } ?? ""

        return ScrollViewReader { scrollProxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        // 1. Inline task summary & live operations header (reuses Wave 1B component)
                        TaskOperationsSummarySection(
                            task: task,
                            liveContext: effectiveLiveContext,
                            style: .inlineHeader,
                            palette: palette,
                            showMetadataPills: true,
                            showUpdatedTimestamp: true,
                            resolvedChannelName: effectiveChannelName,
                            isHostActive: isViewVisible,
                            onOpenChannel: onOpenChannel
                        )
                        .padding(.top, 4)

                        // 2. Task-linked documents not already embedded in a specific assistant turn
                        if !standaloneDocs.isEmpty {
                            standaloneLinkedDocumentsSection(standaloneDocs)
                        }

                        if !slice.entries.isEmpty || showsInlineClarifyCard {
                            Rectangle()
                                .fill(palette.hairline)
                                .frame(height: 0.6)
                                .padding(.vertical, 2)
                        }

                        // 3. Honest syncing / empty thread guidance / strictly attributed conversation entries
                        if slice.entries.isEmpty {
                            if slice.isSyncingSession {
                                syncingThreadBanner
                            } else if !slice.isGeneratingForThisTask {
                                emptyThreadGuidanceSection(for: task)
                            }
                        } else {
                            LazyVStack(alignment: .leading, spacing: 16) {
                                ForEach(slice.entries) { entry in
                                    threadEntryRow(entry)
                                        .id(entry.id)
                                }
                            }
                        }

                        // 4. Waiting / streaming generation feedback
                        if showsWaitingTypingBubble {
                            TypingIndicatorBubble(palette: palette)
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .opacity.combined(with: .offset(y: 4))
                                )
                        } else if showsStreamingProcessingFooter {
                            Text("正在处理...")
                                .font(.system(size: 12.5, weight: .regular))
                                .foregroundStyle(palette.tertiaryInk)
                                .padding(.top, -4)
                                .accessibilityLabel("正在处理回复")
                        }

                        // 5. Inline Clarify Card (reuses Wave 1A ClarifyRequestCard(.inlineThread))
                        if showsInlineClarifyCard, let request = pendingClarifyRequest {
                            inlineClarifySection(for: request)
                                .id(TaskThreadScrollAnchor.clarifyCard)
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .opacity.combined(with: .move(edge: .bottom))
                                )
                        }

                        // Non-lazy bottom scroll anchor with quantized Y observation
                        Color.clear
                            .frame(height: 1)
                            .id(TaskThreadScrollAnchor.bottom)
                            .background {
                                GeometryReader { proxy in
                                    let maxY = proxy.frame(in: .named(TaskThreadScrollCoordinate.name)).maxY
                                    Color.clear.preference(
                                        key: TaskThreadBottomAnchorMaxYKey.self,
                                        value: (maxY / 8).rounded() * 8
                                    )
                                }
                            }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity)
                }
                .coordinateSpace(name: TaskThreadScrollCoordinate.name)
                .scrollDismissesKeyboard(.interactively)
                .ultronScrollEdgeSoft(.vertical)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: TaskThreadViewportHeightKey.self,
                            value: (proxy.size.height / 8).rounded() * 8
                        )
                    }
                }
                .onPreferenceChange(TaskThreadViewportHeightKey.self) { height in
                    guard height > 0 else { return }
                    scrollViewportHeight = height
                    updateNearBottomState()
                }
                .onPreferenceChange(TaskThreadBottomAnchorMaxYKey.self) { maxY in
                    bottomAnchorMaxY = maxY
                    updateNearBottomState()
                }

                // Floating scroll-to-bottom button (sits cleanly inside safe area above bottom bar, zero layout feedback)
                if showScrollToBottomButton {
                    ClarifyScrollToBottomButton(
                        hasUnreadBelowBottom: hasUnreadBelowBottom,
                        palette: palette
                    ) {
                        scrollToBottom(using: scrollProxy, animated: true)
                    }
                    .padding(.trailing, 16)
                    .padding(.bottom, 12)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .scale(scale: 0.84).combined(with: .opacity)
                    )
                }
            }
            .overlay(alignment: .top) {
                if let notice = localNotice {
                    TaskThreadLocalNoticePill(
                        icon: notice.icon,
                        iconColor: notice.iconColor,
                        text: notice.text,
                        actionTitle: notice.undoTaskID != nil ? "撤销" : nil,
                        palette: palette,
                        onAction: {
                            if let undoID = notice.undoTaskID,
                               let liveTask = taskStore.tasks.first(where: { $0.id == undoID }) {
                                Haptics.soft()
                                dismissLocalNotice()
                                onToggleComplete(liveTask)
                            }
                        }
                    )
                    .padding(.top, 8)
                    .padding(.horizontal, 16)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                }
            }
            .animation(
                UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
                value: showScrollToBottomButton
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: showsInlineClarifyCard
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: showsSnoozedClarifyBar
            )
            .animation(
                UltronMotion.resolve(UltronMotion.toast, reduceMotion: reduceMotion),
                value: localNotice
            )
            .ultronSafeAreaBar(edge: .top, palette: palette) {
                TaskThreadTopBar(
                    title: task.trimmedTitle,
                    subtitleState: subtitle,
                    isResolved: task.status == .resolved,
                    isHostActive: isViewVisible,
                    phaseSeed: task.id.hashValue,
                    palette: palette,
                    onBack: {
                        isReplyFocused = false
                        onDismiss()
                    },
                    onOpenDetail: {
                        Haptics.soft()
                        isReplyFocused = false
                        showTaskDetail = true
                    },
                    onToggleComplete: {
                        handleToggleComplete(task)
                    }
                )
            }
            .ultronSafeAreaBar(edge: .bottom, palette: palette) {
                bottomDockBar(for: task)
            }
            .onChange(of: scrollRequestID) { _, _ in
                scrollToBottom(using: scrollProxy, animated: true)
            }
            .onChange(of: slice.entries.count) { oldCount, newCount in
                guard newCount > oldCount else { return }
                if isNearBottom {
                    scrollToBottom(using: scrollProxy, animated: true)
                } else {
                    hasUnreadBelowBottom = true
                }
            }
            .onChange(of: streamingSignature) { _, _ in
                if slice.isGeneratingForThisTask && isNearBottom {
                    scrollToBottom(using: scrollProxy, animated: false)
                }
            }
            .onChange(of: pendingClarifyRequest?.id) { _, newID in
                guard newID != nil, !isClarifySnoozed else { return }
                scrollToClarifyCard(using: scrollProxy)
            }
            .onChange(of: isClarifySnoozed) { oldValue, newValue in
                if oldValue && !newValue && pendingClarifyRequest != nil {
                    scrollToClarifyCard(using: scrollProxy)
                }
            }
            .sheet(isPresented: $showTaskDetail, onDismiss: {
                flushPendingDetailHandoff()
            }) {
                TaskDetailSheetView(
                    taskID: taskID,
                    taskStore: taskStore,
                    documentStore: documentStore,
                    liveContext: effectiveLiveContext,
                    palette: palette,
                    openedFromThread: true,
                    resolvedChannelName: effectiveChannelName,
                    onToggleComplete: { toggledTask in
                        handleToggleComplete(toggledTask)
                    },
                    onToggleStar: onToggleStar,
                    onUpdateTask: onUpdateTask,
                    onDispatchToUltron: onDispatchToUltron.map { _ in
                        { dispatchedTask in
                            pendingDetailHandoff = .dispatchTask(dispatchedTask)
                        }
                    },
                    onOpenDocument: { doc in
                        pendingDetailHandoff = .openDocument(doc)
                    },
                    onOpenChannel: onOpenChannel == nil ? nil : { cid in
                        pendingDetailHandoff = .openChannel(cid)
                    },
                    onOpenTasksTab: nil,
                    channelDestinations: channelDestinations
                )
            }
        }
    }

    // MARK: - Standalone Linked Documents & Empty Thread Guidance

    private func standaloneLinkedDocumentsSection(_ docs: [UltronDocument]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("关联协作文档 · \(docs.count)")
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.secondaryInk)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(docs) { doc in
                    documentCard(for: doc)
                }
            }
        }
    }

    private var syncingThreadBanner: some View {
        HStack(spacing: 8) {
            ProgressView()
                .progressViewStyle(.circular)
                .controlSize(.small)
                .tint(palette.secondaryInk)
            Text("正在同步任务会话记录…")
                .font(.footnote)
                .foregroundStyle(palette.secondaryInk)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("正在同步任务会话记录")
    }

    private func emptyThreadGuidanceSection(for task: UltronTask) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("向 Ultron 询问有关此任务的任何问题，或说明您希望完成的事。")
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(4.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)

            HStack(spacing: 10) {
                if task.status != .resolved {
                    Button {
                        Haptics.tap()
                        _ = dispatchReplyText(
                            "请结合这项任务的背景，直接给我清晰可执行的下一步建议。",
                            for: task,
                            fromVoice: false
                        )
                    } label: {
                        HStack(spacing: 5.5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                            Text("让 Ultron 给出下一步建议")
                                .font(.footnote.weight(.medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8.5)
                        .background(palette.surface, in: Capsule())
                        .overlay {
                            Capsule()
                                .stroke(palette.hairline, lineWidth: 0.75)
                                .allowsHitTesting(false)
                        }
                        .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                }

                if let channelID = effectiveChannelID, let onOpenChannel {
                    Button {
                        Haptics.tap()
                        isReplyFocused = false
                        onOpenChannel(channelID)
                    } label: {
                        HStack(spacing: 4) {
                            Text("在原频道查看上下文")
                                .font(.footnote.weight(.medium))
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8.5)
                        .background(palette.surfaceSoft, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Thread Message Rows

    @ViewBuilder
    private func threadEntryRow(_ entry: TaskThreadEntry) -> some View {
        if entry.line.mine {
            userMessageRow(entry)
        } else {
            assistantMessageRow(entry)
        }
    }

    private func userMessageRow(_ entry: TaskThreadEntry) -> some View {
        let extraAttachments = entry.attachments.filter { !$0.id.hasSuffix("-task-thread") }
        let isAttachmentsExpanded = expandedAttachmentLineIDs.contains(entry.id)
        let bubbleBorder = palette.isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.025)

        return VStack(alignment: .trailing, spacing: 5) {
            HStack {
                Spacer(minLength: 48)
                Text(verbatim: entry.displayText)
                    .font(.body)
                    .lineSpacing(4.5)
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    #if os(macOS)
                    .textSelection(.enabled)
                    #endif
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9.5)
                    .background(
                        channelTint.userBubbleBackground(for: palette.scheme),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(bubbleBorder, lineWidth: 0.6)
                            .allowsHitTesting(false)
                    }
                    .contextMenu {
                        Button {
                            MessageBody.copy(entry.displayText)
                            showLocalNotice(icon: "doc.on.doc", iconColor: palette.secondaryInk, text: "消息已复制")
                        } label: {
                            Label("复制消息", systemImage: "doc.on.doc")
                        }
                    }
            }

            if !extraAttachments.isEmpty {
                userAttachmentsDisclosure(
                    lineID: entry.id,
                    attachments: extraAttachments,
                    expanded: isAttachmentsExpanded
                )
            }

            if entry.showReadReceipt {
                Text("已读")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.trailing, 6)
            } else if entry.isPendingSend {
                Text("发送中…")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.trailing, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func userAttachmentsDisclosure(
        lineID: UUID,
        attachments: [StructuredUserMessage.Attachment],
        expanded: Bool
    ) -> some View {
        let label = attachments.count == 1
            ? "已附带\(attachments[0].title)"
            : "已附带 \(attachments.count) 项上下文"

        return VStack(alignment: .trailing, spacing: 6) {
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    if expanded {
                        expandedAttachmentLineIDs.remove(lineID)
                    } else {
                        expandedAttachmentLineIDs.insert(lineID)
                    }
                }
            } label: {
                HStack(spacing: 4.5) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.secondaryInk)
                    Text(verbatim: label)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(palette.surfaceSoft.opacity(palette.isDark ? 0.66 : 0.84), in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(palette.hairline.opacity(0.82), lineWidth: 0.6)
                        .allowsHitTesting(false)
                }
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(attachments.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 {
                            Rectangle()
                                .fill(palette.hairline)
                                .frame(height: 0.5)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: item.title)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.ink.opacity(0.84))
                            Text(verbatim: item.body)
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.codeSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(palette.hairline.opacity(0.85), lineWidth: 0.65)
                        .allowsHitTesting(false)
                }
                .padding(.leading, 36)
            }
        }
    }

    private func assistantMessageRow(_ entry: TaskThreadEntry) -> some View {
        let hasSteps = !entry.line.steps.isEmpty
        let isStepsExpanded = expandedActivityLineIDs.contains(entry.id)

        return VStack(alignment: .leading, spacing: 10) {
            if hasSteps {
                TaskThreadActivityRow(
                    lineID: entry.id,
                    steps: entry.line.steps,
                    isActive: entry.isStreaming,
                    isHostActive: isViewVisible,
                    isExpanded: isStepsExpanded,
                    palette: palette,
                    onToggle: {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            if isStepsExpanded {
                                expandedActivityLineIDs.remove(entry.id)
                            } else {
                                expandedActivityLineIDs.insert(entry.id)
                            }
                        }
                    }
                )
            }

            if !entry.displayText.isEmpty {
                MessageBody(
                    text: entry.displayText,
                    plain: entry.isStreaming,
                    showCopyFeedback: { feedback in
                        showLocalNotice(icon: "doc.on.doc", iconColor: Color.jade, text: feedback)
                    }
                )
                .equatable()
                .foregroundStyle(palette.ink)
            } else if !entry.linkedDocuments.isEmpty && !entry.isStreaming {
                Text("已为你整理为协作文档，轻点下方卡片即可查阅与勾选。")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
            }

            if entry.isStreaming,
               let docTitle = entry.streamingDocumentTitle,
               let docKind = entry.streamingDocumentKind {
                StreamingDocumentPillView(
                    title: docTitle,
                    kind: docKind,
                    palette: palette
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
            }

            if !entry.isStreaming && !entry.linkedDocuments.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(entry.linkedDocuments) { doc in
                        documentCard(for: doc)
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func documentCard(for document: UltronDocument) -> some View {
        let card = TaskThreadDocumentCard(
            document: document,
            palette: palette,
            onOpen: {
                isReplyFocused = false
                onOpenDocument(document)
            }
        )
        if let documentZoomNamespace {
            card.ultronZoomSource(
                id: Self.documentZoomSourceID(for: document.id),
                in: documentZoomNamespace,
                cornerRadius: 15
            )
        } else {
            card
        }
    }

    // MARK: - Inline Clarify Section (Reuses Wave 1A ClarifyRequestCard(.inlineThread))

    private func inlineClarifySection(for request: ClarifyRequest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 5.5) {
                    TaskStatusIndicatorView(
                        state: .awaitingReview(needsInput: true),
                        size: .inline,
                        palette: palette,
                        isActive: false,
                        phaseSeed: taskID.hashValue
                    )
                    .accessibilityHidden(true)

                    Text("需要您补充说明")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.taskNeedsInputAmber)
                }

                Spacer(minLength: 8)

                if let onDismissClarifyTemporarily {
                    Button {
                        guard !isSubmittingClarify else { return }
                        Haptics.soft()
                        onDismissClarifyTemporarily(request)
                    } label: {
                        Text("暂时隐藏")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSubmittingClarify)
                    .accessibilityLabel("暂时隐藏提问卡片")
                }

                Button {
                    guard !isSubmittingClarify else { return }
                    Haptics.soft()
                    onCancelClarify(request)
                } label: {
                    Text("跳过")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.tertiaryInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isSubmittingClarify)
                .accessibilityLabel("跳过此提问并通知服务端")
            }

            ClarifyRequestCard(
                request: request,
                palette: palette,
                accentColor: clarifyAccentColor,
                presentationStyle: .inlineThread,
                isSubmitting: isSubmittingClarify,
                draft: clarifyDraft,
                onSubmit: { answers in
                    onSubmitClarify(request, answers)
                },
                onCancel: {
                    onCancelClarify(request)
                },
                onDismissTemporarily: onDismissClarifyTemporarily.map { handler in
                    { handler(request) }
                }
            )
        }
        .padding(.top, 4)
    }

    // MARK: - Bottom Dock Bar (Snoozed Bar + Optional Voice Bar + Adaptive Reply Composer)

    private func bottomDockBar(for task: UltronTask) -> some View {
        VStack(spacing: ClarifyCardMetrics.composerGap) {
            if !isLiveConnected {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color.amberWarm)
                        .frame(width: 6.5, height: 6.5)
                        .accessibilityHidden(true)
                    Text("当前未连接 Hermes，恢复连接后可继续推进任务")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(palette.surface, in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(palette.hairline, lineWidth: 0.65)
                        .allowsHitTesting(false)
                }
            }

            if showsSnoozedClarifyBar, let request = pendingClarifyRequest {
                ClarifySnoozedBar(
                    isUndoWindowActive: isClarifyUndoWindowActive,
                    questionPreview: request.questions.first?.question ?? "",
                    isSubmitting: isSubmittingClarify,
                    palette: palette,
                    accentColor: clarifyAccentColor,
                    onRestore: {
                        onRestoreClarify?(request)
                    },
                    onSkipToServer: {
                        onCancelClarify(request)
                    }
                )
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity)
                )
            }

            if isLocalVoiceActive, let engine = voiceEngine {
                TaskThreadVoiceDictationBar(
                    engine: engine,
                    palette: palette,
                    onTranscriptChange: { liveTranscript in
                        mergeVoiceTranscript(liveTranscript)
                    },
                    onError: { message in
                        isLocalVoiceActive = false
                        voiceSessionTask?.cancel()
                        voiceSessionTask = nil
                        showLocalNotice(icon: "exclamationmark.triangle.fill", iconColor: Color.amberWarm, text: message)
                    },
                    onAutoFinished: { finalText in
                        mergeVoiceTranscript(finalText)
                        isLocalVoiceActive = false
                        voiceSessionTask = nil
                    },
                    onCancel: {
                        cancelLocalVoiceDictation(engine: engine)
                    },
                    onFinish: {
                        finishLocalVoiceDictation(engine: engine)
                    }
                )
                .transition(
                    reduceMotion
                        ? .opacity
                        : .move(edge: .bottom).combined(with: .opacity)
                )
            }

            TaskThreadReplyComposer(
                taskID: task.id,
                draft: $replyDraft,
                isFocused: $isReplyFocused,
                isVoiceActive: isLocalVoiceActive,
                isVoiceAvailable: canTriggerVoiceInput,
                isTaskResolved: task.status == .resolved,
                hasChannelLink: effectiveChannelID != nil && onOpenChannel != nil,
                attachLocalSchedule: attachLocalSchedule,
                attachPersonalMemory: attachPersonalMemory,
                palette: palette,
                onSubmit: {
                    submitDraftIfPossible(for: task)
                },
                onTapVoice: {
                    handleVoiceButtonTap()
                },
                onInsertPrompt: { prompt in
                    Haptics.soft()
                    if replyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        replyDraft = prompt
                    } else {
                        replyDraft = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines) + "\n" + prompt
                    }
                    isReplyFocused = true
                },
                onOpenDetail: {
                    Haptics.soft()
                    isReplyFocused = false
                    showTaskDetail = true
                },
                onOpenChannel: {
                    if let cid = effectiveChannelID {
                        Haptics.tap()
                        isReplyFocused = false
                        onOpenChannel?(cid)
                    }
                }
            )
        }
        .frame(maxWidth: 720)
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    // MARK: - Removed Task Empty State

    private var removedTaskBody: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle")
                .font(.title2)
                .foregroundStyle(palette.tertiaryInk)
                .accessibilityHidden(true)

            Text("该任务已移除")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryInk)

            Button {
                Haptics.tap()
                onDismiss()
            } label: {
                Text("返回")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                    .background(palette.surfaceSoft, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ultronSafeAreaBar(edge: .top, palette: palette) {
            HStack {
                Button {
                    Haptics.tap()
                    onDismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .floatingCircleSurface(palette, size: 38)
                }
                .buttonStyle(PressScaleStyle(scale: 0.93))
                .accessibilityLabel("返回")

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
    }

    // MARK: - Actions & Lifecycle Helpers

    private func handleToggleComplete(_ targetTask: UltronTask) {
        let wasResolved = (targetTask.status == .resolved)
        if wasResolved {
            Haptics.soft()
            dismissLocalNotice()
            onToggleComplete(targetTask)
        } else {
            Haptics.success()
            if !reduceMotion {
                let startedAt = Date()
                completionBurstStart = startedAt
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1_300))
                    if completionBurstStart == startedAt {
                        completionBurstStart = nil
                    }
                }
            }
            onToggleComplete(targetTask)
            let title = targetTask.trimmedTitle
            let shortTitle = title.count > 16 ? String(title.prefix(15)) + "…" : title
            showLocalNotice(
                icon: "checkmark.circle.fill",
                iconColor: Color.jade,
                text: "已完成「\(shortTitle)」",
                undoTaskID: targetTask.id,
                duration: 4.2
            )
        }
    }

    private func submitDraftIfPossible(for task: UltronTask) {
        if isLocalVoiceActive, let engine = voiceEngine {
            let finalVoice = engine.stop()
            mergeVoiceTranscript(finalVoice)
            isLocalVoiceActive = false
            voiceSessionTask?.cancel()
            voiceSessionTask = nil
        }

        let clean = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let accepted = dispatchReplyText(clean, for: task, fromVoice: usedVoiceForDraft)
        if accepted {
            replyDraft = ""
            usedVoiceForDraft = false
            isReplyFocused = false
        }
    }

    @discardableResult
    private func dispatchReplyText(_ text: String, for task: UltronTask, fromVoice: Bool) -> Bool {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        let accepted = onSendReply(task, clean, fromVoice)
        if accepted {
            Haptics.tap()
            hasUnreadBelowBottom = false
            scrollRequestID &+= 1
        } else {
            Haptics.warning()
            let hasDraft = !replyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            showLocalNotice(
                icon: isLiveConnected ? "exclamationmark.circle" : "wifi.slash",
                iconColor: Color.amberWarm,
                text: isLiveConnected
                    ? (hasDraft ? "当前暂无法发送，草稿已保留" : "当前暂无法发送，请稍后再试")
                    : "请先连接 Hermes 后再发送"
            )
        }
        return accepted
    }

    private func handleVoiceButtonTap() {
        if let onStartVoiceInput {
            Haptics.tap()
            isReplyFocused = false
            onStartVoiceInput()
            return
        }
        guard let engine = voiceEngine else { return }
        if isLocalVoiceActive {
            finishLocalVoiceDictation(engine: engine)
        } else {
            startLocalVoiceDictation(engine: engine)
        }
    }

    private func startLocalVoiceDictation(engine: VoiceCaptureEngine) {
        Haptics.tap()
        isReplyFocused = false
        voiceBaseDraft = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        isLocalVoiceActive = true
        voiceSessionTask?.cancel()
        voiceSessionTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            await engine.start(localeIdentifier: "zh-CN")
            guard !Task.isCancelled else { return }
            if case .error(let message) = engine.state {
                isLocalVoiceActive = false
                voiceSessionTask = nil
                showLocalNotice(icon: "exclamationmark.triangle.fill", iconColor: Color.amberWarm, text: message)
            }
        }
    }

    private func finishLocalVoiceDictation(engine: VoiceCaptureEngine) {
        Haptics.soft()
        voiceSessionTask?.cancel()
        voiceSessionTask = nil
        let finalText = engine.stop()
        mergeVoiceTranscript(finalText)
        isLocalVoiceActive = false
        if !replyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            usedVoiceForDraft = true
        }
    }

    private func cancelLocalVoiceDictation(engine: VoiceCaptureEngine) {
        Haptics.soft()
        voiceSessionTask?.cancel()
        voiceSessionTask = nil
        engine.cancel()
        replyDraft = voiceBaseDraft
        isLocalVoiceActive = false
    }

    private func mergeVoiceTranscript(_ transcript: String) {
        let clean = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        usedVoiceForDraft = true
        if voiceBaseDraft.isEmpty {
            replyDraft = clean
        } else {
            replyDraft = voiceBaseDraft + "\n" + clean
        }
    }

    private func updateNearBottomState() {
        guard scrollViewportHeight > 0 else { return }
        let nextNearBottom = bottomAnchorMaxY <= scrollViewportHeight + 76
        if nextNearBottom != isNearBottom {
            isNearBottom = nextNearBottom
            if nextNearBottom {
                hasUnreadBelowBottom = false
            }
        }
    }

    private func scrollToBottom(using proxy: ScrollViewProxy, animated: Bool) {
        hasUnreadBelowBottom = false
        if animated {
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                proxy.scrollTo(TaskThreadScrollAnchor.bottom, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(TaskThreadScrollAnchor.bottom, anchor: .bottom)
        }
    }

    private func scrollToClarifyCard(using proxy: ScrollViewProxy) {
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            proxy.scrollTo(TaskThreadScrollAnchor.clarifyCard, anchor: .bottom)
        }
    }

    private func flushPendingDetailHandoff() {
        guard let handoff = pendingDetailHandoff else { return }
        pendingDetailHandoff = nil
        switch handoff {
        case .openDocument(let doc):
            onOpenDocument(doc)
        case .openChannel(let channelID):
            onOpenChannel?(channelID)
        case .dispatchTask(let task):
            onDispatchToUltron?(task)
        }
    }

    private func showLocalNotice(
        icon: String,
        iconColor: Color,
        text: String,
        undoTaskID: UUID? = nil,
        duration: Double = 2.4
    ) {
        localNoticeTask?.cancel()
        let notice = LocalNotice(icon: icon, iconColor: iconColor, text: text, undoTaskID: undoTaskID)
        localNotice = notice
        let noticeID = notice.id
        localNoticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            if localNotice?.id == noticeID {
                localNotice = nil
            }
        }
    }

    private func dismissLocalNotice() {
        localNoticeTask?.cancel()
        localNoticeTask = nil
        localNotice = nil
    }
}

private struct TaskCompletionBurst: View {
    let startDate: Date
    @State private var progress: CGFloat = 0

    private let colors: [Color] = [.vermilion, .amberWarm, .jade, .blue, .pink]

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                guard progress < 1 else { return }
                let center = CGPoint(x: size.width * 0.5, y: size.height * 0.42)
                for index in 0..<12 {
                    let angle = Double(index) * (Double.pi * 2 / 12) - Double.pi / 2
                    let distance = CGFloat(28 + (index % 3) * 5) + progress * 100
                    let x = center.x + CGFloat(cos(angle)) * distance
                    let y = center.y + CGFloat(sin(angle)) * distance + progress * progress * 34
                    let rect = CGRect(x: x - 3, y: y - 5, width: 6, height: 10)
                    let shape = Path(roundedRect: rect, cornerRadius: 1.5)
                    context.fill(shape, with: .color(colors[index % colors.count].opacity(1 - progress)))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .onAppear {
                withAnimation(.easeOut(duration: 1.1)) {
                    progress = 1
                }
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 1. Task Thread Top Navigation Bar

private struct TaskThreadTopBar: View {
    let title: String
    let subtitleState: TaskThreadSubtitleState
    let isResolved: Bool
    let isHostActive: Bool
    let phaseSeed: Int
    let palette: UltronPalette
    let onBack: () -> Void
    let onOpenDetail: () -> Void
    let onToggleComplete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var subtitleColor: Color {
        switch subtitleState {
        case .inProgress:
            return palette.taskRunningArc
        case .needsInput:
            return palette.taskNeedsInputAmber
        case .awaitingReview, .reviewContent, .channelBound, .idle:
            return palette.secondaryInk
        }
    }

    var body: some View {
        let subtitleText = subtitleState.displayText

        UltronGlassContainer(spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    Haptics.tap()
                    onBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .floatingCircleSurface(palette, size: 38)
                }
                .buttonStyle(PressScaleStyle(scale: 0.93))
                .accessibilityLabel("返回")

                Button(action: onOpenDetail) {
                    VStack(alignment: .center, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: isResolved ? "checkmark.circle.fill" : "checklist")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(isResolved ? palette.taskReviewEmerald : palette.secondaryInk)
                                .accessibilityHidden(true)

                            Text(verbatim: title)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(palette.ink)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        if let subtitleText {
                            HStack(spacing: 4.5) {
                                if subtitleState.showsRunningSpinner {
                                    TaskStatusIndicatorView(
                                        state: .inProgress,
                                        size: .headerPill,
                                        palette: palette,
                                        isActive: isHostActive,
                                        phaseSeed: phaseSeed
                                    )
                                    .accessibilityHidden(true)
                                }

                                Text(verbatim: subtitleText)
                                    .font(.system(size: 11.5, weight: subtitleState.showsRunningSpinner ? .medium : .regular))
                                    .foregroundStyle(subtitleColor)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .contentTransition(.numericText())
                            }
                            .animation(
                                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                                value: subtitleState
                            )
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .accessibilityLabel(
                    subtitleText.map { "任务：\(title)，\($0)" } ?? "任务：\(title)"
                )
                .accessibilityHint("轻点打开任务详情面板")

                Button(action: onToggleComplete) {
                    Group {
                        if isResolved {
                            Image(systemName: "checkmark")
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(palette.composerActionForeground)
                                .frame(width: 38, height: 38)
                                .background(palette.composerActionFill, in: Circle())
                                .shadow(color: palette.contactShadow, radius: 4, x: 0, y: 2)
                        } else {
                            Image(systemName: "checkmark")
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundStyle(palette.secondaryInk)
                                .floatingCircleSurface(palette, size: 38)
                        }
                    }
                    .contentShape(Circle())
                    .animation(
                        UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion),
                        value: isResolved
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .accessibilityLabel(isResolved ? "重新打开任务" : "标记任务为已完成")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
    }
}

// MARK: - 2. Large Miniature Document Preview Card (Duet Task Thread Deliverable Card)

private struct TaskThreadDocumentCard: View {
    let document: UltronDocument
    let palette: UltronPalette
    let onOpen: () -> Void

    private var resolvedTitle: String {
        let trimmed = document.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名\(document.kind.title)" : trimmed
    }

    private var previewLines: [MiniatureLine] {
        Self.extractPreviewLines(from: document.content, limit: 6)
    }

    private var metadataSubtitle: String {
        let stamp = TaskThreadDateFormatter.updatedStamp(for: document.updatedAt)
        let progress = document.checklistProgress
        if progress.total > 0 {
            return "更新于 \(stamp) · \(progress.completed)/\(progress.total)"
        }
        return "更新于 \(stamp)"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        let lines = previewLines
        let subtitle = metadataSubtitle

        Button {
            Haptics.tap()
            onOpen()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                // Upper miniature first-screen preview
                ZStack(alignment: .topLeading) {
                    Color.white

                    VStack(alignment: .leading, spacing: 4.5) {
                        Text(verbatim: resolvedTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(UltronPalette(scheme: .light).ink.opacity(0.90))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if lines.isEmpty {
                            Text("空白\(document.kind.title)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(UltronPalette(scheme: .light).tertiaryInk.opacity(0.80))
                                .padding(.top, 4)
                        } else {
                            VStack(alignment: .leading, spacing: 3.5) {
                                ForEach(lines) { item in
                                    miniatureLineView(item)
                                }
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(height: 128, alignment: .topLeading)
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.0), location: 0.0),
                            .init(color: Color.white.opacity(0.94), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 28)
                    .allowsHitTesting(false)
                }
                .clipped()

                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 0.6)

                // Lower metadata bar + trailing arrow circle
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(verbatim: resolvedTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Text(verbatim: subtitle)
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    ZStack {
                        Circle()
                            .fill(palette.surfaceSoft)
                            .frame(width: 26, height: 26)

                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.ink.opacity(0.82))
                    }
                    .accessibilityHidden(true)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(palette.surface)
            }
            .frame(maxWidth: 320, alignment: .leading)
            .background(palette.surface, in: shape)
            .clipShape(shape)
            .overlay {
                shape
                    .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
            .shadow(color: palette.contactShadow, radius: 4, x: 0, y: 1.5)
            .shadow(color: palette.isDark ? .clear : palette.shadow, radius: 10, x: 0, y: 4)
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityLabel("打开\(document.kind.title)：\(resolvedTitle)，\(subtitle)")
    }

    @ViewBuilder
    private func miniatureLineView(_ line: MiniatureLine) -> some View {
        let palette = UltronPalette(scheme: .light)
        switch line.kind {
        case .heading:
            Text(verbatim: line.text)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(palette.ink.opacity(0.84))
                .lineLimit(1)
                .truncationMode(.tail)
        case .checklist(let checked):
            HStack(alignment: .center, spacing: 4.5) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(checked ? palette.taskReviewEmerald.opacity(0.85) : Color.clear)
                    .overlay {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .stroke(
                                checked ? palette.taskReviewEmerald : palette.tertiaryInk.opacity(0.55),
                                lineWidth: 0.75
                            )
                    }
                    .frame(width: 7.5, height: 7.5)

                Text(verbatim: line.text)
                    .font(.system(size: 9))
                    .foregroundStyle(checked ? palette.tertiaryInk : palette.secondaryInk)
                    .strikethrough(checked, color: palette.tertiaryInk.opacity(0.70))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        case .bullet:
            HStack(alignment: .center, spacing: 4.5) {
                Circle()
                    .fill(palette.tertiaryInk.opacity(0.75))
                    .frame(width: 3, height: 3)

                Text(verbatim: line.text)
                    .font(.system(size: 9))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        case .code:
            Text(verbatim: line.text)
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(palette.codeSurface, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        case .body:
            Text(verbatim: line.text)
                .font(.system(size: 9))
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(2)
                .truncationMode(.tail)
        }
    }

    private struct MiniatureLine: Identifiable {
        enum Kind {
            case heading
            case checklist(checked: Bool)
            case bullet
            case code
            case body
        }

        let id: String
        let kind: Kind
        let text: String
    }

    /// 仅解析文档前 18 行保持 O(1) 渲染开销。
    private static func extractPreviewLines(from content: String, limit: Int) -> [MiniatureLine] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        let head = trimmed
            .split(separator: "\n", maxSplits: 18, omittingEmptySubsequences: false)
            .prefix(18)
            .joined(separator: "\n")

        let sections = DocumentBlockParser.parseSections(head)
        var result: [MiniatureLine] = []
        result.reserveCapacity(limit)

        for section in sections {
            if let heading = section.heading {
                let cleaned = stripInlineMarkdown(heading)
                if !cleaned.isEmpty {
                    result.append(MiniatureLine(id: "h-\(section.id)", kind: .heading, text: cleaned))
                    if result.count >= limit { return result }
                }
            }
            for block in section.blocks {
                switch block {
                case .checklist(let id, _, let checked, let text):
                    let cleaned = stripInlineMarkdown(text)
                    if !cleaned.isEmpty {
                        result.append(MiniatureLine(id: id, kind: .checklist(checked: checked), text: cleaned))
                    }
                case .bullet(let id, _, let text):
                    let cleaned = stripInlineMarkdown(text)
                    if !cleaned.isEmpty {
                        result.append(MiniatureLine(id: id, kind: .bullet, text: cleaned))
                    }
                case .numbered(let id, _, let number, let text):
                    let cleaned = stripInlineMarkdown(text)
                    if !cleaned.isEmpty {
                        result.append(MiniatureLine(id: id, kind: .body, text: "\(number) \(cleaned)"))
                    }
                case .paragraph(let id, let text):
                    let cleaned = stripInlineMarkdown(text.replacingOccurrences(of: "\n", with: " "))
                    if !cleaned.isEmpty {
                        result.append(MiniatureLine(id: id, kind: .body, text: cleaned))
                    }
                case .quote(let id, let text):
                    let cleaned = stripInlineMarkdown(text.replacingOccurrences(of: "\n", with: " "))
                    if !cleaned.isEmpty {
                        result.append(MiniatureLine(id: id, kind: .body, text: cleaned))
                    }
                case .code(let id, _, let code):
                    let firstLine = code
                        .split(separator: "\n", omittingEmptySubsequences: true)
                        .first
                        .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
                    if !firstLine.isEmpty {
                        result.append(MiniatureLine(id: id, kind: .code, text: firstLine))
                    }
                case .divider:
                    continue
                }
                if result.count >= limit { return result }
            }
        }
        return result
    }

    private static func stripInlineMarkdown(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 3. Collapsible Tool Activity Row (Real Line.steps Only)

private struct TaskThreadActivityRow: View {
    let lineID: UUID
    let steps: [ActivityStep]
    let isActive: Bool
    let isHostActive: Bool
    let isExpanded: Bool
    let palette: UltronPalette
    let onToggle: () -> Void

    private var hasFailed: Bool {
        steps.contains { $0.state == .failed }
    }

    private var hasPendingPause: Bool {
        !isActive && steps.contains { $0.state == .running }
    }

    private var summaryLabel: String {
        var phases: [String] = []
        for step in steps {
            let phase = Self.concisePhaseLabel(for: step.title, active: isActive && step.state == .running)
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

    var body: some View {
        let label = summaryLabel
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

        VStack(alignment: .leading, spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: 6.5) {
                    if isActive {
                        TaskStatusIndicatorView(
                            state: .inProgress,
                            size: .inline,
                            palette: palette,
                            isActive: isHostActive,
                            phaseSeed: lineID.hashValue
                        )
                        .accessibilityHidden(true)
                    } else if hasFailed || hasPendingPause {
                        Image(systemName: hasFailed ? "exclamationmark.circle.fill" : "clock.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.amberWarm)
                            .accessibilityHidden(true)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.jade)
                            .accessibilityHidden(true)
                    }

                    Text(verbatim: label)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isActive ? palette.ink : palette.secondaryInk)
                        .contentTransition(.numericText(value: Double(steps.count)))
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityHint(isExpanded ? "轻点收起执行步骤" : "轻点展开执行步骤")

            if isExpanded {
                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 0.5)
                    .padding(.horizontal, 11)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(steps) { step in
                        stepDetailRow(step)
                    }
                }
                .padding(.horizontal, 11.5)
                .padding(.vertical, 9.5)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(palette.surfaceSoft.opacity(palette.isDark ? 0.65 : 0.78), in: shape)
        .overlay {
            shape
                .stroke(palette.hairline.opacity(0.85), lineWidth: 0.65)
                .allowsHitTesting(false)
        }
    }

    private func stepDetailRow(_ step: ActivityStep) -> some View {
        let cleanTitle = step.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = cleanTitle.isEmpty ? "执行操作" : cleanTitle
        let cleanDetail: String? = {
            guard let raw = step.detail?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  raw.caseInsensitiveCompare(displayTitle) != .orderedSame else {
                return nil
            }
            return raw
        }()

        return HStack(alignment: .top, spacing: 8) {
            stepIcon(for: step)
                .frame(width: 16, height: 16, alignment: .center)
                .padding(.top, 0.5)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: displayTitle)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.ink.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)

                if let cleanDetail {
                    Text(verbatim: cleanDetail)
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func stepIcon(for step: ActivityStep) -> some View {
        switch step.state {
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.jade)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color.amberWarm)
        case .running:
            TaskStatusIndicatorView(
                state: .inProgress,
                size: .inline,
                palette: palette,
                isActive: isHostActive && isActive,
                phaseSeed: step.id.hashValue
            )
        }
    }

    private static func concisePhaseLabel(for rawTitle: String, active: Bool) -> String {
        let t = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let suffix = active ? "中" : ""
        if ["查", "搜", "读", "获取", "检索", "日历", "提醒", "健康", "search", "read", "fetch", "list"]
            .contains(where: { t.contains($0) }) {
            return "查阅\(suffix)"
        }
        if ["核对", "校验", "分析", "对比", "偏好", "规则", "check", "verify", "analy"]
            .contains(where: { t.contains($0) }) {
            return "核对\(suffix)"
        }
        if ["整理", "生成", "总结", "草稿", "编写", "规划", "梳理", "draft", "summar", "plan"]
            .contains(where: { t.contains($0) }) {
            return "整理\(suffix)"
        }
        if ["写", "保存", "归档", "创建", "执行", "运行", "write", "save", "run", "exec"]
            .contains(where: { t.contains($0) }) {
            return "执行\(suffix)"
        }
        return active ? "处理中" : "已处理"
    }
}

// MARK: - 4. Bottom Reply Composer (AdaptiveComposerContainer, No Waveform Button)

private struct TaskThreadReplyComposer: View {
    let taskID: UUID
    @Binding var draft: String
    var isFocused: FocusState<Bool>.Binding
    let isVoiceActive: Bool
    let isVoiceAvailable: Bool
    let isTaskResolved: Bool
    let hasChannelLink: Bool
    let attachLocalSchedule: Binding<Bool>?
    let attachPersonalMemory: Binding<Bool>?
    let palette: UltronPalette
    let onSubmit: () -> Void
    let onTapVoice: () -> Void
    let onInsertPrompt: (String) -> Void
    let onOpenDetail: () -> Void
    let onOpenChannel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let actionSize = UltronDockMetrics.composerActionSize

        // Explicitly pass labeled `leading:` / `field:` / `trailing:` inside parentheses
        // so Swift SE-0286 multi-trailing-closure forward scanning never binds `onStackedChange`.
        AdaptiveComposerContainer(
            text: draft,
            sessionIdentity: "task-thread-\(taskID.uuidString)",
            hasLeading: true,
            leadingReserveWidth: actionSize,
            trailingTypingReserveWidth: actionSize * 2 + 4,
            cornerRadiusSingle: UltronDockMetrics.composerCornerRadius,
            cornerRadiusStacked: UltronDockMetrics.composerExpandedCornerRadius,
            minHeight: UltronDockMetrics.composerMinHeight,
            isFocused: isFocused.wrappedValue,
            isVoiceActive: isVoiceActive,
            isVoiceCancelling: false,
            palette: palette,
            appliesGlassShell: true,
            onStackedChange: nil,
            leading: {
                plusActionsMenu(actionSize: actionSize)
            },
            field: {
                TextField("添加回复", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .foregroundStyle(palette.ink)
                    .lineLimit(1...6)
                    .focused(isFocused)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    #if os(macOS)
                    .onSubmit {
                        onSubmit()
                    }
                    #endif
                    .accessibilityLabel("添加回复")
            },
            trailing: {
                trailingActionControl(actionSize: actionSize)
                    .animation(
                        UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
                        value: hasDraft
                    )
                    .animation(
                        UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
                        value: isVoiceActive
                    )
            }
        )
    }

    private func plusActionsMenu(actionSize: CGFloat) -> some View {
        Menu {
            if let attachLocalSchedule {
                Button {
                    Haptics.soft()
                    attachLocalSchedule.wrappedValue.toggle()
                } label: {
                    Label(
                        attachLocalSchedule.wrappedValue ? "已附带今日日程上下文" : "附带今日日程上下文",
                        systemImage: attachLocalSchedule.wrappedValue ? "checkmark.circle.fill" : "calendar"
                    )
                }
            }

            if let attachPersonalMemory {
                Button {
                    Haptics.soft()
                    attachPersonalMemory.wrappedValue.toggle()
                } label: {
                    Label(
                        attachPersonalMemory.wrappedValue ? "已附带个人记忆" : "附带个人记忆",
                        systemImage: attachPersonalMemory.wrappedValue ? "checkmark.circle.fill" : "brain.head.profile"
                    )
                }
            }

            if attachLocalSchedule != nil || attachPersonalMemory != nil {
                Divider()
            }

            if !isTaskResolved {
                Button {
                    onInsertPrompt("请结合当前进展，给我下一步的具体执行建议。")
                } label: {
                    Label("请给出下一步建议", systemImage: "sparkles")
                }

                Button {
                    onInsertPrompt("请把这项任务的要点整理成一份可勾选的协作文档。")
                } label: {
                    Label("整理成协作文档", systemImage: "doc.text")
                }
            }

            Button {
                onOpenDetail()
            } label: {
                Label("查看任务详情", systemImage: "info.circle")
            }

            if hasChannelLink {
                Button {
                    onOpenChannel()
                } label: {
                    Label("在原频道查看完整上下文", systemImage: "bubble.left.and.bubble.right")
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(palette.secondaryInk)
                .frame(width: actionSize, height: actionSize)
                .contentShape(Circle())
        }
        #if os(macOS)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        #endif
        .accessibilityLabel("任务线程快捷操作")
    }

    @ViewBuilder
    private func trailingActionControl(actionSize: CGFloat) -> some View {
        if isVoiceActive {
            Button(action: onTapVoice) {
                Image(systemName: "checkmark")
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(Color.white)
                    .frame(width: actionSize, height: actionSize)
                    .background(Color.vermilion, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.90))
            .transition(reduceMotion ? .opacity : .scale(scale: 0.72).combined(with: .opacity))
            .accessibilityLabel("完成语音听写")
        } else {
            HStack(spacing: 4) {
                Button(action: onTapVoice) {
                    Image(systemName: "mic")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(isVoiceAvailable ? palette.secondaryInk : palette.tertiaryInk.opacity(0.55))
                        .frame(width: actionSize, height: actionSize)
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.90))
                .disabled(!isVoiceAvailable)
                .accessibilityLabel("语音输入回复")

                if hasDraft {
                    Button(action: onSubmit) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(palette.composerActionForeground)
                            .frame(width: actionSize, height: actionSize)
                            .background(palette.composerActionFill, in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.90))
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.72).combined(with: .opacity))
                    .accessibilityLabel("发送任务回复")
                }
            }
        }
    }
}

// MARK: - 5. Isolated On-Device Voice Dictation Leaf

/// 仅在本地语音听写激活时挂载的叶子视图，隔离 `VoiceCaptureEngine` 高频音量更新不触发父视图重排。
@MainActor
private struct TaskThreadVoiceDictationBar: View {
    @ObservedObject var engine: VoiceCaptureEngine
    let palette: UltronPalette
    let onTranscriptChange: (String) -> Void
    let onError: (String) -> Void
    let onAutoFinished: (String) -> Void
    let onCancel: () -> Void
    let onFinish: () -> Void

    @State private var hadEnteredListening = false

    private static let barFactors: [CGFloat] = [0.55, 0.85, 1.0, 0.78, 0.50]

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(width: 28, height: 28)
                    .background(palette.surfaceSoft, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.90))
            .accessibilityLabel("取消语音听写")

            HStack(spacing: 7) {
                PulseDot(color: .vermilion, size: 4.5, active: engine.state == .listening)
                    .frame(width: 10, height: 10)

                if engine.state == .requesting {
                    Text("正在准备端侧听写…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)
                } else {
                    HStack(spacing: 2.5) {
                        ForEach(0..<Self.barFactors.count, id: \.self) { idx in
                            let height = 5 + max(0.08, engine.audioLevel) * 13 * Self.barFactors[idx]
                            Capsule()
                                .fill(Color.vermilion.opacity(0.85))
                                .frame(width: 2.5, height: height)
                        }
                    }
                    .frame(height: 18)

                    Text("端侧听写中 · \(engine.formattedElapsed)")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)

            Button(action: onFinish) {
                Text("完成")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.vermilion, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityLabel("完成语音听写并填入输入框")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(palette.surface, in: Capsule())
        .overlay {
            Capsule()
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .shadow(color: palette.contactShadow, radius: 4, x: 0, y: 2)
        .onChange(of: engine.transcript) { _, newValue in
            onTranscriptChange(newValue)
        }
        .onChange(of: engine.state) { _, newState in
            switch newState {
            case .listening:
                hadEnteredListening = true
            case .error(let message):
                onError(message)
            case .idle:
                if hadEnteredListening {
                    hadEnteredListening = false
                    onAutoFinished(engine.transcript)
                }
            case .requesting:
                break
            }
        }
    }
}

// MARK: - 6. Lightweight In-Thread Notice / Undo Pill

private struct TaskThreadLocalNoticePill: View {
    let icon: String
    let iconColor: Color
    let text: String
    let actionTitle: String?
    let palette: UltronPalette
    let onAction: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)

            Text(verbatim: text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.ink)
                .lineLimit(1)

            if let actionTitle {
                Rectangle()
                    .fill(palette.hairline)
                    .frame(width: 0.75, height: 12)
                    .accessibilityHidden(true)

                Button(action: onAction) {
                    Text(verbatim: actionTitle)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.vermilion)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(palette.surface, in: Capsule())
        .overlay {
            Capsule()
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .shadow(color: palette.contactShadow, radius: 4, x: 0, y: 2)
        .shadow(color: palette.shadow, radius: 10, x: 0, y: 4)
    }
}

// MARK: - Private Scroll Keys & Date Formatter

private enum TaskThreadScrollCoordinate {
    static let name = "TaskThreadScrollSpace"
}

private enum TaskThreadScrollAnchor: Hashable {
    case clarifyCard
    case bottom
}

private struct TaskThreadViewportHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct TaskThreadBottomAnchorMaxYKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private final class TaskThreadDateFormatter: @unchecked Sendable {
    private static let shared = TaskThreadDateFormatter()
    private let lock = NSLock()

    private let hourMinute: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    private let monthDayTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hans_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    static func updatedStamp(for date: Date, calendar: Calendar = .current) -> String {
        shared.formatUpdatedStamp(for: date, calendar: calendar)
    }

    private func formatUpdatedStamp(for date: Date, calendar: Calendar) -> String {
        lock.lock()
        defer { lock.unlock() }
        if calendar.isDateInToday(date) {
            return hourMinute.string(from: date)
        }
        return monthDayTime.string(from: date)
    }
}
#endif
