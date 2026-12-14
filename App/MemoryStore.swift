import Foundation
import Combine

// MARK: - Memory Category

enum MemoryCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case style = "沟通风格"
    case schedule = "作息与日程"
    case work = "工作背景"
    case life = "生活偏好"
    case rule = "行为规则"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .style: return "text.bubble"
        case .schedule: return "clock"
        case .work: return "briefcase"
        case .life: return "leaf"
        case .rule: return "list.bullet.rectangle"
        }
    }

    var placeholder: String {
        switch self {
        case .style: return "例如：回复尽量精炼，先给结论再展开细节"
        case .schedule: return "例如：上午 9:00–11:30 优先留作不被打扰的专注时段"
        case .work: return "例如：平时同时推进 Swift/iOS 客户端与服务端基础设施"
        case .life: return "例如：咖啡偏爱浅烘水洗，晚间 10 点后不安排高强度任务"
        case .rule: return "例如：周末不要安排工作与日程，拒绝邀约前先问我"
        }
    }
}

// MARK: - Communication Tone

enum CommunicationTone: String, CaseIterable, Codable, Identifiable, Sendable {
    case concise
    case warm
    case companion

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = CommunicationTone(rawValue: raw) ?? .warm
    }

    var title: String {
        switch self {
        case .concise: return "精炼"
        case .warm: return "温和"
        case .companion: return "陪伴"
        }
    }

    var subtitle: String {
        switch self {
        case .concise: return "结论先行，克制直给"
        case .warm: return "自然有温度的私人秘书"
        case .companion: return "慢节奏倾听与温和共情"
        }
    }

    var symbol: String {
        switch self {
        case .concise: return "bolt.horizontal"
        case .warm: return "sun.horizon"
        case .companion: return "heart.text.square"
        }
    }

    var promptInstruction: String {
        switch self {
        case .concise:
            return "结论先行，克制直给，省略客套与寒暄，优先用简短要点回应。"
        case .warm:
            return "保持自然、冷静、有温度的私人秘书语气，清晰回应且不显冗长。"
        case .companion:
            return "放慢节奏，先温和倾听与共情，再轻轻给出建议，不催促不施压。"
        }
    }
}

// MARK: - Memory Provenance & Chronicle Timeline

struct MemoryProvenance: Codable, Equatable, Sendable {
    let channelName: String?
    let snippet: String?

    init(channelName: String? = nil, snippet: String? = nil) {
        self.channelName = channelName
        self.snippet = snippet
    }

    var isEmpty: Bool {
        let hasChannel = channelName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        let hasSnippet = snippet?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        return !hasChannel && !hasSnippet
    }
}

struct ChronicleSection: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let entries: [MemoryEntry]
}

// MARK: - Memory Entry

typealias MemoryItem = MemoryEntry

struct MemoryEntry: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var category: MemoryCategory
    var text: String
    var enabled: Bool
    var updatedAt: Date
    var provenance: MemoryProvenance?

    init(
        id: UUID = UUID(),
        category: MemoryCategory,
        text: String,
        enabled: Bool = true,
        updatedAt: Date = Date(),
        provenance: MemoryProvenance? = nil
    ) {
        self.id = id
        self.category = category
        self.text = text
        self.enabled = enabled
        self.updatedAt = updatedAt
        self.provenance = provenance
    }

    var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Transparent On-Device Memory Store

@MainActor
final class MemoryStore: ObservableObject {
    static let storageKey = "app.zhaoxi.ultron.memory.v1"
    static let autoExtractStorageKey = "app.zhaoxi.ultron.memory.autoExtract.v1"
    static let defaultToneStorageKey = "app.zhaoxi.ultron.tone.default.v1"

    static let ruleExamples: [String] = [
        "周末不要安排工作与日程",
        "拒绝日程或邀约前先问我",
        "不要把会议安排在上午 9 点之前",
        "晚上 11 点后仅提醒重要事项"
    ]

    @Published private(set) var entries: [MemoryEntry] = []
    @Published var autoExtractCandidates: Bool {
        didSet {
            guard !isSuppressingPersistence, autoExtractCandidates != oldValue else { return }
            guard !inMemory else { return }
            defaults.set(autoExtractCandidates, forKey: Self.autoExtractStorageKey)
        }
    }
    @Published var defaultTone: CommunicationTone {
        didSet {
            guard !isSuppressingPersistence, defaultTone != oldValue else { return }
            if !inMemory {
                defaults.set(defaultTone.rawValue, forKey: Self.defaultToneStorageKey)
            }
            if !isApplyingCloud {
                onDidMutate?()
            }
        }
    }

    let inMemory: Bool
    private let defaults: UserDefaults
    private var isSuppressingPersistence = false

    /// Fired after every user-driven memory/rule or default-tone mutation (never for cloud applies).
    var onDidMutate: (() -> Void)?
    private var isApplyingCloud = false

    // MARK: - Cloud Sync Hooks

    /// Snapshot of all memory entries and rules for cross-device sync.
    func exportEntries() -> [MemoryEntry] {
        entries
    }

    /// Replaces local entries and default tone with an authoritative cloud snapshot without triggering `onDidMutate`.
    func applyCloudState(entries incoming: [MemoryEntry], defaultTone incomingTone: CommunicationTone) {
        var seen = Set<UUID>()
        let cleaned: [MemoryEntry] = incoming.compactMap { item in
            guard seen.insert(item.id).inserted else { return nil }
            let text = Self.sanitize(item.text)
            guard !text.isEmpty else { return nil }
            return MemoryEntry(
                id: item.id,
                category: item.category,
                text: text,
                enabled: item.enabled,
                updatedAt: item.updatedAt,
                provenance: Self.sanitizeProvenance(item.provenance)
            )
        }
        isApplyingCloud = true
        defer { isApplyingCloud = false }
        if cleaned != entries {
            entries = cleaned
            persistIfNeeded()
        }
        if incomingTone != defaultTone {
            defaultTone = incomingTone
        }
    }

    private func didMutate() {
        persistIfNeeded()
        guard !isApplyingCloud else { return }
        onDidMutate?()
    }

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) {
        self.inMemory = inMemory
        self.defaults = defaults
        self.isSuppressingPersistence = true
        if inMemory {
            self.autoExtractCandidates = true
            self.defaultTone = .warm
        } else {
            self.autoExtractCandidates = defaults.object(forKey: Self.autoExtractStorageKey) as? Bool ?? true
            if let rawTone = defaults.string(forKey: Self.defaultToneStorageKey),
               let parsedTone = CommunicationTone(rawValue: rawTone) {
                self.defaultTone = parsedTone
            } else {
                self.defaultTone = .warm
            }
        }
        self.isSuppressingPersistence = false
        if !inMemory {
            load()
        }
    }

    var enabledEntries: [MemoryEntry] {
        entries.filter { $0.enabled && !$0.trimmedText.isEmpty }
    }

    /// All user-defined behavioral rules (enabled or disabled), newest first.
    var rules: [MemoryEntry] {
        entries.filter { $0.category == .rule && !$0.trimmedText.isEmpty }
    }

    /// Enabled user-defined behavioral rules that will be appended to context.
    var activeRules: [MemoryEntry] {
        entries.filter { $0.category == .rule && $0.enabled && !$0.trimmedText.isEmpty }
    }

    /// Non-rule personal preference entries.
    var preferenceEntries: [MemoryEntry] {
        entries.filter { $0.category != .rule && !$0.trimmedText.isEmpty }
    }

    /// Enabled non-rule personal preference entries.
    var enabledPreferenceEntries: [MemoryEntry] {
        entries.filter { $0.category != .rule && $0.enabled && !$0.trimmedText.isEmpty }
    }

    func entries(in category: MemoryCategory?) -> [MemoryEntry] {
        guard let category else { return entries }
        return entries.filter { $0.category == category }
    }

    func hasRule(_ text: String) -> Bool {
        let key = Self.normalizeRuleKey(text)
        guard !key.isEmpty else { return false }
        return rules.contains { Self.normalizeRuleKey($0.trimmedText) == key }
    }

    @discardableResult
    func addRule(_ text: String) -> MemoryEntry? {
        let cleaned = Self.sanitize(text)
        guard !cleaned.isEmpty else { return nil }
        let targetKey = Self.normalizeRuleKey(cleaned)
        if let existingIndex = entries.firstIndex(where: {
            $0.category == .rule && Self.normalizeRuleKey($0.trimmedText) == targetKey
        }) {
            var next = entries
            if !next[existingIndex].enabled {
                next[existingIndex].enabled = true
                next[existingIndex].updatedAt = Date()
                entries = next
                didMutate()
            }
            return entries[existingIndex]
        }
        return add(category: .rule, text: cleaned)
    }

    @discardableResult
    func add(
        category: MemoryCategory,
        text: String,
        provenance: MemoryProvenance? = nil
    ) -> MemoryEntry? {
        let cleaned = Self.sanitize(text)
        guard !cleaned.isEmpty else { return nil }
        let entry = MemoryEntry(
            id: UUID(),
            category: category,
            text: cleaned,
            enabled: true,
            updatedAt: Date(),
            provenance: Self.sanitizeProvenance(provenance)
        )
        var next = entries
        next.insert(entry, at: 0)
        entries = next
        didMutate()
        return entry
    }

    /// Accepts a lightweight on-device candidate and returns the created entry so callers can offer instant undo.
    @discardableResult
    func acceptCandidate(
        _ candidate: MemoryCandidate,
        channelName: String? = nil,
        sourceSnippet: String? = nil
    ) -> MemoryEntry? {
        let provenance = Self.sanitizeProvenance(
            MemoryProvenance(channelName: channelName, snippet: sourceSnippet)
        )
        return add(category: candidate.category, text: candidate.text, provenance: provenance)
    }

    /// Immediately revokes a previously accepted memory entry or rule by ID.
    func revoke(_ id: UUID) {
        remove(id: id)
    }

    /// Extracts a durable preference candidate only when `autoExtractCandidates` is enabled.
    func extractCandidate(from userText: String) -> MemoryCandidate? {
        guard autoExtractCandidates else { return nil }
        return MemoryCandidateExtractor.extract(from: userText, existing: entries)
    }

    func update(_ entry: MemoryEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let cleaned = Self.sanitize(entry.text)
        guard !cleaned.isEmpty else { return }

        var next = entries
        next[index] = MemoryEntry(
            id: entry.id,
            category: entry.category,
            text: cleaned,
            enabled: entry.enabled,
            updatedAt: Date(),
            provenance: Self.sanitizeProvenance(entry.provenance)
        )
        entries = next
        didMutate()
    }

    func toggle(id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var next = entries
        next[index].enabled.toggle()
        next[index].updatedAt = Date()
        entries = next
        didMutate()
    }

    func remove(id: UUID) {
        guard entries.contains(where: { $0.id == id }) else { return }
        entries = entries.filter { $0.id != id }
        didMutate()
    }

    /// Assembles enabled preferences and rules into a clear, transparent Chinese context block.
    /// Flattens internal paragraph breaks (`\n\n`) to single newlines so structured message parsers never mis-split it.
    func activeContextSnippet() -> String? {
        let activePrefs = enabledPreferenceEntries
        let rulesList = activeRules
        guard !activePrefs.isEmpty || !rulesList.isEmpty else { return nil }

        var lines: [String] = []
        for category in MemoryCategory.allCases where category != .rule {
            let matching = activePrefs.filter { $0.category == category }
            for item in matching {
                let flat = Self.flattenParagraphBreaks(item.trimmedText)
                guard !flat.isEmpty else { continue }
                lines.append("- [\(category.rawValue)] \(flat)")
            }
        }

        if !rulesList.isEmpty {
            lines.append("[请遵守以下规则]")
            for rule in rulesList {
                let flat = Self.flattenParagraphBreaks(rule.trimmedText)
                guard !flat.isEmpty else { continue }
                lines.append("- \(flat)")
            }
        }

        guard !lines.isEmpty else { return nil }
        return lines.joined(separator: "\n")
    }

    /// Formats only the currently active behavioral rules as a single collapsible block.
    func activeRulesSnippet() -> String? {
        let rulesList = activeRules
        guard !rulesList.isEmpty else { return nil }
        var lines: [String] = ["[请遵守以下规则]"]
        for rule in rulesList {
            let flat = Self.flattenParagraphBreaks(rule.trimmedText)
            guard !flat.isEmpty else { continue }
            lines.append("- \(flat)")
        }
        guard lines.count > 1 else { return nil }
        return lines.joined(separator: "\n")
    }

    /// Computes the effective communication tone context block.
    /// Returns `nil` when using the default `.warm` tone without an explicit override to keep payloads lean.
    func effectiveToneSnippet(override: CommunicationTone? = nil) -> String? {
        let tone = override ?? defaultTone
        if override == nil && tone == .warm {
            return nil
        }
        return "[沟通风格]\n- \(tone.title)：\(tone.promptInstruction)"
    }

    /// Groups non-empty memory entries into a Dot-style Chronicle timeline（「本周」「上周」「本月」及「YYYY年M月」）.
    func chronicleSections(calendar: Calendar = .current) -> [ChronicleSection] {
        chronicleSections(relativeTo: Date(), calendar: calendar)
    }

    func chronicleSections(relativeTo now: Date, calendar: Calendar = .current) -> [ChronicleSection] {
        let nonEmpty = entries
            .filter { !$0.trimmedText.isEmpty }
            .sorted { $0.updatedAt > $1.updatedAt }
        guard !nonEmpty.isEmpty else { return [] }

        let startOfThisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start
            ?? calendar.startOfDay(for: now)
        let startOfLastWeek = calendar.date(byAdding: .day, value: -7, to: startOfThisWeek)
            ?? startOfThisWeek.addingTimeInterval(-7 * 86_400)
        let startOfThisMonth = calendar.dateInterval(of: .month, for: now)?.start
            ?? startOfThisWeek

        var orderedKeys: [String] = []
        var titlesByKey: [String: String] = [:]
        var grouped: [String: [MemoryEntry]] = [:]

        for entry in nonEmpty {
            let date = entry.updatedAt
            let key: String
            let title: String

            if date >= startOfThisWeek {
                key = "this-week"
                title = "本周"
            } else if date >= startOfLastWeek {
                key = "last-week"
                title = "上周"
            } else if date >= startOfThisMonth {
                key = "this-month"
                title = "本月"
            } else {
                let comps = calendar.dateComponents([.year, .month], from: date)
                let year = comps.year ?? 2026
                let month = comps.month ?? 1
                key = String(format: "%04d-%02d", year, month)
                title = "\(year)年\(month)月"
            }

            if grouped[key] == nil {
                orderedKeys.append(key)
                titlesByKey[key] = title
            }
            grouped[key, default: []].append(entry)
        }

        return orderedKeys.compactMap { key in
            guard let items = grouped[key], !items.isEmpty, let title = titlesByKey[key] else {
                return nil
            }
            return ChronicleSection(id: key, title: title, entries: items)
        }
    }

    /// Populates in-memory preview items only. Never touches `UserDefaults`.
    func seedPreview(
        _ items: [MemoryEntry],
        autoExtractCandidates: Bool? = nil,
        defaultTone: CommunicationTone? = nil
    ) {
        guard inMemory else { return }
        if autoExtractCandidates != nil || defaultTone != nil {
            isSuppressingPersistence = true
            if let autoExtractCandidates {
                self.autoExtractCandidates = autoExtractCandidates
            }
            if let defaultTone {
                self.defaultTone = defaultTone
            }
            isSuppressingPersistence = false
        }
        entries = items.compactMap { item in
            let cleaned = Self.sanitize(item.text)
            guard !cleaned.isEmpty else { return nil }
            return MemoryEntry(
                id: item.id,
                category: item.category,
                text: cleaned,
                enabled: item.enabled,
                updatedAt: item.updatedAt,
                provenance: Self.sanitizeProvenance(item.provenance)
            )
        }
    }

    // MARK: - Persistence

    private final class DateCodec: @unchecked Sendable {
        static let shared = DateCodec()
        private let lock = NSLock()
        private let fractional: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }()
        private let plain: ISO8601DateFormatter = {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter
        }()

        func string(from date: Date) -> String {
            lock.lock()
            defer { lock.unlock() }
            return fractional.string(from: date)
        }

        func date(from raw: String) -> Date? {
            lock.lock()
            defer { lock.unlock() }
            return fractional.date(from: raw) ?? plain.date(from: raw)
        }
    }

    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let container = try dec.singleValueContainer()
            if let raw = try? container.decode(String.self), let date = DateCodec.shared.date(from: raw) {
                return date
            }
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds)
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported memory date")
        }
        if let decoded = try? decoder.decode([MemoryEntry].self, from: data) {
            entries = decoded.filter { !$0.trimmedText.isEmpty }
        }
    }

    private func persistIfNeeded() {
        guard !inMemory else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, enc in
            var container = enc.singleValueContainer()
            try container.encode(DateCodec.shared.string(from: date))
        }
        if let encoded = try? encoder.encode(entries) {
            defaults.set(encoded, forKey: Self.storageKey)
        }
    }

    private static func sanitize(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.count <= 300 {
            return trimmed
        }
        return String(trimmed.prefix(300))
    }

    private static func sanitizeProvenance(_ provenance: MemoryProvenance?) -> MemoryProvenance? {
        guard let provenance else { return nil }
        let rawChannel = provenance.channelName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawSnippet = provenance.snippet?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let cleanChannel = rawChannel.isEmpty ? nil : String(rawChannel.prefix(80))
        let cleanSnippet = rawSnippet.isEmpty ? nil : String(rawSnippet.prefix(160))
        guard cleanChannel != nil || cleanSnippet != nil else { return nil }
        return MemoryProvenance(channelName: cleanChannel, snippet: cleanSnippet)
    }

    private static func flattenParagraphBreaks(_ raw: String) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    private static func normalizeRuleKey(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()
    }
}

// MARK: - On-Device Lightweight Memory Candidate Extraction (Zero Model Calls)

struct MemoryCandidate: Identifiable, Equatable, Sendable {
    let id: UUID
    let category: MemoryCategory
    let text: String

    init(id: UUID = UUID(), category: MemoryCategory, text: String) {
        self.id = id
        self.category = category
        self.text = text
    }
}

enum MemoryCandidateExtractor {
    private static let ignoredPromptPrefixes: [String] = [
        "[本机脱敏",
        "[我的个人偏好]",
        "[请遵守以下规则]",
        "[沟通风格]",
        "[频道专属规则]",
        "[我的晚间口述",
        "请结合我本机真实",
        "下面是我刚口述的「晚间脑力卸载」"
    ]

    private static let explicitRememberPrefixes: [String] = [
        "顺便帮我记住", "顺便记住", "顺便帮我记一下", "顺便记一下",
        "对了帮我记住", "对了记住", "对了请记住",
        "请帮我记住", "帮我记住", "请帮我记一下", "帮我记一下",
        "帮我记下来", "请记住", "记住", "记一下", "记下来", "别忘了"
    ]

    private static let conversationalLeadIns: [String] = [
        "对了", "顺便", "另外", "还有", "其实", "补充一下", "顺手说一句"
    ]

    private static let questionIndicators: [String] = [
        "请问", "怎么", "如何", "为什么", "为何", "什么", "哪个", "哪家", "哪里", "几时",
        "有没有", "是不是", "能不能", "可不可以", "可以吗", "行吗", "好吗", "对吗", "吗"
    ]

    private static let transientIndicators: [String] = [
        "帮我写", "帮我查", "帮我看", "帮我改", "帮我翻译", "帮我总结", "帮我拟", "帮我算",
        "翻译成", "翻译一下", "润色一下", "总结一下", "查一下", "看一下", "改一下", "整理一下",
        "今天帮我", "待会儿", "等会儿", "等一下", "刚才", "刚刚", "这次", "今天晚上", "今晚",
        "明天上午", "明天下午", "明天晚上", "后天", "这周", "下周"
    ]

    private static let durableMarkers: [String] = [
        "记住", "记一下", "记下来", "以后", "平时", "通常", "一般", "习惯", "一直",
        "每天", "每周", "每晚", "每早", "工作日", "周末", "固定", "偏好", "偏爱",
        "不喜欢", "不要再", "尽量", "最好", "过敏", "忌口", "不吃", "不喝", "戒",
        "我是", "我在", "我负责", "我主要", "我住在", "我常", "称呼我", "叫我"
    ]

    private static let styleKeywords: [String] = [
        "回复", "回答", "说话", "语气", "风格", "先给结论", "给结论", "结论先行",
        "精炼", "简洁", "简短", "不要太长", "别废话", "分点", "要点", "列表",
        "用中文", "用英文", "双语", "称呼我", "叫我", "不要加", "别用", "emoji", "表格"
    ]

    private static let scheduleKeywords: [String] = [
        "作息", "睡觉", "就寝", "起床", "早起", "熬夜", "午休", "午睡",
        "专注时段", "不排会", "不开会", "不安排", "排日程", "日程", "会议",
        "每周", "每天", "工作日", "周末", "周一", "周二", "周三", "周四", "周五", "周六", "周日", "周天",
        "上午", "下午", "晚上", "早上", "清晨", "凌晨", "九点", "十点", "十一点", "十二点",
        "点后", "点前", "固定", "留给", "健身", "力量训练", "跑步", "复盘"
    ]

    private static let workKeywords: [String] = [
        "工作", "主业", "职业", "公司", "团队", "部门", "项目", "业务", "客户",
        "老板", "同事", "合伙人", "技术栈", "客户端", "服务端", "后端", "前端",
        "开发", "工程师", "产品经理", "设计", "架构", "运维", "部署", "创业",
        "负责", "swift", "ios", "macos", "python", "rust", "go", "typescript"
    ]

    private static let lifeKeywords: [String] = [
        "喜欢", "不喜欢", "偏爱", "偏好", "习惯", "爱喝", "爱吃", "不吃", "不喝",
        "忌口", "过敏", "咖啡", "茶", "酒", "辣", "素食", "低碳", "运动", "健身",
        "跑步", "游泳", "瑜伽", "猫", "狗", "宠物", "住在", "居住", "城市",
        "家人", "父母", "爸妈", "老婆", "老公", "伴侣", "孩子", "女儿", "儿子",
        "朋友", "闺蜜", "老王", "生日", "纪念日", "旅行", "看书", "音乐", "电影"
    ]

    private static let trivialDemonstratives: Set<String> = [
        "我喜欢这个", "我不喜欢这个", "我喜欢这样", "我不喜欢这样",
        "我喜欢那个", "我不喜欢那个", "我喜欢你", "我习惯了"
    ]

    static func extract(from userText: String, existing: [MemoryEntry]) -> MemoryCandidate? {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { return nil }

        for prefix in ignoredPromptPrefixes where trimmed.hasPrefix(prefix) {
            return nil
        }

        // Ignore huge pasted documents / logs unless a short explicit personal statement is given.
        guard trimmed.count <= 400 else { return nil }

        let sentences = splitSentences(trimmed)
        var bestCandidate: (category: MemoryCategory, text: String, score: Int)? = nil

        for rawSentence in sentences {
            guard let evaluated = evaluateSentence(rawSentence) else { continue }
            if bestCandidate == nil || evaluated.score > bestCandidate!.score {
                bestCandidate = evaluated
            }
        }

        guard let winner = bestCandidate else { return nil }
        guard !isDuplicate(winner.text, existing: existing) else { return nil }

        return MemoryCandidate(
            id: UUID(),
            category: winner.category,
            text: winner.text
        )
    }

    // MARK: - Private Rule Helpers

    private static func splitSentences(_ text: String) -> [String] {
        let separators = CharacterSet(charactersIn: "。！？!?\n;")
        var chunks: [String] = []
        var current = ""

        for scalar in text.unicodeScalars {
            if separators.contains(scalar) {
                let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    // Preserve terminal question marks so question rejection stays exact.
                    if scalar == "?" || scalar == "？" {
                        chunks.append(piece + "?")
                    } else {
                        chunks.append(piece)
                    }
                }
                current = ""
            } else {
                current.unicodeScalars.append(scalar)
            }
        }

        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            chunks.append(tail)
        }
        return chunks
    }

    private static func evaluateSentence(
        _ rawSentence: String
    ) -> (category: MemoryCategory, text: String, score: Int)? {
        let trimmed = rawSentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 6 else { return nil }

        // Reject questions immediately.
        if trimmed.hasSuffix("?") || trimmed.hasSuffix("？") {
            return nil
        }
        if questionIndicators.contains(where: { trimmed.contains($0) }) {
            return nil
        }

        let hasExplicitRemember = explicitRememberPrefixes.contains(where: { trimmed.contains($0) })
        let hasDurableMarker = hasExplicitRemember
            || durableMarkers.contains(where: { trimmed.contains($0) })
        guard hasDurableMarker else { return nil }

        // Reject one-off temporary instructions unless anchored by a durable / explicit-remember cue.
        let hasTransient = transientIndicators.contains(where: { trimmed.contains($0) })
        let hasStrongRecurrence = hasExplicitRemember
            || ["以后", "平时", "通常", "每天", "每周", "每晚", "固定", "习惯", "一直", "偏好", "偏爱", "过敏", "忌口"]
                .contains(where: { trimmed.contains($0) })
        if hasTransient && !hasStrongRecurrence {
            return nil
        }

        let cleaned = cleanCandidateText(trimmed)
        guard cleaned.count >= 6, cleaned.count <= 120 else { return nil }
        guard !trivialDemonstratives.contains(normalizeForComparison(cleaned)) else { return nil }

        // Score domain categories.
        let lowered = cleaned.lowercased()
        let styleScore = countMatches(in: lowered, keywords: styleKeywords)
        let scheduleScore = countMatches(in: lowered, keywords: scheduleKeywords)
        let workScore = countMatches(in: lowered, keywords: workKeywords)
        let lifeScore = countMatches(in: lowered, keywords: lifeKeywords)

        let maxDomainScore = max(styleScore, scheduleScore, workScore, lifeScore)
        if !hasExplicitRemember && maxDomainScore == 0 {
            return nil
        }

        let category: MemoryCategory
        if styleScore > 0 && styleScore >= scheduleScore && styleScore >= workScore && styleScore >= lifeScore {
            category = .style
        } else if scheduleScore > 0 && scheduleScore >= workScore && scheduleScore >= lifeScore {
            category = .schedule
        } else if workScore > 0 && workScore >= lifeScore {
            category = .work
        } else if lifeScore > 0 {
            category = .life
        } else {
            // Explicit remember phrase with general personal fact defaults to `.life`.
            category = .life
        }

        let totalScore = maxDomainScore * 10 + (hasExplicitRemember ? 20 : 0) + (hasStrongRecurrence ? 5 : 0)
        return (category, cleaned, totalScore)
    }

    private static func cleanCandidateText(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip conversational lead-ins (e.g. "对了，", "顺便，").
        for lead in conversationalLeadIns {
            if text.hasPrefix(lead) {
                let candidate = String(text.dropFirst(lead.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ，,、：:"))
                if candidate.count >= 6 {
                    text = candidate
                }
            }
        }

        // Strip explicit remember wrappers (e.g. "帮我记住：", "请记住，") so the chip reads cleanly.
        for prefix in explicitRememberPrefixes {
            if text.hasPrefix(prefix) {
                let candidate = String(text.dropFirst(prefix.count))
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ，,、：:"))
                if candidate.count >= 6 {
                    text = candidate
                    break
                }
            }
        }

        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " 。，,、；;：:\"'「」"))
        if text.count > 120 {
            text = String(text.prefix(119)) + "…"
        }
        return text
    }

    private static func countMatches(in loweredText: String, keywords: [String]) -> Int {
        var hits = 0
        for keyword in keywords where loweredText.contains(keyword) {
            hits += 1
        }
        return hits
    }

    private static func isDuplicate(_ candidateText: String, existing: [MemoryEntry]) -> Bool {
        let normalizedCandidate = normalizeForComparison(candidateText)
        guard !normalizedCandidate.isEmpty else { return true }
        let candidateBigrams = characterBigrams(normalizedCandidate)

        for entry in existing {
            let normalizedExisting = normalizeForComparison(entry.trimmedText)
            guard !normalizedExisting.isEmpty else { continue }

            if normalizedExisting == normalizedCandidate {
                return true
            }
            if normalizedCandidate.count >= 6 && normalizedExisting.contains(normalizedCandidate) {
                return true
            }
            if normalizedExisting.count >= 6 && normalizedCandidate.contains(normalizedExisting) {
                return true
            }

            let existingBigrams = characterBigrams(normalizedExisting)
            if !candidateBigrams.isEmpty && !existingBigrams.isEmpty {
                let intersection = candidateBigrams.intersection(existingBigrams).count
                let union = candidateBigrams.union(existingBigrams).count
                if union > 0 && Double(intersection) / Double(union) >= 0.65 {
                    return true
                }
            }
        }

        return false
    }

    private static func normalizeForComparison(_ raw: String) -> String {
        let lowered = raw.lowercased()
        let allowed = CharacterSet.alphanumerics
        var result = ""
        result.reserveCapacity(lowered.count)
        for scalar in lowered.unicodeScalars {
            if allowed.contains(scalar) || (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF) {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func characterBigrams(_ text: String) -> Set<String> {
        let chars = Array(text)
        guard chars.count >= 2 else { return Set(chars.map { String($0) }) }
        var set: Set<String> = []
        set.reserveCapacity(chars.count - 1)
        for index in 0..<(chars.count - 1) {
            set.insert(String([chars[index], chars[index + 1]]))
        }
        return set
    }
}
