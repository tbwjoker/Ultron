#if !SESSION_TEST
import SwiftUI

// MARK: - Channel Home View (Claude Duet 专属频道主页)

/// 全屏推入式频道主页（Wave 1C / item4）：
/// - 顶栏：左 `<` 返回圆钮，中区静息留空（滚过 Hero 后淡入频道名），右 `🔍` 本频道前端搜索 + `•••` 菜单；
/// - Hero：60pt 圆形频道主题徽章 + 粗体频道名（无统计副标与说明边框卡）；
/// - 重要任务：可折叠 `重要任务 · N ⌄` + 扁平任务行（复用 Wave 0 `TaskStatusIndicatorView`）+ `所有任务 >` / `已解决 · N >` + 绿勾 `一切平静` 暖灰空态卡；
/// - 在此创建的内容：横向滚动白纸微缩文档预览卡（真实协作文档，支持 Zoom 转场源）；
/// - 设置列表：无外框 `指令` 与 `归档频道`（仅自定义频道可归档；主页内绝不提供永久删除，不做插件行）；
/// - 底栏常驻：复用 Wave 0 `AdaptiveComposerContainer` 与 `UltronDockMetrics`（`[频道小图标] 询问关于 <频道名> 的问题 [声波/发送]`）。
@MainActor
struct ChannelHomeView: View {
    let channelID: String?
    let channelName: String
    let channelIcon: String
    let channelTint: ChannelTint
    let isPrimaryChannel: Bool
    let channelNote: String?
    let channelRulesCount: Int
    let channelTone: CommunicationTone?
    let canArchiveChannel: Bool
    let isChannelGenerating: Bool
    let runningTaskIDs: Set<UUID>
    let pendingInputTaskIDs: Set<UUID>
    let recentLines: [Line]

    @ObservedObject var documentStore: DocumentStore
    @ObservedObject var taskStore: TaskStore
    let palette: UltronPalette
    let zoomNamespace: Namespace.ID

    let onBack: () -> Void
    let onOpenInstructions: () -> Void
    let onOpenCustomize: () -> Void
    let onSetPrimary: (() -> Void)?
    let onResyncChannel: (() -> Void)?
    let onArchiveChannel: (() -> Void)?
    let onCreateDocument: () -> Void
    let onOpenDocument: (UltronDocument) -> Void
    let onToggleTaskComplete: (UltronTask) -> Void
    let onRestoreTask: (UltronTask) -> Void
    let onOpenTask: (UltronTask) -> Void
    let onSubmitQuestion: (String) -> Bool
    let onStartVoiceQuestion: () -> Void
    let onSelectSearchLine: ((Line) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isImportantExpanded: Bool = true
    @State private var isResolvedExpanded: Bool = false
    @State private var isSearchPresented: Bool = false
    @State private var pendingSearchSelection: PendingSearchSelection?
    @State private var showCompactTopTitle: Bool = false
    @State private var isViewVisible: Bool = true
    @State private var questionDraft: String = ""
    @State private var composerPrompt: String?
    @State private var completingTaskIDs: Set<UUID> = []
    @State private var completionTasks: [UUID: Task<Void, Never>] = [:]
    @FocusState private var isQuestionFocused: Bool

    private enum PendingSearchSelection {
        case task(UltronTask)
        case document(UltronDocument)
        case line(Line)
    }

    init(
        channelID: String?,
        channelName: String,
        channelIcon: String,
        channelTint: ChannelTint,
        isPrimaryChannel: Bool = false,
        channelNote: String? = nil,
        channelRulesCount: Int = 0,
        channelTone: CommunicationTone? = nil,
        canArchiveChannel: Bool = false,
        isChannelGenerating: Bool = false,
        runningTaskIDs: Set<UUID> = [],
        pendingInputTaskIDs: Set<UUID> = [],
        recentLines: [Line] = [],
        documentStore: DocumentStore,
        taskStore: TaskStore,
        palette: UltronPalette,
        zoomNamespace: Namespace.ID,
        onBack: @escaping () -> Void,
        onOpenInstructions: @escaping () -> Void,
        onOpenCustomize: @escaping () -> Void,
        onSetPrimary: (() -> Void)? = nil,
        onResyncChannel: (() -> Void)? = nil,
        onArchiveChannel: (() -> Void)? = nil,
        onCreateDocument: @escaping () -> Void,
        onOpenDocument: @escaping (UltronDocument) -> Void,
        onToggleTaskComplete: @escaping (UltronTask) -> Void,
        onRestoreTask: @escaping (UltronTask) -> Void,
        onOpenTask: @escaping (UltronTask) -> Void,
        onSubmitQuestion: @escaping (String) -> Bool,
        onStartVoiceQuestion: @escaping () -> Void,
        onSelectSearchLine: ((Line) -> Void)? = nil
    ) {
        self.channelID = channelID
        self.channelName = channelName
        self.channelIcon = channelIcon
        self.channelTint = channelTint
        self.isPrimaryChannel = isPrimaryChannel
        self.channelNote = channelNote
        self.channelRulesCount = max(0, channelRulesCount)
        self.channelTone = channelTone
        self.canArchiveChannel = canArchiveChannel
        self.isChannelGenerating = isChannelGenerating
        self.runningTaskIDs = runningTaskIDs
        self.pendingInputTaskIDs = pendingInputTaskIDs
        self.recentLines = recentLines
        self.documentStore = documentStore
        self.taskStore = taskStore
        self.palette = palette
        self.zoomNamespace = zoomNamespace
        self.onBack = onBack
        self.onOpenInstructions = onOpenInstructions
        self.onOpenCustomize = onOpenCustomize
        self.onSetPrimary = onSetPrimary
        self.onResyncChannel = onResyncChannel
        self.onArchiveChannel = onArchiveChannel
        self.onCreateDocument = onCreateDocument
        self.onOpenDocument = onOpenDocument
        self.onToggleTaskComplete = onToggleTaskComplete
        self.onRestoreTask = onRestoreTask
        self.onOpenTask = onOpenTask
        self.onSubmitQuestion = onSubmitQuestion
        self.onStartVoiceQuestion = onStartVoiceQuestion
        self.onSelectSearchLine = onSelectSearchLine
    }

    // MARK: - Derived Channel Data

    private var cleanChannelID: String? {
        let trimmed = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    private var displayChannelName: String {
        let trimmed = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return isPrimaryChannel ? ChannelStore.primaryChannelName : "频道"
    }

    private var resolvedIcon: String {
        let trimmed = channelIcon.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "sparkles" : trimmed
    }

    private var scopedTasks: [UltronTask] {
        if let cleanChannelID {
            return taskStore.tasks.filter { $0.channelID == cleanChannelID }
        }
        return isPrimaryChannel ? taskStore.tasks : []
    }

    private var unresolvedTasks: [UltronTask] {
        scopedTasks
            .filter { $0.status != .resolved }
            .sorted { lhs, rhs in
                if lhs.status != rhs.status {
                    return lhs.status == .awaitingReview
                }
                if lhs.isStarred != rhs.isStarred {
                    return lhs.isStarred
                }
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return lhs.createdAt > rhs.createdAt
            }
    }

    private var resolvedTasks: [UltronTask] {
        scopedTasks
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

    private var channelDocuments: [UltronDocument] {
        if let cleanChannelID {
            return documentStore.documents(forChannelID: cleanChannelID)
        }
        return isPrimaryChannel ? documentStore.documents(forChannelID: nil) : []
    }

    private var instructionsSummaryText: String {
        if let rawNote = channelNote {
            let firstLine = rawNote
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .split(separator: "\n", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }

            if let firstLine {
                if channelRulesCount > 0 && firstLine.count <= 18 {
                    return "\(firstLine) · \(channelRulesCount) 条规则"
                }
                return firstLine
            }
        }

        var parts: [String] = []
        if let channelTone {
            parts.append("\(channelTone.title)语气")
        }
        if channelRulesCount > 0 {
            parts.append("\(channelRulesCount) 条规则")
        }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        return "告诉 Ultron 在这里该如何工作"
    }

    private var showsArchiveSettingRow: Bool {
        canArchiveChannel && !isPrimaryChannel && onArchiveChannel != nil
    }

    private var isEmptyHome: Bool {
        unresolvedTasks.isEmpty && resolvedTasks.isEmpty && channelDocuments.isEmpty
    }

    // MARK: - Body

    var body: some View {
        let unresolved = unresolvedTasks
        let resolved = resolvedTasks
        let docs = channelDocuments

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 24) {
                channelHeroSection
                    .padding(.horizontal, 20)

                if unresolved.isEmpty && resolved.isEmpty && docs.isEmpty {
                    gettingStartedSection
                        .padding(.horizontal, 20)
                } else {
                    importantTasksSection(unresolved: unresolved, resolved: resolved)
                        .padding(.horizontal, 20)

                    createdDocumentsSection(docs: docs)
                }

                settingsSection
                    .padding(.horizontal, 20)
            }
            .frame(maxWidth: 700, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 26)
            .frame(maxWidth: .infinity)
        }
        .coordinateSpace(name: ChannelHomeScrollCoordinate.name)
        .scrollDismissesKeyboard(.interactively)
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .ultronSafeAreaBar(edge: .top, palette: palette) {
            topNavigationBar
        }
        .ultronSafeAreaBar(edge: .bottom, palette: palette) {
            bottomComposerBar
        }
        .onPreferenceChange(ChannelHomeHeroMaxYKey.self) { heroMaxY in
            let shouldShow = heroMaxY < 6
            guard shouldShow != showCompactTopTitle else { return }
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                showCompactTopTitle = shouldShow
            }
        }
        .onChange(of: resolved.isEmpty) { _, isEmpty in
            if isEmpty && isResolvedExpanded {
                isResolvedExpanded = false
            }
        }
        .onChange(of: cleanChannelID) { _, _ in
            isImportantExpanded = true
            isResolvedExpanded = false
            showCompactTopTitle = false
            questionDraft = ""
            isQuestionFocused = false
        }
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: unresolved)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: resolved)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: docs)
        .modifier(ChannelHomeSearchPresentation(
            isPresented: $isSearchPresented,
            onDismiss: dispatchPendingSearchSelection
        ) {
            ChannelHomeSearchSheet(
                channelName: displayChannelName,
                tasks: scopedTasks,
                documents: docs,
                allTasks: taskStore.tasks,
                allDocuments: documentStore.documents,
                lines: recentLines,
                runningTaskIDs: runningTaskIDs,
                pendingInputTaskIDs: pendingInputTaskIDs,
                palette: palette,
                onSelectTask: { task in
                    pendingSearchSelection = .task(task)
                },
                onSelectDocument: { doc in
                    pendingSearchSelection = .document(doc)
                },
                onSelectLine: onSelectSearchLine == nil ? nil : { line in
                    pendingSearchSelection = .line(line)
                }
            )
        })
        .onAppear {
            isViewVisible = true
        }
        .onDisappear {
            isViewVisible = false
            flushPendingTaskCompletions()
        }
    }

    // MARK: - Top Navigation Bar

    private var topNavigationBar: some View {
        UltronGlassContainer(spacing: 8) {
            ZStack {
                HStack(spacing: 8) {
                    Button {
                        Haptics.tap()
                        isQuestionFocused = false
                        onBack()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .floatingCircleSurface(palette, size: 38)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.93))
                    .accessibilityLabel("返回")

                    Spacer(minLength: 8)

                    Button {
                        Haptics.tap()
                        isQuestionFocused = false
                        isSearchPresented = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(palette.ink)
                            .floatingCircleSurface(palette, size: 38)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.93))
                    .accessibilityLabel("搜索本频道")

                    if !isEmptyHome {
                        moreActionsMenu
                    }
                }

                if showCompactTopTitle {
                    Text(verbatim: displayChannelName)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 92)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
    }

    private var moreActionsMenu: some View {
        Menu {
            Button {
                Haptics.tap()
                isQuestionFocused = false
                onOpenCustomize()
            } label: {
                Label("自定义 #\(displayChannelName)", systemImage: "paintbrush")
            }

            Button {
                Haptics.tap()
                isQuestionFocused = false
                onOpenInstructions()
            } label: {
                Label("指令与规则", systemImage: "doc.text")
            }

            Button {
                Haptics.tap()
                isQuestionFocused = false
                onCreateDocument()
            } label: {
                Label("新建协作文档", systemImage: "doc.badge.plus")
            }

            if (!isPrimaryChannel && onSetPrimary != nil) || onResyncChannel != nil {
                Divider()
            }

            if !isPrimaryChannel, let onSetPrimary {
                Button {
                    Haptics.tap()
                    isQuestionFocused = false
                    onSetPrimary()
                } label: {
                    Label("设为主频道", systemImage: "star")
                }
            }

            if let onResyncChannel {
                Button {
                    Haptics.tap()
                    isQuestionFocused = false
                    onResyncChannel()
                } label: {
                    Label("重新同步", systemImage: "arrow.clockwise")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.ink)
                .floatingCircleSurface(palette, size: 38)
        }
        #if os(macOS)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        #endif
        .accessibilityLabel("更多频道操作")
    }

    // MARK: - Hero Header

    private var channelHeroSection: some View {
        VStack(spacing: 11) {
            ZStack(alignment: .bottomTrailing) {
                ChannelIconBadge(
                    icon: resolvedIcon,
                    tint: channelTint,
                    size: 60,
                    isCircular: true,
                    symbolWeight: .regular,
                    useBubbleWash: true
                )

                if !isPrimaryChannel {
                    Button {
                        Haptics.tap()
                        isQuestionFocused = false
                        onOpenCustomize()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .frame(width: 23, height: 23)
                            .background(palette.surface, in: Circle())
                            .overlay(Circle().stroke(palette.hairline, lineWidth: 0.7))
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.92))
                    .offset(x: 5, y: 4)
                    .accessibilityLabel("自定义频道")
                }
            }

            Text(verbatim: displayChannelName)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ChannelHomeHeroMaxYKey.self,
                            value: proxy.size.height > 0
                                ? proxy.frame(in: .named(ChannelHomeScrollCoordinate.name)).maxY
                                : 999
                        )
                    }
                }

            Text(channelNote?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                 ? channelNote!.trimmingCharacters(in: .whitespacesAndNewlines)
                 : "告诉 Ultron 您需要什么，并在此处查看进展。")
                .font(.system(size: 13))
                .foregroundStyle(palette.tertiaryInk)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 30)

            if isChannelGenerating {
                HStack(spacing: 6) {
                    PulseDot(color: channelTint.foreground(for: palette.scheme), size: 5.5, active: isViewVisible)
                    ShimmerText(
                        "当前会话正在处理中…",
                        font: .caption,
                        baseColor: palette.secondaryInk,
                        active: isViewVisible
                    )
                }
                .padding(.top, -3)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
    }

    private var gettingStartedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("从这里开始")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.ink)

            VStack(spacing: 0) {
                gettingStartedRow("交办任务", subtitle: "告诉 Ultron 您希望推进的事情", prompt: "描述任务")
                Divider().padding(.leading, 44)
                gettingStartedRow("安排定期任务", subtitle: "定期重复的查看或提醒", prompt: "描述要重复执行的内容及执行时间")
                Divider().padding(.leading, 44)
                gettingStartedRow("创作内容", subtitle: "一个页面、一份演示文稿或一张图片", prompt: "描述您想制作的内容")
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(palette.hairline, lineWidth: 0.7))
        }
    }

    private func gettingStartedRow(_ title: String, subtitle: String, prompt: String) -> some View {
        Button {
            Haptics.tap()
            composerPrompt = prompt
            isQuestionFocused = true
        } label: {
            HStack(spacing: 11) {
                Image(systemName: title == "交办任务" ? "checklist" : title == "安排定期任务" ? "clock" : "doc.on.doc")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(channelTint.foreground(for: palette.scheme))
                    .frame(width: 23)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.ink)
                    Text(subtitle).font(.system(size: 11.5)).foregroundStyle(palette.tertiaryInk).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.down.left")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.tertiaryInk)
            }
            .padding(.horizontal, 13)
            .frame(minHeight: 57)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 重要任务 Section

    private func importantTasksSection(unresolved: [UltronTask], resolved: [UltronTask]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            importantTasksHeader(unresolvedCount: unresolved.count)

            if unresolved.isEmpty {
                ChannelTasksCalmEmptyCard(palette: palette)
                    .transition(.opacity)
            } else if isImportantExpanded {
                LazyVStack(alignment: .leading, spacing: 15) {
                    ForEach(unresolved) { task in
                        unresolvedTaskRow(task)
                    }
                }
                .transition(.opacity)
            }

            if !resolved.isEmpty {
                resolvedDisclosureSection(
                    resolved: resolved,
                    hasUnresolved: !unresolved.isEmpty
                )
            }
        }
    }

    @ViewBuilder
    private func importantTasksHeader(unresolvedCount: Int) -> some View {
        if unresolvedCount > 0 {
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    isImportantExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4.5) {
                    Text("重要任务")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(palette.secondaryInk)

                    Text("· \(unresolvedCount)")
                        .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(palette.secondaryInk)
                        .contentTransition(.numericText(value: Double(unresolvedCount)))

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(isImportantExpanded ? 0 : -90))
                        .padding(.leading, 1)

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重要任务，共 \(unresolvedCount) 项")
            .accessibilityHint(isImportantExpanded ? "轻点折叠任务列表" : "轻点展开任务列表")
        } else {
            Text("重要任务")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.vertical, 2)
        }
    }

    private func unresolvedTaskRow(_ task: UltronTask) -> some View {
        let isCompleting = completingTaskIDs.contains(task.id)
        let isRunning = runningTaskIDs.contains(task.id)
        let hasPendingInput = pendingInputTaskIDs.contains(task.id)
        let indicatorState = TaskIndicatorState.resolve(
            for: task,
            isRunning: isRunning,
            isCompleting: isCompleting,
            hasPendingInputRequest: hasPendingInput
        )
        let subtitle = taskSubtitlePresentation(for: task, indicatorState: indicatorState)

        return HStack(alignment: .top, spacing: 12) {
            Button {
                triggerTaskCompletion(task)
            } label: {
                TaskStatusIndicatorView(
                    state: indicatorState,
                    size: .row,
                    palette: palette,
                    isActive: isViewVisible,
                    phaseSeed: task.id.hashValue
                )
                .padding(.top, 0.5)
                .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .disabled(isCompleting)
            .accessibilityLabel("完成任务「\(task.trimmedTitle)」")

            Button {
                Haptics.tap()
                isQuestionFocused = false
                onOpenTask(task)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: task.trimmedTitle)
                            .font(.system(size: 15.5, weight: .semibold))
                            .strikethrough(isCompleting, color: palette.tertiaryInk.opacity(0.75))
                            .foregroundStyle(isCompleting ? palette.tertiaryInk : palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 6)

                        Text(ChannelHomeDateFormatters.relativeDate(task.updatedAt))
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                            .lineLimit(1)
                    }

                    if let attributed = subtitle {
                        Text(attributed)
                            .font(.system(size: 13))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .opacity(isCompleting ? 0.72 : 1.0)
    }

    private func resolvedDisclosureSection(resolved: [UltronTask], hasUnresolved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    isResolvedExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4.5) {
                    if hasUnresolved {
                        Text("所有任务")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(palette.secondaryInk)
                    } else {
                        Text("已解决")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(palette.secondaryInk)
                        Text("· \(resolved.count)")
                            .font(.system(size: 13.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(palette.secondaryInk)
                            .contentTransition(.numericText(value: Double(resolved.count)))
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(isResolvedExpanded ? 90 : 0))
                        .padding(.leading, 1)

                    Spacer(minLength: 0)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasUnresolved ? "查看所有任务，含 \(resolved.count) 项已解决" : "已解决，共 \(resolved.count) 项")
            .accessibilityHint(isResolvedExpanded ? "轻点收起已解决任务" : "轻点展开已解决任务")

            if isResolvedExpanded {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(resolved) { task in
                        resolvedTaskRow(task)
                    }
                }
                .padding(.top, 2)
                .transition(.opacity)
            }
        }
    }

    private func resolvedTaskRow(_ task: UltronTask) -> some View {
        let displayDate = task.resolvedAt ?? task.updatedAt
        let summary = task.trimmedNote ?? task.sourceLinePreview ?? task.dueLabel

        return HStack(alignment: .top, spacing: 12) {
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    onRestoreTask(task)
                }
            } label: {
                TaskStatusIndicatorView(
                    state: .resolved,
                    size: .row,
                    palette: palette,
                    isActive: false,
                    phaseSeed: task.id.hashValue
                )
                .padding(.top, 0.5)
                .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重新打开任务「\(task.trimmedTitle)」")

            Button {
                Haptics.tap()
                isQuestionFocused = false
                onOpenTask(task)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: task.trimmedTitle)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(palette.secondaryInk)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 6)

                        Text(ChannelHomeDateFormatters.relativeDate(displayDate))
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                            .lineLimit(1)
                    }

                    if let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                        Text(verbatim: "已解决 · \(summary)")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.tertiaryInk)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else {
                        Text("已解决")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.tertiaryInk)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func taskSubtitlePresentation(
        for task: UltronTask,
        indicatorState: TaskIndicatorState
    ) -> AttributedString? {
        let detailParts: [String] = [
            task.dueLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
            task.trimmedNote ?? task.sourceLinePreview?.trimmingCharacters(in: .whitespacesAndNewlines)
        ].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        let summary = detailParts.isEmpty ? nil : detailParts.joined(separator: " · ")

        switch indicatorState {
        case .completing:
            return Self.makeStatusSubtitle(
                prefix: "已完成",
                summary: summary,
                prefixColor: palette.taskReviewEmerald,
                summaryColor: palette.tertiaryInk
            )
        case .inProgress:
            return Self.makeStatusSubtitle(
                prefix: "进行中",
                summary: summary,
                prefixColor: palette.taskRunningArc,
                summaryColor: palette.tertiaryInk
            )
        case .awaitingReview(needsInput: true):
            return Self.makeStatusSubtitle(
                prefix: "需要您输入",
                summary: summary,
                prefixColor: palette.taskNeedsInputAmber,
                summaryColor: palette.tertiaryInk
            )
        case .awaitingReview(needsInput: false):
            return Self.makeStatusSubtitle(
                prefix: "待审阅",
                summary: summary,
                prefixColor: palette.taskReviewEmerald,
                summaryColor: palette.tertiaryInk
            )
        case .todo:
            if let summary {
                return Self.makeStatusSubtitle(
                    prefix: "待办",
                    summary: summary,
                    prefixColor: palette.secondaryInk,
                    summaryColor: palette.tertiaryInk
                )
            }
            return Self.makeStatusSubtitle(
                prefix: "待办",
                summary: nil,
                prefixColor: palette.tertiaryInk,
                summaryColor: palette.tertiaryInk
            )
        case .resolved:
            return Self.makeStatusSubtitle(
                prefix: "已解决",
                summary: summary,
                prefixColor: palette.tertiaryInk,
                summaryColor: palette.tertiaryInk
            )
        }
    }

    private static func makeStatusSubtitle(
        prefix: String,
        summary: String?,
        prefixColor: Color,
        summaryColor: Color
    ) -> AttributedString {
        var result = AttributedString(prefix)
        result.foregroundColor = prefixColor
        if let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            var separator = AttributedString(" · ")
            separator.foregroundColor = prefixColor.opacity(0.72)
            result.append(separator)

            var body = AttributedString(summary)
            body.foregroundColor = summaryColor
            result.append(body)
        }
        return result
    }

    // MARK: - Task Completion 240ms Pop & Flush

    private func triggerTaskCompletion(_ task: UltronTask) {
        guard !completingTaskIDs.contains(task.id),
              let liveTask = taskStore.tasks.first(where: { $0.id == task.id }),
              liveTask.status != .resolved else { return }
        let taskID = liveTask.id
        Haptics.success()
        if reduceMotion {
            commitTaskCompletion(taskID: taskID)
            return
        }
        UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
            completingTaskIDs.insert(taskID)
        }
        completionTasks[taskID]?.cancel()
        completionTasks[taskID] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            completionTasks.removeValue(forKey: taskID)
            guard completingTaskIDs.remove(taskID) != nil else { return }
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                commitTaskCompletion(taskID: taskID)
            }
        }
    }

    private func commitTaskCompletion(taskID: UUID) {
        guard let latest = taskStore.tasks.first(where: { $0.id == taskID }),
              latest.status != .resolved else { return }
        onToggleTaskComplete(latest)
    }

    private func flushPendingTaskCompletions() {
        let pendingIDs = Array(completingTaskIDs)
        for pending in completionTasks.values {
            pending.cancel()
        }
        completionTasks.removeAll()
        completingTaskIDs.removeAll()
        for id in pendingIDs {
            commitTaskCompletion(taskID: id)
        }
    }

    // MARK: - 在此创建的内容 Section (Horizontal Paper Cards)

    private func createdDocumentsSection(docs: [UltronDocument]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("在此创建的内容")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(palette.ink)

                Spacer(minLength: 8)

                Button {
                    Haptics.tap()
                    isQuestionFocused = false
                    onCreateDocument()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("新建")
                            .font(.footnote.weight(.medium))
                    }
                    .foregroundStyle(palette.secondaryInk)
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("在此频道新建文档")
            }
            .padding(.horizontal, 20)

            if docs.isEmpty {
                emptyDocumentsPlaceholder
                    .padding(.horizontal, 20)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(docs) { doc in
                            ChannelDocumentPaperCard(
                                document: doc,
                                palette: palette,
                                onTap: {
                                    isQuestionFocused = false
                                    onOpenDocument(doc)
                                }
                            )
                            .ultronZoomSource(
                                id: "hub-\(doc.id.uuidString)",
                                in: zoomNamespace,
                                cornerRadius: 13
                            )
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var emptyDocumentsPlaceholder: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(palette.tertiaryInk)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("还没有在此创建文档")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)

                Text("与 Ultron 整理清单、方案或草稿后，会以文档卡片沉淀在这里。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(2.5)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Frameless Settings Rows (指令 / 归档频道)

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.6)
                .padding(.bottom, 6)

            Button {
                Haptics.tap()
                isQuestionFocused = false
                onOpenInstructions()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 17.5, weight: .regular))
                        .foregroundStyle(palette.ink.opacity(0.86))
                        .frame(width: 22, alignment: .center)
                        .accessibilityHidden(true)

                    Text("指令")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: true, vertical: false)

                    Text(verbatim: instructionsSummaryText)
                        .font(.system(size: 14))
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(palette.tertiaryInk.opacity(0.75))
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("频道指令，\(instructionsSummaryText)")

            if showsArchiveSettingRow, let onArchiveChannel {
                Button {
                    Haptics.soft()
                    isQuestionFocused = false
                    onArchiveChannel()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "archivebox")
                            .font(.system(size: 17.5, weight: .regular))
                            .foregroundStyle(palette.ink.opacity(0.86))
                            .frame(width: 22, alignment: .center)
                            .accessibilityHidden(true)

                        Text("归档频道")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(palette.ink)

                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("归档频道 \(displayChannelName)")
                .accessibilityHint("归档后可随时在底部提示或已归档列表中撤销恢复")
            }
        }
    }

    // MARK: - Bottom Channel Composer Bar (AdaptiveComposerContainer + UltronDockMetrics)

    private var bottomComposerBar: some View {
        let hasDraft = !questionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return AdaptiveComposerContainer(
            text: questionDraft,
            sessionIdentity: cleanChannelID ?? "__channel_home_primary__",
            hasLeading: true,
            leadingReserveWidth: 24,
            trailingTypingReserveWidth: UltronDockMetrics.composerActionSize,
            isFocused: isQuestionFocused,
            palette: palette,
            horizontalSpacing: 8,
            stackedFieldHorizontalInset: 2,
            inlineFieldLeadingInset: 0,
            contentLeadingPadding: 14,
            contentTrailingPadding: 7,
            contentVerticalPadding: 7,
            appliesGlassShell: true,
            leading: {
                Image("Ultron")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                    .clipShape(Circle())
                    .accessibilityLabel("Ultron")
            },
            field: {
                TextField(
                    composerPrompt ?? "询问关于 \(displayChannelName) 的问题",
                    text: $questionDraft,
                    axis: .vertical
                )
                .font(.body)
                .foregroundStyle(palette.ink)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .focused($isQuestionFocused)
                #if os(macOS)
                .onSubmit {
                    submitQuestionIfPossible()
                }
                #endif
                .accessibilityLabel("询问关于 \(displayChannelName) 的问题")
            },
            trailing: {
                Button {
                    if hasDraft {
                        submitQuestionIfPossible()
                    } else {
                        Haptics.tap()
                        isQuestionFocused = false
                        onStartVoiceQuestion()
                    }
                } label: {
                    Image(systemName: hasDraft ? "arrow.up" : "mic.fill")
                        .font(.system(size: hasDraft ? 15 : 14, weight: hasDraft ? .bold : .semibold))
                        .foregroundStyle(hasDraft ? palette.composerActionForeground : Color.white)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(
                            width: UltronDockMetrics.composerActionSize,
                            height: UltronDockMetrics.composerActionSize
                        )
                        .background(hasDraft ? palette.composerActionFill : palette.ink, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .accessibilityLabel(
                    hasDraft
                        ? "发送问题到 \(displayChannelName)"
                        : "语音询问关于 \(displayChannelName) 的问题"
                )
            }
        )
        .frame(maxWidth: 700)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private func submitQuestionIfPossible() {
        let trimmed = questionDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Haptics.tap()
        if onSubmitQuestion(trimmed) {
            questionDraft = ""
            isQuestionFocused = false
        }
    }

    private func dispatchPendingSearchSelection() {
        guard let selection = pendingSearchSelection else { return }
        pendingSearchSelection = nil
        switch selection {
        case .task(let task):
            onOpenTask(task)
        case .document(let doc):
            onOpenDocument(doc)
        case .line(let line):
            onSelectSearchLine?(line)
        }
    }
}

// MARK: - Horizontal White-Paper Miniature Document Card

/// 横向滚动的白纸微缩文档预览卡（上：纸面排版微缩窗 170×112pt；下：外置标题 + 类型·相对时间）
@MainActor
struct ChannelDocumentPaperCard: View {
    let document: UltronDocument
    let palette: UltronPalette
    let onTap: () -> Void

    init(
        document: UltronDocument,
        palette: UltronPalette,
        onTap: @escaping () -> Void
    ) {
        self.document = document
        self.palette = palette
        self.onTap = onTap
    }

    private var resolvedTitle: String {
        let trimmed = document.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名\(document.kind.title)" : trimmed
    }

    private var previewEntries: [MiniatureDocumentLine] {
        Self.extractMiniatureLines(from: document.content, limit: 7)
    }

    var body: some View {
        let entries = previewEntries

        Button {
            Haptics.tap()
            onTap()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                paperPreviewWindow(entries: entries)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(verbatim: resolvedTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Text("\(document.kind.title) · \(ChannelHomeDateFormatters.relativeDate(document.updatedAt))")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.top, 7.5)
                .padding(.horizontal, 1)
            }
            .frame(width: 170, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.975))
        .accessibilityLabel("打开\(document.kind.title)：\(resolvedTitle)")
    }

    private func paperPreviewWindow(entries: [MiniatureDocumentLine]) -> some View {
        let palette = UltronPalette(scheme: .light)
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

        return ZStack(alignment: .topLeading) {
            shape.fill(palette.surface)

            VStack(alignment: .leading, spacing: 3.5) {
                Text(verbatim: resolvedTitle)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(palette.ink.opacity(0.88))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(ChannelHomeDateFormatters.shortDate(document.updatedAt))
                    .font(.system(size: 6.5).monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk.opacity(0.82))
                    .lineLimit(1)

                if entries.isEmpty {
                    Spacer(minLength: 4)
                    Text("空白\(document.kind.title)")
                        .font(.system(size: 8))
                        .foregroundStyle(palette.tertiaryInk.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 2.5) {
                        ForEach(entries) { entry in
                            miniatureLineView(entry)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 11)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .frame(width: 170, height: 112, alignment: .topLeading)
        }
        .frame(width: 170, height: 112)
        .overlay(alignment: .bottom) {
            LinearGradient(
                stops: [
                    .init(color: palette.surface.opacity(0.0), location: 0.0),
                    .init(color: palette.surface.opacity(0.92), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 20)
            .allowsHitTesting(false)
        }
        .clipShape(shape)
        .overlay(
            shape.stroke(palette.hairline, lineWidth: 0.75)
        )
        .shadow(
            color: palette.isDark ? .clear : palette.contactShadow,
            radius: 4,
            x: 0,
            y: 1.5
        )
    }

    @ViewBuilder
    private func miniatureLineView(_ entry: MiniatureDocumentLine) -> some View {
        let palette = UltronPalette(scheme: .light)
        switch entry.kind {
        case .heading:
            Text(verbatim: entry.text)
                .font(.system(size: 7.5, weight: .semibold))
                .foregroundStyle(palette.ink.opacity(0.82))
                .lineLimit(1)
                .truncationMode(.tail)
        case .checklist(let checked):
            HStack(alignment: .center, spacing: 3.5) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(checked ? palette.taskReviewEmerald.opacity(0.82) : Color.clear)
                    .overlay(
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .stroke(
                                checked ? palette.taskReviewEmerald : palette.tertiaryInk.opacity(0.55),
                                lineWidth: 0.65
                            )
                    )
                    .frame(width: 5.5, height: 5.5)

                Text(verbatim: entry.text)
                    .font(.system(size: 7))
                    .foregroundStyle(checked ? palette.tertiaryInk : palette.secondaryInk)
                    .strikethrough(checked, color: palette.tertiaryInk.opacity(0.7))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        case .bullet:
            HStack(alignment: .center, spacing: 3.5) {
                Circle()
                    .fill(palette.tertiaryInk.opacity(0.7))
                    .frame(width: 2.5, height: 2.5)

                Text(verbatim: entry.text)
                    .font(.system(size: 7))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        case .code:
            Text(verbatim: entry.text)
                .font(.system(size: 6.5, design: .monospaced))
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 4)
                .padding(.vertical, 1.5)
                .background(palette.codeSurface, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
        case .body:
            Text(verbatim: entry.text)
                .font(.system(size: 7))
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(2)
                .truncationMode(.tail)
        }
    }

    private struct MiniatureDocumentLine: Identifiable {
        enum Kind {
            case heading
            case checklist(checked: Bool)
            case bullet
            case code
            case body
        }

        let id: String
        let kind: Kind
        let text: String
    }

    /// 仅解析文档前 18 行以保持 O(1) 渲染开销，输出真实文档排版微缩行。
    private static func extractMiniatureLines(from content: String, limit: Int) -> [MiniatureDocumentLine] {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        let headContent = trimmed
            .split(separator: "\n", maxSplits: 18, omittingEmptySubsequences: false)
            .prefix(18)
            .joined(separator: "\n")

        let sections = DocumentBlockParser.parseSections(headContent)
        var result: [MiniatureDocumentLine] = []
        result.reserveCapacity(limit)

        for section in sections {
            if let heading = section.heading {
                let cleaned = stripInlineMarkdown(heading)
                if !cleaned.isEmpty {
                    result.append(MiniatureDocumentLine(id: "h-\(section.id)", kind: .heading, text: cleaned))
                    if result.count >= limit { return result }
                }
            }

            for block in section.blocks {
                switch block {
                case .checklist(let id, _, let checked, let text):
                    let cleaned = stripInlineMarkdown(text)
                    if !cleaned.isEmpty {
                        result.append(MiniatureDocumentLine(id: id, kind: .checklist(checked: checked), text: cleaned))
                    }
                case .bullet(let id, _, let text):
                    let cleaned = stripInlineMarkdown(text)
                    if !cleaned.isEmpty {
                        result.append(MiniatureDocumentLine(id: id, kind: .bullet, text: cleaned))
                    }
                case .numbered(let id, _, let number, let text):
                    let cleaned = stripInlineMarkdown(text)
                    if !cleaned.isEmpty {
                        result.append(MiniatureDocumentLine(id: id, kind: .body, text: "\(number) \(cleaned)"))
                    }
                case .paragraph(let id, let text):
                    let cleaned = stripInlineMarkdown(text.replacingOccurrences(of: "\n", with: " "))
                    if !cleaned.isEmpty {
                        result.append(MiniatureDocumentLine(id: id, kind: .body, text: cleaned))
                    }
                case .quote(let id, let text):
                    let cleaned = stripInlineMarkdown(text.replacingOccurrences(of: "\n", with: " "))
                    if !cleaned.isEmpty {
                        result.append(MiniatureDocumentLine(id: id, kind: .body, text: cleaned))
                    }
                case .code(let id, _, let code):
                    let firstCodeLine = code
                        .split(separator: "\n", omittingEmptySubsequences: true)
                        .first
                        .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
                    if !firstCodeLine.isEmpty {
                        result.append(MiniatureDocumentLine(id: id, kind: .code, text: firstCodeLine))
                    }
                case .divider:
                    continue
                }
                if result.count >= limit { return result }
            }
        }
        return result
    }

    private static func stripInlineMarkdown(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Calm Empty Tasks Card (一切平静)

/// 无待办任务时的暖灰圆角空态卡（薄荷绿实心圆白勾 + 「一切平静」+ 「目前没有紧急事项。」）
struct ChannelTasksCalmEmptyCard: View {
    let palette: UltronPalette

    init(palette: UltronPalette) {
        self.palette = palette
    }

    private var badgeFill: Color {
        palette.isDark
            ? palette.taskReviewEmerald
            : Color(red: 0.345, green: 0.725, blue: 0.439)
    }

    var body: some View {
        VStack(spacing: 6.5) {
            ZStack {
                Circle()
                    .fill(badgeFill)
                    .frame(width: 28, height: 28)

                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.white)
            }
            .padding(.bottom, 2)

            Text("一切平静")
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(palette.ink)

            Text("目前没有紧急事项。")
                .font(.system(size: 12.5))
                .foregroundStyle(palette.tertiaryInk)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 124)
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("一切平静，目前没有紧急事项。")
    }
}

private struct ChannelHomeSearchPresentation<SearchContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    let onDismiss: () -> Void
    @ViewBuilder let searchContent: () -> SearchContent

    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(isPresented: $isPresented, onDismiss: onDismiss, content: searchContent)
        #else
        content.sheet(isPresented: $isPresented, onDismiss: onDismiss, content: searchContent)
        #endif
    }
}

// MARK: - Channel Local Search Sheet

/// 频道内本地搜索 Sheet（纯客户端过滤本频道任务、文档与已加载消息，不额外请求网络）
@MainActor
struct ChannelHomeSearchSheet: View {
    let channelName: String
    let tasks: [UltronTask]
    let documents: [UltronDocument]
    let allTasks: [UltronTask]
    let allDocuments: [UltronDocument]
    let lines: [Line]
    let runningTaskIDs: Set<UUID>
    let pendingInputTaskIDs: Set<UUID>
    let palette: UltronPalette
    let onSelectTask: (UltronTask) -> Void
    let onSelectDocument: (UltronDocument) -> Void
    let onSelectLine: ((Line) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var isScopeRemoved: Bool = false
    @State private var hasAppliedInitialFocus: Bool = false
    @FocusState private var isSearchFocused: Bool

    init(
        channelName: String,
        tasks: [UltronTask],
        documents: [UltronDocument],
        allTasks: [UltronTask] = [],
        allDocuments: [UltronDocument] = [],
        lines: [Line],
        runningTaskIDs: Set<UUID> = [],
        pendingInputTaskIDs: Set<UUID> = [],
        palette: UltronPalette,
        onSelectTask: @escaping (UltronTask) -> Void,
        onSelectDocument: @escaping (UltronDocument) -> Void,
        onSelectLine: ((Line) -> Void)? = nil
    ) {
        self.channelName = channelName
        self.tasks = tasks
        self.documents = documents
        self.allTasks = allTasks
        self.allDocuments = allDocuments
        self.lines = lines
        self.runningTaskIDs = runningTaskIDs
        self.pendingInputTaskIDs = pendingInputTaskIDs
        self.palette = palette
        self.onSelectTask = onSelectTask
        self.onSelectDocument = onSelectDocument
        self.onSelectLine = onSelectLine
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var displayChannelName: String {
        let trimmed = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "当前频道" : trimmed
    }

    private var matchedTasks: [UltronTask] {
        guard !trimmedQuery.isEmpty else { return [] }
        return (isScopeRemoved ? allTasks : tasks).filter { $0.matches(trimmedQuery) }
    }

    private var matchedDocuments: [UltronDocument] {
        guard !trimmedQuery.isEmpty else { return [] }
        return (isScopeRemoved ? allDocuments : documents).filter { $0.matches(trimmedQuery) }
    }

    private struct MatchedLine: Identifiable {
        let line: Line
        let snippet: String
        var id: UUID { line.id }
    }

    private var matchedLines: [MatchedLine] {
        guard !trimmedQuery.isEmpty, !isScopeRemoved else { return [] }
        return lines.compactMap { line in
            let readable = Self.readableText(for: line)
            guard !readable.isEmpty, readable.localizedCaseInsensitiveContains(trimmedQuery) else {
                return nil
            }
            return MatchedLine(line: line, snippet: readable)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    if trimmedQuery.isEmpty {
                        idleScopeNotice
                            .padding(.horizontal, 18)
                            .padding(.top, 18)
                    } else if matchedTasks.isEmpty && matchedDocuments.isEmpty && matchedLines.isEmpty {
                        noResultsNotice
                            .padding(.horizontal, 20)
                            .padding(.top, 36)
                    } else {
                        resultsContent
                            .padding(.horizontal, 16)
                            .padding(.top, 6)
                            .padding(.bottom, 28)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .ultronScrollEdgeSoft(.vertical)
            }
            .background(palette.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                searchBar
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                    .background(palette.paper.opacity(0.96))
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        Haptics.tap()
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .foregroundStyle(palette.ink)
                    }
                    .accessibilityLabel("关闭搜索")
                }
            }
            .task {
                guard !hasAppliedInitialFocus else { return }
                hasAppliedInitialFocus = true
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                isSearchFocused = true
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 500, minHeight: 420, idealHeight: 540)
        #endif
    }

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(palette.tertiaryInk)

            Button {
                Haptics.soft()
                isScopeRemoved.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isScopeRemoved ? "house" : "number")
                        .font(.system(size: 10, weight: .semibold))
                    Text(isScopeRemoved ? "所有位置" : "#\(displayChannelName)")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(palette.surfaceSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isScopeRemoved ? "搜索所有位置范围" : "移除频道搜索范围")

            TextField(isScopeRemoved ? "搜索所有频道任务、文档与已加载消息" : "搜索本频道任务、文档与已加载消息", text: $query)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                .focused($isSearchFocused)
                #if os(iOS)
                .submitLabel(.search)
                #endif

            if !query.isEmpty {
                Button {
                    Haptics.soft()
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(palette.tertiaryInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索词")
            }
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 42)
        .background(palette.surface, in: Capsule())
        .overlay(
            Capsule()
                .stroke(isSearchFocused ? palette.focusBorder : palette.hairline, lineWidth: 0.9)
        )
    }

    private var idleScopeNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("频道内本地检索")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.secondaryInk)

            Text(isScopeRemoved
                 ? "输入关键词即可过滤所有频道的任务和文档。对话消息仅搜索当前频道已加载的记录。"
                 : "输入关键词即可过滤本频道已加载的任务、文档与消息。")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var noResultsNotice: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(palette.tertiaryInk)

            Text("未找到与「\(trimmedQuery)」相关的内容")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.ink)
                .multilineTextAlignment(.center)

            Text("仅检索当前频道本地任务、文档与已加载对话记录。")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var resultsContent: some View {
        let taskHits = matchedTasks
        let docHits = matchedDocuments
        let lineHits = matchedLines

        return LazyVStack(alignment: .leading, spacing: 18) {
            if !taskHits.isEmpty {
                searchResultSection(title: "任务", count: taskHits.count) {
                    ForEach(taskHits) { task in
                        Button {
                            Haptics.tap()
                            dismiss()
                            onSelectTask(task)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                TaskStatusIndicatorView(
                                    state: TaskIndicatorState.resolve(
                                        for: task,
                                        isRunning: runningTaskIDs.contains(task.id),
                                        hasPendingInputRequest: pendingInputTaskIDs.contains(task.id)
                                    ),
                                    size: .inline,
                                    palette: palette,
                                    isActive: false,
                                    phaseSeed: task.id.hashValue
                                )
                                .padding(.top, 2)

                                VStack(alignment: .leading, spacing: 2.5) {
                                    Text(verbatim: task.trimmedTitle)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.ink)
                                        .lineLimit(1)

                                    if let detail = task.trimmedNote ?? task.sourceLinePreview ?? task.dueLabel {
                                        Text(verbatim: detail)
                                            .font(.caption)
                                            .foregroundStyle(palette.tertiaryInk)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Text(ChannelHomeDateFormatters.relativeDate(task.updatedAt))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.tertiaryInk)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(palette.hairline, lineWidth: 0.65)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !docHits.isEmpty {
                searchResultSection(title: "文档", count: docHits.count) {
                    ForEach(docHits) { doc in
                        Button {
                            Haptics.tap()
                            dismiss()
                            onSelectDocument(doc)
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: doc.kind.icon)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(palette.secondaryInk)
                                    .frame(width: 18, height: 18)
                                    .padding(.top, 1)

                                VStack(alignment: .leading, spacing: 2.5) {
                                    Text(verbatim: doc.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.ink)
                                        .lineLimit(1)

                                    let snippet = doc.previewSnippet
                                    if !snippet.isEmpty {
                                        Text(verbatim: snippet)
                                            .font(.caption)
                                            .foregroundStyle(palette.tertiaryInk)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)

                                Text("\(doc.kind.title) · \(ChannelHomeDateFormatters.relativeDate(doc.updatedAt))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.tertiaryInk)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(palette.hairline, lineWidth: 0.65)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !lineHits.isEmpty {
                searchResultSection(title: "已加载消息", count: lineHits.count) {
                    ForEach(lineHits) { hit in
                        if let onSelectLine {
                            Button {
                                Haptics.tap()
                                dismiss()
                                onSelectLine(hit.line)
                            } label: {
                                searchLineCard(line: hit.line, snippet: hit.snippet, interactive: true)
                            }
                            .buttonStyle(.plain)
                        } else {
                            searchLineCard(line: hit.line, snippet: hit.snippet, interactive: false)
                        }
                    }
                }
            }
        }
    }

    private func searchResultSection<Content: View>(
        title: String,
        count: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                Text("· \(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
            }
            .padding(.horizontal, 2)

            content()
        }
    }

    private func searchLineCard(line: Line, snippet: String, interactive: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(line.mine ? "我" : "Ultron")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(line.mine ? Color.vermilion : palette.secondaryInk)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(
                    line.mine ? palette.vermilionWash : palette.surfaceSoft,
                    in: Capsule()
                )

            Text(verbatim: snippet)
                .font(.caption)
                .foregroundStyle(palette.ink)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if interactive {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.tertiaryInk.opacity(0.7))
                    .padding(.top, 3)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
    }

    private static func readableText(for line: Line) -> String {
        if line.mine {
            let parsed = StructuredUserMessage.parse(line.text)
            let cleaned = parsed.displayText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                return cleaned
            }
            return parsed.previewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let split = DocumentStreamSplitter.split(line.text, isStreaming: false)
        let prose = split.prose.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prose.isEmpty {
            return prose
        }
        return line.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Private Scroll Tracking & Date Formatters

private enum ChannelHomeScrollCoordinate {
    static let name = "ultron.channelHome.scroll"
}

private struct ChannelHomeHeroMaxYKey: PreferenceKey {
    static let defaultValue: CGFloat = 999

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

@MainActor
private enum ChannelHomeDateFormatters {
    private static let monthDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static let hourMinute: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func shortDate(_ date: Date) -> String {
        monthDay.string(from: date)
    }

    static func relativeDate(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed >= 0 && elapsed < 60 {
            return "刚刚"
        }
        if elapsed >= 60 && elapsed < 3600 {
            return "\(max(1, Int(elapsed / 60)))分钟"
        }
        if calendar.isDate(date, inSameDayAs: now) {
            return "今天 \(hourMinute.string(from: date))"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(hourMinute.string(from: date))"
        }
        return monthDay.string(from: date)
    }
}
#endif
