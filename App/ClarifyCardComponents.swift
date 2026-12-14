import Foundation
import SwiftUI

// MARK: - Presentation Style & Geometry Metrics

/// 提问卡片挂载形态：
/// - `dockedFloating`：底部悬浮停靠态（Duet 形态 A，带右上无底 `×` 暂隐按钮与全宽胶囊 `确认`）
/// - `inlineThread`：任务线程流内联态（供任务线程页复用，无 `×`，选项间细分隔线，圆角矩形 `确认`）
enum ClarifyCardPresentationStyle: Equatable, Sendable {
    case dockedFloating
    case inlineThread
}

/// 提问卡片与底部停靠区共享的几何度量（统一锚定 `UltronDockMetrics`，不硬编码旧 52pt 尺寸）
enum ClarifyCardMetrics {
    /// 底部悬浮卡片水平外边距（与 `chatBottomOverlay` 对齐）
    static let horizontalOuterPadding: CGFloat = 16
    /// 卡片水平内边距
    static let horizontalInnerPadding: CGFloat = 16
    /// 卡片垂直内边距
    static let verticalInnerPadding: CGFloat = 15
    /// 底部悬浮卡片连续圆角（对齐 `UltronDockMetrics.composerExpandedCornerRadius` = 20pt）
    static let dockedCornerRadius: CGFloat = UltronDockMetrics.composerExpandedCornerRadius
    /// 线程内联卡片连续圆角（形态 B）
    static let inlineCornerRadius: CGFloat = 16
    /// 全宽 `确认` 按钮高度
    static let confirmButtonHeight: CGFloat = 44
    /// 线程内联态 `确认` 按钮圆角
    static let inlineConfirmCornerRadius: CGFloat = 12
    /// 单条选项行最小触控高度
    static let optionRowMinHeight: CGFloat = 40
    /// 右侧单选 Radio / 多选 Checkbox 直径与边长
    static let indicatorSize: CGFloat = 20
    /// 悬浮态多题/多选项列表最大滚动视口高度
    static let dockedQuestionsMaxHeight: CGFloat = 320
    /// 暂隐撤销/恢复条最小高度（对齐 `UltronDockMetrics.composerActionSize` + 4pt 呼吸余量）
    static let snoozedBarMinHeight: CGFloat = UltronDockMetrics.composerActionSize + 4
    /// 暂隐后「已暂时隐藏 · 撤销」窗口时长（秒）
    static let snoozeUndoWindowSeconds: TimeInterval = 4.5
    /// 卡片与下方输入框之间的基础间距
    static let composerGap: CGFloat = 8
    /// 仅单行输入框时，回底 `↓` 按钮的基准底边距（基于 `UltronDockMetrics.composerMinHeight`）
    static let scrollToBottomBasePadding: CGFloat = UltronDockMetrics.composerMinHeight + 24
    /// 底部同时展开 TabBar + 输入框时，回底 `↓` 按钮的底边距
    static let scrollToBottomExpandedDockPadding: CGFloat =
        UltronDockMetrics.barHeight + UltronDockMetrics.composerMinHeight + 30
}

// MARK: - Hoisted Draft State (Survives Client-Side Snooze & Undo)

/// 提升至宿主（如 `Home` 或 `TaskThreadSheetView`）持有的单请求草稿态，
/// 确保点右上 `×` 暂隐后再点「撤销 / 展开」完整保留先前选中项与自由输入内容。
struct ClarifyDraftState: Equatable, Sendable {
    var singleSelections: [String: String]
    var multiSelections: [String: [String]]
    var customInputs: [String: String]
    var expandedCustomInputQIDs: Set<String>

    init(
        singleSelections: [String: String] = [:],
        multiSelections: [String: [String]] = [:],
        customInputs: [String: String] = [:],
        expandedCustomInputQIDs: Set<String> = []
    ) {
        self.singleSelections = singleSelections
        self.multiSelections = multiSelections
        self.customInputs = customInputs
        self.expandedCustomInputQIDs = expandedCustomInputQIDs
    }

    var isEmpty: Bool {
        singleSelections.isEmpty
            && multiSelections.values.allSatisfy(\.isEmpty)
            && customInputs.values.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// 切换指定题目的某个选项（单选支持再次点击取消选中；多选独立勾选/反选）
    mutating func toggleChoice(_ option: String, for question: ClarifyQuestion) {
        if question.multiSelect {
            var current = multiSelections[question.qid] ?? []
            if let idx = current.firstIndex(of: option) {
                current.remove(at: idx)
            } else {
                current.append(option)
            }
            if current.isEmpty {
                multiSelections.removeValue(forKey: question.qid)
            } else {
                multiSelections[question.qid] = current
            }
        } else {
            if singleSelections[question.qid] == option {
                singleSelections.removeValue(forKey: question.qid)
            } else {
                singleSelections[question.qid] = option
                customInputs.removeValue(forKey: question.qid)
                expandedCustomInputQIDs.remove(question.qid)
            }
        }
        if Self.isOtherChoice(option) {
            let selected = question.multiSelect
                ? (multiSelections[question.qid] ?? []).contains(option)
                : singleSelections[question.qid] == option
            if selected {
                expandedCustomInputQIDs.insert(question.qid)
            } else {
                clearAndCollapseCustomInput(for: question.qid)
            }
        }
    }

    static func isOtherChoice(_ option: String) -> Bool {
        ["其他", "其它", "other"].contains(option.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// 更新指定题目的自由输入内容（单选输入非空文本时自动清空单选 Radio）
    mutating func setCustomInput(_ text: String, for question: ClarifyQuestion) {
        if text.isEmpty {
            customInputs.removeValue(forKey: question.qid)
        } else {
            customInputs[question.qid] = text
            if !question.multiSelect,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if !Self.isOtherChoice(singleSelections[question.qid] ?? "") {
                    singleSelections.removeValue(forKey: question.qid)
                }
            }
        }
    }

    /// 清空并收起有预设选项题目的自由输入框
    mutating func clearAndCollapseCustomInput(for questionID: String) {
        customInputs.removeValue(forKey: questionID)
        expandedCustomInputQIDs.remove(questionID)
    }

    /// 该题的自由输入框当前是否可见（无预设选项时始终可见；有选项时仅在展开或已有草稿时可见）
    func isCustomInputVisible(for question: ClarifyQuestion) -> Bool {
        let choices = question.choices ?? []
        if choices.isEmpty {
            return true
        }
        if expandedCustomInputQIDs.contains(question.qid) {
            return true
        }
        let existing = customInputs[question.qid]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !existing.isEmpty
    }

    /// 按既有 Hermes 线缆约定解析单题答案：
    /// - 多选按原 `choices` 顺序合并自由输入，以 UTF-8 JSON 数组字符串编码（与后端协议保持 100% 兼容）；
    /// - 单选优先取非空自由输入，否则取所选单选项。
    func resolvedAnswer(for question: ClarifyQuestion) -> String? {
        let custom = customInputs[question.qid]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if question.multiSelect {
            let selected = multiSelections[question.qid] ?? []
            var ordered: [String] = []
            if let choices = question.choices {
            for c in choices where selected.contains(c) && (custom.isEmpty || !Self.isOtherChoice(c)) {
                    ordered.append(c)
                }
            }
            for s in selected where !ordered.contains(s) && (custom.isEmpty || !Self.isOtherChoice(s)) {
                ordered.append(s)
            }
            if !custom.isEmpty && !ordered.contains(custom) {
                ordered.append(custom)
            }
            guard !ordered.isEmpty else { return nil }
            // 后端按 JSON 数组解析多选；拼成一串会被当作单个选项。
            guard let encoded = try? JSONEncoder().encode(ordered) else { return nil }
            return String(decoding: encoded, as: UTF8.self)
        } else {
            if !custom.isEmpty {
                return custom
            }
            if let chosen = singleSelections[question.qid], !chosen.isEmpty {
                return chosen
            }
            return nil
        }
    }

    /// 构造提交给 `Gateway.respondToClarify` 的答案字典
    func buildAnswers(for questions: [ClarifyQuestion]) -> [String: String?] {
        var result: [String: String?] = [:]
        for question in questions {
            result[question.qid] = resolvedAnswer(for: question)
        }
        return result
    }

    /// 是否至少有一题已作答
    func hasAnyAnswer(for questions: [ClarifyQuestion]) -> Bool {
        for question in questions {
            if resolvedAnswer(for: question) != nil {
                return true
            }
        }
        return false
    }
}

/// 审核与只读摘要共用同一份结构化答案，不将展示文本反向解析成协议字段。
struct ClarifyAnswerSummary: Identifiable, Equatable {
    let request: ClarifyRequest
    let answers: [String: String?]

    var id: String { request.id }

    func answerText(for question: ClarifyQuestion) -> String {
        guard let value = answers[question.qid] ?? nil else { return "已跳过" }
        if question.multiSelect,
           let values = try? JSONDecoder().decode([String].self, from: Data(value.utf8)) {
            return values.joined(separator: "、")
        }
        return value
    }

    var prefillText: String {
        request.questions.map { "\($0.question)\n\(answerText(for: $0))" }
            .joined(separator: "\n\n")
    }
}

struct ClarifyAnswerSummaryCard: View {
    let summary: ClarifyAnswerSummary
    let palette: UltronPalette
    var isSubmitting = false
    var onEdit: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(summary.request.questions) { question in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: question.question)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                    Text(verbatim: summary.answerText(for: question))
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let onEdit {
                Button(action: onEdit) {
                    Label("修改回答", systemImage: "pencil")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.secondaryInk)
                .disabled(isSubmitting)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isSubmitting ? 0.35 : 1)
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(palette.hairline, lineWidth: 0.75)
        }
    }
}

// MARK: - Right-Aligned Radio / Checkbox Indicator

/// 右侧单选 Radio（频道强调色实心外环 + 居中圆点）与多选 Checkbox 指示器
struct ClarifySelectionIndicator: View {
    let isMultiSelect: Bool
    let isSelected: Bool
    let accentColor: Color
    let palette: UltronPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        isMultiSelect: Bool,
        isSelected: Bool,
        accentColor: Color,
        palette: UltronPalette
    ) {
        self.isMultiSelect = isMultiSelect
        self.isSelected = isSelected
        self.accentColor = accentColor
        self.palette = palette
    }

    private var innerForeground: Color {
        palette.isDark ? palette.paper : Color.white
    }

    private var unselectedStroke: Color {
        palette.tertiaryInk.opacity(0.55)
    }

    var body: some View {
        ZStack {
            if isMultiSelect {
                checkboxBody
            } else {
                radioBody
            }
        }
        .frame(width: ClarifyCardMetrics.indicatorSize, height: ClarifyCardMetrics.indicatorSize)
        .animation(
            UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion),
            value: isSelected
        )
        .accessibilityHidden(true)
    }

    private var radioBody: some View {
        ZStack {
            Circle()
                .fill(isSelected ? accentColor : Color.clear)
                .overlay {
                    Circle()
                        .strokeBorder(
                            isSelected ? accentColor : unselectedStroke,
                            lineWidth: 1.5
                        )
                }

            Circle()
                .fill(innerForeground)
                .frame(width: 7, height: 7)
                .scaleEffect(isSelected ? 1.0 : 0.35)
                .opacity(isSelected ? 1.0 : 0.0)
        }
    }

    private var checkboxBody: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return ZStack {
            shape
                .fill(isSelected ? accentColor : Color.clear)
                .overlay {
                    shape.strokeBorder(
                        isSelected ? accentColor : unselectedStroke,
                        lineWidth: 1.5
                    )
                }

            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(innerForeground)
                .scaleEffect(isSelected ? 1.0 : 0.4)
                .opacity(isSelected ? 1.0 : 0.0)
        }
    }
}

// MARK: - Option Row Press Feedback Style

/// 为干净无框的 Duet 选项行提供克制的按压高光，同时保持文字与标题左缘完全齐平
struct ClarifyOptionRowButtonStyle: ButtonStyle {
    let palette: UltronPalette

    func makeBody(configuration: Configuration) -> some View {
        ClarifyOptionRowButtonBody(configuration: configuration, palette: palette)
    }

    private struct ClarifyOptionRowButtonBody: View {
        let configuration: Configuration
        let palette: UltronPalette
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(configuration.isPressed ? palette.surfaceSoft.opacity(0.72) : Color.clear)
                        .padding(.horizontal, -8)
                }
                .opacity(configuration.isPressed ? 0.86 : 1.0)
                .animation(
                    UltronMotion.resolve(UltronMotion.press, reduceMotion: reduceMotion),
                    value: configuration.isPressed
                )
        }
    }
}

// MARK: - Client-Side Snoozed Undo / Recovery Bar

/// 端侧暂隐后位于输入框正上方的撤销 / 常驻恢复条。
/// 诚实表述端侧暂隐状态（不伪造服务端定时延后时刻）：
/// - `isUndoWindowActive == true`（约 4.5s 内）：紧凑白底胶囊「已暂时隐藏 · 撤销」；
/// - `isUndoWindowActive == false`（超时后）：原地收敛为绑定未结请求的常驻恢复条「待补充说明 · 展开 / 跳过」。
struct ClarifySnoozedBar: View {
    let isUndoWindowActive: Bool
    let questionPreview: String
    let isSubmitting: Bool
    let palette: UltronPalette
    let accentColor: Color
    let onRestore: () -> Void
    let onSkipToServer: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        isUndoWindowActive: Bool,
        questionPreview: String = "",
        isSubmitting: Bool = false,
        palette: UltronPalette,
        accentColor: Color = .vermilion,
        onRestore: @escaping () -> Void,
        onSkipToServer: @escaping () -> Void
    ) {
        self.isUndoWindowActive = isUndoWindowActive
        self.questionPreview = questionPreview
        self.isSubmitting = isSubmitting
        self.palette = palette
        self.accentColor = accentColor
        self.onRestore = onRestore
        self.onSkipToServer = onSkipToServer
    }

    private var trimmedPreview: String {
        questionPreview.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        Group {
            if isUndoWindowActive {
                undoPill
            } else {
                settledRecoveryBar
            }
        }
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: isUndoWindowActive
        )
    }

    private var undoPill: some View {
        HStack(spacing: 12) {
            Text("已暂时隐藏")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(1)

            Button {
                guard !isSubmitting else { return }
                Haptics.soft()
                onRestore()
            } label: {
                Text("撤销")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .disabled(isSubmitting)
            .accessibilityLabel("撤销隐藏，恢复提问卡片")
        }
        .padding(.horizontal, 16)
        .frame(minHeight: ClarifyCardMetrics.snoozedBarMinHeight)
        .background(palette.surface, in: Capsule())
        .overlay {
            Capsule()
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .shadow(color: palette.contactShadow, radius: 4, x: 0, y: 2)
        .shadow(color: palette.shadow, radius: 10, x: 0, y: 4)
    }

    private var settledRecoveryBar: some View {
        HStack(spacing: 10) {
            Button {
                guard !isSubmitting else { return }
                Haptics.soft()
                onRestore()
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)

                    HStack(spacing: 5) {
                        Text("待补充说明")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.ink)
                            .fixedSize()

                        if !trimmedPreview.isEmpty {
                            Text("·")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryInk)
                                .accessibilityHidden(true)

                            Text(verbatim: trimmedPreview)
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Text("展开")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .fixedSize()
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSubmitting)
            .accessibilityLabel(
                trimmedPreview.isEmpty
                    ? "展开待补充说明卡片"
                    : "展开待补充说明：\(trimmedPreview)"
            )

            Rectangle()
                .fill(palette.hairline)
                .frame(width: 0.75, height: 12)
                .accessibilityHidden(true)

            Button {
                guard !isSubmitting else { return }
                Haptics.soft()
                onSkipToServer()
            } label: {
                Group {
                    if isSubmitting {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .controlSize(.small)
                            .scaleEffect(0.78)
                            .tint(palette.secondaryInk)
                    } else {
                        Text("跳过")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                    }
                }
                .frame(minWidth: 28, minHeight: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .disabled(isSubmitting)
            .accessibilityLabel(isSubmitting ? "正在跳过提问" : "跳过并通知服务端")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: ClarifyCardMetrics.snoozedBarMinHeight)
        .background(
            palette.surface,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .shadow(color: palette.contactShadow, radius: 4, x: 0, y: 2)
        .shadow(color: palette.shadow, radius: 10, x: 0, y: 4)
    }
}

// MARK: - Scroll-to-Bottom Accessory Above Clarify Card

/// 悬于提问卡片右上外侧的回底 `↓` 圆形按钮（直径锚定 `UltronDockMetrics.composerActionSize` = 34pt）
struct ClarifyScrollToBottomButton: View {
    let hasUnreadBelowBottom: Bool
    let unreadCount: Int
    let palette: UltronPalette
    let action: () -> Void

    init(
        hasUnreadBelowBottom: Bool = false,
        unreadCount: Int = 0,
        palette: UltronPalette,
        action: @escaping () -> Void
    ) {
        self.hasUnreadBelowBottom = hasUnreadBelowBottom
        self.unreadCount = unreadCount
        self.palette = palette
        self.action = action
    }

    var body: some View {
        Button {
            Haptics.soft()
            action()
        } label: {
            Image(systemName: "arrow.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.ink)
                .floatingCircleSurface(palette, size: UltronDockMetrics.composerActionSize)
                .overlay(alignment: .topTrailing) {
                    if hasUnreadBelowBottom {
                        Text(unreadCount > 0 ? "\(unreadCount)" : "")
                            .font(.system(size: unreadCount > 9 ? 8 : 9, weight: .bold))
                            .foregroundStyle(Color.white)
                            .frame(minWidth: 16, minHeight: 16)
                            .padding(.horizontal, unreadCount > 9 ? 2 : 0)
                            .background(Color.vermilion, in: Capsule())
                            .overlay(Capsule().stroke(palette.paper, lineWidth: 1.5))
                            .offset(x: 1, y: -1)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
        }
        .buttonStyle(PressScaleStyle(scale: 0.90))
        .accessibilityLabel(hasUnreadBelowBottom ? "回到底部（有新回复）" : "回到底部")
    }
}
