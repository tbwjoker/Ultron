import Foundation
import AppIntents
import UserNotifications

// MARK: - Pending Action Bridge (Intent -> Foreground UI)

/// 快捷指令 / Action Button 唤起主界面后交由 `Home` 无缝承接的轻量意图动作。
enum UltronPendingAction: Codable, Equatable, Sendable {
    case quickAsk(text: String, sendImmediately: Bool)
    case openMorningBrief
    case openVoiceCapture
    case openEveningUnload
}

/// 通过 `UserDefaults.standard` 与 `NotificationCenter` 在 `AppIntent` 和主舞台之间安全传递待处理动作。
enum UltronIntentActionBridge {
    static let storageKey = "app.zhaoxi.ultron.intent.pending.v1"
    static let didReceiveActionNotification = Notification.Name("app.zhaoxi.ultron.intent.didReceiveAction")

    private static let lock = NSLock()

    static func enqueue(_ action: UltronPendingAction, defaults: UserDefaults = .standard) {
        let encoded: Data?
        do {
            encoded = try JSONEncoder().encode(action)
        } catch {
            encoded = nil
        }

        if let encoded {
            lock.lock()
            defaults.set(encoded, forKey: storageKey)
            lock.unlock()
        }

        postChangeNotificationOnMain()
    }

    static func consumePending(defaults: UserDefaults = .standard) -> UltronPendingAction? {
        lock.lock()
        let data = defaults.data(forKey: storageKey)
        if data != nil {
            defaults.removeObject(forKey: storageKey)
        }
        lock.unlock()

        guard let data else { return nil }
        return try? JSONDecoder().decode(UltronPendingAction.self, from: data)
    }

    /// 通知前台主舞台刷新本机生活节律与专注状态（不入队任何界面跳转动作）。
    static func notifyStateDidChange() {
        postChangeNotificationOnMain()
    }

    private static func postChangeNotificationOnMain() {
        let name = didReceiveActionNotification
        if Thread.isMainThread {
            NotificationCenter.default.post(name: name, object: nil)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: name, object: nil)
            }
        }
    }
}

// MARK: - Signal Kind AppEnum

enum UltronIntentSignalKind: String, AppEnum, Sendable {
    case nightActive
    case appOpened
    case appClosed
    case focusChanged
    case wokeUp
    case locationTag
    case custom

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "生活状态类型")

    static let caseDisplayRepresentations: [UltronIntentSignalKind: DisplayRepresentation] = [
        .nightActive: DisplayRepresentation(title: "夜间看手机", subtitle: "超过目标就寝时间的夜间活跃"),
        .appOpened: DisplayRepresentation(title: "打开应用", subtitle: "快捷指令检测到打开特定 App"),
        .appClosed: DisplayRepresentation(title: "离开应用", subtitle: "快捷指令检测到离开特定 App"),
        .focusChanged: DisplayRepresentation(title: "切换专注", subtitle: "进入或退出系统专注模式"),
        .wokeUp: DisplayRepresentation(title: "刚起床", subtitle: "关闭起床闹钟或开启新一天"),
        .locationTag: DisplayRepresentation(title: "地点变化", subtitle: "到达或离开常去地点"),
        .custom: DisplayRepresentation(title: "自定义", subtitle: "记录任意生活节律锚点")
    ]

    var lifeSignalKind: LifeSignalKind {
        switch self {
        case .nightActive: return .nightActive
        case .appOpened: return .appOpened
        case .appClosed: return .appClosed
        case .focusChanged: return .focusChanged
        case .wokeUp: return .wokeUp
        case .locationTag: return .locationTag
        case .custom: return .custom
        }
    }

    var defaultLabel: String {
        switch self {
        case .nightActive: return "夜间看手机"
        case .appOpened: return "打开应用"
        case .appClosed: return "离开应用"
        case .focusChanged: return "切换专注"
        case .wokeUp: return "早晨起床"
        case .locationTag: return "地点变化"
        case .custom: return "生活状态"
        }
    }
}

// MARK: - 1. Silent Background Life Signal Intent

struct LogLifeSignalIntent: AppIntent {
    static let title: LocalizedStringResource = "向 Ultron 记录生活状态"
    static let description = IntentDescription(
        "在后台静默记录一条生活节律信号，不打扰当前操作；若超过目标就寝时间且已开启温和提醒，每晚最多轻提醒一次。"
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "状态类型", default: .nightActive)
    var kind: UltronIntentSignalKind

    @Parameter(title: "标签")
    var label: String

    @Parameter(title: "备注")
    var note: String?

    static var parameterSummary: some ParameterSummary {
        Summary("向 Ultron 记录 \(\.$kind)：\(\.$label)") {
            \.$note
        }
    }

    init() {}

    init(kind: UltronIntentSignalKind = .nightActive, label: String, note: String? = nil) {
        self.kind = kind
        self.label = label
        self.note = note
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveLabel = trimmedLabel.isEmpty ? kind.defaultLabel : trimmedLabel
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveNote = (trimmedNote?.isEmpty == false) ? trimmedNote : nil

        let outcome = LifeRhythmStore.appendSignalFromIntent(
            kind: kind.lifeSignalKind,
            label: effectiveLabel,
            note: effectiveNote
        )

        if outcome.shouldScheduleGentleReminder {
            await Self.deliverGentleLateNightReminder(for: outcome.signal)
        }

        UltronIntentActionBridge.notifyStateDidChange()
        return .result(value: outcome.signal.compactDescription)
    }

    private static func deliverGentleLateNightReminder(for signal: LifeSignal) async {
        // 仅在实际 App / Extension 进程中调用系统通知中心，避免无宿主测试进程异常
        let bundleExt = Bundle.main.bundleURL.pathExtension.lowercased()
        guard bundleExt == "app" || bundleExt == "appex" else { return }

        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        let schedule = LifeRhythmStore.loadSchedule()
        let nightKey = schedule.nightBucketKey(for: signal.timestamp)
        let identifier = "app.zhaoxi.ultron.gentleNightReminder.\(nightKey)"

        let content = UNMutableNotificationContent()
        content.title = "Ultron"
        content.body = "已过 \(schedule.bedtimeLabel) 休息时间，刚记下「\(signal.label)」。忙完这一小段就可以早点歇息，明天慢慢来。"
        content.sound = .default

        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        try? await center.add(request)
    }
}

// MARK: - 2. Quick Ask Ultron Intent

struct QuickAskUltronIntent: AppIntent {
    static let title: LocalizedStringResource = "告诉 Ultron"
    static let description = IntentDescription(
        "快速向 Ultron 交代一句话或提问，自动打开主频道并直接发送，适合快捷指令分享与操作按钮。"
    )
    static let openAppWhenRun: Bool = true

    @Parameter(title: "内容", requestValueDialog: IntentDialog("想告诉 Ultron 什么？"))
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("告诉 Ultron \(\.$text)")
    }

    init() {}

    init(text: String) {
        self.text = text
    }

    func perform() async throws -> some IntentResult {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty {
            UltronIntentActionBridge.enqueue(.quickAsk(text: cleaned, sendImmediately: true))
        }
        return .result()
    }
}

// MARK: - 3. Open Morning Brief Intent

struct OpenMorningBriefIntent: AppIntent {
    static let title: LocalizedStringResource = "打开 Ultron 今日晨报"
    static let description = IntentDescription(
        "打开 Ultron 并一键汇总日程、健康趋势与昨夜作息的今日晨报，适合绑定系统起床闹钟自动化。"
    )
    static let openAppWhenRun: Bool = true

    init() {}

    func perform() async throws -> some IntentResult {
        UltronIntentActionBridge.enqueue(.openMorningBrief)
        return .result()
    }
}

// MARK: - 4. Start Voice Note Intent

struct StartVoiceNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "语音交代 Ultron"
    static let description = IntentDescription(
        "立即打开 Ultron 并启动纯端侧语音速记，适合绑定 iPhone 操作按钮（Action Button）一按即录。"
    )
    static let openAppWhenRun: Bool = true

    init() {}

    func perform() async throws -> some IntentResult {
        UltronIntentActionBridge.enqueue(.openVoiceCapture)
        return .result()
    }
}

// MARK: - 5. System Focus Filter Integration

struct UltronFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Ultron 专注状态同步"
    static let description: IntentDescription? = IntentDescription(
        "在系统切换专注模式时自动将专注名称同步到本机 Ultron，帮助判断当下节奏，不上传外部服务器。"
    )

    @Parameter(title: "当前专注名称")
    var focusLabel: String?

    init() {}

    init(focusLabel: String? = nil) {
        self.focusLabel = focusLabel
    }

    var displayRepresentation: DisplayRepresentation {
        let cleaned = Self.sanitizeFocusLabel(focusLabel)
        if let cleaned {
            return DisplayRepresentation(
                title: "当前专注：\(cleaned)",
                subtitle: "自动同步至 Ultron 今日节奏"
            )
        }
        return DisplayRepresentation(
            title: "同步系统专注状态",
            subtitle: "填写专注名称以告知 Ultron 当下节奏"
        )
    }

    func perform() async throws -> some IntentResult {
        let defaults = UserDefaults.standard
        let previous = Self.sanitizeFocusLabel(defaults.string(forKey: LifeRhythmStore.focusNameStorageKey))
        let cleaned = Self.sanitizeFocusLabel(focusLabel)

        if let cleaned {
            defaults.set(cleaned, forKey: LifeRhythmStore.focusNameStorageKey)
            if previous != cleaned {
                _ = LifeRhythmStore.appendSignalFromIntent(
                    kind: .focusChanged,
                    label: cleaned,
                    note: "系统专注模式已开启",
                    defaults: defaults
                )
            }
        } else {
            defaults.removeObject(forKey: LifeRhythmStore.focusNameStorageKey)
            if let previous {
                _ = LifeRhythmStore.appendSignalFromIntent(
                    kind: .focusChanged,
                    label: "退出\(previous)",
                    note: "系统专注模式已结束",
                    defaults: defaults
                )
            }
        }

        UltronIntentActionBridge.notifyStateDidChange()
        return .result()
    }

    private static func sanitizeFocusLabel(_ raw: String?) -> String? {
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
}

// MARK: - App Shortcuts Provider

struct UltronShortcuts: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .tangerine }

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartVoiceNoteIntent(),
            phrases: [
                "用 \(.applicationName) 语音记一下",
                "语音交代 \(.applicationName)",
                "打开 \(.applicationName) 语音速记"
            ],
            shortTitle: "语音交代",
            systemImageName: "mic.fill"
        )

        AppShortcut(
            intent: OpenMorningBriefIntent(),
            phrases: [
                "打开 \(.applicationName) 今日晨报",
                "查看 \(.applicationName) 今日晨报"
            ],
            shortTitle: "今日晨报",
            systemImageName: "sun.horizon.fill"
        )

        AppShortcut(
            intent: QuickAskUltronIntent(),
            phrases: [
                "告诉 \(.applicationName)",
                "问问 \(.applicationName)"
            ],
            shortTitle: "告诉 Ultron",
            systemImageName: "paperplane.fill"
        )

        AppShortcut(
            intent: LogLifeSignalIntent(),
            phrases: [
                "向 \(.applicationName) 记录生活状态",
                "让 \(.applicationName) 记录状态"
            ],
            shortTitle: "记录生活状态",
            systemImageName: "moon.stars.fill"
        )
    }
}
