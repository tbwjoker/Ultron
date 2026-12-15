import SwiftUI

struct ChannelEditorResult: Equatable, Sendable {
    let name: String
    let icon: String
    let tint: ChannelTint
    let note: String
    let isPrimary: Bool
    let defaultTone: CommunicationTone?
    let channelRules: [String]
}

struct ChannelEditorView: View {
    let isEditing: Bool
    let titleOverride: String?
    let initialFocusInstructions: Bool
    let onSaveResult: (ChannelEditorResult) -> Void
    let onRemove: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var name: String
    @State private var icon: String
    @State private var tint: ChannelTint
    @State private var note: String
    @State private var isPrimary: Bool
    @State private var defaultTone: CommunicationTone?
    @State private var channelRules: [String]
    @State private var newRuleDraft: String = ""
    @State private var selectedTemplateID: String? = nil
    @State private var pickerExpanded: Bool
    @State private var hasAppliedInitialFocus = false
    @State private var isSaving = false
    #if os(iOS)
    @State private var sheetDetent: PresentationDetent
    #endif
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case name
        case note
        case newRule
    }

    init(
        isEditing: Bool = false,
        title: String? = nil,
        initialName: String = "",
        initialIcon: String = "sparkles",
        initialTint: ChannelTint = .vermilion,
        initialNote: String = "",
        initialIsPrimary: Bool = false,
        initialDefaultTone: CommunicationTone? = nil,
        initialChannelRules: [String] = [],
        initialPickerExpanded: Bool = false,
        initialFocusInstructions: Bool = false,
        onSaveResult: @escaping (ChannelEditorResult) -> Void,
        onRemove: (() -> Void)? = nil
    ) {
        self.isEditing = isEditing
        self.titleOverride = title
        self.initialFocusInstructions = initialFocusInstructions
        self.onSaveResult = onSaveResult
        self.onRemove = onRemove
        _name = State(initialValue: initialName)
        _icon = State(initialValue: initialIcon.isEmpty ? "sparkles" : initialIcon)
        _tint = State(initialValue: initialTint)
        _note = State(initialValue: initialNote)
        _isPrimary = State(initialValue: initialIsPrimary)
        _defaultTone = State(initialValue: initialDefaultTone)
        _channelRules = State(initialValue: ChannelProfile.sanitizeRules(initialChannelRules))
        let shouldExpandPicker = initialFocusInstructions ? false : initialPickerExpanded
        _pickerExpanded = State(initialValue: shouldExpandPicker)
        #if os(iOS)
        _sheetDetent = State(initialValue: shouldExpandPicker ? .large : .fraction(0.76))
        #endif
    }

    init(
        isEditing: Bool = false,
        title: String? = nil,
        initialName: String = "",
        initialIcon: String = "sparkles",
        initialTint: ChannelTint = .vermilion,
        initialNote: String = "",
        initialIsPrimary: Bool = false,
        initialDefaultTone: CommunicationTone? = nil,
        initialChannelRules: [String] = [],
        initialPickerExpanded: Bool = false,
        initialFocusInstructions: Bool = false,
        onSave: @escaping (_ name: String, _ icon: String, _ tint: ChannelTint, _ note: String, _ isPrimary: Bool) -> Void,
        onRemove: (() -> Void)? = nil
    ) {
        self.init(
            isEditing: isEditing,
            title: title,
            initialName: initialName,
            initialIcon: initialIcon,
            initialTint: initialTint,
            initialNote: initialNote,
            initialIsPrimary: initialIsPrimary,
            initialDefaultTone: initialDefaultTone,
            initialChannelRules: initialChannelRules,
            initialPickerExpanded: initialPickerExpanded,
            initialFocusInstructions: initialFocusInstructions,
            onSaveResult: { result in
                onSave(result.name, result.icon, result.tint, result.note, result.isPrimary)
            },
            onRemove: onRemove
        )
    }

    init(
        profile: ChannelProfile,
        initialPickerExpanded: Bool = false,
        initialFocusInstructions: Bool = false,
        onSaveResult: @escaping (ChannelEditorResult) -> Void,
        onRemove: (() -> Void)? = nil
    ) {
        self.init(
            isEditing: true,
            title: nil,
            initialName: profile.name,
            initialIcon: profile.icon,
            initialTint: profile.tint,
            initialNote: profile.note,
            initialIsPrimary: profile.isPrimary,
            initialDefaultTone: profile.defaultTone,
            initialChannelRules: profile.channelRules,
            initialPickerExpanded: initialPickerExpanded,
            initialFocusInstructions: initialFocusInstructions,
            onSaveResult: onSaveResult,
            onRemove: onRemove
        )
    }

    init(
        profile: ChannelProfile,
        initialPickerExpanded: Bool = false,
        initialFocusInstructions: Bool = false,
        onSave: @escaping (_ name: String, _ icon: String, _ tint: ChannelTint, _ note: String, _ isPrimary: Bool) -> Void,
        onRemove: (() -> Void)? = nil
    ) {
        self.init(
            profile: profile,
            initialPickerExpanded: initialPickerExpanded,
            initialFocusInstructions: initialFocusInstructions,
            onSaveResult: { result in
                onSave(result.name, result.icon, result.tint, result.note, result.isPrimary)
            },
            onRemove: onRemove
        )
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedNote: String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty
    }

    private var navigationTitleText: String {
        if let titleOverride {
            return titleOverride
        }
        if initialFocusInstructions && isEditing {
            return "频道说明与指令"
        }
        return isEditing ? "编辑频道" : "新建频道"
    }

    private var confirmTitle: String {
        isEditing ? "保存" : "创建"
    }

    private var tintColor: Color {
        tint.foreground(for: scheme)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 16) {
                        if !isEditing {
                            quickTemplatesSection
                        }
                        heroPreviewSection
                        if pickerExpanded {
                            customizationPanel
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .opacity.combined(with: .scale(scale: 0.97, anchor: .top))
                                )
                        }
                        formCardsSection
                        if isEditing, let onRemove {
                            removeChannelSection(action: onRemove)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
                    .padding(.bottom, 32)
                }
                .scrollDismissesKeyboard(.interactively)
                .ultronScrollEdgeSoft(.vertical)
                .background(palette.paper.ignoresSafeArea())
                .task {
                    guard initialFocusInstructions, !hasAppliedInitialFocus else { return }
                    hasAppliedInitialFocus = true
                    try? await Task.sleep(for: .milliseconds(240))
                    guard !Task.isCancelled else { return }
                    focusedField = .note
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        proxy.scrollTo(Field.note, anchor: .center)
                    }
                }
            }
            .navigationTitle(navigationTitleText)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        Haptics.tap()
                        dismiss()
                    }
                    .foregroundStyle(palette.secondaryInk)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        commitSave()
                    } label: {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(confirmTitle)
                        }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(canSave ? Color.vermilion : palette.tertiaryInk)
                    .disabled(!canSave || isSaving)
                }
            }
        }
        .tint(Color.vermilion)
        .presentationDragIndicator(.visible)
        #if os(iOS)
        .presentationDetents([.fraction(0.76), .large], selection: $sheetDetent)
        .presentationBackgroundInteraction(.disabled)
        #endif
        .modifier(ChannelEditorSheetModifier())
    }

    // MARK: - Quick-Start Monochrome Templates (New Channel Only)

    private var quickTemplatesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("快速模板")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.tertiaryInk)
                .padding(.horizontal, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ChannelStore.templates) { template in
                        let isSelected = selectedTemplateID == template.id
                        Button {
                            applyTemplate(template)
                        } label: {
                            HStack(spacing: 5.5) {
                                Image(systemName: template.icon)
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(isSelected ? palette.ink : palette.secondaryInk)
                                Text(template.name)
                                    .font(.footnote.weight(isSelected ? .medium : .regular))
                                    .foregroundStyle(isSelected ? palette.ink : palette.secondaryInk)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                isSelected ? palette.surfaceSoft : palette.surface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isSelected ? palette.ink.opacity(0.24) : palette.hairline,
                                        lineWidth: isSelected ? 0.9 : 0.65
                                    )
                            )
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityLabel("使用\(template.name)模板")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    // MARK: - Hero Circular Morandi Medallion Preview

    private var heroPreviewSection: some View {
        VStack(spacing: 11) {
            Button {
                togglePicker()
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    ChannelIconBadge(
                        icon: icon,
                        tint: tint,
                        size: 72,
                        emphasized: true,
                        isCircular: true,
                        symbolWeight: .regular,
                        useBubbleWash: true
                    )
                    .overlay(
                        Circle()
                            .stroke(tint.stroke(for: scheme, emphasized: false), lineWidth: 0.75)
                            .padding(-3)
                    )
                    .shadow(
                        color: tintColor.opacity(palette.isDark ? 0.18 : 0.10),
                        radius: 14,
                        x: 0,
                        y: 6
                    )

                    // Subtle Duet-style edit nib badge
                    ZStack {
                        Circle()
                            .fill(palette.surface)
                        Circle()
                            .stroke(palette.hairline, lineWidth: 0.7)
                        Image(systemName: pickerExpanded ? "checkmark" : "pencil")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(pickerExpanded ? tintColor : palette.secondaryInk)
                    }
                    .frame(width: 22, height: 22)
                    .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
                    .offset(x: 2, y: 2)
                }
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityLabel("频道图标预览，\(ChannelIconCatalog.accessibilityLabel(for: icon))，\(tint.label)配色")
            .accessibilityHint("轻点展开或收起图标与配色面板")

            Button {
                togglePicker()
            } label: {
                HStack(spacing: 6.5) {
                    Circle()
                        .fill(tintColor)
                        .frame(width: 8, height: 8)
                    Text(pickerExpanded ? "收起外观" : "自定义图标与配色")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.ink.opacity(0.84))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(pickerExpanded ? 180 : 0))
                }
                .padding(.horizontal, 12.5)
                .padding(.vertical, 6.5)
                .background(palette.surface, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(palette.hairline, lineWidth: 0.65)
                )
                .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: tint
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: pickerExpanded
        )
    }

    // MARK: - Expandable 10-Morandi-Swatch & 30-Outline-Icon Panel

    private var customizationPanel: some View {
        let swatchColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)
        let iconColumns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)

        return VStack(alignment: .leading, spacing: 14) {
            // 10-dot Morandi soft palette (5 x 2 balanced grid with whisper-light double-ring selection)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("频道配色")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer()
                    Text(tint.label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(tintColor)
                }

                LazyVGrid(columns: swatchColumns, spacing: 10) {
                    ForEach(ChannelTint.duetPalette10 + (tint == .stone ? [.stone] : [])) { option in
                        let isSelected = option == tint
                        let swatchColor = option.foreground(for: scheme)
                        Button {
                            Haptics.soft()
                            UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
                                tint = option
                            }
                        } label: {
                            ZStack {
                                // Whisper-light outer double ring when selected
                                Circle()
                                    .stroke(
                                        isSelected
                                            ? swatchColor.opacity(palette.isDark ? 0.70 : 0.56)
                                            : Color.clear,
                                        lineWidth: 1.5
                                    )
                                    .frame(width: 33, height: 33)

                                Circle()
                                    .fill(palette.surface)
                                    .frame(width: 28, height: 28)
                                    .opacity(isSelected ? 1 : 0)

                                Circle()
                                    .fill(option.swatch)
                                    .frame(width: 23, height: 23)
                                    .overlay(
                                        Circle()
                                            .stroke(
                                                Color.white.opacity(palette.isDark ? 0.14 : 0.34),
                                                lineWidth: 0.6
                                            )
                                    )
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .scaleEffect(isSelected && !reduceMotion ? 1.05 : 1.0)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(option.label)配色")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.65)

            // 6-column x 5-row compact 30 light-outline icon grid
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("轻线框图标")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer()
                    Text(ChannelIconCatalog.accessibilityLabel(for: icon))
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                }

                LazyVGrid(columns: iconColumns, spacing: 6) {
                    ForEach((ChannelIconCatalog.all + ["target"]), id: \.self) { symbol in
                        let isSelected = symbol == icon
                        Button {
                            Haptics.soft()
                            UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
                                icon = symbol
                            }
                        } label: {
                            Image(systemName: symbol)
                                .font(.system(size: 16, weight: isSelected ? .medium : .regular))
                                .foregroundStyle(
                                    isSelected ? tintColor : palette.secondaryInk.opacity(0.90)
                                )
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(
                                    RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                                        .fill(
                                            isSelected
                                                ? tint.userBubbleBackground(for: scheme)
                                                : Color.clear
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10.5, style: .continuous)
                                        .stroke(
                                            isSelected
                                                ? tint.userBubbleBorder(for: scheme)
                                                : Color.clear,
                                            lineWidth: 0.9
                                        )
                                )
                                .scaleEffect(isSelected && !reduceMotion ? 1.05 : 1.0)
                                .contentShape(RoundedRectangle(cornerRadius: 10.5, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(ChannelIconCatalog.accessibilityLabel(for: symbol))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
        .shadow(color: palette.shadow, radius: 10, x: 0, y: 4)
    }

    // MARK: - Minimal Natural-Language Form Cards

    private var formCardsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Name card
            VStack(alignment: .leading, spacing: 7) {
                Text("名称")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)

                HStack(spacing: 8) {
                    TextField("例如：搬家规划、东京出差、季度阅读", text: $name)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .foregroundStyle(palette.ink)
                        .focused($focusedField, equals: .name)
                        #if os(iOS)
                        .submitLabel(.next)
                        #endif
                        .onSubmit {
                            focusedField = .note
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
            .id(Field.name)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(
                        focusedField == .name ? tint.stroke(for: scheme, emphasized: true) : palette.hairline,
                        lineWidth: focusedField == .name ? 1.1 : 0.65
                    )
            )

            // Purpose & instructions card
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("频道用途与指令")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                        Spacer()
                        Text("可选")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                    }

                    TextField(
                        "例如：规划下个月搬家、对比方案、保持温和精炼的回复风格",
                        text: $note,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)
                    .lineLimit(initialFocusInstructions ? 4...8 : 3...7)
                    .focused($focusedField, equals: .note)
                }
                .id(Field.note)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(
                            focusedField == .note ? tint.stroke(for: scheme, emphasized: true) : palette.hairline,
                            lineWidth: focusedField == .note ? 1.1 : 0.65
                        )
                )

                Text(
                    isEditing
                        ? "保存在本机，随时可修改；不会自动重发或产生额外调用。"
                        : "新建时将作为频道背景发给 Hermes，帮助在这个频道里保持上下文与语气一致。"
                )
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2)
                .padding(.horizontal, 6)
            }

            // Channel default communication tone card
            channelToneCard

            // Channel-scoped rules card
            channelRulesCard

            // Primary channel toggle card
            Toggle(isOn: $isPrimary) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("设为主频道")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.ink)
                    Text("固定置顶在侧边栏首位，作为你的日常主对话流")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(2)
                }
                .padding(.trailing, 8)
            }
            .tint(tintColor)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.65)
            )
            .onChange(of: isPrimary) { _, _ in
                Haptics.soft()
            }
        }
        .animation(
            UltronMotion.resolve(UltronMotion.composer, reduceMotion: reduceMotion),
            value: focusedField
        )
    }

    // MARK: - Channel Tone & Scoped Rules Cards

    private var channelToneCard: some View {
        let toneOptions: [(tone: CommunicationTone?, label: String)] = [
            (nil, "跟随全局"),
            (.concise, CommunicationTone.concise.title),
            (.warm, CommunicationTone.warm.title),
            (.companion, CommunicationTone.companion.title)
        ]

        return VStack(alignment: .leading, spacing: 10) {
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
                            .padding(.vertical, 8)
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
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
    }

    private var channelRulesCard: some View {
        let trimmedRule = newRuleDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 10) {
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
            .id(Field.newRule)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(
                        focusedField == .newRule ? tint.stroke(for: scheme, emphasized: true) : palette.hairline,
                        lineWidth: focusedField == .newRule ? 1.1 : 0.65
                    )
            )

            Text("仅在此频道生效，发送时自动随上下文折叠附带，不影响其他频道。")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2)
                .padding(.horizontal, 6)
        }
    }

    // MARK: - Edit Mode Remove Action

    private func removeChannelSection(action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Button {
                Haptics.warning()
                action()
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder.badge.minus")
                        .font(.subheadline.weight(.regular))
                    Text("移出频道（保留原对话）")
                        .font(.subheadline.weight(.medium))
                }
                .foregroundStyle(Color.vermilion.opacity(0.90))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13.5)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.65)
                )
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))

            Text("仅取消频道归类与自定义外观，原始对话会继续保留在「最近对话」中。")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
        }
        .padding(.top, 4)
    }

    // MARK: - Actions

    private func applyTemplate(_ template: ChannelTemplate) {
        Haptics.soft()
        focusedField = nil
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            selectedTemplateID = template.id
            name = template.name
            icon = template.icon
            tint = template.tint
            note = template.purpose
            defaultTone = template.defaultTone
        }
    }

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

    private func togglePicker() {
        Haptics.soft()
        focusedField = nil
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            pickerExpanded.toggle()
            #if os(iOS)
            if pickerExpanded {
                sheetDetent = .large
            }
            #endif
        }
    }

    private func commitSave() {
        guard canSave, !isSaving else { return }
        isSaving = true
        let pendingRule = newRuleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalRules = pendingRule.isEmpty
            ? ChannelProfile.sanitizeRules(channelRules)
            : ChannelProfile.sanitizeRules(channelRules + [pendingRule])
        Haptics.success()
        focusedField = nil
        onSaveResult(
            ChannelEditorResult(
                name: trimmedName,
                icon: icon,
                tint: tint,
                note: trimmedNote,
                isPrimary: isPrimary,
                defaultTone: defaultTone,
                channelRules: finalRules
            )
        )
        dismiss()
    }
}

private struct ChannelEditorSheetModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
        } else {
            content.presentationCornerRadius(28)
        }
        #else
        content.frame(minWidth: 420, idealWidth: 460, minHeight: 540)
        #endif
    }
}
