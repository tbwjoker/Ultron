import SwiftUI

// MARK: - Interactive Approval Card (Warm Paper Style)

struct ApprovalRequestCard: View {
    let request: ApprovalRequest
    let palette: UltronPalette
    let isSubmitting: Bool
    let onAppearAck: () -> Void
    let onDecision: (_ choice: ApprovalChoice, _ reason: String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isTargetExpanded = false
    @State private var denyReason = ""
    @State private var confirmAlways = false

    private var orderedChoices: [ApprovalChoice] {
        ApprovalChoice.allCases.filter { request.choices.contains($0) }
    }

    private var riskAccent: Color {
        guard let raw = request.risk?.lowercased() else { return .amberWarm }
        if raw.contains("high") || raw.contains("critical") || raw.contains("danger") || raw.contains("高") || raw.contains("危") {
            return .vermilion
        }
        if raw.contains("low") || raw.contains("低") {
            return .jade
        }
        return .amberWarm
    }

    private var kindIconName: String {
        switch request.kind {
        case .command: return "terminal"
        case .access: return "folder"
        case .network: return "network"
        }
    }

    private var eyebrowLabel: String {
        switch request.kind {
        case .command:
            if let tool = request.toolName, !tool.isEmpty {
                return "需要您批准 · \(tool)"
            }
            return "需要您批准执行"
        case .access(_, let mode):
            if let mode {
                return "文件访问 · \(mode.label)"
            }
            return "需要您批准文件访问"
        case .network(_, let label):
            if let label, !label.isEmpty {
                return "网络访问 · \(label)"
            }
            return "需要您批准网络访问"
        }
    }

    private var headlineTitle: String {
        if let desc = request.description, !desc.isEmpty {
            return desc
        }
        switch request.kind {
        case .command:
            return "确认执行远端命令"
        case .access(_, let mode):
            return mode == .readWrite ? "确认读写此路径" : "确认访问此路径"
        case .network:
            return "确认访问外部站点"
        }
    }

    private var targetCaption: String {
        switch request.kind {
        case .command: return "命令"
        case .access: return "路径"
        case .network: return "站点"
        }
    }

    private func localizedRisk(_ raw: String) -> String {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "high": return "高风险"
        case "critical": return "极高风险"
        case "medium", "moderate": return "中风险"
        case "low": return "低风险"
        default: return raw
        }
    }

    private var alwaysConfirmSummary: String {
        if let target = request.targetDisplayText, !target.isEmpty {
            let preview = target.count > 80 ? String(target.prefix(79)) + "…" : target
            return "确认「一直允许」后，后续匹配该规则的同类操作将不再弹窗确认。\n\n\(preview)"
        }
        return "确认「一直允许」后，后续匹配该规则的同类操作将不再弹窗确认。"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerSection

            if let target = request.targetDisplayText, !target.isEmpty {
                targetBlock(target)
            }

            if let risk = request.risk, !risk.isEmpty {
                riskRow(risk)
            }

            if request.supportsDenyReason && orderedChoices.contains(.deny) {
                denyReasonField
            }

            actionButtonsSection
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .background(
            palette.surface,
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .shadow(color: palette.shadow, radius: 14, x: 0, y: 6)
        .onAppear {
            onAppearAck()
        }
        .onChange(of: request.id) { _, _ in
            isTargetExpanded = false
            denyReason = ""
            confirmAlways = false
            onAppearAck()
        }
        .alert("确认一直允许？", isPresented: $confirmAlways) {
            Button("取消", role: .cancel) {}
            Button("确认一直允许", role: .destructive) {
                Haptics.warning()
                onDecision(.always, nil)
            }
        } message: {
            Text(alwaysConfirmSummary)
        }
    }

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: kindIconName)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(riskAccent)
                .frame(width: 28, height: 28)
                .background(
                    riskAccent.opacity(palette.isDark ? 0.20 : 0.12),
                    in: Circle()
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: eyebrowLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(riskAccent)
                    .lineLimit(1)

                Text(verbatim: headlineTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func targetBlock(_ target: String) -> some View {
        let isLong = target.count > 96 || target.contains("\n")

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(targetCaption)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.tertiaryInk)

                if case .access(_, let mode?) = request.kind {
                    Text(mode.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(mode == .readWrite ? Color.amberWarm : palette.secondaryInk)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            mode == .readWrite ? palette.amberWash : palette.surfaceSoft,
                            in: Capsule()
                        )
                }

                Spacer(minLength: 4)

                if isLong {
                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            isTargetExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(isTargetExpanded ? "收起" : "展开")
                            Image(systemName: isTargetExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isTargetExpanded ? "收起完整内容" : "展开完整内容")
                }
            }

            if isTargetExpanded {
                ScrollView(.vertical, showsIndicators: true) {
                    Text(verbatim: target)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 168)
            } else {
                Text(verbatim: target)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(palette.ink)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            palette.codeSurface,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline.opacity(0.85), lineWidth: 0.65)
                .allowsHitTesting(false)
        }
    }

    private func riskRow(_ risk: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: riskAccent == .jade ? "shield.lefthalf.filled" : "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(riskAccent)

            Text(verbatim: "风险 · \(localizedRisk(risk))")
                .font(.caption.weight(.medium))
                .foregroundStyle(riskAccent)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var denyReasonField: some View {
        TextField("拒绝原因（可选）", text: $denyReason)
            .font(.caption)
            .foregroundStyle(palette.ink)
            .textFieldStyle(.plain)
            .disabled(isSubmitting)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                palette.surfaceSoft.opacity(palette.isDark ? 0.72 : 0.85),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(palette.hairline.opacity(0.85), lineWidth: 0.65)
                    .allowsHitTesting(false)
            }
    }

    @ViewBuilder
    private var actionButtonsSection: some View {
        let choices = orderedChoices
        if choices.count <= 2 {
            HStack(spacing: 8) {
                ForEach(choices) { choice in
                    choiceButton(choice)
                }
            }
        } else {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 8),
                    GridItem(.flexible(), spacing: 8)
                ],
                spacing: 8
            ) {
                ForEach(choices) { choice in
                    choiceButton(choice)
                }
            }
        }
    }

    private func choiceButton(_ choice: ApprovalChoice) -> some View {
        let isPrimary = (choice == .once)
        let isDeny = (choice == .deny)
        let isAlways = (choice == .always)

        let fg: Color = {
            if isPrimary { return palette.isDark ? palette.paper : Color.white }
            if isDeny { return Color.vermilion }
            if isAlways { return Color.amberWarm }
            return palette.ink
        }()

        let bg: Color = {
            if isPrimary { return palette.ink }
            if isDeny { return palette.vermilionWash }
            if isAlways { return palette.amberWash }
            return palette.surfaceSoft
        }()

        let border: Color = {
            if isPrimary { return .clear }
            if isDeny { return Color.vermilion.opacity(palette.isDark ? 0.34 : 0.24) }
            if isAlways { return Color.amberWarm.opacity(palette.isDark ? 0.36 : 0.26) }
            return palette.hairline
        }()

        return Button {
            handleChoiceTap(choice)
        } label: {
            Text(choice.label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(fg)
                .lineLimit(1)
                .minimumScaleFactor(0.88)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 10)
                .padding(.vertical, 9.5)
                .background(bg, in: Capsule())
                .overlay {
                    if border != .clear {
                        Capsule()
                            .stroke(border, lineWidth: 0.7)
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .disabled(isSubmitting)
        .opacity(isSubmitting ? 0.55 : 1)
    }

    private func handleChoiceTap(_ choice: ApprovalChoice) {
        guard !isSubmitting else { return }
        if choice == .always {
            Haptics.warning()
            confirmAlways = true
            return
        }
        Haptics.tap()
        let reason: String? = (choice == .deny && request.supportsDenyReason)
            ? denyReason.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        onDecision(choice, reason?.isEmpty == false ? reason : nil)
    }
}

// MARK: - Interactive Clarify Card (Duet Form A Docked & Form B Inline Thread)

struct ClarifyRequestCard: View {
    let request: ClarifyRequest
    let palette: UltronPalette
    let accentColor: Color
    let presentationStyle: ClarifyCardPresentationStyle
    let isSubmitting: Bool
    private let externalDraft: Binding<ClarifyDraftState>?
    let onSubmit: (_ answers: [String: String?]) -> Void
    let onCancel: () -> Void
    let onDismissTemporarily: (() -> Void)?

    @State private var localDraft = ClarifyDraftState()

    init(
        request: ClarifyRequest,
        palette: UltronPalette,
        accentColor: Color = .vermilion,
        presentationStyle: ClarifyCardPresentationStyle = .dockedFloating,
        isSubmitting: Bool = false,
        draft: Binding<ClarifyDraftState>? = nil,
        onSubmit: @escaping (_ answers: [String: String?]) -> Void,
        onCancel: @escaping () -> Void = {},
        onDismissTemporarily: (() -> Void)? = nil
    ) {
        self.request = request
        self.palette = palette
        self.accentColor = accentColor
        self.presentationStyle = presentationStyle
        self.isSubmitting = isSubmitting
        self.externalDraft = draft
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        self.onDismissTemporarily = onDismissTemporarily
    }

    var body: some View {
        ClarifyRequestCardContent(
            request: request,
            palette: palette,
            accentColor: accentColor,
            presentationStyle: presentationStyle,
            isSubmitting: isSubmitting,
            draft: externalDraft ?? $localDraft,
            onSubmit: onSubmit,
            onCancel: onCancel,
            onDismissTemporarily: onDismissTemporarily
        )
        .onChange(of: request.id) { _, _ in
            if externalDraft == nil {
                localDraft = ClarifyDraftState()
            }
        }
    }
}

private struct ClarifyRequestCardContent: View {
    let request: ClarifyRequest
    let palette: UltronPalette
    let accentColor: Color
    let presentationStyle: ClarifyCardPresentationStyle
    let isSubmitting: Bool
    @Binding var draft: ClarifyDraftState
    let onSubmit: (_ answers: [String: String?]) -> Void
    let onCancel: () -> Void
    let onDismissTemporarily: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedQuestionID: String?
    @State private var pendingFocusQuestionID: String?
    @State private var questionsHeight: CGFloat = 0

    private var isSingleQuestion: Bool {
        request.questions.count == 1
    }

    private var singleQuestion: ClarifyQuestion? {
        isSingleQuestion ? request.questions.first : nil
    }

    private var canSubmit: Bool {
        request.questions.isEmpty || draft.hasAnyAnswer(for: request.questions)
    }

    private var cardCornerRadius: CGFloat {
        presentationStyle == .inlineThread
            ? ClarifyCardMetrics.inlineCornerRadius
            : ClarifyCardMetrics.dockedCornerRadius
    }

    private var confirmCornerRadius: CGFloat {
        presentationStyle == .inlineThread
            ? ClarifyCardMetrics.inlineConfirmCornerRadius
            : ClarifyCardMetrics.confirmButtonHeight / 2
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 13) {
                headerSection
                if !request.questions.isEmpty {
                    questionsContainer
                }
            }
            .opacity(isSubmitting ? 0.35 : 1)

            confirmButton
        }
        .padding(.horizontal, ClarifyCardMetrics.horizontalInnerPadding)
        .padding(.vertical, ClarifyCardMetrics.verticalInnerPadding)
        .background(palette.surface, in: cardShape)
        .overlay {
            cardShape
                .stroke(palette.hairline.opacity(0.95), lineWidth: 0.75)
                .allowsHitTesting(false)
        }
        .shadow(
            color: presentationStyle == .inlineThread ? palette.contactShadow : palette.shadow,
            radius: presentationStyle == .inlineThread ? 4 : 14,
            x: 0,
            y: presentationStyle == .inlineThread ? 2 : 6
        )
        .onChange(of: request.id) { _, _ in
            focusedQuestionID = nil
            pendingFocusQuestionID = nil
        }
        .onChange(of: isSubmitting) { _, submitting in
            if submitting {
                focusedQuestionID = nil
                pendingFocusQuestionID = nil
            }
        }
        .task(id: pendingFocusQuestionID) {
            guard let targetQID = pendingFocusQuestionID else { return }
            await Task.yield()
            guard !Task.isCancelled, !isSubmitting else { return }
            focusedQuestionID = targetQID
            pendingFocusQuestionID = nil
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: headerTitleText)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .lineSpacing(2.5)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                if let single = singleQuestion,
                   single.multiSelect,
                   !(single.choices ?? []).isEmpty {
                    Text("可多选")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.tertiaryInk)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if presentationStyle == .dockedFloating {
                dismissButton
            }
        }
    }

    private var headerTitleText: String {
        if let single = singleQuestion {
            return single.question
        }
        if request.questions.count > 1 {
            return "需要补充说明 · 共 \(request.questions.count) 题"
        }
        return "需要补充说明"
    }

    private var dismissButton: some View {
        Button {
            guard !isSubmitting else { return }
            Haptics.soft()
            focusedQuestionID = nil
            if let onDismissTemporarily {
                onDismissTemporarily()
            } else {
                onCancel()
            }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.tertiaryInk)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.88))
        .padding(.trailing, -6)
        .padding(.top, -5)
        .disabled(isSubmitting)
        .accessibilityLabel(onDismissTemporarily != nil ? "暂时隐藏提问卡片" : "取消补充说明")
    }

    // MARK: - Questions & Choices

    @ViewBuilder
    private var questionsContainer: some View {
        if presentationStyle == .inlineThread {
            questionsList
        } else {
            // ScrollView 会吃满上限，按内容实际高度收紧，避免题少时卡片里留大片空白。
            ScrollView(.vertical, showsIndicators: true) {
                questionsList
                    .padding(.trailing, 2)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        questionsHeight = height
                    }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: min(questionsHeight, ClarifyCardMetrics.dockedQuestionsMaxHeight))
        }
    }

    private var questionsList: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let single = singleQuestion {
                questionBody(single)
            } else {
                ForEach(Array(request.questions.enumerated()), id: \.element.qid) { index, question in
                    if index > 0 {
                        Rectangle()
                            .fill(palette.hairline)
                            .frame(height: 0.5)
                    }
                    multiQuestionSection(question, index: index)
                }
            }
        }
    }

    private func multiQuestionSection(_ question: ClarifyQuestion, index: Int) -> some View {
        let choices = question.choices ?? []

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "\(index + 1). \(question.question)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)

                if !choices.isEmpty && question.multiSelect {
                    Text("可多选")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.tertiaryInk)
                        .fixedSize()
                }
            }

            questionBody(question)
        }
    }

    private func questionBody(_ question: ClarifyQuestion) -> some View {
        let choices = question.choices ?? []
        let showCustomInput = draft.isCustomInputVisible(for: question)

        return VStack(alignment: .leading, spacing: showCustomInput ? 8 : 4) {
            if !choices.isEmpty {
                if !isSingleQuestion {
                    if choices.contains(where: { $0.count > 12 || $0.contains("\n") }) {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(Array(choices.enumerated()), id: \.offset) { _, option in
                                compactChoice(option, for: question, isGrid: true)
                            }
                        }
                    } else {
                        FlowChipLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                            ForEach(Array(choices.enumerated()), id: \.offset) { _, option in
                                compactChoice(option, for: question, isGrid: false)
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: presentationStyle == .inlineThread ? 0 : 2) {
                        ForEach(Array(choices.enumerated()), id: \.offset) { offset, option in
                            if presentationStyle == .inlineThread && offset > 0 {
                                Rectangle()
                                    .fill(palette.hairline.opacity(0.75))
                                    .frame(height: 0.5)
                            }
                            choiceOptionRow(option, for: question)
                        }
                    }
                }
            }

            if showCustomInput {
                customInputField(for: question, hasChoices: !choices.isEmpty)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .move(edge: .top))
                    )
            } else if !choices.contains(where: ClarifyDraftState.isOtherChoice) {
                expandCustomInputTrigger(for: question)
            }
        }
    }

    private func compactChoice(_ option: String, for question: ClarifyQuestion, isGrid: Bool) -> some View {
        let selected = question.multiSelect
            ? (draft.multiSelections[question.qid] ?? []).contains(option)
            : draft.singleSelections[question.qid] == option
        return Button {
            toggleChoice(option, for: question)
            if ClarifyDraftState.isOtherChoice(option), draft.isCustomInputVisible(for: question) {
                pendingFocusQuestionID = question.qid
            }
        } label: {
            Text(verbatim: option)
                .font(.subheadline.weight(selected ? .medium : .regular))
                .foregroundStyle(palette.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, isGrid ? 12 : 9)
                .frame(maxWidth: isGrid ? .infinity : nil, minHeight: 40, alignment: .leading)
                .background(
                    selected ? accentColor.opacity(palette.isDark ? 0.22 : 0.10) : palette.surface,
                    in: RoundedRectangle(cornerRadius: isGrid ? 8 : 20)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: isGrid ? 8 : 20)
                        .strokeBorder(selected ? accentColor.opacity(0.65) : palette.hairline, lineWidth: 1)
                }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(isSubmitting)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choiceOptionRow(_ option: String, for question: ClarifyQuestion) -> some View {
        let isSelected: Bool = {
            if question.multiSelect {
                return (draft.multiSelections[question.qid] ?? []).contains(option)
            }
            return draft.singleSelections[question.qid] == option
        }()

        return Button {
            toggleChoice(option, for: question)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: option)
                    .font(.subheadline.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ClarifySelectionIndicator(
                    isMultiSelect: question.multiSelect,
                    isSelected: isSelected,
                    accentColor: accentColor,
                    palette: palette
                )
            }
            .frame(minHeight: ClarifyCardMetrics.optionRowMinHeight)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(ClarifyOptionRowButtonStyle(palette: palette))
        .disabled(isSubmitting)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(
            question.multiSelect
                ? (isSelected ? "轻点取消勾选" : "轻点勾选此项")
                : (isSelected ? "轻点取消选择" : "轻点选择此项")
        )
    }

    private func expandCustomInputTrigger(for question: ClarifyQuestion) -> some View {
        Button {
            guard !isSubmitting else { return }
            Haptics.soft()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                draft.expandedCustomInputQIDs.insert(question.qid)
            }
            pendingFocusQuestionID = question.qid
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.tertiaryInk)

                Text(question.multiSelect ? "其他补充…" : "其他回答…")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)

                Spacer(minLength: 0)
            }
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting)
        .accessibilityLabel(question.multiSelect ? "展开其他补充输入框" : "展开其他回答输入框")
    }

    private func customInputField(for question: ClarifyQuestion, hasChoices: Bool) -> some View {
        let isFocused = focusedQuestionID == question.qid
        let currentText = draft.customInputs[question.qid] ?? ""
        let showClearOrCollapse = !isSubmitting && (hasChoices || !currentText.isEmpty)

        return HStack(alignment: .center, spacing: 8) {
            TextField(
                hasChoices
                    ? (question.multiSelect ? "其他补充（可选）…" : "输入其他回答…")
                    : "请输入你的回答…",
                text: customInputBinding(for: question),
                axis: .vertical
            )
            .font(.subheadline)
            .foregroundStyle(palette.ink)
            .lineLimit(1...4)
            .textFieldStyle(.plain)
            .focused($focusedQuestionID, equals: question.qid)
            .disabled(isSubmitting)

            if showClearOrCollapse {
                Button {
                    Haptics.soft()
                    if hasChoices {
                        focusedQuestionID = nil
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            draft.clearAndCollapseCustomInput(for: question.qid)
                        }
                    } else {
                        draft.setCustomInput("", for: question)
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(palette.tertiaryInk)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hasChoices ? "收起其他回答输入框" : "清空回答内容")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9.5)
        .background(
            palette.surfaceSoft.opacity(palette.isDark ? 0.72 : 0.82),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isFocused
                        ? accentColor.opacity(palette.isDark ? 0.55 : 0.45)
                        : palette.hairline.opacity(0.85),
                    lineWidth: isFocused ? 1.0 : 0.7
                )
                .allowsHitTesting(false)
        }
        .animation(
            UltronMotion.resolve(UltronMotion.composer, reduceMotion: reduceMotion),
            value: isFocused
        )
    }

    // MARK: - Full-Width Confirm Pill

    private var confirmButton: some View {
        let isActiveStyle = isSubmitting || canSubmit
        let shape = RoundedRectangle(cornerRadius: confirmCornerRadius, style: .continuous)

        return Button {
            guard !isSubmitting, canSubmit else { return }
            Haptics.tap()
            focusedQuestionID = nil
            onSubmit(draft.buildAnswers(for: request.questions))
        } label: {
            ZStack {
                if isSubmitting {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .tint(palette.composerActionForeground)
                        #if os(macOS)
                        .environment(\.colorScheme, palette.isDark ? .light : .dark)
                        #endif
                } else {
                    Text(isSingleQuestion ? "确认" : "提交")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isActiveStyle ? palette.composerActionForeground : palette.tertiaryInk)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: ClarifyCardMetrics.confirmButtonHeight)
            .background(
                isActiveStyle ? palette.composerActionFill : palette.surfaceSoft,
                in: shape
            )
            .contentShape(shape)
            .animation(
                UltronMotion.resolve(UltronMotion.crossfade, reduceMotion: reduceMotion),
                value: isActiveStyle
            )
            .animation(
                UltronMotion.resolve(UltronMotion.crossfade, reduceMotion: reduceMotion),
                value: isSubmitting
            )
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(isSubmitting || !canSubmit)
        .accessibilityLabel(isSubmitting ? "正在提交回答" : "确认")
        .accessibilityHint(canSubmit ? "提交已选择的回答" : "请先选择或输入回答")
    }

    // MARK: - Draft Helpers

    private func customInputBinding(for question: ClarifyQuestion) -> Binding<String> {
        Binding(
            get: { draft.customInputs[question.qid] ?? "" },
            set: { newValue in
                draft.setCustomInput(newValue, for: question)
            }
        )
    }

    private func toggleChoice(_ option: String, for question: ClarifyQuestion) {
        guard !isSubmitting else { return }
        Haptics.selection()
        focusedQuestionID = nil
        UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
            draft.toggleChoice(option, for: question)
        }
    }
}
