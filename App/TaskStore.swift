import Foundation
import Combine

// MARK: - Task Status & Filter

enum UltronTaskStatus: String, Codable, CaseIterable, Sendable {
    case active
    case awaitingReview
    case resolved
}

enum TaskFilterKind: String, CaseIterable, Identifiable, Sendable {
    case all
    case important
    case awaitingReview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .important: return "重要"
        case .awaitingReview: return "待审阅"
        }
    }
}

// MARK: - Task Model

struct UltronTask: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    var note: String?
    var status: UltronTaskStatus
    var channelID: String?
    var channelName: String?
    var sourceLinePreview: String?
    var dueLabel: String?
    let createdAt: Date
    var updatedAt: Date
    var resolvedAt: Date?
    var isStarred: Bool

    init(
        id: UUID = UUID(),
        title: String,
        note: String? = nil,
        status: UltronTaskStatus = .active,
        channelID: String? = nil,
        channelName: String? = nil,
        sourceLinePreview: String? = nil,
        dueLabel: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        resolvedAt: Date? = nil,
        isStarred: Bool = false
    ) {
        self.id = id
        self.title = title
        self.note = note
        self.status = status
        self.channelID = channelID
        self.channelName = channelName
        self.sourceLinePreview = sourceLinePreview
        self.dueLabel = dueLabel
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.resolvedAt = resolvedAt
        self.isStarred = isStarred
    }

    var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedNote: String? {
        guard let note else { return nil }
        let cleaned = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        let fields: [String?] = [title, note, channelName, sourceLinePreview, dueLabel]
        return fields.compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(q) }
    }
}

// MARK: - Local On-Device Task Store

@MainActor
final class TaskStore: ObservableObject {
    static let storageKey = "app.zhaoxi.ultron.tasks.v1"

    @Published private(set) var tasks: [UltronTask] = []

    let inMemory: Bool
    private let defaults: UserDefaults

    /// Fired after every user-driven task mutation (never for cloud applies).
    var onDidMutate: (() -> Void)?
    private var isApplyingCloud = false

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) {
        self.inMemory = inMemory
        self.defaults = defaults
        if !inMemory {
            load()
        }
    }

    // MARK: - Cloud Sync Hooks

    /// Snapshot of all tasks (including resolved) for cross-device sync.
    func exportTasks() -> [UltronTask] {
        tasks
    }

    /// Replaces local tasks with an authoritative cloud snapshot without triggering `onDidMutate`.
    func applyCloudTasks(_ incoming: [UltronTask]) {
        var seen = Set<UUID>()
        let cleaned: [UltronTask] = incoming.compactMap { item in
            guard seen.insert(item.id).inserted else { return nil }
            let title = Self.sanitize(item.title, limit: 160)
            guard !title.isEmpty else { return nil }
            var copy = item
            copy.title = title
            copy.note = Self.sanitizeOptional(item.note, limit: 400)
            copy.channelID = Self.sanitizeOptional(item.channelID, limit: 120)
            copy.channelName = Self.sanitizeOptional(item.channelName, limit: 80)
            copy.sourceLinePreview = Self.sanitizeOptional(item.sourceLinePreview, limit: 220)
            copy.dueLabel = Self.sanitizeOptional(item.dueLabel, limit: 40)
            return copy
        }
        guard cleaned != tasks else { return }
        isApplyingCloud = true
        defer { isApplyingCloud = false }
        tasks = cleaned
        persistIfNeeded()
    }

    private func didMutate() {
        persistIfNeeded()
        guard !isApplyingCloud else { return }
        onDidMutate?()
    }

    // MARK: - Derived Buckets

    var reviewTasks: [UltronTask] {
        tasks
            .filter { $0.status == .awaitingReview }
            .sorted { lhs, rhs in
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return lhs.createdAt > rhs.createdAt
            }
    }

    var importantTasks: [UltronTask] {
        tasks
            .filter { $0.status == .active }
            .sorted { lhs, rhs in
                if lhs.isStarred != rhs.isStarred {
                    return lhs.isStarred
                }
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return lhs.createdAt > rhs.createdAt
            }
    }

    var resolvedTasks: [UltronTask] {
        tasks
            .filter { $0.status == .resolved }
            .sorted { lhs, rhs in
                let lhsDate = lhs.resolvedAt ?? lhs.updatedAt
                let rhsDate = rhs.resolvedAt ?? rhs.updatedAt
                if lhsDate != rhsDate {
                    return lhsDate > rhsDate
                }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    /// O(n) count without sorting the derived buckets.
    var openCount: Int {
        tasks.reduce(into: 0) { count, task in
            if task.status != .resolved { count += 1 }
        }
    }

    /// Short-circuiting check (no filtering or sorting) so badge rendering stays cheap.
    var hasPendingBadge: Bool {
        tasks.contains { $0.status != .resolved }
    }

    // MARK: - Lightweight Chinese Due-Time Extraction (Pure Foundation)

    private static let dueRegex: NSRegularExpression? = {
        let day = #"(?:下周[一二三四五六日天]|本周[一二三四五六日天]|周[一二三四五六日天]|星期[一二三四五六日天]|大后天|后天|明早|明晚|明天|今早|今晚|今天)"#
        let period = #"(?:凌晨|早上|早晨|清晨|上午|中午|下午|傍晚|晚上|晚间)"#
        let clock = #"(?:\d{1,2}[:：]\d{2}|(?:\d{1,2}|[一二三四五六七八九十两]{1,3})点(?:半|整|\d{1,2}分?)?)"#
        let pattern = "(?:(?:\(day)\\s*\(period)?\\s*\(clock)?)|(?:\(period)\\s*\(clock)))(?:之前|以前|前)?"
        return try? NSRegularExpression(pattern: pattern, options: [])
    }()

    static func extractDueHint(from raw: String) -> (cleanTitle: String, dueLabel: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let regex = dueRegex else {
            return (trimmed, nil)
        }

        let nsText = trimmed as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        guard let match = regex.firstMatch(in: trimmed, options: [], range: fullRange),
              match.range.location != NSNotFound,
              match.range.length > 0 else {
            return (trimmed, nil)
        }

        let matchedRaw = nsText.substring(with: match.range)
        let normalizedDue = matchedRaw
            .replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedDue.isEmpty else {
            return (trimmed, nil)
        }

        // Preserve original wording when the time word acts as a modifier ("明天的会议").
        let afterLocation = match.range.location + match.range.length
        if afterLocation < nsText.length {
            let nextChar = nsText.substring(with: NSRange(location: afterLocation, length: 1))
            if nextChar == "的" {
                return (trimmed, normalizedDue)
            }
        }

        // Remove the matched span (and wrapping empty brackets if any) to form a crisp title.
        var removeRange = match.range
        if removeRange.location > 0 && afterLocation < nsText.length {
            let beforeChar = nsText.substring(with: NSRange(location: removeRange.location - 1, length: 1))
            let afterChar = nsText.substring(with: NSRange(location: afterLocation, length: 1))
            if (beforeChar == "（" && afterChar == "）") || (beforeChar == "(" && afterChar == ")") {
                removeRange = NSRange(location: removeRange.location - 1, length: removeRange.length + 2)
            }
        }

        let prefix = nsText.substring(to: removeRange.location)
        let suffix = nsText.substring(from: removeRange.location + removeRange.length)
        let edgeTrimSet = CharacterSet(charactersIn: " \t\n，,、：:；;-—·")

        let cleanPrefix = prefix.trimmingCharacters(in: edgeTrimSet)
        let cleanSuffix = suffix.trimmingCharacters(in: edgeTrimSet)

        let combined: String
        if cleanPrefix.isEmpty {
            combined = cleanSuffix
        } else if cleanSuffix.isEmpty {
            combined = cleanPrefix
        } else {
            let needsSpace = cleanPrefix.last?.isASCII == true && cleanSuffix.first?.isASCII == true
            combined = cleanPrefix + (needsSpace ? " " : "") + cleanSuffix
        }

        let finalTitle = combined.trimmingCharacters(in: .whitespacesAndNewlines)
        // Fall back to the full readable text if stripping left something too short to understand.
        if finalTitle.count < 2 {
            return (trimmed, normalizedDue)
        }
        return (finalTitle, normalizedDue)
    }

    // MARK: - Mutations

    @discardableResult
    func addTask(
        title: String,
        note: String? = nil,
        status: UltronTaskStatus = .active,
        channelID: String? = nil,
        channelName: String? = nil,
        sourceLinePreview: String? = nil,
        dueLabel: String? = nil,
        isStarred: Bool = false
    ) -> UltronTask? {
        let sanitizedInput = Self.sanitize(title, limit: 160)
        guard !sanitizedInput.isEmpty else { return nil }

        let resolvedTitle: String
        let resolvedDue: String?
        if let explicitDue = Self.sanitizeOptional(dueLabel, limit: 40) {
            resolvedTitle = sanitizedInput
            resolvedDue = explicitDue
        } else if status == .active {
            let extracted = Self.extractDueHint(from: sanitizedInput)
            resolvedTitle = Self.sanitize(extracted.cleanTitle, limit: 160)
            resolvedDue = Self.sanitizeOptional(extracted.dueLabel, limit: 40)
        } else {
            resolvedTitle = sanitizedInput
            resolvedDue = nil
        }

        guard !resolvedTitle.isEmpty else { return nil }

        let cleanNote = Self.sanitizeOptional(note, limit: 400)
        let cleanChannelID = Self.sanitizeOptional(channelID, limit: 120)
        let cleanChannelName = Self.sanitizeOptional(channelName, limit: 80)
        let cleanPreview = Self.sanitizeOptional(sourceLinePreview, limit: 220)
        let now = Date()

        // Deduplicate near-identical pending awaitingReview items so repeated gateway notices never spam.
        if status == .awaitingReview {
            let targetKey = Self.normalizeComparisonKey(resolvedTitle)
            let targetNoteKey = cleanNote.map(Self.normalizeComparisonKey) ?? ""
            if let existingIndex = tasks.firstIndex(where: { existing in
                guard existing.status == .awaitingReview else { return false }
                guard existing.channelID == cleanChannelID else { return false }
                guard Self.normalizeComparisonKey(existing.title) == targetKey else { return false }
                let existingNoteKey = existing.trimmedNote.map(Self.normalizeComparisonKey) ?? ""
                let sameNote = existingNoteKey == targetNoteKey
                let withinRecentWindow = abs(now.timeIntervalSince(existing.updatedAt)) <= 600
                return sameNote || withinRecentWindow
            }) {
                var next = tasks
                var existing = next[existingIndex]
                existing.updatedAt = now
                if existing.note == nil, let cleanNote {
                    existing.note = cleanNote
                }
                if existing.sourceLinePreview == nil, let cleanPreview {
                    existing.sourceLinePreview = cleanPreview
                }
                if existing.channelName == nil, let cleanChannelName {
                    existing.channelName = cleanChannelName
                }
                next[existingIndex] = existing
                tasks = next
                didMutate()
                return existing
            }
        }

        let task = UltronTask(
            id: UUID(),
            title: resolvedTitle,
            note: cleanNote,
            status: status,
            channelID: cleanChannelID,
            channelName: cleanChannelName,
            sourceLinePreview: cleanPreview,
            dueLabel: resolvedDue,
            createdAt: now,
            updatedAt: now,
            resolvedAt: status == .resolved ? now : nil,
            isStarred: isStarred
        )
        var next = tasks
        next.insert(task, at: 0)
        tasks = next
        didMutate()
        return task
    }

    @discardableResult
    func markResolved(_ id: UUID) -> UltronTaskStatus? {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
        let oldStatus = tasks[index].status
        let now = Date()
        var next = tasks
        next[index].status = .resolved
        next[index].resolvedAt = now
        next[index].updatedAt = now
        tasks = next
        didMutate()
        return oldStatus
    }

    func restoreStatus(_ id: UUID, to status: UltronTaskStatus) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let now = Date()
        var next = tasks
        next[index].status = status
        next[index].updatedAt = now
        if status == .resolved {
            next[index].resolvedAt = next[index].resolvedAt ?? now
        } else {
            next[index].resolvedAt = nil
        }
        tasks = next
        didMutate()
    }

    func toggleStar(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        var next = tasks
        next[index].isStarred.toggle()
        next[index].updatedAt = Date()
        tasks = next
        didMutate()
    }

    @discardableResult
    func updateTask(
        id: UUID,
        title: String,
        note: String?,
        dueLabel: String?
    ) -> UltronTask? {
        updateTask(
            id: id,
            title: title,
            note: note,
            dueLabel: dueLabel,
            channelID: nil,
            channelName: nil,
            updatingChannel: false
        )
    }

    @discardableResult
    func updateTask(
        id: UUID,
        title: String,
        note: String?,
        dueLabel: String?,
        channelID: String?,
        channelName: String?
    ) -> UltronTask? {
        updateTask(
            id: id,
            title: title,
            note: note,
            dueLabel: dueLabel,
            channelID: channelID,
            channelName: channelName,
            updatingChannel: true
        )
    }

    private func updateTask(
        id: UUID,
        title: String,
        note: String?,
        dueLabel: String?,
        channelID: String?,
        channelName: String?,
        updatingChannel: Bool
    ) -> UltronTask? {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
        let cleanTitle = Self.sanitize(title, limit: 160)
        guard !cleanTitle.isEmpty else { return nil }

        let cleanNote = Self.sanitizeOptional(note, limit: 400)
        let cleanDue = Self.sanitizeOptional(dueLabel, limit: 40)
        let existing = tasks[index]
        let nextChannelID = updatingChannel
            ? Self.sanitizeOptional(channelID, limit: 120)
            : existing.channelID
        let nextChannelName = updatingChannel
            ? Self.sanitizeOptional(channelName, limit: 80)
            : existing.channelName

        if existing.title == cleanTitle,
           existing.note == cleanNote,
           existing.dueLabel == cleanDue,
           existing.channelID == nextChannelID,
           existing.channelName == nextChannelName {
            return existing
        }

        var next = tasks
        next[index].title = cleanTitle
        next[index].note = cleanNote
        next[index].dueLabel = cleanDue
        next[index].channelID = nextChannelID
        next[index].channelName = nextChannelName
        next[index].updatedAt = Date()
        tasks = next
        didMutate()
        return next[index]
    }

    func remove(_ id: UUID) {
        guard tasks.contains(where: { $0.id == id }) else { return }
        tasks = tasks.filter { $0.id != id }
        didMutate()
    }

    // MARK: - Query & Filtering

    func filtered(
        channelID: String?,
        query: String,
        filter: TaskFilterKind
    ) -> (review: [UltronTask], important: [UltronTask], resolved: [UltronTask]) {
        let cleanChannel = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeChannelFilter = (cleanChannel?.isEmpty == false) ? cleanChannel : nil

        func keep(_ task: UltronTask) -> Bool {
            if let activeChannelFilter, task.channelID != activeChannelFilter {
                return false
            }
            return task.matches(query)
        }

        switch filter {
        case .all:
            return (
                review: reviewTasks.filter(keep),
                important: importantTasks.filter(keep),
                resolved: resolvedTasks.filter(keep)
            )
        case .important:
            return (
                review: [],
                important: importantTasks.filter(keep),
                resolved: []
            )
        case .awaitingReview:
            return (
                review: reviewTasks.filter(keep),
                important: [],
                resolved: []
            )
        }
    }

    #if DEBUG
    /// Populates in-memory preview tasks only. Never writes to `UserDefaults`.
    func seedPreview(_ items: [UltronTask]) {
        guard inMemory else { return }
        tasks = items.compactMap { item in
            let cleanedTitle = Self.sanitize(item.title, limit: 160)
            guard !cleanedTitle.isEmpty else { return nil }
            var copy = item
            copy.title = cleanedTitle
            copy.note = Self.sanitizeOptional(item.note, limit: 400)
            copy.dueLabel = Self.sanitizeOptional(item.dueLabel, limit: 40)
            return copy
        }
    }
    #endif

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
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported task date")
        }
        if let decoded = try? decoder.decode([UltronTask].self, from: data) {
            tasks = decoded.filter { !$0.trimmedTitle.isEmpty }
        }
    }

    private func persistIfNeeded() {
        guard !inMemory else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, enc in
            var container = enc.singleValueContainer()
            try container.encode(DateCodec.shared.string(from: date))
        }
        if let encoded = try? encoder.encode(tasks) {
            defaults.set(encoded, forKey: Self.storageKey)
        }
    }

    // MARK: - Sanitization Helpers

    private static func sanitize(_ raw: String, limit: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.count <= limit {
            return trimmed
        }
        return String(trimmed.prefix(limit))
    }

    private static func sanitizeOptional(_ raw: String?, limit: Int) -> String? {
        guard let raw else { return nil }
        let cleaned = sanitize(raw, limit: limit)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func normalizeComparisonKey(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()
    }
}
