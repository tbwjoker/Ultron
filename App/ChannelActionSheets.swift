import SwiftUI

// MARK: - Unified Target for Channel Action Sheets

/// 长按菜单、顶栏或频道主页打开「指令」/「自定义」Sheet 的统一入参
struct ChannelActionTarget: Identifiable, Equatable {
    let conversation: Conversation
    let profile: ChannelProfile?

    init(conversation: Conversation, profile: ChannelProfile? = nil) {
        self.conversation = conversation
        self.profile = profile
    }

    var id: String {
        "\(conversation.id)-\(profile?.updatedAt.timeIntervalSince1970 ?? 0)"
    }

    static func == (lhs: ChannelActionTarget, rhs: ChannelActionTarget) -> Bool {
        lhs.conversation.id == rhs.conversation.id
            && lhs.conversation.title == rhs.conversation.title
            && lhs.conversation.opening == rhs.conversation.opening
            && lhs.conversation.answer == rhs.conversation.answer
            && lhs.conversation.date == rhs.conversation.date
            && lhs.conversation.count == rhs.conversation.count
            && lhs.profile == rhs.profile
    }
}

// MARK: - Channel Instructions Sheet (~90% Large Sheet)

/// Duet 风格「指令」大 Sheet：专注频道指令编辑，并在底部默认折叠保留语气与细粒度规则入口。
struct ChannelInstructionsSheetView: View {
    let channelName: String
    let tint: ChannelTint
    let initialNote: String
    let initialDefaultTone: CommunicationTone?
    let initialRules: [String]
    let onSave: (_ note: String, _ defaultTone: CommunicationTone?, _ rules: [String]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let normalizedInitialNote: String
    private let normalizedInitialRules: [String]

    @State private var note: String
    @State private var defaultTone: CommunicationTone?
    @State private var channelRules: [String]
    @State private var newRuleDraft: String = ""
    @State private var showAdvancedOptions: Bool = false
    @State private var hasAppliedInitialFocus: Bool = false
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case note
        case newRule
    }

    init(
        channelName: String,
        tint: ChannelTint = .vermilion,
        initialNote: String = "",
        initialDefaultTone: CommunicationTone? = nil,
        initialRules: [String] = [],
        onSave: @escaping (_ note: String, _ defaultTone: CommunicationTone?, _ rules: [String]) -> Void
    ) {
        let cleanedInitialNote = String(initialNote.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        let cleanedInitialRules = ChannelProfile.sanitizeRules(initialRules)

        self.channelName = channelName
        self.tint = tint
        self.initialNote = initialNote
        self.initialDefaultTone = initialDefaultTone
        self.initialRules = initialRules
        self.onSave = onSave
        self.normalizedInitialNote = cleanedInitialNote
        self.normalizedInitialRules = cleanedInitialRules

        _note = State(initialValue: initialNote)
        _defaultTone = State(initialValue: initialDefaultTone)
        _channelRules = State(initialValue: cleanedInitialRules)
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }
    private var tintColor: Color { tint.foreground(for: scheme) }

    private var displayChannelName: String {
        let trimmed = channelName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "频道" : trimmed
    }

    private var normalizedCurrentNote: String {
        String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
    }

    private var effectiveRules: [String] {
        let pending = newRuleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if pending.isEmpty {
            return ChannelProfile.sanitizeRules(channelRules)
        }
        return ChannelProfile.sanitizeRules(channelRules + [pending])
    }

    private var hasChanges: Bool {
        guard isNoteWithinLimit else { return false }
        return normalizedCurrentNote != normalizedInitialNote
            || defaultTone != initialDefaultTone
            || effectiveRules != normalizedInitialRules
    }

    private var isNoteWithinLimit: Bool {
        note.trimmingCharacters(in: .whitespacesAndNewlines).count <= 600
    }

    private var advancedSummaryText: String? {
        var parts: [String] = []
        if let defaultTone {
            parts.append(defaultTone.title)
        }
        if !channelRules.isEmpty {
            parts.append("\(channelRules.count) 条规则")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    editorCard

                    Text("Ultron 会在此频道及其任务中遵循这些指令。")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineSpacing(2)
                        .padding(.horizontal, 5)

                    advancedDisclosureCard
                        .padding(.top, 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .ultronScrollEdgeSoft(.vertical)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle("指令")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        Haptics.tap()
                        dismiss()
                    }
                    .foregroundStyle(palette.ink)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        commitSave()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(hasChanges && isNoteWithinLimit ? Color.vermilion : palette.tertiaryInk)
                    .disabled(!hasChanges || !isNoteWithinLimit)
                }
            }
            .task {
                guard !hasAppliedInitialFocus else { return }
                hasAppliedInitialFocus = true
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
                focusedField = .note
            }
        }
        .tint(Color.vermilion)
        .presentationDragIndicator(.visible)
        #if os(iOS)
        .presentationDetents([.large])
        .presentationBackgroundInteraction(.disabled)
        #endif
        .modifier(ChannelActionSheetPresentationModifier(kind: .instructions))
    }

    // MARK: - Main Editor Card

    private var editorCard: some View {
        let currentCount = note.trimmingCharacters(in: .whitespacesAndNewlines).count

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("#\(displayChannelName)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)

                Spacer(minLength: 8)

                if currentCount >= 480 {
                    Text("\(currentCount)/600")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(currentCount > 600 ? Color.vermilion : palette.tertiaryInk)
                }
            }

            ZStack(alignment: .topLeading) {
                if note.isEmpty {
                    Text("Ultron 在此频道中应如何工作？")
                        .font(.subheadline)
                        .foregroundStyle(palette.tertiaryInk)
                        #if os(iOS)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        #else
                        .padding(.top, 1)
                        .padding(.leading, 5)
                        #endif
                        .allowsHitTesting(false)
                }

                TextEditor(text: $note)
                    .scrollContentBackground(.hidden)
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)
                    .focused($focusedField, equals: .note)
                    .frame(minHeight: 144)
                    .accessibilityLabel("频道指令")
            }
        }
        .padding(14)
        .frame(minHeight: 185, alignment: .topLeading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    focusedField == .note ? tint.stroke(for: scheme, emphasized: true) : palette.hairline,
                    lineWidth: focusedField == .note ? 1.1 : 1.0
                )
        )
        .animation(
            UltronMotion.resolve(UltronMotion.composer, reduceMotion: reduceMotion),
            value: focusedField
        )
    }

    // MARK: - Collapsed Tone & Fine-Grained Rules Disclosure

    private var advancedDisclosureCard: some View {
        DisclosureGroup(isExpanded: $showAdvancedOptions) {
            VStack(alignment: .leading, spacing: 14) {
                channelToneSection

                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 0.65)

                channelRulesSection
            }
            .padding(.top, 12)
        } label: {
            HStack(spacing: 8) {
                Text("语气与细粒度规则")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                Spacer(minLength: 6)
                if let summary = advancedSummaryText {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                }
            }
        }
        .tint(palette.tertiaryInk)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        )
    }

    private var channelToneSection: some View {
        let toneOptions: [(tone: CommunicationTone?, label: String)] = [
            (nil, "跟随全局"),
            (.concise, CommunicationTone.concise.title),
            (.warm, CommunicationTone.warm.title),
            (.companion, CommunicationTone.companion.title)
        ]

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("本频道默认语气")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                Spacer()
                Text(defaultTone?.subtitle ?? "沿用全局回复语气")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineLimit(1)
            }

            HStack(spacing: 6) {
                ForEach(toneOptions.indices, id: \.self) { index in
                    let option = toneOptions[index]
                    let isSelected = defaultTone == option.tone
                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            defaultTone = option.tone
                        }
                    } label: {
                        Text(option.label)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? tintColor : palette.secondaryInk)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7.5)
                            .background(
                                Capsule()
                                    .fill(isSelected ? tint.wash(for: scheme) : palette.surfaceSoft.opacity(0.75))
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isSelected ? tint.stroke(for: scheme, emphasized: true) : Color.clear,
                                        lineWidth: 0.85
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("本频道默认语气：\(option.label)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private var channelRulesSection: some View {
        let trimmedRule = newRuleDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("频道专属规则")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                Spacer()
                Text("\(channelRules.count)/20")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
            }

            if !channelRules.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(channelRules.enumerated()), id: \.offset) { index, rule in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(tintColor.opacity(0.75))
                                .frame(width: 5, height: 5)
                                .padding(.top, 7)

                            Text(rule)
                                .font(.subheadline)
                                .foregroundStyle(palette.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                removeRule(at: index)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(palette.tertiaryInk)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("删除规则：\(rule)")
                        }
                        .padding(.vertical, 2)
                    }
                }

                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 0.6)
            }

            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(trimmedRule.isEmpty ? palette.tertiaryInk : tintColor)

                TextField("添加规则，例如：优先给可执行清单", text: $newRuleDraft)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)
                    .focused($focusedField, equals: .newRule)
                    #if os(iOS)
                    .submitLabel(.done)
                    #endif
                    .onSubmit {
                        appendRule()
                    }

                if !trimmedRule.isEmpty {
                    Button("添加") {
                        appendRule()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tintColor)
                    .buttonStyle(.plain)
                    .disabled(channelRules.count >= 20)
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Actions

    private func appendRule() {
        let candidate = newRuleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, channelRules.count < 20 else { return }
        Haptics.soft()
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            channelRules = ChannelProfile.sanitizeRules(channelRules + [candidate])
            newRuleDraft = ""
        }
    }

    private func removeRule(at index: Int) {
        guard channelRules.indices.contains(index) else { return }
        Haptics.soft()
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            channelRules.remove(at: index)
        }
    }

    private func commitSave() {
        guard hasChanges else { return }
        let finalNote = normalizedCurrentNote
        let finalRules = effectiveRules
        Haptics.success()
        focusedField = nil
        onSave(finalNote, defaultTone, finalRules)
        dismiss()
    }
}

// MARK: - Channel Customize Sheet (~55% Half-Height Sheet)

/// Duet 风格「自定义 #<频道名>」半屏 Sheet：50pt 线框大图标 + 名称框 + 3×8 图标网格 + 单行 9 色盘。
struct ChannelCustomizeSheetView: View {
    let initialName: String
    let initialIcon: String
    let initialTint: ChannelTint
    let isPrimary: Bool
    let onSave: (_ name: String, _ icon: String, _ tint: ChannelTint) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let resolvedInitialName: String
    private let resolvedInitialIcon: String

    @State private var name: String
    @State private var icon: String
    @State private var tint: ChannelTint
    #if os(iOS)
    @State private var sheetDetent: PresentationDetent = .height(460)
    #endif
    @FocusState private var isNameFocused: Bool

    init(
        initialName: String,
        initialIcon: String = "sparkles",
        initialTint: ChannelTint = .vermilion,
        isPrimary: Bool = false,
        onSave: @escaping (_ name: String, _ icon: String, _ tint: ChannelTint) -> Void
    ) {
        let trimmedInitName = initialName.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedName = isPrimary ? ChannelStore.primaryChannelName : String(trimmedInitName.prefix(80))
        let trimmedInitIcon = initialIcon.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedIcon = trimmedInitIcon.isEmpty ? "sparkles" : trimmedInitIcon

        self.initialName = initialName
        self.initialIcon = initialIcon
        self.initialTint = initialTint
        self.isPrimary = isPrimary
        self.onSave = onSave
        self.resolvedInitialName = normalizedName
        self.resolvedInitialIcon = normalizedIcon

        _name = State(initialValue: normalizedName)
        _icon = State(initialValue: normalizedIcon)
        _tint = State(initialValue: initialTint)
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }
    private var tintColor: Color { tint.foreground(for: scheme) }

    private var headerChannelName: String {
        if isPrimary {
            return ChannelStore.primaryChannelName
        }
        return resolvedInitialName.isEmpty ? "频道" : resolvedInitialName
    }

    private var effectiveName: String {
        if isPrimary {
            return ChannelStore.primaryChannelName
        }
        return String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
    }

    private var hasChanges: Bool {
        effectiveName != resolvedInitialName
            || icon != resolvedInitialIcon
            || tint != initialTint
    }

    private var canSave: Bool {
        !effectiveName.isEmpty && hasChanges
    }

    /// Always 24 icons (3×8): uses `ChannelIconCatalog.duet24`, preserving an existing legacy icon in the last slot so selection is never lost.
    private var displayedIcons: [String] {
        if ChannelIconCatalog.duet24.contains(resolvedInitialIcon) {
            return ChannelIconCatalog.duet24
        }
        return Array(ChannelIconCatalog.duet24.prefix(23)) + [resolvedInitialIcon]
    }

    /// Single-row 9-color Duet palette, preserving `.stone` if the profile currently uses it.
    private var displayedTints: [ChannelTint] {
        if ChannelTint.duetPalette9.contains(initialTint) {
            return ChannelTint.duetPalette9
        }
        return ChannelTint.duetPalette9 + [initialTint]
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    heroIconPreview
                    nameFieldRow
                    iconGridSection
                    colorPaletteRow
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle("自定义 #\(headerChannelName)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        Haptics.tap()
                        dismiss()
                    }
                    .foregroundStyle(palette.ink)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        commitSave()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(canSave ? Color.vermilion : palette.tertiaryInk)
                    .disabled(!canSave)
                }
            }
        }
        .tint(Color.vermilion)
        .presentationDragIndicator(.visible)
        #if os(iOS)
        .presentationDetents([.height(460), .medium], selection: $sheetDetent)
        .presentationBackgroundInteraction(.disabled)
        #endif
        .modifier(ChannelActionSheetPresentationModifier(kind: .customize))
    }

    // MARK: - 1. Hero Outline Icon Preview (~50pt)

    private var heroIconPreview: some View {
        Image(systemName: icon)
            .font(.system(size: 50, weight: .light))
            .foregroundStyle(tintColor)
            .contentTransition(.symbolEffect(.replace))
            .frame(height: 58)
            .frame(maxWidth: .infinity)
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: tint
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: icon
            )
            .accessibilityLabel("频道图标预览，\(ChannelIconCatalog.accessibilityLabel(for: icon))，\(tint.label)配色")
    }

    // MARK: - 2. Single-Line Channel Name Input

    private var nameFieldRow: some View {
        HStack(spacing: 8) {
            if isPrimary {
                Text(ChannelStore.primaryChannelName)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
                Spacer(minLength: 8)
                Text("主频道固定名称")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
            } else {
                TextField("频道名称", text: $name)
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)
                    .focused($isNameFocused)
                    #if os(iOS)
                    .submitLabel(.done)
                    #endif
                    .onSubmit {
                        if canSave {
                            commitSave()
                        }
                    }

                if !name.isEmpty {
                    Button {
                        Haptics.soft()
                        name = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空频道名称")
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(
            isPrimary ? palette.surfaceSoft : palette.surface,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isNameFocused ? tint.stroke(for: scheme, emphasized: true) : palette.hairline,
                    lineWidth: isNameFocused ? 1.1 : 1.0
                )
        )
        .accessibilityElement(children: isPrimary ? .combine : .contain)
    }

    // MARK: - 3. 3×8 Light-Outline Icon Grid (24 Icons)

    private var iconGridSection: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)

        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(displayedIcons, id: \.self) { symbol in
                let isSelected = symbol == icon
                Button {
                    Haptics.soft()
                    isNameFocused = false
                    UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
                        icon = symbol
                    }
                } label: {
                    Image(systemName: symbol)
                        .font(.system(size: 18, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? palette.ink : palette.secondaryInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(isSelected ? palette.ink : Color.clear, lineWidth: 1.5)
                        )
                        .scaleEffect(isSelected && !reduceMotion ? 1.03 : 1.0)
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ChannelIconCatalog.accessibilityLabel(for: symbol))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    // MARK: - 4. Single-Row 9-Color Swatch Palette

    private var colorPaletteRow: some View {
        HStack(spacing: 0) {
            ForEach(displayedTints) { option in
                let isSelected = option == tint
                let swatchColor = option.foreground(for: scheme)
                Button {
                    Haptics.soft()
                    isNameFocused = false
                    UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
                        tint = option
                    }
                } label: {
                    ZStack {
                        Circle()
                            .stroke(isSelected ? palette.ink : Color.clear, lineWidth: 1.5)
                            .frame(width: 31, height: 31)

                        Circle()
                            .fill(swatchColor)
                            .frame(width: 24, height: 24)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .scaleEffect(isSelected && !reduceMotion ? 1.04 : 1.0)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(option.label)配色")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Save

    private func commitSave() {
        guard canSave else { return }
        Haptics.success()
        isNameFocused = false
        onSave(effectiveName, icon, tint)
        dismiss()
    }
}

// MARK: - Cross-Platform Sheet Presentation Helper

private struct ChannelActionSheetPresentationModifier: ViewModifier {
    enum Kind {
        case instructions
        case customize
    }

    let kind: Kind

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
        } else {
            content.presentationCornerRadius(kind == .instructions ? 24 : 26)
        }
        #else
        switch kind {
        case .instructions:
            content.frame(minWidth: 440, idealWidth: 480, minHeight: 480, idealHeight: 540)
        case .customize:
            content.frame(minWidth: 380, idealWidth: 420, minHeight: 440, idealHeight: 470)
        }
        #endif
    }
}
