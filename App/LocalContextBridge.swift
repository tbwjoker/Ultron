import Foundation
import Combine
import EventKit
import Contacts
import CoreLocation
import UserNotifications
#if canImport(MapKit)
import MapKit
#endif
#if os(iOS)
import HealthKit
#endif

// MARK: - Bridge Access State

enum BridgeAccessState: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
    case unavailable

    var isAuthorized: Bool {
        self == .authorized
    }

    var label: String {
        switch self {
        case .notDetermined: return "未开启"
        case .authorized: return "已授权"
        case .denied: return "未允许"
        case .restricted: return "受限制"
        case .unavailable: return "不可用"
        }
    }
}

// MARK: - Desensitized Local Digests

struct CalendarEventDigest: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool

    init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
    }

    var timeLabel: String {
        if isAllDay {
            return "全天"
        }
        let start = Self.formatTime(startDate)
        let end = Self.formatTime(endDate)
        if endDate > startDate && end != start {
            return "\(start)–\(end)"
        }
        return start
    }

    var shortStartLabel: String {
        isAllDay ? "全天" : Self.formatTime(startDate)
    }

    fileprivate static func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

struct ReminderDigest: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let dueDate: Date?
    let isHighPriority: Bool

    init(
        id: String,
        title: String,
        dueDate: Date? = nil,
        isHighPriority: Bool = false
    ) {
        self.id = id
        self.title = title
        self.dueDate = dueDate
        self.isHighPriority = isHighPriority
    }

    func dueLabel(relativeTo referenceDate: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let dueDate else { return nil }
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let timeString = Self.formatTimeIfMeaningful(dueDate, calendar: calendar)

        if calendar.isDate(dueDate, inSameDayAs: referenceDate) {
            return timeString.map { "今日 \($0)" } ?? "今日"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: referenceDate),
           calendar.isDate(dueDate, inSameDayAs: tomorrow) {
            return timeString.map { "明日 \($0)" } ?? "明日"
        }
        if dueDate < startOfToday {
            let day = Self.formatMonthDay(dueDate)
            return "已过期 · \(day)"
        }
        let day = Self.formatMonthDay(dueDate)
        return timeString.map { "\(day) \($0)" } ?? day
    }

    private static func formatTimeIfMeaningful(_ date: Date, calendar: Calendar) -> String? {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = comps.hour, let minute = comps.minute else { return nil }
        // Date-only due reminders commonly normalize to 00:00.
        if hour == 0 && minute == 0 {
            return nil
        }
        return String(format: "%02d:%02d", hour, minute)
    }

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static func formatMonthDay(_ date: Date) -> String {
        monthDayFormatter.string(from: date)
    }

    static func sorted(_ items: [ReminderDigest]) -> [ReminderDigest] {
        items.sorted { lhs, rhs in
            switch (lhs.dueDate, rhs.dueDate) {
            case let (l?, r?):
                if l != r { return l < r }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                break
            }
            if lhs.isHighPriority != rhs.isHighPriority {
                return lhs.isHighPriority
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }
}

struct HealthDigest: Equatable, Sendable {
    let sleepHours: Double?
    let todaySteps: Int?
    let activeKilocalories: Int?
    let restingHeartRate: Int?
    let sleep7DayAverageHours: Double?
    let sleepDebtHours: Double?
    let latestHRVMs: Double?
    let hrv7DayAverageMs: Double?
    let weeklyWorkoutCount: Int?
    let weeklyWorkoutMinutes: Int?
    let mindfulMinutes7Days: Int?
    let updatedAt: Date

    init(
        sleepHours: Double? = nil,
        todaySteps: Int? = nil,
        activeKilocalories: Int? = nil,
        restingHeartRate: Int? = nil,
        sleep7DayAverageHours: Double? = nil,
        sleepDebtHours: Double? = nil,
        latestHRVMs: Double? = nil,
        hrv7DayAverageMs: Double? = nil,
        weeklyWorkoutCount: Int? = nil,
        weeklyWorkoutMinutes: Int? = nil,
        mindfulMinutes7Days: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.sleepHours = sleepHours
        self.todaySteps = todaySteps
        self.activeKilocalories = activeKilocalories
        self.restingHeartRate = restingHeartRate
        self.sleep7DayAverageHours = sleep7DayAverageHours
        self.sleepDebtHours = sleepDebtHours
        self.latestHRVMs = latestHRVMs
        self.hrv7DayAverageMs = hrv7DayAverageMs
        self.weeklyWorkoutCount = weeklyWorkoutCount
        self.weeklyWorkoutMinutes = weeklyWorkoutMinutes
        self.mindfulMinutes7Days = mindfulMinutes7Days
        self.updatedAt = updatedAt
    }

    var hasAnyData: Bool {
        sleepHours != nil
            || todaySteps != nil
            || activeKilocalories != nil
            || restingHeartRate != nil
            || sleep7DayAverageHours != nil
            || sleepDebtHours != nil
            || latestHRVMs != nil
            || hrv7DayAverageMs != nil
            || weeklyWorkoutCount != nil
            || weeklyWorkoutMinutes != nil
            || mindfulMinutes7Days != nil
    }

    /// True when wearable-grade recovery signals (HRV / resting heart rate / sleep tracking) are present.
    var hasWatchGradeMetrics: Bool {
        latestHRVMs != nil
            || hrv7DayAverageMs != nil
            || restingHeartRate != nil
            || sleep7DayAverageHours != nil
            || sleepHours != nil
    }

    var hrvTrendLabel: String? {
        guard let latest = latestHRVMs, let avg = hrv7DayAverageMs, avg > 0 else {
            return nil
        }
        if latest < avg * 0.85 {
            return "偏低"
        }
        if latest >= avg * 1.08 {
            return "良好"
        }
        return "平稳"
    }

    var compactLine: String {
        var parts: [String] = []
        if let sleep7DayAverageHours, let sleepHours {
            parts.append(String(format: "睡眠 %.1fh（7日均 %.1fh）", sleepHours, sleep7DayAverageHours))
        } else if let sleep7DayAverageHours {
            parts.append(String(format: "7日睡眠均 %.1fh", sleep7DayAverageHours))
        } else if let sleepHours {
            parts.append(String(format: "睡眠 %.1fh", sleepHours))
        }

        if let latestHRVMs {
            let rounded = Int(latestHRVMs.rounded())
            if let trend = hrvTrendLabel, trend == "偏低" {
                parts.append("HRV \(rounded)ms（偏低）")
            } else {
                parts.append("HRV \(rounded)ms")
            }
        }

        if let todaySteps {
            parts.append("\(Self.formatInteger(todaySteps)) 步")
        }

        if parts.count < 3, let count = weeklyWorkoutCount, count > 0 {
            if let mins = weeklyWorkoutMinutes, mins > 0 {
                parts.append("7日运动 \(count) 次（\(mins)m）")
            } else {
                parts.append("7日运动 \(count) 次")
            }
        }

        if parts.count < 3, let activeKilocalories {
            parts.append("\(Self.formatInteger(activeKilocalories)) 千卡")
        }

        if parts.count < 3, latestHRVMs == nil, let restingHeartRate {
            parts.append("静息心率 \(restingHeartRate)")
        }

        if parts.isEmpty, let mindful = mindfulMinutes7Days, mindful > 0 {
            parts.append("7日正念 \(mindful) 分钟")
        }

        return parts.joined(separator: " · ")
    }

    func formattedSummary() -> String {
        guard hasAnyData else { return "" }
        var lines = ["【健康与精力趋势】"]

        var sleepParts: [String] = []
        if let sleepHours {
            sleepParts.append(String(format: "昨夜 %.1f 小时", sleepHours))
        }
        if let sleep7DayAverageHours {
            sleepParts.append(String(format: "近 7 日均值 %.1f 小时", sleep7DayAverageHours))
        }
        if let sleepDebtHours, sleepDebtHours >= 0.5 {
            sleepParts.append(String(format: "累计睡眠债约 %.1f 小时", sleepDebtHours))
        }
        if !sleepParts.isEmpty {
            lines.append("- 睡眠趋势：\(sleepParts.joined(separator: " · "))")
        }

        if let latestHRVMs {
            let latestInt = Int(latestHRVMs.rounded())
            if let avg = hrv7DayAverageMs {
                let avgInt = Int(avg.rounded())
                let trendText = hrvTrendLabel.map { "（较 7 日基线\($0)）" } ?? ""
                lines.append("- 心率变异性（HRV）：最新 \(latestInt) ms · 近 7 日均值 \(avgInt) ms\(trendText)")
            } else {
                lines.append("- 心率变异性（HRV）：近期 \(latestInt) ms")
            }
        } else if let avg = hrv7DayAverageMs {
            lines.append("- 心率变异性（HRV）：近 7 日均值 \(Int(avg.rounded())) ms")
        }

        if let restingHeartRate {
            lines.append("- 近期静息心率：\(restingHeartRate) 次/分")
        }

        var activityParts: [String] = []
        if let todaySteps {
            activityParts.append("\(Self.formatInteger(todaySteps)) 步")
        }
        if let activeKilocalories {
            activityParts.append("活动消耗 \(Self.formatInteger(activeKilocalories)) 千卡")
        }
        if !activityParts.isEmpty {
            lines.append("- 今日活动：\(activityParts.joined(separator: " · "))")
        }

        if let count = weeklyWorkoutCount, count > 0 {
            if let mins = weeklyWorkoutMinutes, mins > 0 {
                lines.append("- 近 7 日体能训练：\(count) 次，共 \(mins) 分钟")
            } else {
                lines.append("- 近 7 日体能训练：\(count) 次")
            }
        }

        if let mindful = mindfulMinutes7Days, mindful > 0 {
            lines.append("- 近 7 日正念放松：\(mindful) 分钟")
        }

        return lines.joined(separator: "\n")
    }

    static func formatInteger(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        formatter.groupingSize = 3
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

// MARK: - Schedule Load Density

struct ScheduleLoadDigest: Equatable, Sendable {
    let meetingMinutesToday: Int
    let backToBackCount: Int
    let longestFreeBlockLabel: String?
    let overdueReminderCount: Int

    init(
        meetingMinutesToday: Int = 0,
        backToBackCount: Int = 0,
        longestFreeBlockLabel: String? = nil,
        overdueReminderCount: Int = 0
    ) {
        self.meetingMinutesToday = max(0, meetingMinutesToday)
        self.backToBackCount = max(0, backToBackCount)
        self.longestFreeBlockLabel = longestFreeBlockLabel
        self.overdueReminderCount = max(0, overdueReminderCount)
    }

    var meetingDurationLabel: String {
        Self.formatDuration(minutes: meetingMinutesToday)
    }

    var loadSummary: String {
        var parts: [String] = []
        if meetingMinutesToday > 0 {
            parts.append("今日会议 \(meetingDurationLabel)")
        } else {
            parts.append("今日暂无定时会议")
        }
        if backToBackCount > 0 {
            parts.append("\(backToBackCount) 组连续衔接")
        }
        if let longestFreeBlockLabel, !longestFreeBlockLabel.isEmpty {
            parts.append("最长空闲 \(longestFreeBlockLabel)")
        }
        if overdueReminderCount > 0 {
            parts.append("\(overdueReminderCount) 项逾期提醒")
        }
        return parts.joined(separator: " · ")
    }

    fileprivate static func formatDuration(minutes: Int) -> String {
        let clamped = max(0, minutes)
        if clamped == 0 { return "0 分钟" }
        let hours = clamped / 60
        let mins = clamped % 60
        if hours > 0 && mins == 0 {
            return "\(hours) 小时"
        }
        if hours > 0 && mins == 30 {
            return "\(hours).5 小时"
        }
        if hours > 0 {
            return "\(hours) 小时 \(mins) 分"
        }
        return "\(mins) 分钟"
    }
}

// MARK: - Contacts Upcoming Birthdays (Gregorian & Lunar)

struct UpcomingBirthdayDigest: Identifiable, Equatable, Sendable {
    let id: String
    let displayName: String
    let organization: String?
    let daysUntil: Int
    let dateLabel: String
    let isLunar: Bool

    init(
        id: String,
        displayName: String,
        organization: String? = nil,
        daysUntil: Int,
        dateLabel: String,
        isLunar: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        let trimmedOrg = organization?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.organization = (trimmedOrg?.isEmpty == false) ? trimmedOrg : nil
        self.daysUntil = max(0, daysUntil)
        self.dateLabel = dateLabel
        self.isLunar = isLunar
    }

    var relativeDayLabel: String {
        switch daysUntil {
        case 0: return "今天"
        case 1: return "明天"
        case 2: return "后天"
        default: return "\(daysUntil) 天后"
        }
    }
}

// MARK: - Ambient Context (Street-Level Place + ~100 m Coordinate, In Memory Only)

/// One location fix. `street` and `coordinate` stay nil when the user turned precise location off.
struct ResolvedPlace: Equatable, Sendable {
    let city: String?
    let street: String?
    let coordinate: String?

    /// Three decimals is roughly 100 m.
    static func coordinateLabel(latitude: Double, longitude: Double) -> String {
        String(format: "%.3f, %.3f", latitude, longitude)
    }

    /// "中国江苏省苏州市姑苏区平家巷11号" → "江苏省苏州市姑苏区平家巷"
    static func streetLevel(_ address: String) -> String? {
        var text = address.replacingOccurrences(of: #"[0-9０-９][0-9０-９\-]*(号|弄|幢|栋|室).*$"#, with: "", options: .regularExpression)
        if text.hasPrefix("中国") { text.removeFirst(2) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

struct AmbientDigest: Equatable, Sendable {
    let cityName: String?
    let street: String?
    let coordinate: String?
    let timeZoneLabel: String
    let isLowPowerMode: Bool

    init(
        cityName: String? = nil,
        street: String? = nil,
        coordinate: String? = nil,
        timeZoneLabel: String = AmbientDigest.currentTimeZoneLabel(),
        isLowPowerMode: Bool = false
    ) {
        let trimmed = cityName?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.cityName = (trimmed?.isEmpty == false) ? trimmed : nil
        self.street = street
        self.coordinate = coordinate
        self.timeZoneLabel = timeZoneLabel
        self.isLowPowerMode = isLowPowerMode
    }

    var compactLabel: String? {
        var parts: [String] = []
        if let cityName, !cityName.isEmpty {
            parts.append(cityName)
        }
        if isLowPowerMode {
            parts.append("低电量")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func currentTimeZoneLabel(for timeZone: TimeZone = .current) -> String {
        let seconds = timeZone.secondsFromGMT()
        let sign = seconds >= 0 ? "+" : "-"
        let absSeconds = abs(seconds)
        let hours = absSeconds / 3600
        let minutes = (absSeconds % 3600) / 60
        if minutes == 0 {
            return "GMT\(sign)\(hours)"
        }
        return String(format: "GMT%@%d:%02d", sign, hours, minutes)
    }
}

// MARK: - Two-Mode Cross-Dimensional Energy & Rhythm Insight

struct EnergyRhythmInsight: Equatable, Sendable {
    let headline: String
    let suggestion: String
    let provenance: String
    let usesWatchMetrics: Bool
}

// MARK: - Today Brief Snapshot

struct TodayBriefSnapshot: Equatable, Sendable {
    let todayEvents: [CalendarEventDigest]
    let tomorrowEvents: [CalendarEventDigest]
    let pendingReminders: [ReminderDigest]
    let health: HealthDigest?
    let scheduleLoad: ScheduleLoadDigest?
    let upcomingBirthdays: [UpcomingBirthdayDigest]
    let ambient: AmbientDigest?
    let updatedAt: Date

    init(
        todayEvents: [CalendarEventDigest] = [],
        tomorrowEvents: [CalendarEventDigest] = [],
        pendingReminders: [ReminderDigest] = [],
        health: HealthDigest? = nil,
        scheduleLoad: ScheduleLoadDigest? = nil,
        upcomingBirthdays: [UpcomingBirthdayDigest] = [],
        ambient: AmbientDigest? = nil,
        updatedAt: Date = Date()
    ) {
        self.todayEvents = todayEvents
        self.tomorrowEvents = tomorrowEvents
        self.pendingReminders = pendingReminders
        self.health = health
        self.scheduleLoad = scheduleLoad
        self.upcomingBirthdays = upcomingBirthdays
        self.ambient = ambient
        self.updatedAt = updatedAt
    }

    var hasAnyData: Bool {
        !todayEvents.isEmpty
            || !tomorrowEvents.isEmpty
            || !pendingReminders.isEmpty
            || hasHealthData
            || !upcomingBirthdays.isEmpty
            || (ambient?.cityName != nil)
    }

    var hasCalendarData: Bool {
        !todayEvents.isEmpty || !tomorrowEvents.isEmpty
    }

    var hasReminderData: Bool {
        !pendingReminders.isEmpty
    }

    var hasHealthData: Bool {
        health?.hasAnyData == true
    }

    var hasBirthdayData: Bool {
        !upcomingBirthdays.isEmpty
    }

    var hasAmbientCity: Bool {
        ambient?.cityName != nil
    }

    var nextUpcomingEvent: CalendarEventDigest? {
        let now = Date()
        let upcomingTimedToday = todayEvents
            .filter { !$0.isAllDay && ($0.endDate > now || $0.startDate >= now) }
            .sorted { $0.startDate < $1.startDate }
        if let firstTimed = upcomingTimedToday.first {
            return firstTimed
        }
        if let firstAllDay = todayEvents.first(where: \.isAllDay) {
            return firstAllDay
        }
        return tomorrowEvents
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate < rhs.startDate
                }
                return lhs.isAllDay && !rhs.isAllDay
            }
            .first
    }

    var compactHeadline: String {
        let todayCount = todayEvents.count
        let tomorrowCount = tomorrowEvents.count
        let reminderCount = pendingReminders.count

        var parts: [String] = []
        if todayCount > 0 {
            parts.append("今日 \(todayCount) 场日程")
        } else if tomorrowCount > 0 {
            parts.append("明日 \(tomorrowCount) 场日程")
        }

        if reminderCount > 0 {
            parts.append("\(reminderCount) 项待办提醒")
        } else if todayCount > 0 && tomorrowCount > 0 {
            parts.append("明日 \(tomorrowCount) 场")
        }

        if let health, health.hasAnyData {
            if parts.isEmpty {
                return health.compactLine
            }
            if let sleepAvg = health.sleep7DayAverageHours {
                parts.append(String(format: "7日睡眠 %.1fh", sleepAvg))
            } else if let sleep = health.sleepHours {
                parts.append(String(format: "睡眠 %.1fh", sleep))
            } else if let steps = health.todaySteps {
                parts.append("\(HealthDigest.formatInteger(steps)) 步")
            } else if let hrv = health.latestHRVMs {
                parts.append("HRV \(Int(hrv.rounded()))ms")
            } else if let rhr = health.restingHeartRate {
                parts.append("静息心率 \(rhr)")
            } else if let kcal = health.activeKilocalories {
                parts.append("\(HealthDigest.formatInteger(kcal)) 千卡")
            }
        } else if let nearestBirthday = upcomingBirthdays.first, parts.count < 3 {
            parts.append("\(nearestBirthday.displayName)\(nearestBirthday.relativeDayLabel)生日")
        }

        if parts.isEmpty, let city = ambient?.cityName {
            return "\(city) · 今明暂无日程与待办"
        }

        if parts.isEmpty {
            return "今明暂无日程与待办提醒"
        }
        return parts.joined(separator: " · ")
    }

    /// Synthesizes a calm, non-preachy daily rhythm judgment across authorized local dimensions.
    /// Automatically adapts between Apple Watch 7-day recovery trends and no-Watch digital rhythm + steps + schedule load.
    @MainActor
    func synthesizedInsight(rhythm: LifeRhythmStore?, now: Date = Date()) -> EnergyRhythmInsight? {
        let usesWatch = health?.hasWatchGradeMetrics == true
        let lateAnchor = rhythm?.lastNightLateAnchor(relativeTo: now)
        let activeFocus = rhythm?.activeFocusName
        let bedtimeLabel = rhythm?.schedule.bedtimeLabel ?? "23:30"

        let effectiveLoad = scheduleLoad ?? (
            (hasCalendarData || hasReminderData)
                ? Self.computeScheduleLoad(
                    todayEvents: todayEvents,
                    pendingReminders: pendingReminders,
                    referenceDate: now
                )
                : nil
        )

        let timedMeetingsCount = todayEvents.filter { !$0.isAllDay }.count
        let meetingMinutes = effectiveLoad?.meetingMinutesToday ?? 0
        let backToBack = effectiveLoad?.backToBackCount ?? 0
        let longestFree = effectiveLoad?.longestFreeBlockLabel
        let overdueCount = effectiveLoad?.overdueReminderCount ?? 0
        let urgentBirthday = upcomingBirthdays.first(where: { $0.daysUntil <= 3 })

        let hasAnySignal = hasAnyData
            || lateAnchor != nil
            || !(activeFocus?.isEmpty ?? true)
        guard hasAnySignal else { return nil }

        let heavySchedule = meetingMinutes >= 150 || timedMeetingsCount >= 3 || backToBack >= 1

        if usesWatch, let health {
            let sleepAvg = health.sleep7DayAverageHours
            let sleepLast = health.sleepHours
            let sleepDebt = health.sleepDebtHours
            let latestHRV = health.latestHRVMs
            let avgHRV = health.hrv7DayAverageMs

            let hrvLow = latestHRV != nil && avgHRV != nil && avgHRV! > 0 && latestHRV! < avgHRV! * 0.85
            let hrvStrong = latestHRV != nil && avgHRV != nil && avgHRV! > 0 && latestHRV! >= avgHRV! * 1.08
            let sleepStrained = (sleepDebt ?? 0) >= 2.0
                || (sleepAvg.map { $0 < 6.7 } ?? false)
                || (sleepLast.map { $0 < 6.2 } ?? false)
            let sleepSolid = (sleepAvg.map { $0 >= 7.2 } ?? false)
                || (sleepLast.map { $0 >= 7.2 } ?? false)

            var anchors: [String] = []
            if let sleepAvg {
                anchors.append(String(format: "7 日睡眠均值 %.1fh", sleepAvg))
            } else if let sleepLast {
                anchors.append(String(format: "昨夜睡眠 %.1fh", sleepLast))
            }
            if let sleepDebt, sleepDebt >= 1.5, anchors.count < 3 {
                anchors.append(String(format: "睡眠债 %.1fh", sleepDebt))
            }
            if hrvLow {
                anchors.append("HRV 偏低")
            } else if hrvStrong {
                anchors.append("HRV 状态良好")
            } else if let latestHRV {
                anchors.append("HRV \(Int(latestHRV.rounded()))ms")
            } else if let rhr = health.restingHeartRate {
                anchors.append("静息心率 \(rhr)")
            }
            if timedMeetingsCount > 0 {
                anchors.append("今日 \(timedMeetingsCount) 场会")
            } else if overdueCount > 0 {
                anchors.append("\(overdueCount) 项逾期提醒")
            }

            let provenance = "依据：" + anchors.prefix(3).joined(separator: " · ")

            if (sleepStrained || hrvLow) && heavySchedule {
                let suggestion: String
                if let longestFree {
                    suggestion = "先把最需要思考的 1 件事放进 \(longestFree)，会议间留 10 分钟呼吸缓冲，今晚尽量在 \(bedtimeLabel) 前收口。"
                } else {
                    suggestion = "会议较密且近期恢复偏低，建议推迟非核心事务，会间留出喘息空档，晚间早些收尾。"
                }
                return EnergyRhythmInsight(
                    headline: "近期精力偏紧、今日会程较密，适合守住核心、主动减负",
                    suggestion: suggestion,
                    provenance: provenance,
                    usesWatchMetrics: true
                )
            }

            if sleepStrained || hrvLow {
                let suggestion: String
                if let longestFree {
                    suggestion = "利用 \(longestFree) 专注收口 1 件最重要的事，其余零散事务轻量处理，晚上给自己多留恢复时间。"
                } else {
                    suggestion = "今天不必把空档填满，稳稳推进 1 件主线任务，晚间按 \(bedtimeLabel) 收口有助于补回状态。"
                }
                return EnergyRhythmInsight(
                    headline: "恢复指标略有承压，今天日程相对宽松，正好顺势修复节奏",
                    suggestion: suggestion,
                    provenance: provenance,
                    usesWatchMetrics: true
                )
            }

            if heavySchedule {
                let suggestion: String
                if let longestFree {
                    suggestion = "将高难度输出锁定在 \(longestFree)，其余沟通与跟进集中在会议前后顺手清掉。"
                } else {
                    suggestion = "日程衔接偏紧，提前写好每场会议的 1 个关键决策点，能大幅减少上下文切换消耗。"
                }
                return EnergyRhythmInsight(
                    headline: (sleepSolid || hrvStrong)
                        ? "身体恢复稳健，今天会议偏密，适合集中守住整块窗口"
                        : "精力基线平稳，今天日程偏紧凑，宜先定主次再推进",
                    suggestion: suggestion,
                    provenance: provenance,
                    usesWatchMetrics: true
                )
            }

            let suggestion: String
            if let longestFree {
                suggestion = "建议在 \(longestFree) 先攻克最难的 1 件深度任务，完成后再处理零散待办。"
            } else if overdueCount > 0 {
                suggestion = "先用 15 分钟把 \(overdueCount) 项逾期提醒理顺，再专心推进今日重点。"
            } else if let urgentBirthday {
                suggestion = "日程空间很充裕，顺手留意\(urgentBirthday.displayName)\(urgentBirthday.relativeDayLabel)的生日（\(urgentBirthday.dateLabel)）。"
            } else {
                suggestion = "节奏从容，选定今天最想推进的 1–2 个目标稳步完成即可。"
            }
            return EnergyRhythmInsight(
                headline: "精力基线平稳，今天很适合推进整块深度工作",
                suggestion: suggestion,
                provenance: provenance,
                usesWatchMetrics: true
            )
        } else {
            // No-Watch Mode: strictly grounded in digital rhythm anchor + iPhone steps + schedule load + focus/birthdays.
            var anchors: [String] = []
            if let lateAnchor {
                anchors.append("昨晚 \(CalendarEventDigest.formatTime(lateAnchor.timestamp)) 晚睡锚点")
            }
            if let steps = health?.todaySteps {
                anchors.append("今日 \(HealthDigest.formatInteger(steps)) 步")
            }
            if timedMeetingsCount > 0 {
                anchors.append("今日 \(timedMeetingsCount) 场会")
            } else if overdueCount > 0 {
                anchors.append("\(overdueCount) 项逾期提醒")
            }
            if let activeFocus, !activeFocus.isEmpty, anchors.count < 3 {
                anchors.append("专注：\(activeFocus)")
            }
            if let urgentBirthday, anchors.count < 3 {
                anchors.append("\(urgentBirthday.displayName)\(urgentBirthday.relativeDayLabel)生日")
            }
            if anchors.isEmpty {
                if !todayEvents.isEmpty {
                    anchors.append("今日 \(todayEvents.count) 项日程")
                } else if !pendingReminders.isEmpty {
                    anchors.append("\(pendingReminders.count) 项待办提醒")
                } else if let city = ambient?.cityName {
                    anchors.append("\(city) · \(ambient?.timeZoneLabel ?? "")")
                }
            }

            let provenance = "依据：" + anchors.prefix(3).joined(separator: " · ")

            if let lateAnchor {
                let lateText = lateAnchor.minutesPastBedtime >= 15
                    ? "比目标晚了 \(ScheduleLoadDigest.formatDuration(minutes: lateAnchor.minutesPastBedtime))"
                    : "在 \(CalendarEventDigest.formatTime(lateAnchor.timestamp)) 仍在活跃"

                if heavySchedule {
                    let suggestion: String
                    if let longestFree {
                        suggestion = "优先把关键产出放在 \(longestFree)，非紧急事项量力延后，今晚尽量在 \(bedtimeLabel) 前停屏收口。"
                    } else {
                        suggestion = "先盯住最核心的 1–2 件事，会议间隙起身活动一下，晚上早些收尾拉回节律。"
                    }
                    return EnergyRhythmInsight(
                        headline: "昨晚\(lateText)，今天会程偏密，建议先保核心节奏",
                        suggestion: suggestion,
                        provenance: provenance,
                        usesWatchMetrics: false
                    )
                } else {
                    let suggestion: String
                    if let longestFree {
                        suggestion = "上午不必急着硬冲，用 \(longestFree) 专注做好 1 件要事；午后走动十来分钟会更清醒。"
                    } else {
                        suggestion = "今天按轻重挑 1–2 件事做透即可，傍晚提前收口把作息拉回 \(bedtimeLabel)。"
                    }
                    return EnergyRhythmInsight(
                        headline: "昨晚\(lateText)，今天适合先轻启动、再稳步推进",
                        suggestion: suggestion,
                        provenance: provenance,
                        usesWatchMetrics: false
                    )
                }
            }

            if heavySchedule {
                let suggestion: String
                if let longestFree {
                    suggestion = "把需要专注的事项锁定在 \(longestFree)，零散沟通留到会议前后统一处理。"
                } else {
                    suggestion = "会议间碎片时段较多，建议把待办拆成 15 分钟内可收口的小步穿插完成。"
                }
                return EnergyRhythmInsight(
                    headline: "今天日程衔接较紧，适合提前护住最长的专注空档",
                    suggestion: suggestion,
                    provenance: provenance,
                    usesWatchMetrics: false
                )
            }

            if overdueCount > 0 {
                let suggestion: String
                if let longestFree {
                    suggestion = "先花 15 分钟清理 \(overdueCount) 项逾期提醒，再把 \(longestFree) 留给今天最要紧的主线。"
                } else {
                    suggestion = "先顺手清掉 \(overdueCount) 项逾期提醒，轻装推进今天的主要安排。"
                }
                return EnergyRhythmInsight(
                    headline: "今日节奏相对从容，适合先清掉积压待办再推进主线",
                    suggestion: suggestion,
                    provenance: provenance,
                    usesWatchMetrics: false
                )
            }

            if let urgentBirthday {
                return EnergyRhythmInsight(
                    headline: "今天日程较宽松，顺手留意近期亲友的重要日子",
                    suggestion: "\(urgentBirthday.displayName)的生日在\(urgentBirthday.relativeDayLabel)（\(urgentBirthday.dateLabel)），趁从容时准备一句问候或小安排吧。",
                    provenance: provenance,
                    usesWatchMetrics: false
                )
            }

            let suggestion: String
            if let longestFree {
                suggestion = "可围绕 \(longestFree) 推进今天最想完成的一件事，其余保持轻松留白。"
            } else {
                suggestion = "节奏比较舒展，需要随时语音交代或晚间复盘都可以直接告诉我。"
            }
            return EnergyRhythmInsight(
                headline: "今日安排比较从容，适合按自己的节奏推进整块事项",
                suggestion: suggestion,
                provenance: provenance,
                usesWatchMetrics: false
            )
        }
    }

    /// Desensitized calendar-only lines (today + tomorrow).
    func formattedCalendarSummary(maxToday: Int = 8, maxTomorrow: Int = 6) -> String {
        var blocks: [String] = []

        if !todayEvents.isEmpty {
            var lines = ["【今日日程】"]
            for event in todayEvents.prefix(maxToday) {
                lines.append("- \(event.timeLabel) \(Self.cleanInline(event.title))")
            }
            if todayEvents.count > maxToday {
                lines.append("- … 其余 \(todayEvents.count - maxToday) 场已省略")
            }
            blocks.append(lines.joined(separator: "\n"))
        }

        if !tomorrowEvents.isEmpty {
            var lines = ["【明日日程】"]
            for event in tomorrowEvents.prefix(maxTomorrow) {
                lines.append("- \(event.timeLabel) \(Self.cleanInline(event.title))")
            }
            if tomorrowEvents.count > maxTomorrow {
                lines.append("- … 其余 \(tomorrowEvents.count - maxTomorrow) 场已省略")
            }
            blocks.append(lines.joined(separator: "\n"))
        }

        return blocks.joined(separator: "\n")
    }

    /// Desensitized schedule density summary line.
    func formattedScheduleLoadSummary() -> String {
        guard let scheduleLoad else { return "" }
        return "【日程负荷】\n- \(scheduleLoad.loadSummary)"
    }

    /// Desensitized reminders-only lines.
    func formattedRemindersSummary(maxItems: Int = 10) -> String {
        guard !pendingReminders.isEmpty else { return "" }
        var lines = ["【待办提醒】"]
        for item in pendingReminders.prefix(maxItems) {
            let prefix = item.isHighPriority ? "[重要] " : ""
            let title = Self.cleanInline(item.title)
            if let due = item.dueLabel(relativeTo: Date()) {
                lines.append("- \(prefix)\(title)（\(due)）")
            } else {
                lines.append("- \(prefix)\(title)")
            }
        }
        if pendingReminders.count > maxItems {
            lines.append("- … 其余 \(pendingReminders.count - maxItems) 项已省略")
        }
        return lines.joined(separator: "\n")
    }

    /// Desensitized on-device HealthKit digest lines.
    func formattedHealthSummary() -> String {
        health?.formattedSummary() ?? ""
    }

    /// Desensitized upcoming Gregorian & Lunar birthdays within the next 30 days.
    func formattedBirthdaysSummary(maxItems: Int = 6) -> String {
        guard !upcomingBirthdays.isEmpty else { return "" }
        var lines = ["【近期亲友生日】"]
        for item in upcomingBirthdays.prefix(maxItems) {
            let orgSuffix = item.organization.map { "（\($0)）" } ?? ""
            lines.append("- \(item.displayName)\(orgSuffix)：\(item.relativeDayLabel) · \(item.dateLabel)")
        }
        if upcomingBirthdays.count > maxItems {
            lines.append("- … 其余 \(upcomingBirthdays.count - maxItems) 位已省略")
        }
        return lines.joined(separator: "\n")
    }

    /// Place & device ambient line; street and ~100 m coordinate only when precise location is on.
    func formattedAmbientSummary(activeFocusName: String? = nil) -> String {
        var parts: [String] = []
        if let ambient {
            if let street = ambient.street {
                parts.append("所在位置：\(street)（\(ambient.timeZoneLabel)）")
            } else if let city = ambient.cityName {
                parts.append("所在城市：\(city)（\(ambient.timeZoneLabel)）")
            }
            if let coordinate = ambient.coordinate {
                parts.append("坐标约 \(coordinate)")
            }
            if ambient.isLowPowerMode {
                parts.append("设备处于低电量模式")
            }
        }
        if let focus = activeFocusName?.trimmingCharacters(in: .whitespacesAndNewlines), !focus.isEmpty {
            parts.append("当前专注：\(focus)")
        }
        guard !parts.isEmpty else { return "" }
        return "【当下情境】\n- " + parts.joined(separator: " · ")
    }

    /// Clean, desensitized Chinese factual summary for WYSIWYG preview and message attachment.
    func formattedSummary() -> String {
        let sections = [
            formattedAmbientSummary(),
            formattedCalendarSummary(),
            formattedScheduleLoadSummary(),
            formattedRemindersSummary(),
            formattedHealthSummary(),
            formattedBirthdaysSummary()
        ].filter { !$0.isEmpty }
        return sections.joined(separator: "\n")
    }

    /// Full panoramic desensitized summary incorporating LifeRhythmStore signals & synthesized insight.
    @MainActor
    func formattedPanoramicSummary(rhythm: LifeRhythmStore?, now: Date = Date()) -> String {
        var sections: [String] = []

        let ambientText = formattedAmbientSummary(activeFocusName: rhythm?.activeFocusName)
        if !ambientText.isEmpty {
            sections.append(ambientText)
        }

        if let insight = synthesizedInsight(rhythm: rhythm, now: now) {
            sections.append(
                """
                【精力与节奏参考】
                - 节奏判断：\(insight.headline)
                - 行动建议：\(insight.suggestion)
                - \(insight.provenance)
                """
            )
        }

        let calendarText = formattedCalendarSummary()
        if !calendarText.isEmpty {
            sections.append(calendarText)
        }

        let loadText = formattedScheduleLoadSummary()
        if !loadText.isEmpty {
            sections.append(loadText)
        }

        let remindersText = formattedRemindersSummary()
        if !remindersText.isEmpty {
            sections.append(remindersText)
        }

        let healthText = formattedHealthSummary()
        if !healthText.isEmpty {
            sections.append(healthText)
        }

        if let rhythmText = rhythm?.formattedRhythmSummary(relativeTo: now), !rhythmText.isEmpty {
            sections.append(rhythmText)
        }

        let birthdaysText = formattedBirthdaysSummary()
        if !birthdaysText.isEmpty {
            sections.append(birthdaysText)
        }

        return sections.joined(separator: "\n")
    }

    /// Builds a transparent, real "Morning Brief" prompt sent to Hermes (backward-compatible 1.1.0 overload).
    func morningBriefPrompt(preferencesSnippet: String?) -> String {
        let leadPrompt: String
        let sectionTitle: String
        if hasHealthData {
            leadPrompt = "请结合我本机真实的日程、待办提醒与健康摘要，为我整理一份简洁清晰的「今日晨报」：梳理今天的时间节奏、标出最值得优先推进的 2–3 件事、结合近期睡眠与身体趋势给出安排建议，以及需要提前准备的事项。"
            sectionTitle = "[本机脱敏日程、提醒与健康摘要]"
        } else {
            leadPrompt = "请结合我本机真实的日程与待办提醒，为我整理一份简洁清晰的「今日晨报」：梳理今天的时间节奏、标出最值得优先推进的 2–3 件事，以及需要提前准备的事项。"
            sectionTitle = "[本机脱敏日程与提醒]"
        }

        var sections: [String] = [leadPrompt]

        let summary = formattedSummary()
        if !summary.isEmpty {
            sections.append("\(sectionTitle)\n\(summary)")
        }

        if let prefs = preferencesSnippet?.trimmingCharacters(in: .whitespacesAndNewlines),
           !prefs.isEmpty {
            sections.append("[我的个人偏好]\n\(prefs)")
        }

        return sections.joined(separator: "\n\n")
    }

    /// Builds a panoramic 1.2.0 "Morning Brief" prompt integrating life rhythm, 7-day trends, load, and birthdays.
    @MainActor
    func morningBriefPrompt(preferencesSnippet: String?, rhythm: LifeRhythmStore?) -> String {
        let leadPrompt = "请结合我本机真实的全景上下文，为我生成一份 30 秒可读完的「今日晨报」：1）用一句话点出今天的精力与时间节奏；2）只列出最值得优先推进的 2–3 件事（宁缺毋滥，不凑废话）；3）若存在近期亲友生日、逾期提醒或需提前准备的事项顺手提醒；语气温暖克制、不讲大道理。"

        var sections: [String] = [leadPrompt]

        let summary = formattedPanoramicSummary(rhythm: rhythm)
        if !summary.isEmpty {
            sections.append("[本机脱敏全景上下文]\n\(summary)")
        }

        if let prefs = preferencesSnippet?.trimmingCharacters(in: .whitespacesAndNewlines),
           !prefs.isEmpty {
            sections.append("[我的个人偏好]\n\(prefs)")
        }

        return sections.joined(separator: "\n\n")
    }

    /// Builds a gentle "60-second Evening Brain Unload" prompt combining voice/text dump with real day context.
    @MainActor
    func eveningUnloadPrompt(
        transcript: String,
        preferencesSnippet: String?,
        rhythm: LifeRhythmStore?
    ) -> String {
        let cleanedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let bedtimeHint = rhythm.map { "（我的目标就寝时间是 \($0.schedule.bedtimeLabel)）" } ?? ""

        let leadPrompt = """
        下面是我刚口述的「晚间脑力卸载」\(bedtimeHint)。请你像一位冷静贴心的私人秘书帮我轻巧收尾：
        1. 用 2–3 句话帮我理清今天已经推进的事情并收住思绪（不评判、不说教）；
        2. 把口述中未完成的事与本机未闭环待办/明日日程对齐，整理成精简的「明日结转清单」；
        3. 只为明天定下「1 个最关键的推进锚点」，再给一句温和的晚间收口建议。
        """

        var sections: [String] = [leadPrompt]

        if !cleanedTranscript.isEmpty {
            sections.append("[我的晚间口述]\n\(cleanedTranscript)")
        }

        let summary = formattedPanoramicSummary(rhythm: rhythm)
        if !summary.isEmpty {
            sections.append("[本机今明上下文参考]\n\(summary)")
        }

        if let prefs = preferencesSnippet?.trimmingCharacters(in: .whitespacesAndNewlines),
           !prefs.isEmpty {
            sections.append("[我的个人偏好]\n\(prefs)")
        }

        return sections.joined(separator: "\n\n")
    }

    /// Pure computation of today's schedule load (meeting duration, back-to-back segments, longest free block, overdue count).
    static func computeScheduleLoad(
        todayEvents: [CalendarEventDigest],
        pendingReminders: [ReminderDigest],
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> ScheduleLoadDigest {
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(86_400)

        // Timed events clamped to today.
        let timedIntervals: [(start: Date, end: Date)] = todayEvents.compactMap { event in
            guard !event.isAllDay else { return nil }
            let clampedStart = max(event.startDate, startOfToday)
            let clampedEnd = min(event.endDate, endOfToday)
            guard clampedEnd > clampedStart else { return nil }
            return (clampedStart, clampedEnd)
        }.sorted { $0.start < $1.start }

        // Back-to-back count: adjacent timed meetings with gap <= 15 minutes.
        var backToBackCount = 0
        if timedIntervals.count >= 2 {
            for index in 1..<timedIntervals.count {
                let prev = timedIntervals[index - 1]
                let current = timedIntervals[index]
                let gap = current.start.timeIntervalSince(prev.end)
                if gap <= 15 * 60 {
                    backToBackCount += 1
                }
            }
        }

        // Merge overlapping intervals for accurate total meeting minutes.
        var merged: [(start: Date, end: Date)] = []
        for interval in timedIntervals {
            if var last = merged.last, interval.start <= last.end {
                last.end = max(last.end, interval.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(interval)
            }
        }

        let totalMeetingSeconds = merged.reduce(0.0) { partial, interval in
            partial + interval.end.timeIntervalSince(interval.start)
        }
        let meetingMinutes = Int((totalMeetingSeconds / 60.0).rounded())

        // Longest free block in active workday window [max(09:00, roundedNow), 19:00] (>= 45 min).
        let workStart = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: startOfToday)
            ?? startOfToday.addingTimeInterval(9 * 3600)
        let workEnd = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: startOfToday)
            ?? startOfToday.addingTimeInterval(19 * 3600)

        let roundedNow = Self.ceilToQuarterHour(referenceDate, calendar: calendar)
        let searchStart = max(workStart, min(roundedNow, workEnd))

        var longestFreeLabel: String? = nil
        if workEnd.timeIntervalSince(searchStart) >= 45 * 60 {
            var busyInWindow: [(start: Date, end: Date)] = []
            for interval in merged {
                let clampedStart = max(interval.start, searchStart)
                let clampedEnd = min(interval.end, workEnd)
                if clampedEnd > clampedStart {
                    busyInWindow.append((clampedStart, clampedEnd))
                }
            }

            var cursor = searchStart
            var bestFree: (start: Date, end: Date, duration: TimeInterval)? = nil

            for busy in busyInWindow {
                if busy.start > cursor {
                    let duration = busy.start.timeIntervalSince(cursor)
                    if duration >= 45 * 60, (bestFree == nil || duration > bestFree!.duration) {
                        bestFree = (cursor, busy.start, duration)
                    }
                }
                cursor = max(cursor, busy.end)
            }

            if workEnd > cursor {
                let duration = workEnd.timeIntervalSince(cursor)
                if duration >= 45 * 60, (bestFree == nil || duration > bestFree!.duration) {
                    bestFree = (cursor, workEnd, duration)
                }
            }

            if let bestFree {
                let mins = Int((bestFree.duration / 60.0).rounded())
                let startText = CalendarEventDigest.formatTime(bestFree.start)
                let endText = CalendarEventDigest.formatTime(bestFree.end)
                longestFreeLabel = "\(startText)–\(endText)（\(ScheduleLoadDigest.formatDuration(minutes: mins))）"
            }
        }

        let overdueCount = pendingReminders.filter { item in
            guard let dueDate = item.dueDate else { return false }
            return dueDate < startOfToday
        }.count

        return ScheduleLoadDigest(
            meetingMinutesToday: meetingMinutes,
            backToBackCount: backToBackCount,
            longestFreeBlockLabel: longestFreeLabel,
            overdueReminderCount: overdueCount
        )
    }

    private static func ceilToQuarterHour(_ date: Date, calendar: Calendar) -> Date {
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        guard let minute = comps.minute else { return date }
        let remainder = minute % 15
        if remainder == 0 {
            return calendar.date(from: comps) ?? date
        }
        let addMinutes = 15 - remainder
        let base = calendar.date(from: comps) ?? date
        return calendar.date(byAdding: .minute, value: addMinutes, to: base) ?? date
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
}

// MARK: - Local Context Bridge (Opt-In EventKit + HealthKit + Contacts + Coarse Location + Notifications)

@MainActor
final class LocalContextBridge: ObservableObject {
    @Published private(set) var calendarAccess: BridgeAccessState
    @Published private(set) var remindersAccess: BridgeAccessState
    @Published private(set) var healthAccess: BridgeAccessState
    @Published private(set) var healthErrorHint: String = ""
    @Published private(set) var notificationAccess: BridgeAccessState
    @Published private(set) var contactsAccess: BridgeAccessState
    @Published private(set) var locationAccess: BridgeAccessState
    @Published private(set) var snapshot: TodayBriefSnapshot?
    @Published private(set) var isRefreshing: Bool = false
    private var needsRefresh = false
    private var reminderRevision: UInt64 = 0

    let inMemory: Bool

    private var worker: EventKitBridgeWorker?
    private var contactsWorker: ContactsBridgeWorker?
    private var locationWorker: LocationBridgeWorker?
    #if os(iOS)
    private var healthWorker: HealthKitBridgeWorker?
    #endif
    private var asyncStatusTask: Task<Void, Never>?

    init(inMemory: Bool = false) {
        self.inMemory = inMemory
        if inMemory {
            self.calendarAccess = .notDetermined
            self.remindersAccess = .notDetermined
            self.healthAccess = .notDetermined
            self.notificationAccess = .notDetermined
            self.contactsAccess = .notDetermined
            self.locationAccess = .notDetermined
            self.snapshot = nil
        } else {
            self.calendarAccess = Self.authorizationState(for: .event)
            self.remindersAccess = Self.authorizationState(for: .reminder)
            #if os(iOS)
            self.healthAccess = HKHealthStore.isHealthDataAvailable() ? .notDetermined : .unavailable
            #else
            self.healthAccess = .unavailable
            #endif
            self.notificationAccess = Self.supportsUserNotifications ? .notDetermined : .unavailable
            self.contactsAccess = Self.contactsAuthorizationState()
            let locWorker = LocationBridgeWorker()
            self.locationWorker = locWorker
            self.locationAccess = locWorker.authorizationState
            self.snapshot = nil

            scheduleAsyncStatusRefresh()
        }
    }

    var hasAnyAuthorization: Bool {
        calendarAccess == .authorized
            || remindersAccess == .authorized
            || healthAccess == .authorized
            || contactsAccess == .authorized
            || locationAccess == .authorized
    }

    var authorizedDimensionCount: Int {
        var count = 0
        if calendarAccess == .authorized { count += 1 }
        if remindersAccess == .authorized { count += 1 }
        if healthAccess == .authorized { count += 1 }
        if contactsAccess == .authorized { count += 1 }
        if locationAccess == .authorized { count += 1 }
        return count
    }

    /// Concise single-line connection summary suitable for Settings rows.
    var statusSummaryLabel: String {
        var active: [String] = []
        if calendarAccess == .authorized {
            active.append("日历")
        }
        if remindersAccess == .authorized {
            active.append("提醒")
        }
        if healthAccess == .authorized {
            active.append("健康")
        }
        if contactsAccess == .authorized {
            active.append("通讯录")
        }
        if locationAccess == .authorized {
            active.append("城市")
        }
        if active.isEmpty {
            return "未开启"
        }
        if active.count >= 4 {
            return "已开启 \(active.count) 项端侧能力"
        }
        return active.joined(separator: " · ")
    }

    func refreshStatusOnly() {
        guard !inMemory else { return }
        calendarAccess = Self.authorizationState(for: .event)
        remindersAccess = Self.authorizationState(for: .reminder)
        contactsAccess = Self.contactsAuthorizationState()
        locationAccess = resolveLocationWorker().authorizationState
        #if !os(iOS)
        healthAccess = .unavailable
        #endif
        if !hasAnyAuthorization {
            snapshot = nil
        }
        scheduleAsyncStatusRefresh()
    }

    func refreshAllStatuses() async {
        guard !inMemory else { return }
        calendarAccess = Self.authorizationState(for: .event)
        remindersAccess = Self.authorizationState(for: .reminder)
        contactsAccess = Self.contactsAuthorizationState()
        locationAccess = resolveLocationWorker().authorizationState
        await refreshAsyncAuthorizationStates()
        if !hasAnyAuthorization {
            snapshot = nil
        }
    }

    func requestCalendarAccess() async {
        guard !inMemory else { return }
        let worker = resolveWorker()
        _ = await worker.requestCalendarAccess()
        calendarAccess = Self.authorizationState(for: .event)
        remindersAccess = Self.authorizationState(for: .reminder)
        if calendarAccess == .authorized {
            await refreshSnapshot()
        } else if !hasAnyAuthorization {
            snapshot = nil
        }
    }

    func requestRemindersAccess() async {
        guard !inMemory else { return }
        let worker = resolveWorker()
        _ = await worker.requestRemindersAccess()
        calendarAccess = Self.authorizationState(for: .event)
        remindersAccess = Self.authorizationState(for: .reminder)
        if remindersAccess == .authorized {
            await refreshSnapshot()
        } else if !hasAnyAuthorization {
            snapshot = nil
        }
    }

    func requestHealthAccess() async {
        guard !inMemory else { return }
        #if os(iOS)
        guard HKHealthStore.isHealthDataAvailable() else {
            healthAccess = .unavailable
            healthErrorHint = "当前设备不支持 Apple 健康数据读取。"
            return
        }
        guard Bundle.main.object(forInfoDictionaryKey: "NSHealthShareUsageDescription") != nil else {
            healthErrorHint = "当前构建缺少 Apple 健康隐私说明配置，暂无法请求权限。"
            return
        }

        let worker = resolveHealthWorker()
        let result = await worker.requestReadAuthorization()
        switch result {
        case .authorized:
            healthErrorHint = ""
            healthAccess = .authorized
            await refreshSnapshot()
        case .unavailable(let hint):
            healthAccess = .unavailable
            healthErrorHint = hint
        case .denied(let hint):
            healthAccess = .denied
            healthErrorHint = hint
        case .failed(let hint):
            // Keep non-fatal & retryable so missing entitlement on re-signed builds never crashes.
            healthAccess = .notDetermined
            healthErrorHint = hint
        }
        #else
        healthAccess = .unavailable
        healthErrorHint = "Apple 健康仅在 iPhone / iPad 上可用。"
        #endif
    }

    func requestContactsAccess() async {
        guard !inMemory else { return }
        guard Bundle.main.object(forInfoDictionaryKey: "NSContactsUsageDescription") != nil else {
            contactsAccess = .unavailable
            return
        }
        let worker = resolveContactsWorker()
        _ = await worker.requestAccess()
        contactsAccess = Self.contactsAuthorizationState()
        if contactsAccess == .authorized {
            await refreshSnapshot()
        } else if !hasAnyAuthorization {
            snapshot = nil
        }
    }

    func requestLocationAccess() async {
        guard !inMemory else { return }
        guard Bundle.main.object(forInfoDictionaryKey: "NSLocationWhenInUseUsageDescription") != nil else {
            locationAccess = .unavailable
            return
        }
        let worker = resolveLocationWorker()
        locationAccess = await worker.requestWhenInUseAuthorization()
        if locationAccess == .authorized {
            await refreshSnapshot()
        } else if !hasAnyAuthorization {
            snapshot = nil
        }
    }

    func requestNotificationAccess() async {
        guard !inMemory else { return }
        guard Self.supportsUserNotifications else {
            notificationAccess = .unavailable
            return
        }
        do {
            _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            // Non-fatal: always reconcile against real system notification settings below.
        }
        await refreshNotificationAuthorizationStatus()
    }

    func refreshSnapshot() async {
        guard !inMemory else { return }
        calendarAccess = Self.authorizationState(for: .event)
        remindersAccess = Self.authorizationState(for: .reminder)
        contactsAccess = Self.contactsAuthorizationState()
        locationAccess = resolveLocationWorker().authorizationState
        await refreshAsyncAuthorizationStates()

        let includeCalendar = calendarAccess == .authorized
        let includeReminders = remindersAccess == .authorized
        let includeHealth = healthAccess == .authorized
        let includeContacts = contactsAccess == .authorized
        let includeLocation = locationAccess == .authorized

        guard !isRefreshing else {
            needsRefresh = true
            return
        }

        guard includeCalendar || includeReminders || includeHealth || includeContacts || includeLocation else {
            snapshot = nil
            return
        }

        isRefreshing = true
        let capturedReminderRevision = reminderRevision
        defer {
            let shouldRefreshAgain = needsRefresh || reminderRevision != capturedReminderRevision
            needsRefresh = false
            isRefreshing = false
            if shouldRefreshAgain {
                Task { @MainActor [weak self] in
                    await self?.refreshSnapshot()
                }
            }
        }

        let now = Date()

        var todayEvents: [CalendarEventDigest] = []
        var tomorrowEvents: [CalendarEventDigest] = []
        var pendingReminders: [ReminderDigest] = []
        var healthDigest: HealthDigest? = nil
        var upcomingBirthdays: [UpcomingBirthdayDigest] = []
        var place: ResolvedPlace? = nil

        if includeCalendar || includeReminders {
            let ekWorker = resolveWorker()
            let ekSnapshot = await ekWorker.fetchSnapshot(
                includeCalendar: includeCalendar,
                includeReminders: includeReminders
            )
            todayEvents = ekSnapshot.todayEvents
            tomorrowEvents = ekSnapshot.tomorrowEvents
            pendingReminders = ekSnapshot.pendingReminders
        }

        #if os(iOS)
        if includeHealth {
            let hkWorker = resolveHealthWorker()
            let outcome = await hkWorker.fetchDigest(referenceDate: now)
            healthDigest = outcome.digest
            if let hint = outcome.errorHint {
                healthErrorHint = hint
            } else {
                healthErrorHint = ""
            }
        }
        #endif

        if includeContacts {
            let cWorker = resolveContactsWorker()
            upcomingBirthdays = await cWorker.fetchUpcomingBirthdays(referenceDate: now, withinDays: 30)
        }

        if includeLocation {
            let locWorker = resolveLocationWorker()
            place = await locWorker.fetchPlace()
        }

        let scheduleLoad: ScheduleLoadDigest? = (includeCalendar || includeReminders)
            ? TodayBriefSnapshot.computeScheduleLoad(
                todayEvents: todayEvents,
                pendingReminders: pendingReminders,
                referenceDate: now
            )
            : nil

        let isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let ambientDigest: AmbientDigest? = (place != nil || isLowPower || includeLocation)
            ? AmbientDigest(
                cityName: place?.city,
                street: place?.street,
                coordinate: place?.coordinate,
                timeZoneLabel: AmbientDigest.currentTimeZoneLabel(),
                isLowPowerMode: isLowPower
            )
            : nil

        calendarAccess = Self.authorizationState(for: .event)
        remindersAccess = Self.authorizationState(for: .reminder)
        contactsAccess = Self.contactsAuthorizationState()
        locationAccess = resolveLocationWorker().authorizationState

        guard reminderRevision == capturedReminderRevision else { return }
        if hasAnyAuthorization {
            snapshot = TodayBriefSnapshot(
                todayEvents: todayEvents,
                tomorrowEvents: tomorrowEvents,
                pendingReminders: pendingReminders,
                health: healthDigest,
                scheduleLoad: scheduleLoad,
                upcomingBirthdays: upcomingBirthdays,
                ambient: ambientDigest,
                updatedAt: now
            )
        } else {
            snapshot = nil
        }
    }

    /// Marks an Apple Reminder as completed or incomplete, synchronizing bidirectionally with EventKit
    /// (or updating the in-memory preview snapshot when `inMemory == true`).
    @discardableResult
    func setReminderCompleted(_ item: ReminderDigest, completed: Bool) async -> Bool {
        if inMemory {
            applyReminderCompletionLocally(item, completed: completed)
            return true
        }

        remindersAccess = Self.authorizationState(for: .reminder)
        guard remindersAccess == .authorized else {
            return false
        }

        let previousSnapshot = snapshot
        let existedBefore = previousSnapshot?.pendingReminders.contains(where: { $0.id == item.id }) ?? false

        // Optimistically update in-memory snapshot for immediate 0ms UI response.
        reminderRevision &+= 1
        applyReminderCompletionLocally(item, completed: completed)
        let optimisticSnapshot = snapshot

        let succeeded = await resolveWorker().setReminderCompleted(
            identifier: item.id,
            completed: completed
        )

        if !succeeded {
            if snapshot == optimisticSnapshot {
                snapshot = previousSnapshot
            } else if completed && existedBefore {
                applyReminderCompletionLocally(item, completed: false)
            } else if !completed && !existedBefore {
                applyReminderCompletionLocally(item, completed: true)
            }
        }
        return succeeded
    }

    enum ReminderCompleteOutcome: Equatable, Sendable {
        case completed(ReminderDigest)
        case notFound
        case noPermission
        case failed
    }

    enum ReminderCreateOutcome: Equatable, Sendable {
        case created(ReminderDigest)
        case noPermission
        case failed
    }

    /// Re-fetches current incomplete reminders (without prompting for permission), matches `title`,
    /// and completes the unique match via `setReminderCompleted`.
    func completeReminder(matchingTitle title: String) async -> ReminderCompleteOutcome {
        let candidates: [ReminderDigest]
        if inMemory {
            guard remindersAccess == .authorized else {
                return .noPermission
            }
            candidates = snapshot?.pendingReminders ?? []
        } else {
            remindersAccess = Self.authorizationState(for: .reminder)
            guard remindersAccess == .authorized else {
                return .noPermission
            }
            let fresh = await resolveWorker().fetchCurrentIncompleteReminders()
            replacePendingRemindersLocally(fresh)
            candidates = fresh
        }

        guard let matched = AssistantActions.matchReminder(
            title: title,
            in: candidates.map(ReminderActionItem.init)
        ),
        let digest = candidates.first(where: { $0.id == matched.id }) else {
            return .notFound
        }

        let ok = await setReminderCompleted(digest, completed: true)
        return ok ? .completed(digest) : .failed
    }

    enum ReminderDeleteOutcome: Equatable, Sendable {
        case deleted
        case notFound
        case noPermission
        case failed
    }

    /// Re-fetches incomplete reminders, matches `title`, and removes the unique match.
    func deleteReminder(matchingTitle title: String) async -> ReminderDeleteOutcome {
        let candidates: [ReminderDigest]
        if inMemory {
            guard remindersAccess == .authorized else { return .noPermission }
            candidates = snapshot?.pendingReminders ?? []
        } else {
            remindersAccess = Self.authorizationState(for: .reminder)
            guard remindersAccess == .authorized else { return .noPermission }
            candidates = await resolveWorker().fetchCurrentIncompleteReminders()
        }
        guard let matched = AssistantActions.matchReminder(title: title, in: candidates.map(ReminderActionItem.init)) else {
            return .notFound
        }
        if !inMemory {
            guard await resolveWorker().deleteReminder(id: matched.id) else { return .failed }
        }
        reminderRevision &+= 1
        replacePendingRemindersLocally(candidates.filter { $0.id != matched.id })
        return .deleted
    }

    /// Creates a new Apple Reminder in the default reminder list (without prompting for permission).
    /// When `dueDate` is provided, sets `dueDateComponents` and attaches an `EKAlarm` at the same instant.
    func createReminder(
        title: String,
        dueDate: Date? = nil,
        includeTime: Bool = true
    ) async -> ReminderCreateOutcome {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            return .failed
        }

        if inMemory {
            guard remindersAccess == .authorized else {
                return .noPermission
            }
            let created = ReminderDigest(
                id: "preview-reminder-\(UUID().uuidString)",
                title: trimmedTitle,
                dueDate: dueDate,
                isHighPriority: false
            )
            applyReminderCompletionLocally(created, completed: false)
            return .created(created)
        }

        remindersAccess = Self.authorizationState(for: .reminder)
        guard remindersAccess == .authorized else {
            return .noPermission
        }

        guard let created = await resolveWorker().createReminder(
            title: trimmedTitle,
            dueDate: dueDate,
            includeTime: includeTime
        ) else {
            return .failed
        }

        reminderRevision &+= 1
        applyReminderCompletionLocally(created, completed: false)
        return .created(created)
    }

    private func replacePendingRemindersLocally(_ reminders: [ReminderDigest]) {
        let now = Date()
        guard let current = snapshot else {
            let scheduleLoad = TodayBriefSnapshot.computeScheduleLoad(
                todayEvents: [],
                pendingReminders: reminders,
                referenceDate: now
            )
            snapshot = TodayBriefSnapshot(
                pendingReminders: reminders,
                scheduleLoad: scheduleLoad,
                updatedAt: now
            )
            return
        }

        let referenceDate = inMemory ? current.updatedAt : now
        let shouldComputeLoad = current.scheduleLoad != nil
            || current.hasCalendarData
            || !reminders.isEmpty
            || remindersAccess == .authorized
        let nextScheduleLoad: ScheduleLoadDigest? = shouldComputeLoad
            ? TodayBriefSnapshot.computeScheduleLoad(
                todayEvents: current.todayEvents,
                pendingReminders: reminders,
                referenceDate: referenceDate
            )
            : nil

        snapshot = TodayBriefSnapshot(
            todayEvents: current.todayEvents,
            tomorrowEvents: current.tomorrowEvents,
            pendingReminders: reminders,
            health: current.health,
            scheduleLoad: nextScheduleLoad,
            upcomingBirthdays: current.upcomingBirthdays,
            ambient: current.ambient,
            updatedAt: current.updatedAt
        )
    }

    private func applyReminderCompletionLocally(_ item: ReminderDigest, completed: Bool) {
        let now = Date()
        guard let current = snapshot else {
            guard !completed else { return }
            let reminders = [item]
            let scheduleLoad = TodayBriefSnapshot.computeScheduleLoad(
                todayEvents: [],
                pendingReminders: reminders,
                referenceDate: now
            )
            snapshot = TodayBriefSnapshot(
                pendingReminders: reminders,
                scheduleLoad: scheduleLoad,
                updatedAt: now
            )
            return
        }

        var nextReminders = current.pendingReminders
        if completed {
            nextReminders.removeAll { $0.id == item.id }
        } else if !nextReminders.contains(where: { $0.id == item.id }) {
            nextReminders.append(item)
            nextReminders = ReminderDigest.sorted(nextReminders)
        }

        let referenceDate = inMemory ? current.updatedAt : now
        let shouldComputeLoad = current.scheduleLoad != nil
            || current.hasCalendarData
            || !nextReminders.isEmpty
            || remindersAccess == .authorized
        let nextScheduleLoad: ScheduleLoadDigest? = shouldComputeLoad
            ? TodayBriefSnapshot.computeScheduleLoad(
                todayEvents: current.todayEvents,
                pendingReminders: nextReminders,
                referenceDate: referenceDate
            )
            : nil

        snapshot = TodayBriefSnapshot(
            todayEvents: current.todayEvents,
            tomorrowEvents: current.tomorrowEvents,
            pendingReminders: nextReminders,
            health: current.health,
            scheduleLoad: nextScheduleLoad,
            upcomingBirthdays: current.upcomingBirthdays,
            ambient: current.ambient,
            updatedAt: current.updatedAt
        )
    }

    /// Populates in-memory preview state only. Never touches EventKit, HealthKit, Contacts, CoreLocation, or Notifications.
    func seedPreview(
        calendar: BridgeAccessState,
        reminders: BridgeAccessState,
        health: BridgeAccessState = .notDetermined,
        notification: BridgeAccessState = .notDetermined,
        contacts: BridgeAccessState = .notDetermined,
        location: BridgeAccessState = .notDetermined,
        healthErrorHint: String = "",
        snapshot: TodayBriefSnapshot?
    ) {
        guard inMemory else { return }
        self.calendarAccess = calendar
        self.remindersAccess = reminders
        self.healthAccess = health
        self.notificationAccess = notification
        self.contactsAccess = contacts
        self.locationAccess = location
        self.healthErrorHint = healthErrorHint
        self.snapshot = snapshot
        self.isRefreshing = false
    }

    // MARK: - Private Helpers

    private func scheduleAsyncStatusRefresh() {
        asyncStatusTask?.cancel()
        asyncStatusTask = Task { @MainActor [weak self] in
            await self?.refreshAsyncAuthorizationStates()
        }
    }

    private func refreshAsyncAuthorizationStates() async {
        guard !inMemory else { return }
        await refreshNotificationAuthorizationStatus()
        await refreshHealthAuthorizationStatus()
    }

    private func refreshNotificationAuthorizationStatus() async {
        guard Self.supportsUserNotifications else {
            notificationAccess = .unavailable
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined:
            notificationAccess = .notDetermined
        case .authorized, .provisional, .ephemeral:
            notificationAccess = .authorized
        case .denied:
            notificationAccess = .denied
        @unknown default:
            notificationAccess = .denied
        }
    }

    private func refreshHealthAuthorizationStatus() async {
        #if os(iOS)
        guard HKHealthStore.isHealthDataAvailable() else {
            healthAccess = .unavailable
            return
        }
        let worker = resolveHealthWorker()
        let statusOutcome = await worker.checkAuthorizationRequestStatus()
        switch statusOutcome {
        case .authorized:
            healthAccess = .authorized
            healthErrorHint = ""
        case .notDetermined:
            if healthAccess != .denied {
                healthAccess = .notDetermined
            }
        case .unavailable(let hint):
            healthAccess = .unavailable
            if !hint.isEmpty {
                healthErrorHint = hint
            }
        case .error(let hint):
            if healthAccess != .authorized {
                healthAccess = .notDetermined
            }
            if !hint.isEmpty {
                healthErrorHint = hint
            }
        }
        #else
        healthAccess = .unavailable
        #endif
    }

    private func resolveWorker() -> EventKitBridgeWorker {
        if let worker {
            return worker
        }
        let created = EventKitBridgeWorker()
        self.worker = created
        return created
    }

    private func resolveContactsWorker() -> ContactsBridgeWorker {
        if let contactsWorker {
            return contactsWorker
        }
        let created = ContactsBridgeWorker()
        self.contactsWorker = created
        return created
    }

    private func resolveLocationWorker() -> LocationBridgeWorker {
        if let locationWorker {
            return locationWorker
        }
        let created = LocationBridgeWorker()
        self.locationWorker = created
        return created
    }

    #if os(iOS)
    private func resolveHealthWorker() -> HealthKitBridgeWorker {
        if let healthWorker {
            return healthWorker
        }
        let created = HealthKitBridgeWorker()
        self.healthWorker = created
        return created
    }
    #endif

    private static var supportsUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private static func authorizationState(for entityType: EKEntityType) -> BridgeAccessState {
        let status = EKEventStore.authorizationStatus(for: entityType)
        switch status {
        case .notDetermined:
            return .notDetermined
        case .fullAccess:
            return .authorized
        case .restricted:
            return .restricted
        case .denied, .writeOnly:
            return .denied
        @unknown default:
            return .denied
        }
    }

    private static func contactsAuthorizationState() -> BridgeAccessState {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        switch status {
        case .notDetermined:
            return .notDetermined
        case .authorized:
            return .authorized
        case .restricted:
            return .restricted
        case .denied:
            return .denied
        #if os(iOS)
        case .limited:
            return .authorized
        #endif
        @unknown default:
            return .denied
        }
    }
}

// MARK: - Off-Main EventKit Worker

private actor EventKitBridgeWorker {
    private let store = EKEventStore()

    func requestCalendarAccess() async -> Bool {
        do {
            return try await store.requestFullAccessToEvents()
        } catch {
            return false
        }
    }

    func requestRemindersAccess() async -> Bool {
        do {
            return try await store.requestFullAccessToReminders()
        } catch {
            return false
        }
    }

    func setReminderCompleted(identifier: String, completed: Bool) -> Bool {
        guard let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else {
            return false
        }
        reminder.isCompleted = completed
        reminder.completionDate = completed ? Date() : nil
        do {
            try store.save(reminder, commit: true)
            return true
        } catch {
            return false
        }
    }

    func fetchCurrentIncompleteReminders() async -> [ReminderDigest] {
        store.reset()
        return await fetchIncompleteReminders()
    }

    func deleteReminder(id: String) -> Bool {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { return false }
        do {
            try store.remove(reminder, commit: true)
            return true
        } catch {
            return false
        }
    }

    func createReminder(title: String, dueDate: Date?, includeTime: Bool) -> ReminderDigest? {
        let defaultCalendar = store.defaultCalendarForNewReminders()
            ?? store.calendars(for: .reminder).first(where: { $0.allowsContentModifications })
        guard let calendar = defaultCalendar else {
            return nil
        }

        let reminder = EKReminder(eventStore: store)
        reminder.calendar = calendar
        reminder.title = title
        var normalizedDueDate: Date? = nil
        if let dueDate {
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = .current
            let units: Set<Calendar.Component> = includeTime
                ? [.year, .month, .day, .hour, .minute]
                : [.year, .month, .day]
            var comps = gregorian.dateComponents(units, from: dueDate)
            comps.calendar = gregorian
            comps.timeZone = .current
            reminder.dueDateComponents = comps
            if includeTime {
                reminder.addAlarm(EKAlarm(absoluteDate: dueDate))
            }
            normalizedDueDate = includeTime ? dueDate : gregorian.date(from: comps)
        }

        do {
            try store.save(reminder, commit: true)
            return ReminderDigest(
                id: reminder.calendarItemIdentifier,
                title: Self.sanitizeTitle(reminder.title, fallback: title),
                dueDate: normalizedDueDate,
                isHighPriority: false
            )
        } catch {
            return nil
        }
    }

    func fetchSnapshot(includeCalendar: Bool, includeReminders: Bool) async -> TodayBriefSnapshot {
        store.reset()
        let now = Date()

        let calendarBuckets: (today: [CalendarEventDigest], tomorrow: [CalendarEventDigest])
        if includeCalendar {
            calendarBuckets = fetchCalendarEvents(referenceDate: now)
        } else {
            calendarBuckets = ([], [])
        }

        let reminders: [ReminderDigest]
        if includeReminders {
            reminders = await fetchIncompleteReminders()
        } else {
            reminders = []
        }

        return TodayBriefSnapshot(
            todayEvents: calendarBuckets.today,
            tomorrowEvents: calendarBuckets.tomorrow,
            pendingReminders: reminders,
            updatedAt: now
        )
    }

    private func fetchCalendarEvents(
        referenceDate: Date
    ) -> (today: [CalendarEventDigest], tomorrow: [CalendarEventDigest]) {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(86_400)
        let endOfTomorrow = calendar.date(byAdding: .day, value: 2, to: startOfToday)
            ?? startOfTomorrow.addingTimeInterval(86_400)

        let predicate = store.predicateForEvents(
            withStart: startOfToday,
            end: endOfTomorrow,
            calendars: nil
        )
        let rawEvents = store.events(matching: predicate)

        var today: [CalendarEventDigest] = []
        var tomorrow: [CalendarEventDigest] = []
        var seenToday: Set<String> = []
        var seenTomorrow: Set<String> = []

        for event in rawEvents {
            guard event.status != .canceled else { continue }
            guard let startDate = event.startDate, let endDate = event.endDate else { continue }

            let title = Self.sanitizeTitle(event.title, fallback: "未命名日程")
            let baseID = event.eventIdentifier ?? UUID().uuidString
            let stableID = "\(baseID)-\(Int(startDate.timeIntervalSince1970))"

            let overlapsToday = startDate < startOfTomorrow
                && (endDate > startOfToday || (endDate == startDate && startDate >= startOfToday))
            let overlapsTomorrow = startDate < endOfTomorrow
                && (endDate > startOfTomorrow || (endDate == startDate && startDate >= startOfTomorrow))

            if overlapsToday && seenToday.insert(stableID).inserted {
                today.append(
                    CalendarEventDigest(
                        id: "today-\(stableID)",
                        title: title,
                        startDate: startDate,
                        endDate: endDate,
                        isAllDay: event.isAllDay
                    )
                )
            }

            if overlapsTomorrow && seenTomorrow.insert(stableID).inserted {
                tomorrow.append(
                    CalendarEventDigest(
                        id: "tomorrow-\(stableID)",
                        title: title,
                        startDate: startDate,
                        endDate: endDate,
                        isAllDay: event.isAllDay
                    )
                )
            }
        }

        let sortEvents: (CalendarEventDigest, CalendarEventDigest) -> Bool = { lhs, rhs in
            if lhs.isAllDay != rhs.isAllDay {
                return lhs.isAllDay
            }
            if lhs.startDate != rhs.startDate {
                return lhs.startDate < rhs.startDate
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }

        today.sort(by: sortEvents)
        tomorrow.sort(by: sortEvents)
        return (today, tomorrow)
    }

    private func fetchIncompleteReminders() async -> [ReminderDigest] {
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil,
            ending: nil,
            calendars: nil
        )
        let calendar = Calendar.current

        let digests: [ReminderDigest] = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { fetched in
                guard let fetched else {
                    continuation.resume(returning: [])
                    return
                }
                let mapped: [ReminderDigest] = fetched.compactMap { reminder in
                    guard !reminder.isCompleted else { return nil }
                    let title = Self.sanitizeTitle(reminder.title, fallback: "未命名提醒")
                    let dueDate = reminder.dueDateComponents.flatMap { calendar.date(from: $0) }
                    let isHighPriority = reminder.priority >= 1 && reminder.priority <= 4
                    return ReminderDigest(
                        id: reminder.calendarItemIdentifier,
                        title: title,
                        dueDate: dueDate,
                        isHighPriority: isHighPriority
                    )
                }
                continuation.resume(returning: mapped)
            }
        }

        return ReminderDigest.sorted(digests)
    }

    private static func sanitizeTitle(_ raw: String?, fallback: String) -> String {
        let cleaned = (raw ?? "")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !cleaned.isEmpty else { return fallback }
        if cleaned.count <= 80 {
            return cleaned
        }
        return String(cleaned.prefix(79)) + "…"
    }
}

// MARK: - Off-Main Contacts Read-Only Worker (Zero Entitlement, NEVER Reads CNContactNoteKey)

private actor ContactsBridgeWorker {
    private let store = CNContactStore()

    private struct WindowDayEntry {
        let daysUntil: Int
        let gregorianDate: Date
        let gregorianMonth: Int
        let gregorianDay: Int
        let month: Int
        let day: Int
        let isLeapMonth: Bool
    }

    func requestAccess() async -> Bool {
        do {
            return try await store.requestAccess(for: .contacts)
        } catch {
            return false
        }
    }

    func fetchUpcomingBirthdays(referenceDate: Date, withinDays: Int = 30) async -> [UpcomingBirthdayDigest] {
        let maxDays = max(0, min(withinDays, 60))
        let gregorian = Calendar(identifier: .gregorian)
        let startOfToday = gregorian.startOfDay(for: referenceDate)

        // Precompute the next 0...maxDays Gregorian dates once.
        let windowDates: [(daysUntil: Int, date: Date, month: Int, day: Int)] = (0...maxDays).compactMap { offset in
            guard let date = gregorian.date(byAdding: .day, value: offset, to: startOfToday) else {
                return nil
            }
            let comps = gregorian.dateComponents([.month, .day], from: date)
            guard let m = comps.month, let d = comps.day else { return nil }
            return (offset, date, m, d)
        }

        // Lazy cache for non-Gregorian calendars (Chinese Lunar, etc.) over the 0...maxDays window.
        var nonGregorianWindowCache: [Calendar.Identifier: [WindowDayEntry]] = [:]

        func windowEntries(for identifier: Calendar.Identifier) -> [WindowDayEntry] {
            if let cached = nonGregorianWindowCache[identifier] {
                return cached
            }
            var cal = Calendar(identifier: identifier)
            cal.timeZone = gregorian.timeZone
            let entries: [WindowDayEntry] = windowDates.compactMap { item in
                let comps = cal.dateComponents([.month, .day, .isLeapMonth], from: item.date)
                guard let m = comps.month, let d = comps.day else { return nil }
                return WindowDayEntry(
                    daysUntil: item.daysUntil,
                    gregorianDate: item.date,
                    gregorianMonth: item.month,
                    gregorianDay: item.day,
                    month: m,
                    day: d,
                    isLeapMonth: comps.isLeapMonth ?? false
                )
            }
            nonGregorianWindowCache[identifier] = entries
            return entries
        }

        // Strictly exclude CNContactNoteKey to avoid restricted com.apple.developer.contacts.notes entitlement.
        let keysToFetch: [CNKeyDescriptor] = [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactMiddleNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactBirthdayKey as CNKeyDescriptor,
            CNContactNonGregorianBirthdayKey as CNKeyDescriptor,
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName)
        ]

        let request = CNContactFetchRequest(keysToFetch: keysToFetch)
        var results: [UpcomingBirthdayDigest] = []
        var seenIDs: Set<String> = []

        do {
            try store.enumerateContacts(with: request) { contact, _ in
                let displayName = Self.resolveDisplayName(for: contact)
                guard !displayName.isEmpty else { return }

                let org = contact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanOrg = org.isEmpty ? nil : org

                var matchedLunarDays: Int? = nil

                // 1. Non-Gregorian / Chinese Lunar birthday
                if let nonGreg = contact.nonGregorianBirthday,
                   let month = nonGreg.month,
                   let day = nonGreg.day {
                    let calID = nonGreg.calendar?.identifier ?? .chinese
                    let entries = windowEntries(for: calID)
                    let wantsLeap = nonGreg.isLeapMonth ?? false

                    let exactMatch = entries.first {
                        $0.month == month && $0.day == day && $0.isLeapMonth == wantsLeap
                    }
                    let fallbackMatch: WindowDayEntry? = exactMatch ?? (
                        wantsLeap
                            ? entries.first { $0.month == month && $0.day == day }
                            : nil
                    )

                    if let match = fallbackMatch {
                        matchedLunarDays = match.daysUntil
                        let lunarText: String
                        if calID == .chinese {
                            let lunarMonthDay = Self.formatChineseLunarDate(
                                month: month,
                                day: day,
                                isLeapMonth: match.isLeapMonth
                            )
                            lunarText = "\(lunarMonthDay)（\(match.gregorianMonth)月\(match.gregorianDay)日）"
                        } else {
                            lunarText = "\(match.gregorianMonth)月\(match.gregorianDay)日"
                        }

                        let digestID = "\(contact.identifier)-lunar"
                        if seenIDs.insert(digestID).inserted {
                            results.append(
                                UpcomingBirthdayDigest(
                                    id: digestID,
                                    displayName: displayName,
                                    organization: cleanOrg,
                                    daysUntil: match.daysUntil,
                                    dateLabel: lunarText,
                                    isLunar: calID == .chinese
                                )
                            )
                        }
                    }
                }

                // 2. Gregorian birthday
                if let bday = contact.birthday,
                   let month = bday.month,
                   let day = bday.day {
                    let match = windowDates.first { item in
                        if item.month == month && item.day == day {
                            return true
                        }
                        // Non-leap-year handling for Feb 29 birthdays -> surface on Feb 28.
                        if month == 2 && day == 29 && item.month == 2 && item.day == 28 {
                            let year = gregorian.component(.year, from: item.date)
                            let isLeapYear = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
                            return !isLeapYear
                        }
                        return false
                    }

                    if let match {
                        // Avoid duplicate card if lunar and Gregorian point to the exact same upcoming day.
                        if matchedLunarDays == match.daysUntil {
                            return
                        }
                        let digestID = "\(contact.identifier)-gregorian"
                        if seenIDs.insert(digestID).inserted {
                            results.append(
                                UpcomingBirthdayDigest(
                                    id: digestID,
                                    displayName: displayName,
                                    organization: cleanOrg,
                                    daysUntil: match.daysUntil,
                                    dateLabel: "\(month)月\(day)日",
                                    isLunar: false
                                )
                            )
                        }
                    }
                }
            }
        } catch {
            return []
        }

        return results.sorted { lhs, rhs in
            if lhs.daysUntil != rhs.daysUntil {
                return lhs.daysUntil < rhs.daysUntil
            }
            return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
        }
    }

    private static func resolveDisplayName(for contact: CNContact) -> String {
        let nickname = contact.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        if let formatted = CNContactFormatter.string(from: contact, style: .fullName)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !formatted.isEmpty {
            return formatted
        }
        if !nickname.isEmpty {
            return nickname
        }
        let org = contact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
        return org
    }

    private static func formatChineseLunarDate(month: Int, day: Int, isLeapMonth: Bool) -> String {
        let monthNames = ["正月", "二月", "三月", "四月", "五月", "六月", "七月", "八月", "九月", "十月", "冬月", "腊月"]
        let dayNames = [
            "初一", "初二", "初三", "初四", "初五", "初六", "初七", "初八", "初九", "初十",
            "十一", "十二", "十三", "十四", "十五", "十六", "十七", "十八", "十九", "二十",
            "廿一", "廿二", "廿三", "廿四", "廿五", "廿六", "廿七", "廿八", "廿九", "三十"
        ]
        let monthStr = (1...12).contains(month) ? monthNames[month - 1] : "\(month)月"
        let dayStr = (1...30).contains(day) ? dayNames[day - 1] : "\(day)日"
        let leapPrefix = isLeapMonth ? "闰" : ""
        return "农历\(leapPrefix)\(monthStr)\(dayStr)"
    }
}

// MARK: - When-In-Use Location Worker (One-Shot Fix, Rounded Before Leaving the Worker)

@MainActor
private final class LocationBridgeWorker: NSObject, CLLocationManagerDelegate {
    private let manager: CLLocationManager
    private var authContinuation: CheckedContinuation<BridgeAccessState, Never>?
    private var locationContinuation: CheckedContinuation<CLLocation?, Never>?
    private var authTimeoutTask: Task<Void, Never>?
    private var locationTimeoutTask: Task<Void, Never>?
    private var lastResolvedCity: String?

    override init() {
        let locManager = CLLocationManager()
        locManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        self.manager = locManager
        super.init()
        self.manager.delegate = self
    }

    var authorizationState: BridgeAccessState {
        Self.mapStatus(manager.authorizationStatus)
    }

    func requestWhenInUseAuthorization() async -> BridgeAccessState {
        let current = authorizationState
        if current != .notDetermined {
            return current
        }

        // Cancel any stale waiter before installing a new continuation.
        finishAuthWait(with: current)

        return await withCheckedContinuation { continuation in
            self.authContinuation = continuation
            self.authTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard let self else { return }
                self.finishAuthWait(with: self.authorizationState)
            }
            self.manager.requestWhenInUseAuthorization()
        }
    }

    func fetchPlace() async -> ResolvedPlace? {
        guard authorizationState == .authorized else { return nil }
        // With precise location off the fix is only good to a few km, so report the city alone.
        let isPrecise = manager.accuracyAuthorization == .fullAccuracy

        // A failed fix falls back to the last city only, never to a stale street or coordinate.
        let fallback = lastResolvedCity.map { ResolvedPlace(city: $0, street: nil, coordinate: nil) }
        guard let location = await requestSingleLocation() else { return fallback }

        let resolved = await Self.reverseGeocode(location)
        if let city = resolved.city { lastResolvedCity = city }
        guard isPrecise else {
            return resolved.city.map { ResolvedPlace(city: $0, street: nil, coordinate: nil) } ?? fallback
        }
        return ResolvedPlace(
            city: resolved.city ?? lastResolvedCity,
            street: resolved.street,
            coordinate: ResolvedPlace.coordinateLabel(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude
            )
        )
    }

    private func requestSingleLocation() async -> CLLocation? {
        finishLocationWait(with: nil)

        return await withCheckedContinuation { continuation in
            self.locationContinuation = continuation
            self.locationTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard let self else { return }
                self.finishLocationWait(with: nil)
            }
            self.manager.requestLocation()
        }
    }

    private func finishAuthWait(with state: BridgeAccessState) {
        authTimeoutTask?.cancel()
        authTimeoutTask = nil
        if let continuation = authContinuation {
            authContinuation = nil
            continuation.resume(returning: state)
        }
    }

    private func finishLocationWait(with location: CLLocation?) {
        locationTimeoutTask?.cancel()
        locationTimeoutTask = nil
        if let continuation = locationContinuation {
            locationContinuation = nil
            continuation.resume(returning: location)
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            let mapped = Self.mapStatus(status)
            if mapped != .notDetermined {
                self.finishAuthWait(with: mapped)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let latest = locations.last
        Task { @MainActor [weak self] in
            self?.finishLocationWait(with: latest)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.finishLocationWait(with: nil)
        }
    }

    private static func mapStatus(_ status: CLAuthorizationStatus) -> BridgeAccessState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .restricted:
            return .restricted
        case .denied:
            return .denied
        case .authorizedAlways:
            return .authorized
        #if os(iOS)
        case .authorizedWhenInUse:
            return .authorized
        #endif
        @unknown default:
            return .denied
        }
    }

    private static func reverseGeocode(_ location: CLLocation) async -> (city: String?, street: String?) {
        let locale = Locale(identifier: "zh_Hans_CN")
        #if canImport(MapKit)
        if #available(iOS 26.0, macOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else {
                return (nil, nil)
            }
            request.preferredLocale = locale
            guard let item = try? await request.mapItems.first else { return (nil, nil) }
            let city = trimmed(item.addressRepresentations?.cityName)
                ?? trimmed(item.addressRepresentations?.regionName)
            return (city, item.address.flatMap { ResolvedPlace.streetLevel($0.fullAddress) })
        } else {
            return await legacyReverseGeocode(location, locale: locale)
        }
        #else
        return await legacyReverseGeocode(location, locale: locale)
        #endif
    }

    private static func legacyReverseGeocode(
        _ location: CLLocation,
        locale: Locale
    ) async -> (city: String?, street: String?) {
        if #available(iOS 26.0, macOS 26.0, *) {
            return (nil, nil)
        } else {
            let geocoder = CLGeocoder()
            guard let placemark = try? await geocoder.reverseGeocodeLocation(location, preferredLocale: locale).first else {
                return (nil, nil)
            }
            let city = trimmed(placemark.locality ?? placemark.administrativeArea ?? placemark.subAdministrativeArea)
            let street = [placemark.locality, placemark.subLocality, placemark.thoroughfare]
                .compactMap { trimmed($0) }
                .joined()
            return (city, street.isEmpty ? nil : street)
        }
    }

    private static func trimmed(_ text: String?) -> String? {
        let value = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }
}

// MARK: - Off-Main HealthKit Read-Only Worker (iOS Only, 7-Day Trends, Zero Extra Entitlements)

#if os(iOS)
private enum HealthAuthorizationRequestOutcome: Sendable {
    case authorized
    case unavailable(String)
    case denied(String)
    case failed(String)
}

private enum HealthStatusCheckOutcome: Sendable {
    case authorized
    case notDetermined
    case unavailable(String)
    case error(String)
}

private struct HealthFetchOutcome: Sendable {
    let digest: HealthDigest?
    let errorHint: String?
}

private actor HealthKitBridgeWorker {
    private let store = HKHealthStore()

    private static var coreReadTypes: Set<HKObjectType> {
        [
            HKCategoryType(.sleepAnalysis),
            HKQuantityType(.stepCount),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.restingHeartRate)
        ]
    }

    private static var readTypes: Set<HKObjectType> {
        var types = coreReadTypes
        types.insert(HKQuantityType(.heartRateVariabilitySDNN))
        types.insert(HKObjectType.workoutType())
        types.insert(HKCategoryType(.mindfulSession))
        return types
    }

    func checkAuthorizationRequestStatus() async -> HealthStatusCheckOutcome {
        guard HKHealthStore.isHealthDataAvailable() else {
            return .unavailable("当前设备不支持 Apple 健康数据读取。")
        }
        do {
            let fullStatus = try await store.statusForAuthorizationRequest(
                toShare: [],
                read: Self.readTypes
            )
            if fullStatus == .unnecessary {
                return .authorized
            }
            // Keep existing 1.1.0 users seamlessly authorized for core metrics until they refresh extended types.
            let coreStatus = try await store.statusForAuthorizationRequest(
                toShare: [],
                read: Self.coreReadTypes
            )
            if coreStatus == .unnecessary {
                return .authorized
            }
            switch fullStatus {
            case .unnecessary:
                return .authorized
            case .shouldRequest, .unknown:
                return .notDetermined
            @unknown default:
                return .notDetermined
            }
        } catch {
            if let hkError = error as? HKError, hkError.code == .errorHealthDataUnavailable {
                return .unavailable("当前设备不支持 Apple 健康数据读取。")
            }
            return .error(Self.friendlyErrorHint(for: error))
        }
    }

    func requestReadAuthorization() async -> HealthAuthorizationRequestOutcome {
        guard HKHealthStore.isHealthDataAvailable() else {
            return .unavailable("当前设备不支持 Apple 健康数据读取。")
        }
        do {
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
            return .authorized
        } catch {
            if let hkError = error as? HKError {
                switch hkError.code {
                case .errorHealthDataUnavailable:
                    return .unavailable("当前设备不支持 Apple 健康数据读取。")
                case .errorAuthorizationDenied:
                    return .denied("未获得 Apple 健康只读权限，可在「健康 App → 共享 → App → Ultron」中开启。")
                default:
                    return .failed(Self.friendlyErrorHint(for: error))
                }
            }
            return .failed(Self.friendlyErrorHint(for: error))
        }
    }

    func fetchDigest(referenceDate: Date) async -> HealthFetchOutcome {
        guard HKHealthStore.isHealthDataAvailable() else {
            return HealthFetchOutcome(digest: nil, errorHint: "当前设备不支持 Apple 健康数据读取。")
        }

        let sleepTrend = await fetchSleepTrend7Days(referenceDate: referenceDate)
        let stepsResult = await fetchTodayCumulativeQuantity(
            identifier: .stepCount,
            unit: .count(),
            referenceDate: referenceDate
        )
        let energyResult = await fetchTodayCumulativeQuantity(
            identifier: .activeEnergyBurned,
            unit: .kilocalorie(),
            referenceDate: referenceDate
        )
        let heartRateResult = await fetchRecentRestingHeartRate(referenceDate: referenceDate)
        let hrvTrend = await fetchHRVTrend7Days(referenceDate: referenceDate)
        let workoutResult = await fetchWeeklyWorkouts(referenceDate: referenceDate)
        let mindfulResult = await fetchMindfulMinutes7Days(referenceDate: referenceDate)

        let digest = HealthDigest(
            sleepHours: sleepTrend.lastNightHours,
            todaySteps: stepsResult.value,
            activeKilocalories: energyResult.value,
            restingHeartRate: heartRateResult.value,
            sleep7DayAverageHours: sleepTrend.average7DayHours,
            sleepDebtHours: sleepTrend.sleepDebtHours,
            latestHRVMs: hrvTrend.latestMs,
            hrv7DayAverageMs: hrvTrend.average7DayMs,
            weeklyWorkoutCount: workoutResult.count,
            weeklyWorkoutMinutes: workoutResult.minutes,
            mindfulMinutes7Days: mindfulResult.minutes,
            updatedAt: referenceDate
        )

        let firstError = [
            sleepTrend.errorHint,
            stepsResult.errorHint,
            energyResult.errorHint,
            heartRateResult.errorHint,
            hrvTrend.errorHint,
            workoutResult.errorHint,
            mindfulResult.errorHint
        ].compactMap { $0 }.first

        return HealthFetchOutcome(
            digest: digest.hasAnyData ? digest : nil,
            errorHint: digest.hasAnyData ? nil : firstError
        )
    }

    private func fetchSleepTrend7Days(
        referenceDate: Date
    ) async -> (lastNightHours: Double?, average7DayHours: Double?, sleepDebtHours: Double?, errorHint: String?) {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: referenceDate)
        let earliestDay = calendar.date(byAdding: .day, value: -6, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-6 * 86_400)
        let overallStart = calendar.date(byAdding: .hour, value: -6, to: earliestDay)
            ?? earliestDay.addingTimeInterval(-6 * 3600)
        let todayAfternoonCap = calendar.date(byAdding: .hour, value: 15, to: startOfToday)
            ?? startOfToday.addingTimeInterval(15 * 3600)
        let overallEnd = min(referenceDate, todayAfternoonCap)
        guard overallEnd > overallStart else { return (nil, nil, nil, nil) }

        let sleepType = HKCategoryType(.sleepAnalysis)
        let predicate = HKQuery.predicateForSamples(
            withStart: overallStart,
            end: overallEnd,
            options: []
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: sleepType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )

        do {
            let samples = try await descriptor.result(for: store)
            let asleepValues: Set<Int> = [
                HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue,
                HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                HKCategoryValueSleepAnalysis.asleepREM.rawValue
            ]

            let asleepSamples = samples.filter { asleepValues.contains($0.value) }
            guard !asleepSamples.isEmpty else { return (nil, nil, nil, nil) }

            var lastNightHours: Double? = nil
            var trackedNights: [Double] = []

            // Bucket each night window [dayStart - 6h, dayStart + 15h] across past 7 nights (offset 0 = last night).
            for dayOffset in 0..<7 {
                guard let dayStart = calendar.date(byAdding: .day, value: -dayOffset, to: startOfToday) else {
                    continue
                }
                let winStart = calendar.date(byAdding: .hour, value: -6, to: dayStart)
                    ?? dayStart.addingTimeInterval(-6 * 3600)
                let winCap = calendar.date(byAdding: .hour, value: 15, to: dayStart)
                    ?? dayStart.addingTimeInterval(15 * 3600)
                let winEnd = (dayOffset == 0) ? min(referenceDate, winCap) : winCap
                guard winEnd > winStart else { continue }

                let mergedHours = Self.mergedHours(in: asleepSamples, windowStart: winStart, windowEnd: winEnd)
                if dayOffset == 0, mergedHours >= 0.1 {
                    lastNightHours = (mergedHours * 10.0).rounded() / 10.0
                }
                if mergedHours >= 1.0 {
                    trackedNights.append(mergedHours)
                }
            }

            var avg7Day: Double? = nil
            var debtHours: Double? = nil
            if trackedNights.count >= 2 {
                let mean = trackedNights.reduce(0.0, +) / Double(trackedNights.count)
                avg7Day = (mean * 10.0).rounded() / 10.0

                let baselineTarget = 7.5
                let rawDebt = trackedNights.reduce(0.0) { partial, night in
                    partial + max(0.0, baselineTarget - night)
                }
                let roundedDebt = (rawDebt * 10.0).rounded() / 10.0
                debtHours = roundedDebt >= 0.2 ? roundedDebt : 0.0
            }

            return (lastNightHours, avg7Day, debtHours, nil)
        } catch {
            if Self.isBenignNoDataError(error) {
                return (nil, nil, nil, nil)
            }
            return (nil, nil, nil, Self.friendlyErrorHint(for: error))
        }
    }

    private func fetchHRVTrend7Days(
        referenceDate: Date
    ) async -> (latestMs: Double?, average7DayMs: Double?, errorHint: String?) {
        let calendar = Calendar.current
        let windowStart = calendar.date(byAdding: .day, value: -7, to: referenceDate)
            ?? referenceDate.addingTimeInterval(-7 * 86_400)

        let hrvType = HKQuantityType(.heartRateVariabilitySDNN)
        let predicate = HKQuery.predicateForSamples(
            withStart: windowStart,
            end: referenceDate,
            options: .strictEndDate
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: hrvType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)]
        )

        do {
            let samples = try await descriptor.result(for: store)
            let msUnit = HKUnit.secondUnit(with: .milli)
            let values: [Double] = samples.compactMap { sample in
                let ms = sample.quantity.doubleValue(for: msUnit)
                guard ms.isFinite && ms > 0 && ms < 500 else { return nil }
                return ms
            }
            guard let first = values.first else { return (nil, nil, nil) }
            let latest = (first * 10.0).rounded() / 10.0
            let avg: Double?
            if values.count >= 2 {
                let mean = values.reduce(0.0, +) / Double(values.count)
                avg = (mean * 10.0).rounded() / 10.0
            } else {
                avg = nil
            }
            return (latest, avg, nil)
        } catch {
            if Self.isBenignNoDataError(error) {
                return (nil, nil, nil)
            }
            return (nil, nil, Self.friendlyErrorHint(for: error))
        }
    }

    private func fetchWeeklyWorkouts(
        referenceDate: Date
    ) async -> (count: Int?, minutes: Int?, errorHint: String?) {
        let calendar = Calendar.current
        let windowStart = calendar.date(byAdding: .day, value: -7, to: referenceDate)
            ?? referenceDate.addingTimeInterval(-7 * 86_400)
        let predicate = HKQuery.predicateForSamples(
            withStart: windowStart,
            end: referenceDate,
            options: .strictStartDate
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)]
        )

        do {
            let workouts = try await descriptor.result(for: store)
            guard !workouts.isEmpty else { return (nil, nil, nil) }
            let totalSeconds = workouts.reduce(0.0) { $0 + max(0.0, $1.duration) }
            let totalMinutes = Int((totalSeconds / 60.0).rounded())
            return (workouts.count, totalMinutes > 0 ? totalMinutes : nil, nil)
        } catch {
            if Self.isBenignNoDataError(error) {
                return (nil, nil, nil)
            }
            return (nil, nil, Self.friendlyErrorHint(for: error))
        }
    }

    private func fetchMindfulMinutes7Days(
        referenceDate: Date
    ) async -> (minutes: Int?, errorHint: String?) {
        let calendar = Calendar.current
        let windowStart = calendar.date(byAdding: .day, value: -7, to: referenceDate)
            ?? referenceDate.addingTimeInterval(-7 * 86_400)
        let mindfulType = HKCategoryType(.mindfulSession)
        let predicate = HKQuery.predicateForSamples(
            withStart: windowStart,
            end: referenceDate,
            options: []
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: mindfulType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .forward)]
        )

        do {
            let samples = try await descriptor.result(for: store)
            guard !samples.isEmpty else { return (nil, nil) }
            let totalHours = Self.mergedHours(in: samples, windowStart: windowStart, windowEnd: referenceDate)
            let minutes = Int((totalHours * 60.0).rounded())
            return (minutes > 0 ? minutes : nil, nil)
        } catch {
            if Self.isBenignNoDataError(error) {
                return (nil, nil)
            }
            return (nil, Self.friendlyErrorHint(for: error))
        }
    }

    private func fetchTodayCumulativeQuantity(
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        referenceDate: Date
    ) async -> (value: Int?, errorHint: String?) {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: referenceDate)
        guard referenceDate > startOfToday else { return (nil, nil) }

        let quantityType = HKQuantityType(identifier)
        let predicate = HKQuery.predicateForSamples(
            withStart: startOfToday,
            end: referenceDate,
            options: .strictStartDate
        )
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: quantityType, predicate: predicate),
            options: .cumulativeSum
        )

        do {
            let statistics = try await descriptor.result(for: store)
            guard let sum = statistics?.sumQuantity()?.doubleValue(for: unit) else {
                return (nil, nil)
            }
            let rounded = Int(sum.rounded())
            return (rounded > 0 ? rounded : nil, nil)
        } catch {
            if Self.isBenignNoDataError(error) {
                return (nil, nil)
            }
            return (nil, Self.friendlyErrorHint(for: error))
        }
    }

    private func fetchRecentRestingHeartRate(
        referenceDate: Date
    ) async -> (value: Int?, errorHint: String?) {
        let calendar = Calendar.current
        let windowStart = calendar.date(byAdding: .day, value: -7, to: referenceDate)
            ?? referenceDate.addingTimeInterval(-7 * 86_400)
        let heartRateType = HKQuantityType(.restingHeartRate)
        let predicate = HKQuery.predicateForSamples(
            withStart: windowStart,
            end: referenceDate,
            options: .strictEndDate
        )
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: heartRateType, predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )

        do {
            let samples = try await descriptor.result(for: store)
            guard let latest = samples.first else { return (nil, nil) }
            let bpmUnit = HKUnit.count().unitDivided(by: .minute())
            let bpm = Int(latest.quantity.doubleValue(for: bpmUnit).rounded())
            return (bpm > 0 ? bpm : nil, nil)
        } catch {
            if Self.isBenignNoDataError(error) {
                return (nil, nil)
            }
            return (nil, Self.friendlyErrorHint(for: error))
        }
    }

    private static func mergedHours(
        in samples: [HKCategorySample],
        windowStart: Date,
        windowEnd: Date
    ) -> Double {
        let intervals: [(start: Date, end: Date)] = samples.compactMap { sample in
            let clampedStart = max(sample.startDate, windowStart)
            let clampedEnd = min(sample.endDate, windowEnd)
            guard clampedEnd > clampedStart else { return nil }
            return (clampedStart, clampedEnd)
        }.sorted { $0.start < $1.start }

        guard !intervals.isEmpty else { return 0 }

        var merged: [(start: Date, end: Date)] = []
        for interval in intervals {
            if var last = merged.last, interval.start <= last.end {
                last.end = max(last.end, interval.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(interval)
            }
        }

        let totalSeconds = merged.reduce(0.0) { partial, interval in
            partial + interval.end.timeIntervalSince(interval.start)
        }
        return totalSeconds / 3600.0
    }

    private static func isBenignNoDataError(_ error: Error) -> Bool {
        if let hkError = error as? HKError {
            return hkError.code == .errorNoData
        }
        return false
    }

    private static func friendlyErrorHint(for error: Error) -> String {
        let lowered = error.localizedDescription.lowercased()
        if lowered.contains("entitlement") || lowered.contains("healthkit") {
            return "当前重签描述文件未开通 Apple 健康（HealthKit）能力，暂无法读取；开启 HealthKit 重签后即可使用。"
        }
        if let hkError = error as? HKError {
            switch hkError.code {
            case .errorHealthDataUnavailable:
                return "当前设备不支持 Apple 健康数据读取。"
            case .errorAuthorizationDenied:
                return "未获得 Apple 健康只读权限，可在「健康 App → 共享 → App → Ultron」中开启。"
            case .errorDatabaseInaccessible:
                return "设备锁定时无法读取 Apple 健康数据，解锁后刷新即可。"
            case .errorInvalidArgument:
                return "当前安装包签名可能未包含 Apple 健康（HealthKit）权限，请确认描述文件设置后重试。"
            default:
                break
            }
        }
        return "暂时无法读取 Apple 健康数据（\(error.localizedDescription)）。"
    }
}
#endif
