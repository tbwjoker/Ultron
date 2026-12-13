import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Hub Scroll Tracking (iOS 18+ / macOS 15+ Dock Morph Support)

struct HubScrollMetrics: Equatable, Sendable {
    let offsetY: CGFloat
    let contentHeight: CGFloat
    let viewportHeight: CGFloat

    var isNearTop: Bool {
        offsetY <= 12
    }

    var isNearBottom: Bool {
        let maxOffset = max(0, contentHeight - viewportHeight)
        return maxOffset <= 24 || offsetY >= maxOffset - 24
    }
}

private struct HubScrollTrackerModifier: ViewModifier {
    let onMetricsChange: ((HubScrollMetrics) -> Void)?

    func body(content: Content) -> some View {
        if let onMetricsChange {
            if #available(iOS 18.0, macOS 15.0, *) {
                content.onScrollGeometryChange(for: HubScrollMetrics.self) { geo in
                    let rawOffset = geo.contentOffset.y + geo.contentInsets.top
                    return HubScrollMetrics(
                        offsetY: rawOffset.rounded(),
                        contentHeight: geo.contentSize.height.rounded(),
                        viewportHeight: geo.containerSize.height.rounded()
                    )
                } action: { _, next in
                    onMetricsChange(next)
                }
            } else {
                content
            }
        } else {
            content
        }
    }
}

// MARK: - Shared Category Accent Helper

private func memoryCategoryAccent(for category: MemoryCategory, palette: UltronPalette) -> Color {
    switch category {
    case .style:
        return .vermilion
    case .schedule:
        return .amberWarm
    case .work:
        return palette.isDark
            ? Color(red: 0.48, green: 0.67, blue: 0.83)
            : Color(red: 0.25, green: 0.43, blue: 0.57)
    case .life:
        return .jade
    case .rule:
        return palette.isDark
            ? Color(red: 0.78, green: 0.75, blue: 0.70)
            : Color(red: 0.28, green: 0.26, blue: 0.24)
    }
}

// MARK: - Personal Memory Ledger View (Settings Navigation Destination)

struct PersonalMemoryView: View {
    @ObservedObject var memory: MemoryStore

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedCategory: MemoryCategory? = nil
    @State private var editorMode: MemoryEditorMode? = nil
    @State private var showSnippetPreview = false

    init(memory: MemoryStore) {
        self.memory = memory
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var filteredEntries: [MemoryEntry] {
        memory.entries(in: selectedCategory)
    }

    private var enabledCount: Int {
        memory.enabledEntries.count
    }

    var body: some View {
        List {
            // Honest transparency & control header card
            Section {
                honestOverviewCard
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    .listRowBackground(palette.surface)
            }

            // Category filter pills
            Section {
                categoryFilterBar
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            // Entries list or calm empty state
            Section {
                if filteredEntries.isEmpty {
                    emptyStateCard
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(filteredEntries) { entry in
                        memoryRow(entry)
                            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 14))
                            .listRowBackground(palette.surface)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    Haptics.warning()
                                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                        memory.remove(id: entry.id)
                                    }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    editorMode = .edit(entry)
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }

                                Button {
                                    Haptics.soft()
                                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                        memory.toggle(id: entry.id)
                                    }
                                } label: {
                                    Label(
                                        entry.enabled ? "暂时停用" : "重新启用",
                                        systemImage: entry.enabled ? "pause.circle" : "checkmark.circle"
                                    )
                                }

                                Divider()

                                Button(role: .destructive) {
                                    Haptics.warning()
                                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                        memory.remove(id: entry.id)
                                    }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Text(selectedCategory?.rawValue ?? "全部偏好")
                    if !filteredEntries.isEmpty {
                        Text("· \(filteredEntries.count) 条")
                            .foregroundStyle(palette.tertiaryInk)
                            .contentTransition(.numericText(value: Double(filteredEntries.count)))
                    }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .textCase(nil)
            } footer: {
                if !filteredEntries.isEmpty {
                    Text("轻点条目可修改内容或分类，左滑可删除，右侧开关即时生效。")
                        .font(.footnote)
                        .foregroundStyle(palette.tertiaryInk)
                }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .scrollContentBackground(.hidden)
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle("关于我 · 个人偏好")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Haptics.tap()
                    editorMode = .create(defaultCategory: selectedCategory ?? .style)
                } label: {
                    Image(systemName: "plus")
                        .fontWeight(.semibold)
                }
                .tint(Color.vermilion)
                .accessibilityLabel("新增个人偏好")
            }
        }
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: selectedCategory
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: memory.entries
        )
        .sheet(item: $editorMode) { mode in
            MemoryEntryEditorSheet(mode: mode) { category, text, enabled in
                switch mode {
                case .create:
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        memory.add(category: category, text: text)
                    }
                case .edit(var existing):
                    existing.category = category
                    existing.text = text
                    existing.enabled = enabled
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        memory.update(existing)
                    }
                }
            } onDelete: { id in
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memory.remove(id: id)
                }
            }
        }
    }

    // MARK: - Subviews

    private var honestOverviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.vermilion)
                    .frame(width: 34, height: 34)
                    .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("本机透明账本")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ink)
                        Spacer()
                        Text("已启用 \(enabledCount) 条")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(enabledCount > 0 ? Color.jade : palette.tertiaryInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                enabledCount > 0 ? palette.jadeWash : palette.surfaceSoft,
                                in: Capsule()
                            )
                            .contentTransition(.numericText(value: Double(enabledCount)))
                    }

                    Text("所有条目仅保存在本机并完全由你掌控，不会后台偷传；开启后可在发新消息或生成今日晨报时一键附带给 Hermes。")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let snippet = memory.activeContextSnippet() {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            showSnippetPreview.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "eye")
                                .font(.caption.weight(.medium))
                            Text(showSnippetPreview ? "收起附带文本预览" : "预览附带给 Hermes 的明文")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .rotationEffect(.degrees(showSnippetPreview ? 180 : 0))
                        }
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showSnippetPreview {
                        Text(snippet)
                            .font(.caption)
                            .foregroundStyle(palette.ink.opacity(0.88))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(11)
                            .background(
                                palette.codeSurface,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(palette.hairline, lineWidth: 0.65)
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: showSnippetPreview
        )
    }

    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(
                    title: "全部",
                    icon: "square.grid.2x2",
                    count: memory.entries.count,
                    isSelected: selectedCategory == nil
                ) {
                    selectCategory(nil)
                }

                ForEach(MemoryCategory.allCases) { category in
                    let count = memory.entries(in: category).count
                    filterPill(
                        title: category.rawValue,
                        icon: category.icon,
                        count: count,
                        isSelected: selectedCategory == category
                    ) {
                        selectCategory(category)
                    }
                }
            }
            .padding(.horizontal, 1)
            .padding(.vertical, 4)
        }
    }

    private func filterPill(
        title: String,
        icon: String,
        count: Int,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .opacity(isSelected ? 0.85 : 0.65)
                }
            }
            .foregroundStyle(isSelected ? Color.white : palette.secondaryInk)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                isSelected ? Color.vermilion : palette.surface,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.clear : palette.hairline, lineWidth: 0.7)
            )
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    private func memoryRow(_ entry: MemoryEntry) -> some View {
        let accent = memoryCategoryAccent(for: entry.category, palette: palette)
        let toggleBinding = Binding<Bool>(
            get: { entry.enabled },
            set: { _ in
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memory.toggle(id: entry.id)
                }
            }
        )

        return HStack(alignment: .center, spacing: 12) {
            Button {
                Haptics.tap()
                editorMode = .edit(entry)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: entry.category.icon)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(entry.category.rawValue)
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(entry.enabled ? accent : palette.tertiaryInk)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3)
                    .background(
                        (entry.enabled ? accent.opacity(palette.isDark ? 0.20 : 0.11) : palette.surfaceSoft),
                        in: Capsule()
                    )

                    Text(entry.trimmedText)
                        .font(.subheadline)
                        .foregroundStyle(entry.enabled ? palette.ink : palette.tertiaryInk)
                        .lineSpacing(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle("", isOn: toggleBinding)
                .labelsHidden()
                .tint(Color.vermilion)
                .accessibilityLabel("启用偏好：\(entry.trimmedText)")
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 12) {
            Image(systemName: selectedCategory?.icon ?? "sparkles")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color.vermilion.opacity(0.85))
                .frame(width: 48, height: 48)
                .background(palette.vermilionWash, in: Circle())

            VStack(spacing: 4) {
                Text(selectedCategory == nil ? "还没有个人偏好条目" : "「\(selectedCategory?.rawValue ?? "")」下暂无条目")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                Text("记下你的沟通习惯、作息规律或工作背景，需要时一键附带给 Hermes。")
                    .font(.footnote)
                    .foregroundStyle(palette.secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }

            Button {
                Haptics.tap()
                editorMode = .create(defaultCategory: selectedCategory ?? .style)
            } label: {
                Label("添加一条偏好", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.vermilion, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 26)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
    }

    private func selectCategory(_ category: MemoryCategory?) {
        Haptics.soft()
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            selectedCategory = category
        }
    }
}

// MARK: - Memory Entry Editor Sheet

private enum MemoryEditorMode: Identifiable {
    case create(defaultCategory: MemoryCategory)
    case edit(MemoryEntry)

    var id: String {
        switch self {
        case .create(let category): return "create-\(category.rawValue)"
        case .edit(let entry): return entry.id.uuidString
        }
    }
}

private struct MemoryEntryEditorSheet: View {
    let mode: MemoryEditorMode
    let onSave: (_ category: MemoryCategory, _ text: String, _ enabled: Bool) -> Void
    let onDelete: (_ id: UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var category: MemoryCategory
    @State private var text: String
    @State private var enabled: Bool
    @FocusState private var textFocused: Bool

    init(
        mode: MemoryEditorMode,
        onSave: @escaping (_ category: MemoryCategory, _ text: String, _ enabled: Bool) -> Void,
        onDelete: @escaping (_ id: UUID) -> Void
    ) {
        self.mode = mode
        self.onSave = onSave
        self.onDelete = onDelete
        switch mode {
        case .create(let defaultCategory):
            _category = State(initialValue: defaultCategory)
            _text = State(initialValue: "")
            _enabled = State(initialValue: true)
        case .edit(let entry):
            _category = State(initialValue: entry.category)
            _text = State(initialValue: entry.text)
            _enabled = State(initialValue: entry.enabled)
        }
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedText.isEmpty
    }

    private var isEditing: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var editingID: UUID? {
        if case .edit(let entry) = mode { return entry.id }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    categoryPickerCard
                    textInputCard
                    if isEditing {
                        enabledToggleCard
                    }
                    if let id = editingID {
                        deleteButton(id: id)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .ultronScrollEdgeSoft(.vertical)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle(isEditing ? "编辑偏好" : "新增偏好")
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
                    Button(isEditing ? "保存" : "添加") {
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
        .modifier(CapabilitiesSheetModifier())
    }

    private var categoryPickerCard: some View {
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return VStack(alignment: .leading, spacing: 10) {
            Text("分类")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.secondaryInk)

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(MemoryCategory.allCases) { option in
                    let isSelected = option == category
                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
                            category = option
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: option.icon)
                                .font(.system(size: 14, weight: isSelected ? .semibold : .medium))
                            Text(option.rawValue)
                                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(isSelected ? Color.vermilion : palette.ink.opacity(0.85))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .background(
                            isSelected ? palette.vermilionWash : palette.surfaceSoft.opacity(0.72),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(
                                    isSelected ? Color.vermilion.opacity(0.45) : Color.clear,
                                    lineWidth: 1.0
                                )
                        )
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                }
            }
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
    }

    private var textInputCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("偏好内容")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer()
                    Text("\(min(trimmedText.count, 300))/300")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(trimmedText.count > 300 ? Color.amberWarm : palette.tertiaryInk)
                }

                TextField(category.placeholder, text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .foregroundStyle(palette.ink)
                    .lineLimit(3...7)
                    .focused($textFocused)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(
                        textFocused ? palette.focusBorder : palette.hairline,
                        lineWidth: textFocused ? 1.1 : 0.65
                    )
            )

            Text("尽量写简洁明确的事实或风格偏好；此条目只存本机，由你主动决定何时附带。")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2)
                .padding(.horizontal, 6)
        }
        .animation(
            UltronMotion.resolve(UltronMotion.composer, reduceMotion: reduceMotion),
            value: textFocused
        )
    }

    private var enabledToggleCard: some View {
        Toggle(isOn: $enabled) {
            VStack(alignment: .leading, spacing: 3) {
                Text("允许随消息附带")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                Text("关闭后仍保留在账本中，不会拼入附带上下文")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk)
            }
            .padding(.trailing, 8)
        }
        .tint(Color.vermilion)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
        .onChange(of: enabled) { _, _ in
            Haptics.soft()
        }
    }

    private func deleteButton(id: UUID) -> some View {
        Button {
            Haptics.warning()
            onDelete(id)
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.subheadline.weight(.medium))
                Text("删除这条偏好")
                    .font(.subheadline.weight(.medium))
            }
            .foregroundStyle(Color.vermilion.opacity(0.92))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.65)
            )
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .padding(.top, 4)
    }

    private func commitSave() {
        guard canSave else { return }
        Haptics.success()
        textFocused = false
        onSave(category, trimmedText, enabled)
        dismiss()
    }
}

// MARK: - Local Data Bridge & Capabilities View

struct LocalDataBridgeView: View {
    @ObservedObject var bridge: LocalContextBridge
    @ObservedObject var memory: MemoryStore
    @ObservedObject var rhythm: LifeRhythmStore
    @ObservedObject var voiceEngine: VoiceCaptureEngine
    var initialShortcutsExpanded: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    @State private var requestingCalendar = false
    @State private var requestingReminders = false
    @State private var requestingHealth = false
    @State private var requestingContacts = false
    @State private var requestingLocation = false
    @State private var requestingNotifications = false
    @State private var showShortcutsGuide: Bool

    init(
        bridge: LocalContextBridge,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        voiceEngine: VoiceCaptureEngine,
        initialShortcutsExpanded: Bool = false
    ) {
        self.bridge = bridge
        self.memory = memory
        self.rhythm = rhythm
        self.voiceEngine = voiceEngine
        self.initialShortcutsExpanded = initialShortcutsExpanded
        _showShortcutsGuide = State(initialValue: initialShortcutsExpanded)
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var slateAccent: Color {
        palette.isDark
            ? Color(red: 0.48, green: 0.67, blue: 0.83)
            : Color(red: 0.25, green: 0.43, blue: 0.57)
    }

    private var slateWash: Color {
        slateAccent.opacity(palette.isDark ? 0.22 : 0.12)
    }

    private var updatedTimeLabel: String? {
        guard let date = bridge.snapshot?.updatedAt else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return "\(formatter.string(from: date)) 整理"
    }

    private var shortcutsGuideBinding: Binding<Bool> {
        Binding(
            get: { showShortcutsGuide },
            set: { expanded in
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    showShortcutsGuide = expanded
                }
            }
        )
    }

    private var bedtimeDateBinding: Binding<Date> {
        Binding(
            get: { Self.dateFromMinutes(rhythm.schedule.bedtimeMinutes) },
            set: { newDate in
                Haptics.soft()
                var next = rhythm.schedule
                next.bedtimeMinutes = Self.minutesFromDate(newDate)
                rhythm.schedule = next
            }
        )
    }

    private var wakeDateBinding: Binding<Date> {
        Binding(
            get: { Self.dateFromMinutes(rhythm.schedule.wakeMinutes) },
            set: { newDate in
                Haptics.soft()
                var next = rhythm.schedule
                next.wakeMinutes = Self.minutesFromDate(newDate)
                rhythm.schedule = next
            }
        )
    }

    private var gentleReminderBinding: Binding<Bool> {
        Binding(
            get: { rhythm.schedule.gentleReminderEnabled },
            set: { enabled in
                Haptics.soft()
                var next = rhythm.schedule
                next.gentleReminderEnabled = enabled
                rhythm.schedule = next
            }
        )
    }

    var body: some View {
        List {
            // Section 1: 6 On-Device Read-Only Modules
            Section {
                calendarBridgeRow
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(palette.surface)

                remindersBridgeRow
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(palette.surface)

                healthBridgeRow
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(palette.surface)

                contactsBridgeRow
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(palette.surface)

                locationBridgeRow
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(palette.surface)

                voiceBridgeRow
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(palette.surface)
            } header: {
                Text("6 维端侧只读能力（本机脱敏）")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .textCase(nil)
            } footer: {
                Text("全部 6 项端侧能力均仅在设备本地只读整理脱敏摘要，绝不后台静默上传；只有当你主动生成晨报、晚间卸载或在输入框显式附带时才会发给 Hermes。")
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
            }

            // Section 2: Sleep Contract & Gentle Late-Night Reminder
            Section {
                HStack(spacing: 12) {
                    Image(systemName: "moon.stars")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.amberWarm)
                        .frame(width: 30, height: 30)
                        .background(palette.amberWash, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))

                    DatePicker(
                        "目标就寝时间",
                        selection: bedtimeDateBinding,
                        displayedComponents: .hourAndMinute
                    )
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                }
                .listRowBackground(palette.surface)

                HStack(spacing: 12) {
                    Image(systemName: "sunrise")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.vermilion)
                        .frame(width: 30, height: 30)
                        .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))

                    DatePicker(
                        "目标起床时间",
                        selection: wakeDateBinding,
                        displayedComponents: .hourAndMinute
                    )
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                }
                .listRowBackground(palette.surface)

                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: gentleReminderBinding) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("超过休息时间温和轻提醒（每晚最多 1 次）")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("配合快捷指令自动化使用，温和提示早些歇息，不刷屏不说教")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.trailing, 6)
                    }
                    .tint(Color.vermilion)

                    if rhythm.schedule.gentleReminderEnabled && bridge.notificationAccess == .notDetermined {
                        Button {
                            guard !requestingNotifications else { return }
                            Haptics.tap()
                            requestingNotifications = true
                            Task {
                                await bridge.requestNotificationAccess()
                                requestingNotifications = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bell.badge")
                                    .font(.caption.weight(.semibold))
                                Text("开启本机通知权限以送达夜间轻提醒")
                                    .font(.caption.weight(.medium))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(Color.vermilion)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(requestingNotifications)
                    }
                }
                .padding(.vertical, 2)
                .listRowBackground(palette.surface)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("本机生活节律信号")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.ink)
                            if let focus = rhythm.activeFocusName, !focus.isEmpty {
                                Text("专注：\(focus)")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Color.jade)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(palette.jadeWash, in: Capsule())
                            }
                        }
                        let effectiveCount = rhythm.effectiveSignals.count
                        let totalCount = rhythm.signals.count
                        Text(totalCount == 0
                             ? "暂无近 7 天节律锚点记录"
                             : (effectiveCount == totalCount
                                ? "当前已记录 \(effectiveCount) 条（仅保留近 7 天）"
                                : "当前有效 \(effectiveCount) 条 · 共 \(totalCount) 条（仅保留近 7 天）"))
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                            .contentTransition(.numericText(value: Double(effectiveCount)))
                    }

                    Spacer(minLength: 8)

                    Button(role: .destructive) {
                        Haptics.warning()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            rhythm.purgeSignals()
                        }
                    } label: {
                        Text("清除")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(rhythm.signals.isEmpty ? palette.tertiaryInk : Color.vermilion)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                rhythm.signals.isEmpty ? palette.surfaceSoft : palette.vermilionWash,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.95))
                    .disabled(rhythm.signals.isEmpty)
                }
                .padding(.vertical, 2)
                .listRowBackground(palette.surface)
            } header: {
                Text("作息契约与夜间轻提醒")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .textCase(nil)
            } footer: {
                Text("当前目标作息 \(rhythm.schedule.bedtimeLabel)–\(rhythm.schedule.wakeLabel)（约 \(String(format: "%.1f", rhythm.schedule.targetSleepHours)) 小时）；即使未佩戴 Apple Watch，也能据此合成昨夜晚睡锚点与今日节奏建议。")
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
            }

            // Section 3: Collapsible 30-Second iOS Shortcuts Automation Guide
            Section {
                DisclosureGroup(isExpanded: shortcutsGuideBinding) {
                    VStack(alignment: .leading, spacing: 12) {
                        shortcutGuideStep(
                            index: "1",
                            title: "深夜刷常开 App · 静默记录晚睡",
                            steps: "系统「快捷指令」→ 自动化 →「+」→ 选择「App」（勾选常刷应用，设为“打开时”与“立即运行”）→ 添加操作「向 Ultron 记录生活状态」（类型选“打开应用”）。",
                            benefit: "后台零弹窗静默落盘晚睡锚点；若已开启上方开关，超就寝时间每晚最多轻提醒 1 次。"
                        )

                        shortcutGuideStep(
                            index: "2",
                            title: "Action Button 一按即语音交代 Ultron",
                            steps: "系统「设置」→「操作按钮」→ 滑动至「快捷指令」→ 选择「语音交代 Ultron」（亦可添加至锁屏或控制中心）。",
                            benefit: "按下即直达悬浮玻璃纯端侧中文听写，随时捕捉灵感或交代待办。"
                        )

                        shortcutGuideStep(
                            index: "3",
                            title: "关起床闹钟 · 自动打开今日晨报",
                            steps: "系统「快捷指令」→ 自动化 →「+」→ 选择「闹钟」（起床闹钟“停止时”+“立即运行”）→ 添加操作「打开 Ultron 今日晨报」。",
                            benefit: "清晨醒来自动展示结合昨夜作息、健康趋势与今日日程的全景「今天」页。"
                        )

                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "moon.circle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.jade)
                                .padding(.top, 1.5)
                            Text("附：在系统「设置 → 专注模式 → 专注过滤条件」中可添加「Ultron 专注状态同步」，让「今天」页实时感知当下专注标签。")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .lineSpacing(2.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.jadeWash.opacity(0.65), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "lock.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.amberWarm)
                                .padding(.top, 1.5)
                            Text("关于 Apple 屏幕使用时间隐私限制：iOS 将「屏幕使用时间」应用时长严格锁在系统沙盒内，第三方应用无法直接后台读取其他 App 的使用记录。上述快捷指令自动化是 Apple 原生合规的本机替代方案，所有节律信号均仅存于你的设备。")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .lineSpacing(2.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.amberWash, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "bolt.circle.fill")
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(Color.vermilion)
                            .frame(width: 34, height: 34)
                            .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text("30 秒配置 iOS 快捷指令自动化")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.ink)
                            Text("深夜刷屏锚点 · 操作按钮语音 · 起床闹钟晨报")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                .listRowBackground(palette.surface)
            } header: {
                Text("系统自动化与快捷指令")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .textCase(nil)
            }

            // Section 4: Personal Long-Term Preferences
            Section {
                NavigationLink {
                    PersonalMemoryView(memory: memory)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "person.text.rectangle")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.vermilion)
                            .frame(width: 34, height: 34)
                            .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text("关于我 · 个人偏好")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.ink)
                            Text("本机可控账本，支持按条启停与对话内一键确认")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                        }

                        Spacer(minLength: 8)

                        let enabledCount = memory.enabledEntries.count
                        Text(enabledCount > 0 ? "已启用 \(enabledCount) 条" : "未添加")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(enabledCount > 0 ? Color.jade : palette.tertiaryInk)
                            .contentTransition(.numericText(value: Double(enabledCount)))
                    }
                    .padding(.vertical, 3)
                }
                .listRowBackground(palette.surface)
            } header: {
                Text("个人长期偏好")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .textCase(nil)
            }

            // Section 5: System Notification & APNs Readiness
            Section {
                notificationBridgeRow
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(palette.surface)
            } header: {
                Text("系统通知与推送准备")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .textCase(nil)
            } footer: {
                Text("本机通知权限用于夜间轻提醒与未来远端静默唤醒；远端 APNs 接入后采用零正文私网唤醒设计。")
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
        .scrollContentBackground(.hidden)
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle("端侧数据与能力")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.calendarAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.remindersAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.healthAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.contactsAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.locationAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.notificationAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.healthErrorHint
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.snapshot
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: rhythm.signals.count
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: showShortcutsGuide
        )
        .task {
            guard !bridge.inMemory else { return }
            rhythm.reloadFromStorage()
            await bridge.refreshAllStatuses()
            if bridge.hasAnyAuthorization && bridge.snapshot == nil {
                await bridge.refreshSnapshot()
            }
        }
    }

    // MARK: - 1. Calendar Bridge Row

    private var calendarBridgeRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "calendar")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.vermilion)
                    .frame(width: 34, height: 34)
                    .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Apple 日历")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    statusBadge(for: bridge.calendarAccess)
                }

                Spacer(minLength: 8)

                bridgeActionButton(
                    state: bridge.calendarAccess,
                    busy: requestingCalendar || bridge.isRefreshing,
                    settingsPrivacyAnchor: "Privacy_Calendars",
                    onAuthorize: {
                        guard !requestingCalendar else { return }
                        Haptics.tap()
                        requestingCalendar = true
                        Task {
                            await bridge.requestCalendarAccess()
                            requestingCalendar = false
                        }
                    },
                    onRefresh: {
                        Haptics.tap()
                        Task {
                            await bridge.refreshSnapshot()
                        }
                    }
                )
            }

            if bridge.calendarAccess == .authorized {
                let calendarSummary = bridge.snapshot?.formattedCalendarSummary() ?? ""
                let loadSummary = bridge.snapshot?.formattedScheduleLoadSummary() ?? ""
                let combined = [calendarSummary, loadSummary].filter { !$0.isEmpty }.joined(separator: "\n")
                desensitizedPreviewBox(
                    header: "端侧脱敏预览 · 日程与空档",
                    timestamp: updatedTimeLabel,
                    bodyText: combined.isEmpty
                        ? (bridge.isRefreshing && bridge.snapshot == nil ? "正在整理今明两天的日程…" : "今明两天暂无日程安排。")
                        : combined,
                    isEmpty: combined.isEmpty,
                    privacyNote: "仅保留起止时间、标题与最长连续空闲块，自动剔除参会人、备注、地点与链接。"
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if bridge.calendarAccess == .denied || bridge.calendarAccess == .restricted {
                Text(
                    bridge.calendarAccess == .restricted
                        ? "当前设备受家长控制或系统策略限制，无法读取日历。"
                        : "当前未授予日历只读权限，可在系统设置中随时重新开启。"
                )
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2)
            }
        }
    }

    // MARK: - 2. Reminders Bridge Row

    private var remindersBridgeRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "checklist")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.jade)
                    .frame(width: 34, height: 34)
                    .background(palette.jadeWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Apple 提醒事项")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    statusBadge(for: bridge.remindersAccess)
                }

                Spacer(minLength: 8)

                bridgeActionButton(
                    state: bridge.remindersAccess,
                    busy: requestingReminders || bridge.isRefreshing,
                    settingsPrivacyAnchor: "Privacy_Reminders",
                    onAuthorize: {
                        guard !requestingReminders else { return }
                        Haptics.tap()
                        requestingReminders = true
                        Task {
                            await bridge.requestRemindersAccess()
                            requestingReminders = false
                        }
                    },
                    onRefresh: {
                        Haptics.tap()
                        Task {
                            await bridge.refreshSnapshot()
                        }
                    }
                )
            }

            if bridge.remindersAccess == .authorized {
                let reminderSummary = bridge.snapshot?.formattedRemindersSummary() ?? ""
                desensitizedPreviewBox(
                    header: "未完成提醒摘要 · 所见即所得",
                    timestamp: updatedTimeLabel,
                    bodyText: reminderSummary.isEmpty
                        ? (bridge.isRefreshing && bridge.snapshot == nil ? "正在整理未完成的提醒事项…" : "当前没有未完成的提醒事项。")
                        : reminderSummary,
                    isEmpty: reminderSummary.isEmpty,
                    privacyNote: "仅保留未完成项标题、截止时间与高优先级标记。"
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if bridge.remindersAccess == .denied || bridge.remindersAccess == .restricted {
                Text(
                    bridge.remindersAccess == .restricted
                        ? "当前设备受系统策略限制，无法读取提醒事项。"
                        : "当前未授予提醒事项只读权限，可在系统设置中随时重新开启。"
                )
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2)
            }
        }
    }

    // MARK: - 3. HealthKit 7-Day Trend Bridge Row

    private var healthBridgeRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "heart.text.square")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.vermilion)
                    .frame(width: 34, height: 34)
                    .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("Apple 健康 · 7 天趋势")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    statusBadge(for: bridge.healthAccess)
                }

                Spacer(minLength: 8)

                bridgeActionButton(
                    state: bridge.healthAccess,
                    busy: requestingHealth || bridge.isRefreshing,
                    settingsPrivacyAnchor: "Privacy_Health",
                    onAuthorize: {
                        guard !requestingHealth else { return }
                        Haptics.tap()
                        requestingHealth = true
                        Task {
                            await bridge.requestHealthAccess()
                            requestingHealth = false
                        }
                    },
                    onRefresh: {
                        Haptics.tap()
                        Task {
                            await bridge.refreshSnapshot()
                        }
                    }
                )
            }

            if bridge.healthAccess == .authorized {
                let healthSummary = bridge.snapshot?.formattedHealthSummary() ?? ""
                desensitizedPreviewBox(
                    header: "端侧 7 天精力趋势 · 所见即所得",
                    timestamp: updatedTimeLabel,
                    bodyText: healthSummary.isEmpty
                        ? (bridge.isRefreshing && bridge.snapshot == nil
                            ? "正在本机聚合 7 日睡眠趋势、HRV、步数与运动摘要…"
                            : "暂无可读取的近期健康摘要（未佩戴 Apple Watch 时可仅保留 iPhone 步数，或在「健康 App → 共享 → App → Ultron」核对开关）。")
                        : healthSummary,
                    isEmpty: healthSummary.isEmpty,
                    privacyNote: "仅在本机只读聚合 7 日睡眠均值/债务、HRV、静息心率、步数、体能训练与正念摘要，原始健康采样绝不离机。"
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if bridge.healthAccess == .unavailable {
                Text("Apple 健康摘要仅在支持 HealthKit 的 iPhone / iPad 上可用。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(2)
            } else if bridge.healthAccess == .denied || bridge.healthAccess == .restricted {
                Text("当前未获得 Apple 健康只读权限，可在「健康 App → 共享 → App → Ultron」或系统设置中调整。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(2)
            } else if bridge.healthErrorHint.isEmpty {
                Text("支持 Apple Watch 7 天睡眠与 HRV 趋势；无手表时仅用 iPhone 步数与作息锚点同样完整自然。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(2)
            }

            if !bridge.healthErrorHint.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.amberWarm)
                        .padding(.top, 1)
                    Text(bridge.healthErrorHint)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.amberWash, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .transition(.opacity)
            }
        }
    }

    // MARK: - 4. Contacts Gregorian & Lunar Birthdays Bridge Row

    private var contactsBridgeRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "gift")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.amberWarm)
                    .frame(width: 34, height: 34)
                    .background(palette.amberWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("通讯录 · 亲友生日")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    statusBadge(for: bridge.contactsAccess)
                }

                Spacer(minLength: 8)

                bridgeActionButton(
                    state: bridge.contactsAccess,
                    busy: requestingContacts || bridge.isRefreshing,
                    settingsPrivacyAnchor: "Privacy_Contacts",
                    onAuthorize: {
                        guard !requestingContacts else { return }
                        Haptics.tap()
                        requestingContacts = true
                        Task {
                            await bridge.requestContactsAccess()
                            requestingContacts = false
                        }
                    },
                    onRefresh: {
                        Haptics.tap()
                        Task {
                            await bridge.refreshSnapshot()
                        }
                    }
                )
            }

            if bridge.contactsAccess == .authorized {
                let birthdaysSummary = bridge.snapshot?.formattedBirthdaysSummary() ?? ""
                desensitizedPreviewBox(
                    header: "未来 30 天公/农历生日 · 所见即所得",
                    timestamp: updatedTimeLabel,
                    bodyText: birthdaysSummary.isEmpty
                        ? (bridge.isRefreshing && bridge.snapshot == nil ? "正在扫描未来 30 天亲友公/农历生日…" : "未来 30 天内暂无亲友生日记录。")
                        : birthdaysSummary,
                    isEmpty: birthdaysSummary.isEmpty,
                    privacyNote: "仅读取姓名、单位与公/农历生日字段，绝不读取通讯录备注、电话或邮箱。"
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if bridge.contactsAccess == .denied || bridge.contactsAccess == .restricted {
                Text(
                    bridge.contactsAccess == .restricted
                        ? "当前设备受系统策略限制，无法读取通讯录生日。"
                        : "当前未授予通讯录只读权限，可在系统设置中随时重新开启。"
                )
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2)
            } else {
                Text("仅在本机筛出未来 30 天内的公历与农历生日，有临近生日时在「今天」页温和提醒。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(2)
            }
        }
    }

    // MARK: - 5. Coarse City-Level Location Bridge Row

    private var locationBridgeRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "location")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(slateAccent)
                    .frame(width: 34, height: 34)
                    .background(slateWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text("粗略城市位置")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    statusBadge(for: bridge.locationAccess)
                }

                Spacer(minLength: 8)

                bridgeActionButton(
                    state: bridge.locationAccess,
                    busy: requestingLocation || bridge.isRefreshing,
                    settingsPrivacyAnchor: "Privacy_LocationServices",
                    onAuthorize: {
                        guard !requestingLocation else { return }
                        Haptics.tap()
                        requestingLocation = true
                        Task {
                            await bridge.requestLocationAccess()
                            requestingLocation = false
                        }
                    },
                    onRefresh: {
                        Haptics.tap()
                        Task {
                            await bridge.refreshSnapshot()
                        }
                    }
                )
            }

            if bridge.locationAccess == .authorized {
                let ambientSummary = bridge.snapshot?.formattedAmbientSummary(activeFocusName: rhythm.activeFocusName) ?? ""
                desensitizedPreviewBox(
                    header: "城市与时区情境 · 零坐标留存",
                    timestamp: updatedTimeLabel,
                    bodyText: ambientSummary.isEmpty
                        ? (bridge.isRefreshing && bridge.snapshot == nil ? "正在获取城市级位置与时区…" : "暂未定位到城市名，可轻点刷新重试。")
                        : ambientSummary,
                    isEmpty: ambientSummary.isEmpty,
                    privacyNote: "仅请求城市级低精度位置，本地换算为城市名后立即丢弃经纬度坐标，绝不记录或上传轨迹。"
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if bridge.locationAccess == .denied || bridge.locationAccess == .restricted {
                Text("当前未允许使用期间访问粗略位置，可在系统设置中随时重新开启。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(2)
            } else {
                Text("仅用于识别当下所在城市与时区，差旅跨时区时帮晨报与日程判断更贴合本地时间。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(2)
            }
        }
    }

    // MARK: - 6. On-Device Voice Capture Status Row

    private var voiceBridgeRow: some View {
        let onDeviceReady = voiceEngine.supportsOnDeviceRecognition
        let isDenied = voiceEngine.statusSummary.contains("已关闭")

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "mic")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(onDeviceReady ? Color.jade : (isDenied ? Color.amberWarm : Color.vermilion))
                    .frame(width: 34, height: 34)
                    .background(
                        onDeviceReady ? palette.jadeWash : (isDenied ? palette.amberWash : palette.vermilionWash),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("端侧语音速记")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(onDeviceReady ? Color.jade : (isDenied ? Color.amberWarm : palette.tertiaryInk))
                            .frame(width: 6, height: 6)
                        Text(voiceEngine.statusSummary)
                            .font(.caption)
                            .foregroundStyle(onDeviceReady ? Color.jade : palette.secondaryInk)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 8)

                if isDenied {
                    Button {
                        Haptics.tap()
                        openSystemSettings(privacyAnchor: "Privacy_Microphone")
                    } label: {
                        Text("前往设置")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.amberWarm)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(palette.amberWash, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.95))
                } else {
                    Text(onDeviceReady ? "纯端侧" : (voiceEngine.isAvailable ? "待下载" : "仅本机"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(onDeviceReady ? Color.jade : palette.tertiaryInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .background(onDeviceReady ? palette.jadeWash : palette.surfaceSoft, in: Capsule())
                }
            }

            Text("对话输入框为空时轻点右侧麦克风或触发「晚间语音卸载」即可开始实时听写；中文识别全程在设备端离线完成，原始音频永不上传云端。")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Shortcuts Guide Step Helper

    private func shortcutGuideStep(
        index: String,
        title: String,
        steps: String,
        benefit: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text(index)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(Color.vermilion)
                    .frame(width: 19, height: 19)
                    .background(palette.vermilionWash, in: Circle())

                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
            }

            Text(steps)
                .font(.caption)
                .foregroundStyle(palette.ink.opacity(0.88))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            Text(benefit)
                .font(.caption2)
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surfaceSoft.opacity(0.75), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
    }

    // MARK: - Notification / APNs Readiness Row

    private var notificationBridgeRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "bell.badge")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(bridge.notificationAccess == .authorized ? Color.jade : Color.amberWarm)
                    .frame(width: 34, height: 34)
                    .background(
                        bridge.notificationAccess == .authorized ? palette.jadeWash : palette.amberWash,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("消息推送（APNs）")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    statusBadge(for: bridge.notificationAccess, authorizedText: "本机已就绪")
                }

                Spacer(minLength: 8)

                notificationActionButton
            }

            Text(notificationExplanation)
                .font(.caption)
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var notificationActionButton: some View {
        switch bridge.notificationAccess {
        case .notDetermined:
            Button {
                guard !requestingNotifications else { return }
                Haptics.tap()
                requestingNotifications = true
                Task {
                    await bridge.requestNotificationAccess()
                    requestingNotifications = false
                }
            } label: {
                HStack(spacing: 5) {
                    if requestingNotifications {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                    }
                    Text("一键授权")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(Color.vermilion, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .disabled(requestingNotifications)

        case .authorized:
            Text("权限就绪")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.jade)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(palette.jadeWash, in: Capsule())

        case .denied:
            Button {
                Haptics.tap()
                openSystemSettings(privacyAnchor: "Privacy_Notifications")
            } label: {
                Text("前往设置")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.amberWarm)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(palette.amberWash, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))

        case .restricted:
            Text("受限")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.tertiaryInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(palette.surfaceSoft, in: Capsule())

        case .unavailable:
            Text("不可用")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.tertiaryInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(palette.surfaceSoft, in: Capsule())
        }
    }

    private var notificationExplanation: String {
        switch bridge.notificationAccess {
        case .authorized:
            return "本机通知权限已就绪，可用于夜间温和轻提醒及未来服务端 APNs 零正文私网唤醒。"
        case .notDetermined:
            return "可提前申请本机通知权限；开启后支持每晚最多 1 次的温和休息轻提醒，及未来 APNs 零正文私网唤醒。"
        case .denied:
            return "当前未允许系统通知，可在系统设置中随时重新开启。"
        case .restricted:
            return "当前设备受系统策略限制，无法开启通知权限。"
        case .unavailable:
            return "当前运行环境暂不支持系统通知授权。"
        }
    }

    // MARK: - Shared Helpers

    private static func dateFromMinutes(_ minutes: Int) -> Date {
        let normalized = ((minutes % (24 * 60)) + 24 * 60) % (24 * 60)
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        return cal.date(bySettingHour: normalized / 60, minute: normalized % 60, second: 0, of: start) ?? start
    }

    private static func minutesFromDate(_ date: Date) -> Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 23) * 60 + (comps.minute ?? 30)
    }

    private func statusBadge(
        for state: BridgeAccessState,
        authorizedText: String? = nil
    ) -> some View {
        let color: Color
        switch state {
        case .authorized: color = .jade
        case .notDetermined, .unavailable: color = palette.tertiaryInk
        case .denied, .restricted: color = .amberWarm
        }

        let labelText = (state == .authorized) ? (authorizedText ?? state.label) : state.label

        return HStack(spacing: 5) {
            if state == .authorized {
                PulseDot(color: .jade, size: 5.5, active: bridge.isRefreshing && authorizedText == nil)
                    .frame(width: 11, height: 11)
            } else {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }
            Text(labelText)
                .font(.caption)
                .foregroundStyle(state == .authorized ? Color.jade : palette.secondaryInk)
        }
    }

    @ViewBuilder
    private func bridgeActionButton(
        state: BridgeAccessState,
        busy: Bool,
        settingsPrivacyAnchor: String,
        onAuthorize: @escaping () -> Void,
        onRefresh: @escaping () -> Void
    ) -> some View {
        switch state {
        case .notDetermined:
            Button(action: onAuthorize) {
                HStack(spacing: 5) {
                    if busy {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                    }
                    Text("一键授权")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6.5)
                .background(Color.vermilion, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .disabled(busy)

        case .authorized:
            Button(action: onRefresh) {
                HStack(spacing: 5) {
                    if busy {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text(busy ? "刷新中" : "刷新")
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(palette.ink.opacity(0.86))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(palette.surfaceSoft, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(palette.hairline, lineWidth: 0.65)
                )
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .disabled(busy)

        case .denied:
            Button {
                Haptics.tap()
                openSystemSettings(privacyAnchor: settingsPrivacyAnchor)
            } label: {
                Text("前往设置")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.amberWarm)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(palette.amberWash, in: Capsule())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))

        case .restricted:
            Text("受限")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.tertiaryInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(palette.surfaceSoft, in: Capsule())

        case .unavailable:
            Text("不可用")
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.tertiaryInk)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(palette.surfaceSoft, in: Capsule())
        }
    }

    private func desensitizedPreviewBox(
        header: String,
        timestamp: String?,
        bodyText: String,
        isEmpty: Bool,
        privacyNote: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(header)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                Spacer()
                if let timestamp {
                    Text(timestamp)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                }
            }

            Text(bodyText)
                .font(.caption)
                .foregroundStyle(isEmpty ? palette.tertiaryInk : palette.ink.opacity(0.90))
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(privacyNote)
                .font(.caption2)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2)
        }
        .padding(12)
        .background(palette.codeSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
    }

    private func openSystemSettings(privacyAnchor: String) {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(privacyAnchor)") {
            openURL(url)
        }
        #endif
    }
}

// MARK: - Today Hub View (Primary Stage Full-Canvas "今天" Panoramic Space)

struct TodayHubView: View {
    @ObservedObject var bridge: LocalContextBridge
    @ObservedObject var memory: MemoryStore
    @ObservedObject var rhythm: LifeRhythmStore
    let onStartMorningBrief: () -> Void
    let onStartEveningUnload: () -> Void
    let onDraftBirthdayWish: (UpcomingBirthdayDigest) -> Void
    let onOpenCapabilities: () -> Void
    var scrollDisabled: Bool = false
    var onScrollMetricsChange: ((HubScrollMetrics) -> Void)? = nil
    var isBusy: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var requestingCalendar = false
    @State private var requestingReminders = false
    @State private var requestingHealth = false
    @State private var showAllReminders = false

    init(
        bridge: LocalContextBridge,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        onStartMorningBrief: @escaping () -> Void,
        onStartEveningUnload: @escaping () -> Void,
        onDraftBirthdayWish: @escaping (UpcomingBirthdayDigest) -> Void,
        onOpenCapabilities: @escaping () -> Void,
        scrollDisabled: Bool = false,
        onScrollMetricsChange: ((HubScrollMetrics) -> Void)? = nil,
        isBusy: Bool = false
    ) {
        self.bridge = bridge
        self.memory = memory
        self.rhythm = rhythm
        self.onStartMorningBrief = onStartMorningBrief
        self.onStartEveningUnload = onStartEveningUnload
        self.onDraftBirthdayWish = onDraftBirthdayWish
        self.onOpenCapabilities = onOpenCapabilities
        self.scrollDisabled = scrollDisabled
        self.onScrollMetricsChange = onScrollMetricsChange
        self.isBusy = isBusy
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var slateAccent: Color {
        palette.isDark
            ? Color(red: 0.54, green: 0.71, blue: 0.86)
            : Color(red: 0.25, green: 0.43, blue: 0.57)
    }

    private var monthDayText: String {
        Date().formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN")))
    }

    private var weekdayText: String {
        Date().formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "zh_CN")))
    }

    private var updatedTimeLabel: String? {
        guard let date = bridge.snapshot?.updatedAt else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return "\(formatter.string(from: date)) 更新"
    }

    private var ambientHeaderTag: String? {
        var parts: [String] = []
        if bridge.locationAccess == .authorized,
           let city = bridge.snapshot?.ambient?.cityName,
           !city.isEmpty {
            parts.append(city)
        }
        if let focus = rhythm.activeFocusName, !focus.isEmpty {
            parts.append(focus)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var synthesizedInsight: EnergyRhythmInsight? {
        let effectiveSnapshot = bridge.snapshot ?? TodayBriefSnapshot()
        return effectiveSnapshot.synthesizedInsight(rhythm: rhythm)
    }

    private var upcomingBirthdays: [UpcomingBirthdayDigest] {
        guard bridge.contactsAccess == .authorized else { return [] }
        return bridge.snapshot?.upcomingBirthdays ?? []
    }

    private var recentLifeSignals: [LifeSignal] {
        rhythm.recentSignals(limit: 3)
    }

    private var briefContextCaption: String {
        var parts: [String] = []
        if bridge.calendarAccess == .authorized { parts.append("日历") }
        if bridge.remindersAccess == .authorized { parts.append("提醒") }
        if bridge.healthAccess == .authorized { parts.append("健康") }
        if bridge.contactsAccess == .authorized { parts.append("生日") }
        if bridge.locationAccess == .authorized { parts.append("城市") }
        let memCount = memory.enabledEntries.count

        if parts.isEmpty && memCount == 0 {
            return "授权端侧模块或使用语音速记后，晨报与晚间卸载将自动带入本机脱敏上下文。"
        }
        var summary = ""
        if !parts.isEmpty {
            summary += "将带入本机 \(parts.joined(separator: " · ")) 脱敏摘要"
        }
        if memCount > 0 {
            if summary.isEmpty {
                summary = "将附带 \(memCount) 条已启用个人偏好"
            } else {
                summary += " 与 \(memCount) 条个人偏好"
            }
        }
        return summary + "。"
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                mastheadSection
                energyRhythmHeroCard
                healthAndRhythmSectionCard
                calendarSectionCard
                remindersSectionCard
                if !upcomingBirthdays.isEmpty {
                    birthdaysSectionCard(upcomingBirthdays)
                }
                if !recentLifeSignals.isEmpty {
                    lifeSignalsSectionCard(recentLifeSignals)
                }
                quietCapabilitiesFooter
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 44)
            .frame(maxWidth: .infinity)
        }
        .scrollDisabled(scrollDisabled)
        .ultronScrollEdgeSoft(.vertical)
        .modifier(HubScrollTrackerModifier(onMetricsChange: onScrollMetricsChange))
        .background(palette.paper.ignoresSafeArea())
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.calendarAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.remindersAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.healthAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.contactsAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.locationAccess
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: bridge.snapshot
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: rhythm.signals
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: rhythm.schedule
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: rhythm.activeFocusName
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: isBusy
        )
        .task {
            guard !bridge.inMemory else { return }
            rhythm.reloadFromStorage()
            await bridge.refreshAllStatuses()
            if bridge.hasAnyAuthorization && bridge.snapshot == nil {
                await bridge.refreshSnapshot()
            }
        }
    }

    // MARK: - Editorial Masthead (with Gentle City & Focus Tag)

    private var mastheadSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "sun.horizon.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.vermilion)
                    Text("今日实况")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryInk)
                }

                Spacer()

                if bridge.hasAnyAuthorization {
                    Button {
                        Haptics.soft()
                        Task { await bridge.refreshSnapshot() }
                    } label: {
                        HStack(spacing: 4.5) {
                            if bridge.isRefreshing {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text(bridge.isRefreshing ? "整理中" : (updatedTimeLabel ?? "刷新"))
                                .font(.caption2.weight(.medium).monospacedDigit())
                        }
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(palette.surfaceSoft, in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(palette.hairline, lineWidth: 0.65)
                        )
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.95))
                    .disabled(bridge.isRefreshing)
                    .accessibilityLabel("刷新今日端侧数据")
                }

                Button {
                    Haptics.tap()
                    onOpenCapabilities()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("管理能力")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(palette.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.surface, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(monthDayText)
                    .font(.system(size: 31, weight: .semibold, design: .serif))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .layoutPriority(2)

                Text(weekdayText)
                    .font(.title3.weight(.regular))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
                    .layoutPriority(1)

                if let tag = ambientHeaderTag {
                    Spacer(minLength: 6)

                    HStack(spacing: 4.5) {
                        Image(systemName: bridge.locationAccess == .authorized && bridge.snapshot?.hasAmbientCity == true
                              ? "location.fill"
                              : "moon.circle.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.jade)
                        Text(verbatim: tag)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 4.5)
                    .background(palette.surfaceSoft, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                    .alignmentGuide(.firstTextBaseline) { d in
                        d[VerticalAlignment.center] + 4
                    }
                }
            }

            if let snapshot = bridge.snapshot, bridge.hasAnyAuthorization, snapshot.hasAnyData {
                Text(verbatim: snapshot.compactHeadline)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
                    .lineSpacing(3)
            } else if let rhythmLine = rhythm.todaySummaryLine() {
                Text(verbatim: rhythmLine)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
                    .lineSpacing(3)
            } else {
                Text("全部端侧数据仅在设备本地只读汇总，不会后台上传。")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
                    .lineSpacing(3)
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Core Hero Card: 今日精力与节奏 + Dual Morning / Evening Buttons

    private var energyRhythmHeroCard: some View {
        let insight = synthesizedInsight

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: insight?.usesWatchMetrics == true ? "waveform.path.ecg" : "sparkles")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Color.vermilion)
                    .frame(width: 32, height: 32)
                    .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text("今日精力与节奏")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)

                Spacer(minLength: 6)

                if let insight {
                    Text(insight.usesWatchMetrics ? "7 日趋势合成" : "作息与日程合成")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.tertiaryInk)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 3.5)
                        .background(palette.surfaceSoft, in: Capsule())
                }
            }

            if let insight {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: insight.headline)
                        .font(.system(size: 18, weight: .semibold, design: .serif))
                        .foregroundStyle(palette.ink)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(verbatim: insight.suggestion)
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.tertiaryInk)
                            .padding(.top, 2)
                        Text(verbatim: insight.provenance)
                            .font(.caption2)
                            .foregroundStyle(palette.tertiaryInk)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        palette.surfaceSoft.opacity(0.75),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .padding(.top, 2)
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text("早晚轻双节律")
                        .font(.headline)
                        .foregroundStyle(palette.ink)
                    Text(briefContextCaption)
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Button {
                    guard !isBusy else { return }
                    Haptics.tap()
                    onStartMorningBrief()
                } label: {
                    HStack(spacing: 6) {
                        if isBusy {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(.white)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        Text(isBusy ? "整理中…" : "今日晨报")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                            .contentTransition(.opacity)
                    }
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.vermilion.opacity(isBusy ? 0.78 : 1.0), in: Capsule())
                    .shadow(
                        color: Color.vermilion.opacity(isBusy ? 0.10 : (palette.isDark ? 0.30 : 0.22)),
                        radius: 10,
                        x: 0,
                        y: 4
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .disabled(isBusy)
                .accessibilityLabel(isBusy ? "正在生成今日晨报" : "生成今日晨报")

                Button {
                    Haptics.tap()
                    onStartEveningUnload()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.vermilion)
                        Text("晚间语音卸载")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(palette.surfaceSoft, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.75)
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .accessibilityLabel("开始晚间语音卸载")
            }
            .padding(.top, 2)
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        )
        .shadow(color: palette.shadow, radius: 12, x: 0, y: 5)
    }

    // MARK: - Apple Health & Rhythm Dual-Mode Card (With / Without Apple Watch)

    @ViewBuilder
    private var healthAndRhythmSectionCard: some View {
        let health = bridge.snapshot?.health
        let lateAnchor = rhythm.lastNightLateAnchor()
        let hasRhythmActivity = lateAnchor != nil || !rhythm.effectiveSignals.isEmpty

        if bridge.healthAccess == .authorized, let health, health.hasWatchGradeMetrics {
            watchHealthCard(health)
        } else if (bridge.healthAccess == .authorized && (health?.todaySteps != nil || hasRhythmActivity))
            || hasRhythmActivity {
            noWatchRhythmCard(health: health, lateAnchor: lateAnchor)
        } else {
            switch bridge.healthAccess {
            case .authorized:
                // Authorized but waiting for first fetch or no samples yet
                VStack(alignment: .leading, spacing: 14) {
                    sectionCardHeader(
                        icon: "heart.text.square",
                        iconColor: .vermilion,
                        iconWash: palette.vermilionWash,
                        title: "Apple 健康与作息",
                        trailingText: "仅本机脱敏"
                    )

                    if bridge.isRefreshing && bridge.snapshot == nil {
                        Text("正在整理本机健康与作息摘要…")
                            .font(.subheadline)
                            .foregroundStyle(palette.secondaryInk)
                            .padding(.vertical, 4)
                    } else {
                        noWatchScheduleStrip
                        Text("暂未读取到近期健康采样；佩戴 Apple Watch 将自动展示 7 日睡眠与 HRV 趋势，无手表时也会结合 iPhone 步数与作息锚点生成判断。")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                            .lineSpacing(2.5)
                    }

                    if !bridge.healthErrorHint.isEmpty {
                        gentleHintBanner(bridge.healthErrorHint)
                    }
                }
                .padding(16)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.7)
                )

            case .notDetermined:
                optInBridgeCard(
                    icon: "heart.text.square",
                    iconColor: .vermilion,
                    iconWash: palette.vermilionWash,
                    title: "Apple 健康与作息",
                    description: "仅在本机只读汇总 7 日睡眠趋势、HRV 与今日步数；没有 Apple Watch 时也可只读 iPhone 步数配合本地作息锚点。",
                    buttonTitle: "一键授权",
                    busy: requestingHealth,
                    hint: bridge.healthErrorHint
                ) {
                    guard !requestingHealth else { return }
                    Haptics.tap()
                    requestingHealth = true
                    Task {
                        await bridge.requestHealthAccess()
                        requestingHealth = false
                    }
                }

            case .denied, .restricted:
                manageBridgeCard(
                    icon: "heart.text.square",
                    iconColor: .amberWarm,
                    iconWash: palette.amberWash,
                    title: "Apple 健康与作息",
                    detail: bridge.healthErrorHint.isEmpty
                        ? "当前未开启 Apple 健康只读权限，可前往能力中心调整，或直接设置作息契约使用无手表模式。"
                        : bridge.healthErrorHint
                )

            case .unavailable:
                EmptyView()
            }
        }
    }

    private func watchHealthCard(_ health: HealthDigest) -> some View {
        let tiles = watchHealthMetricTiles(for: health)
        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        var extraFootnotes: [String] = []
        if let rhr = health.restingHeartRate, !tiles.contains(where: { $0.id == "rhr" }) {
            extraFootnotes.append("静息心率 \(rhr) 次/分")
        }
        if let kcal = health.activeKilocalories, !tiles.contains(where: { $0.id == "energy" }) {
            extraFootnotes.append("活动消耗 \(HealthDigest.formatInteger(kcal)) 千卡")
        }
        if let mindful = health.mindfulMinutes7Days, mindful > 0 {
            extraFootnotes.append("7 日正念 \(mindful) 分钟")
        }

        return VStack(alignment: .leading, spacing: 14) {
            sectionCardHeader(
                icon: "heart.text.square",
                iconColor: .vermilion,
                iconWash: palette.vermilionWash,
                title: "Apple 健康 · 7 日趋势",
                trailingText: "仅本机脱敏"
            )

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(tiles) { tile in
                    metricTileCard(tile)
                }
            }

            if !extraFootnotes.isEmpty {
                Text(extraFootnotes.joined(separator: " · "))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.secondaryInk)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surfaceSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }

            if !bridge.healthErrorHint.isEmpty {
                gentleHintBanner(bridge.healthErrorHint)
            }
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.7)
        )
    }

    private func noWatchRhythmCard(
        health: HealthDigest?,
        lateAnchor: (timestamp: Date, minutesPastBedtime: Int, label: String)?
    ) -> some View {
        var tiles: [HealthMetricTile] = []

        if let anchor = lateAnchor {
            let timeStr = Self.formatHourMinute(anchor.timestamp)
            let detail: String
            if anchor.minutesPastBedtime >= 10 {
                detail = "较目标晚 \(Self.formatCompactMinutes(anchor.minutesPastBedtime)) · \(anchor.label)"
            } else {
                detail = anchor.label
            }
            tiles.append(
                HealthMetricTile(
                    id: "late-anchor",
                    label: "昨夜作息锚点",
                    value: timeStr,
                    unit: "晚睡",
                    detail: detail,
                    icon: "moon.stars.fill",
                    accent: .amberWarm
                )
            )
        }

        if let steps = health?.todaySteps {
            let detail = health?.activeKilocalories.map { "消耗 \(HealthDigest.formatInteger($0)) 千卡" } ?? "iPhone 计步"
            tiles.append(
                HealthMetricTile(
                    id: "steps",
                    label: "今日步数",
                    value: HealthDigest.formatInteger(steps),
                    unit: "步",
                    detail: detail,
                    icon: "figure.walk",
                    accent: .jade
                )
            )
        }

        // Keep a balanced 2-tile row when only 1 of anchor/steps is available, or show schedule strip cleanly below 2 tiles
        let showBedtimeAsTile = tiles.count < 2
        if showBedtimeAsTile {
            tiles.append(
                HealthMetricTile(
                    id: "bedtime-target",
                    label: "目标就寝",
                    value: rhythm.schedule.bedtimeLabel,
                    unit: "熄屏",
                    detail: "起床 \(rhythm.schedule.wakeLabel)\(rhythm.schedule.gentleReminderEnabled ? " · 轻提醒开" : "")",
                    icon: "bed.double.fill",
                    accent: slateAccent
                )
            )
        }

        let columns = [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10)
        ]

        return VStack(alignment: .leading, spacing: 14) {
            sectionCardHeader(
                icon: "moon.stars.fill",
                iconColor: .amberWarm,
                iconWash: palette.amberWash,
                title: "作息与日常节律",
                trailingText: "本机节律"
            )

            if !tiles.isEmpty {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(tiles) { tile in
                        metricTileCard(tile)
                    }
                }
            }

            if !showBedtimeAsTile {
                noWatchScheduleStrip
            }

            if bridge.healthAccess == .notDetermined {
                Button {
                    guard !requestingHealth else { return }
                    Haptics.tap()
                    requestingHealth = true
                    Task {
                        await bridge.requestHealthAccess()
                        requestingHealth = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.text.square")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.vermilion)
                        Text(requestingHealth ? "正在请求 Apple 健康权限…" : "可选：接入 Apple 健康同步今日 iPhone 步数")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(palette.surfaceSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(requestingHealth)
            }
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.7)
        )
    }

    private var noWatchScheduleStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "bed.double.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(slateAccent)

            Text("目标作息 \(rhythm.schedule.bedtimeLabel) – \(rhythm.schedule.wakeLabel)")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(palette.ink.opacity(0.88))

            Spacer(minLength: 4)

            Text(rhythm.schedule.gentleReminderEnabled ? "夜间轻提醒已开" : "作息契约")
                .font(.caption2.weight(.medium))
                .foregroundStyle(rhythm.schedule.gentleReminderEnabled ? Color.jade : palette.tertiaryInk)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8.5)
        .background(palette.surfaceSoft.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func metricTileCard(_ tile: HealthMetricTile) -> some View {
        VStack(alignment: .leading, spacing: 5.5) {
            HStack(spacing: 5) {
                Image(systemName: tile.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tile.accent)
                Text(tile.label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(tile.value)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(tile.unit)
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineLimit(1)
            }

            if let detail = tile.detail, !detail.isEmpty {
                Text(verbatim: detail)
                    .font(.caption2)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .background(
            palette.surfaceSoft,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
    }

    // MARK: - Apple Calendar Section Card (with Meeting Load & Longest Free Block)

    @ViewBuilder
    private var calendarSectionCard: some View {
        switch bridge.calendarAccess {
        case .authorized:
            let todayEvents = bridge.snapshot?.todayEvents ?? []
            let tomorrowEvents = bridge.snapshot?.tomorrowEvents ?? []
            let load = bridge.snapshot?.scheduleLoad

            VStack(alignment: .leading, spacing: 14) {
                sectionCardHeader(
                    icon: "calendar",
                    iconColor: .vermilion,
                    iconWash: palette.vermilionWash,
                    title: "Apple 日历",
                    trailingText: todayEvents.isEmpty && tomorrowEvents.isEmpty
                        ? "今明空闲"
                        : "今日 \(todayEvents.count) 场"
                )

                if let load, (load.meetingMinutesToday > 0 || load.longestFreeBlockLabel != nil) {
                    scheduleLoadStrip(load)
                }

                if todayEvents.isEmpty && tomorrowEvents.isEmpty {
                    Text(bridge.isRefreshing && bridge.snapshot == nil
                         ? "正在整理今明两天的日程…"
                         : "今明两天暂无日程安排。")
                        .font(.subheadline)
                        .foregroundStyle(palette.tertiaryInk)
                        .padding(.vertical, 4)
                } else {
                    if !todayEvents.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            Text("今天")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.secondaryInk)

                            ForEach(todayEvents) { event in
                                calendarEventRow(event, emphasized: true)
                            }
                        }
                    }

                    if !tomorrowEvents.isEmpty {
                        if !todayEvents.isEmpty {
                            Divider()
                                .overlay(palette.hairline)
                        }
                        VStack(alignment: .leading, spacing: 9) {
                            Text("明天")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.tertiaryInk)

                            ForEach(tomorrowEvents) { event in
                                calendarEventRow(event, emphasized: false)
                            }
                        }
                    }
                }
            }
            .padding(16)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.7)
            )

        case .notDetermined:
            optInBridgeCard(
                icon: "calendar",
                iconColor: .vermilion,
                iconWash: palette.vermilionWash,
                title: "Apple 日历",
                description: "本机只读整理今明两天的起止时间、会议负荷与最长连续空闲块，自动剔除参会人、地点与备注。",
                buttonTitle: "一键授权",
                busy: requestingCalendar,
                hint: ""
            ) {
                guard !requestingCalendar else { return }
                Haptics.tap()
                requestingCalendar = true
                Task {
                    await bridge.requestCalendarAccess()
                    requestingCalendar = false
                }
            }

        case .denied, .restricted, .unavailable:
            manageBridgeCard(
                icon: "calendar",
                iconColor: .amberWarm,
                iconWash: palette.amberWash,
                title: "Apple 日历",
                detail: "当前未开启日历只读权限，开启后将在此展示今明两天的真实日程与空闲窗口。"
            )
        }
    }

    private func scheduleLoadStrip(_ load: ScheduleLoadDigest) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if load.meetingMinutesToday > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.vermilion)
                    Text("今日会议 \(load.meetingDurationLabel)")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(palette.ink.opacity(0.90))
                    if load.backToBackCount > 0 {
                        Text("· \(load.backToBackCount) 组连续衔接")
                            .font(.caption)
                            .foregroundStyle(Color.amberWarm)
                    }
                    Spacer(minLength: 0)
                }
            }

            if let freeBlock = load.longestFreeBlockLabel, !freeBlock.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "wind")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.jade)
                    Text("最长空闲 \(freeBlock)")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(Color.jade)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surfaceSoft.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func calendarEventRow(_ event: CalendarEventDigest, emphasized: Bool) -> some View {
        HStack(alignment: .center, spacing: 11) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(emphasized ? Color.vermilion : palette.tertiaryInk.opacity(0.45))
                .frame(width: 3, height: 22)

            Text(event.timeLabel)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(emphasized ? Color.vermilion.opacity(0.92) : palette.secondaryInk)
                .frame(minWidth: 74, alignment: .leading)

            Text(verbatim: event.title)
                .font(.subheadline.weight(emphasized ? .medium : .regular))
                .foregroundStyle(emphasized ? palette.ink : palette.secondaryInk)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            palette.surfaceSoft.opacity(emphasized ? 0.85 : 0.55),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    // MARK: - Apple Reminders Section Card

    @ViewBuilder
    private var remindersSectionCard: some View {
        switch bridge.remindersAccess {
        case .authorized:
            let reminders = bridge.snapshot?.pendingReminders ?? []
            let referenceDate = bridge.snapshot?.updatedAt ?? Date()
            let visibleReminders = showAllReminders ? reminders : Array(reminders.prefix(8))
            let overdueCount = bridge.snapshot?.scheduleLoad?.overdueReminderCount ?? 0
            let trailingLabel: String = {
                if reminders.isEmpty { return "已清零" }
                if overdueCount > 0 { return "\(reminders.count) 项 · \(overdueCount) 项逾期" }
                return "\(reminders.count) 项未完成"
            }()

            VStack(alignment: .leading, spacing: 14) {
                sectionCardHeader(
                    icon: "checklist",
                    iconColor: .jade,
                    iconWash: palette.jadeWash,
                    title: "Apple 提醒事项",
                    trailingText: trailingLabel
                )

                if reminders.isEmpty {
                    Text(bridge.isRefreshing && bridge.snapshot == nil
                         ? "正在整理未完成的提醒事项…"
                         : "当前没有未完成的提醒事项。")
                        .font(.subheadline)
                        .foregroundStyle(palette.tertiaryInk)
                        .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(visibleReminders) { item in
                            reminderRow(item, referenceDate: referenceDate)
                        }

                        if reminders.count > 8 {
                            Button {
                                Haptics.soft()
                                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                    showAllReminders.toggle()
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(showAllReminders ? "收起部分提醒" : "展开其余 \(reminders.count - 8) 项待办")
                                        .font(.caption.weight(.medium))
                                    Image(systemName: showAllReminders ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 9.5, weight: .semibold))
                                }
                                .foregroundStyle(palette.secondaryInk)
                                .padding(.top, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.7)
            )

        case .notDetermined:
            optInBridgeCard(
                icon: "checklist",
                iconColor: .jade,
                iconWash: palette.jadeWash,
                title: "Apple 提醒事项",
                description: "本机只读整理未完成待办、截止时间与高优先级标记，方便随晨报与晚间卸载梳理重点。",
                buttonTitle: "一键授权",
                busy: requestingReminders,
                hint: ""
            ) {
                guard !requestingReminders else { return }
                Haptics.tap()
                requestingReminders = true
                Task {
                    await bridge.requestRemindersAccess()
                    requestingReminders = false
                }
            }

        case .denied, .restricted, .unavailable:
            manageBridgeCard(
                icon: "checklist",
                iconColor: .amberWarm,
                iconWash: palette.amberWash,
                title: "Apple 提醒事项",
                detail: "当前未开启提醒事项只读权限，开启后将在此展示未完成的真实待办。"
            )
        }
    }

    private func reminderRow(_ item: ReminderDigest, referenceDate: Date) -> some View {
        let dueText = item.dueLabel(relativeTo: referenceDate)
        let isOverdue = dueText?.hasPrefix("已过期") == true

        return HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(item.isHighPriority ? Color.vermilion : Color.jade.opacity(0.82))
                .frame(width: 7, height: 7)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if item.isHighPriority {
                        Text("重要")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.vermilion)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(palette.vermilionWash, in: Capsule())
                    }
                    Text(verbatim: item.title)
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                if let dueText {
                    Text(dueText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(isOverdue ? Color.amberWarm : palette.tertiaryInk)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(palette.surfaceSoft.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Upcoming Birthdays Card (Contacts, Only Shown When Real Upcoming Birthdays Exist)

    private func birthdaysSectionCard(_ birthdays: [UpcomingBirthdayDigest]) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionCardHeader(
                icon: "gift",
                iconColor: .amberWarm,
                iconWash: palette.amberWash,
                title: "近期亲友生日",
                trailingText: "未来 30 天 · \(birthdays.count) 位"
            )

            VStack(spacing: 9) {
                ForEach(birthdays.prefix(4)) { item in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(verbatim: item.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(1)

                                if let org = item.organization, !org.isEmpty {
                                    Text(verbatim: org)
                                        .font(.caption2)
                                        .foregroundStyle(palette.tertiaryInk)
                                        .lineLimit(1)
                                }
                            }

                            HStack(spacing: 5.5) {
                                Text(item.isLunar ? "农历" : "公历")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(item.isLunar ? Color.vermilion : palette.secondaryInk)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        item.isLunar ? palette.vermilionWash : palette.surface,
                                        in: Capsule()
                                    )

                                Text(verbatim: item.dateLabel)
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryInk)
                                    .lineLimit(1)

                                Text("·")
                                    .font(.caption)
                                    .foregroundStyle(palette.tertiaryInk)

                                Text(item.relativeDayLabel)
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(item.daysUntil <= 2 ? Color.vermilion : palette.ink.opacity(0.85))
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 6)

                        Button {
                            guard !isBusy else { return }
                            Haptics.tap()
                            onDraftBirthdayWish(item)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("拟祝福草稿")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Color.vermilion)
                            .padding(.horizontal, 10.5)
                            .padding(.vertical, 6.5)
                            .background(palette.vermilionWash, in: Capsule())
                            .opacity(isBusy ? 0.55 : 1.0)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
                        .disabled(isBusy)
                        .accessibilityLabel("为\(item.displayName)拟生日祝福草稿")
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9.5)
                    .background(palette.surfaceSoft.opacity(0.75), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
            }
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.7)
        )
    }

    // MARK: - Today Life Rhythm Signals Minimal Timeline (Only Shown When Real Signals Exist)

    private func lifeSignalsSectionCard(_ signals: [LifeSignal]) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            sectionCardHeader(
                icon: "waveform.path",
                iconColor: slateAccent,
                iconWash: slateAccent.opacity(palette.isDark ? 0.22 : 0.12),
                title: "今日生活节律信号",
                trailingText: "最近 \(signals.count) 条"
            )

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(signals.enumerated()), id: \.element.id) { index, signal in
                    let isLast = index == signals.count - 1
                    let isLate = rhythm.isLateNight(signal)
                    let dotColor: Color = {
                        if isLate { return .amberWarm }
                        switch signal.kind {
                        case .wokeUp: return .jade
                        case .focusChanged: return .vermilion
                        default: return slateAccent
                        }
                    }()

                    HStack(alignment: .top, spacing: 11) {
                        VStack(spacing: 0) {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 7.5, height: 7.5)
                                .padding(.top, 5.5)

                            if !isLast {
                                Rectangle()
                                    .fill(palette.hairline)
                                    .frame(width: 1)
                                    .frame(minHeight: 22)
                                    .padding(.vertical, 3)
                            }
                        }
                        .frame(width: 10)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(signal.timeLabel)
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(palette.secondaryInk)

                                Image(systemName: signal.kind.icon)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(dotColor)

                                Text(verbatim: signal.label)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(1)

                                Spacer(minLength: 4)

                                if isLate {
                                    Text("晚于就寝")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color.amberWarm)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(palette.amberWash, in: Capsule())
                                }
                            }

                            if let note = signal.note, !note.isEmpty {
                                Text(verbatim: note)
                                    .font(.caption)
                                    .foregroundStyle(palette.tertiaryInk)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.bottom, isLast ? 0 : 10)
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.7)
        )
    }

    // MARK: - Quiet Capabilities Footer

    private var quietCapabilitiesFooter: some View {
        Button {
            Haptics.tap()
            onOpenCapabilities()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "hand.raised")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(palette.secondaryInk)
                Text("管理 6 项端侧能力、作息契约与快捷指令自动化")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.tertiaryInk)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .background(palette.surface.opacity(0.75), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.65)
            )
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    // MARK: - Shared Card Building Blocks

    private func sectionCardHeader(
        icon: String,
        iconColor: Color,
        iconWash: Color,
        title: String,
        trailingText: String
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(iconColor)
                .frame(width: 30, height: 30)
                .background(iconWash, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.ink)

            Spacer(minLength: 8)

            Text(trailingText)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(palette.tertiaryInk)
        }
    }

    private func optInBridgeCard(
        icon: String,
        iconColor: Color,
        iconWash: Color,
        title: String,
        description: String,
        buttonTitle: String,
        busy: Bool,
        hint: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: 34, height: 34)
                    .background(iconWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    Text("尚未授权 · 本机只读")
                        .font(.caption2)
                        .foregroundStyle(palette.tertiaryInk)
                }

                Spacer(minLength: 8)

                Button(action: action) {
                    HStack(spacing: 5) {
                        if busy {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(.white)
                        }
                        Text(buttonTitle)
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6.5)
                    .background(Color.vermilion, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .disabled(busy)
            }

            Text(description)
                .font(.footnote)
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            if !hint.isEmpty {
                gentleHintBanner(hint)
            }
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.7)
        )
    }

    private func manageBridgeCard(
        icon: String,
        iconColor: Color,
        iconWash: Color,
        title: String,
        detail: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: 34, height: 34)
                    .background(iconWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)

                Spacer(minLength: 8)

                Button {
                    Haptics.tap()
                    onOpenCapabilities()
                } label: {
                    Text("前往管理")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.amberWarm)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(palette.amberWash, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
            }

            Text(detail)
                .font(.caption)
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.7)
        )
    }

    private func gentleHintBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.amberWarm)
                .padding(.top, 1)
            Text(text)
                .font(.caption)
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.amberWash, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private struct HealthMetricTile: Identifiable {
        let id: String
        let label: String
        let value: String
        let unit: String
        let detail: String?
        let icon: String
        let accent: Color
    }

    private func watchHealthMetricTiles(for health: HealthDigest) -> [HealthMetricTile] {
        var tiles: [HealthMetricTile] = []

        if let sleepAvg = health.sleep7DayAverageHours {
            var detailParts: [String] = []
            if let last = health.sleepHours {
                detailParts.append(String(format: "昨夜 %.1fh", last))
            }
            if let debt = health.sleepDebtHours, debt >= 0.5 {
                detailParts.append(String(format: "债 %.1fh", debt))
            }
            tiles.append(
                HealthMetricTile(
                    id: "sleep-7d",
                    label: "7 日睡眠均值",
                    value: String(format: "%.1f", sleepAvg),
                    unit: "小时",
                    detail: detailParts.isEmpty ? nil : detailParts.joined(separator: " · "),
                    icon: "moon.stars.fill",
                    accent: slateAccent
                )
            )
        } else if let sleep = health.sleepHours {
            let detail = health.sleepDebtHours.flatMap { $0 >= 0.5 ? String(format: "睡眠债 %.1fh", $0) : nil }
            tiles.append(
                HealthMetricTile(
                    id: "sleep",
                    label: "昨夜睡眠",
                    value: String(format: "%.1f", sleep),
                    unit: "小时",
                    detail: detail,
                    icon: "moon.stars.fill",
                    accent: slateAccent
                )
            )
        }

        if let latestHRV = health.latestHRVMs {
            var detailParts: [String] = []
            if let avg = health.hrv7DayAverageMs {
                detailParts.append("7日均 \(Int(avg.rounded()))ms")
            }
            if let trend = health.hrvTrendLabel {
                detailParts.append(trend)
            }
            let hrvAccent: Color = health.hrvTrendLabel == "偏低" ? .amberWarm : (health.hrvTrendLabel == "良好" ? .jade : .vermilion)
            tiles.append(
                HealthMetricTile(
                    id: "hrv",
                    label: "HRV 恢复",
                    value: "\(Int(latestHRV.rounded()))",
                    unit: "ms",
                    detail: detailParts.isEmpty ? nil : detailParts.joined(separator: " · "),
                    icon: "waveform.path.ecg",
                    accent: hrvAccent
                )
            )
        } else if let avgHRV = health.hrv7DayAverageMs {
            tiles.append(
                HealthMetricTile(
                    id: "hrv-avg",
                    label: "7 日 HRV 均值",
                    value: "\(Int(avgHRV.rounded()))",
                    unit: "ms",
                    detail: nil,
                    icon: "waveform.path.ecg",
                    accent: .vermilion
                )
            )
        }

        if let steps = health.todaySteps {
            let detail = health.activeKilocalories.map { "消耗 \(HealthDigest.formatInteger($0)) 千卡" }
            tiles.append(
                HealthMetricTile(
                    id: "steps",
                    label: "今日步数",
                    value: HealthDigest.formatInteger(steps),
                    unit: "步",
                    detail: detail,
                    icon: "figure.walk",
                    accent: .jade
                )
            )
        }

        if let workouts = health.weeklyWorkoutCount, workouts > 0 {
            let detail = health.weeklyWorkoutMinutes.flatMap { $0 > 0 ? "累计 \($0) 分钟" : nil }
            tiles.append(
                HealthMetricTile(
                    id: "workouts",
                    label: "7 日运动",
                    value: "\(workouts)",
                    unit: "次",
                    detail: detail,
                    icon: "flame.fill",
                    accent: .amberWarm
                )
            )
        } else if let rhr = health.restingHeartRate {
            tiles.append(
                HealthMetricTile(
                    id: "rhr",
                    label: "静息心率",
                    value: "\(rhr)",
                    unit: "次/分",
                    detail: nil,
                    icon: "heart.fill",
                    accent: .vermilion
                )
            )
        } else if let kcal = health.activeKilocalories, tiles.count < 4 {
            tiles.append(
                HealthMetricTile(
                    id: "energy",
                    label: "活动消耗",
                    value: HealthDigest.formatInteger(kcal),
                    unit: "千卡",
                    detail: nil,
                    icon: "flame.fill",
                    accent: .amberWarm
                )
            )
        }

        return tiles
    }

    private static func formatHourMinute(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private static func formatCompactMinutes(_ minutes: Int) -> String {
        let clamped = max(0, minutes)
        let h = clamped / 60
        let m = clamped % 60
        if h > 0 && m > 0 { return "\(h)h\(m)m" }
        if h > 0 { return "\(h) 小时" }
        return "\(m) 分"
    }
}

// MARK: - Memory Hub View (Primary Stage Full-Canvas "记忆" Tab)

struct MemoryHubView: View {
    @ObservedObject var memory: MemoryStore
    var addRequestTrigger: Int = 0
    var scrollDisabled: Bool = false
    var onScrollMetricsChange: ((HubScrollMetrics) -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedCategory: MemoryCategory? = nil
    @State private var editorMode: MemoryEditorMode? = nil
    @State private var showSnippetPreview = false

    init(
        memory: MemoryStore,
        addRequestTrigger: Int = 0,
        scrollDisabled: Bool = false,
        onScrollMetricsChange: ((HubScrollMetrics) -> Void)? = nil
    ) {
        self.memory = memory
        self.addRequestTrigger = addRequestTrigger
        self.scrollDisabled = scrollDisabled
        self.onScrollMetricsChange = onScrollMetricsChange
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var filteredEntries: [MemoryEntry] {
        memory.entries(in: selectedCategory)
    }

    private var enabledCount: Int {
        memory.enabledEntries.count
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                mastheadSection
                if let snippet = memory.activeContextSnippet() {
                    plaintextPreviewCard(snippet)
                }
                categoryFilterStrip
                entriesSection
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 44)
            .frame(maxWidth: .infinity)
        }
        .scrollDisabled(scrollDisabled)
        .ultronScrollEdgeSoft(.vertical)
        .modifier(HubScrollTrackerModifier(onMetricsChange: onScrollMetricsChange))
        .background(palette.paper.ignoresSafeArea())
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: selectedCategory
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: memory.entries
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: showSnippetPreview
        )
        .onChange(of: addRequestTrigger) { _, _ in
            Haptics.tap()
            editorMode = .create(defaultCategory: selectedCategory ?? .style)
        }
        .sheet(item: $editorMode) { mode in
            MemoryEntryEditorSheet(mode: mode) { category, text, enabled in
                switch mode {
                case .create:
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        memory.add(category: category, text: text)
                    }
                case .edit(var existing):
                    existing.category = category
                    existing.text = text
                    existing.enabled = enabled
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        memory.update(existing)
                    }
                }
            } onDelete: { id in
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memory.remove(id: id)
                }
            }
        }
    }

    // MARK: - Masthead

    private var mastheadSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.vermilion)
                    Text("本机透明账本")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryInk)
                }

                Spacer()

                Text(enabledCount > 0 ? "已启用 \(enabledCount) 条" : "暂未启用")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(enabledCount > 0 ? Color.jade : palette.tertiaryInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        enabledCount > 0 ? palette.jadeWash : palette.surfaceSoft,
                        in: Capsule()
                    )
                    .contentTransition(.numericText(value: Double(enabledCount)))
            }

            HStack(alignment: .center, spacing: 12) {
                Text("关于我")
                    .font(.system(size: 31, weight: .semibold, design: .serif))
                    .foregroundStyle(palette.ink)

                Spacer()

                Button {
                    Haptics.tap()
                    editorMode = .create(defaultCategory: selectedCategory ?? .style)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("添加偏好")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7.5)
                    .background(Color.vermilion, in: Capsule())
                    .shadow(
                        color: Color.vermilion.opacity(palette.isDark ? 0.28 : 0.18),
                        radius: 8,
                        x: 0,
                        y: 3
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .accessibilityLabel("新增个人偏好")
            }

            Text("每条偏好仅存于本机并由你逐条开关，绝不后台静默上传；开启后可在对话或今日晨报中一键附带给 Hermes。")
                .font(.subheadline)
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }

    // MARK: - WYSIWYG Plaintext Preview Card

    private func plaintextPreviewCard(_ snippet: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    showSnippetPreview.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "eye")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.vermilion)
                    Text(showSnippetPreview ? "收起附带给 Hermes 的明文预览" : "预览附带给 Hermes 的明文")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.ink.opacity(0.88))
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(showSnippetPreview ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showSnippetPreview {
                Text(snippet)
                    .font(.caption)
                    .foregroundStyle(palette.ink.opacity(0.88))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        palette.codeSurface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.7)
        )
    }

    // MARK: - Category Filter Strip

    private var categoryFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                hubFilterPill(
                    title: "全部",
                    icon: "square.grid.2x2",
                    count: memory.entries.count,
                    isSelected: selectedCategory == nil
                ) {
                    selectCategory(nil)
                }

                ForEach(MemoryCategory.allCases) { category in
                    hubFilterPill(
                        title: category.rawValue,
                        icon: category.icon,
                        count: memory.entries(in: category).count,
                        isSelected: selectedCategory == category
                    ) {
                        selectCategory(category)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func hubFilterPill(
        title: String,
        icon: String,
        count: Int,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .opacity(isSelected ? 0.85 : 0.65)
                }
            }
            .foregroundStyle(isSelected ? Color.white : palette.secondaryInk)
            .padding(.horizontal, 12.5)
            .padding(.vertical, 7.5)
            .background(
                isSelected ? Color.vermilion : palette.surface,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.clear : palette.hairline, lineWidth: 0.7)
            )
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    // MARK: - Entries List / Calm Empty State

    @ViewBuilder
    private var entriesSection: some View {
        if filteredEntries.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: selectedCategory?.icon ?? "sparkles")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Color.vermilion.opacity(0.88))
                    .frame(width: 52, height: 52)
                    .background(palette.vermilionWash, in: Circle())

                VStack(spacing: 5) {
                    Text(selectedCategory == nil ? "还没有个人偏好条目" : "「\(selectedCategory?.rawValue ?? "")」下暂无条目")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    Text("记下你的沟通习惯、作息规律或工作背景，让 Hermes 的每一次回复都更贴合你的节奏。")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryInk)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }

                Button {
                    Haptics.tap()
                    editorMode = .create(defaultCategory: selectedCategory ?? .style)
                } label: {
                    Label("添加一条偏好", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Color.vermilion, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 22)
            .padding(.vertical, 30)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.7)
            )
        } else {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 6) {
                    Text(selectedCategory?.rawValue ?? "全部偏好")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Text("· \(filteredEntries.count) 条")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .contentTransition(.numericText(value: Double(filteredEntries.count)))
                }
                .padding(.horizontal, 4)

                LazyVStack(spacing: 11) {
                    ForEach(filteredEntries) { entry in
                        hubMemoryCard(entry)
                    }
                }

                Text("轻点卡片可编辑内容或分类，长按可快速停用或删除。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
            }
        }
    }

    private func hubMemoryCard(_ entry: MemoryEntry) -> some View {
        let accent = memoryCategoryAccent(for: entry.category, palette: palette)
        let toggleBinding = Binding<Bool>(
            get: { entry.enabled },
            set: { _ in
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memory.toggle(id: entry.id)
                }
            }
        )

        return HStack(alignment: .center, spacing: 12) {
            Button {
                Haptics.tap()
                editorMode = .edit(entry)
            } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 5) {
                        Image(systemName: entry.category.icon)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(entry.category.rawValue)
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(entry.enabled ? accent : palette.tertiaryInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        entry.enabled ? accent.opacity(palette.isDark ? 0.20 : 0.11) : palette.surfaceSoft,
                        in: Capsule()
                    )

                    Text(entry.trimmedText)
                        .font(.subheadline)
                        .foregroundStyle(entry.enabled ? palette.ink : palette.tertiaryInk)
                        .lineSpacing(3.5)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle("", isOn: toggleBinding)
                .labelsHidden()
                .tint(Color.vermilion)
                .accessibilityLabel("启用偏好：\(entry.trimmedText)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.7)
        )
        .contextMenu {
            Button {
                editorMode = .edit(entry)
            } label: {
                Label("编辑", systemImage: "pencil")
            }

            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memory.toggle(id: entry.id)
                }
            } label: {
                Label(
                    entry.enabled ? "暂时停用" : "重新启用",
                    systemImage: entry.enabled ? "pause.circle" : "checkmark.circle"
                )
            }

            Divider()

            Button(role: .destructive) {
                Haptics.warning()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memory.remove(id: entry.id)
                }
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    private func selectCategory(_ category: MemoryCategory?) {
        Haptics.soft()
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            selectedCategory = category
        }
    }
}

private struct CapabilitiesSheetModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
        } else {
            content.presentationCornerRadius(28)
        }
        #else
        content.frame(minWidth: 400, idealWidth: 440, minHeight: 420)
        #endif
    }
}
