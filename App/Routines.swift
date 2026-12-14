import Foundation
#if !SESSION_TEST
import Combine
import UserNotifications
#endif

// MARK: - Routine Errors & Repeat Kind

enum RoutineError: LocalizedError, Equatable, Sendable {
    case server(String)
    case invalidResponse
    case timezoneMismatch
    case busy

    var errorDescription: String? {
        switch self {
        case .server(let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "定时任务操作失败" : trimmed
        case .invalidResponse:
            return "定时任务返回数据格式异常"
        case .timezoneMismatch:
            return "服务器时区和手机不一致，暂时不能建每天任务"
        case .busy:
            return "当前正在回复，稍后再试"
        }
    }
}

enum RoutineRepeatKind: String, CaseIterable, Identifiable, Equatable, Sendable {
    case once
    case daily

    var id: String { rawValue }

    var title: String {
        switch self {
        case .once: return "一次"
        case .daily: return "每天"
        }
    }
}

// MARK: - Date & Schedule Codec (ISO8601 With/Without Fractional Seconds + Local Cron)

enum RoutineDateCodec {
    /// Parses ISO8601 timestamps with or without fractional seconds (including Python 6-digit microseconds).
    static func parseISO8601(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: trimmed) {
            return date
        }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: trimmed) {
            return date
        }

        // Fallback for timestamps with >3 fractional digits (e.g. "2026-12-15T09:00:00.123456+08:00").
        if let dotIndex = trimmed.firstIndex(of: ".") {
            let afterDot = trimmed.index(after: dotIndex)
            var tzStart = afterDot
            while tzStart < trimmed.endIndex, trimmed[tzStart].isNumber {
                tzStart = trimmed.index(after: tzStart)
            }
            if tzStart > afterDot {
                let stripped = String(trimmed[..<dotIndex]) + String(trimmed[tzStart...])
                return plain.date(from: stripped)
            }
        }
        return nil
    }

    /// Formats a date as ISO8601 with explicit local timezone offset (e.g. `2026-12-15T09:00:00+08:00`).
    static func formatLocalISO8601(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return formatter.string(from: date)
    }

    /// Normalizes a one-shot DatePicker selection by zeroing seconds when the result remains in the future.
    static func normalizeOneShotDate(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        if let zeroed = calendar.date(from: comps), zeroed > now {
            return zeroed
        }
        return date
    }

    /// Formats a local-time daily cron expression (`分 时 * * *`).
    static func dailyCronExpression(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minute = comps.minute ?? 0
        let hour = comps.hour ?? 9
        return "\(minute) \(hour) * * *"
    }

    /// Computes the next local occurrence of `targetTime`'s hour and minute strictly after `reference`.
    static func nextLocalDailyRun(
        matching targetTime: Date,
        after reference: Date,
        calendar: Calendar = .current
    ) -> Date? {
        let hm = calendar.dateComponents([.hour, .minute], from: targetTime)
        guard let hour = hm.hour, let minute = hm.minute else { return nil }
        let match = DateComponents(hour: hour, minute: minute, second: 0)
        return calendar.nextDate(after: reference, matching: match, matchingPolicy: .nextTime)
    }

    /// Verifies that the server-computed `next_run_at` for a daily cron matches the phone's next local occurrence within tolerance.
    static func matchesLocalNextDailyRun(
        serverNextRunAt: Date?,
        targetTime: Date,
        referenceDates: [Date],
        tolerance: TimeInterval = 120,
        calendar: Calendar = .current
    ) -> Bool {
        guard let serverNextRunAt else { return false }
        for ref in referenceDates {
            if let expected = nextLocalDailyRun(matching: targetTime, after: ref, calendar: calendar),
               abs(serverNextRunAt.timeIntervalSince(expected)) <= tolerance {
                return true
            }
        }
        return false
    }

    static func parseUnixSeconds(_ value: Any?) -> Date? {
        if let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
            let ts = num.doubleValue
            guard ts.isFinite, ts > 0 else { return nil }
            return Date(timeIntervalSince1970: ts)
        }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if let ts = Double(trimmed), ts.isFinite, ts > 0 {
                return Date(timeIntervalSince1970: ts)
            }
            return parseISO8601(trimmed)
        }
        return nil
    }

    static func formatNextRunSubtitle(
        _ date: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let timeText = formatLocalTime(date, timeZone: calendar.timeZone)
        if calendar.isDateInToday(date) {
            return "下次 · 今天 \(timeText)"
        }
        if calendar.isDateInTomorrow(date) {
            return "下次 · 明天 \(timeText)"
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            let md = formatLocalDate(date, format: "M月d日", timeZone: calendar.timeZone)
            return "下次 · \(md) \(timeText)"
        }
        let ymd = formatLocalDate(date, format: "yyyy年M月d日", timeZone: calendar.timeZone)
        return "下次 · \(ymd) \(timeText)"
    }

    private static func formatLocalTime(_ date: Date, timeZone: TimeZone) -> String {
        formatLocalDate(date, format: "HH:mm", timeZone: timeZone)
    }

    private static func formatLocalDate(_ date: Date, format: String, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}

// MARK: - Routine Models & JSON Parsing

struct RoutineJob: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let promptPreview: String
    let schedule: String
    let repeatLabel: String?
    let deliver: String?
    let nextRunAt: Date?
    let lastRunAt: Date?
    let lastStatus: String?
    let enabled: Bool
    let state: String?
    let pausedAt: Date?

    var isPaused: Bool {
        !enabled || state?.lowercased() == "paused" || pausedAt != nil
    }

    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let preview = promptPreview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !preview.isEmpty { return String(preview.prefix(20)) }
        return id
    }

    var repeatBadge: String? {
        if let repeatLabel, !repeatLabel.isEmpty {
            return repeatLabel
        }
        let parts = schedule.split(whereSeparator: { $0.isWhitespace })
        if parts.count == 5, parts[2] == "*", parts[3] == "*", parts[4] == "*" {
            return "每天"
        }
        return nil
    }

    func subtitleLabel(now: Date = Date(), calendar: Calendar = .current) -> String {
        if isPaused {
            return "已暂停"
        }
        if let nextRunAt {
            if nextRunAt <= now { return "正在运行" }
            return RoutineDateCodec.formatNextRunSubtitle(nextRunAt, now: now, calendar: calendar)
        }
        let trimmedSchedule = schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSchedule.isEmpty {
            return "计划 · \(trimmedSchedule)"
        }
        return "等待下次调度"
    }

    static func derivedName(from prompt: String) -> String {
        let collapsed = prompt
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return "定时任务" }
        return String(collapsed.prefix(20))
    }

    static func ensureSuccess(_ result: [String: Any]) throws {
        if let ok = boolValue(result["success"]) {
            if !ok {
                let message = nonEmptyString(result["error"]) ?? "定时任务操作失败"
                throw RoutineError.server(message)
            }
            return
        }
        if let err = nonEmptyString(result["error"]) {
            throw RoutineError.server(err)
        }
    }

    static func parseList(_ result: [String: Any]) throws -> [RoutineJob] {
        try ensureSuccess(result)
        guard let rows = result["jobs"] as? [[String: Any]] else {
            throw RoutineError.invalidResponse
        }
        return rows.compactMap(parse)
    }

    static func parse(_ row: [String: Any]) -> RoutineJob? {
        guard let id = nonEmptyString(row["job_id"]) ?? nonEmptyString(row["id"]) else {
            return nil
        }
        let name = nonEmptyString(row["name"]) ?? ""
        let promptPreview = (row["prompt_preview"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let schedule = (row["schedule"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let repeatLabel = parseRepeatLabel(row["repeat"])
        let deliver = nonEmptyString(row["deliver"])
        let nextRunAt = RoutineDateCodec.parseISO8601(row["next_run_at"] as? String)
        let lastRunAt = RoutineDateCodec.parseISO8601(row["last_run_at"] as? String)
        let lastStatus = nonEmptyString(row["last_status"])
        let state = nonEmptyString(row["state"])
        let pausedAt = RoutineDateCodec.parseISO8601(row["paused_at"] as? String)
        let enabled = boolValue(row["enabled"]) ?? (state?.lowercased() != "paused" && pausedAt == nil)

        return RoutineJob(
            id: id,
            name: name,
            promptPreview: promptPreview,
            schedule: schedule,
            repeatLabel: repeatLabel,
            deliver: deliver,
            nextRunAt: nextRunAt,
            lastRunAt: lastRunAt,
            lastStatus: lastStatus,
            enabled: enabled,
            state: state,
            pausedAt: pausedAt
        )
    }

    private static func parseRepeatLabel(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        if let text = nonEmptyString(value) {
            let lower = text.lowercased()
            if lower == "daily" || lower == "every day" { return "每天" }
            if lower == "once" || lower == "none" { return nil }
            return text
        }
        if let flag = boolValue(value) {
            return flag ? "重复" : nil
        }
        if let count = intValue(value) {
            if count <= 1 { return nil }
            return "共 \(count) 次"
        }
        if let dict = value as? [String: Any] {
            if let times = intValue(dict["times"]) {
                return times <= 1 ? nil : "共 \(times) 次"
            }
            if dict["times"] == nil || dict["times"] is NSNull {
                return "重复"
            }
        }
        return nil
    }

    static func boolValue(_ value: Any?) -> Bool? {
        if let num = value as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
            return num.boolValue
        }
        return value as? Bool
    }

    static func intValue(_ value: Any?) -> Int? {
        if let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
            return num.intValue
        }
        return value as? Int
    }

    static func nonEmptyString(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

struct RoutineAddResult: Equatable, Sendable {
    let jobID: String
    let nextRunAt: Date?
    let job: RoutineJob?

    static func parse(_ result: [String: Any]) throws -> RoutineAddResult {
        try RoutineJob.ensureSuccess(result)
        let job = (result["job"] as? [String: Any]).flatMap(RoutineJob.parse)
        guard let jobID = RoutineJob.nonEmptyString(result["job_id"]) ?? job?.id else {
            throw RoutineError.invalidResponse
        }
        let nextRunAt = RoutineDateCodec.parseISO8601(result["next_run_at"] as? String) ?? job?.nextRunAt
        return RoutineAddResult(jobID: jobID, nextRunAt: nextRunAt, job: job)
    }
}

struct RoutineInboxItem: Identifiable, Equatable, Sendable {
    let sessionID: String
    let jobID: String?
    let jobName: String
    let deliveredAt: Date?
    let preview: String
    var unread: Bool
    let running: Bool

    var id: String { sessionID }

    static func parse(_ row: [String: Any]) -> RoutineInboxItem? {
        guard let sessionID = RoutineJob.nonEmptyString(row["session_id"]) else {
            return nil
        }
        let jobID = RoutineJob.nonEmptyString(row["job_id"])
        let jobName = RoutineJob.nonEmptyString(row["job_name"]) ?? "定时任务"
        let deliveredAt = RoutineDateCodec.parseUnixSeconds(row["delivered_at"])
        let preview = (row["preview"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let unread = RoutineJob.boolValue(row["unread"]) ?? false
        let running = RoutineJob.boolValue(row["running"]) ?? false

        return RoutineInboxItem(
            sessionID: sessionID,
            jobID: jobID,
            jobName: jobName,
            deliveredAt: deliveredAt,
            preview: preview,
            unread: unread,
            running: running
        )
    }
}

struct RoutineInboxList: Equatable, Sendable {
    let items: [RoutineInboxItem]
    let unreadCount: Int

    static func parse(_ result: [String: Any]) throws -> RoutineInboxList {
        try RoutineJob.ensureSuccess(result)
        guard let rows = result["items"] as? [[String: Any]] else {
            throw RoutineError.invalidResponse
        }
        let items = rows.compactMap(RoutineInboxItem.parse)
        let unreadCount = RoutineJob.intValue(result["unread_count"]) ?? items.filter(\.unread).count
        return RoutineInboxList(items: items, unreadCount: max(0, unreadCount))
    }
}

// MARK: - Local Notification Delegate, Scheduler & RoutineStore

#if !SESSION_TEST

/// Presents local notification banners even while Ultron is in the foreground.
final class RoutineNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = RoutineNotificationDelegate()

    static var supportsUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    static func install() {
        guard supportsUserNotifications else { return }
        let center = UNUserNotificationCenter.current()
        if center.delegate == nil {
            center.delegate = shared
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}

enum RoutineNotificationScheduler {
    static let routineIdentifierPrefix = "app.zhaoxi.ultron.routine."
    static let inboxIdentifierPrefix = "app.zhaoxi.ultron.routineInbox."
    static let testNotificationIdentifier = "app.zhaoxi.ultron.testNotification"

    static let notifiedInboxIDsKey = "app.zhaoxi.ultron.routine.notifiedInboxSessionIDs.v1"
    static let hasSyncedInboxOnceKey = "app.zhaoxi.ultron.routine.hasSyncedInboxOnce.v1"

    private static let maxScheduledRoutineNotifications = 20
    private static let firstSyncInboxWindowSeconds: TimeInterval = 600
    private static let maxStoredNotifiedInboxIDs = 200

    static func isAuthorized() async -> Bool {
        guard RoutineNotificationDelegate.supportsUserNotifications else { return false }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        #if os(iOS)
        case .ephemeral:
            return true
        #endif
        default:
            return false
        }
    }

    /// Replaces all pending routine reminders (`app.zhaoxi.ultron.routine.*`) with up to 20 nearest upcoming enabled jobs.
    /// Never requests notification authorization.
    static func syncUpcomingNotifications(for jobs: [RoutineJob], now: Date = Date()) async {
        guard RoutineNotificationDelegate.supportsUserNotifications else { return }
        let center = UNUserNotificationCenter.current()

        let pending = await center.pendingNotificationRequests()
        let staleIDs = pending
            .map(\.identifier)
            .filter { $0.hasPrefix(routineIdentifierPrefix) }
        if !staleIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: staleIDs)
        }

        guard await isAuthorized() else { return }

        let upcoming: [(job: RoutineJob, nextRun: Date)] = jobs
            .compactMap { job in
                guard job.enabled, !job.isPaused, let nextRun = job.nextRunAt else { return nil }
                guard nextRun.timeIntervalSince(now) >= 1 else { return nil }
                return (job, nextRun)
            }
            .sorted { $0.nextRun < $1.nextRun }

        let calendar = Calendar.current
        for entry in upcoming.prefix(maxScheduledRoutineNotifications) {
            let content = UNMutableNotificationContent()
            content.title = entry.job.displayName
            let preview = entry.job.promptPreview.trimmingCharacters(in: .whitespacesAndNewlines)
            content.body = preview.isEmpty ? "定时任务到点了，打开查看结果" : truncate(preview, limit: 120)
            content.sound = .default

            let comps = calendar.dateComponents(
                [.year, .month, .day, .hour, .minute, .second],
                from: entry.nextRun
            )
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let request = UNNotificationRequest(
                identifier: "\(routineIdentifierPrefix)\(entry.job.id)",
                content: content,
                trigger: trigger
            )
            try? await center.add(request)
        }
    }

    /// Fires a local notification for newly arrived unread, non-running inbox items.
    /// Records notified session IDs in `UserDefaults`; on first sync, only notifies items delivered within 10 minutes.
    static func notifyNewInboxItems(
        _ items: [RoutineInboxItem],
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) async {
        guard RoutineNotificationDelegate.supportsUserNotifications else { return }
        guard await isAuthorized() else { return }

        var storedIDs = defaults.stringArray(forKey: notifiedInboxIDsKey) ?? []
        var seen = Set(storedIDs)
        let isFirstSync = !defaults.bool(forKey: hasSyncedInboxOnceKey)

        let center = UNUserNotificationCenter.current()
        let eligible = items.filter { $0.unread && !$0.running }

        for item in eligible {
            guard seen.insert(item.sessionID).inserted else { continue }
            storedIDs.append(item.sessionID)

            let shouldNotify: Bool
            if isFirstSync {
                if let deliveredAt = item.deliveredAt {
                    let age = now.timeIntervalSince(deliveredAt)
                    shouldNotify = age <= firstSyncInboxWindowSeconds && age >= -300
                } else {
                    shouldNotify = false
                }
            } else {
                shouldNotify = true
            }

            if shouldNotify {
                let content = UNMutableNotificationContent()
                content.title = item.jobName
                let trimmed = item.preview.trimmingCharacters(in: .whitespacesAndNewlines)
                content.body = trimmed.isEmpty ? "定时任务已完成，打开查看结果" : truncate(trimmed, limit: 120)
                content.sound = .default

                let request = UNNotificationRequest(
                    identifier: "\(inboxIdentifierPrefix)\(item.sessionID)",
                    content: content,
                    trigger: nil
                )
                try? await center.add(request)
            }
        }

        defaults.set(true, forKey: hasSyncedInboxOnceKey)
        if storedIDs.count > maxStoredNotifiedInboxIDs {
            storedIDs = Array(storedIDs.suffix(maxStoredNotifiedInboxIDs))
        }
        defaults.set(storedIDs, forKey: notifiedInboxIDsKey)
    }

    /// Schedules a 15-second test local notification (caller must ensure notification access first).
    @discardableResult
    static func scheduleTestNotification() async -> Bool {
        guard RoutineNotificationDelegate.supportsUserNotifications, await isAuthorized() else {
            return false
        }
        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = "Ultron"
        content.body = "测试通知：收到说明退出 App 后也能提醒"
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 15, repeats: false)
        let request = UNNotificationRequest(
            identifier: testNotificationIdentifier,
            content: content,
            trigger: trigger
        )
        do {
            try await center.add(request)
            return true
        } catch {
            return false
        }
    }

    static func clearPendingRoutineNotifications(defaults: UserDefaults = .standard) async {
        defaults.removeObject(forKey: notifiedInboxIDsKey)
        defaults.removeObject(forKey: hasSyncedInboxOnceKey)
        guard RoutineNotificationDelegate.supportsUserNotifications else { return }
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let staleIDs = pending
            .map(\.identifier)
            .filter { $0.hasPrefix(routineIdentifierPrefix) }
        if !staleIDs.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: staleIDs)
        }
    }

    private static func truncate(_ raw: String, limit: Int) -> String {
        let collapsed = raw
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(max(1, limit - 1))) + "…"
    }
}

@MainActor
final class RoutineStore: ObservableObject {
    @Published private(set) var jobs: [RoutineJob] = []
    @Published private(set) var inbox: [RoutineInboxItem] = []
    @Published var errorMessage: String? = nil
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isSubmitting: Bool = false
    @Published private(set) var pendingJobIDs: Set<String> = []
    @Published private(set) var hasLoadedOnce: Bool = false

    let inMemory: Bool

    init(inMemory: Bool = false) {
        self.inMemory = inMemory
    }

    var isPending: Bool {
        isLoading || isSubmitting || !pendingJobIDs.isEmpty
    }

    var unreadInboxItems: [RoutineInboxItem] {
        inbox.filter(\.unread)
    }

    var hasUnreadInbox: Bool {
        inbox.contains(where: \.unread)
    }

    static func optimisticallyToggledJob(
        _ item: RoutineJob,
        nowPaused: Bool,
        now: Date = Date()
    ) -> RoutineJob {
        RoutineJob(
            id: item.id,
            name: item.name,
            promptPreview: item.promptPreview,
            schedule: item.schedule,
            repeatLabel: item.repeatLabel,
            deliver: item.deliver,
            nextRunAt: nowPaused ? nil : (item.nextRunAt ?? now.addingTimeInterval(3600)),
            lastRunAt: item.lastRunAt,
            lastStatus: item.lastStatus,
            enabled: !nowPaused,
            state: nowPaused ? "paused" : "active",
            pausedAt: nowPaused ? now : nil
        )
    }

    func refresh(using gateway: Gateway) async {
        guard !inMemory, !isPending else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let fetchedJobs = try await gateway.listRoutines()
            let fetchedInbox = try await gateway.listRoutineInbox()
            jobs = Self.sortedJobs(fetchedJobs)
            inbox = Self.sortedInbox(fetchedInbox.items)
            hasLoadedOnce = true
            errorMessage = nil

            await RoutineNotificationScheduler.syncUpcomingNotifications(for: jobs)
            await RoutineNotificationScheduler.notifyNewInboxItems(inbox)
        } catch is CancellationError {
            return
        } catch let error as RoutineError {
            errorMessage = error.localizedDescription
        } catch {
            // Keep transient background refresh errors quiet so cached items remain calm.
        }
    }

    /// Creates a new routine on Hermes; returns `nil` on success or a user-facing error message on failure.
    func addRoutine(
        prompt: String,
        date: Date,
        repeatKind: RoutineRepeatKind,
        using gateway: Gateway
    ) async -> String? {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return "请输入任务内容" }

        let name = RoutineJob.derivedName(from: trimmedPrompt)

        if inMemory {
            let nextRun: Date
            let scheduleText: String
            switch repeatKind {
            case .once:
                nextRun = RoutineDateCodec.normalizeOneShotDate(date)
                scheduleText = RoutineDateCodec.formatLocalISO8601(nextRun)
            case .daily:
                nextRun = RoutineDateCodec.nextLocalDailyRun(matching: date, after: Date()) ?? date
                scheduleText = RoutineDateCodec.dailyCronExpression(for: date)
            }
            let previewJob = RoutineJob(
                id: "preview-\(UUID().uuidString.prefix(8))",
                name: name,
                promptPreview: trimmedPrompt,
                schedule: scheduleText,
                repeatLabel: repeatKind == .daily ? "每天" : nil,
                deliver: "inbox",
                nextRunAt: nextRun,
                lastRunAt: nil,
                lastStatus: nil,
                enabled: true,
                state: "active",
                pausedAt: nil
            )
            jobs = Self.sortedJobs([previewJob] + jobs)
            errorMessage = nil
            return nil
        }

        guard !isPending else {
            let msg = RoutineError.busy.localizedDescription
            errorMessage = msg
            return msg
        }

        isSubmitting = true
        defer { isSubmitting = false }

        let schedule: String
        switch repeatKind {
        case .once:
            let normalized = RoutineDateCodec.normalizeOneShotDate(date)
            schedule = RoutineDateCodec.formatLocalISO8601(normalized)
        case .daily:
            schedule = RoutineDateCodec.dailyCronExpression(for: date)
        }

        do {
            let beforeCall = Date()
            let added = try await gateway.addRoutine(
                name: name,
                schedule: schedule,
                prompt: trimmedPrompt,
                deliver: "inbox"
            )
            let afterCall = Date()

            if repeatKind == .daily {
                let matchesLocal = RoutineDateCodec.matchesLocalNextDailyRun(
                    serverNextRunAt: added.nextRunAt,
                    targetTime: date,
                    referenceDates: [beforeCall, afterCall],
                    tolerance: 120
                )
                if !matchesLocal {
                    try? await gateway.removeRoutine(added.jobID)
                    let msg = RoutineError.timezoneMismatch.localizedDescription
                    errorMessage = msg
                    return msg
                }
            }

            if let refreshed = try? await gateway.listRoutines() {
                jobs = Self.sortedJobs(refreshed)
            } else if let createdJob = added.job {
                jobs = Self.sortedJobs([createdJob] + jobs.filter { $0.id != createdJob.id })
            } else {
                let fallbackJob = RoutineJob(
                    id: added.jobID,
                    name: name,
                    promptPreview: trimmedPrompt,
                    schedule: schedule,
                    repeatLabel: repeatKind == .daily ? "每天" : nil,
                    deliver: "inbox",
                    nextRunAt: added.nextRunAt,
                    lastRunAt: nil,
                    lastStatus: nil,
                    enabled: true,
                    state: "active",
                    pausedAt: nil
                )
                jobs = Self.sortedJobs([fallbackJob] + jobs.filter { $0.id != fallbackJob.id })
            }

            hasLoadedOnce = true
            errorMessage = nil
            await RoutineNotificationScheduler.syncUpcomingNotifications(for: jobs)
            return nil
        } catch let error as RoutineError {
            let msg = error.localizedDescription
            errorMessage = msg
            return msg
        } catch GateError.denied {
            let msg = "登录状态已过期，请重新登录"
            errorMessage = msg
            return msg
        } catch {
            let msg = "新建定时任务失败，请稍后重试"
            errorMessage = msg
            return msg
        }
    }

    func togglePause(_ job: RoutineJob, using gateway: Gateway) async -> String? {
        if inMemory {
            let nowPaused = !job.isPaused
            jobs = Self.sortedJobs(jobs.map { item in
                guard item.id == job.id else { return item }
                return Self.optimisticallyToggledJob(item, nowPaused: nowPaused)
            })
            errorMessage = nil
            return nil
        }

        guard !isPending else {
            let msg = RoutineError.busy.localizedDescription
            errorMessage = msg
            return msg
        }

        pendingJobIDs.insert(job.id)
        defer { pendingJobIDs.remove(job.id) }

        do {
            if job.isPaused {
                try await gateway.resumeRoutine(job.id)
            } else {
                try await gateway.pauseRoutine(job.id)
            }
            let nowPaused = !job.isPaused
            jobs = Self.sortedJobs(jobs.map { item in
                guard item.id == job.id else { return item }
                return Self.optimisticallyToggledJob(item, nowPaused: nowPaused)
            })
            if let refreshed = try? await gateway.listRoutines() {
                jobs = Self.sortedJobs(refreshed)
            }
            errorMessage = nil
            await RoutineNotificationScheduler.syncUpcomingNotifications(for: jobs)
            return nil
        } catch let error as RoutineError {
            let msg = error.localizedDescription
            errorMessage = msg
            return msg
        } catch GateError.denied {
            let msg = "登录状态已过期，请重新登录"
            errorMessage = msg
            return msg
        } catch {
            let msg = job.isPaused ? "继续定时任务失败，请稍后重试" : "暂停定时任务失败，请稍后重试"
            errorMessage = msg
            return msg
        }
    }

    func remove(_ job: RoutineJob, using gateway: Gateway) async -> String? {
        if inMemory {
            jobs.removeAll { $0.id == job.id }
            errorMessage = nil
            return nil
        }

        guard !isPending else {
            let msg = RoutineError.busy.localizedDescription
            errorMessage = msg
            return msg
        }

        pendingJobIDs.insert(job.id)
        defer { pendingJobIDs.remove(job.id) }

        do {
            try await gateway.removeRoutine(job.id)
            jobs.removeAll { $0.id == job.id }
            if let refreshed = try? await gateway.listRoutines() {
                jobs = Self.sortedJobs(refreshed)
            }
            errorMessage = nil
            await RoutineNotificationScheduler.syncUpcomingNotifications(for: jobs)
            return nil
        } catch let error as RoutineError {
            let msg = error.localizedDescription
            errorMessage = msg
            return msg
        } catch GateError.denied {
            let msg = "登录状态已过期，请重新登录"
            errorMessage = msg
            return msg
        } catch {
            let msg = "删除定时任务失败，请稍后重试"
            errorMessage = msg
            return msg
        }
    }

    func markInboxReadLocally(_ sessionID: String) {
        inbox = inbox.map { item in
            guard item.sessionID == sessionID, item.unread else { return item }
            var copy = item
            copy.unread = false
            return copy
        }
    }

    func markInboxRead(sessionID: String, using gateway: Gateway) async {
        markInboxReadLocally(sessionID)
        guard !inMemory, !isPending else { return }

        isSubmitting = true
        defer { isSubmitting = false }

        try? await gateway.markRoutineInboxRead(sessionID, read: true)
    }

    /// Populates strictly in-memory preview fixtures; never touches UserDefaults or UserNotifications.
    func seedPreview(jobs: [RoutineJob], inbox: [RoutineInboxItem]) {
        guard inMemory else { return }
        self.jobs = Self.sortedJobs(jobs)
        self.inbox = Self.sortedInbox(inbox)
        self.errorMessage = nil
        self.isLoading = false
        self.isSubmitting = false
        self.pendingJobIDs = []
        self.hasLoadedOnce = true
    }

    func reset() {
        jobs = []
        inbox = []
        errorMessage = nil
        isLoading = false
        isSubmitting = false
        pendingJobIDs = []
        hasLoadedOnce = false
        if !inMemory {
            Task {
                await RoutineNotificationScheduler.clearPendingRoutineNotifications()
            }
        }
    }

    private static func sortedJobs(_ items: [RoutineJob]) -> [RoutineJob] {
        // Finished jobs cannot be resumed; their output is in the inbox.
        items.filter { $0.state?.lowercased() != "completed" }.sorted { lhs, rhs in
            if lhs.isPaused != rhs.isPaused {
                return !lhs.isPaused
            }
            switch (lhs.nextRunAt, rhs.nextRunAt) {
            case let (l?, r?):
                if l != r { return l < r }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                break
            }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    private static func sortedInbox(_ items: [RoutineInboxItem]) -> [RoutineInboxItem] {
        items.sorted { lhs, rhs in
            if lhs.unread != rhs.unread {
                return lhs.unread
            }
            let lTime = lhs.deliveredAt ?? .distantPast
            let rTime = rhs.deliveredAt ?? .distantPast
            if lTime != rTime {
                return lTime > rTime
            }
            return lhs.jobName.localizedStandardCompare(rhs.jobName) == .orderedAscending
        }
    }
}

#endif
