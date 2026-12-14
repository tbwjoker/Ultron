#if !SESSION_TEST
import SwiftUI

// MARK: - Live Session Execution Context

/// 从当前活跃会话实时投影出的任务执行上下文（纯只读派生，绝不伪造离线步骤）
struct TaskDetailLiveContext: Equatable, Sendable {
    /// 仅当任务归属当前活跃会话且在 `lines` 中真实命中该任务派发/关联回复时有值
    let matchedSteps: [ActivityStep]
    /// 当前活跃会话是否正在为该任务流式生成（且无未决提问卡等待用户输入）
    let isActivelyRunning: Bool
    /// 当前活跃会话是否存在等待用户回答的 `ClarifyRequest`（且归属该任务回合）
    let pendingClarifyQuestion: String?
    /// 命中消息的真实最近更新时间（缺省回退 `task.updatedAt`）
    let liveUpdatedAt: Date?

    init(
        matchedSteps: [ActivityStep] = [],
        isActivelyRunning: Bool = false,
        pendingClarifyQuestion: String? = nil,
        liveUpdatedAt: Date? = nil
    ) {
        self.matchedSteps = matchedSteps
        self.isActivelyRunning = isActivelyRunning
        self.pendingClarifyQuestion = pendingClarifyQuestion
        self.liveUpdatedAt = liveUpdatedAt
    }

    static let empty = TaskDetailLiveContext(
        matchedSteps: [],
        isActivelyRunning: false,
        pendingClarifyQuestion: nil,
        liveUpdatedAt: nil
    )

    var trimmedPendingClarifyQuestion: String? {
        guard let raw = pendingClarifyQuestion else { return nil }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    var hasOperationsContent: Bool {
        !matchedSteps.isEmpty || isActivelyRunning || trimmedPendingClarifyQuestion != nil
    }
}

// MARK: - Reusable Inline Task Summary & Operations Section (Form A & Form B)

/// 可复用任务摘要与实时执行步骤区：
/// - `.pageSheet`（形态 A）：供 `TaskDetailSheetView` 展示（翠绿完成勾 + 深色 `?` 待确认 + 底部 `正在处理您的回复...`）
/// - `.inlineHeader`（形态 B）：供任务线程页顶部无外框内联展示（直接落在暖纸画布 + 深炭灰完成勾）
struct TaskOperationsSummarySection: View {
    enum Style: Equatable, Sendable {
        case pageSheet
        case inlineHeader
    }

    let task: UltronTask
    let liveContext: TaskDetailLiveContext
    let style: Style
    let palette: UltronPalette
    var showMetadataPills: Bool = true
    var showTitle: Bool = true
    var showUpdatedTimestamp: Bool = true
    var resolvedChannelName: String? = nil
    var isHostActive: Bool = true
    var onOpenChannel: ((String) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ScaledMetric(relativeTo: .title3) private var titleFontSize: CGFloat = 21
    @ScaledMetric(relativeTo: .subheadline) private var sheetSummaryFontSize: CGFloat = 14
    @ScaledMetric(relativeTo: .body) private var inlineSummaryFontSize: CGFloat = 15
    @ScaledMetric(relativeTo: .caption) private var updatedFontSize: CGFloat = 12
    @ScaledMetric(relativeTo: .footnote) private var sheetSectionTitleSize: CGFloat = 12.5
    @ScaledMetric(relativeTo: .footnote) private var inlineSectionTitleSize: CGFloat = 13
    @ScaledMetric(relativeTo: .subheadline) private var stepFontSize: CGFloat = 13.5
    @ScaledMetric(relativeTo: .subheadline) private var clarifyStepFontSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption) private var stepDetailFontSize: CGFloat = 12

    init(
        task: UltronTask,
        liveContext: TaskDetailLiveContext = .empty,
        style: Style = .pageSheet,
        palette: UltronPalette,
        showMetadataPills: Bool = true,
        showTitle: Bool = true,
        showUpdatedTimestamp: Bool = true,
        resolvedChannelName: String? = nil,
        isHostActive: Bool = true,
        onOpenChannel: ((String) -> Void)? = nil
    ) {
        self.task = task
        self.liveContext = liveContext
        self.style = style
        self.palette = palette
        self.showMetadataPills = showMetadataPills
        self.showTitle = showTitle
        self.showUpdatedTimestamp = showUpdatedTimestamp
        self.resolvedChannelName = resolvedChannelName
        self.isHostActive = isHostActive
        self.onOpenChannel = onOpenChannel
    }

    private enum SummaryContent: Equatable {
        case note(String)
        case sourceExcerpt(String)
    }

    private var summaryContent: SummaryContent? {
        if let note = task.trimmedNote {
            return .note(note)
        }
        if let preview = TaskDetailTextHelpers.trimmedNonEmpty(task.sourceLinePreview) {
            return .sourceExcerpt(preview)
        }
        return nil
    }

    private var effectiveChannelName: String? {
        TaskDetailTextHelpers.trimmedNonEmpty(resolvedChannelName)
            ?? TaskDetailTextHelpers.trimmedNonEmpty(task.channelName)
    }

    private var effectiveUpdatedAt: Date {
        if let liveDate = liveContext.liveUpdatedAt {
            return max(task.updatedAt, liveDate)
        }
        return task.updatedAt
    }

    private var isInlineMinimalProcessingState: Bool {
        style == .inlineHeader
            && liveContext.isActivelyRunning
            && summaryContent == nil
            && liveContext.matchedSteps.isEmpty
            && liveContext.trimmedPendingClarifyQuestion == nil
    }

    private var operationsHeadingTitle: String {
        switch style {
        case .pageSheet:
            return "Ultron 正在执行的操作"
        case .inlineHeader:
            let hasLiveActivity = liveContext.isActivelyRunning
                || liveContext.trimmedPendingClarifyQuestion != nil
                || liveContext.matchedSteps.contains(where: { $0.state == .running })
            return hasLiveActivity ? "Ultron 正在执行的操作" : "Ultron 执行的操作"
        }
    }

    private var showsTrailingProcessingRow: Bool {
        task.status != .resolved
            && liveContext.isActivelyRunning
            && !liveContext.matchedSteps.contains(where: { $0.state == .running })
    }

    private var stepInsertionTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom))
    }

    var body: some View {
        if isInlineMinimalProcessingState {
            HStack(spacing: 8) {
                Text("正在处理...")
                    .font(.system(size: sheetSummaryFontSize, weight: .regular))
                    .foregroundStyle(palette.tertiaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("正在处理此任务")
        } else {
            VStack(alignment: .leading, spacing: style == .pageSheet ? 22 : 18) {
                headerBlock

                if liveContext.hasOperationsContent {
                    operationsBlock
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: liveContext
            )
        }
    }

    // MARK: - Header Block

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: style == .pageSheet ? 8 : 10) {
            if showMetadataPills {
                TaskDetailMetaPillsView(
                    task: task,
                    liveContext: liveContext,
                    resolvedChannelName: effectiveChannelName,
                    palette: palette,
                    isHostActive: isHostActive,
                    onOpenChannel: onOpenChannel
                )
                .padding(.bottom, 2)
            }

            if showTitle {
                Text(verbatim: task.trimmedTitle)
                    .font(.system(size: titleFontSize, weight: .bold))
                    .foregroundStyle(palette.ink)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let summaryContent {
                switch summaryContent {
                case .note(let note):
                    Text(verbatim: note)
                        .font(.system(
                            size: style == .pageSheet ? sheetSummaryFontSize : inlineSummaryFontSize,
                            weight: .regular
                        ))
                        .foregroundStyle(palette.ink.opacity(0.88))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)

                case .sourceExcerpt(let excerpt):
                    VStack(alignment: .leading, spacing: 3) {
                        Text("来源摘录")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.tertiaryInk)

                        Text(verbatim: excerpt)
                            .font(.system(
                                size: style == .pageSheet ? sheetSummaryFontSize : inlineSummaryFontSize,
                                weight: .regular
                            ))
                            .foregroundStyle(palette.secondaryInk)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if showUpdatedTimestamp {
                let timestampText = TaskDetailDateFormatter.updatedStamp(for: effectiveUpdatedAt)
                Text("上次更新时间 \(timestampText)")
                    .font(.system(size: updatedFontSize, weight: .regular).monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
                    .contentTransition(.numericText())
                    .animation(
                        UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                        value: timestampText
                    )
                    .padding(.top, 1)
            }
        }
    }

    // MARK: - Live Operations Block

    private var operationsBlock: some View {
        VStack(alignment: .leading, spacing: style == .pageSheet ? 11 : 10) {
            Text(operationsHeadingTitle)
                .font(.system(
                    size: style == .pageSheet ? sheetSectionTitleSize : inlineSectionTitleSize,
                    weight: .semibold
                ))
                .foregroundStyle(palette.secondaryInk)

            VStack(alignment: .leading, spacing: style == .pageSheet ? 11 : 10) {
                ForEach(liveContext.matchedSteps) { step in
                    stepRow(for: step)
                        .transition(stepInsertionTransition)
                }

                if let question = liveContext.trimmedPendingClarifyQuestion {
                    pendingClarifyRow(question: question)
                        .transition(stepInsertionTransition)
                }

                if showsTrailingProcessingRow {
                    trailingProcessingRow
                        .transition(stepInsertionTransition)
                }
            }
        }
    }

    private func stepRow(for step: ActivityStep) -> some View {
        let cleanTitle = TaskDetailTextHelpers.trimmedNonEmpty(step.title) ?? "执行操作"
        let cleanDetail: String? = {
            guard let detail = TaskDetailTextHelpers.trimmedNonEmpty(step.detail) else { return nil }
            return detail.caseInsensitiveCompare(cleanTitle) == .orderedSame ? nil : detail
        }()
        let isLiveRunningStep = step.state == .running && liveContext.isActivelyRunning

        return HStack(alignment: .top, spacing: style == .pageSheet ? 10 : 9) {
            stepStatusIcon(for: step)
                .frame(width: 18, height: 18, alignment: .center)
                .padding(.top, 1.5)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(verbatim: cleanTitle)
                    .font(.system(size: stepFontSize, weight: .regular))
                    .foregroundStyle(stepTitleColor(for: step.state, isLiveRunning: isLiveRunningStep))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                if let cleanDetail {
                    Text(verbatim: cleanDetail)
                        .font(.system(size: stepDetailFontSize, weight: .regular))
                        .foregroundStyle(palette.tertiaryInk)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(stepAccessibilityLabel(state: step.state, isLiveRunning: isLiveRunningStep, title: cleanTitle, detail: cleanDetail))
    }

    @ViewBuilder
    private func stepStatusIcon(for step: ActivityStep) -> some View {
        switch step.state {
        case .done:
            let doneColor: Color = style == .pageSheet
                ? palette.taskReviewEmerald
                : palette.ink.opacity(palette.isDark ? 0.80 : 0.78)
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: style == .pageSheet ? 16.5 : 15, weight: .medium))
                .foregroundStyle(doneColor)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)

        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.amberWarm)
                .accessibilityHidden(true)

        case .running:
            TaskStatusIndicatorView(
                state: .inProgress,
                size: .stepOpenArc,
                palette: palette,
                isActive: isHostActive && liveContext.isActivelyRunning,
                phaseSeed: step.id.hashValue
            )
            .accessibilityHidden(true)
        }
    }

    private func pendingClarifyRow(question: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "questionmark.circle.fill")
                .font(.system(size: 16.5, weight: .medium))
                .foregroundStyle(palette.ink)
                .frame(width: 18, height: 18, alignment: .center)
                .padding(.top, 1.5)
                .accessibilityHidden(true)

            Text(verbatim: question)
                .font(.system(size: clarifyStepFontSize, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("需要您输入：\(question)")
    }

    private var trailingProcessingRow: some View {
        let label = liveContext.matchedSteps.isEmpty ? "正在处理..." : "正在处理您的回复..."
        return HStack(alignment: .top, spacing: 10) {
            TaskStatusIndicatorView(
                state: .inProgress,
                size: .stepOpenArc,
                palette: palette,
                isActive: isHostActive,
                phaseSeed: task.id.hashValue
            )
            .frame(width: 18, height: 18, alignment: .center)
            .padding(.top, 1.5)
            .accessibilityHidden(true)

            Text(label)
                .font(.system(size: stepFontSize, weight: .regular))
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
    }

    private func stepTitleColor(for state: ActivityStep.State, isLiveRunning: Bool) -> Color {
        switch state {
        case .done:
            return style == .pageSheet ? palette.ink : palette.ink.opacity(0.86)
        case .failed:
            return palette.ink.opacity(0.92)
        case .running:
            return isLiveRunning ? palette.secondaryInk : palette.ink.opacity(0.86)
        }
    }

    private func stepAccessibilityLabel(
        state: ActivityStep.State,
        isLiveRunning: Bool,
        title: String,
        detail: String?
    ) -> String {
        let prefix: String
        switch state {
        case .done:
            prefix = "已完成"
        case .failed:
            prefix = "未完成"
        case .running:
            prefix = isLiveRunning ? "正在执行" : "已暂停"
        }
        if let detail {
            return "\(prefix)：\(title)，\(detail)"
        }
        return "\(prefix)：\(title)"
    }
}

// MARK: - Form A: Task Detail Page Sheet

/// “移动到频道”的可选目标，由主界面从频道档案提供。
struct TaskChannelDestination: Identifiable {
    let id: String
    let name: String
}

/// 极简 Duet 风格无导航栏 Page Sheet 任务详情面板（替代原 `TaskLinkDetailSheet`）
/// - 不使用 `NavigationStack` 顶部导航条，iOS 端依靠系统拖拽条下滑或点按外部遮罩关闭
/// - 仅在传入真实活跃会话上下文时热更新执行步骤，绝不伪造离线步骤或假时间线
/// - 仅提供可逆的「确认完成 ↔ 重新打开任务」，绝不提供永久删除按钮
struct TaskDetailSheetView: View {
    let channelDestinations: [TaskChannelDestination]
    let taskID: UUID
    @ObservedObject var taskStore: TaskStore
    @ObservedObject var documentStore: DocumentStore
    let liveContext: TaskDetailLiveContext
    let palette: UltronPalette
    let openedFromThread: Bool
    let resolvedChannelName: String?
    let onToggleComplete: (UltronTask) -> Void
    let onToggleStar: ((UltronTask) -> Void)?
    let onUpdateTask: ((_ id: UUID, _ title: String, _ note: String?, _ dueLabel: String?) -> Void)?
    let onDispatchToUltron: ((UltronTask) -> Void)?
    let onOpenDocument: (UltronDocument) -> Void
    let onOpenChannel: ((String) -> Void)?
    let onOpenTasksTab: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isSheetVisible = false
    @State private var isEditing = false
    @State private var editTitle = ""
    @State private var editNote = ""
    @State private var editDueLabel = ""
    @State private var showChannelPicker = false
    @State private var moveNotice: String?
    @State private var moveNoticeTask: Task<Void, Never>?
    @FocusState private var focusedEditField: EditField?

    @ScaledMetric(relativeTo: .footnote) private var sectionHeadingSize: CGFloat = 12.5

    private enum EditField: Hashable {
        case title
        case note
        case dueLabel
    }

    init(
        taskID: UUID,
        taskStore: TaskStore,
        documentStore: DocumentStore,
        liveContext: TaskDetailLiveContext = .empty,
        palette: UltronPalette,
        openedFromThread: Bool = false,
        resolvedChannelName: String? = nil,
        onToggleComplete: @escaping (UltronTask) -> Void,
        onToggleStar: ((UltronTask) -> Void)? = nil,
        onUpdateTask: ((_ id: UUID, _ title: String, _ note: String?, _ dueLabel: String?) -> Void)? = nil,
        onDispatchToUltron: ((UltronTask) -> Void)? = nil,
        onOpenDocument: @escaping (UltronDocument) -> Void,
        onOpenChannel: ((String) -> Void)? = nil,
        onOpenTasksTab: (() -> Void)? = nil,
        channelDestinations: [TaskChannelDestination] = []
    ) {
        self.channelDestinations = channelDestinations
        self.taskID = taskID
        self._taskStore = ObservedObject(wrappedValue: taskStore)
        self._documentStore = ObservedObject(wrappedValue: documentStore)
        self.liveContext = liveContext
        self.palette = palette
        self.openedFromThread = openedFromThread
        self.resolvedChannelName = resolvedChannelName
        self.onToggleComplete = onToggleComplete
        self.onToggleStar = onToggleStar
        self.onUpdateTask = onUpdateTask
        self.onDispatchToUltron = onDispatchToUltron
        self.onOpenDocument = onOpenDocument
        self.onOpenChannel = onOpenChannel
        self.onOpenTasksTab = onOpenTasksTab
    }

    private var task: UltronTask? {
        taskStore.tasks.first(where: { $0.id == taskID })
    }

    private func displayChannelName(for task: UltronTask) -> String? {
        TaskDetailTextHelpers.trimmedNonEmpty(resolvedChannelName)
            ?? TaskDetailTextHelpers.trimmedNonEmpty(task.channelName)
    }

    private var sanitizedEditTitle: String {
        TaskDetailTextHelpers.sanitize(editTitle, limit: 160)
    }

    private var sanitizedEditNote: String? {
        TaskDetailTextHelpers.sanitizeOptional(editNote, limit: 400)
    }

    private var sanitizedEditDueLabel: String? {
        TaskDetailTextHelpers.sanitizeOptional(editDueLabel, limit: 40)
    }

    private func hasEditChanges(against task: UltronTask) -> Bool {
        sanitizedEditTitle != task.trimmedTitle
            || sanitizedEditNote != task.trimmedNote
            || sanitizedEditDueLabel != TaskDetailTextHelpers.trimmedNonEmpty(task.dueLabel)
    }

    private func canSaveEdit(for task: UltronTask) -> Bool {
        let titleCount = editTitle.trimmingCharacters(in: .whitespacesAndNewlines).count
        let noteCount = editNote.trimmingCharacters(in: .whitespacesAndNewlines).count
        let dueCount = editDueLabel.trimmingCharacters(in: .whitespacesAndNewlines).count
        return titleCount <= 160
            && noteCount <= 400
            && dueCount <= 40
            && !sanitizedEditTitle.isEmpty
            && hasEditChanges(against: task)
    }

    var body: some View {
        Group {
            if let task {
                taskContentScroll(for: task)
                    .overlay(alignment: .bottom) {
                        if let moveNotice {
                            Text(moveNotice)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(palette.ink)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(palette.surface, in: Capsule())
                                .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.7))
                                .padding(.bottom, 12)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
            } else {
                removedTaskEmptyState
            }
        }
        .background(palette.surface.ignoresSafeArea())
        .onAppear {
            isSheetVisible = true
        }
        .onDisappear {
            isSheetVisible = false
            moveNoticeTask?.cancel()
        }
        #if os(macOS)
        .onExitCommand {
            if isEditing {
                cancelEditing()
            } else {
                dismiss()
            }
        }
        #endif
        .presentationDragIndicator(.visible)
        #if os(iOS)
        .presentationDetents([.fraction(0.84), .large])
        .presentationBackground(palette.surface)
        #endif
        .modifier(TaskDetailSheetPresentationModifier())
    }

    // MARK: - Main Task Detail Content

    private func taskContentScroll(for task: UltronTask) -> some View {
        let linkedDocs = documentStore.documents(forTaskID: task.id)
        let channelName = displayChannelName(for: task)

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                topUtilityRow(for: task, channelName: channelName)

                if isEditing {
                    inlineEditCard(for: task)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }

                TaskOperationsSummarySection(
                    task: task,
                    liveContext: liveContext,
                    style: .pageSheet,
                    palette: palette,
                    showMetadataPills: false,
                    showTitle: false,
                    showUpdatedTimestamp: true,
                    resolvedChannelName: channelName,
                    isHostActive: isSheetVisible,
                    onOpenChannel: nil
                )

                resourcesSection(for: task, docs: linkedDocs, channelName: channelName)
                bottomActionsSection(for: task)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .ultronScrollEdgeSoft(.vertical)
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: isEditing
        )
        .sheet(isPresented: $showChannelPicker) {
            channelPickerSheet(for: task)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - 1. Title Row & Task Actions

    private func topUtilityRow(for task: UltronTask, channelName: String?) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(verbatim: task.trimmedTitle)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                Button {
                    beginEditing(task)
                } label: {
                    Label("重命名", systemImage: "pencil")
                }
                Button {
                    showChannelPicker = true
                } label: {
                    Label("移动到...", systemImage: "arrow.right")
                }
                if let channelID = task.channelID, onOpenChannel != nil {
                    Button {
                        onOpenChannel?(channelID)
                        dismiss()
                    } label: {
                        Label("前往 \(channelName ?? "频道")", systemImage: "bubble.left")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .accessibilityLabel("任务操作")

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(width: 32, height: 32)
                    .background(palette.surfaceSoft, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .accessibilityLabel("关闭")
        }
    }

    // MARK: - 2. Inline Lightweight Edit Form (No Nested Sheet)

    private func inlineEditCard(for task: UltronTask) -> some View {
        let titleCount = editTitle.trimmingCharacters(in: .whitespacesAndNewlines).count
        let noteCount = editNote.trimmingCharacters(in: .whitespacesAndNewlines).count
        let dueCount = editDueLabel.trimmingCharacters(in: .whitespacesAndNewlines).count
        let saveEnabled = canSaveEdit(for: task)

        return VStack(alignment: .leading, spacing: 14) {
            // Title
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("标题")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer(minLength: 8)
                    if titleCount >= 120 {
                        Text("\(titleCount)/160")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(titleCount > 160 ? Color.vermilion : palette.tertiaryInk)
                    }
                }

                TextField("任务标题", text: $editTitle, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1...4)
                    .focused($focusedEditField, equals: .title)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(
                                focusedEditField == .title ? palette.focusBorder : palette.hairline,
                                lineWidth: focusedEditField == .title ? 1.0 : 0.75
                            )
                    )
                    .accessibilityLabel("任务标题")
            }

            // Note / Summary
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("摘要与备注")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer(minLength: 8)
                    if noteCount >= 320 {
                        Text("\(noteCount)/400")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(noteCount > 400 ? Color.vermilion : palette.tertiaryInk)
                    }
                }

                TextField("补充背景、目标或备注（可选）", text: $editNote, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)
                    .lineLimit(3...6)
                    .focused($focusedEditField, equals: .note)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(
                                focusedEditField == .note ? palette.focusBorder : palette.hairline,
                                lineWidth: focusedEditField == .note ? 1.0 : 0.75
                            )
                    )
                    .accessibilityLabel("摘要与备注")
            }

            // Free-text due label (not structured Date / recurrence)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("时间提示")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer(minLength: 8)
                    if dueCount >= 30 {
                        Text("\(dueCount)/40")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(dueCount > 40 ? Color.vermilion : palette.tertiaryInk)
                    } else {
                        Text("自由文本标签，可选")
                            .font(.caption2)
                            .foregroundStyle(palette.tertiaryInk)
                    }
                }

                HStack(spacing: 8) {
                    TextField("例如：明天上午 10:00、周五前", text: $editDueLabel)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                        .focused($focusedEditField, equals: .dueLabel)
                        #if os(iOS)
                        .submitLabel(.done)
                        #endif
                        .onSubmit {
                            if canSaveEdit(for: task) {
                                commitEdit(for: task)
                            }
                        }
                        .accessibilityLabel("时间提示")

                    if !editDueLabel.isEmpty {
                        Button {
                            Haptics.soft()
                            editDueLabel = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空时间提示")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(
                            focusedEditField == .dueLabel ? palette.focusBorder : palette.hairline,
                            lineWidth: focusedEditField == .dueLabel ? 1.0 : 0.75
                        )
                )
            }

            // Cancel / Save bar
            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    cancelEditing()
                } label: {
                    Text("取消")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(palette.surface, in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(palette.hairline, lineWidth: 0.75)
                        )
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))

                Button {
                    commitEdit(for: task)
                } label: {
                    Text("保存修改")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(saveEnabled ? palette.composerActionForeground : palette.tertiaryInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            saveEnabled ? palette.composerActionFill : palette.surface,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(saveEnabled ? Color.clear : palette.hairline, lineWidth: 0.75)
                        )
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .disabled(!saveEnabled)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .background(
            palette.surfaceSoft.opacity(palette.isDark ? 0.85 : 0.72),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        )
        .task {
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, isEditing, focusedEditField == nil else { return }
            focusedEditField = .title
        }
    }

    // MARK: - 3. Linked Collaborative Documents Section

    private func linkedDocumentsSection(_ docs: [UltronDocument]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("关联协作文档 · \(docs.count)")
                .font(.system(size: sectionHeadingSize, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.secondaryInk)

            VStack(alignment: .leading, spacing: 9) {
                ForEach(docs) { doc in
                    InlineDocumentPreviewCard(
                        document: doc,
                        palette: palette,
                        showBranchLine: false
                    ) {
                        onOpenDocument(doc)
                        dismiss()
                    }
                }
            }
        }
    }

    private func resourcesSection(for task: UltronTask, docs: [UltronDocument], channelName: String?) -> some View {
        let hasChannel = task.channelID?.isEmpty == false || channelName != nil
        return Group {
            if !docs.isEmpty || hasChannel {
                VStack(alignment: .leading, spacing: 10) {
                    Text("资源")
                        .font(.system(size: sectionHeadingSize, weight: .semibold))
                        .foregroundStyle(palette.secondaryInk)

                    if !docs.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(docs) { doc in
                                InlineDocumentPreviewCard(
                                    document: doc,
                                    palette: palette,
                                    showBranchLine: false
                                ) {
                                    onOpenDocument(doc)
                                    dismiss()
                                }
                            }
                        }
                    }

                    if hasChannel {
                        Button {
                            guard let channelID = task.channelID else { return }
                            onOpenChannel?(channelID)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "bubble.left.and.bubble.right")
                                    .font(.system(size: 15))
                                    .foregroundStyle(palette.secondaryInk)
                                    .frame(width: 20)
                                Text(channelName ?? "所属频道")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.ink)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.tertiaryInk)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 12)
                            .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(task.channelID == nil || onOpenChannel == nil)
                    }
                }
            }
        }
    }

    private func channelPickerSheet(for task: UltronTask) -> some View {
        NavigationStack {
            List {
                ForEach(channelDestinations) { destination in
                    Button {
                        moveTask(task, to: destination.id, name: destination.name)
                    } label: {
                        HStack(spacing: 10) {
                            Text(verbatim: destination.name)
                                .foregroundStyle(palette.ink)
                            Spacer()
                            if task.channelID == destination.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(palette.secondaryInk)
                            }
                        }
                    }
                    .disabled(task.channelID == destination.id)
                }
            }
            .navigationTitle("移动到频道")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showChannelPicker = false }
                }
            }
        }
    }

    private func moveTask(_ task: UltronTask, to channelID: String, name: String) {
        guard let updated = taskStore.updateTask(
            id: task.id,
            title: task.trimmedTitle,
            note: task.trimmedNote,
            dueLabel: task.dueLabel,
            channelID: channelID,
            channelName: name
        ) else { return }
        Haptics.success()
        showChannelPicker = false
        moveNotice = "已移至 #\(name)"
        moveNoticeTask?.cancel()
        moveNoticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            withAnimation(UltronMotion.resolve(UltronMotion.toast, reduceMotion: reduceMotion)) {
                moveNotice = nil
            }
        }
        onUpdateTask?(updated.id, updated.trimmedTitle, updated.trimmedNote, updated.dueLabel)
    }

    // MARK: - 4. Scrolling Bottom Actions (Reversible Only — No Delete)

    private func bottomActionsSection(for task: UltronTask) -> some View {
        let isResolved = (task.status == .resolved)
        let showsDispatchButton = !isResolved && onDispatchToUltron != nil
        let showsTasksTabButton = !openedFromThread && onOpenTasksTab != nil

        return VStack(alignment: .leading, spacing: 10) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.6)
                .padding(.bottom, 6)

            Button {
                onToggleComplete(task)
                dismiss()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: isResolved ? "arrow.uturn.backward.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                    Text(isResolved ? "重新打开任务" : "确认完成")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(isResolved ? palette.composerActionForeground : Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    isResolved ? palette.composerActionFill : Color.jade,
                    in: Capsule()
                )
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
            .accessibilityLabel(isResolved ? "重新打开此任务" : "确认完成此任务")

            if showsDispatchButton || showsTasksTabButton {
                HStack(spacing: 10) {
                    if showsDispatchButton, let onDispatchToUltron {
                        Button {
                            Haptics.tap()
                            onDispatchToUltron(task)
                            dismiss()
                        } label: {
                            HStack(spacing: 5.5) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("交给 Ultron 推进")
                                    .font(.footnote.weight(.medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(palette.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .padding(.horizontal, 12)
                            .background(palette.surfaceSoft, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                    }

                    if showsTasksTabButton, let onOpenTasksTab {
                        Button {
                            Haptics.tap()
                            onOpenTasksTab()
                            dismiss()
                        } label: {
                            HStack(spacing: 5.5) {
                                Image(systemName: "checklist")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("在任务页查看")
                                    .font(.footnote.weight(.medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(palette.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .padding(.horizontal, 12)
                            .background(palette.surfaceSoft, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    // MARK: - 5. Removed Task Empty State

    private var removedTaskEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.title2)
                .foregroundStyle(palette.tertiaryInk)
                .accessibilityHidden(true)

            Text("该任务已移除")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryInk)

            Button("关闭") {
                Haptics.tap()
                dismiss()
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 8.5)
            .background(palette.surfaceSoft, in: Capsule())
            .buttonStyle(PressScaleStyle(scale: 0.97))
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Edit Lifecycle Helpers

    private func beginEditing(_ task: UltronTask) {
        editTitle = task.trimmedTitle
        editNote = task.trimmedNote ?? ""
        editDueLabel = TaskDetailTextHelpers.trimmedNonEmpty(task.dueLabel) ?? ""
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            isEditing = true
        }
    }

    private func cancelEditing() {
        focusedEditField = nil
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            isEditing = false
        }
    }

    private func commitEdit(for task: UltronTask) {
        guard canSaveEdit(for: task) else { return }
        let cleanTitle = sanitizedEditTitle
        let cleanNote = sanitizedEditNote
        let cleanDue = sanitizedEditDueLabel

        Haptics.success()
        focusedEditField = nil
        if let onUpdateTask {
            onUpdateTask(task.id, cleanTitle, cleanNote, cleanDue)
        } else {
            taskStore.updateTask(
                id: task.id,
                title: cleanTitle,
                note: cleanNote,
                dueLabel: cleanDue
            )
        }
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            isEditing = false
        }
    }
}

// MARK: - Private Shared Metadata Pills Row

private struct TaskDetailMetaPillsView: View {
    let task: UltronTask
    let liveContext: TaskDetailLiveContext
    let resolvedChannelName: String?
    let palette: UltronPalette
    let isHostActive: Bool
    let onOpenChannel: ((String) -> Void)?

    private var indicatorState: TaskIndicatorState {
        TaskIndicatorState.resolve(
            for: task,
            isRunning: liveContext.isActivelyRunning,
            isCompleting: false,
            hasPendingInputRequest: liveContext.trimmedPendingClarifyQuestion != nil
        )
    }

    private var statusVisuals: (label: String, foreground: Color, background: Color) {
        switch indicatorState {
        case .inProgress:
            return ("进行中", palette.taskRunningArc, palette.taskRunningWash)
        case .awaitingReview(needsInput: true):
            return ("需要您输入", palette.taskNeedsInputAmber, palette.amberWash)
        case .awaitingReview(needsInput: false):
            return ("待审阅", palette.taskReviewEmerald, palette.jadeWash)
        case .todo:
            return ("待办", palette.secondaryInk, palette.surfaceSoft)
        case .completing, .resolved:
            return ("已完成", Color.jade, palette.jadeWash)
        }
    }

    private var cleanChannelID: String? {
        TaskDetailTextHelpers.trimmedNonEmpty(task.channelID)
    }

    private var cleanChannelName: String? {
        TaskDetailTextHelpers.trimmedNonEmpty(resolvedChannelName)
            ?? TaskDetailTextHelpers.trimmedNonEmpty(task.channelName)
    }

    private var cleanDueLabel: String? {
        TaskDetailTextHelpers.trimmedNonEmpty(task.dueLabel)
    }

    var body: some View {
        let status = statusVisuals

        TaskMetaPillFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            HStack(spacing: 5) {
                TaskStatusIndicatorView(
                    state: indicatorState,
                    size: .inline,
                    palette: palette,
                    isActive: isHostActive,
                    phaseSeed: task.id.hashValue
                )
                .accessibilityHidden(true)

                Text(status.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(status.foreground)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(status.background, in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("任务状态：\(status.label)")

            if let channelName = cleanChannelName {
                if let channelID = cleanChannelID, let onOpenChannel {
                    Button {
                        Haptics.tap()
                        onOpenChannel(channelID)
                    } label: {
                        HStack(spacing: 3.5) {
                            Text(verbatim: "# \(channelName)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.secondaryInk)
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(palette.surfaceSoft, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .accessibilityLabel("前往频道 \(channelName)")
                } else {
                    Text(verbatim: "# \(channelName)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(palette.surfaceSoft, in: Capsule())
                        .accessibilityLabel("所属频道：\(channelName)")
                }
            }

            if let due = cleanDueLabel {
                HStack(spacing: 3.5) {
                    Image(systemName: "clock")
                        .font(.system(size: 9.5, weight: .medium))
                        .accessibilityHidden(true)
                    Text(verbatim: due)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                }
                .foregroundStyle(Color.amberWarm)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(palette.amberWash, in: Capsule())
                .accessibilityElement(children: .combine)
                .accessibilityLabel("时间提示：\(due)")
            }
        }
    }
}

// MARK: - Wrapping Flow Layout for Compact Metadata Pills

private struct TaskMetaPillFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let sizes = subviews.map {
            $0.sizeThatFits(ProposedViewSize(width: maxWidth.isFinite ? maxWidth : nil, height: nil))
        }
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for size in sizes {
            if currentX > 0 && currentX + size.width > maxWidth + 0.5 {
                currentY += rowHeight + verticalSpacing
                currentX = 0
                rowHeight = 0
            }
            usedWidth = max(usedWidth, currentX + size.width)
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }

        let totalHeight = rowHeight > 0 ? (currentY + rowHeight) : 0
        let finalWidth = maxWidth.isFinite ? min(maxWidth, usedWidth) : usedWidth
        return CGSize(width: finalWidth, height: totalHeight)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let maxWidth = max(0, bounds.width)
        let sizes = subviews.map {
            $0.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
        }
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for (index, subview) in subviews.enumerated() {
            let size = sizes[index]
            if currentX > bounds.minX && currentX + size.width > bounds.maxX + 0.5 {
                currentY += rowHeight + verticalSpacing
                currentX = bounds.minX
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(width: min(size.width, maxWidth), height: size.height)
            )
            rowHeight = max(rowHeight, size.height)
            currentX += size.width + horizontalSpacing
        }
    }
}

// MARK: - Cross-Platform Sheet Presentation Helper

private struct TaskDetailSheetPresentationModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
        } else {
            content.presentationCornerRadius(24)
        }
        #else
        content.frame(minWidth: 420, idealWidth: 480, minHeight: 440, idealHeight: 580)
        #endif
    }
}

// MARK: - Private Formatters & Sanitization Helpers

private final class TaskDetailDateFormatter: @unchecked Sendable {
    private static let shared = TaskDetailDateFormatter()
    private let lock = NSLock()
    private let hourMinuteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private let monthDayTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    static func updatedStamp(for date: Date, calendar: Calendar = .current) -> String {
        shared.formatUpdatedStamp(for: date, calendar: calendar)
    }

    private func formatUpdatedStamp(for date: Date, calendar: Calendar) -> String {
        lock.lock()
        defer { lock.unlock() }
        if calendar.isDateInToday(date) {
            return hourMinuteFormatter.string(from: date)
        }
        return monthDayTimeFormatter.string(from: date)
    }
}

private enum TaskDetailTextHelpers {
    static func trimmedNonEmpty(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func sanitize(_ raw: String, limit: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.count <= limit {
            return trimmed
        }
        return String(trimmed.prefix(limit))
    }

    static func sanitizeOptional(_ raw: String?, limit: Int) -> String? {
        guard let raw else { return nil }
        let cleaned = sanitize(raw, limit: limit)
        return cleaned.isEmpty ? nil : cleaned
    }
}
#endif
