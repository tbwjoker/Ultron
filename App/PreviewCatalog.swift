import SwiftUI

#if DEBUG
enum PreviewScene: String {
    case home
    case chat
    case thinking
    case streaming
    case offline
    case syncing
    case empty
    case history
    case settings
    case keyboard
    case channelEditor = "channel-editor"
    case channelChat = "channel-chat"
    case v1Home = "v1-home"
    case v1ContextChip = "v1-context-chip"
    case v1Lineage = "v1-lineage"
    case v1Memory = "v1-memory"
    case v1Capabilities = "v1-capabilities"
    case v11ChatDock = "v11-chat-dock"
    case v11ChatScrolled = "v11-chat-scrolled"
    case v11TodayHealth = "v11-today-health"
    case v11MemoryTab = "v11-memory-tab"
    case v12TodayPanoramic = "v12-today-panoramic"
    case v12TodayNoWatch = "v12-today-nowatch"
    case v12Voice = "v12-voice"
    case v12MemoryChip = "v12-memory-chip"
    case v12Capabilities = "v12-capabilities"
    case v13CollapsedChat = "v13-collapsed-chat"
    case v13GlassMorph = "v13-glass-morph"
    case v13SettingsMonochrome = "v13-settings-monochrome"
    case v13SettingsRules = "v13-settings-rules"
    case v13SettingsMTLS = "v13-settings-mtls"
    case v15DuetChat = "v15-duet-chat"
    case v15DuetTasks = "v15-duet-tasks"
    case v15DotChronicle = "v15-dot-chronicle"
    case v15CalmEmpty = "v15-calm-empty"
    case v200DuetChat = "v200-duet-chat"
    case v200DuetDrawer = "v200-duet-drawer"
    case v200CloudMemory = "v200-cloud-memory"
    case v200DuetTasks = "v200-duet-tasks"
    case v201ReplyFocus = "v201-reply-focus"
    case v201LongPress = "v201-longpress"
    case v201Thinking = "v201-thinking"
    case v210DocChat = "v210-doc-chat"
    case v210DocSheet = "v210-doc-sheet"
    case v210ChannelHub = "v210-channel-hub"
    case v210TasksBranchDoc = "v210-tasks-branch-doc"
    case v220DuetChat = "v220-duet-chat"
    case v220DuetTasks = "v220-duet-tasks"
    case v220DuetDocSheet = "v220-duet-doc-sheet"
    case v220DuetNotes = "v220-duet-notes"
    case v220DuetWorkspace = "v220-duet-workspace"
    case approvalCard = "approval-card"
    case clarifyCard = "clarify-card"
    case routines

    static var current: PreviewScene? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-ultron-preview"), i + 1 < args.count else { return nil }
        return PreviewScene(rawValue: args[i + 1])
    }

    static let primarySessionID = "demo-primary"
    static let projectChannelSessionID = "demo-1"

    static var sampleHistory: [Conversation] {
        let now = Date()
        return [
            Conversation(
                id: primarySessionID,
                title: "明天上午的会议与写作安排",
                opening: "帮我把明天上午的时间重新排一下，十点有个项目例会，之前留半小时准备材料。",
                answer: "已按节奏更从容的方式为你排好了明天上午的安排。",
                date: now.addingTimeInterval(-6 * 60),
                count: 6
            ),
            Conversation(
                id: "demo-1",
                title: "下周东京出差行程与轻装清单",
                opening: "帮我把周二到周五的交通、会议和晚餐顺一下，尽量留出上午专注时间。",
                answer: "已按机场落地时间重排，周三上午保留了两小时不被打扰的窗口。",
                date: now.addingTimeInterval(-14 * 60),
                count: 10
            ),
            Conversation(
                id: "demo-2",
                title: "阅读笔记：设计系统的温度与克制",
                opening: "整理一下刚才语音转文字里提到的几个核心观点",
                answer: "提炼为三条原则：纸面优先、状态轻语、动效服务于空间感。",
                date: now.addingTimeInterval(-3 * 3600),
                count: 6
            ),
            Conversation(
                id: "demo-3",
                title: "家庭网络与 HTTPS 直连笔记",
                opening: "比较一下 HTTPS + mTLS 直连在移动网络切网时的表现",
                answer: "关键是把无害探活和 UI 渲染解耦，避免每次切回前台都清空画面。",
                date: now.addingTimeInterval(-26 * 3600),
                count: 8
            ),
            Conversation(
                id: "demo-4",
                title: nil,
                opening: "写一封简短得体的英文邮件，礼貌推迟周五下午的设计评审到下周一",
                answer: "Here is a concise draft keeping the tone warm and direct…",
                date: now.addingTimeInterval(-48 * 60),
                count: 4
            ),
            Conversation(
                id: "demo-5",
                title: "周末咖啡豆风味与手冲水温记录",
                opening: "帮我对比一下水洗耶加雪菲和日晒瑰夏在 91°C 下的萃取差异",
                answer: "91°C 对水洗浅烘更友好，花香和柑橘酸质会更干净通透。",
                date: now.addingTimeInterval(-29 * 3600),
                count: 6
            ),
            Conversation(
                id: "demo-6",
                title: "季度阅读书单与高亮摘录整理",
                opening: "帮我把最近读完的三本设计传记按主题归类一下",
                answer: "已按工艺哲学、交互节奏与长期主义三栏归类整理。",
                date: now.addingTimeInterval(-52 * 3600),
                count: 4
            ),
            Conversation(
                id: "demo-7",
                title: "家庭 NAS 定期冷备脚本核对",
                opening: "核对一下增量快照保留策略，确保最近 14 天每天有回滚点",
                answer: "保留 14 天日备 + 4 周周备是最稳妥也最省空间的组合。",
                date: now.addingTimeInterval(-78 * 3600),
                count: 8
            ),
            Conversation(
                id: "demo-8",
                title: "跑步配速与有氧心率区间复盘",
                opening: "这周三次 5 公里轻松跑平均心率 142，配速稳住了",
                answer: "有氧基础很扎实，下周可以保持轻松跑节奏并加一次 20 分钟节奏段。",
                date: now.addingTimeInterval(-104 * 3600),
                count: 5
            ),
            Conversation(
                id: "demo-9",
                title: "护照续签与签证材料核对清单",
                opening: "列一下续签需要提前准备的原件和电子照片规格",
                answer: "已按办理顺序整理好材料清单与预约时间提示。",
                date: now.addingTimeInterval(-148 * 3600),
                count: 3
            ),
            Conversation(
                id: "demo-empty-1",
                title: nil,
                opening: nil,
                answer: nil,
                date: now.addingTimeInterval(-5 * 3600),
                count: 0
            )
        ]
    }

    static var sampleChannels: [ChannelProfile] {
        let now = Date()
        return [
            ChannelProfile(
                id: primarySessionID,
                name: "全部",
                icon: "sparkles",
                tint: .vermilion,
                note: "日常随手问询、日程整理与灵感速记",
                isPrimary: true,
                updatedAt: now.addingTimeInterval(-6 * 60)
            ),
            ChannelProfile(
                id: "demo-1",
                name: "东京出差",
                icon: "airplane",
                tint: .slate,
                note: "周二至周五东京差旅安排，优先给出高效交通路线与轻装建议",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-14 * 60)
            ),
            ChannelProfile(
                id: "demo-2",
                name: "设计系统",
                icon: "paintbrush",
                tint: .coral,
                note: "纸面质感、Liquid Glass 克制原则与动效手感沉淀",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-3 * 3600)
            ),
            ChannelProfile(
                id: "demo-3",
                name: "直连笔记",
                icon: "network",
                tint: .jade,
                note: "HTTPS + mTLS 直连延迟、证书校验与移动网络切网排查记录",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-26 * 3600)
            )
        ]
    }

    static var sampleTrash: [Conversation] {
        let now = Date()
        return [
            Conversation(
                id: "trash-1",
                title: "旧版接口字段核对",
                opening: "帮我确认一下上个月草稿里的字段名",
                answer: "已归档的早期草稿记录。",
                date: now.addingTimeInterval(-120 * 3600),
                count: 5
            )
        ]
    }

    static var sampleLongLines: [Line] {
        [
            Line(
                mine: true,
                text: "帮我把明天上午的时间重新排一下，十点有个项目例会，之前我想留半小时准备材料，之后留一段不被打扰的写作时间，顺便给我一个简洁的 Markdown 模板记录会后行动项。"
            ),
            Line(
                mine: false,
                text: """
                好的，按节奏更从容的方式为你排好了明天上午的安排：

                ## 上午时间安排

                | 时段 | 事项 | 备注 |
                | --- | --- | --- |
                | 09:30 – 10:00 | 准备例会材料 | 核对本周核心指标 |
                | 10:00 – 10:45 | 项目例会 | 记录关键拍板结论 |
                | 11:00 – 12:30 | 专注写作 | 手机静音，不回消息 |

                > 建议在例会结束后留出 15 分钟缓冲，喝杯水、把刚敲定的结论写进模板，再进入专注写作。

                ### 轻量会后记录模板

                - **本周结论**：一句话写清达成了什么共识
                - **我的下一步**：只列 3 件以内最要紧的事
                - **需要跟进的人**：标明截止日期，避免悬而未决

                如果你习惯直接存成笔记，可以用这段结构：

                ```markdown
                # 2026-12-14 项目例会
                1. 核心决策：保留单主舞台设计，优化切网体验
                2. 待办：完成真机手感验证（周三前）
                ```

                需要我再根据下午的日程帮你预留一段整理收尾的时间吗？
                """
            ),
            Line(
                mine: true,
                text: "不用了，这样很清晰。把专注写作改成 11:00 – 12:15 就行。"
            ),
            Line(
                mine: false,
                text: "已记下，专注写作调整为 **11:00 – 12:15**。明天开始前有变动随时告诉我。"
            ),
            Line(
                mine: true,
                text: "顺便帮我拟一句明天开场同步进展的话，克制一点，不要太官方。"
            ),
            Line(
                mine: false,
                text: "可以直接这样开场：\n\n> 「这周主舞台的交互骨架和离线恢复流程已经跑通，今天我们重点对齐阅读节奏和最后几个边角手感，确认完就能进真机验收。」\n\n简短、有推进感，也方便大家直接进入讨论。"
            )
        ]
    }

    static var sampleChannelChatLines: [Line] {
        [
            Line(
                mine: true,
                text: "周二下午两点半羽田落地，住虎之门附近。帮我把当晚和周三上午的节奏顺一下，周三下午三点在涩谷有场 90 分钟会。"
            ),
            Line(
                mine: false,
                text: """
                按羽田落地到入住的真实通勤节奏，帮你把这两天排成最省力的一版：

                ## 周二（抵达日）

                - **14:30 – 15:40** 羽田入境 + 东京单轨转银座线直达虎之门（行李轻装可直接走）
                - **16:00 – 17:30** 酒店放包、洗漱与短暂放空，避免落地就塞满安排
                - **18:30** 步行去新桥/虎之门横丁简单吃一顿，早点休息倒状态

                ## 周三（核心工作日）

                | 时段 | 安排 | 说明 |
                | --- | --- | --- |
                | 09:00 – 11:30 | 上午专注 | 收尾汇报稿 |
                | 12:00 – 13:30 | 午餐休整 | 步行圈内解决 |
                | 14:15 – 14:45 | 银座线直达 | 提前 15 分钟 |
                | 15:00 – 16:30 | 涩谷项目会 | 90 分钟对齐 |

                > 轻装提醒：东京这周夜间降温，带一件可折叠防风外套即可，不用带厚大衣；转换插头日标两脚与国内通用，只带一根高功率 C-to-C 线就够了。
                """
            ),
            Line(
                mine: true,
                text: "很顺手，顺便帮我记一下周四上午留给青山那家书店和团队午饭。"
            ),
            Line(
                mine: false,
                text: "已记在**东京出差**这条线里：周四上午留给青山书店，中午衔接团队午饭。需要我按步行顺路帮你筛两家安静的午餐小馆吗？"
            )
        ]
    }

    // MARK: - v1.0.0 & v1.1.0 Acceptance Preview Fixtures (Strictly In-Memory)

    static var sampleHealthDigest: HealthDigest {
        HealthDigest(
            sleepHours: 7.4,
            todaySteps: 6840,
            activeKilocalories: 420,
            restingHeartRate: 59,
            updatedAt: Date()
        )
    }

    static var sampleTodayHealthSnapshot: TodayBriefSnapshot {
        let base = sampleTodayBriefSnapshot
        return TodayBriefSnapshot(
            todayEvents: base.todayEvents,
            tomorrowEvents: base.tomorrowEvents,
            pendingReminders: base.pendingReminders,
            health: sampleHealthDigest,
            updatedAt: base.updatedAt
        )
    }

    static var sampleTodayBriefSnapshot: TodayBriefSnapshot {
        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        let startOfTomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(86_400)

        func todayAt(_ hour: Int, _ minute: Int) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: startOfToday) ?? now
        }
        func tomorrowAt(_ hour: Int, _ minute: Int) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: startOfTomorrow) ?? startOfTomorrow
        }

        let defaultAfternoon = todayAt(15, 0)
        let afternoonStart: Date
        let afternoonEnd: Date
        if defaultAfternoon > now {
            afternoonStart = defaultAfternoon
            afternoonEnd = todayAt(16, 0)
        } else if let candidate = cal.date(byAdding: .minute, value: 45, to: now),
                  cal.isDateInToday(candidate) {
            let comps = cal.dateComponents([.hour, .minute], from: candidate)
            let roundedMin = ((comps.minute ?? 0) / 15) * 15
            let snapped = todayAt(comps.hour ?? 20, roundedMin)
            afternoonStart = snapped > now ? snapped : candidate
            afternoonEnd = min(
                afternoonStart.addingTimeInterval(45 * 60),
                startOfTomorrow.addingTimeInterval(-60)
            )
        } else {
            afternoonStart = defaultAfternoon
            afternoonEnd = todayAt(16, 0)
        }

        return TodayBriefSnapshot(
            todayEvents: [
                CalendarEventDigest(
                    id: "preview-ev-1",
                    title: "产品与设计节奏评审",
                    startDate: todayAt(10, 0),
                    endDate: todayAt(10, 45)
                ),
                CalendarEventDigest(
                    id: "preview-ev-2",
                    title: "Ultron 1.0 真机手感核对",
                    startDate: afternoonStart,
                    endDate: afternoonEnd
                )
            ],
            tomorrowEvents: [
                CalendarEventDigest(
                    id: "preview-ev-3",
                    title: "周度复盘与下周排期",
                    startDate: tomorrowAt(9, 30),
                    endDate: tomorrowAt(10, 30)
                )
            ],
            pendingReminders: [
                ReminderDigest(
                    id: "preview-rem-1",
                    title: "核对重签 IPA 校验与版本说明",
                    dueDate: todayAt(18, 0),
                    isHighPriority: true
                ),
                ReminderDigest(
                    id: "preview-rem-2",
                    title: "整理东京差旅轻装清单",
                    dueDate: tomorrowAt(12, 0),
                    isHighPriority: false
                ),
                ReminderDigest(
                    id: "preview-rem-3",
                    title: "预约下周牙科复查",
                    dueDate: nil,
                    isHighPriority: false
                )
            ],
            updatedAt: now
        )
    }

    static var sampleMemoryEntries: [MemoryEntry] {
        let now = Date()
        return [
            MemoryEntry(
                category: .style,
                text: "回复先给核心结论，再按要点展开，保持克制简洁，少用感叹号。",
                enabled: true,
                updatedAt: now.addingTimeInterval(-3600)
            ),
            MemoryEntry(
                category: .schedule,
                text: "工作日 09:00–11:30 优先保留为不被打扰的深度写作与编码时段。",
                enabled: true,
                updatedAt: now.addingTimeInterval(-7200)
            ),
            MemoryEntry(
                category: .work,
                text: "平时同时维护 SwiftUI 私人助理客户端与私有服务端，重视真机手感与透明边界。",
                enabled: true,
                updatedAt: now.addingTimeInterval(-14400)
            ),
            MemoryEntry(
                category: .life,
                text: "手冲偏爱浅烘水洗豆，晚间 10 点后不安排高强度任务。",
                enabled: false,
                updatedAt: now.addingTimeInterval(-28800)
            )
        ]
    }

    static var sampleLineageLines: [Line] {
        let now = Date()
        return [
            Line(
                mine: true,
                text: "帮我核对一下今天下午的空档，结合我的专注偏好给出安排建议。"
            ),
            Line(
                mine: false,
                text: "今天下午 13:30–14:50 与 16:15 之后各有完整空档。结合你偏好的深度工作节奏，建议把需要连续思考的收尾核对放在 **16:15–17:30**，会前碎片时段只处理轻量清单。",
                steps: [
                    ActivityStep(
                        id: "preview-step-1",
                        title: "整理本机日程与待办摘要",
                        detail: "识别到今日 2 场日程与 3 项未完成提醒",
                        state: .done,
                        timestamp: now.addingTimeInterval(-180)
                    ),
                    ActivityStep(
                        id: "preview-step-2",
                        title: "核对个人作息与沟通偏好",
                        detail: "已应用 3 条已启用偏好约束",
                        state: .done,
                        timestamp: now.addingTimeInterval(-176)
                    )
                ]
            ),
            Line(
                mine: true,
                text: "好的，顺便把 Ultron 1.0.0 的发布说明草案写入服务端的归档目录。"
            ),
            Line(
                mine: false,
                text: "发布说明草案已整理好，包含端侧日程提醒只读桥接、透明个人偏好账本、执行轨迹胶囊与结构化审批提示。在写入归档文件前，服务端触发了安全确认。",
                steps: [
                    ActivityStep(
                        id: "preview-step-3",
                        title: "生成 v1.0.0 发布说明草案",
                        detail: "已汇总本轮端侧桥接、记忆账本与协议轨迹更新",
                        state: .done,
                        timestamp: now.addingTimeInterval(-28)
                    ),
                    ActivityStep(
                        id: "preview-step-4",
                        title: "写入服务端发布归档",
                        detail: "等待 Hermes 桌面端确认文件写入权限",
                        state: .running,
                        timestamp: now.addingTimeInterval(-12)
                    )
                ]
            )
        ]
    }

    static var sampleApprovalNotice: ApprovalNotice {
        ApprovalNotice(
            kind: .approval,
            title: "确认写入服务端发布归档",
            detail: "Hermes 请求将 Ultron v1.0.0 发布说明写入 releases/v1.0.0.md",
            timestamp: Date()
        )
    }

    static var sampleApprovalRequest: ApprovalRequest {
        ApprovalRequest(
            id: "srq-preview-approval-01",
            sessionID: primarySessionID,
            requestID: "req-preview-01",
            kind: .command,
            command: "git status --short && ./Scripts/check-sessions.sh\n# 验证发布归档前的所有本地改动与会话测试",
            description: "执行会话回归检查并核对工作区状态",
            choices: [.once, .session, .always, .deny],
            risk: "medium",
            toolName: "terminal",
            timestamp: Date()
        )
    }

    static var sampleClarifyRequest: ClarifyRequest {
        ClarifyRequest(
            id: "srq-preview-clarify-01",
            sessionID: primarySessionID,
            questions: [
                ClarifyQuestion(
                    qid: "slot",
                    question: "明天评审会更希望安排在哪个时段？",
                    choices: ["上午 10:00", "下午 14:30", "改到周三"],
                    multiSelect: false
                ),
                ClarifyQuestion(
                    qid: "topics",
                    question: "需要同步哪几项议题？",
                    choices: ["移动端审批交互", "iOS / macOS 打包检查", "云同步回归"],
                    multiSelect: true
                ),
                ClarifyQuestion(
                    qid: "note",
                    question: "还有什么要补充给参会人的吗？",
                    choices: nil,
                    multiSelect: false
                )
            ],
            timestamp: Date()
        )
    }

    // MARK: - v1.2.0 Panoramic Personal Secretary Acceptance Fixtures (Strictly In-Memory)

    static var samplePanoramicHealthDigest: HealthDigest {
        HealthDigest(
            sleepHours: 6.1,
            todaySteps: 6840,
            activeKilocalories: 420,
            restingHeartRate: 61,
            sleep7DayAverageHours: 6.4,
            sleepDebtHours: 2.4,
            latestHRVMs: 42,
            hrv7DayAverageMs: 54,
            weeklyWorkoutCount: 3,
            weeklyWorkoutMinutes: 135,
            mindfulMinutes7Days: 35,
            updatedAt: Date()
        )
    }

    static var sampleNoWatchHealthDigest: HealthDigest {
        HealthDigest(
            sleepHours: nil,
            todaySteps: 5420,
            activeKilocalories: nil,
            restingHeartRate: nil,
            updatedAt: Date()
        )
    }

    static var sampleUpcomingBirthdays: [UpcomingBirthdayDigest] {
        [
            UpcomingBirthdayDigest(
                id: "preview-bday-1",
                displayName: "妈妈",
                organization: "家人",
                daysUntil: 2,
                dateLabel: "农历腊月初八",
                isLunar: true
            ),
            UpcomingBirthdayDigest(
                id: "preview-bday-2",
                displayName: "林嘉诚",
                organization: "设计团队",
                daysUntil: 9,
                dateLabel: "12月22日",
                isLunar: false
            )
        ]
    }

    static var sampleAmbientCity: AmbientDigest {
        AmbientDigest(
            cityName: "上海",
            street: "上海市黄浦区南京东路",
            coordinate: "31.235, 121.475",
            timeZoneLabel: "GMT+8",
            isLowPowerMode: false
        )
    }

    static var samplePanoramicScheduleLoad: ScheduleLoadDigest {
        ScheduleLoadDigest(
            meetingMinutesToday: 165,
            backToBackCount: 1,
            longestFreeBlockLabel: "13:30–16:00（2.5 小时）",
            overdueReminderCount: 1
        )
    }

    static var sampleTodayPanoramicSnapshot: TodayBriefSnapshot {
        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        let startOfTomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(86_400)
        let yesterday = cal.date(byAdding: .day, value: -1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(-86_400)

        func todayAt(_ hour: Int, _ minute: Int) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: startOfToday) ?? now
        }
        func tomorrowAt(_ hour: Int, _ minute: Int) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: startOfTomorrow) ?? startOfTomorrow
        }

        return TodayBriefSnapshot(
            todayEvents: [
                CalendarEventDigest(
                    id: "v12-ev-1",
                    title: "产品与设计节奏评审",
                    startDate: todayAt(10, 0),
                    endDate: todayAt(11, 0)
                ),
                CalendarEventDigest(
                    id: "v12-ev-2",
                    title: "端侧隐私边界与交互走查",
                    startDate: todayAt(11, 10),
                    endDate: todayAt(12, 0)
                ),
                CalendarEventDigest(
                    id: "v12-ev-3",
                    title: "Ultron 1.2 真机手感核对",
                    startDate: todayAt(16, 0),
                    endDate: todayAt(16, 55)
                )
            ],
            tomorrowEvents: [
                CalendarEventDigest(
                    id: "v12-ev-4",
                    title: "周度复盘与下周排期",
                    startDate: tomorrowAt(9, 30),
                    endDate: tomorrowAt(10, 30)
                )
            ],
            pendingReminders: [
                ReminderDigest(
                    id: "v12-rem-1",
                    title: "确认家人周末聚餐地点与订座",
                    dueDate: yesterday,
                    isHighPriority: true
                ),
                ReminderDigest(
                    id: "v12-rem-2",
                    title: "核对 Ultron 1.2.0 个人重签与说明",
                    dueDate: todayAt(18, 0),
                    isHighPriority: true
                ),
                ReminderDigest(
                    id: "v12-rem-3",
                    title: "准备东京差旅轻装清单",
                    dueDate: tomorrowAt(12, 0),
                    isHighPriority: false
                )
            ],
            health: samplePanoramicHealthDigest,
            scheduleLoad: samplePanoramicScheduleLoad,
            upcomingBirthdays: sampleUpcomingBirthdays,
            ambient: sampleAmbientCity,
            updatedAt: now
        )
    }

    static var sampleTodayNoWatchSnapshot: TodayBriefSnapshot {
        let base = sampleTodayPanoramicSnapshot
        return TodayBriefSnapshot(
            todayEvents: base.todayEvents,
            tomorrowEvents: base.tomorrowEvents,
            pendingReminders: base.pendingReminders,
            health: sampleNoWatchHealthDigest,
            scheduleLoad: samplePanoramicScheduleLoad,
            upcomingBirthdays: [],
            ambient: sampleAmbientCity,
            updatedAt: base.updatedAt
        )
    }

    static var sampleSleepSchedule: SleepSchedule {
        SleepSchedule(
            bedtimeMinutes: 23 * 60 + 30,
            wakeMinutes: 7 * 60 + 30,
            gentleReminderEnabled: true
        )
    }

    static var samplePanoramicLifeSignals: [LifeSignal] {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        func todayAt(_ hour: Int, _ minute: Int) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: startOfToday) ?? startOfToday
        }
        return [
            LifeSignal(
                kind: .focusChanged,
                label: "深度工作",
                note: "系统专注模式已开启",
                timestamp: todayAt(9, 15),
                isLateNight: false
            ),
            LifeSignal(
                kind: .wokeUp,
                label: "关闭起床闹钟",
                note: "自动打开今日晨报",
                timestamp: todayAt(7, 38),
                isLateNight: false
            )
        ]
    }

    static var sampleNoWatchLifeSignals: [LifeSignal] {
        let cal = Calendar.current
        let startOfToday = cal.startOfDay(for: Date())
        func todayAt(_ hour: Int, _ minute: Int) -> Date {
            cal.date(bySettingHour: hour, minute: minute, second: 0, of: startOfToday) ?? startOfToday
        }
        return [
            LifeSignal(
                kind: .focusChanged,
                label: "专注处理",
                note: "系统专注模式已开启",
                timestamp: todayAt(9, 30),
                isLateNight: false
            ),
            LifeSignal(
                kind: .wokeUp,
                label: "早晨起床",
                note: nil,
                timestamp: todayAt(8, 22),
                isLateNight: false
            ),
            LifeSignal(
                kind: .appOpened,
                label: "小红书",
                note: "快捷指令静默记录晚睡锚点",
                timestamp: todayAt(1, 12),
                isLateNight: true
            )
        ]
    }

    static var sampleVoiceTranscript: String {
        "明天上午十点前帮我把设计评审材料过一遍，下午一点半到四点尽量别排会"
    }

    static var sampleMemoryChipLines: [Line] {
        [
            Line(
                mine: true,
                text: "以后周三下午尽量别给我排超过半小时的会，我要留时间写代码。"
            ),
            Line(
                mine: false,
                text: "好的，周三下午会优先为你守住连续的编码时段，如果有需要沟通的事项我会建议压缩在半小时以内或调整到其他半天。"
            )
        ]
    }

    static var sampleMemoryCandidate: MemoryCandidate {
        MemoryCandidate(
            category: .schedule,
            text: "周三下午尽量不排超过半小时的会，留时间写代码"
        )
    }

    // MARK: - v1.3.0 Acceptance Preview Fixtures (Strictly In-Memory, Zero Disk/Keychain Pollution)

    static let v13DesignChannelSessionID = "demo-2"

    static var sampleV13Channels: [ChannelProfile] {
        let now = Date()
        return [
            ChannelProfile(
                id: primarySessionID,
                name: "全部",
                icon: "sparkles",
                tint: .vermilion,
                note: "日常随手问询、日程整理与灵感速记",
                isPrimary: true,
                updatedAt: now.addingTimeInterval(-6 * 60)
            ),
            ChannelProfile(
                id: "demo-1",
                name: "东京出差",
                icon: "airplane",
                tint: .slate,
                note: "周二至周五东京差旅安排，优先给出高效交通路线与轻装建议",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-14 * 60)
            ),
            ChannelProfile(
                id: v13DesignChannelSessionID,
                name: "设计系统",
                icon: "paintbrush",
                tint: .blush,
                note: "纸面质感、Liquid Glass 克制原则与动效手感沉淀",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-2 * 60)
            ),
            ChannelProfile(
                id: "demo-3",
                name: "直连笔记",
                icon: "network",
                tint: .jade,
                note: "HTTPS + mTLS 直连延迟与客户端证书排查记录",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-26 * 60)
            )
        ]
    }

    static var sampleV13CollapsedChatLines: [Line] {
        let morningPrompt = """
        请结合我本机脱敏的全景近况，帮我整理一份简洁克制的「今日晨报」。请先用一句话判断今天整体的精力与节奏，再挑出今天最要紧的 2–3 件事与可用来深度工作的空档。

        [本机脱敏全景上下文]
        今日日程：10:00–11:00 产品与设计节奏评审；16:00–16:55 Ultron 1.3 真机手感核对
        待办提醒：核对 1.3.0 发布说明（今日 18:00 · 高优）
        身体恢复：昨夜睡眠 7.4 小时，步数 6,840

        [我的个人偏好]
        - [沟通风格] 回复先给核心结论，再按要点展开，保持克制简洁。
        """

        let manualContextPrompt = """
        结合下午空档和我的专注习惯，帮我重新排一下 13:30 之后的走查顺序。

        [本机脱敏全景上下文]
        今日空档：13:30–16:00（2.5 小时完整窗口）
        高优待办：核对 1.3.0 个人重签与验收截图

        [我的个人偏好]
        - [作息与日程] 深度编码与评审准备优先安排在连续 90 分钟以上的整块时段。
        [请遵守以下规则]
        - 周末不要安排工作与日程
        """

        let quotedReplyPrompt = """
        [引用消息]
        > 13:30–15:10 留给主舞台交互收口，15:20 再开始整理评审要点。

        好，就按这个节奏来，顺便帮我拟一句克制的评审开场。
        """

        return [
            Line(mine: true, text: morningPrompt),
            Line(
                mine: false,
                text: "今天上午节奏紧凑但下午完整：**13:30–15:10 留给主舞台交互收口，15:20 再开始整理评审要点。**"
            ),
            Line(mine: true, text: manualContextPrompt),
            Line(mine: true, text: quotedReplyPrompt),
            Line(
                mine: false,
                text: "已按你的节奏排顺，评审开场可以直接说：「原生 HTTPS + mTLS 极速直连与液态玻璃微交互已经合入，今天我们重点核对真机手感与边界细节。」"
            )
        ]
    }

    static var sampleV13MemoryEntriesWithRules: [MemoryEntry] {
        let now = Date()
        return sampleMemoryEntries + [
            MemoryEntry(
                category: .rule,
                text: "周末不要安排工作与日程",
                enabled: true,
                updatedAt: now.addingTimeInterval(-1800)
            ),
            MemoryEntry(
                category: .rule,
                text: "拒绝日程或邀约前先问我",
                enabled: true,
                updatedAt: now.addingTimeInterval(-5400)
            )
        ]
    }

    static var sampleV13MTLSConfiguration: MTLSConfiguration {
        MTLSConfiguration(
            endpoint: "https://hermes.example.internal",
            serverCertSHA256Pin: "",
            requireClientCertificate: true
        )
    }

    static var sampleV13MTLSIdentity: MTLSIdentitySummary {
        MTLSIdentitySummary(
            commonName: "ultron-iphone-16",
            sha256Prefix: "A4F9:3C81:7E2D:09B4",
            expiresAt: Date().addingTimeInterval(240 * 86_400),
            installedAt: Date().addingTimeInterval(-12 * 86_400)
        )
    }

    // MARK: - v1.5.0 Flagship Companion Acceptance Fixtures (Strictly In-Memory)

    static let v15MovingChannelSessionID = "demo-moving"

    static var sampleV15Channels: [ChannelProfile] {
        let now = Date()
        return [
            ChannelProfile(
                id: primarySessionID,
                name: "全部",
                icon: "sparkles",
                tint: .vermilion,
                note: "日常随手问询、日程整理与灵感速记",
                isPrimary: true,
                updatedAt: now.addingTimeInterval(-4 * 60),
                defaultTone: nil,
                channelRules: []
            ),
            ChannelProfile(
                id: v15MovingChannelSessionID,
                name: "搬家规划",
                icon: "house",
                tint: .coral,
                note: "新居搬迁节点、比价清单与水电交接核对",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-18 * 60),
                defaultTone: .concise,
                channelRules: [
                    "对比方案直接给推荐项与预估预算",
                    "清单按时间倒推并标出最晚截止日"
                ]
            ),
            ChannelProfile(
                id: "demo-1",
                name: "东京出差",
                icon: "airplane",
                tint: .slate,
                note: "周二至周五东京差旅安排，优先给出高效交通路线与轻装建议",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-45 * 60)
            ),
            ChannelProfile(
                id: "demo-2",
                name: "设计系统",
                icon: "paintbrush",
                tint: .blush,
                note: "纸面质感、Liquid Glass 克制原则与动效手感沉淀",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-3 * 3600)
            )
        ]
    }

    static var sampleV15History: [Conversation] {
        let now = Date()
        let movingConv = Conversation(
            id: v15MovingChannelSessionID,
            title: "新居搬家规划与比价清单",
            opening: "帮我按时间节点整理下周搬家的核心准备项",
            answer: "搬家前的三个核心节点帮你理清了，要不要先按这个顺序锁定下来？",
            date: now.addingTimeInterval(-12 * 60),
            count: 6
        )
        return [movingConv] + sampleHistory
    }

    static var sampleV15ChatLines: [Line] {
        [
            Line(
                mine: true,
                text: "在搬家规划里优先按时间节点给可执行清单，不用展开客套。"
            ),
            Line(
                mine: false,
                text: "明白，后续都直接按时间倒推给精简清单。"
            ),
            Line(
                mine: true,
                text: "下周准备搬家，东西不算多，帮我把最关键的准备节点理一版精简清单。"
            ),
            Line(
                mine: false,
                text: """
                搬家前的三个核心节点帮你理清了：

                - **本周五前**：确认搬家公司档期与纸箱数量
                - **下周二晚**：打包非日常物品并按房间贴标
                - **搬家当天**：水电燃气抄表拍照留底

                要不要先按这个顺序锁定下来？
                """
            )
        ]
    }

    static var sampleV15Tasks: [UltronTask] {
        let now = Date()
        return [
            // 1 Awaiting Review (待审阅 · 1)
            UltronTask(
                title: "确认写入搬家比价与档期摘要",
                note: "Hermes 等待确认后将比价结论归档至搬家规划清单",
                status: .awaitingReview,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceLinePreview: "已对比 3 家搬家团队报价与打包服务，建议优先锁定周五上午档期",
                dueLabel: nil,
                createdAt: now.addingTimeInterval(-25 * 60),
                updatedAt: now.addingTimeInterval(-20 * 60),
                isStarred: false
            ),
            // 2 Important Active Tasks (重要任务 · 2)
            UltronTask(
                title: "确认搬家公司档期与纸箱数量",
                note: "优先确认周五上午档期及大件拆装费用",
                status: .active,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceLinePreview: "本周五前：确认搬家公司档期与纸箱数量",
                dueLabel: "周五 18:00",
                createdAt: now.addingTimeInterval(-90 * 60),
                updatedAt: now.addingTimeInterval(-35 * 60),
                isStarred: true
            ),
            UltronTask(
                title: "核对下周东京出差轻装清单",
                note: "带一件可折叠防风外套与高功率 C-to-C 线",
                status: .active,
                channelID: "demo-1",
                channelName: "东京出差",
                sourceLinePreview: "东京这周夜间降温，带一件可折叠防风外套即可",
                dueLabel: "明天 12:00",
                createdAt: now.addingTimeInterval(-3 * 3600),
                updatedAt: now.addingTimeInterval(-70 * 60),
                isStarred: false
            ),
            // 3 Resolved Tasks (已解决 · 3 >)
            UltronTask(
                title: "完成新居宽带迁移预约",
                note: "已预约下周三下午上门装机",
                status: .resolved,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                createdAt: now.addingTimeInterval(-18 * 3600),
                updatedAt: now.addingTimeInterval(-4 * 3600),
                resolvedAt: now.addingTimeInterval(-4 * 3600),
                isStarred: false
            ),
            UltronTask(
                title: "同步本周产品与设计评审结论",
                note: nil,
                status: .resolved,
                channelID: primarySessionID,
                channelName: "全部",
                createdAt: now.addingTimeInterval(-22 * 3600),
                updatedAt: now.addingTimeInterval(-6 * 3600),
                resolvedAt: now.addingTimeInterval(-6 * 3600),
                isStarred: false
            ),
            UltronTask(
                title: "预订羽田往返接送与酒店入住",
                note: nil,
                status: .resolved,
                channelID: "demo-1",
                channelName: "东京出差",
                createdAt: now.addingTimeInterval(-30 * 3600),
                updatedAt: now.addingTimeInterval(-9 * 3600),
                resolvedAt: now.addingTimeInterval(-9 * 3600),
                isStarred: false
            )
        ]
    }

    static var sampleV15TodayPulseSnapshot: TodayBriefSnapshot {
        let base = sampleTodayPanoramicSnapshot
        let calmLoad = ScheduleLoadDigest(
            meetingMinutesToday: 105,
            backToBackCount: 0,
            longestFreeBlockLabel: "13:30–16:00（2.5 小时）",
            overdueReminderCount: 0
        )
        return TodayBriefSnapshot(
            todayEvents: Array(base.todayEvents.prefix(2)),
            tomorrowEvents: base.tomorrowEvents,
            pendingReminders: [],
            health: sampleHealthDigest,
            scheduleLoad: calmLoad,
            upcomingBirthdays: base.upcomingBirthdays,
            ambient: sampleAmbientCity,
            updatedAt: base.updatedAt
        )
    }

    static var sampleV15CalmEmptySnapshot: TodayBriefSnapshot {
        let now = Date()
        let calmLoad = ScheduleLoadDigest(
            meetingMinutesToday: 0,
            backToBackCount: 0,
            longestFreeBlockLabel: "全天舒展",
            overdueReminderCount: 0
        )
        return TodayBriefSnapshot(
            todayEvents: [],
            tomorrowEvents: [],
            pendingReminders: [],
            health: sampleHealthDigest,
            scheduleLoad: calmLoad,
            upcomingBirthdays: [],
            ambient: sampleAmbientCity,
            updatedAt: now
        )
    }

    static var sampleV15ChronicleEntries: [MemoryEntry] {
        let cal = Calendar.current
        let now = Date()
        let startOfThisWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start
            ?? cal.startOfDay(for: now)
        let earlierThisWeek = max(startOfThisWeek.addingTimeInterval(3600), now.addingTimeInterval(-5 * 3600))
        let lastWeekRecent = startOfThisWeek.addingTimeInterval(-2 * 86_400)
        let lastWeekEarlier = startOfThisWeek.addingTimeInterval(-4 * 86_400)

        return [
            MemoryEntry(
                category: .rule,
                text: "搬家与大额采买对比方案时，直接给首选建议与预估预算区间。",
                enabled: true,
                updatedAt: now.addingTimeInterval(-90 * 60),
                provenance: MemoryProvenance(
                    channelName: "搬家规划",
                    snippet: "搬家预算尽量控制在五千以内，对比方案直接给推荐项和预算区间。"
                )
            ),
            MemoryEntry(
                category: .style,
                text: "回复先给核心结论，再按要点展开，保持克制简洁，少用感叹号。",
                enabled: true,
                updatedAt: earlierThisWeek,
                provenance: MemoryProvenance(
                    channelName: "全部",
                    snippet: "平时回复结论先行，克制一点，不要太官方。"
                )
            ),
            MemoryEntry(
                category: .schedule,
                text: "工作日 09:00–11:30 优先保留为不被打扰的深度写作与编码时段。",
                enabled: true,
                updatedAt: lastWeekRecent,
                provenance: MemoryProvenance(
                    channelName: "设计系统",
                    snippet: "上午九点到十一点半尽量别排会，我要留整块时间写代码。"
                )
            ),
            MemoryEntry(
                category: .life,
                text: "手冲偏爱浅烘水洗豆，晚间 10 点后不安排高强度任务。",
                enabled: true,
                updatedAt: lastWeekEarlier,
                provenance: MemoryProvenance(
                    channelName: "搬家规划",
                    snippet: "晚上十点后就收尾休息，不再安排高强度事务。"
                )
            )
        ]
    }

    // MARK: - v2.1.0 Living Documents Acceptance Fixtures (Strictly In-Memory)

    static let v210MovingChecklistDocID = UUID(uuidString: "21000000-0000-4000-8000-000000000001")!
    static let v210MovingQuoteDocID = UUID(uuidString: "21000000-0000-4000-8000-000000000002")!
    static let v210UtilityHandoverDocID = UUID(uuidString: "21000000-0000-4000-8000-000000000003")!
    static let v210FirstWeekBuyDocID = UUID(uuidString: "21000000-0000-4000-8000-000000000004")!
    static let v210TokyoPackingDocID = UUID(uuidString: "21000000-0000-4000-8000-000000000005")!

    static let v210MovingTaskID = UUID(uuidString: "21000000-0000-4000-8000-000000000101")!
    static let v210ReviewTaskID = UUID(uuidString: "21000000-0000-4000-8000-000000000102")!
    static let v210TokyoTaskID = UUID(uuidString: "21000000-0000-4000-8000-000000000103")!

    private static let v210ChecklistV1Markdown = """
    ## 本周五前
    - [x] 确认搬家公司档期与大件拆装报价
    - [x] 提前网购 15 个加厚纸箱与封箱胶带

    ## 下周二晚
    - [ ] 打包非日常衣物并按房间贴标

    ## 搬家当天
    - [ ] 水电燃气抄表拍照留底并结清尾款
    """

    private static let v210ChecklistV2Markdown = """
    ## 本周五前
    - [x] 确认搬家公司档期与大件拆装报价
    - [x] 提前网购 15 个加厚纸箱与封箱胶带
    - [ ] 预约新居保洁与物业搬入登记

    ## 下周二晚
    - [ ] 打包非日常衣物并按房间贴标

    ## 搬家当天
    - [ ] 水电燃气抄表拍照留底并结清尾款
    """

    static var sampleV210DocChatLines: [Line] {
        let v1Doc = UltronDocument(
            id: v210MovingChecklistDocID,
            title: "搬家时间清单",
            kind: .checklist,
            content: v210ChecklistV1Markdown,
            channelID: v15MovingChannelSessionID,
            channelName: "搬家规划",
            version: 1
        )
        let revisionPrompt = DocumentBlockParser.buildRevisionPrompt(
            document: v1Doc,
            instruction: "把周五前的物业搬入登记和保洁预约也补进清单"
        )
        return [
            Line(
                mine: true,
                text: "下周准备搬家，东西不算多，帮我按时间节点整理一份可以逐项打勾的搬家时间清单。"
            ),
            Line(
                mine: false,
                text: """
                搬家前的三个核心节点已经整理进可勾选清单，并同步关联到本周重点任务。随时点开逐项打勾，或在文档里直接提出修改。

                <ultron_doc title="搬家时间清单" kind="checklist">
                \(v210ChecklistV2Markdown)
                </ultron_doc>
                """
            ),
            Line(
                mine: true,
                text: revisionPrompt
            ),
            Line(
                mine: false,
                text: """
                已将「预约新居保洁与物业搬入登记」补充到本周五前节点，搬家时间清单已原地更新至 v2。

                <ultron_doc title="搬家时间清单" kind="checklist">
                \(v210ChecklistV2Markdown)
                </ultron_doc>
                """
            )
        ]
    }

    static var sampleV210Tasks: [UltronTask] {
        let now = Date()
        return [
            UltronTask(
                id: v210ReviewTaskID,
                title: "确认写入搬家比价与档期摘要",
                note: "Hermes 已整理 3 家搬家团队报价与打包服务，确认后锁定周五上午档期",
                status: .awaitingReview,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceLinePreview: "优先推荐蓝犀牛精致搬家方案，预估预算 ¥1,680",
                dueLabel: nil,
                createdAt: now.addingTimeInterval(-25 * 60),
                updatedAt: now.addingTimeInterval(-18 * 60),
                isStarred: false
            ),
            UltronTask(
                id: v210MovingTaskID,
                title: "确认搬家公司档期与纸箱数量",
                note: "优先锁定周五上午档期，并核对大件拆装费用",
                status: .active,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceLinePreview: "本周五前：确认搬家公司档期与纸箱数量",
                dueLabel: "周五 18:00",
                createdAt: now.addingTimeInterval(-90 * 60),
                updatedAt: now.addingTimeInterval(-30 * 60),
                isStarred: true
            ),
            UltronTask(
                id: v210TokyoTaskID,
                title: "核对下周东京出差轻装清单",
                note: "带一件可折叠防风外套与高功率 C-to-C 线",
                status: .active,
                channelID: "demo-1",
                channelName: "东京出差",
                sourceLinePreview: "东京这周夜间降温，带一件可折叠防风外套即可",
                dueLabel: "明天 12:00",
                createdAt: now.addingTimeInterval(-3 * 3600),
                updatedAt: now.addingTimeInterval(-65 * 60),
                isStarred: false
            ),
            UltronTask(
                title: "完成新居宽带迁移预约",
                note: "已预约下周三下午上门装机",
                status: .resolved,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                createdAt: now.addingTimeInterval(-18 * 3600),
                updatedAt: now.addingTimeInterval(-4 * 3600),
                resolvedAt: now.addingTimeInterval(-4 * 3600),
                isStarred: false
            ),
            UltronTask(
                title: "同步本周产品与设计评审结论",
                note: nil,
                status: .resolved,
                channelID: primarySessionID,
                channelName: "全部",
                createdAt: now.addingTimeInterval(-22 * 3600),
                updatedAt: now.addingTimeInterval(-6 * 3600),
                resolvedAt: now.addingTimeInterval(-6 * 3600),
                isStarred: false
            ),
            UltronTask(
                title: "预订羽田往返接送与酒店入住",
                note: nil,
                status: .resolved,
                channelID: "demo-1",
                channelName: "东京出差",
                createdAt: now.addingTimeInterval(-30 * 3600),
                updatedAt: now.addingTimeInterval(-9 * 3600),
                resolvedAt: now.addingTimeInterval(-9 * 3600),
                isStarred: false
            )
        ]
    }

    static func sampleV210Documents(for chatLines: [Line] = []) -> [UltronDocument] {
        let now = Date()
        let sourceLine = chatLines.count > 1 ? chatLines[1] : nil
        let checklistSourceMessageID = sourceLine.map {
            UltronMessageMemo.stableMessageID(sessionID: v15MovingChannelSessionID, text: $0.text)
        }

        let v1Snapshot = DocumentVersionSnapshot(
            version: 1,
            title: "搬家时间清单",
            content: v210ChecklistV1Markdown,
            summary: "把周五前的物业搬入登记和保洁预约也补进清单",
            createdAt: now.addingTimeInterval(-26 * 60)
        )

        return [
            UltronDocument(
                id: v210MovingChecklistDocID,
                title: "搬家时间清单",
                kind: .checklist,
                content: v210ChecklistV2Markdown,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceMessageID: checklistSourceMessageID,
                linkedTaskID: v210MovingTaskID,
                version: 2,
                previousVersions: [v1Snapshot],
                pinned: true,
                createdAt: now.addingTimeInterval(-45 * 60),
                updatedAt: now.addingTimeInterval(-8 * 60)
            ),
            UltronDocument(
                id: v210MovingQuoteDocID,
                title: "搬家公司比价摘要",
                kind: .plan,
                content: """
                ## 推荐方案
                - **首选**：蓝犀牛精致搬家（含 2 名师傅 + 15 个纸箱，预估 ¥1,680）
                - **备选**：货拉拉中面包 + 自行打包（预估 ¥980，需自备缓冲膜）

                ## 预约前确认项
                1. 新旧小区货车地下车库限高（2.2m）
                2. 电梯保护垫是否由物业提供
                """,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceMessageID: nil,
                linkedTaskID: v210ReviewTaskID,
                version: 1,
                previousVersions: [],
                pinned: false,
                createdAt: now.addingTimeInterval(-3 * 3600),
                updatedAt: now.addingTimeInterval(-28 * 60)
            ),
            UltronDocument(
                id: v210UtilityHandoverDocID,
                title: "水电燃气交接纪要",
                kind: .note,
                content: """
                ## 退租现场核对
                - 拍摄水表、电表、燃气表当日读数并同步发房东确认
                - 核对押金原路退还日期与门禁卡归还数量

                > 宽带已预约下周三下午迁移，旧光猫需一并带走。
                """,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceMessageID: nil,
                linkedTaskID: nil,
                version: 1,
                previousVersions: [],
                pinned: false,
                createdAt: now.addingTimeInterval(-6 * 3600),
                updatedAt: now.addingTimeInterval(-2 * 3600)
            ),
            UltronDocument(
                id: v210FirstWeekBuyDocID,
                title: "新居首周必需品",
                kind: .checklist,
                content: """
                ## 入住当天到位
                - [x] 客厅与卧室遮光帘尺寸复核
                - [x] 路由器与千兆网线备齐
                - [x] 厨房基础调味与垃圾袋补齐
                """,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceMessageID: nil,
                linkedTaskID: nil,
                version: 1,
                previousVersions: [],
                pinned: false,
                createdAt: now.addingTimeInterval(-12 * 3600),
                updatedAt: now.addingTimeInterval(-5 * 3600)
            ),
            UltronDocument(
                id: v210TokyoPackingDocID,
                title: "东京出差轻装清单",
                kind: .checklist,
                content: """
                ## 随身与衣物
                - [x] 护照、电子登机牌与 Suica 余额确认
                - [ ] 可折叠防风外套（晚间降温备用）
                - [ ] 65W 氮化镓充电头 + 高功率 C-to-C 线
                - [ ] 商务名片与周三涩谷会议纸质备忘
                """,
                channelID: "demo-1",
                channelName: "东京出差",
                sourceMessageID: nil,
                linkedTaskID: v210TokyoTaskID,
                version: 1,
                previousVersions: [],
                pinned: false,
                createdAt: now.addingTimeInterval(-4 * 3600),
                updatedAt: now.addingTimeInterval(-50 * 60)
            )
        ]
    }

    // MARK: - v2.2.0 1:1 Claude Duet Visual Parity Fixtures (Strictly In-Memory)

    static let v220ResolvedChecklistTaskID = UUID(uuidString: "22000000-0000-4000-8000-000000000101")!
    static let v220PendingTaskID = UUID(uuidString: "22000000-0000-4000-8000-000000000102")!

    static var sampleV220Channels: [ChannelProfile] {
        let now = Date()
        return [
            ChannelProfile(
                id: primarySessionID,
                name: "全部",
                icon: "sparkles",
                tint: .vermilion,
                note: "日常随手问询、日程整理与灵感速记",
                isPrimary: true,
                updatedAt: now.addingTimeInterval(-6 * 60)
            ),
            ChannelProfile(
                id: v15MovingChannelSessionID,
                name: "搬家规划",
                icon: "checkmark.square",
                tint: .blush,
                note: "太仓搬家日程预约、水电网过户与时间清单",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-3 * 60),
                defaultTone: .concise,
                channelRules: [
                    "清单按 12 月 21 日搬家倒推并标出最晚截止日"
                ]
            ),
            ChannelProfile(
                id: "demo-1",
                name: "东京出差",
                icon: "airplane",
                tint: .slate,
                note: "周二至周五东京差旅安排",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-45 * 60)
            ),
            ChannelProfile(
                id: "demo-2",
                name: "设计系统",
                icon: "paintbrush",
                tint: .coral,
                note: "纸面质感、Liquid Glass 克制原则与动效手感沉淀",
                isPrimary: false,
                updatedAt: now.addingTimeInterval(-3 * 3600)
            )
        ]
    }

    static var sampleV220History: [Conversation] {
        let now = Date()
        let movingConv = Conversation(
            id: v15MovingChannelSessionID,
            title: "太仓搬家时间清单与预约",
            opening: "帮我整理 12 月 21 日搬家的时间清单，顺便定好太仓搬家的日期和预约",
            answer: "对，刚才浏览器打开 3 个页面全失败了，电走网上国网和宽带打运营商热线不受影响。",
            date: now.addingTimeInterval(-3 * 60),
            count: 5
        )
        return [movingConv] + sampleHistory
    }

    static var sampleV220DuetChatLines: [Line] {
        [
            Line(
                mine: true,
                text: "帮我整理一份 12 月 21 日搬家的时间清单，顺便把太仓搬家日期和水电网要确认的事理出来。"
            ),
            Line(
                mine: false,
                text: """
                这周最要紧的是通知旧家房东、约好搬家公司、申请宽带移机。太仓水、燃气、宽带的具体办法没查到官方页面，清单里写的是一般做法。

                <ultron_doc title="搬家时间清单" kind="checklist">
                \(v210ChecklistV2Markdown)
                </ultron_doc>
                """
            ),
            Line(
                mine: false,
                text: """
                要跟房东和两边物业确认的事，还有水电网怎么办，都列好了，现在等你回答三件事：

                1. 哪天搬，上午还是下午（21日是周一）
                2. 旧家、新家各是租的还是买的
                3. 两边各在几楼，有没有电梯
                """
            ),
            Line(
                mine: true,
                text: "我发现你刚刚浏览器一直调用失败？"
            ),
            Line(
                mine: false,
                text: """
                对，刚才浏览器打开 3 个页面全失败了，直接抓取也失败了 4 次。

                所以清单里的水、燃气和二手房水电气过户办法都没核实，只是按一般做法写的。电走“网上国网”和宽带打运营商热线这两条不受影响。
                """
            )
        ]
    }

    static var sampleV220FollowUpChips: [FollowUpChip] {
        [
            FollowUpChip(
                id: "v220-fu-retry",
                label: "换个办法再查一次",
                action: .sendPrompt("换个办法再帮我查一下太仓水、燃气和宽带过户的官方办理方式")
            ),
            FollowUpChip(
                id: "v220-fu-call",
                label: "我自己打电话问",
                action: .sendPrompt("我来自己打电话问，帮我把要问水务、燃气和物业的问题列成 3 句简短清单")
            )
        ]
    }

    static var sampleV220Tasks: [UltronTask] {
        let now = Date()
        return [
            UltronTask(
                id: v220PendingTaskID,
                title: "定好太仓搬家的日期和预约",
                note: "哪天搬、上午还是下午，两边房子是租的还是买的",
                status: .awaitingReview,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceLinePreview: "哪天搬、上午还是下午，两边房子是租的还是买的",
                dueLabel: nil,
                createdAt: now.addingTimeInterval(-8 * 60),
                updatedAt: now.addingTimeInterval(-3 * 60),
                isStarred: false
            ),
            UltronTask(
                id: v220ResolvedChecklistTaskID,
                title: "整理搬家时间清单",
                note: "已按 12 月 21 日搬家排到搬家后一周",
                status: .resolved,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                createdAt: now.addingTimeInterval(-45 * 60),
                updatedAt: now.addingTimeInterval(-12 * 60),
                resolvedAt: now.addingTimeInterval(-12 * 60),
                isStarred: false
            ),
            UltronTask(
                title: "比对园区到太仓搬家公司报价",
                note: "蓝犀牛、货拉拉与全包方案已对比完成",
                status: .resolved,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                createdAt: now.addingTimeInterval(-3 * 3600),
                updatedAt: now.addingTimeInterval(-40 * 60),
                resolvedAt: now.addingTimeInterval(-40 * 60),
                isStarred: false
            ),
            UltronTask(
                title: "确认新居宽带移机办理渠道",
                note: "确认运营商热线与网上国网办理路径",
                status: .resolved,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                createdAt: now.addingTimeInterval(-6 * 3600),
                updatedAt: now.addingTimeInterval(-90 * 60),
                resolvedAt: now.addingTimeInterval(-90 * 60),
                isStarred: false
            )
        ]
    }

    static func sampleV220Documents(for chatLines: [Line] = []) -> [UltronDocument] {
        let now = Date()
        let sourceLine = chatLines.count > 1 ? chatLines[1] : nil
        let checklistSourceMessageID = sourceLine.map {
            UltronMessageMemo.stableMessageID(sessionID: v15MovingChannelSessionID, text: $0.text)
        }
        let v1Snapshot = DocumentVersionSnapshot(
            version: 1,
            title: "搬家时间清单",
            content: v210ChecklistV1Markdown,
            summary: "把周五前的物业搬入登记和保洁预约也补进清单",
            createdAt: now.addingTimeInterval(-26 * 60)
        )

        return [
            UltronDocument(
                id: v210MovingChecklistDocID,
                title: "搬家时间清单",
                kind: .checklist,
                content: v210ChecklistV2Markdown,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceMessageID: checklistSourceMessageID,
                linkedTaskID: v220ResolvedChecklistTaskID,
                version: 2,
                previousVersions: [v1Snapshot],
                pinned: true,
                createdAt: now.addingTimeInterval(-45 * 60),
                updatedAt: now.addingTimeInterval(-8 * 60)
            ),
            UltronDocument(
                id: v210MovingQuoteDocID,
                title: "太仓搬家比价摘要",
                kind: .plan,
                content: """
                ## 推荐方案
                - **首选**：蓝犀牛精致搬家（含 2 名师傅 + 15 个纸箱，预估 ¥1,680）
                - **备选**：货拉拉中面包 + 自行打包（预估 ¥980，需自备缓冲膜）

                ## 预约前确认项
                1. 新旧小区货车地下车库限高（2.2m）
                2. 电梯保护垫是否由物业提供
                """,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceMessageID: nil,
                linkedTaskID: nil,
                version: 1,
                previousVersions: [],
                pinned: false,
                createdAt: now.addingTimeInterval(-3 * 3600),
                updatedAt: now.addingTimeInterval(-28 * 60)
            ),
            UltronDocument(
                id: v210UtilityHandoverDocID,
                title: "水电燃气过户备忘",
                kind: .note,
                content: """
                ## 退租与入住核对
                - 拍摄水表、电表、燃气表当日读数并同步发房东确认
                - 电费走「网上国网」在线过户，宽带直接联系运营商热线预约移机
                """,
                channelID: v15MovingChannelSessionID,
                channelName: "搬家规划",
                sourceMessageID: nil,
                linkedTaskID: nil,
                version: 1,
                previousVersions: [],
                pinned: false,
                createdAt: now.addingTimeInterval(-6 * 3600),
                updatedAt: now.addingTimeInterval(-2 * 3600)
            )
        ]
    }

    // MARK: - Routines Preview Fixtures (Strictly In-Memory)

    static var sampleRoutineJobs: [RoutineJob] {
        let cal = Calendar.current
        let now = Date()
        let startOfToday = cal.startOfDay(for: now)
        let startOfTomorrow = cal.date(byAdding: .day, value: 1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(86_400)
        let tomorrowNine = cal.date(bySettingHour: 9, minute: 0, second: 0, of: startOfTomorrow)
            ?? startOfTomorrow.addingTimeInterval(9 * 3600)

        return [
            RoutineJob(
                id: "preview-routine-daily-brief",
                name: "每日早间简报与重点日程汇总",
                promptPreview: "汇总今天的重要日程、待办提醒与天气变化，用三条要点提醒我",
                schedule: "0 9 * * *",
                repeatLabel: "每天",
                deliver: "inbox",
                nextRunAt: tomorrowNine,
                lastRunAt: now.addingTimeInterval(-18 * 60),
                lastStatus: "ok",
                enabled: true,
                state: "active",
                pausedAt: nil
            ),
            RoutineJob(
                id: "preview-routine-weekly-review",
                name: "每周五项目进展周报整理",
                promptPreview: "整理本周各频道的关键决策、已完成任务与下周需要跟进的事项",
                schedule: "30 17 * * 5",
                repeatLabel: "重复",
                deliver: "inbox",
                nextRunAt: nil,
                lastRunAt: now.addingTimeInterval(-5 * 86_400),
                lastStatus: "ok",
                enabled: false,
                state: "paused",
                pausedAt: now.addingTimeInterval(-86_400)
            )
        ]
    }

    static var sampleRoutineInbox: [RoutineInboxItem] {
        let now = Date()
        return [
            RoutineInboxItem(
                sessionID: primarySessionID,
                jobID: "preview-routine-daily-brief",
                jobName: "每日早间简报与重点日程汇总",
                deliveredAt: now.addingTimeInterval(-18 * 60),
                preview: "今天上午 10:00 有项目例会，建议 09:30 前完成材料核对；下午 14:00–16:30 为完整专注时段，适合推进核心方案。",
                unread: true,
                running: false
            )
        ]
    }
}
#endif
