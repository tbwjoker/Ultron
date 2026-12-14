import Foundation

// MARK: - Follow-Up Chip Model

struct FollowUpChip: Identifiable, Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case sendPrompt(String)
        case createTask(title: String, note: String?)
        case prefillInput(String)
    }

    let id: String
    let label: String
    let action: Action

    init(id: String, label: String, action: Action) {
        self.id = id
        self.label = label
        self.action = action
    }
}

// MARK: - Pure On-Device Follow-Up & Starter Chip Engine (Zero Model Calls)

enum FollowUpEngine {
    static let maxLabelLength = 11

    /// Head/tail windows bound every keyword scan regardless of reply length (500-bullet replies stay sub-millisecond).
    static let analysisTailLength = 600
    static let analysisHeadLength = 240

    private final class ChipBox {
        let chips: [FollowUpChip]
        init(_ chips: [FollowUpChip]) { self.chips = chips }
    }

    /// Thread-safe memo keyed by `(analysis-window hash, replyText UTF-8 count, channelName, hasTodaySchedule)`.
    /// The window hash equals the full-text hash for replies up to 840 characters; longer replies only ever influence
    /// chips through those windows, so the key stays exact while costing O(840) instead of O(n) per render.
    private static let cache: NSCache<NSString, ChipBox> = {
        let cache = NSCache<NSString, ChipBox>()
        cache.countLimit = 256
        return cache
    }()

    /// Analyzes the latest completed assistant reply purely on-device and returns 2–3 crisp Chinese follow-up chips.
    /// Results are memoized, so re-rendering the same reply performs zero analysis.
    static func suggestions(
        for replyText: String,
        channelName: String? = nil,
        hasTodaySchedule: Bool = false
    ) -> [FollowUpChip] {
        let window = AnalysisWindow(replyText)
        var hasher = Hasher()
        hasher.combine(window.head)
        hasher.combine(window.tail)
        let key = "\(hasher.finalize())|\(replyText.utf8.count)|\(channelName ?? "")|\(hasTodaySchedule ? 1 : 0)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit.chips
        }
        let computed = computeSuggestions(window: window, channelName: channelName, hasTodaySchedule: hasTodaySchedule)
        cache.setObject(ChipBox(computed), forKey: key)
        return computed
    }

    /// Edge-trimmed reply reduced to bounded head/tail windows (computed once per call, shared by key + analysis).
    private struct AnalysisWindow {
        let trimmed: Substring
        let isWindowed: Bool
        let head: Substring
        let tail: Substring

        init(_ replyText: String) {
            trimmed = FollowUpEngine.edgeTrimmed(replyText)
            isWindowed = FollowUpEngine.hasMore(trimmed, than: FollowUpEngine.analysisHeadLength + FollowUpEngine.analysisTailLength)
            head = isWindowed ? trimmed.prefix(FollowUpEngine.analysisHeadLength) : trimmed
            tail = isWindowed ? trimmed.suffix(FollowUpEngine.analysisTailLength) : trimmed
        }
    }

    /// Clears the memo (tests / memory pressure).
    static func purgeCache() {
        cache.removeAllObjects()
    }

    private static let checklistKeywords = ["清单", "步骤", "待办", "第一步", "第二步", "建议先", "优先推进", "下一步"]
    private static let comparisonKeywords = [
        "方案一", "方案二", "方案 1", "方案 2", "方案a", "方案b", "对比", "优缺点", "选项", "两种做法"
    ]
    private static let draftKeywords = [
        "文案", "草稿", "回复如下", "可以这样回复", "可以这样说", "直接发送", "邮件正文",
        "婉拒", "致谢", "邀请函", "通知如下", "消息草稿", "发给对方"
    ]
    private static let scheduleKeywords = [
        "日程", "空闲", "时段", "安排", "会议", "明早", "今晚", "今明", "上午", "下午",
        "时间表", "节奏", "晨报", "周报", "提醒事项"
    ]
    private static let debugKeywords = ["报错", "异常", "排查", "修复步骤", "命令", "脚本", "配置项", "接口返回"]
    private static let proposalKeywords = [
        "是否需要", "要不要", "需要我帮你", "你更倾向", "你想先", "可以按这个",
        "如果你确认", "确认一下", "你看这样", "选哪一个", "选哪个"
    ]
    private static let greetingKeywords = ["你好", "您好", "感谢", "抱歉", "不好意思", "辛苦"]

    /// Keyword tables pre-encoded once as lowercased UTF-8 so every scan is a raw `memmem` byte search
    /// (UTF-8 is self-synchronizing, so byte matches never straddle character boundaries).
    private static let checklistBytes = utf8Table(checklistKeywords)
    private static let comparisonBytes = utf8Table(comparisonKeywords)
    private static let draftBytes = utf8Table(draftKeywords)
    private static let scheduleBytes = utf8Table(scheduleKeywords)
    private static let debugBytes = utf8Table(debugKeywords + ["```"])
    private static let proposalBytes = utf8Table(proposalKeywords)
    private static let greetingBytes = utf8Table(greetingKeywords)

    private static func utf8Table(_ keywords: [String]) -> [[UInt8]] {
        keywords.map { Array($0.lowercased().utf8) }
    }

    private static func containsAnyBytes(_ haystack: [UInt8], _ table: [[UInt8]]) -> Bool {
        haystack.withUnsafeBytes { hay in
            guard let base = hay.baseAddress, hay.count > 0 else { return false }
            for needle in table where !needle.isEmpty && needle.count <= hay.count {
                let found = needle.withUnsafeBytes { n in
                    memmem(base, hay.count, n.baseAddress, n.count) != nil
                }
                if found { return true }
            }
            return false
        }
    }

    /// Trims leading/trailing whitespace by walking only the edges (no full-string copy for long replies).
    private static func edgeTrimmed(_ text: String) -> Substring {
        var start = text.startIndex
        var end = text.endIndex
        while start < end, text[start].isWhitespace { start = text.index(after: start) }
        while end > start {
            let prev = text.index(before: end)
            guard text[prev].isWhitespace else { break }
            end = prev
        }
        return text[start..<end]
    }

    private static func hasMore(_ text: Substring, than count: Int) -> Bool {
        text.index(text.startIndex, offsetBy: count, limitedBy: text.endIndex).map { $0 < text.endIndex } ?? false
    }

    private static func splitLines(_ text: Substring) -> [String] {
        var result: [String] = []
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: { $0.isNewline }) {
            var start = raw.startIndex
            var end = raw.endIndex
            while start < end, raw[start].isWhitespace { start = raw.index(after: start) }
            while end > start {
                let prev = raw.index(before: end)
                guard raw[prev].isWhitespace else { break }
                end = prev
            }
            if start < end { result.append(String(raw[start..<end])) }
        }
        return result
    }

    private static func computeSuggestions(
        window: AnalysisWindow,
        channelName: String?,
        hasTodaySchedule: Bool
    ) -> [FollowUpChip] {
        let trimmed = window.trimmed
        guard trimmed.prefix(4).count >= 4 else { return [] }

        // Bounded analysis windows: the opening (task-title source) + the closing 600 characters.
        let isWindowed = window.isWindowed
        let headText = String(window.head)
        let tailText = isWindowed ? String(window.tail) : headText
        var loweredBytes = Array(headText.lowercased().utf8)
        if isWindowed {
            loweredBytes.append(0x0A)
            loweredBytes.append(contentsOf: tailText.lowercased().utf8)
        }
        let headLines = splitLines(window.head)
        let tailLines = isWindowed ? splitLines(window.tail) : headLines
        let lines = isWindowed ? headLines + tailLines : headLines

        func has(_ table: [[UInt8]]) -> Bool {
            containsAnyBytes(loweredBytes, table)
        }

        let bulletCount = lines.reduce(into: 0) { count, line in
            if count < 2, isListLine(line) { count += 1 }
        }
        let hasChecklist = bulletCount >= 2 || has(checklistBytes)
        let hasComparison = has(comparisonBytes)
        let hasQuestion: Bool = {
            if tailText.hasSuffix("?") || tailText.hasSuffix("？") { return true }
            if let lastLine = tailLines.last, lastLine.contains("？") || lastLine.contains("?") { return true }
            return has(proposalBytes)
        }()
        let hasDraftCopy = has(draftBytes)
            || (has(greetingBytes) && lines.contains { $0.hasPrefix("> ") || $0.hasPrefix("「") || $0.hasPrefix("“") })
        let hasScheduleSignals = has(scheduleBytes)
        let hasCodeOrDebug = has(debugBytes)
        let isLongReply = hasMore(trimmed, than: 260)
        let isMediumReply = hasMore(trimmed, than: 120)
        let isTaskWorthy = hasMore(trimmed, than: 35)

        var chips: [FollowUpChip] = []
        var seenIDs = Set<String>()

        func appendChip(_ id: String, label: String, action: FollowUpChip.Action) {
            guard chips.count < 3, !seenIDs.contains(id) else { return }
            let cleanLabel = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLabelLength))
            guard !cleanLabel.isEmpty else { return }
            seenIDs.insert(id)
            chips.append(FollowUpChip(id: id, label: cleanLabel, action: action))
        }

        // 1. Copywriting / draft replies -> refine tone first
        if hasDraftCopy {
            appendChip(
                "polish-tone",
                label: "语气再自然精炼",
                action: .sendPrompt("语气再自然精炼一点，直接给我可发送的版本。")
            )
            appendChip(
                "warmer-draft",
                label: "换个更温和版本",
                action: .sendPrompt("帮我换一个更温和委婉一点的版本。")
            )
        }

        // 2. Questions, options, or pending proposals -> one-tap decision
        if hasComparison {
            appendChip(
                "pick-best",
                label: "帮我直接选最优",
                action: .sendPrompt("结合我的情况，直接告诉我你最推荐哪一个，以及一句理由。")
            )
        } else if hasQuestion {
            appendChip(
                "confirm-plan",
                label: "好的，按这个来",
                action: .sendPrompt("好的，就按这个来。")
            )
        }

        // 3. Long reply -> crisp 3-bullet distillation
        if isLongReply {
            appendChip(
                "summarize-3",
                label: "提炼成 3 条要点",
                action: .sendPrompt("帮我提炼成 3 条要点，结论先行。")
            )
        }

        // 4. Schedule / time planning -> slot into today's free blocks or compact timeline
        if hasScheduleSignals {
            if hasTodaySchedule {
                appendChip(
                    "slot-today",
                    label: "排进今天空闲时段",
                    action: .sendPrompt("结合我今天的日程空档，帮我排进合适的空闲时段。")
                )
            } else {
                appendChip(
                    "timeline-list",
                    label: "整理成时间清单",
                    action: .sendPrompt("按时间顺序列成一份精简清单，只留关键节点。")
                )
            }
        }

        // 5. Actionable checklist / steps -> direct local task creation
        if hasChecklist || hasScheduleSignals {
            let draft = extractTaskDraft(from: headText, lines: headLines, channelName: channelName)
            appendChip(
                "create-task",
                label: "转为一条任务",
                action: .createTask(title: draft.title, note: draft.note)
            )
        }

        // 6. Code / technical troubleshooting -> minimal verification path
        if hasCodeOrDebug {
            appendChip(
                "minimal-verify",
                label: "给最小可验证步骤",
                action: .sendPrompt("请给我最小可验证步骤，只保留必须执行的动作。")
            )
        }

        // 7. Fill remaining slots to always deliver 2–3 calm, useful follow-ups
        if chips.count < 2 {
            if isMediumReply {
                appendChip(
                    "summarize-3",
                    label: "提炼成 3 条要点",
                    action: .sendPrompt("帮我提炼成 3 条要点，结论先行。")
                )
            }
            if !seenIDs.contains("create-task"), isTaskWorthy {
                let draft = extractTaskDraft(from: headText, lines: headLines, channelName: channelName)
                appendChip(
                    "create-task",
                    label: "转为一条任务",
                    action: .createTask(title: draft.title, note: draft.note)
                )
            }
        }

        if chips.count < 2 {
            appendChip(
                "another-angle",
                label: "再换个角度看看",
                action: .sendPrompt("换个角度再帮我梳理一次，重点看容易忽略的地方。")
            )
        }

        if chips.count < 2 {
            appendChip(
                "add-context",
                label: "补充一点背景",
                action: .prefillInput("补充一下背景：")
            )
        }

        return Array(chips.prefix(3))
    }

    /// Returns up to 2 zero-pressure starter chips tailored to primary time-of-day or project channel focus.
    static func starterChips(
        for channel: ChannelProfile?,
        isPrimary: Bool,
        hour: Int = Calendar.current.component(.hour, from: Date())
    ) -> [FollowUpChip] {
        let normalizedHour = ((hour % 24) + 24) % 24
        let effectivePrimary = isPrimary || (channel?.isPrimary == true)

        if effectivePrimary {
            switch normalizedHour {
            case 5..<11:
                // Morning: calm clarity, max 2 items
                return [
                    FollowUpChip(
                        id: "starter-morning-overview",
                        label: "过一遍今天安排",
                        action: .sendPrompt("帮我轻巧过一遍今天的安排，挑出最值得优先专注的 2 件事。")
                    ),
                    FollowUpChip(
                        id: "starter-morning-focus",
                        label: "理清上午最重要事",
                        action: .sendPrompt("今天上午精力最集中的时段，帮我理一下先推进哪一件最顺手。")
                    )
                ]
            case 11..<18:
                // Afternoon: gentle pacing + quick capture
                return [
                    FollowUpChip(
                        id: "starter-afternoon-pace",
                        label: "看看下午怎么安排",
                        action: .sendPrompt("帮我看看今天剩下的时间，轻巧排一下下午和傍晚的节奏。")
                    ),
                    FollowUpChip(
                        id: "starter-afternoon-note",
                        label: "随手记一件待办",
                        action: .prefillInput("帮我记一下待办：")
                    )
                ]
            default:
                // Evening (18:00–04:59): strictly zero work-pressure cards, gentle wind-down / light capture only
                return [
                    FollowUpChip(
                        id: "starter-evening-winddown",
                        label: "轻巧收尾今天",
                        action: .sendPrompt("今天差不多收尾了，陪我用 3 句话温和回顾一下今天，不用安排工作。")
                    ),
                    FollowUpChip(
                        id: "starter-evening-jot",
                        label: "随口记一点想法",
                        action: .prefillInput("今晚有个小想法先记下：")
                    )
                ]
            }
        }

        // Project / topic channel: 2 focused starter chips derived from channel name, purpose, and icon
        let topic = channel?.trimmedName.isEmpty == false ? channel!.trimmedName : "这个主题"
        let corpus = [channel?.trimmedName ?? "", channel?.trimmedNote ?? ""].joined(separator: " ")
        let icon = channel?.icon ?? ""

        if icon == "airplane" || icon == "map" || containsAny(corpus, keywords: [
            "出行", "旅行", "旅游", "出差", "行程", "机票", "酒店", "签证", "东京", "攻略"
        ]) {
            return [
                FollowUpChip(
                    id: "starter-travel-plan",
                    label: "梳理行程关键节点",
                    action: .sendPrompt("帮我梳理一下「\(topic)」的关键行程节点和必带清单。")
                ),
                FollowUpChip(
                    id: "starter-travel-compare",
                    label: "对比交通与住宿",
                    action: .sendPrompt("围绕「\(topic)」，帮我对比一下更省心的交通与住宿选择。")
                )
            ]
        }

        if icon == "graduationcap" || icon == "book.closed" || containsAny(corpus, keywords: [
            "学习", "阅读", "读书", "课程", "笔记", "论文", "英语", "考证"
        ]) {
            return [
                FollowUpChip(
                    id: "starter-study-outline",
                    label: "提炼核心笔记框架",
                    action: .sendPrompt("帮我为「\(topic)」搭一个清晰精炼的核心笔记框架。")
                ),
                FollowUpChip(
                    id: "starter-study-pace",
                    label: "拆解本周学习节奏",
                    action: .sendPrompt("结合「\(topic)」，帮我定一个轻松可持续的本周学习节奏。")
                )
            ]
        }

        if icon == "house" || icon == "leaf" || icon == "bag" || icon == "fork.knife" || icon == "heart"
            || containsAny(corpus, keywords: ["居家", "搬家", "装修", "生活", "采买", "健康", "饮食", "运动"]) {
            return [
                FollowUpChip(
                    id: "starter-home-list",
                    label: "列一份行动清单",
                    action: .sendPrompt("围绕「\(topic)」，帮我列一份轻重缓急分明的行动清单。")
                ),
                FollowUpChip(
                    id: "starter-home-pick",
                    label: "整理待购与比选",
                    action: .sendPrompt("帮我把「\(topic)」里需要挑选和确认的事项梳理清楚。")
                )
            ]
        }

        if channel != nil {
            return [
                FollowUpChip(
                    id: "starter-project-next",
                    label: "梳理下一步重点",
                    action: .sendPrompt("围绕「\(topic)」，帮我理出当下最关键的 3 个推进步骤。")
                ),
                FollowUpChip(
                    id: "starter-project-task",
                    label: "记一条频道待办",
                    action: .prefillInput("在「\(topic)」里先记一条待办：")
                )
            ]
        }

        return [
            FollowUpChip(
                id: "starter-general-goal",
                label: "理清当前目标",
                action: .sendPrompt("帮我把眼前最关键的目标和下一步理清楚。")
            ),
            FollowUpChip(
                id: "starter-general-task",
                label: "记一条待办事项",
                action: .prefillInput("帮我记一条待办：")
            )
        ]
    }

    // MARK: - Private Heuristic Helpers

    private static func containsAny(_ text: String, keywords: [String]) -> Bool {
        let lowered = text.lowercased()
        return keywords.contains { lowered.contains($0.lowercased()) }
    }

    private static func isListLine(_ line: String) -> Bool {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") || line.hasPrefix("· ") {
            return true
        }
        guard let first = line.first, first.isNumber else { return false }
        let rest = line.drop(while: { $0.isNumber })
        return rest.hasPrefix(".") || rest.hasPrefix("、") || rest.hasPrefix(")") || rest.hasPrefix("）")
    }

    private static func extractTaskDraft(
        from replyText: String,
        lines: [String],
        channelName: String?
    ) -> (title: String, note: String?) {
        // Prefer the first bullet/numbered action line for a crisp task title.
        let candidateLine: String
        if let firstBullet = lines.first(where: isListLine) {
            candidateLine = stripListAndMarkdownDecorations(firstBullet)
        } else if let firstSentence = lines.first(where: { !isPureHeadingOrFence($0) }) {
            candidateLine = stripListAndMarkdownDecorations(firstSentence)
        } else {
            candidateLine = ""
        }

        let cleanTitle: String
        if candidateLine.count >= 4 {
            cleanTitle = compactTitle(candidateLine, limit: 34)
        } else if let channelName, !channelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            cleanTitle = "跟进「\(channelName.trimmingCharacters(in: .whitespacesAndNewlines))」建议"
        } else {
            cleanTitle = "跟进刚才的整理方案"
        }

        let compactSummary = replyText
            .components(separatedBy: .newlines)
            .map { stripListAndMarkdownDecorations($0) }
            .filter { !$0.isEmpty }
            .prefix(3)
            .joined(separator: " / ")
        let note: String? = compactSummary.isEmpty ? nil : String(compactSummary.prefix(140))
        return (cleanTitle, note)
    }

    private static func isPureHeadingOrFence(_ line: String) -> Bool {
        line.hasPrefix("```") || line == "---" || line == "***"
    }

    private static func stripListAndMarkdownDecorations(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix("#") {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if text.hasPrefix("- ") || text.hasPrefix("* ") || text.hasPrefix("• ") || text.hasPrefix("· ") || text.hasPrefix("> ") {
            text = String(text.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        } else if let first = text.first, first.isNumber {
            let rest = text.drop(while: { $0.isNumber })
            if rest.hasPrefix(".") || rest.hasPrefix("、") || rest.hasPrefix(")") || rest.hasPrefix("）") {
                text = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
            }
        }
        text = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text
    }

    private static func compactTitle(_ text: String, limit: Int) -> String {
        // Cut at the first sentence terminator if early enough.
        let terminators = CharacterSet(charactersIn: "。！？；\n")
        let firstClause: String
        if let range = text.rangeOfCharacter(from: terminators),
           text.distance(from: text.startIndex, to: range.lowerBound) >= 6 {
            firstClause = String(text[..<range.lowerBound])
        } else {
            firstClause = text
        }
        let trimmed = firstClause.trimmingCharacters(in: CharacterSet(charactersIn: " ：:，,、。"))
        if trimmed.count <= limit {
            return trimmed
        }
        return String(trimmed.prefix(limit - 1)) + "…"
    }
}
