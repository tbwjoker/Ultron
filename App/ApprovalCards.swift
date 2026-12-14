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

// MARK: - Interactive Clarify Card (Single Select, Multi Select & Free Input)

struct ClarifyRequestCard: View {
    let request: ClarifyRequest
    let palette: UltronPalette
    let isSubmitting: Bool
    let onSubmit: (_ answers: [String: String?]) -> Void
    let onCancel: () -> Void

    @State private var singleSelections: [String: String] = [:]
    @State private var multiSelections: [String: [String]] = [:]
    @State private var customInputs: [String: String] = [:]

    private var hasAnyAnswer: Bool {
        for q in request.questions {
            if resolvedAnswer(for: q) != nil {
                return true
            }
        }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            ViewThatFits(in: .vertical) {
                questionsList
                ScrollView(.vertical, showsIndicators: true) {
                    questionsList
                        .padding(.trailing, 2)
                }
            }
            .frame(maxHeight: 320)

            footerButtons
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
        .onChange(of: request.id) { _, _ in
            singleSelections = [:]
            multiSelections = [:]
            customInputs = [:]
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "questionmark.bubble")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.vermilion)
                .frame(width: 28, height: 28)
                .background(palette.vermilionWash, in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(request.questions.count > 1 ? "需要补充说明 · 共 \(request.questions.count) 题" : "需要补充说明")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.vermilion)

                Text("回答后将继续当前任务")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                Haptics.soft()
                onCancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(width: 26, height: 26)
                    .background(palette.surfaceSoft, in: Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.90))
            .disabled(isSubmitting)
            .accessibilityLabel("取消补充说明")
        }
    }

    private var questionsList: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(Array(request.questions.enumerated()), id: \.element.qid) { index, question in
                if index > 0 {
                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 0.5)
                }
                questionSection(question, index: index, total: request.questions.count)
            }
        }
    }

    private func questionSection(_ question: ClarifyQuestion, index: Int, total: Int) -> some View {
        let promptText = total > 1 ? "\(index + 1). \(question.question)" : question.question
        let choices = question.choices ?? []

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: promptText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                    .fixedSize(horizontal: false, vertical: true)

                if !choices.isEmpty && question.multiSelect {
                    Text("可多选")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.tertiaryInk)
                        .fixedSize()
                }
            }

            if !choices.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { _, option in
                        choiceOptionRow(option, for: question)
                    }
                }
            }

            TextField(
                choices.isEmpty
                    ? "请输入你的回答…"
                    : (question.multiSelect ? "其他补充（可选）…" : "或者自己输入回答…"),
                text: customInputBinding(for: question),
                axis: .vertical
            )
            .font(.footnote)
            .foregroundStyle(palette.ink)
            .lineLimit(1...4)
            .textFieldStyle(.plain)
            .disabled(isSubmitting)
            .padding(.horizontal, 11)
            .padding(.vertical, 8.5)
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
    }

    private func choiceOptionRow(_ option: String, for question: ClarifyQuestion) -> some View {
        let isSelected: Bool = {
            if question.multiSelect {
                return (multiSelections[question.qid] ?? []).contains(option)
            }
            return singleSelections[question.qid] == option
        }()

        let iconName: String = {
            if question.multiSelect {
                return isSelected ? "checkmark.square.fill" : "square"
            }
            return isSelected ? "checkmark.circle.fill" : "circle"
        }()

        return Button {
            toggleChoice(option, for: question)
        } label: {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: iconName)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(isSelected ? Color.vermilion : palette.tertiaryInk)

                Text(verbatim: option)
                    .font(.footnote.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8.5)
            .background(
                isSelected ? palette.vermilionWash : palette.surfaceSoft.opacity(palette.isDark ? 0.55 : 0.70),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(
                        isSelected ? Color.vermilion.opacity(palette.isDark ? 0.42 : 0.30) : palette.hairline.opacity(0.75),
                        lineWidth: 0.7
                    )
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .disabled(isSubmitting)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var footerButtons: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.soft()
                onCancel()
            } label: {
                Text("取消")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9.5)
                    .background(palette.surfaceSoft, in: Capsule())
                    .overlay {
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.7)
                            .allowsHitTesting(false)
                    }
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .disabled(isSubmitting)

            Button {
                Haptics.tap()
                onSubmit(buildAnswers())
            } label: {
                Text("提交回答")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.isDark ? palette.paper : Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9.5)
                    .background(palette.ink, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .disabled(isSubmitting || (!request.questions.isEmpty && !hasAnyAnswer))
            .opacity((isSubmitting || (!request.questions.isEmpty && !hasAnyAnswer)) ? 0.45 : 1)
        }
    }

    private func customInputBinding(for question: ClarifyQuestion) -> Binding<String> {
        Binding(
            get: { customInputs[question.qid] ?? "" },
            set: { newValue in
                customInputs[question.qid] = newValue
                if !question.multiSelect,
                   !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    singleSelections.removeValue(forKey: question.qid)
                }
            }
        )
    }

    private func toggleChoice(_ option: String, for question: ClarifyQuestion) {
        guard !isSubmitting else { return }
        Haptics.selection()
        if question.multiSelect {
            var current = multiSelections[question.qid] ?? []
            if let idx = current.firstIndex(of: option) {
                current.remove(at: idx)
            } else {
                current.append(option)
            }
            multiSelections[question.qid] = current
        } else {
            if singleSelections[question.qid] == option {
                singleSelections.removeValue(forKey: question.qid)
            } else {
                singleSelections[question.qid] = option
                customInputs[question.qid] = ""
            }
        }
    }

    private func resolvedAnswer(for question: ClarifyQuestion) -> String? {
        let custom = customInputs[question.qid]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if question.multiSelect {
            let selected = multiSelections[question.qid] ?? []
            var ordered: [String] = []
            if let choices = question.choices {
                for c in choices where selected.contains(c) {
                    ordered.append(c)
                }
            }
            for s in selected where !ordered.contains(s) {
                ordered.append(s)
            }
            if !custom.isEmpty {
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

    private func buildAnswers() -> [String: String?] {
        var result: [String: String?] = [:]
        for question in request.questions {
            result[question.qid] = resolvedAnswer(for: question)
        }
        return result
    }
}
