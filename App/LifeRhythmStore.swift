import Foundation
import Combine

// MARK: - Sleep Schedule Contract

struct SleepSchedule: Codable, Equatable, Sendable {
    var bedtimeMinutes: Int
    var wakeMinutes: Int
    var gentleReminderEnabled: Bool

    init(
        bedtimeMinutes: Int = 23 * 60 + 30,
        wakeMinutes: Int = 7 * 60 + 30,
        gentleReminderEnabled: Bool = false
    ) {
        self.bedtimeMinutes = Self.normalizeMinutes(bedtimeMinutes)
        self.wakeMinutes = Self.normalizeMinutes(wakeMinutes)
        self.gentleReminderEnabled = gentleReminderEnabled
    }

    var bedtimeLabel: String {
        Self.formatMinutes(bedtimeMinutes)
    }

    var wakeLabel: String {
        Self.formatMinutes(wakeMinutes)
    }

    /// Expected sleep duration in hours derived from bedtime -> wake time.
    var targetSleepHours: Double {
        let normalizedBed = Self.normalizeMinutes(bedtimeMinutes)
        let normalizedWake = Self.normalizeMinutes(wakeMinutes)
        let spanMinutes: Int
        if normalizedWake > normalizedBed {
            spanMinutes = normalizedWake - normalizedBed
        } else {
            spanMinutes = (24 * 60 - normalizedBed) + normalizedWake
        }
        let hours = Double(spanMinutes) / 60.0
        return min(max((hours * 10.0).rounded() / 10.0, 4.0), 12.0)
    }

    /// Returns true if `date` falls within the late-night window from target bedtime through 05:00 the next morning.
    func isWithinLateNightWindow(_ date: Date, calendar: Calendar = .current) -> Bool {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = comps.hour, let minute = comps.minute else { return false }
        let currentMinutes = hour * 60 + minute
        let bedtime = Self.normalizeMinutes(bedtimeMinutes)
        let earlyMorningCutoff = 5 * 60 // 05:00

        if bedtime < earlyMorningCutoff {
            // Night-owl bedtime after midnight (00:00..<05:00): window is [bedtime, 05:00).
            return currentMinutes >= bedtime && currentMinutes < earlyMorningCutoff
        } else if bedtime >= 12 * 60 {
            // Standard evening bedtime (12:00..23:59): window wraps midnight [bedtime, 24:00) U [00:00, 05:00).
            return currentMinutes >= bedtime || currentMinutes < earlyMorningCutoff
        } else {
            // Rare daytime bedtime (05:00..<12:00): avoid flagging the entire waking day.
            return false
        }
    }

    /// Minutes elapsed past target bedtime when `date` is inside the late-night window.
    func minutesPastBedtime(for date: Date, calendar: Calendar = .current) -> Int? {
        guard isWithinLateNightWindow(date, calendar: calendar) else { return nil }
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = comps.hour, let minute = comps.minute else { return nil }
        let currentMinutes = hour * 60 + minute
        let bedtime = Self.normalizeMinutes(bedtimeMinutes)

        if currentMinutes >= bedtime {
            return currentMinutes - bedtime
        }
        return (24 * 60 - bedtime) + currentMinutes
    }

    /// Stable identifier for a sleep night so late-night reminders fire at most once per night across midnight.
    func nightBucketKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.hour], from: date)
        let startOfDay = calendar.startOfDay(for: date)
        let bucketDay: Date
        if let hour = comps.hour, hour < 5 {
            bucketDay = calendar.date(byAdding: .day, value: -1, to: startOfDay)
                ?? startOfDay.addingTimeInterval(-86_400)
        } else {
            bucketDay = startOfDay
        }
        let dayComps = calendar.dateComponents([.year, .month, .day], from: bucketDay)
        return String(
            format: "%04d-%02d-%02d",
            dayComps.year ?? 2000,
            dayComps.month ?? 1,
            dayComps.day ?? 1
        )
    }

    private static func normalizeMinutes(_ raw: Int) -> Int {
        let mod = raw % (24 * 60)
        return mod >= 0 ? mod : mod + 24 * 60
    }

    private static func formatMinutes(_ minutes: Int) -> String {
        let normalized = normalizeMinutes(minutes)
        let hour = normalized / 60
        let minute = normalized % 60
        return String(format: "%02d:%02d", hour, minute)
    }
}

// MARK: - Life Signal Kind & Record

enum LifeSignalKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case nightActive
    case appOpened
    case appClosed
    case focusChanged
    case wokeUp
    case locationTag
    case custom

    var id: String { rawValue }

    var displayTitle: String {
        switch self {
        case .nightActive: return "夜间活跃"
        case .appOpened: return "打开应用"
        case .appClosed: return "关闭应用"
        case .focusChanged: return "专注切换"
        case .wokeUp: return "早晨起床"
        case .locationTag: return "地点切换"
        case .custom: return "自定义"
        }
    }

    var icon: String {
        switch self {
        case .nightActive: return "moon.stars"
        case .appOpened: return "app.badge"
        case .appClosed: return "app"
        case .focusChanged: return "moon.circle"
        case .wokeUp: return "sunrise"
        case .locationTag: return "location"
        case .custom: return "sparkle"
        }
    }
}

struct LifeSignal: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let kind: LifeSignalKind
    let label: String
    let note: String?
    let timestamp: Date
    var isLateNight: Bool

    init(
        id: UUID = UUID(),
        kind: LifeSignalKind,
        label: String,
        note: String? = nil,
        timestamp: Date = Date(),
        isLateNight: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.note = note
        self.timestamp = timestamp
        self.isLateNight = isLateNight
    }

    var timeLabel: String {
        Self.formatTime(timestamp)
    }

    var compactDescription: String {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedLabel.isEmpty || trimmedLabel == kind.displayTitle {
            return "\(timeLabel) · \(kind.displayTitle)"
        }
        return "\(timeLabel) · \(kind.displayTitle) · \(trimmedLabel)"
    }

    fileprivate static func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - Life Rhythm Store (Sleep Contract + Private Digital Rhythm Inbox)

@MainActor
final class LifeRhythmStore: ObservableObject {
    nonisolated static let signalsStorageKey = "app.zhaoxi.ultron.lifeSignals.v1"
    nonisolated static let scheduleStorageKey = "app.zhaoxi.ultron.sleepSchedule.v1"
    nonisolated static let focusNameStorageKey = "app.zhaoxi.ultron.focusName.v1"
    nonisolated static let lastGentleReminderNightKey = "app.zhaoxi.ultron.lastGentleReminderNight.v1"

    private nonisolated static let maxStoredSignals = 120
    private nonisolated static let retentionDays: TimeInterval = 7 * 86_400
    private nonisolated static let storageLock = NSLock()

    @Published var schedule: SleepSchedule {
        didSet {
            guard schedule != oldValue else { return }
            recomputeLateNightFlags()
            guard !isSuppressingPersistence else { return }
            persistScheduleIfNeeded()
            if !isApplyingCloud {
                onScheduleDidMutate?()
            }
        }
    }

    /// Fired after every user-driven sleep schedule (quiet hours) change (never for cloud applies or storage reloads).
    var onScheduleDidMutate: (() -> Void)?
    private var isApplyingCloud = false

    /// Applies an authoritative cloud sleep schedule (persisted locally) without triggering `onScheduleDidMutate`.
    func applyCloudSchedule(_ incoming: SleepSchedule) {
        let normalized = SleepSchedule(
            bedtimeMinutes: incoming.bedtimeMinutes,
            wakeMinutes: incoming.wakeMinutes,
            gentleReminderEnabled: incoming.gentleReminderEnabled
        )
        guard normalized != schedule else { return }
        isApplyingCloud = true
        defer { isApplyingCloud = false }
        schedule = normalized
    }
    @Published private(set) var signals: [LifeSignal] = []
    @Published private(set) var activeFocusName: String? = nil

    /// Concise human-readable quiet hours range derived from `schedule` (e.g. `"00:00 至 07:30"`).
    var quietHoursSummary: String {
        "\(schedule.bedtimeLabel) 至 \(schedule.wakeLabel)"
    }

    /// Single source of truth for whether a recorded signal falls inside the current schedule's late-night window.
    func isLateNight(_ signal: LifeSignal, calendar: Calendar = .current) -> Bool {
        signal.kind != .wokeUp && schedule.isWithinLateNightWindow(signal.timestamp, calendar: calendar)
    }

    /// Active signals evaluated dynamically against the current `schedule`:
    /// filters out historical `.nightActive` anchors that are no longer within the late-night window,
    /// while preserving all user / non-nightActive signals.
    var effectiveSignals: [LifeSignal] {
        effectiveSignals(calendar: .current)
    }

    func effectiveSignals(calendar: Calendar) -> [LifeSignal] {
        signals.filter { signal in
            if signal.kind == .nightActive {
                return isLateNight(signal, calendar: calendar)
            }
            return true
        }
    }

    let inMemory: Bool
    private let defaults: UserDefaults
    private var isSuppressingPersistence = false

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) {
        self.inMemory = inMemory
        self.defaults = defaults
        self.isSuppressingPersistence = true
        self.schedule = SleepSchedule()
        self.isSuppressingPersistence = false
        if !inMemory {
            reloadFromStorage()
        }
    }

    // MARK: - Thread-Safe Intent Background Helpers

    /// Appends a life signal directly from background `AppIntent` execution.
    /// Evaluates the sleep schedule and ensures gentle late-night reminders fire at most once per night.
    nonisolated static func appendSignalFromIntent(
        kind: LifeSignalKind,
        label: String,
        note: String? = nil,
        at date: Date = Date(),
        defaults: UserDefaults = .standard
    ) -> (signal: LifeSignal, shouldScheduleGentleReminder: Bool) {
        storageLock.lock()
        defer { storageLock.unlock() }

        let schedule = loadScheduleLocked(defaults: defaults)
        let cleanedLabel = sanitizeLabel(label, fallback: kind.displayTitle)
        let cleanedNote = sanitizeNote(note)
        let inLateWindow = schedule.isWithinLateNightWindow(date)
        let isLateNight = kind != .wokeUp && inLateWindow

        let signal = LifeSignal(
            id: UUID(),
            kind: kind,
            label: cleanedLabel,
            note: cleanedNote,
            timestamp: date,
            isLateNight: isLateNight
        )

        var existing = loadSignalsLocked(defaults: defaults, referenceDate: date)
        existing.insert(signal, at: 0)
        let pruned = pruneSignals(existing, referenceDate: date)
        saveSignalsLocked(pruned, defaults: defaults)

        var shouldRemind = false
        if schedule.gentleReminderEnabled
            && isLateNight
            && kind != .appClosed
            && kind != .wokeUp
        {
            let nightKey = schedule.nightBucketKey(for: date)
            let lastNight = defaults.string(forKey: lastGentleReminderNightKey)
            if lastNight != nightKey {
                defaults.set(nightKey, forKey: lastGentleReminderNightKey)
                shouldRemind = true
            }
        }

        return (signal, shouldRemind)
    }

    /// Reads the persisted sleep schedule safely from any thread (e.g., background `AppIntent`).
    nonisolated static func loadSchedule(defaults: UserDefaults = .standard) -> SleepSchedule {
        storageLock.lock()
        defer { storageLock.unlock() }
        return loadScheduleLocked(defaults: defaults)
    }

    // MARK: - Instance API

    func reloadFromStorage() {
        guard !inMemory else { return }
        let loaded = Self.withStorageLock {
            let now = Date()
            let loadedSchedule = Self.loadScheduleLocked(defaults: defaults)
            let loadedSignals = Self.loadSignalsLocked(defaults: defaults, referenceDate: now)
            let loadedFocus = Self.sanitizeFocusName(defaults.string(forKey: Self.focusNameStorageKey))
            return (loadedSchedule, loadedSignals, loadedFocus)
        }

        isSuppressingPersistence = true
        schedule = loaded.0
        isSuppressingPersistence = false
        signals = loaded.1
        recomputeLateNightFlags()
        activeFocusName = loaded.2
    }

    func record(kind: LifeSignalKind, label: String, note: String? = nil, at date: Date = Date()) {
        let cleanedLabel = Self.sanitizeLabel(label, fallback: kind.displayTitle)
        let cleanedNote = Self.sanitizeNote(note)
        let isLateNight = kind != .wokeUp && schedule.isWithinLateNightWindow(date)

        let signal = LifeSignal(
            id: UUID(),
            kind: kind,
            label: cleanedLabel,
            note: cleanedNote,
            timestamp: date,
            isLateNight: isLateNight
        )

        var next = signals
        next.insert(signal, at: 0)
        let pruned = Self.pruneSignals(next, referenceDate: date)
        signals = pruned

        guard !inMemory else { return }
        Self.withStorageLock {
            Self.saveSignalsLocked(pruned, defaults: defaults)
        }
    }

    func updateActiveFocus(_ name: String?) {
        let cleaned = Self.sanitizeFocusName(name)
        activeFocusName = cleaned

        guard !inMemory else { return }
        Self.withStorageLock {
            if let cleaned {
                defaults.set(cleaned, forKey: Self.focusNameStorageKey)
            } else {
                defaults.removeObject(forKey: Self.focusNameStorageKey)
            }
        }
    }

    /// Finds the latest late-night active anchor from the most recent *completed* night's sleep window.
    /// When `now` is before 05:00 (still inside tonight's ongoing sleep window), steps back to the previous completed night.
    func lastNightLateAnchor(
        relativeTo now: Date = Date(),
        calendar: Calendar = .current
    ) -> (timestamp: Date, minutesPastBedtime: Int, label: String)? {
        guard let window = lastNightWindow(relativeTo: now, calendar: calendar) else {
            return nil
        }

        let candidates = effectiveSignals(calendar: calendar).filter { signal in
            guard signal.timestamp >= window.start && signal.timestamp < window.end else {
                return false
            }
            return isLateNight(signal, calendar: calendar)
        }

        guard let latest = candidates.max(by: { $0.timestamp < $1.timestamp }) else {
            return nil
        }
        let minutesPast = max(0, Int((latest.timestamp.timeIntervalSince(window.start) / 60.0).rounded()))
        return (timestamp: latest.timestamp, minutesPastBedtime: minutesPast, label: latest.label)
    }

    /// Returns recent effective signals evaluated against the current schedule, newest first.
    func recentSignals(limit: Int = 5) -> [LifeSignal] {
        guard limit > 0 else { return [] }
        return Array(effectiveSignals.prefix(limit))
    }

    /// Concise single-line rhythm highlight for Today header / compact chips.
    func todaySummaryLine(
        relativeTo now: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        let activeSignals = effectiveSignals(calendar: calendar)
        var parts: [String] = []

        if let anchor = lastNightLateAnchor(relativeTo: now, calendar: calendar) {
            parts.append("昨晚 \(LifeSignal.formatTime(anchor.timestamp)) 晚睡锚点")
        }

        if let focus = activeFocusName, !focus.isEmpty {
            parts.append("专注：\(focus)")
        }

        if let wokeSignal = activeSignals.first(where: {
            $0.kind == .wokeUp && calendar.isDate($0.timestamp, inSameDayAs: now)
        }) {
            parts.append("\(wokeSignal.timeLabel) 起床")
        }

        if parts.isEmpty {
            let todayCount = activeSignals.filter { calendar.isDate($0.timestamp, inSameDayAs: now) }.count
            if todayCount > 0 {
                parts.append("今日 \(todayCount) 条生活信号")
            }
        }

        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ")
    }

    /// Transparent, desensitized Chinese rhythm summary for Morning Brief / Evening Unload prompts.
    /// Excludes self-generated Ultron `.nightActive` echoes within 15 minutes of `now` or inside tonight's ongoing window.
    func formattedRhythmSummary(
        relativeTo now: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        let anchor = lastNightLateAnchor(relativeTo: now, calendar: calendar)
        let recentWindowStart = now.addingTimeInterval(-24 * 3600)
        let recentWindowEnd = now.addingTimeInterval(300)
        let ongoingWindow = ongoingNightWindow(relativeTo: now, calendar: calendar)

        let recent24h = Array(
            effectiveSignals(calendar: calendar)
                .filter { signal in
                    guard signal.timestamp >= recentWindowStart && signal.timestamp <= recentWindowEnd else {
                        return false
                    }
                    if Self.isSelfGeneratedNightActive(signal) {
                        if now.timeIntervalSince(signal.timestamp) < 15 * 60 {
                            return false
                        }
                        if let ongoingWindow,
                           signal.timestamp >= ongoingWindow.start && signal.timestamp < ongoingWindow.end {
                            return false
                        }
                    }
                    return true
                }
                .prefix(5)
        )

        let hasFocus = !(activeFocusName?.isEmpty ?? true)
        guard anchor != nil || hasFocus || !recent24h.isEmpty else {
            return nil
        }

        var lines = ["【作息与生活节律】"]
        lines.append("- 目标作息：\(schedule.bedtimeLabel) 就寝 / \(schedule.wakeLabel) 起床")

        if let focus = activeFocusName, !focus.isEmpty {
            lines.append("- 当前专注模式：\(focus)")
        }

        if let anchor {
            let lateTime = LifeSignal.formatTime(anchor.timestamp)
            let pastText = Self.formatDurationMinutes(anchor.minutesPastBedtime)
            if anchor.minutesPastBedtime > 0 {
                lines.append("- 昨夜晚睡锚点：\(lateTime)（较目标晚睡 \(pastText) · \(anchor.label)）")
            } else {
                lines.append("- 昨夜晚睡锚点：\(lateTime)（\(anchor.label)）")
            }
        }

        for signal in recent24h {
            if let anchor, signal.timestamp == anchor.timestamp && signal.label == anchor.label {
                continue
            }
            if let note = signal.note, !note.isEmpty {
                lines.append("- \(signal.compactDescription)（\(note)）")
            } else {
                lines.append("- \(signal.compactDescription)")
            }
        }

        return lines.joined(separator: "\n")
    }

    func purgeSignals() {
        signals = []
        guard !inMemory else { return }
        Self.withStorageLock {
            defaults.removeObject(forKey: Self.signalsStorageKey)
            defaults.removeObject(forKey: Self.lastGentleReminderNightKey)
        }
    }

    /// Populates in-memory preview state only. Never touches `UserDefaults`.
    func seedPreview(schedule: SleepSchedule, signals: [LifeSignal], focusName: String?) {
        guard inMemory else { return }
        isSuppressingPersistence = true
        self.schedule = schedule
        isSuppressingPersistence = false
        self.signals = signals.sorted { $0.timestamp > $1.timestamp }
        recomputeLateNightFlags()
        self.activeFocusName = Self.sanitizeFocusName(focusName)
    }

    // MARK: - Private Helpers

    private static let selfGeneratedNightActiveLabels: Set<String> = [
        "夜间打开 Ultron",
        "夜间与 Ultron 对话"
    ]

    private static func isSelfGeneratedNightActive(_ signal: LifeSignal) -> Bool {
        guard signal.kind == .nightActive else { return false }
        let trimmed = signal.label.trimmingCharacters(in: .whitespacesAndNewlines)
        if selfGeneratedNightActiveLabels.contains(trimmed) {
            return true
        }
        return trimmed.localizedCaseInsensitiveContains("Ultron")
    }

    private func recomputeLateNightFlags(calendar: Calendar = .current) {
        guard !signals.isEmpty else { return }
        var changed = false
        let updated = signals.map { signal -> LifeSignal in
            let computed = isLateNight(signal, calendar: calendar)
            if signal.isLateNight != computed {
                changed = true
                var copy = signal
                copy.isLateNight = computed
                return copy
            }
            return signal
        }
        if changed {
            signals = updated
        }
    }

    /// Returns the most recent *completed* late-night window `[start, end)`.
    /// When `now < todayFiveAM` (00:00–05:00), tonight's sleep window has not finished yet,
    /// so we fall back to the previous completed night (`day - 1`).
    private func lastNightWindow(
        relativeTo now: Date,
        calendar: Calendar
    ) -> (start: Date, end: Date)? {
        let startOfToday = calendar.startOfDay(for: now)
        let todayFiveAM = calendar.date(byAdding: .hour, value: 5, to: startOfToday)
            ?? startOfToday.addingTimeInterval(5 * 3600)
        let completedMorningDay: Date = now < todayFiveAM
            ? (calendar.date(byAdding: .day, value: -1, to: startOfToday)
                ?? startOfToday.addingTimeInterval(-86_400))
            : startOfToday
        let windowEnd = calendar.date(byAdding: .hour, value: 5, to: completedMorningDay)
            ?? completedMorningDay.addingTimeInterval(5 * 3600)
        let bedtime = schedule.bedtimeMinutes

        if bedtime < 5 * 60 {
            let windowStart = calendar.date(byAdding: .minute, value: bedtime, to: completedMorningDay)
                ?? completedMorningDay.addingTimeInterval(Double(bedtime) * 60)
            return (windowStart, windowEnd)
        } else if bedtime >= 12 * 60 {
            let bedtimeDay = calendar.date(byAdding: .day, value: -1, to: completedMorningDay)
                ?? completedMorningDay.addingTimeInterval(-86_400)
            let windowStart = calendar.date(byAdding: .minute, value: bedtime, to: bedtimeDay)
                ?? bedtimeDay.addingTimeInterval(Double(bedtime) * 60)
            return (windowStart, windowEnd)
        } else {
            return nil
        }
    }

    /// Returns tonight's *ongoing* unfinished late-night window `[start, end)` if `now` is currently inside it.
    private func ongoingNightWindow(
        relativeTo now: Date,
        calendar: Calendar
    ) -> (start: Date, end: Date)? {
        let startOfToday = calendar.startOfDay(for: now)
        let todayFiveAM = calendar.date(byAdding: .hour, value: 5, to: startOfToday)
            ?? startOfToday.addingTimeInterval(5 * 3600)
        let bedtime = schedule.bedtimeMinutes

        if bedtime < 5 * 60 {
            guard now < todayFiveAM else { return nil }
            let todayBedtime = calendar.date(byAdding: .minute, value: bedtime, to: startOfToday)
                ?? startOfToday.addingTimeInterval(Double(bedtime) * 60)
            return (todayBedtime, todayFiveAM)
        } else if bedtime >= 12 * 60 {
            if now < todayFiveAM {
                let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: startOfToday)
                    ?? startOfToday.addingTimeInterval(-86_400)
                let yesterdayBedtime = calendar.date(byAdding: .minute, value: bedtime, to: yesterdayStart)
                    ?? yesterdayStart.addingTimeInterval(Double(bedtime) * 60)
                return (yesterdayBedtime, todayFiveAM)
            }
            let todayBedtime = calendar.date(byAdding: .minute, value: bedtime, to: startOfToday)
                ?? startOfToday.addingTimeInterval(Double(bedtime) * 60)
            if now >= todayBedtime {
                let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: startOfToday)
                    ?? startOfToday.addingTimeInterval(86_400)
                let tomorrowFiveAM = calendar.date(byAdding: .hour, value: 5, to: tomorrowStart)
                    ?? tomorrowStart.addingTimeInterval(5 * 3600)
                return (todayBedtime, tomorrowFiveAM)
            }
            return nil
        } else {
            return nil
        }
    }

    private func persistScheduleIfNeeded() {
        guard !inMemory else { return }
        let current = schedule
        Self.withStorageLock {
            let encoder = JSONEncoder()
            if let encoded = try? encoder.encode(current) {
                defaults.set(encoded, forKey: Self.scheduleStorageKey)
            }
        }
    }

    private nonisolated static func withStorageLock<T>(_ body: () -> T) -> T {
        storageLock.lock()
        defer { storageLock.unlock() }
        return body()
    }

    private nonisolated static func loadScheduleLocked(defaults: UserDefaults) -> SleepSchedule {
        guard let data = defaults.data(forKey: scheduleStorageKey) else {
            return SleepSchedule()
        }
        let decoder = JSONDecoder()
        return (try? decoder.decode(SleepSchedule.self, from: data)) ?? SleepSchedule()
    }

    private nonisolated static func loadSignalsLocked(
        defaults: UserDefaults,
        referenceDate: Date
    ) -> [LifeSignal] {
        guard let data = defaults.data(forKey: signalsStorageKey) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([LifeSignal].self, from: data) else {
            return []
        }
        return pruneSignals(decoded, referenceDate: referenceDate)
    }

    private nonisolated static func saveSignalsLocked(_ signals: [LifeSignal], defaults: UserDefaults) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let encoded = try? encoder.encode(signals) {
            defaults.set(encoded, forKey: signalsStorageKey)
        }
    }

    private nonisolated static func pruneSignals(
        _ items: [LifeSignal],
        referenceDate: Date
    ) -> [LifeSignal] {
        let cutoff = referenceDate.addingTimeInterval(-retentionDays)
        let sorted = items
            .filter { $0.timestamp >= cutoff }
            .sorted { $0.timestamp > $1.timestamp }
        if sorted.count <= maxStoredSignals {
            return sorted
        }
        return Array(sorted.prefix(maxStoredSignals))
    }

    private nonisolated static func sanitizeLabel(_ raw: String, fallback: String) -> String {
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return fallback }
        if collapsed.count <= 80 {
            return collapsed
        }
        return String(collapsed.prefix(79)) + "…"
    }

    private nonisolated static func sanitizeNote(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count <= 160 {
            return collapsed
        }
        return String(collapsed.prefix(159)) + "…"
    }

    private nonisolated static func sanitizeFocusName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let collapsed = raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        if collapsed.count <= 40 {
            return collapsed
        }
        return String(collapsed.prefix(39)) + "…"
    }

    private static func formatDurationMinutes(_ minutes: Int) -> String {
        let clamped = max(0, minutes)
        let hours = clamped / 60
        let mins = clamped % 60
        if hours > 0 && mins > 0 {
            return "\(hours) 小时 \(mins) 分"
        } else if hours > 0 {
            return "\(hours) 小时"
        } else {
            return "\(mins) 分钟"
        }
    }
}
