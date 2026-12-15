import Foundation
import Network
import Combine

struct ActivityStep: Identifiable, Equatable, Sendable {
    enum State: String, Equatable, Sendable {
        case running, done, failed
    }

    let id: String
    var title: String
    var detail: String?
    var state: State
    var timestamp: Date

    init(
        id: String = UUID().uuidString,
        title: String,
        detail: String? = nil,
        state: State = .running,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.state = state
        self.timestamp = timestamp
    }
}

struct ApprovalNotice: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case approval, clarify
    }

    let kind: Kind
    let title: String
    let detail: String?
    let timestamp: Date

    init(
        kind: Kind,
        title: String,
        detail: String? = nil,
        timestamp: Date = Date()
    ) {
        self.kind = kind
        self.title = title
        self.detail = detail
        self.timestamp = timestamp
    }
}

enum ApprovalChoice: String, CaseIterable, Identifiable, Equatable, Sendable {
    case once
    case session
    case always
    case deny

    var id: String { rawValue }

    var label: String {
        switch self {
        case .once: return "允许一次"
        case .session: return "本次对话允许"
        case .always: return "一直允许"
        case .deny: return "拒绝"
        }
    }
}

struct ApprovalRequest: Identifiable, Equatable, Sendable {
    enum AccessMode: String, Equatable, Sendable {
        case read
        case readWrite = "read_write"

        var label: String {
            switch self {
            case .read: return "只读"
            case .readWrite: return "读写"
            }
        }
    }

    enum Kind: Equatable, Sendable {
        case command
        case access(path: String?, access: AccessMode?)
        case network(host: String?, label: String?)
    }

    let id: String
    let sessionID: String
    let requestID: String
    let kind: Kind
    let command: String?
    let description: String?
    let choices: [ApprovalChoice]
    let risk: String?
    let toolName: String?
    /// 非空表示来自 `approval.request` 事件，回复走 `approval.respond`。
    var generation: Int? = nil
    let timestamp: Date

    init(
        id: String,
        sessionID: String,
        requestID: String,
        kind: Kind = .command,
        command: String? = nil,
        description: String? = nil,
        choices: [ApprovalChoice] = [.once, .deny],
        risk: String? = nil,
        toolName: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.sessionID = sessionID
        self.requestID = requestID
        self.kind = kind
        self.command = command
        self.description = description
        self.choices = choices
        self.risk = risk
        self.toolName = toolName
        self.timestamp = timestamp
    }

    var supportsDenyReason: Bool {
        switch kind {
        case .access, .network: return true
        case .command: return false
        }
    }

    var targetDisplayText: String? {
        switch kind {
        case .command:
            return command
        case .access(let path, _):
            return path ?? command
        case .network(let host, let label):
            if let host, !host.isEmpty {
                return host
            }
            return label ?? command
        }
    }
}

struct ClarifyQuestion: Identifiable, Equatable, Sendable {
    let qid: String
    let question: String
    let choices: [String]?
    let multiSelect: Bool

    var id: String { qid }

    init(
        qid: String,
        question: String,
        choices: [String]? = nil,
        multiSelect: Bool = false
    ) {
        self.qid = qid
        self.question = question
        self.choices = choices
        self.multiSelect = multiSelect
    }
}

struct ClarifyRequest: Identifiable, Equatable, Sendable {
    let id: String
    let sessionID: String
    let questions: [ClarifyQuestion]
    /// 非空表示来自 `clarify.request` 事件，回复走 `clarify.respond`。
    var generation: Int? = nil
    let timestamp: Date

    init(
        id: String,
        sessionID: String,
        questions: [ClarifyQuestion],
        timestamp: Date = Date()
    ) {
        self.id = id
        self.sessionID = sessionID
        self.questions = questions
        self.timestamp = timestamp
    }
}

enum ServerRequest: Identifiable, Equatable, Sendable {
    case approval(ApprovalRequest)
    case clarify(ClarifyRequest)

    var id: String {
        switch self {
        case .approval(let req): return req.id
        case .clarify(let req): return req.id
        }
    }

    var sessionID: String {
        switch self {
        case .approval(let req): return req.sessionID
        case .clarify(let req): return req.sessionID
        }
    }
}

struct ServerRequestCancel: Equatable, Sendable {
    let id: String
    let method: String?
    let reason: String?
}

struct Line: Identifiable, Equatable, Sendable {
    let id = UUID()
    let mine: Bool
    var text: String
    var steps: [ActivityStep] = []
    /// 消息时间：本机新建的取当下，服务器历史取它给的值，拿不到就是 nil（不编造）。
    var at: Date? = Date()
}

struct StructuredUserMessage: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case plain
        case morningBrief
        case eveningUnload
        case contextual
    }

    struct Attachment: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let body: String
    }

    let kind: Kind
    let displayText: String
    let attachments: [Attachment]
    let summaryLabel: String?
    let previewTitle: String
    let taskTitle: String?
    let taskID: UUID?

    init(
        kind: Kind,
        displayText: String,
        attachments: [Attachment],
        summaryLabel: String?,
        previewTitle: String,
        taskTitle: String? = nil,
        taskID: UUID? = nil
    ) {
        self.kind = kind
        self.displayText = displayText
        self.attachments = attachments
        self.summaryLabel = summaryLabel
        self.previewTitle = previewTitle
        self.taskTitle = taskTitle
        self.taskID = taskID
    }

    /// Builds a collapsible `[任务线程 · <title>]` context block safe for `parse(_:)`.
    /// Flattens internal blank lines in `note` so paragraph splitting never leaks context into user prose.
    static func formatTaskThreadContext(
        title: String,
        note: String? = nil,
        dueLabel: String? = nil,
        taskID: UUID? = nil
    ) -> String? {
        let cleanTitle = title
            .split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !cleanTitle.isEmpty else { return nil }

        let idSuffix = taskID.map { " · id:\($0.uuidString)" } ?? ""
        var lines: [String] = ["[任务线程 · \(cleanTitle)\(idSuffix)]"]
        if let due = dueLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !due.isEmpty {
            let flatDue = due
                .split(whereSeparator: { $0.isNewline })
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !flatDue.isEmpty {
                lines.append("- 截止时间：\(flatDue)")
            }
        }
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            let flatNote = note
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            if !flatNote.isEmpty {
                lines.append("- 补充背景：\(flatNote)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private enum BlockTag: Equatable {
        case panoramicContext(title: String)
        case scheduleContext(title: String)
        case eveningContext(title: String)
        case preferences
        case rules
        case communicationTone
        case channelRules
        case channelContext(title: String)
        case taskThreadContext(title: String)
        case eveningTranscript
        case localActionInstructions
        case reactions

        var key: String {
            switch self {
            case .panoramicContext: return "panoramic"
            case .scheduleContext: return "schedule"
            case .eveningContext: return "evening-context"
            case .preferences: return "preferences"
            case .rules: return "rules"
            case .communicationTone: return "tone"
            case .channelRules: return "channel-rules"
            case .channelContext: return "channel"
            case .taskThreadContext: return "task-thread"
            case .eveningTranscript: return "transcript"
            case .localActionInstructions: return "local-action-instructions"
            case .reactions: return "reactions"
            }
        }

        var title: String {
            switch self {
            case .panoramicContext(let t), .scheduleContext(let t), .eveningContext(let t), .channelContext(let t):
                return t
            case .taskThreadContext(let t):
                return t.isEmpty ? "任务线程" : "任务线程 · \(t)"
            case .preferences:
                return "个人偏好"
            case .rules:
                return "个人规则"
            case .communicationTone:
                return "沟通风格"
            case .channelRules:
                return "频道专属规则"
            case .eveningTranscript:
                return "我的晚间口述"
            case .localActionInstructions:
                return "本机操作说明"
            case .reactions:
                return "表情回应"
            }
        }

        var singleLabel: String {
            switch self {
            case .panoramicContext: return "已附带今日端侧上下文"
            case .scheduleContext: return "已附带今日日程与提醒"
            case .eveningContext: return "已附带今明端侧上下文"
            case .preferences: return "已附带个人偏好"
            case .rules: return "已附带个人规则"
            case .communicationTone: return "已附带沟通风格"
            case .channelRules: return "已附带频道专属规则"
            case .channelContext: return "已附带频道背景"
            case .taskThreadContext: return "已附带任务线程"
            case .eveningTranscript: return "已附带端侧上下文"
            case .localActionInstructions, .reactions: return ""
            }
        }

        var groupNoun: String {
            switch self {
            case .channelContext: return "频道背景"
            case .taskThreadContext: return "任务线程"
            case .panoramicContext, .scheduleContext, .eveningContext, .eveningTranscript: return "端侧上下文"
            case .preferences: return "个人偏好"
            case .rules: return "个人规则"
            case .communicationTone: return "沟通风格"
            case .channelRules: return "频道规则"
            case .localActionInstructions, .reactions: return ""
            }
        }
    }

    private enum RawBlock {
        case tagged(BlockTag, String)
        case untagged(String)
    }

    static func parse(_ raw: String) -> StructuredUserMessage {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return StructuredUserMessage(kind: .plain, displayText: raw, attachments: [], summaryLabel: nil, previewTitle: "")
        }

        // O(1) fast path for ordinary messages without any structured prefix or marker.
        let maybeStructured =
            trimmed.hasPrefix("请结合我本机") ||
            trimmed.hasPrefix("下面是我刚口述") ||
            raw.contains("[本机脱敏") ||
            raw.contains("[本机今明上下文参考]") ||
            raw.contains("[我的个人偏好]") ||
            raw.contains("[个人长期偏好]") ||
            raw.contains("[请遵守以下规则]") ||
            raw.contains("[沟通风格]") ||
            raw.contains("[频道专属规则]") ||
            raw.contains("[我的晚间口述]") ||
            raw.contains("[本机操作说明]") ||
            raw.contains("[表情回应]") ||
            raw.contains("[任务线程") ||
            raw.contains("【频道背景")
        guard maybeStructured else {
            return StructuredUserMessage(
                kind: .plain,
                displayText: raw,
                attachments: [],
                summaryLabel: nil,
                previewTitle: makePreviewTitle(trimmed)
            )
        }

        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let paragraphs = splitParagraphs(normalized)
        var blocks: [RawBlock] = []
        blocks.reserveCapacity(paragraphs.count)
        for paragraph in paragraphs {
            blocks.append(contentsOf: expandParagraph(paragraph))
        }

        if let morningIdx = blocks.firstIndex(where: {
            if case .untagged(let text) = $0 { return isMorningBriefLead(text) }
            return false
        }) {
            return buildMorningBrief(blocks: blocks, leadIndex: morningIdx)
        }

        let hasEveningLead = blocks.contains {
            if case .untagged(let text) = $0 { return isEveningUnloadLead(text) }
            return false
        }
        let hasEveningTag = blocks.contains {
            if case .tagged(.eveningTranscript, _) = $0 { return true }
            return false
        }
        if hasEveningLead || hasEveningTag {
            return buildEveningUnload(blocks: blocks)
        }

        return buildContextual(raw: raw, trimmed: trimmed, blocks: blocks)
    }

    private static func isMorningBriefLead(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("请结合我本机") && t.contains("「今日晨报」")
    }

    private static func isEveningUnloadLead(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("下面是我刚口述的「晚间脑力卸载」")
    }

    private static func matchHeader(_ line: String) -> BlockTag? {
        let t = line.trimmingCharacters(in: .whitespaces)
        switch t {
        case "[本机脱敏全景上下文]":
            return .panoramicContext(title: "今日端侧上下文")
        case "[本机脱敏日程、提醒与健康摘要]":
            return .scheduleContext(title: "日程、提醒与健康摘要")
        case "[本机脱敏日程与提醒]":
            return .scheduleContext(title: "日程与提醒")
        case "[本机今明上下文参考]":
            return .eveningContext(title: "今明上下文参考")
        case "[我的个人偏好]", "[个人长期偏好]":
            return .preferences
        case "[请遵守以下规则]":
            return .rules
        case "[沟通风格]":
            return .communicationTone
        case "[频道专属规则]":
            return .channelRules
        case "[我的晚间口述]":
            return .eveningTranscript
        case "[本机操作说明]":
            return .localActionInstructions
        case "[表情回应]":
            return .reactions
        default:
            if t.hasPrefix("[本机脱敏"), t.hasSuffix("]"), t.count > 6 {
                return .panoramicContext(title: String(t.dropFirst().dropLast()))
            }
            if t.hasPrefix("[任务线程"), isSingleBracketedToken(t) {
                let inner = String(t.dropFirst().dropLast())
                var rest = inner.dropFirst("任务线程".count)
                guard let first = rest.first,
                      first == " " || first == "·" || first == ":" || first == "：" || first == "-" || first == "—" else {
                    return nil
                }
                while let ch = rest.first,
                      ch == " " || ch == "·" || ch == ":" || ch == "：" || ch == "-" || ch == "—" {
                    rest = rest.dropFirst()
                }
                let title = String(rest).trimmingCharacters(in: .whitespaces)
                guard !title.isEmpty else { return nil }
                return .taskThreadContext(title: title)
            }
            if t.hasPrefix("【频道背景"), t.hasSuffix("】") {
                let inner = String(t.dropFirst().dropLast())
                var rest = inner.dropFirst("频道背景".count)
                while let first = rest.first, first == " " || first == "·" || first == ":" || first == "：" {
                    rest = rest.dropFirst()
                }
                let name = String(rest).trimmingCharacters(in: .whitespaces)
                return .channelContext(title: name.isEmpty ? "频道背景" : "频道背景 · \(name)")
            }
            return nil
        }
    }

    private static func isSingleBracketedToken(_ text: String) -> Bool {
        guard text.first == "[", text.last == "]" else { return false }
        var depth = 0
        var index = text.startIndex
        while index < text.endIndex {
            let ch = text[index]
            if ch == "[" {
                depth += 1
            } else if ch == "]" {
                depth -= 1
                let next = text.index(after: index)
                if depth == 0 {
                    return next == text.endIndex
                }
                if depth < 0 {
                    return false
                }
            }
            index = text.index(after: index)
        }
        return false
    }

    private static func splitParagraphs(_ text: String) -> [String] {
        var result: [String] = []
        var current: [String] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(line)
            if s.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty {
                    result.append(current.joined(separator: "\n"))
                    current.removeAll(keepingCapacity: true)
                }
            } else {
                current.append(s)
            }
        }
        if !current.isEmpty {
            result.append(current.joined(separator: "\n"))
        }
        return result
    }

    private static func expandParagraph(_ paragraph: String) -> [RawBlock] {
        let lines = paragraph.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [RawBlock] = []
        var currentTag: BlockTag? = nil
        var buffer: [String] = []

        func flush() {
            let body = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if let tag = currentTag {
                blocks.append(.tagged(tag, body))
            } else if !body.isEmpty {
                blocks.append(.untagged(body))
            }
            buffer.removeAll(keepingCapacity: true)
        }

        for line in lines {
            if let tag = matchHeader(line) {
                if currentTag != nil || !buffer.isEmpty {
                    flush()
                }
                currentTag = tag
            } else {
                buffer.append(line)
            }
        }
        if currentTag != nil || !buffer.isEmpty {
            flush()
        }
        return blocks
    }

    private static func buildMorningBrief(blocks: [RawBlock], leadIndex: Int) -> StructuredUserMessage {
        var entries: [(BlockTag, String)] = []
        for (idx, block) in blocks.enumerated() where idx != leadIndex {
            switch block {
            case .tagged(let tag, let body):
                guard tag != .eveningTranscript else { continue }
                entries.append((tag, body))
            case .untagged(let text):
                if !entries.isEmpty {
                    let prev = entries[entries.count - 1]
                    let merged = prev.1.isEmpty ? text : prev.1 + "\n\n" + text
                    entries[entries.count - 1] = (prev.0, merged)
                }
            }
        }
        let (attachments, label) = finalizeAttachments(entries)
        return StructuredUserMessage(
            kind: .morningBrief,
            displayText: "生成今日晨报",
            attachments: attachments,
            summaryLabel: label,
            previewTitle: "今日晨报",
            taskTitle: extractTaskTitle(from: entries),
            taskID: extractTaskID(from: entries)
        )
    }

    private static func buildEveningUnload(blocks: [RawBlock]) -> StructuredUserMessage {
        var transcriptParts: [String] = []
        var entries: [(BlockTag, String)] = []
        var inTranscript = false

        for block in blocks {
            switch block {
            case .untagged(let text):
                if isEveningUnloadLead(text) {
                    inTranscript = false
                    continue
                }
                if inTranscript {
                    transcriptParts.append(text)
                } else if !entries.isEmpty {
                    let prev = entries[entries.count - 1]
                    let merged = prev.1.isEmpty ? text : prev.1 + "\n\n" + text
                    entries[entries.count - 1] = (prev.0, merged)
                } else {
                    transcriptParts.append(text)
                }
            case .tagged(let tag, let body):
                if tag == .eveningTranscript {
                    inTranscript = true
                    if !body.isEmpty {
                        transcriptParts.append(body)
                    }
                } else {
                    inTranscript = false
                    entries.append((tag, body))
                }
            }
        }

        let transcript = transcriptParts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let (attachments, label) = finalizeAttachments(entries)
        let display = transcript.isEmpty ? "晚间脑力卸载" : transcript
        let preview = transcript.isEmpty ? "晚间脑力卸载" : makePreviewTitle(transcript)
        return StructuredUserMessage(
            kind: .eveningUnload,
            displayText: display,
            attachments: attachments,
            summaryLabel: label,
            previewTitle: preview,
            taskTitle: extractTaskTitle(from: entries),
            taskID: extractTaskID(from: entries)
        )
    }

    private static func buildContextual(raw: String, trimmed: String, blocks: [RawBlock]) -> StructuredUserMessage {
        guard let firstTagged = blocks.firstIndex(where: { if case .tagged = $0 { return true }; return false }),
              let lastTagged = blocks.lastIndex(where: { if case .tagged = $0 { return true }; return false }) else {
            return StructuredUserMessage(
                kind: .plain,
                displayText: raw,
                attachments: [],
                summaryLabel: nil,
                previewTitle: makePreviewTitle(trimmed)
            )
        }

        var leadingUntagged: [String] = []
        var trailingUntagged: [String] = []
        if firstTagged > 0 {
            for idx in 0..<firstTagged {
                if case .untagged(let text) = blocks[idx] { leadingUntagged.append(text) }
            }
        }
        if lastTagged + 1 < blocks.count {
            for idx in (lastTagged + 1)..<blocks.count {
                if case .untagged(let text) = blocks[idx] { trailingUntagged.append(text) }
            }
        }

        let hasOuterUserText = !leadingUntagged.isEmpty || !trailingUntagged.isEmpty
        var middleUntagged: [String] = []
        var entries: [(BlockTag, String)] = []

        for idx in firstTagged...lastTagged {
            switch blocks[idx] {
            case .tagged(let tag, let body):
                entries.append((tag, body))
            case .untagged(let text):
                if hasOuterUserText, !entries.isEmpty {
                    let prev = entries[entries.count - 1]
                    let merged = prev.1.isEmpty ? text : prev.1 + "\n\n" + text
                    entries[entries.count - 1] = (prev.0, merged)
                } else {
                    middleUntagged.append(text)
                }
            }
        }

        let hasHiddenBlocks = entries.contains {
            $0.0 == .localActionInstructions || $0.0 == .reactions
        }
        let taskTitle = extractTaskTitle(from: entries)
        let taskID = extractTaskID(from: entries)
        let (attachments, label) = finalizeAttachments(entries)
        guard !attachments.isEmpty || hasHiddenBlocks || taskTitle != nil || taskID != nil else {
            return StructuredUserMessage(
                kind: .plain,
                displayText: raw,
                attachments: [],
                summaryLabel: nil,
                previewTitle: makePreviewTitle(trimmed)
            )
        }

        let userParts = hasOuterUserText ? (leadingUntagged + trailingUntagged) : middleUntagged
        let display = userParts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return StructuredUserMessage(
            kind: .contextual,
            displayText: display,
            attachments: attachments,
            summaryLabel: label,
            previewTitle: makePreviewTitle(display),
            taskTitle: taskTitle,
            taskID: taskID
        )
    }

    private static func extractTaskTitle(from entries: [(BlockTag, String)]) -> String? {
        for (tag, _) in entries {
            if case .taskThreadContext(let title) = tag {
                let raw = title.trimmingCharacters(in: .whitespacesAndNewlines)
                let clean = raw.components(separatedBy: " · id:").first?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? raw
                if !clean.isEmpty {
                    return clean
                }
            }
        }
        return nil
    }

    private static func extractTaskID(from entries: [(BlockTag, String)]) -> UUID? {
        for (tag, _) in entries {
            if case .taskThreadContext(let title) = tag,
               let rawID = title.components(separatedBy: " · id:").dropFirst().first,
               let id = UUID(uuidString: rawID.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return id
            }
        }
        return nil
    }

    private static func finalizeAttachments(_ entries: [(BlockTag, String)]) -> ([Attachment], String?) {
        var attachments: [Attachment] = []
        var tags: [BlockTag] = []
        for (tag, rawBody) in entries {
            guard tag != .localActionInstructions && tag != .reactions else { continue }
            let body = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let id = "\(attachments.count)-\(tag.key)"
            attachments.append(Attachment(id: id, title: tag.title, body: body))
            tags.append(tag)
        }
        return (attachments, makeSummaryLabel(for: tags))
    }

    private static func makeSummaryLabel(for tags: [BlockTag]) -> String? {
        guard !tags.isEmpty else { return nil }
        if tags.count == 1 {
            return tags[0].singleLabel
        }
        var nouns: [String] = []
        for tag in tags {
            let noun = tag.groupNoun
            if !nouns.contains(noun) {
                nouns.append(noun)
            }
        }
        if nouns.count == 1 {
            return "已附带" + nouns[0]
        }
        if nouns.count == 2 {
            return "已附带\(nouns[0])与\(nouns[1])"
        }
        if nouns.count == 3 {
            return "已附带" + nouns.dropLast().joined(separator: "、") + "与" + nouns.last!
        }
        if nouns.contains("端侧上下文") {
            return "已附带端侧上下文与偏好"
        }
        return "已附带频道与偏好设置"
    }

    private static func makePreviewTitle(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return String(collapsed.prefix(240))
    }
}

struct Conversation: Identifiable {
    let id:String
    let title:String?
    var opening:String?
    let answer:String?
    let date:Date?
    let count:Int
    var isEmpty:Bool {count == 0 && opening == nil && answer == nil}
    var label:String {
        if isEmpty && title == nil {return "空对话 · " + String(id.suffix(6))}
        if let name=title ?? opening ?? answer {return String(name.prefix(100))}
        return "对话 · " + String(id.suffix(6))
    }
    var detail:String? {
        [opening,answer].compactMap{$0}.first{String($0.prefix(100)) != label}
    }
    func matches(_ query:String) -> Bool {
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return q.isEmpty || [label,opening,answer].compactMap{$0}.contains{$0.localizedCaseInsensitiveContains(q)}
    }
    /// Hermes prefixes a scheduled run's prompt with its own instructions; show only what was asked.
    static func withoutCronPreamble(_ raw:String) -> String {
        guard raw.hasPrefix("[IMPORTANT: You are running as a scheduled cron job.") else {return raw}
        guard let time=raw.range(of:"[CURRENT RUN TIME:"),
              let end=raw.range(of:"]\n\n",range:time.upperBound..<raw.endIndex),
              end.upperBound<raw.endIndex else {return "定时任务"}
        return String(raw[end.upperBound...])
    }
    static func clean(_ value:Any?) -> String? {
        guard let original=value as? String else {return nil}
        let raw=withoutCronPreamble(original)
        let parsed = StructuredUserMessage.parse(raw)
        let source: String
        if parsed.kind == .plain {
            source = raw.contains("ultron-action") ? AssistantActions.extract(raw).display : raw
        } else {
            source = parsed.previewTitle
        }
        let text=source.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        guard !text.isEmpty,!["未命名对话","新对话","untitled","new chat","untitled conversation"].contains(text.lowercased()) else {return nil}
        return String(text.prefix(240))
    }
    static func list(_ result:[String:Any], archived:Bool=false) throws -> [Self] {
        guard let rows=result["sessions"] as? [[String:Any]] else {throw GateError.invalid}
        var seen=Set<String>()
        return rows.compactMap { row in
            guard let id=(row["resolved_id"] as? String) ?? (row["id"] as? String) ?? (row["session_id"] as? String),
                  !id.isEmpty,(row["archived"] as? Bool ?? false)==archived,row["hidden"] as? Bool != true,
                  // 定时任务每次运行都是独立会话，结果走任务页和推送，不当作频道列在侧栏（与 Duet 一致）；按会话 id 仍可打开。
                  (row["source"] as? String)?.lowercased() != "cron",
                  seen.insert(id).inserted else {return nil}
            let time=(row["last_active_at"] as? Double) ?? (row["started_at"] as? Double)
            let date=time.flatMap{$0>0 ? Date(timeIntervalSince1970:$0):nil}
            return Self(id:id,title:clean(row["title"]) ?? clean(row["root_title"]),opening:clean(row["preview"]),
                        answer:clean(row["last_reply"]),date:date,count:row["message_count"] as? Int ?? -1)
        }
    }
}
struct Transcript {
    let runtime:String
    let stored:String
    let lines:[Line]
    let running:Bool
    var openRequests:[ServerRequest]=[]
    init(_ data:[String:Any], requested:String?) throws {
        guard let runtime=data["session_id"] as? String,!runtime.isEmpty,
              let stored=(data["stored_session_id"] as? String) ?? requested,!stored.isEmpty,
              let rows=(data["display_messages"] as? [[String:Any]]) ?? (data["messages"] as? [[String:Any]]),
              data["messages_omitted"] as? Bool != true else {throw GateError.invalid}
        self.runtime=runtime
        self.stored=stored
        self.running=data["running"] as? Bool == true
        self.lines=rows.compactMap { row in
            guard let role=row["role"] as? String,role=="user" || role=="assistant" else {return nil}
            let parts=row["content"] as? [[String:Any]]
            let txt=[row["text"],row["content"]].compactMap{$0 as? String}.first{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty} ?? parts?.compactMap { part -> String? in
                let kind=part["type"] as? String ?? ""
                if ["text","input_text","output_text"].contains(kind) {return part["text"] as? String}
                return kind.contains("image") ? "[图片]" : nil
            }.joined(separator:"\n")
            guard let txt,!txt.isEmpty else {return nil}
            // 定时任务的提示词是系统发起的指令，不是用户说的话，不当作“我的消息”显示。
            if role=="user",txt.hasPrefix("[IMPORTANT: You are running as a scheduled cron job.") {return nil}
            return Line(mine:role=="user",text:txt,
                        at:(row["timestamp"] as? Double).map(Date.init(timeIntervalSince1970:)))
        }
    }
}

final class PathObserver: ObservableObject {
    @Published var revision=0
    private let monitor=NWPathMonitor()
    private var previous:String?
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let key="\(path.status)-\(path.usesInterfaceType(.wifi))-\(path.usesInterfaceType(.cellular))-\(path.usesInterfaceType(.wiredEthernet))-\(path.usesInterfaceType(.other))"
            let usable=path.status == .satisfied
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                if usable, let old=self.previous,old != key {self.revision += 1}
                self.previous=key
            }
        }
        monitor.start(queue:DispatchQueue(label:"app.zhaoxi.connectivity"))
    }
    deinit {monitor.cancel()}
}
