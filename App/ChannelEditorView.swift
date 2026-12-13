import SwiftUI

struct ChannelEditorView: View {
    let isEditing: Bool
    let titleOverride: String?
    let initialFocusInstructions: Bool
    let onSave: (_ name: String, _ icon: String, _ tint: ChannelTint, _ note: String, _ isPrimary: Bool) -> Void
    let onRemove: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var name: String
    @State private var icon: String
    @State private var tint: ChannelTint
    @State private var note: String
    @State private var isPrimary: Bool
    @State private var pickerExpanded: Bool
    @State private var hasAppliedInitialFocus = false
    #if os(iOS)
    @State private var sheetDetent: PresentationDetent
    #endif
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case name
        case note
    }

    init(
        isEditing: Bool = false,
        title: String? = nil,
        initialName: String = "",
        initialIcon: String = "sparkles",
        initialTint: ChannelTint = .vermilion,
        initialNote: String = "",
        initialIsPrimary: Bool = false,
        initialPickerExpanded: Bool = false,
        initialFocusInstructions: Bool = false,
        onSave: @escaping (_ name: String, _ icon: String, _ tint: ChannelTint, _ note: String, _ isPrimary: Bool) -> Void,
        onRemove: (() -> Void)? = nil
    ) {
        self.isEditing = isEditing
        self.titleOverride = title
        self.initialFocusInstructions = initialFocusInstructions
        self.onSave = onSave
        self.onRemove = onRemove
        _name = State(initialValue: initialName)
        _icon = State(initialValue: initialIcon.isEmpty ? "sparkles" : initialIcon)
        _tint = State(initialValue: initialTint)
        _note = State(initialValue: initialNote)
        _isPrimary = State(initialValue: initialIsPrimary)
        let shouldExpandPicker = initialFocusInstructions ? false : initialPickerExpanded
        _pickerExpanded = State(initialValue: shouldExpandPicker)
        #if os(iOS)
        _sheetDetent = State(initialValue: shouldExpandPicker ? .large : .fraction(0.76))
        #endif
    }

    init(
        profile: ChannelProfile,
        initialPickerExpanded: Bool = false,
        initialFocusInstructions: Bool = false,
        onSave: @escaping (_ name: String, _ icon: String, _ tint: ChannelTint, _ note: String, _ isPrimary: Bool) -> Void,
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
            initialPickerExpanded: initialPickerExpanded,
            initialFocusInstructions: initialFocusInstructions,
            onSave: onSave,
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
                    Button(confirmTitle) {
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
        .presentationDetents([.fraction(0.76), .large], selection: $sheetDetent)
        .presentationBackgroundInteraction(.disabled)
        #endif
        .modifier(ChannelEditorSheetModifier())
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
                    ForEach(ChannelTint.allCases) { option in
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
                                    .fill(swatchColor)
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
                    ForEach(ChannelIconCatalog.all, id: \.self) { symbol in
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
        guard canSave else { return }
        Haptics.success()
        focusedField = nil
        onSave(trimmedName, icon, tint, trimmedNote, isPrimary)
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
