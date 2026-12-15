import SwiftUI
import Combine

// MARK: - Channel Tint Palette (Claude Duet Morandi Warm Spectrum)

enum ChannelTint: String, CaseIterable, Codable, Sendable, Identifiable {
    case vermilion   // 陶土色（Duet 默认）
    case coral       // 蜜桃色
    case amber       // 铅笔黄
    case jade        // 矿物绿
    case slate       // 云灰
    case indigo      // 天蓝
    case plum        // 珊瑚色
    case stone       // 旧版中性灰，只在已有数据里保留，不再出现在选色里
    case blush       // 无花果色
    case lavender    // 石楠紫
    case matcha      // 抹茶绿

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = ChannelTint(rawValue: raw) ?? .vermilion
    }

    var label: String {
        switch self {
        case .blush: return "无花果色"
        case .plum: return "珊瑚色"
        case .coral: return "蜜桃色"
        case .vermilion: return "陶土色"
        case .amber: return "铅笔黄"
        case .matcha: return "抹茶绿"
        case .jade: return "矿物绿"
        case .slate: return "云灰"
        case .indigo: return "天蓝"
        case .lavender: return "石楠紫"
        case .stone: return "暖石"
        }
    }

    /// Duet 建频道弹窗里 10 个色块的实测色值（claude.ai/duet，2026-12-15）。
    private var duetRGB: (r: Double, g: Double, b: Double) {
        func c(_ r: Double, _ g: Double, _ b: Double) -> (r: Double, g: Double, b: Double) { (r / 255, g / 255, b / 255) }
        switch self {
        case .blush: return c(238, 127, 172)
        case .plum: return c(235, 204, 204)
        case .coral: return c(235, 201, 183)
        case .vermilion: return c(241, 138, 89)
        case .amber: return c(228, 156, 6)
        case .matcha: return c(83, 197, 86)
        case .jade: return c(43, 198, 165)
        case .slate: return c(197, 211, 224)
        case .indigo: return c(106, 171, 241)
        case .lavender: return c(168, 154, 240)
        case .stone: return c(184, 176, 164)
        }
    }

    /// 选色面板里色块本身的颜色，与 Duet 完全一致。
    var swatch: Color { Color(red: duetRGB.r, green: duetRGB.g, blue: duetRGB.b) }

    /// 浅色色块太淡，用作图标或描边时要压深一些才看得清。
    private var isPastel: Bool {
        switch self {
        case .plum, .coral, .slate, .stone: return true
        default: return false
        }
    }

    private static func mix(_ a: (r: Double, g: Double, b: Double), _ b: (r: Double, g: Double, b: Double), _ t: Double) -> Color {
        Color(red: a.r * (1 - t) + b.r * t, green: a.g * (1 - t) + b.g * t, blue: a.b * (1 - t) + b.b * t)
    }

    /// 图标与强调色文字：色块本身（`swatch`）与 Duet 完全一致；这里再压深一档，让图标和色名在浅底上对比度不低于约 3:1。
    func foreground(for scheme: ColorScheme) -> Color {
        let base = duetRGB
        if scheme == .dark { return Self.mix(base, (1, 1, 1), 0.10) }
        return isPastel ? Self.mix(base, (0.25, 0.20, 0.18), 0.45) : Self.mix(base, (0, 0, 0), 0.22)
    }

    func wash(for scheme: ColorScheme) -> Color {
        foreground(for: scheme).opacity(scheme == .dark ? 0.22 : 0.12)
    }

    func stroke(for scheme: ColorScheme, emphasized: Bool = false) -> Color {
        let dark = scheme == .dark
        let opacity: Double = emphasized
            ? (dark ? 0.38 : 0.28)
            : (dark ? 0.22 : 0.15)
        return foreground(for: scheme).opacity(opacity)
    }

    /// 自己发的消息气泡底色：陶土保持已调好的桃色，其余由色块混白（浅色）或混深底（深色）得到。
    func userBubbleBackground(for scheme: ColorScheme) -> Color {
        if self == .vermilion {
            return scheme == .dark
                ? Color(red: 0.258, green: 0.180, blue: 0.152)
                : Color(red: 0.996, green: 0.808, blue: 0.729)
        }
        let base = duetRGB
        if scheme == .dark { return Self.mix((0.12, 0.115, 0.11), base, 0.20) }
        return Self.mix(base, (1, 1, 1), isPastel ? 0.30 : 0.55)
    }

    /// 选色面板里按 Duet 顺序排列的 10 个色块（`.stone` 只在当前频道正在用时补在最后）。
    static let duetPalette10: [ChannelTint] = [
        .blush, .plum, .coral, .vermilion, .amber, .matcha, .jade, .slate, .indigo, .lavender
    ]

    /// Whisper-thin tinted hairline border paired with `userBubbleBackground(for:)`.
    func userBubbleBorder(for scheme: ColorScheme) -> Color {
        foreground(for: scheme).opacity(scheme == .dark ? 0.24 : 0.14)
    }
}

// MARK: - Channel Icon Catalog (30 Curated Duet-Style Light-Outline SF Symbols)

enum ChannelIconCatalog {
    /// 30 light-outline SF Symbols covering everyday life & project themes:
    /// 居家、出行、工作、学习、财务、健康、阅读、灵感、代码、写作、计划、购物、人脉等。
    static let all: [String] = [
        "sparkles",
        "house",
        "airplane",
        "briefcase",
        "graduationcap",
        "creditcard",
        "heart",
        "book.closed",
        "lightbulb",
        "chevron.left.forwardslash.chevron.right",
        "pencil.line",
        "map",
        "calendar",
        "checklist",
        "bag",
        "person.2",
        "envelope",
        "doc.text",
        "folder",
        "terminal",
        "network",
        "paintbrush",
        "camera",
        "music.note",
        "leaf",
        "cup.and.saucer",
        "fork.knife",
        "figure.run",
        "gift",
        "star"
    ]

    /// First 24 curated light-outline SF Symbols for the Duet 3×8 customize sheet grid.
    static let duet24: [String] = Array(all.prefix(24))

    static func accessibilityLabel(for symbol: String) -> String {
        switch symbol {
        case "sparkles": return "星光"
        case "house": return "居家"
        case "airplane": return "出行"
        case "briefcase": return "工作"
        case "graduationcap": return "学习"
        case "creditcard": return "财务"
        case "heart": return "健康"
        case "book.closed": return "阅读"
        case "lightbulb": return "灵感"
        case "chevron.left.forwardslash.chevron.right": return "代码"
        case "pencil.line": return "写作"
        case "map": return "规划"
        case "calendar": return "日程"
        case "checklist": return "清单"
        case "bag": return "购物"
        case "person.2": return "人脉"
        case "envelope": return "邮件"
        case "doc.text": return "文档"
        case "folder": return "项目"
        case "terminal": return "终端"
        case "network": return "网络"
        case "paintbrush": return "设计"
        case "camera": return "影像"
        case "music.note": return "音乐"
        case "leaf": return "专注"
        case "cup.and.saucer": return "日常"
        case "fork.knife": return "饮食"
        case "figure.run": return "运动"
        case "gift": return "心意"
        case "star": return "收藏"
        default: return "图标"
        }
    }
}

// MARK: - Channel Quick Templates

struct ChannelTemplate: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let icon: String
    let tint: ChannelTint
    let purpose: String
    let defaultTone: CommunicationTone
}

// MARK: - Channel Profile Metadata (Session ID -> Lightweight Appearance & Channel Rules)

struct ChannelProfile: Codable, Equatable, Sendable, Identifiable {
    let id: String
    var name: String
    var icon: String
    var tint: ChannelTint
    var note: String
    var isPrimary: Bool
    var updatedAt: Date
    var defaultTone: CommunicationTone?
    var channelRules: [String]
    var isArchived: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case icon
        case tint
        case note
        case isPrimary
        case updatedAt
        case defaultTone
        case channelRules
        case isArchived
    }

    init(
        id: String,
        name: String,
        icon: String = "sparkles",
        tint: ChannelTint = .vermilion,
        note: String = "",
        isPrimary: Bool = false,
        updatedAt: Date = Date(),
        defaultTone: CommunicationTone? = nil,
        channelRules: [String] = [],
        isArchived: Bool = false
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.tint = tint
        self.note = note
        self.isPrimary = isPrimary
        self.updatedAt = updatedAt
        self.defaultTone = defaultTone
        self.channelRules = channelRules
        self.isArchived = isArchived
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        icon = try container.decodeIfPresent(String.self, forKey: .icon) ?? "sparkles"
        tint = try container.decodeIfPresent(ChannelTint.self, forKey: .tint) ?? .vermilion
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        isPrimary = try container.decodeIfPresent(Bool.self, forKey: .isPrimary) ?? false
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        defaultTone = try container.decodeIfPresent(CommunicationTone.self, forKey: .defaultTone)
        channelRules = try container.decodeIfPresent([String].self, forKey: .channelRules) ?? []
        isArchived = try container.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedNote: String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Formats cleaned channel-scoped rules as a collapsible `[频道专属规则]` block, or `nil` when empty.
    func resolvedRulesSnippet() -> String? {
        let cleaned = Self.sanitizeRules(channelRules)
        guard !cleaned.isEmpty else { return nil }
        let body = cleaned.map { "- \($0)" }.joined(separator: "\n")
        return "[频道专属规则]\n\(body)"
    }

    /// Formats channel instructions (`note`) and cleaned `channelRules` together as a single
    /// collapsible `[频道专属规则]` block (guaranteed free of blank lines so `StructuredUserMessage.parse`
    /// keeps the entire block folded out of the visible chat bubble), or `nil` when both are empty.
    func resolvedInstructionsSnippet() -> String? {
        var lines: [String] = []
        var seen = Set<String>()

        let normalizedNote = String(trimmedNote.prefix(600))
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        for rawLine in normalizedNote.components(separatedBy: "\n") {
            var cleaned = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            if cleaned.hasPrefix("- ") {
                cleaned = String(cleaned.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else if cleaned.hasPrefix("• ") {
                cleaned = String(cleaned.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            guard !cleaned.isEmpty else { continue }
            if seen.insert(cleaned.lowercased()).inserted {
                lines.append("- \(cleaned)")
            }
        }

        for rule in Self.sanitizeRules(channelRules) {
            if seen.insert(rule.lowercased()).inserted {
                lines.append("- \(rule)")
            }
        }

        guard !lines.isEmpty else { return nil }
        return "[频道专属规则]\n" + lines.joined(separator: "\n")
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return trimmedName.localizedCaseInsensitiveContains(q)
            || trimmedNote.localizedCaseInsensitiveContains(q)
            || channelRules.contains { $0.localizedCaseInsensitiveContains(q) }
    }

    static func sanitizeRules(_ rawRules: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in rawRules {
            let normalized = raw
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty else { continue }
            let clipped = normalized.count <= 200 ? normalized : String(normalized.prefix(200))
            let dedupKey = clipped.lowercased()
            guard seen.insert(dedupKey).inserted else { continue }
            result.append(clipped)
            if result.count >= 20 {
                break
            }
        }
        return result
    }
}

// MARK: - Channel Store

@MainActor
final class ChannelStore: ObservableObject {
    static let storageKey = "app.zhaoxi.ultron.channels.v1"

    /// 4 curated life & work quick-start templates for creating new channels.
    static let templates: [ChannelTemplate] = [
        ChannelTemplate(
            id: "project",
            name: "项目推进",
            icon: "briefcase",
            tint: .indigo,
            purpose: "聚焦核心里程碑、拆解下一步行动与关键风险，保持高信噪比推进。",
            defaultTone: .concise
        ),
        ChannelTemplate(
            id: "travel",
            name: "出行规划",
            icon: "airplane",
            tint: .slate,
            purpose: "梳理交通路线、住宿对比、行程节点与随身清单，让每次出行更省心。",
            defaultTone: .warm
        ),
        ChannelTemplate(
            id: "study",
            name: "学习与阅读",
            icon: "book.closed",
            tint: .jade,
            purpose: "沉淀阅读笔记、提炼核心观点，安排轻松可持续的学习节奏。",
            defaultTone: .warm
        ),
        ChannelTemplate(
            id: "home",
            name: "居家生活",
            icon: "house",
            tint: .coral,
            purpose: "打理居家采买、日常琐事、饮食健康与生活灵感，不急不躁。",
            defaultTone: .companion
        )
    ]

    /// 30 curated light-outline SF Symbols (backed by `ChannelIconCatalog`).
    static var channelIcons: [String] { ChannelIconCatalog.all }

    static func iconAccessibilityLabel(for symbol: String) -> String {
        ChannelIconCatalog.accessibilityLabel(for: symbol)
    }

    @Published private(set) var profiles: [String: ChannelProfile] = [:] {
        didSet {
            cachedPrimaryProfile = Self.resolvePrimaryProfile(in: profiles)
        }
    }
    private var cachedPrimaryProfile: ChannelProfile?

    /// Lightweight in-memory unread session tracking (never persisted to disk or UserDefaults).
    @Published private(set) var unreadChannelIDs: Set<String> = []

    var hasAnyUnread: Bool {
        !unreadChannelIDs.isEmpty
    }

    let inMemory: Bool
    private let defaults: UserDefaults

    /// Fired after every user-driven profile mutation (never for cloud applies or unread changes).
    var onDidMutate: (() -> Void)?
    private var isApplyingCloud = false

    /// Canonical display name of the always-present primary channel.
    static let primaryChannelName = "全部"

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) {
        self.inMemory = inMemory
        self.defaults = defaults
        if !inMemory {
            load()
        }
    }

    func markUnread(_ sessionID: String) {
        let cleanedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty, !unreadChannelIDs.contains(cleanedID) else { return }
        unreadChannelIDs.insert(cleanedID)
    }

    func clearUnread(_ sessionID: String) {
        let cleanedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty, unreadChannelIDs.contains(cleanedID) else { return }
        unreadChannelIDs.remove(cleanedID)
    }

    func isUnread(_ sessionID: String) -> Bool {
        let cleanedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty else { return false }
        return unreadChannelIDs.contains(cleanedID)
    }

    func clearAllUnread() {
        guard !unreadChannelIDs.isEmpty else { return }
        unreadChannelIDs.removeAll()
    }

    func profile(for id: String) -> ChannelProfile? {
        profiles[id]
    }

    func primaryProfile() -> ChannelProfile? {
        cachedPrimaryProfile
    }

    private static func resolvePrimaryProfile(in map: [String: ChannelProfile]) -> ChannelProfile? {
        var winner: ChannelProfile?
        for profile in map.values where profile.isPrimary && !profile.isArchived {
            if let current = winner {
                if profile.updatedAt > current.updatedAt
                    || (profile.updatedAt == current.updatedAt && profile.id < current.id) {
                    winner = profile
                }
            } else {
                winner = profile
            }
        }
        return winner
    }

    func displayName(for conversation: Conversation) -> String {
        if let name = profiles[conversation.id]?.trimmedName, !name.isEmpty {
            return name
        }
        return conversation.label
    }

    /// Returns active conversations that have an active (non-archived) `ChannelProfile`, ordered with the primary channel first,
    /// followed by custom project channels sorted by most recent activity.
    func pinnedProfiles(matching conversations: [Conversation]) -> [(Conversation, ChannelProfile)] {
        let matched: [(Conversation, ChannelProfile)] = conversations.compactMap { conversation in
            guard let profile = profiles[conversation.id], !profile.isArchived else { return nil }
            return (conversation, profile)
        }

        return matched.sorted { lhs, rhs in
            if lhs.1.isPrimary != rhs.1.isPrimary {
                return lhs.1.isPrimary
            }
            let lhsDate = lhs.0.date ?? lhs.1.updatedAt
            let rhsDate = rhs.0.date ?? rhs.1.updatedAt
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            if lhs.1.updatedAt != rhs.1.updatedAt {
                return lhs.1.updatedAt > rhs.1.updatedAt
            }
            return lhs.1.trimmedName.localizedStandardCompare(rhs.1.trimmedName) == .orderedAscending
        }
    }

    func primaryMatch(in conversations: [Conversation]) -> (Conversation, ChannelProfile)? {
        pinnedProfiles(matching: conversations).first { $0.1.isPrimary }
    }

    func secondaryProfiles(matching conversations: [Conversation]) -> [(Conversation, ChannelProfile)] {
        pinnedProfiles(matching: conversations).filter { !$0.1.isPrimary }
    }

    func upsert(_ profile: ChannelProfile) {
        let cleanedID = profile.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty else { return }

        let resolvedArchived = profile.isArchived
        let resolvedPrimary = resolvedArchived ? false : profile.isPrimary

        var next = profiles
        if resolvedPrimary {
            for key in next.keys where key != cleanedID {
                next[key]?.isPrimary = false
            }
        }

        let cleanedName = String(profile.trimmedName.prefix(80))
        let existingName = next[cleanedID]?.trimmedName ?? ""
        let resolvedName = cleanedName.isEmpty
            ? (existingName.isEmpty ? "未命名频道" : existingName)
            : cleanedName
        let resolvedIcon = profile.icon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "sparkles"
            : profile.icon
        let cleanedNote = String(profile.trimmedNote.prefix(600))
        let cleanedRules = ChannelProfile.sanitizeRules(profile.channelRules)

        next[cleanedID] = ChannelProfile(
            id: cleanedID,
            name: resolvedName,
            icon: resolvedIcon,
            tint: profile.tint,
            note: cleanedNote,
            isPrimary: resolvedPrimary,
            updatedAt: profile.updatedAt,
            defaultTone: profile.defaultTone,
            channelRules: cleanedRules,
            isArchived: resolvedArchived
        )

        profiles = next
        didMutate()
    }

    func setPrimary(sessionID: String, fallbackTitle: String) {
        let cleanedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty else { return }

        var next = profiles
        for key in next.keys where key != cleanedID {
            next[key]?.isPrimary = false
        }

        let cleanedFallback = String(fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        if var existing = next[cleanedID] {
            existing.isPrimary = true
            existing.isArchived = false
            existing.updatedAt = Date()
            if existing.trimmedName.isEmpty {
                existing.name = cleanedFallback.isEmpty ? "主频道" : cleanedFallback
            }
            next[cleanedID] = existing
        } else {
            next[cleanedID] = ChannelProfile(
                id: cleanedID,
                name: cleanedFallback.isEmpty ? "主频道" : cleanedFallback,
                icon: "sparkles",
                tint: .vermilion,
                note: "",
                isPrimary: true,
                updatedAt: Date()
            )
        }

        profiles = next
        didMutate()
    }

    func remove(id: String) {
        guard profiles[id] != nil else { return }
        var next = profiles
        next.removeValue(forKey: id)
        profiles = next
        didMutate()
    }

    /// Soft-archives a channel profile while preserving its name, icon, tint, instructions, tone, and rules
    /// so unarchiving restores the full appearance and configuration losslessly.
    func markArchived(_ sessionID: String) {
        let cleanedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty else { return }
        clearUnread(cleanedID)
        guard var existing = profiles[cleanedID] else { return }
        guard !existing.isArchived || existing.isPrimary else { return }
        existing.isArchived = true
        existing.isPrimary = false
        existing.updatedAt = Date()
        var next = profiles
        next[cleanedID] = existing
        profiles = next
        didMutate()
    }

    /// Restores a soft-archived channel profile back to active status with all preserved metadata intact.
    func markUnarchived(_ sessionID: String) {
        let cleanedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty else { return }
        guard var existing = profiles[cleanedID], existing.isArchived else { return }
        existing.isArchived = false
        existing.updatedAt = Date()
        var next = profiles
        next[cleanedID] = existing
        profiles = next
        didMutate()
    }

    /// Permanently detaches any channel profile (including the primary channel) bound to a deleted session ID.
    /// Use `markArchived(_:)` for reversible archiving; reserve `detachSession(_:)` for confirmed permanent deletion.
    func detachSession(_ sessionID: String) {
        let cleanedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedID.isEmpty else { return }
        clearUnread(cleanedID)
        guard profiles[cleanedID] != nil else { return }
        var next = profiles
        next.removeValue(forKey: cleanedID)
        profiles = next
        didMutate()
    }

    // MARK: - Cloud Sync Hooks

    /// Snapshot of all channel profiles for cross-device sync, primary first then active before archived, newest first.
    func exportProfiles() -> [ChannelProfile] {
        profiles.values.sorted { lhs, rhs in
            if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
            if lhs.isArchived != rhs.isArchived { return !lhs.isArchived }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id < rhs.id
        }
    }

    /// Replaces local profiles with an authoritative cloud snapshot without triggering `onDidMutate`.
    /// Sanitizes names/rules, preserves `isArchived`, and enforces a single active primary channel.
    func applyCloudProfiles(_ incoming: [ChannelProfile]) {
        var next: [String: ChannelProfile] = [:]
        for item in incoming {
            let cleanedID = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedID.isEmpty else { continue }
            let name = String(item.trimmedName.prefix(80))
            let icon = item.icon.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedPrimary = item.isArchived ? false : item.isPrimary
            next[cleanedID] = ChannelProfile(
                id: cleanedID,
                name: name.isEmpty ? (resolvedPrimary ? Self.primaryChannelName : "未命名频道") : name,
                icon: icon.isEmpty ? "sparkles" : icon,
                tint: item.tint,
                note: String(item.trimmedNote.prefix(600)),
                isPrimary: resolvedPrimary,
                updatedAt: item.updatedAt,
                defaultTone: item.defaultTone,
                channelRules: ChannelProfile.sanitizeRules(item.channelRules),
                isArchived: item.isArchived
            )
        }
        let normalized = normalizePrimary(next)
        guard normalized != profiles else { return }
        isApplyingCloud = true
        defer { isApplyingCloud = false }
        profiles = normalized
        persistIfNeeded()
    }

    /// Guarantees the Duet primary channel (`全部`) exists so every device converges on the same main thread.
    /// - When a primary profile already exists it is returned untouched.
    /// - Otherwise, binds `sessionID` (when provided) as the primary channel named `全部`.
    @discardableResult
    func ensurePrimaryChannel(binding sessionID: String? = nil) -> ChannelProfile? {
        if let existing = primaryProfile() {
            return existing
        }
        let cleanedID = sessionID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanedID.isEmpty else { return nil }
        setPrimary(sessionID: cleanedID, fallbackTitle: Self.primaryChannelName)
        return profiles[cleanedID]
    }

    /// Removes auto-generated placeholder profiles (non-primary, non-archived, default name/icon, no note, rules or tone)
    /// so the drawer only lists the primary channel plus genuinely customized project channels.
    /// Returns the number of removed profiles.
    @discardableResult
    func clearAllNonCustomIfNeeded() -> Int {
        let placeholderNames: Set<String> = ["", "未命名频道", "主频道", Self.primaryChannelName]
        let removable = profiles.values.filter { profile in
            !profile.isPrimary
                && !profile.isArchived
                && placeholderNames.contains(profile.trimmedName)
                && profile.icon == "sparkles"
                && profile.trimmedNote.isEmpty
                && profile.channelRules.isEmpty
                && profile.defaultTone == nil
        }
        let normalized = normalizePrimary(profiles)
        guard !removable.isEmpty || normalized != profiles else { return 0 }
        var next = normalized
        for profile in removable {
            next.removeValue(forKey: profile.id)
        }
        profiles = next
        didMutate()
        return removable.count
    }

    private func didMutate() {
        persistIfNeeded()
        guard !isApplyingCloud else { return }
        onDidMutate?()
    }

    /// Populates in-memory preview profiles & optional unread IDs only. Never touches `UserDefaults`.
    func seedPreview(_ items: [ChannelProfile], unreadIDs: Set<String> = []) {
        guard inMemory else { return }
        var seeded: [String: ChannelProfile] = [:]
        var hasPrimary = false
        for item in items {
            let cleanedID = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanedID.isEmpty else { continue }
            var copy = item
            if copy.isArchived {
                copy.isPrimary = false
            } else if copy.isPrimary {
                if hasPrimary {
                    copy.isPrimary = false
                } else {
                    hasPrimary = true
                }
            }
            seeded[cleanedID] = copy
        }
        profiles = seeded
        unreadChannelIDs = Set(
            unreadIDs
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    // MARK: - Persistence

    private func load() {
        guard let data = defaults.data(forKey: Self.storageKey) else { return }
        do {
            let decoded = try JSONDecoder().decode([String: ChannelProfile].self, from: data)
            profiles = normalizePrimary(decoded)
        } catch {
            profiles = [:]
        }
    }

    private func persistIfNeeded() {
        guard !inMemory else { return }
        do {
            let data = try JSONEncoder().encode(profiles)
            defaults.set(data, forKey: Self.storageKey)
        } catch {
            // Keep in-memory state intact if serialization unexpectedly fails.
        }
    }

    private func normalizePrimary(_ map: [String: ChannelProfile]) -> [String: ChannelProfile] {
        let activePrimaries = map.values
            .filter { $0.isPrimary && !$0.isArchived }
            .sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.id < $1.id
            }
        let hasArchivedPrimary = map.values.contains { $0.isPrimary && $0.isArchived }
        guard activePrimaries.count > 1 || hasArchivedPrimary else { return map }

        let winnerID = activePrimaries.first?.id
        var normalized = map
        for key in normalized.keys {
            guard var entry = normalized[key] else { continue }
            if entry.isArchived || key != winnerID {
                if entry.isPrimary {
                    entry.isPrimary = false
                    normalized[key] = entry
                }
            }
        }
        return normalized
    }
}

// MARK: - Reusable Channel Icon Badge

struct ChannelIconBadge: View {
    let icon: String
    let tint: ChannelTint
    var size: CGFloat = 28
    var cornerRadius: CGFloat? = nil
    var emphasized: Bool = false
    var isCircular: Bool = false
    var symbolWeight: Font.Weight? = nil
    var useBubbleWash: Bool = false

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let radius = isCircular ? (size * 0.5) : (cornerRadius ?? (size * 0.30))
        let fg = tint.foreground(for: scheme)
        let fill: Color = if useBubbleWash {
            tint.userBubbleBackground(for: scheme)
        } else if emphasized {
            fg.opacity(scheme == .dark ? 0.26 : 0.16)
        } else {
            tint.wash(for: scheme)
        }
        let border = useBubbleWash
            ? tint.userBubbleBorder(for: scheme)
            : tint.stroke(for: scheme, emphasized: emphasized)
        let resolvedWeight: Font.Weight = symbolWeight ?? (size >= 48 ? .regular : .medium)

        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(border, lineWidth: size >= 48 ? 0.85 : 0.65)
            Image(systemName: icon)
                .font(.system(size: size * 0.43, weight: resolvedWeight))
                .foregroundStyle(fg)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
