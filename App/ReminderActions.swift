import Foundation
import Combine
import CryptoKit
#if !SESSION_TEST
import SwiftUI
#endif

// MARK: - Reminder Action Models

struct ReminderActionItem: Equatable, Sendable {
    let id: String
    let title: String
    let dueDate: Date?

    init(id: String, title: String, dueDate: Date? = nil) {
        self.id = id
        self.title = title
        self.dueDate = dueDate
    }
}

struct AssistantAction: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case completeReminder(title: String)
        case deleteReminder(title: String)
        case createReminder(title: String, dueDate: Date?, hasDueTime: Bool)
        case createChannel(title: String)
    }

    let id: String
    let rawBlock: String
    let kind: Kind

    var title: String {
        switch kind {
        case .completeReminder(let title), .deleteReminder(let title), .createChannel(let title):
            return title
        case .createReminder(let title, _, _):
            return title
        }
    }
}

enum AssistantActionStatus: String, Codable, Equatable, Sendable {
    case completed
    case created
    case deleted
    case ignored
    case notFound
    case noPermission
    case failed

    var label: String {
        switch self {
        case .completed: return "已完成"
        case .created: return "已新建"
        case .deleted: return "已删除"
        case .ignored: return "已忽略"
        case .notFound: return "没找到这条提醒"
        case .noPermission: return "没有提醒事项权限"
        case .failed: return "操作失败"
        }
    }

    /// Only terminal user decisions are persisted across launches so transient permission errors can be retried later.
    var shouldPersist: Bool {
        switch self {
        case .completed, .created, .deleted, .ignored:
            return true
        case .notFound, .noPermission, .failed:
            return false
        }
    }
}

// MARK: - Parser, Matcher & Prompt Instruction Generator

enum AssistantActions {
    static let instructionHeader = "[本机操作说明]"
    static let maxActionsPerReply = 5
    static let maxRemindersInPrompt = 20
    /// 消息里提到「频道」时附上；不能含空行，否则折叠不掉。
    static let channelInstruction = """
    用户要新开或创建频道时，你可以办到：知道主题后，在回复末尾输出下面的代码块，App 会让用户点一下确认再打开。主题还不清楚就先问一句。
    ```ultron-action
    {"type":"create_channel","title":"频道名"}
    ```
    """

    /// Extracts `ultron-action` fenced code blocks from an assistant reply and returns the cleaned display text + parsed actions.
    /// Unclosed `ultron-action` blocks during streaming are hidden completely; malformed JSON or unknown action types are ignored.
    static func extract(_ text: String) -> (display: String, actions: [AssistantAction]) {
        guard text.contains("```") else {
            return (text, [])
        }

        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var keptLines: [String] = []
        keptLines.reserveCapacity(lines.count)
        var actions: [AssistantAction] = []
        var didStripActionBlock = false

        var i = 0
        var inOtherFenceTicks: Int? = nil

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if let otherTicks = inOtherFenceTicks {
                keptLines.append(line)
                if isClosingBacktickFence(trimmed, minTicks: otherTicks) {
                    inOtherFenceTicks = nil
                }
                i += 1
                continue
            }

            if let open = parseOpeningBacktickFence(trimmed) {
                let lang = open.info.lowercased()
                if lang == "ultron-action" {
                    didStripActionBlock = true
                    var bodyLines: [String] = []
                    var j = i + 1
                    var closed = false
                    while j < lines.count {
                        let candidateTrimmed = lines[j].trimmingCharacters(in: .whitespaces)
                        if isClosingBacktickFence(candidateTrimmed, minTicks: open.ticks) {
                            closed = true
                            break
                        }
                        bodyLines.append(lines[j])
                        j += 1
                    }
                    if closed {
                        let rawBody = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                        if actions.count < maxActionsPerReply,
                           let parsed = parseAction(from: rawBody, index: actions.count) {
                            actions.append(parsed)
                        }
                        i = j + 1
                    } else {
                        // Unclosed ultron-action block during streaming: hide the entire remaining segment.
                        i = lines.count
                    }
                    continue
                } else if i == lines.count - 1 && isPartialActionFenceInfo(lang) {
                    didStripActionBlock = true
                    i = lines.count
                    continue
                } else {
                    inOtherFenceTicks = open.ticks
                    keptLines.append(line)
                    i += 1
                    continue
                }
            }

            keptLines.append(line)
            i += 1
        }

        guard didStripActionBlock else {
            return (text, [])
        }

        return (cleanupStrippedDisplay(keptLines), actions)
    }

    /// Matches a reminder title against current incomplete reminders:
    /// 1) Exact title match (raw trimmed, then case/whitespace-insensitive);
    /// 2) Unique contains match (case/whitespace-insensitive);
    /// 3) Returns `nil` when zero or multiple candidates match.
    static func matchReminder(
        title: String,
        in reminders: [ReminderActionItem]
    ) -> ReminderActionItem? {
        let trimmedQuery = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = normalizeForMatch(trimmedQuery)
        guard !normalizedQuery.isEmpty, !reminders.isEmpty else {
            return nil
        }

        let exactRaw = reminders.filter {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedQuery
        }
        if exactRaw.count == 1 {
            return exactRaw[0]
        }
        if exactRaw.count > 1 {
            return nil
        }

        let exactNormalized = reminders.filter {
            normalizeForMatch($0.title) == normalizedQuery
        }
        if exactNormalized.count == 1 {
            return exactNormalized[0]
        }
        if exactNormalized.count > 1 {
            return nil
        }

        let titleContainsQuery = reminders.filter {
            normalizeForMatch($0.title).contains(normalizedQuery)
        }
        if titleContainsQuery.count == 1 {
            return titleContainsQuery[0]
        }
        if titleContainsQuery.count > 1 {
            return nil
        }

        // The prompt clips long titles with an ellipsis. Resolve that clipped
        // form only when it identifies a single reminder by prefix.
        if normalizedQuery.hasSuffix("…") {
            let prefix = String(normalizedQuery.dropLast())
            guard !prefix.isEmpty else { return nil }
            let prefixMatches = reminders.filter {
                normalizeForMatch($0.title).hasPrefix(prefix)
            }
            if prefixMatches.count == 1 {
                return prefixMatches[0]
            }
        }

        return nil
    }

    static func shouldAppendReminderInstructions(
        remindersAuthorized: Bool,
        attachedLocalSchedule: Bool,
        userText: String
    ) -> Bool {
        guard remindersAuthorized else { return false }
        guard !userText.contains(instructionHeader) else { return false }
        if attachedLocalSchedule {
            return true
        }
        return userText.contains("提醒")
            || userText.contains("待办")
            || userText.contains("勾")
    }

    /// Generates the hidden `[本机操作说明]` section appended to user messages sent to Hermes.
    /// Contains no internal blank lines so `StructuredUserMessage` always folds the entire block cleanly.
    static func buildReminderInstruction(
        reminders: [ReminderActionItem],
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> String {
        let nowISO = RoutineDateCodec.formatLocalISO8601(now, timeZone: timeZone)
        var lines: [String] = [
            instructionHeader,
            "用户手机上的系统提醒事项可以由你请求操作；需要勾掉、删除或新建时，在回复末尾输出如下代码块（每个代码块一个 JSON，一次回复可有多个代码块，新建时 due 可省略，使用带时区的 ISO 8601 格式；当前手机时间：\(nowISO)）：",
            "```ultron-action",
            #"{"type":"complete_reminder","title":"提醒的标题"}"#,
            "```",
            "```ultron-action",
            #"{"type":"delete_reminder","title":"提醒的标题"}"#,
            "```",
            "```ultron-action",
            #"{"type":"create_reminder","title":"标题","due":"2026-12-15T09:00:00+08:00"}"#,
            "```",
            "App 会先让用户确认再执行，所以不要声称已经完成、删除或新建。用户说删除就用 delete_reminder，说做完了用 complete_reminder。勾掉或删除提醒时，title 请尽量与下方清单中的标题一致。"
        ]

        if reminders.isEmpty {
            lines.append("当前未完成提醒事项：暂无")
        } else {
            lines.append("当前未完成提醒事项：")
            for item in reminders.prefix(maxRemindersInPrompt) {
                let title = cleanInline(item.title)
                guard !title.isEmpty else { continue }
                if let dueDate = item.dueDate {
                    let dueISO = RoutineDateCodec.formatLocalISO8601(dueDate, timeZone: timeZone)
                    lines.append("- \(title)（到期：\(dueISO)）")
                } else {
                    lines.append("- \(title)")
                }
            }
            if reminders.count > maxRemindersInPrompt {
                lines.append("- … 其余 \(reminders.count - maxRemindersInPrompt) 条已省略")
            }
        }

        return lines.joined(separator: "\n")
    }

    /// Stable persistence key derived from `sessionID` + normalized `ultron-action` block body.
    static func storageKey(sessionID: String?, rawBlock: String) -> String {
        let sid = (sessionID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedBlock = rawBlock
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = "\(sid)\u{0}\(normalizedBlock)"
        return shortHash(payload)
    }

    static func formatDueLabel(
        _ date: Date,
        hasTime: Bool = true,
        relativeTo now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let timePart: String? = hasTime ? formatLocalDate(date, format: "HH:mm", timeZone: calendar.timeZone) : nil

        if calendar.isDate(date, inSameDayAs: now) {
            return timePart.map { "今天 \($0)" } ?? "今天"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return timePart.map { "明天 \($0)" } ?? "明天"
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            let md = formatLocalDate(date, format: "M月d日", timeZone: calendar.timeZone)
            return timePart.map { "\(md) \($0)" } ?? md
        }
        let ymd = formatLocalDate(date, format: "yyyy年M月d日", timeZone: calendar.timeZone)
        return timePart.map { "\(ymd) \($0)" } ?? ymd
    }

    // MARK: - Private Parsing Helpers

    private static func parseOpeningBacktickFence(_ trimmed: String) -> (ticks: Int, info: String)? {
        guard trimmed.hasPrefix("```") else { return nil }
        var ticks = 0
        for ch in trimmed {
            if ch == "`" {
                ticks += 1
            } else {
                break
            }
        }
        guard ticks >= 3 else { return nil }
        let rest = String(trimmed.dropFirst(ticks))
        guard !rest.contains("`") else { return nil }
        return (ticks, rest.trimmingCharacters(in: .whitespaces))
    }

    private static func isClosingBacktickFence(_ trimmed: String, minTicks: Int) -> Bool {
        guard trimmed.count >= minTicks else { return false }
        return trimmed.allSatisfy { $0 == "`" }
    }

    private static func isPartialActionFenceInfo(_ lowercasedInfo: String) -> Bool {
        lowercasedInfo.count >= 6 && "ultron-action".hasPrefix(lowercasedInfo)
    }

    private static func cleanupStrippedDisplay(_ keptLines: [String]) -> String {
        var result = keptLines.joined(separator: "\n")
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseAction(from rawBody: String, index: Int) -> AssistantAction? {
        guard !rawBody.isEmpty,
              let data = rawBody.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rawType = (json["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              let rawTitle = (json["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawTitle.isEmpty else {
            return nil
        }

        let id = "\(index)-\(shortHash(rawBody))"
        switch rawType {
        case "create_channel":
            let name = String(rawTitle.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return AssistantAction(id: id, rawBlock: rawBody, kind: .createChannel(title: name))
        case "complete_reminder":
            return AssistantAction(
                id: id,
                rawBlock: rawBody,
                kind: .completeReminder(title: rawTitle)
            )
        case "delete_reminder":
            return AssistantAction(
                id: id,
                rawBlock: rawBody,
                kind: .deleteReminder(title: rawTitle)
            )
        case "create_reminder":
            if let dueString = (json["due"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !dueString.isEmpty {
                let parsedDue = parseDueDate(dueString)
                return AssistantAction(
                    id: id,
                    rawBlock: rawBody,
                    kind: .createReminder(
                        title: rawTitle,
                        dueDate: parsedDue?.date,
                        hasDueTime: parsedDue?.hasTime ?? false
                    )
                )
            }
            return AssistantAction(
                id: id,
                rawBlock: rawBody,
                kind: .createReminder(title: rawTitle, dueDate: nil, hasDueTime: false)
            )
        default:
            return nil
        }
    }

    static func parseDueDate(_ raw: String, timeZone: TimeZone = .current) -> (date: Date, hasTime: Bool)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let iso = RoutineDateCodec.parseISO8601(trimmed) {
            return (iso, true)
        }

        let timedFormats = [
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm"
        ]
        for format in timedFormats {
            let formatter = makePOSIXFormatter(format: format, timeZone: timeZone)
            if let date = formatter.date(from: trimmed) {
                return (date, true)
            }
        }

        let dateOnlyFormatter = makePOSIXFormatter(format: "yyyy-MM-dd", timeZone: timeZone)
        if let date = dateOnlyFormatter.date(from: trimmed) {
            return (date, false)
        }
        return nil
    }

    private static func makePOSIXFormatter(format: String, timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    private static func formatLocalDate(_ date: Date, format: String, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    private static func normalizeForMatch(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
    }

    private static func cleanInline(_ raw: String) -> String {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if collapsed.count <= 80 {
            return collapsed
        }
        return String(collapsed.prefix(79)) + "…"
    }

    private static func shortHash(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Handled Action State Persistence (UserDefaults, Max 200 Entries)

@MainActor
final class AssistantActionStateStore: ObservableObject {
    static let defaultStorageKey = "app.zhaoxi.ultron.reminderActionStates.v1"
    static let maxPersistedCount = 200

    private struct Entry: Codable, Equatable {
        let key: String
        let status: AssistantActionStatus
    }

    @Published private(set) var statuses: [String: AssistantActionStatus] = [:]

    private let inMemory: Bool
    private let defaults: UserDefaults
    private let storageKey: String
    private var persistedEntries: [Entry] = []

    init(
        inMemory: Bool = false,
        defaults: UserDefaults = .standard,
        storageKey: String = AssistantActionStateStore.defaultStorageKey
    ) {
        self.inMemory = inMemory
        self.defaults = defaults
        self.storageKey = storageKey
        if !inMemory {
            loadFromDefaults()
        }
    }

    func status(forKey key: String) -> AssistantActionStatus? {
        statuses[key]
    }

    func setStatus(_ status: AssistantActionStatus, forKey key: String) {
        statuses[key] = status
        guard !inMemory && status.shouldPersist else { return }
        persistedEntries.removeAll { $0.key == key }
        persistedEntries.append(Entry(key: key, status: status))
        if persistedEntries.count > Self.maxPersistedCount {
            persistedEntries.removeFirst(persistedEntries.count - Self.maxPersistedCount)
        }
        saveToDefaults()
    }

    var persistedCount: Int {
        persistedEntries.count
    }

    private func loadFromDefaults() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else {
            return
        }
        let trimmed = decoded.count > Self.maxPersistedCount
            ? Array(decoded.suffix(Self.maxPersistedCount))
            : decoded
        persistedEntries = trimmed
        var map: [String: AssistantActionStatus] = [:]
        map.reserveCapacity(trimmed.count)
        for entry in trimmed {
            map[entry.key] = entry.status
        }
        statuses = map
    }

    private func saveToDefaults() {
        guard let data = try? JSONEncoder().encode(persistedEntries) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

// MARK: - App UI & LocalContextBridge Convenience

#if !SESSION_TEST

extension ReminderActionItem {
    init(_ digest: ReminderDigest) {
        self.init(id: digest.id, title: digest.title, dueDate: digest.dueDate)
    }
}

extension AssistantActions {
    static func buildReminderInstruction(
        reminders: [ReminderDigest],
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> String {
        buildReminderInstruction(
            reminders: reminders.map(ReminderActionItem.init),
            now: now,
            timeZone: timeZone
        )
    }
}

struct ReminderActionCardView: View {
    let action: AssistantAction
    /// The reminder that confirming would actually complete, when it can be resolved.
    var matchedTitle: String? = nil
    let status: AssistantActionStatus?
    let isExecuting: Bool
    let palette: UltronPalette
    let onConfirm: () -> Void
    let onIgnore: () -> Void

    private var actionAccent: Color {
        if let status {
            switch status {
            case .completed, .created, .deleted:
                return .jade
            case .ignored:
                return palette.tertiaryInk
            case .notFound, .noPermission, .failed:
                return .amberWarm
            }
        }
        switch action.kind {
        case .completeReminder:
            return .jade
        case .createReminder, .deleteReminder, .createChannel:
            return .vermilion
        }
    }

    private var leadingIconName: String {
        if let status {
            switch status {
            case .completed:
                return "checkmark.circle.fill"
            case .created:
                return "bell.badge.fill"
            case .deleted:
                return "trash.fill"
            case .ignored:
                return "minus.circle"
            case .notFound, .noPermission, .failed:
                return "exclamationmark.circle.fill"
            }
        }
        switch action.kind {
        case .completeReminder:
            return "checkmark.circle"
        case .createReminder:
            return "bell.badge"
        case .deleteReminder:
            return "trash"
        case .createChannel:
            return "number"
        }
    }

    private var headlineText: String {
        switch action.kind {
        case .createChannel(let title):
            return "新建频道：#\(title)"
        case .completeReminder(let title):
            return "勾掉提醒：\(status == nil ? matchedTitle ?? title : title)"
        case .deleteReminder(let title):
            return "删除提醒：\(status == nil ? matchedTitle ?? title : title)"
        case .createReminder(let title, let dueDate, let hasDueTime):
            if let dueDate {
                let dueLabel = AssistantActions.formatDueLabel(dueDate, hasTime: hasDueTime)
                return "新建提醒：\(title) · \(dueLabel)"
            }
            return "新建提醒：\(title)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: leadingIconName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(actionAccent)
                    .frame(width: 28, height: 28)
                    .background(
                        actionAccent.opacity(palette.isDark ? 0.20 : 0.12),
                        in: Circle()
                    )
                    .accessibilityHidden(true)

                Text(verbatim: headlineText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(status == .ignored ? palette.secondaryInk : palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let status, status.shouldPersist {
                statusRow(status)
            } else {
                if let status {
                    statusRow(status)
                }
                actionButtonsRow
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            palette.surface,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .shadow(color: palette.shadow, radius: 10, x: 0, y: 4)
    }

    private var isDeletion: Bool {
        if case .deleteReminder = action.kind { return true }
        return false
    }

    private var actionButtonsRow: some View {
        HStack(spacing: 8) {
            Button {
                onIgnore()
            } label: {
                Text("不用")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8.5)
                    .background(palette.surfaceSoft, in: Capsule())
                    .overlay {
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.7)
                            .allowsHitTesting(false)
                    }
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .disabled(isExecuting)
            .opacity(isExecuting ? 0.55 : 1)

            Button {
                onConfirm()
            } label: {
                HStack(spacing: 5) {
                    if isExecuting {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(isDeletion ? "删除" : "确认")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(palette.isDark ? palette.paper : Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8.5)
                .background(palette.ink, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .disabled(isExecuting)
            .opacity(isExecuting ? 0.65 : 1)
        }
    }

    private func statusRow(_ status: AssistantActionStatus) -> some View {
        let fg: Color
        let bg: Color
        switch status {
        case .completed, .created, .deleted:
            fg = .jade
            bg = palette.jadeWash
        case .ignored:
            fg = palette.secondaryInk
            bg = palette.surfaceSoft
        case .notFound, .noPermission, .failed:
            fg = .amberWarm
            bg = palette.amberWash
        }

        return HStack(spacing: 6) {
            Text(verbatim: status.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(fg)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(bg, in: Capsule())

            Spacer(minLength: 0)
        }
    }
}

#endif
