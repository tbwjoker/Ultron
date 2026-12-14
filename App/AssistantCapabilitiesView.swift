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

    private static func bucket(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0 }
        return (value / 8).rounded() * 8
    }

    func body(content: Content) -> some View {
        if let onMetricsChange {
            if #available(iOS 18.0, macOS 15.0, *) {
                content.onScrollGeometryChange(for: HubScrollMetrics.self) { geo in
                    let rawOffset = geo.contentOffset.y + geo.contentInsets.top
                    return HubScrollMetrics(
                        offsetY: Self.bucket(rawOffset),
                        contentHeight: Self.bucket(geo.contentSize.height),
                        viewportHeight: Self.bucket(geo.containerSize.height)
                    )
                } action: { previous, next in
                    guard previous != next else { return }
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

// MARK: - Memory Display Mode (Dot Chronicle Timeline vs. Category Ledger)

enum MemoryDisplayMode: String, CaseIterable, Sendable, Identifiable {
    case chronicle
    case category

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chronicle: return "时间线"
        case .category: return "分类"
        }
    }

    var icon: String {
        switch self {
        case .chronicle: return "clock.arrow.circlepath"
        case .category: return "square.grid.2x2"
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

    private func computeEntrySummary() -> (enabledCount: Int, categoryCounts: [MemoryCategory: Int], filtered: [MemoryEntry]) {
        var enabled = 0
        var counts: [MemoryCategory: Int] = [:]
        var filtered: [MemoryEntry] = []
        filtered.reserveCapacity(memory.entries.count)
        for entry in memory.entries {
            if entry.enabled && !entry.trimmedText.isEmpty {
                enabled += 1
            }
            counts[entry.category, default: 0] += 1
            if selectedCategory == nil || entry.category == selectedCategory {
                filtered.append(entry)
            }
        }
        return (enabled, counts, filtered)
    }

    var body: some View {
        let summary = computeEntrySummary()
        let entries = summary.filtered

        List {
            // Honest transparency & control header card
            Section {
                honestOverviewCard(enabledCount: summary.enabledCount)
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                    .listRowBackground(palette.surface)
            }

            // Category filter pills
            Section {
                categoryFilterBar(categoryCounts: summary.categoryCounts)
                    .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            // Entries list or calm empty state
            Section {
                if entries.isEmpty {
                    emptyStateCard
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(entries) { entry in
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
                    if !entries.isEmpty {
                        Text("· \(entries.count) 条")
                            .foregroundStyle(palette.tertiaryInk)
                            .contentTransition(.numericText(value: Double(entries.count)))
                    }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .textCase(nil)
            } footer: {
                if !entries.isEmpty {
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
        .navigationTitle("记忆与规则")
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

    private func honestOverviewCard(enabledCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lock.icloud")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.vermilion)
                    .frame(width: 34, height: 34)
                    .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("跨设备透明账本")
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

                    Text("所有条目跨设备同步至你的私网 VPS 并写入 Hermes USER.md，可随时逐条开关或撤销；VPS 每日加密备份至 Google Drive。")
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

    private func categoryFilterBar(categoryCounts: [MemoryCategory: Int]) -> some View {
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
                    let count = categoryCounts[category, default: 0]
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

            Text("尽量写简洁明确的事实或风格偏好；保存后会跨设备同步至私网 VPS，可随时停用或删除。")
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

    private static let updatedTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private var updatedTimeLabel: String? {
        guard let date = bridge.snapshot?.updatedAt else { return nil }
        return "\(Self.updatedTimeFormatter.string(from: date)) 整理"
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
                            Text("记忆与规则")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.ink)
                            Text("跨设备同步账本，支持按条启停与对话内一键确认")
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

// MARK: - Today Hub View (Claude Duet Minimalist Tasks Workspace + ChatGPT Pulse Strip)

@MainActor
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

    @ObservedObject private var observedTasks: TaskStore
    @ObservedObject private var observedChannels: ChannelStore
    @ObservedObject private var observedDocuments: DocumentStore
    private let history: [Conversation]
    private let onDispatchTaskToUltron: ((UltronTask) -> Void)?
    private let onJumpToSession: ((String) -> Void)?
    private let onShowToast: ((String, String?, (() -> Void)?) -> Void)?
    private let onOpenDocument: ((UltronDocument, String?) -> Void)?
    private let onTaskCompletedToast: ((UltronTask) -> Void)?
    private let zoomNamespace: Namespace.ID?

    private static let fallbackTaskStore = TaskStore(inMemory: true)
    private static let fallbackChannelStore = ChannelStore(inMemory: true)
    private static let fallbackDocumentStore = DocumentStore(inMemory: true)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedChannelID: String? = nil
    @State private var taskFilter: TaskFilterKind = .all
    @State private var isSearchExpanded = false
    @State private var searchQuery = ""
    @FocusState private var searchFieldFocused: Bool

    @State private var isPulseDismissed = false
    @State private var isPulseDetailExpanded: Bool
    @State private var isReviewExpanded = true
    @State private var isImportantExpanded = true
    @State private var isResolvedExpanded = false
    @State private var showAllReminders = false

    @State private var requestingCalendar = false
    @State private var requestingReminders = false
    @State private var requestingHealth = false

    @State private var selectedTaskForDetail: UltronTask? = nil
    @State private var selectedReminderForDetail: ReminderDigest? = nil

    @State private var localUndoToast: LocalUndoToast? = nil
    @State private var localToastDismissTask: Task<Void, Never>? = nil
    @State private var completingTaskIDs: Set<UUID> = []
    @State private var completionDelayTasks: [UUID: Task<Void, Never>] = [:]
    @State private var pendingDocumentAfterDetailDismiss: UltronDocument? = nil
    @State private var derivedCache = DerivedCache()

    private struct LocalUndoToast: Identifiable {
        let id = UUID()
        let message: String
        let undoAction: () -> Void
    }

    private struct ChannelFilterOption: Identifiable, Equatable {
        let id: String
        let name: String
        let icon: String
        let tint: ChannelTint
        let isPrimary: Bool
    }

    @MainActor
    private final class DerivedCache {
        private struct ChannelHistoryToken: Equatable {
            let id: String
            let date: Date?
        }

        private var cachedChannelHistoryTokens: [ChannelHistoryToken]?
        private var cachedChannelProfiles: [String: ChannelProfile]?
        private var cachedChannelTasks: [UltronTask]?
        private var cachedChannelOptions: [ChannelFilterOption] = []

        private var cachedBucketTasks: [UltronTask]?
        private var cachedBucketChannelID: String?
        private var cachedBucketQuery: String = ""
        private var cachedBucketFilter: TaskFilterKind = .all
        private var cachedTaskBuckets: (review: [UltronTask], important: [UltronTask], resolved: [UltronTask]) = ([], [], [])

        private var cachedRemindersAuthorized: Bool?
        private var cachedRemindersSource: [ReminderDigest]?
        private var cachedRemindersChannelID: String?
        private var cachedRemindersFilter: TaskFilterKind = .all
        private var cachedRemindersQuery: String = ""
        private var cachedFilteredReminders: [ReminderDigest] = []

        private var cachedDocumentsSource: [UltronDocument]?
        private var cachedDocumentsByTaskID: [UUID: [UltronDocument]] = [:]

        func channelOptions(
            history: [Conversation],
            channels: ChannelStore,
            tasks: [UltronTask],
            compute: () -> [ChannelFilterOption]
        ) -> [ChannelFilterOption] {
            let profiles = channels.profiles
            let historyMatches: Bool = {
                guard let cached = cachedChannelHistoryTokens else { return false }
                var idx = 0
                for conv in history where profiles[conv.id] != nil {
                    guard idx < cached.count,
                          cached[idx].id == conv.id,
                          cached[idx].date == conv.date else {
                        return false
                    }
                    idx += 1
                }
                return idx == cached.count
            }()
            if historyMatches,
               cachedChannelProfiles == profiles,
               cachedChannelTasks == tasks {
                return cachedChannelOptions
            }
            let tokens = history.compactMap { conv -> ChannelHistoryToken? in
                guard profiles[conv.id] != nil else { return nil }
                return ChannelHistoryToken(id: conv.id, date: conv.date)
            }
            let value = compute()
            cachedChannelHistoryTokens = tokens
            cachedChannelProfiles = profiles
            cachedChannelTasks = tasks
            cachedChannelOptions = value
            return value
        }

        func taskBuckets(
            store: TaskStore,
            selectedChannelID: String?,
            trimmedSearchQuery: String,
            taskFilter: TaskFilterKind
        ) -> (review: [UltronTask], important: [UltronTask], resolved: [UltronTask]) {
            let tasks = store.tasks
            if cachedBucketTasks == tasks,
               cachedBucketChannelID == selectedChannelID,
               cachedBucketQuery == trimmedSearchQuery,
               cachedBucketFilter == taskFilter {
                return cachedTaskBuckets
            }
            let value = store.filtered(
                channelID: selectedChannelID,
                query: trimmedSearchQuery,
                filter: taskFilter
            )
            cachedBucketTasks = tasks
            cachedBucketChannelID = selectedChannelID
            cachedBucketQuery = trimmedSearchQuery
            cachedBucketFilter = taskFilter
            cachedTaskBuckets = value
            return value
        }

        func appleReminders(
            bridge: LocalContextBridge,
            selectedChannelID: String?,
            taskFilter: TaskFilterKind,
            trimmedSearchQuery: String
        ) -> [ReminderDigest] {
            let isAuthorized = bridge.remindersAccess == .authorized
            let source = isAuthorized ? (bridge.snapshot?.pendingReminders ?? []) : []
            if cachedRemindersAuthorized == isAuthorized,
               cachedRemindersSource == source,
               cachedRemindersChannelID == selectedChannelID,
               cachedRemindersFilter == taskFilter,
               cachedRemindersQuery == trimmedSearchQuery {
                return cachedFilteredReminders
            }
            let value: [ReminderDigest]
            if !isAuthorized || selectedChannelID != nil || taskFilter == .awaitingReview {
                value = []
            } else if trimmedSearchQuery.isEmpty {
                value = source
            } else {
                value = source.filter { $0.title.localizedCaseInsensitiveContains(trimmedSearchQuery) }
            }
            cachedRemindersAuthorized = isAuthorized
            cachedRemindersSource = source
            cachedRemindersChannelID = selectedChannelID
            cachedRemindersFilter = taskFilter
            cachedRemindersQuery = trimmedSearchQuery
            cachedFilteredReminders = value
            return value
        }

        func documentsByTaskID(store: DocumentStore) -> [UUID: [UltronDocument]] {
            let docs = store.documents
            if cachedDocumentsSource == docs {
                return cachedDocumentsByTaskID
            }
            var grouped: [UUID: [UltronDocument]] = [:]
            for doc in docs {
                guard let taskID = doc.linkedTaskID else { continue }
                grouped[taskID, default: []].append(doc)
            }
            for key in grouped.keys {
                if let list = grouped[key], list.count > 1 {
                    grouped[key] = DocumentStore.sortDocuments(list)
                }
            }
            cachedDocumentsSource = docs
            cachedDocumentsByTaskID = grouped
            return grouped
        }
    }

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
        isBusy: Bool = false,
        taskStore: TaskStore? = nil,
        channels: ChannelStore? = nil,
        history: [Conversation] = [],
        onDispatchTaskToUltron: ((UltronTask) -> Void)? = nil,
        onJumpToSession: ((String) -> Void)? = nil,
        onShowToast: ((String, String?, (() -> Void)?) -> Void)? = nil,
        previewExpandPulseDetail: Bool = false,
        documentStore: DocumentStore? = nil,
        onOpenDocument: ((UltronDocument, String?) -> Void)? = nil,
        onTaskCompletedToast: ((UltronTask) -> Void)? = nil,
        zoomNamespace: Namespace.ID? = nil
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
        self._observedTasks = ObservedObject(wrappedValue: taskStore ?? Self.fallbackTaskStore)
        self._observedChannels = ObservedObject(wrappedValue: channels ?? Self.fallbackChannelStore)
        self._observedDocuments = ObservedObject(wrappedValue: documentStore ?? Self.fallbackDocumentStore)
        self.history = history
        self.onDispatchTaskToUltron = onDispatchTaskToUltron
        self.onJumpToSession = onJumpToSession
        self.onShowToast = onShowToast
        self.onOpenDocument = onOpenDocument
        self.onTaskCompletedToast = onTaskCompletedToast
        self.zoomNamespace = zoomNamespace
        self._isPulseDetailExpanded = State(initialValue: previewExpandPulseDetail)
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var duetEmerald: Color {
        palette.isDark
            ? Color(red: 0.30, green: 0.74, blue: 0.57)
            : Color(red: 0.19, green: 0.56, blue: 0.42)
    }

    private var duetEmeraldWash: Color {
        duetEmerald.opacity(palette.isDark ? 0.20 : 0.115)
    }

    private var slateAccent: Color {
        palette.isDark
            ? Color(red: 0.54, green: 0.71, blue: 0.86)
            : Color(red: 0.25, green: 0.43, blue: 0.57)
    }

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var shortDateLabel: String {
        let monthDay = Date().formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN")))
        let weekday = Date().formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "zh_CN")))
        return "\(monthDay) \(weekday)"
    }

    private var updatedTimeLabel: String? {
        guard let date = bridge.snapshot?.updatedAt else { return nil }
        return "\(Self.formatHourMinute(date)) 更新"
    }

    private var isEveningWindow: Bool {
        Self.isWithinEveningWindow(schedule: rhythm.schedule, now: Date())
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

    // MARK: - Channel & Task Filtering

    private func buildChannelOptions() -> [ChannelFilterOption] {
        var result: [ChannelFilterOption] = []
        var seen = Set<String>()

        if !history.isEmpty {
            for (_, profile) in observedChannels.pinnedProfiles(matching: history) {
                guard seen.insert(profile.id).inserted else { continue }
                let name = profile.trimmedName.isEmpty ? "未命名频道" : profile.trimmedName
                result.append(
                    ChannelFilterOption(
                        id: profile.id,
                        name: name,
                        icon: profile.icon,
                        tint: profile.tint,
                        isPrimary: profile.isPrimary
                    )
                )
            }
        }

        let remainingProfiles = observedChannels.profiles.values
            .filter { !seen.contains($0.id) }
            .sorted { lhs, rhs in
                if lhs.isPrimary != rhs.isPrimary {
                    return lhs.isPrimary
                }
                if lhs.updatedAt != rhs.updatedAt {
                    return lhs.updatedAt > rhs.updatedAt
                }
                return lhs.trimmedName.localizedStandardCompare(rhs.trimmedName) == .orderedAscending
            }

        for profile in remainingProfiles {
            guard seen.insert(profile.id).inserted else { continue }
            let name = profile.trimmedName.isEmpty ? "未命名频道" : profile.trimmedName
            result.append(
                ChannelFilterOption(
                    id: profile.id,
                    name: name,
                    icon: profile.icon,
                    tint: profile.tint,
                    isPrimary: profile.isPrimary
                )
            )
        }

        for task in observedTasks.tasks {
            guard let cid = task.channelID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !cid.isEmpty,
                  seen.insert(cid).inserted else { continue }
            let fallbackName = task.channelName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = (fallbackName?.isEmpty == false) ? (fallbackName ?? "频道") : "关联频道"
            result.append(
                ChannelFilterOption(
                    id: cid,
                    name: resolvedName,
                    icon: "number",
                    tint: .stone,
                    isPrimary: false
                )
            )
        }

        return result
    }

    private var availableChannelOptions: [ChannelFilterOption] {
        derivedCache.channelOptions(
            history: history,
            channels: observedChannels,
            tasks: observedTasks.tasks,
            compute: buildChannelOptions
        )
    }

    private var filteredTaskBuckets: (review: [UltronTask], important: [UltronTask], resolved: [UltronTask]) {
        derivedCache.taskBuckets(
            store: observedTasks,
            selectedChannelID: selectedChannelID,
            trimmedSearchQuery: trimmedSearchQuery,
            taskFilter: taskFilter
        )
    }

    private var filteredAppleReminders: [ReminderDigest] {
        derivedCache.appleReminders(
            bridge: bridge,
            selectedChannelID: selectedChannelID,
            taskFilter: taskFilter,
            trimmedSearchQuery: trimmedSearchQuery
        )
    }

    private var pulseCompactSummary: String {
        var parts: [String] = []
        let snapshot = bridge.snapshot

        if bridge.locationAccess == .authorized,
           let city = snapshot?.ambient?.cityName,
           !city.isEmpty {
            parts.append(city)
        }

        if bridge.healthAccess == .authorized, let health = snapshot?.health {
            if let steps = health.todaySteps {
                parts.append("\(HealthDigest.formatInteger(steps)) 步")
            } else if let sleep = health.sleepHours {
                parts.append(String(format: "昨夜 %.1fh 睡眠", sleep))
            } else if let sleepAvg = health.sleep7DayAverageHours {
                parts.append(String(format: "7日睡眠 %.1fh", sleepAvg))
            } else if let hrv = health.latestHRVMs {
                parts.append("HRV \(Int(hrv.rounded()))ms")
            }
        }

        if bridge.calendarAccess == .authorized {
            if let freeBlock = snapshot?.scheduleLoad?.longestFreeBlockLabel, !freeBlock.isEmpty {
                parts.append(Self.compactFreeBlockPhrase(freeBlock))
            } else if let todayCount = snapshot?.todayEvents.count, todayCount > 0 {
                parts.append("今日 \(todayCount) 场日程")
            } else if let tomorrowCount = snapshot?.tomorrowEvents.count, tomorrowCount > 0 {
                parts.append("明日 \(tomorrowCount) 场日程")
            }
        }

        if parts.count < 3, bridge.remindersAccess == .authorized,
           let reminderCount = snapshot?.pendingReminders.count, reminderCount > 0 {
            parts.append("\(reminderCount) 项提醒")
        }

        if parts.count < 3, let nearestBirthday = upcomingBirthdays.first, nearestBirthday.daysUntil <= 7 {
            parts.append("\(nearestBirthday.displayName)\(nearestBirthday.relativeDayLabel)生日")
        }

        if parts.isEmpty, let rhythmLine = rhythm.todaySummaryLine() {
            return rhythmLine
        }

        if parts.isEmpty {
            return bridge.hasAnyAuthorization
                ? "端侧已就绪 · 今明节奏平稳"
                : "本机只读脉搏 · 可按需整理今日晨报"
        }

        return parts.joined(separator: " · ")
    }

    // MARK: - Body

    var body: some View {
        let channelOptions = availableChannelOptions
        let activeChannel = selectedChannelID.flatMap { id in
            channelOptions.first(where: { $0.id == id })
        }
        let buckets = filteredTaskBuckets
        let appleReminders = filteredAppleReminders
        let docsByTaskID = derivedCache.documentsByTaskID(store: observedDocuments)
        let hasNoOpenItems = buckets.review.isEmpty && buckets.important.isEmpty && appleReminders.isEmpty

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                topFilterAndSearchBar(channelOptions: channelOptions, activeChannel: activeChannel)

                if isSearchExpanded {
                    compactSearchField
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if taskFilter != .all {
                    activeFilterStrip
                        .transition(.opacity)
                }

                if !isPulseDismissed {
                    dailyPulseCard
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }

                if !buckets.review.isEmpty {
                    reviewTasksSection(buckets.review, docsByTaskID: docsByTaskID)
                }

                if !buckets.important.isEmpty || !appleReminders.isEmpty {
                    importantTasksSection(
                        localTasks: buckets.important,
                        reminders: appleReminders,
                        docsByTaskID: docsByTaskID
                    )
                }

                if hasNoOpenItems {
                    calmEmptyStateCard
                }

                if !buckets.resolved.isEmpty {
                    resolvedTasksSection(buckets.resolved)
                }

                if let toast = localUndoToast {
                    localUndoBanner(toast)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 10)
            // Reserve ample bottom breathing room for the floating Duet task-entry bar + 3-tab Liquid Glass dock.
            .padding(.bottom, 128)
            .frame(maxWidth: .infinity)
        }
        .scrollDisabled(scrollDisabled)
        .scrollDismissesKeyboard(.interactively)
        .ultronScrollEdgeSoft(.vertical)
        .modifier(HubScrollTrackerModifier(onMetricsChange: onScrollMetricsChange))
        .background(palette.paper.ignoresSafeArea())
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isSearchExpanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: taskFilter)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: selectedChannelID)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isPulseDismissed)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isPulseDetailExpanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isReviewExpanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isImportantExpanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isResolvedExpanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: observedTasks.tasks)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: observedDocuments.documents)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: bridge.snapshot)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isBusy)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: localUndoToast?.id)
        .task {
            guard !bridge.inMemory else { return }
            rhythm.reloadFromStorage()
            await bridge.refreshAllStatuses()
            if bridge.hasAnyAuthorization && bridge.snapshot == nil {
                await bridge.refreshSnapshot()
            }
        }
        .onDisappear {
            localToastDismissTask?.cancel()
            localToastDismissTask = nil
            pendingDocumentAfterDetailDismiss = nil
            flushPendingTaskCompletions()
        }
        .sheet(item: $selectedTaskForDetail, onDismiss: {
            if let pendingDoc = pendingDocumentAfterDetailDismiss {
                pendingDocumentAfterDetailDismiss = nil
                onOpenDocument?(pendingDoc, nil)
            }
        }) { task in
            let liveTask = observedTasks.tasks.first(where: { $0.id == task.id }) ?? task
            let channelProfile = liveTask.channelID.flatMap { observedChannels.profile(for: $0) }
            let linkedDocs = observedDocuments.documents(forTaskID: liveTask.id)
            UltronTaskDetailSheet(
                task: liveTask,
                channelProfile: channelProfile,
                onDispatchToUltron: onDispatchTaskToUltron,
                onJumpToSession: onJumpToSession,
                onToggleStar: {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        observedTasks.toggleStar(liveTask.id)
                    }
                },
                onMarkResolved: {
                    completeTask(liveTask)
                },
                onRestore: {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        observedTasks.restoreStatus(liveTask.id, to: .active)
                    }
                },
                onDelete: {
                    Haptics.warning()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        observedTasks.remove(liveTask.id)
                    }
                },
                documents: linkedDocs,
                onOpenDocument: onOpenDocument != nil ? { doc in
                    pendingDocumentAfterDetailDismiss = doc
                    selectedTaskForDetail = nil
                } : nil
            )
        }
        .sheet(item: $selectedReminderForDetail) { reminder in
            AppleReminderDetailSheet(
                reminder: reminder,
                referenceDate: bridge.snapshot?.updatedAt ?? Date(),
                onDispatchToUltron: onDispatchTaskToUltron
            )
        }
    }

    // MARK: - 1. Minimalist Channel Filter & Search Row

    private func topFilterAndSearchBar(
        channelOptions: [ChannelFilterOption],
        activeChannel: ChannelFilterOption?
    ) -> some View {
        HStack(spacing: 8) {
            Menu {
                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        selectedChannelID = nil
                    }
                } label: {
                    HStack {
                        Text("全部频道")
                        if selectedChannelID == nil {
                            Image(systemName: "checkmark")
                        }
                    }
                }

                if !channelOptions.isEmpty {
                    Divider()
                    ForEach(channelOptions) { option in
                        Button {
                            Haptics.soft()
                            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                selectedChannelID = option.id
                            }
                        } label: {
                            HStack {
                                Label(
                                    option.isPrimary ? "\(option.name)（主频道）" : option.name,
                                    systemImage: option.icon
                                )
                                if selectedChannelID == option.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6.5) {
                    if let activeChannel {
                        ChannelIconBadge(
                            icon: activeChannel.icon,
                            tint: activeChannel.tint,
                            size: 20,
                            isCircular: true
                        )
                    } else {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(palette.secondaryInk)
                    }

                    Text(activeChannel?.name ?? "全部频道")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(palette.surface, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(palette.hairline, lineWidth: 0.65)
                )
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
            .accessibilityLabel("筛选频道，当前：\(activeChannel?.name ?? "全部频道")")

            Spacer(minLength: 6)

            if isPulseDismissed {
                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        isPulseDismissed = false
                    }
                } label: {
                    Image(systemName: isEveningWindow ? "moon.stars" : "sun.horizon")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(palette.secondaryInk)
                        .frame(width: 34, height: 34)
                        .background(palette.surface, in: Circle())
                        .overlay(
                            Circle()
                                .stroke(palette.hairline, lineWidth: 0.65)
                        )
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel("显示今日脉搏")
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }

            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    if isSearchExpanded {
                        searchQuery = ""
                        searchFieldFocused = false
                        isSearchExpanded = false
                    } else {
                        isSearchExpanded = true
                        searchFieldFocused = true
                    }
                }
            } label: {
                Image(systemName: isSearchExpanded ? "xmark" : "magnifyingglass")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(
                        (isSearchExpanded || !trimmedSearchQuery.isEmpty) ? palette.ink : palette.secondaryInk
                    )
                    .frame(width: 34, height: 34)
                    .background(
                        (isSearchExpanded || !trimmedSearchQuery.isEmpty) ? palette.surfaceSoft : palette.surface,
                        in: Circle()
                    )
                    .overlay(
                        Circle()
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityLabel(isSearchExpanded ? "关闭任务搜索" : "搜索任务")

            Menu {
                ForEach(TaskFilterKind.allCases) { kind in
                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            taskFilter = kind
                        }
                    } label: {
                        HStack {
                            Text(Self.filterMenuTitle(for: kind))
                            if taskFilter == kind {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(taskFilter == .all ? palette.secondaryInk : palette.ink)
                        .frame(width: 34, height: 34)
                        .background(
                            taskFilter == .all ? palette.surface : palette.surfaceSoft,
                            in: Circle()
                        )
                        .overlay(
                            Circle()
                                .stroke(palette.hairline, lineWidth: 0.65)
                        )

                    if taskFilter != .all {
                        Circle()
                            .fill(Color.vermilion)
                            .frame(width: 6, height: 6)
                            .offset(x: -1, y: 1)
                    }
                }
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .accessibilityLabel("筛选任务状态，当前：\(Self.filterMenuTitle(for: taskFilter))")
        }
    }

    private var compactSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(palette.tertiaryInk)

            TextField("搜索任务标题、频道或备注", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                .focused($searchFieldFocused)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                #endif

            if !searchQuery.isEmpty {
                Button {
                    Haptics.soft()
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14.5))
                        .foregroundStyle(palette.tertiaryInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(searchFieldFocused ? palette.focusBorder : palette.hairline, lineWidth: searchFieldFocused ? 1.0 : 0.65)
        )
    }

    private var activeFilterStrip: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Text("当前视图：\(Self.filterMenuTitle(for: taskFilter))")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        taskFilter = .all
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .padding(3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除筛选")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(palette.surfaceSoft, in: Capsule())

            Spacer()
        }
    }

    // MARK: - 2. ChatGPT Pulse Light Strip (Single Calm Collapsible Card)

    private var dailyPulseCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: isEveningWindow ? "moon.stars.fill" : "sun.horizon.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isEveningWindow ? slateAccent : Color.vermilion.opacity(0.86))

                    Text(
                        verbatim: isEveningWindow
                            ? "今天辛苦了 · 用语音做一次 1 分钟轻复盘"
                            : pulseCompactSummary
                    )
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.ink.opacity(0.90))
                    .lineLimit(isPulseDetailExpanded ? 3 : 1)
                    .truncationMode(.tail)

                    Spacer(minLength: 4)

                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            isPulseDetailExpanded = false
                            isPulseDismissed = true
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.tertiaryInk)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("今日已看清，收起今日脉搏")
                }

                HStack(spacing: 8) {
                    if isEveningWindow {
                        Button {
                            Haptics.tap()
                            onStartEveningUnload()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "mic.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text("晚间轻复盘")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(palette.surfaceSoft, in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(palette.hairline, lineWidth: 0.65)
                            )
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                    } else {
                        Button {
                            guard !isBusy else { return }
                            Haptics.tap()
                            onStartMorningBrief()
                        } label: {
                            HStack(spacing: 5) {
                                if isBusy {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(Color.vermilion)
                                }
                                Text(isBusy ? "整理中…" : "今日晨报")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5.5)
                            .background(palette.surfaceSoft, in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(palette.hairline, lineWidth: 0.65)
                            )
                            .opacity(isBusy ? 0.65 : 1.0)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .disabled(isBusy)
                    }

                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            isPulseDetailExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 3.5) {
                            Text(isPulseDetailExpanded ? "收起" : "详情")
                                .font(.caption.weight(.medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .rotationEffect(.degrees(isPulseDetailExpanded ? 180 : 0))
                        }
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .background(Color.clear, in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(palette.hairline, lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .accessibilityLabel(isPulseDetailExpanded ? "收起端侧详情" : "展开端侧详情")

                    Spacer(minLength: 4)

                    if bridge.hasAnyAuthorization {
                        Button {
                            Haptics.soft()
                            Task { await bridge.refreshSnapshot() }
                        } label: {
                            HStack(spacing: 4) {
                                if bridge.isRefreshing {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 10, weight: .medium))
                                }
                                Text(bridge.isRefreshing ? "刷新中" : (updatedTimeLabel ?? shortDateLabel))
                                    .font(.caption2.monospacedDigit())
                            }
                            .foregroundStyle(palette.tertiaryInk)
                        }
                        .buttonStyle(.plain)
                        .disabled(bridge.isRefreshing)
                        .accessibilityLabel("刷新本机端侧数据")
                    } else {
                        Text(shortDateLabel)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if isPulseDetailExpanded {
                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 0.6)
                    .padding(.horizontal, 14)

                expandedPulseDetailBody
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
    }

    // MARK: - Expanded 6-Dimension On-Device Read-Only Detail Panel

    private var expandedPulseDetailBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let insight = synthesizedInsight {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("今日精力与节奏")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.secondaryInk)
                        Spacer()
                        Text(insight.usesWatchMetrics ? "7 日趋势合成" : "作息与日程合成")
                            .font(.caption2)
                            .foregroundStyle(palette.tertiaryInk)
                    }

                    Text(verbatim: insight.headline)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(verbatim: insight.suggestion)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }

            compactCalendarLoadBlock
            compactHealthAndRhythmBlock

            if bridge.remindersAccess == .notDetermined {
                compactOptInRow(
                    icon: "checklist",
                    title: "接入 Apple 提醒事项（本机只读同步待办）",
                    busy: requestingReminders
                ) {
                    guard !requestingReminders else { return }
                    Haptics.tap()
                    requestingReminders = true
                    Task {
                        await bridge.requestRemindersAccess()
                        requestingReminders = false
                    }
                }
            }

            let birthdays = upcomingBirthdays
            if !birthdays.isEmpty {
                compactBirthdaysBlock(birthdays)
            }

            let lifeSignals = recentLifeSignals
            if !lifeSignals.isEmpty {
                compactLifeSignalsBlock(lifeSignals)
            }

            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    if isEveningWindow {
                        guard !isBusy else { return }
                        onStartMorningBrief()
                    } else {
                        onStartEveningUnload()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isEveningWindow ? "sparkles" : "mic")
                            .font(.system(size: 11, weight: .medium))
                        Text(isEveningWindow ? "今日晨报" : "晚间语音卸载")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(palette.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(palette.surfaceSoft, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .disabled(isEveningWindow && isBusy)

                Spacer()

                Button {
                    Haptics.tap()
                    onOpenCapabilities()
                } label: {
                    HStack(spacing: 4) {
                        Text("端侧能力与作息")
                            .font(.caption.weight(.medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(palette.secondaryInk)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private var compactCalendarLoadBlock: some View {
        switch bridge.calendarAccess {
        case .authorized:
            let todayEvents = bridge.snapshot?.todayEvents ?? []
            let tomorrowEvents = bridge.snapshot?.tomorrowEvents ?? []
            let load = bridge.snapshot?.scheduleLoad

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.vermilion)
                    Text("日程负荷")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer()
                    Text(todayEvents.isEmpty ? "今日无会" : "今日 \(todayEvents.count) 场")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                }

                if let load, (load.meetingMinutesToday > 0 || load.longestFreeBlockLabel != nil) {
                    VStack(alignment: .leading, spacing: 4) {
                        if load.meetingMinutesToday > 0 {
                            HStack(spacing: 5) {
                                Text("会议 \(load.meetingDurationLabel)")
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(palette.ink.opacity(0.88))
                                if load.backToBackCount > 0 {
                                    Text("· \(load.backToBackCount) 组连续衔接")
                                        .font(.caption)
                                        .foregroundStyle(Color.amberWarm)
                                }
                            }
                        }
                        if let freeBlock = load.longestFreeBlockLabel, !freeBlock.isEmpty {
                            Text("最长空闲 \(freeBlock)")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(Color.jade)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surfaceSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                if !todayEvents.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(todayEvents.prefix(4)) { event in
                            HStack(spacing: 8) {
                                Text(event.timeLabel)
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(Color.vermilion.opacity(0.9))
                                    .frame(minWidth: 68, alignment: .leading)
                                Text(verbatim: event.title)
                                    .font(.caption)
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                } else if !tomorrowEvents.isEmpty {
                    HStack(spacing: 6) {
                        Text("明日")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(palette.tertiaryInk)
                        Text(verbatim: tomorrowEvents.prefix(2).map(\.title).joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                            .lineLimit(1)
                    }
                }
            }

        case .notDetermined:
            compactOptInRow(
                icon: "calendar",
                title: "接入 Apple 日历（只读负荷与空闲块）",
                busy: requestingCalendar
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
            EmptyView()
        }
    }

    @ViewBuilder
    private var compactHealthAndRhythmBlock: some View {
        let health = bridge.snapshot?.health
        let lateAnchor = rhythm.lastNightLateAnchor()
        let hasWatch = bridge.healthAccess == .authorized && health?.hasWatchGradeMetrics == true
        let tiles = hasWatch
            ? (health.map { watchHealthMetricTiles(for: $0) } ?? [])
            : noWatchMetricTiles(health: health, lateAnchor: lateAnchor)

        if !tiles.isEmpty {
            let columns = [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ]

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: hasWatch ? "heart.text.square" : "moon.stars")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hasWatch ? Color.vermilion : Color.amberWarm)
                    Text(hasWatch ? "健康 7 日趋势" : "作息与步数")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer()
                    Text("仅本机脱敏")
                        .font(.caption2)
                        .foregroundStyle(palette.tertiaryInk)
                }

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(tiles) { tile in
                        metricTileCard(tile)
                    }
                }
            }
        } else if bridge.healthAccess == .notDetermined {
            compactOptInRow(
                icon: "heart.text.square",
                title: "接入 Apple 健康（只读睡眠趋势与步数）",
                busy: requestingHealth
            ) {
                guard !requestingHealth else { return }
                Haptics.tap()
                requestingHealth = true
                Task {
                    await bridge.requestHealthAccess()
                    requestingHealth = false
                }
            }
        }
    }

    private func compactBirthdaysBlock(_ birthdays: [UpcomingBirthdayDigest]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "gift")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.amberWarm)
                Text("近期亲友生日")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                Spacer()
                Text("未来 30 天 · \(birthdays.count) 位")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
            }

            VStack(spacing: 7) {
                ForEach(birthdays.prefix(3)) { item in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: item.displayName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.ink)
                                .lineLimit(1)
                            Text("\(item.isLunar ? "农历" : "公历") \(item.dateLabel) · \(item.relativeDayLabel)")
                                .font(.caption2)
                                .foregroundStyle(item.daysUntil <= 2 ? Color.vermilion : palette.secondaryInk)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            guard !isBusy else { return }
                            Haptics.tap()
                            onDraftBirthdayWish(item)
                        } label: {
                            Text("拟祝福草稿")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.vermilion)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(palette.vermilionWash, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
                        .disabled(isBusy)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7.5)
                    .background(palette.surfaceSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
        }
    }

    private func compactLifeSignalsBlock(_ signals: [LifeSignal]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(slateAccent)
                Text("作息锚点")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                Spacer()
                Text("目标 \(rhythm.schedule.bedtimeLabel)–\(rhythm.schedule.wakeLabel)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
            }

            VStack(alignment: .leading, spacing: 5) {
                ForEach(signals) { signal in
                    let isLate = rhythm.isLateNight(signal)
                    HStack(spacing: 7) {
                        Circle()
                            .fill(isLate ? Color.amberWarm : slateAccent)
                            .frame(width: 5.5, height: 5.5)
                        Text(signal.timeLabel)
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(palette.secondaryInk)
                        Text(verbatim: signal.label)
                            .font(.caption)
                            .foregroundStyle(palette.ink.opacity(0.88))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if isLate {
                            Text("晚于就寝")
                                .font(.caption2)
                                .foregroundStyle(Color.amberWarm)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(palette.surfaceSoft.opacity(0.60), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }

    private func compactOptInRow(
        icon: String,
        title: String,
        busy: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(palette.secondaryInk)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
                Spacer()
                if busy {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Text("开启")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(palette.surface, in: Capsule())
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8.5)
            .background(palette.surfaceSoft.opacity(0.70), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    // MARK: - 3A. 待审阅 Section (Awaiting Review — Human Confirmation Only)

    private func reviewTasksSection(
        _ items: [UltronTask],
        docsByTaskID: [UUID: [UltronDocument]]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            collapsibleSectionHeader(
                title: "待审阅",
                count: items.count,
                isExpanded: isReviewExpanded,
                accentColor: .amberWarm
            ) {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    isReviewExpanded.toggle()
                }
            }

            if isReviewExpanded {
                LazyVStack(spacing: 8) {
                    ForEach(items) { task in
                        let linkedDocs = docsByTaskID[task.id] ?? []
                        VStack(alignment: .leading, spacing: 6) {
                            DuetSwipeableTaskRow(
                                palette: palette,
                                reduceMotion: reduceMotion,
                                onComplete: { completeTask(task) },
                                onTap: {
                                    Haptics.tap()
                                    selectedTaskForDetail = task
                                }
                            ) {
                                reviewTaskRowContent(task)
                            }
                            .contextMenu {
                                taskContextMenu(for: task)
                            }

                            ForEach(linkedDocs) { doc in
                                linkedDocumentBranchCard(doc, taskID: task.id)
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func reviewTaskRowContent(_ task: UltronTask) -> some View {
        let promptTag = Self.reviewPromptBadge(for: task)
        let summaryText = task.trimmedNote ?? task.sourceLinePreview
        let isCompleting = completingTaskIDs.contains(task.id)

        return HStack(alignment: .top, spacing: 11) {
            Button {
                confirmCompleteTaskWithCheckmark(task)
            } label: {
                ZStack {
                    if isCompleting {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(duetEmerald)
                            .transition(.scale(scale: 0.70).combined(with: .opacity))
                    } else {
                        Circle()
                            .stroke(Color.amberWarm.opacity(0.20), lineWidth: 2.0)
                        Circle()
                            .trim(from: 0.08, to: 0.62)
                            .stroke(
                                Color.amberWarm,
                                style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                    }
                }
                .frame(width: 19, height: 19)
                .scaleEffect(isCompleting && !reduceMotion ? 1.14 : 1.0)
                .animation(UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion), value: isCompleting)
                .padding(.top, 2)
                .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .disabled(isCompleting)
            .accessibilityLabel("确认完成「\(task.trimmedTitle)」")

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: task.trimmedTitle)
                        .font(.subheadline.weight(.semibold))
                        .strikethrough(isCompleting, color: palette.tertiaryInk.opacity(0.75))
                        .foregroundStyle(isCompleting ? palette.tertiaryInk : palette.ink)
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    Text(Self.formatTaskRelativeTime(task.updatedAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    Text(promptTag)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isCompleting ? duetEmerald : Color.amberWarm)
                        .lineLimit(1)

                    if let summaryText, !summaryText.isEmpty {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                        Text(verbatim: summaryText)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else if selectedChannelID == nil,
                              let ch = task.channelName, !ch.isEmpty {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                        Text(verbatim: "#\(ch)")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                            .lineLimit(1)
                    }
                }
            }

            HStack(spacing: 6) {
                Button {
                    confirmCompleteTaskWithCheckmark(task)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                        Text("确认")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(isCompleting ? Color.white : duetEmerald)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(isCompleting ? duetEmerald : duetEmeraldWash, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(duetEmerald.opacity(palette.isDark ? 0.34 : 0.24), lineWidth: 0.65)
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .disabled(isCompleting)
                .accessibilityLabel("打勾确认完成「\(task.trimmedTitle)」")

                if let sessionID = task.channelID, !sessionID.isEmpty, let onJumpToSession {
                    Button {
                        Haptics.tap()
                        onJumpToSession(sessionID)
                    } label: {
                        Image(systemName: "arrow.up.forward")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(palette.tertiaryInk)
                            .frame(width: 26, height: 26)
                            .background(palette.surfaceSoft, in: Circle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.92))
                    .accessibilityLabel("回到原对话")
                }
            }
            .padding(.top, 1)
        }
        .opacity(isCompleting ? 0.78 : 1.0)
    }

    // MARK: - 3B. 重要任务 Section (Local Tasks + Read-Only Synced Apple Reminders)

    private func importantTasksSection(
        localTasks: [UltronTask],
        reminders: [ReminderDigest],
        docsByTaskID: [UUID: [UltronDocument]]
    ) -> some View {
        let totalCount = localTasks.count + reminders.count
        let referenceDate = bridge.snapshot?.updatedAt ?? Date()
        let visibleReminders = showAllReminders ? reminders : Array(reminders.prefix(8))

        return VStack(alignment: .leading, spacing: 8) {
            collapsibleSectionHeader(
                title: "重要任务",
                count: totalCount,
                isExpanded: isImportantExpanded,
                accentColor: nil
            ) {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    isImportantExpanded.toggle()
                }
            }

            if isImportantExpanded {
                LazyVStack(spacing: 8) {
                    ForEach(localTasks) { task in
                        let linkedDocs = docsByTaskID[task.id] ?? []
                        VStack(alignment: .leading, spacing: 6) {
                            DuetSwipeableTaskRow(
                                palette: palette,
                                reduceMotion: reduceMotion,
                                onComplete: { completeTask(task) },
                                onTap: {
                                    Haptics.tap()
                                    selectedTaskForDetail = task
                                }
                            ) {
                                importantTaskRowContent(task)
                            }
                            .contextMenu {
                                taskContextMenu(for: task)
                            }

                            ForEach(linkedDocs) { doc in
                                linkedDocumentBranchCard(doc, taskID: task.id)
                            }
                        }
                    }

                    ForEach(visibleReminders) { reminder in
                        appleReminderRow(reminder, referenceDate: referenceDate)
                    }

                    if reminders.count > 8 {
                        Button {
                            Haptics.soft()
                            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                showAllReminders.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(showAllReminders ? "收起部分 Apple 提醒" : "展开其余 \(reminders.count - 8) 条 Apple 提醒")
                                    .font(.caption.weight(.medium))
                                Image(systemName: showAllReminders ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .foregroundStyle(palette.secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.top, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private func linkedDocumentBranchCard(_ doc: UltronDocument, taskID: UUID) -> some View {
        let zoomID = "today-\(taskID.uuidString)-\(doc.id.uuidString)"
        let card = InlineDocumentPreviewCard(
            document: doc,
            palette: palette,
            showBranchLine: true
        ) {
            onOpenDocument?(doc, zoomNamespace != nil ? zoomID : nil)
        }
        if let zoomNamespace {
            card.ultronZoomSource(id: zoomID, in: zoomNamespace, cornerRadius: 15)
        } else {
            card
        }
    }

    private func importantTaskRowContent(_ task: UltronTask) -> some View {
        let showChannel = selectedChannelID == nil && task.channelName?.isEmpty == false
        let isCompleting = completingTaskIDs.contains(task.id)

        return HStack(alignment: .top, spacing: 12) {
            Button {
                confirmCompleteTaskWithCheckmark(task)
            } label: {
                ZStack {
                    if isCompleting {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 19.5, weight: .semibold))
                            .foregroundStyle(duetEmerald)
                            .transition(.scale(scale: 0.70).combined(with: .opacity))
                    } else {
                        Circle()
                            .stroke(
                                task.isStarred ? Color.amberWarm.opacity(0.75) : palette.tertiaryInk.opacity(0.45),
                                lineWidth: 1.45
                            )
                        if task.isStarred {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Color.amberWarm)
                        }
                    }
                }
                .frame(width: 19, height: 19)
                .scaleEffect(isCompleting && !reduceMotion ? 1.14 : 1.0)
                .animation(UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion), value: isCompleting)
                .padding(.top, 2)
                .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .disabled(isCompleting)
            .accessibilityLabel("标记「\(task.trimmedTitle)」为完成")

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: task.trimmedTitle)
                        .font(.subheadline.weight(.medium))
                        .strikethrough(isCompleting, color: palette.tertiaryInk.opacity(0.75))
                        .foregroundStyle(isCompleting ? palette.tertiaryInk : palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 4)

                    Text(Self.formatTaskRelativeTime(task.updatedAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                }

                if task.dueLabel != nil || showChannel || task.trimmedNote != nil {
                    HStack(spacing: 6) {
                        if let due = task.dueLabel, !due.isEmpty {
                            Text(verbatim: due)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.vermilion.opacity(0.92))
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(palette.vermilionWash, in: Capsule())
                        }

                        if showChannel, let ch = task.channelName, !ch.isEmpty {
                            Text(verbatim: "#\(ch)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.secondaryInk)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(palette.surfaceSoft, in: Capsule())
                        }

                        if let note = task.trimmedNote {
                            Text(verbatim: note)
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                }
            }
        }
        .opacity(isCompleting ? 0.78 : 1.0)
    }

    private func appleReminderRow(_ item: ReminderDigest, referenceDate: Date) -> some View {
        let dueText = item.dueLabel(relativeTo: referenceDate)
        let isOverdue = dueText?.hasPrefix("已过期") == true

        return Button {
            Haptics.tap()
            selectedReminderForDetail = item
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(item.isHighPriority ? Color.vermilion : palette.tertiaryInk.opacity(0.55))
                        .frame(width: 7, height: 7)
                }
                .frame(width: 18, height: 18)
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3.5) {
                    Text(verbatim: item.title)
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let dueText {
                        Text(dueText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(isOverdue ? Color.amberWarm : palette.tertiaryInk)
                    }
                }

                Spacer(minLength: 6)

                Text("Apple 提醒")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3)
                    .background(palette.surfaceSoft, in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12.5)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.65)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.985))
    }

    // MARK: - 3C. Healing Calm Empty State ("一切平静")

    private var calmEmptyStateCard: some View {
        let isSearching = !trimmedSearchQuery.isEmpty
        let isFiltered = selectedChannelID != nil || taskFilter != .all

        return VStack(spacing: 10) {
            if isSearching {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.bottom, 2)

                Text("未找到相关任务")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink.opacity(0.88))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(duetEmerald.opacity(0.90))
                    Text("一切平静")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink.opacity(0.90))
                }
            }

            Text(
                isSearching
                    ? "没有与「\(trimmedSearchQuery)」匹配的事项"
                    : "目前没有需要处理的事项"
            )
            .font(.caption)
            .foregroundStyle(palette.secondaryInk)
            .multilineTextAlignment(.center)

            if isSearching {
                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        searchQuery = ""
                    }
                } label: {
                    Text("清空搜索")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.surfaceSoft, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .padding(.top, 4)
            } else if isFiltered {
                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        selectedChannelID = nil
                        taskFilter = .all
                    }
                } label: {
                    Text("查看全部频道任务")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(palette.surfaceSoft, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 40)
        .background(
            palette.surface.opacity(palette.isDark ? 0.35 : 0.45),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    palette.tertiaryInk.opacity(palette.isDark ? 0.32 : 0.28),
                    style: StrokeStyle(lineWidth: 1.0, dash: [5.5, 5.0])
                )
        )
    }

    // MARK: - 3D. 已解决 Section (Collapsed by Default, Supports Restore)

    private func resolvedTasksSection(_ items: [UltronTask]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    isResolvedExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text("已解决")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(palette.secondaryInk)
                    Text("· \(items.count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .contentTransition(.numericText(value: Double(items.count)))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(isResolvedExpanded ? 90 : 0))
                    Spacer()
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isResolvedExpanded {
                LazyVStack(spacing: 7) {
                    ForEach(items) { task in
                        HStack(alignment: .center, spacing: 11) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(Color.jade.opacity(0.68))

                            Button {
                                Haptics.tap()
                                selectedTaskForDetail = task
                            } label: {
                                VStack(alignment: .leading, spacing: 2.5) {
                                    Text(verbatim: task.trimmedTitle)
                                        .font(.subheadline)
                                        .strikethrough(true, color: palette.tertiaryInk.opacity(0.65))
                                        .foregroundStyle(palette.secondaryInk)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)

                                    if let resolvedAt = task.resolvedAt {
                                        Text("完成于 \(Self.formatTaskRelativeTime(resolvedAt))")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(palette.tertiaryInk)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                Haptics.soft()
                                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                    observedTasks.restoreStatus(task.id, to: .active)
                                }
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text("恢复为未完成")
                                        .font(.caption2.weight(.medium))
                                }
                                .foregroundStyle(palette.secondaryInk)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(palette.surfaceSoft, in: Capsule())
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.95))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(
                            palette.surface.opacity(palette.isDark ? 0.65 : 0.78),
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.6)
                        )
                        .contextMenu {
                            Button {
                                Haptics.soft()
                                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                    observedTasks.restoreStatus(task.id, to: .active)
                                }
                            } label: {
                                Label("恢复为未完成", systemImage: "arrow.uturn.backward")
                            }
                            Button(role: .destructive) {
                                Haptics.warning()
                                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                    observedTasks.remove(task.id)
                                }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - Section Header, Context Menu, Completion & Local Undo Fallback

    private func collapsibleSectionHeader(
        title: String,
        count: Int,
        isExpanded: Bool,
        accentColor: Color?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let accentColor {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                Text("· \(count)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
                    .contentTransition(.numericText(value: Double(count)))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(palette.tertiaryInk)
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
                Spacer()
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func taskContextMenu(for task: UltronTask) -> some View {
        if let onDispatchTaskToUltron {
            Button {
                Haptics.tap()
                onDispatchTaskToUltron(task)
            } label: {
                Label("交给 Ultron 处理", systemImage: "sparkles")
            }
        }

        if let sessionID = task.channelID, !sessionID.isEmpty, let onJumpToSession {
            Button {
                Haptics.tap()
                onJumpToSession(sessionID)
            } label: {
                Label("回到原对话", systemImage: "arrow.up.forward")
            }
        }

        Button {
            Haptics.soft()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                observedTasks.toggleStar(task.id)
            }
        } label: {
            Label(task.isStarred ? "取消标星" : "标星置顶", systemImage: task.isStarred ? "star.slash" : "star")
        }

        Button {
            completeTask(task)
        } label: {
            Label("标记为完成", systemImage: "checkmark.circle")
        }

        Divider()

        Button(role: .destructive) {
            Haptics.warning()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                observedTasks.remove(task.id)
            }
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    private func confirmCompleteTaskWithCheckmark(_ task: UltronTask) {
        guard !completingTaskIDs.contains(task.id),
              let liveTask = observedTasks.tasks.first(where: { $0.id == task.id }),
              liveTask.status != .resolved else { return }
        let taskID = liveTask.id
        Haptics.success()
        if reduceMotion {
            finalizeTaskCompletion(taskID: taskID, hapticAlreadyFired: true)
            return
        }
        UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
            completingTaskIDs.insert(taskID)
        }
        completionDelayTasks[taskID]?.cancel()
        completionDelayTasks[taskID] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            completionDelayTasks.removeValue(forKey: taskID)
            guard completingTaskIDs.remove(taskID) != nil else { return }
            finalizeTaskCompletion(taskID: taskID, hapticAlreadyFired: true)
        }
    }

    private func flushPendingTaskCompletions() {
        let pendingIDs = Array(completingTaskIDs)
        for pending in completionDelayTasks.values {
            pending.cancel()
        }
        completionDelayTasks.removeAll()
        completingTaskIDs.removeAll()
        for id in pendingIDs {
            finalizeTaskCompletion(taskID: id, hapticAlreadyFired: true)
        }
    }

    private func completeTask(_ task: UltronTask) {
        completionDelayTasks.removeValue(forKey: task.id)?.cancel()
        completingTaskIDs.remove(task.id)
        finalizeTaskCompletion(taskID: task.id, hapticAlreadyFired: false)
    }

    private func finalizeTaskCompletion(taskID: UUID, hapticAlreadyFired: Bool) {
        guard let liveTask = observedTasks.tasks.first(where: { $0.id == taskID }),
              liveTask.status != .resolved else {
            return
        }
        if !hapticAlreadyFired {
            Haptics.success()
        }
        let oldStatus: UltronTaskStatus? = UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            observedTasks.markResolved(liveTask.id)
        }
        guard let previousStatus = oldStatus, previousStatus != .resolved else { return }

        if let onTaskCompletedToast {
            var snapshot = liveTask
            snapshot.status = previousStatus
            onTaskCompletedToast(snapshot)
            return
        }

        let title = liveTask.trimmedTitle
        let shortTitle = title.count > 16 ? String(title.prefix(15)) + "…" : title
        let message = "已完成「\(shortTitle)」"
        let undo: () -> Void = {
            Haptics.soft()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                observedTasks.restoreStatus(liveTask.id, to: previousStatus)
            }
        }

        if let onShowToast {
            onShowToast(message, "撤销", undo)
        } else {
            presentLocalUndoToast(message: message, undo: undo)
        }
    }

    private func presentLocalUndoToast(message: String, undo: @escaping () -> Void) {
        localToastDismissTask?.cancel()
        let toast = LocalUndoToast(message: message, undoAction: undo)
        UltronMotion.perform(UltronMotion.toast, reduceMotion: reduceMotion) {
            localUndoToast = toast
        }
        localToastDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, localUndoToast?.id == toast.id else { return }
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                localUndoToast = nil
            }
        }
    }

    private func localUndoBanner(_ toast: LocalUndoToast) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.jade)
            Text(toast.message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            Button("撤销") {
                localToastDismissTask?.cancel()
                toast.undoAction()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    localUndoToast = nil
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color.vermilion)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(palette.surface, in: Capsule())
        .overlay(
            Capsule()
                .stroke(palette.hairline, lineWidth: 0.7)
        )
        .shadow(color: palette.shadow, radius: 10, x: 0, y: 4)
    }

    // MARK: - Health Metric Tile Helpers

    private struct HealthMetricTile: Identifiable {
        let id: String
        let label: String
        let value: String
        let unit: String
        let detail: String?
        let icon: String
        let accent: Color
    }

    private func metricTileCard(_ tile: HealthMetricTile) -> some View {
        VStack(alignment: .leading, spacing: 4.5) {
            HStack(spacing: 4.5) {
                Image(systemName: tile.icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tile.accent)
                Text(tile.label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(tile.value)
                    .font(.headline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(tile.unit)
                    .font(.caption2)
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
        .padding(.horizontal, 11)
        .padding(.vertical, 9.5)
        .background(palette.surfaceSoft.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
        }

        return tiles
    }

    private func noWatchMetricTiles(
        health: HealthDigest?,
        lateAnchor: (timestamp: Date, minutesPastBedtime: Int, label: String)?
    ) -> [HealthMetricTile] {
        var tiles: [HealthMetricTile] = []

        if let anchor = lateAnchor {
            let detail = anchor.minutesPastBedtime >= 10
                ? "较目标晚 \(Self.formatCompactMinutes(anchor.minutesPastBedtime))"
                : anchor.label
            tiles.append(
                HealthMetricTile(
                    id: "late-anchor",
                    label: "昨夜作息锚点",
                    value: Self.formatHourMinute(anchor.timestamp),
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

        if tiles.count < 2 && (lateAnchor != nil || health?.todaySteps != nil || !rhythm.effectiveSignals.isEmpty) {
            tiles.append(
                HealthMetricTile(
                    id: "bedtime-target",
                    label: "目标就寝",
                    value: rhythm.schedule.bedtimeLabel,
                    unit: "熄屏",
                    detail: "起床 \(rhythm.schedule.wakeLabel)",
                    icon: "bed.double.fill",
                    accent: slateAccent
                )
            )
        }

        return tiles
    }

    // MARK: - Formatting & Time Helpers

    private static func filterMenuTitle(for kind: TaskFilterKind) -> String {
        switch kind {
        case .all: return "全部"
        case .important: return "重要任务"
        case .awaitingReview: return "待审阅"
        }
    }

    private static func reviewPromptBadge(for task: UltronTask) -> String {
        let joined = [task.title, task.note ?? "", task.sourceLinePreview ?? ""].joined(separator: " ")
        if joined.contains("输入") || joined.contains("补充") || joined.contains("澄清") || joined.contains("?") || joined.contains("？") {
            return "需要您输入"
        }
        return "待您确认"
    }

    private static func compactFreeBlockPhrase(_ label: String) -> String {
        if let open = label.firstIndex(of: "（"),
           let close = label[label.index(after: open)...].firstIndex(of: "）") {
            let rawDuration = String(label[label.index(after: open)..<close])
                .replacingOccurrences(of: " 小时", with: "h")
                .replacingOccurrences(of: "小时", with: "h")
                .replacingOccurrences(of: " 分钟", with: "m")
                .replacingOccurrences(of: "分钟", with: "m")
                .replacingOccurrences(of: " 分", with: "m")
                .replacingOccurrences(of: " ", with: "")
            if !rawDuration.isEmpty {
                return "今日 \(rawDuration) 完整空档"
            }
        }
        return "空档 \(label)"
    }

    private static func isWithinEveningWindow(
        schedule: SleepSchedule,
        now: Date,
        calendar: Calendar = .current
    ) -> Bool {
        if schedule.isWithinLateNightWindow(now, calendar: calendar) {
            return true
        }
        let comps = calendar.dateComponents([.hour, .minute], from: now)
        guard let hour = comps.hour, let minute = comps.minute else { return false }
        let currentMinutes = hour * 60 + minute
        let bedtime = ((schedule.bedtimeMinutes % 1440) + 1440) % 1440
        guard bedtime >= 18 * 60 || bedtime < 5 * 60 else { return false }
        let eveningStart = (bedtime - 120 + 1440) % 1440
        if eveningStart < bedtime {
            return currentMinutes >= eveningStart && currentMinutes < bedtime
        } else {
            return currentMinutes >= eveningStart || currentMinutes < bedtime
        }
    }

    private static let taskMonthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static let hourMinuteFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static func formatTaskRelativeTime(
        _ date: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed >= 0 && elapsed < 60 {
            return "刚刚"
        }
        if elapsed >= 60 && elapsed < 3600 {
            let mins = max(1, Int(elapsed / 60))
            return "\(mins)分钟"
        }
        if calendar.isDateInToday(date) {
            return "今天 \(formatHourMinute(date))"
        }
        if calendar.isDateInYesterday(date) {
            return "昨天 \(formatHourMinute(date))"
        }
        return taskMonthDayFormatter.string(from: date)
    }

    private static func formatHourMinute(_ date: Date) -> String {
        hourMinuteFormatter.string(from: date)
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

// MARK: - Claude Duet Right-Swipe-to-Complete Interactive Teaching Row

private struct DuetSwipeableTaskRow<Content: View>: View {
    private struct SwipeGestureData: Equatable {
        var isActive: Bool = false
        var offset: CGFloat = 0
        var isHorizontal: Bool? = nil
    }

    let palette: UltronPalette
    let reduceMotion: Bool
    let onComplete: () -> Void
    let onTap: () -> Void
    @ViewBuilder let content: () -> Content

    @GestureState private var gestureData = SwipeGestureData()
    @State private var swipeIntentHorizontal: Bool? = nil
    @State private var crossedThreshold = false

    private let completeThreshold: CGFloat = 92

    private var dragOffset: CGFloat {
        gestureData.offset
    }

    private var isTeachingVisible: Bool {
        dragOffset > 14
    }

    private var isReadyToComplete: Bool {
        dragOffset >= completeThreshold
    }

    private static func resolveHorizontalIntent(current: Bool?, translation: CGSize) -> Bool? {
        if let current { return current }
        let dx = translation.width
        let dy = translation.height
        if abs(dx) > abs(dy) * 1.25 && dx > 0 {
            return true
        }
        if abs(dy) > abs(dx) || dx < -8 {
            return false
        }
        return nil
    }

    private static func clampedOffset(for dx: CGFloat) -> CGFloat {
        if dx <= 0 {
            return 0
        }
        if dx <= 145 {
            return dx
        }
        return 145 + (dx - 145) * 0.28
    }

    private func resetTransientState() {
        swipeIntentHorizontal = nil
        crossedThreshold = false
    }

    private var mintTrackFill: Color {
        if isReadyToComplete {
            return palette.isDark
                ? Color(red: 0.20, green: 0.48, blue: 0.37)
                : Color(red: 0.20, green: 0.57, blue: 0.43)
        }
        return palette.isDark
            ? Color(red: 0.14, green: 0.31, blue: 0.25)
            : Color(red: 0.85, green: 0.945, blue: 0.895)
    }

    private var mintLabelColor: Color {
        if isReadyToComplete {
            return .white
        }
        return palette.isDark
            ? Color(red: 0.62, green: 0.86, blue: 0.75)
            : Color(red: 0.16, green: 0.47, blue: 0.36)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            if dragOffset > 1 {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12.5, weight: .bold))
                        .scaleEffect(isReadyToComplete ? 1.08 : 0.92)
                    Text("标记为完成")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(mintLabelColor)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(mintTrackFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .opacity(min(1.0, Double(dragOffset / 34.0)))
            }

            Button {
                guard !gestureData.isActive && dragOffset < 4 && swipeIntentHorizontal != true else { return }
                onTap()
            } label: {
                ZStack(alignment: .leading) {
                    content()
                        .opacity(isTeachingVisible ? 0 : 1)

                    if isTeachingVisible {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(isReadyToComplete ? "松手即可标记为完成" : "向右滑动可标记为完成")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(isReadyToComplete ? Color.jade : palette.ink)
                            Text("或向左滑动保持未完成")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(
                            isReadyToComplete ? Color.jade.opacity(0.45) : palette.hairline,
                            lineWidth: isReadyToComplete ? 0.9 : 0.65
                        )
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .offset(x: dragOffset)
            .animation(
                gestureData.isActive
                    ? nil
                    : UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: dragOffset
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .simultaneousGesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .local)
                .updating($gestureData) { value, state, _ in
                    state.isActive = true
                    state.isHorizontal = Self.resolveHorizontalIntent(
                        current: state.isHorizontal,
                        translation: value.translation
                    )
                    guard state.isHorizontal == true else {
                        state.offset = 0
                        return
                    }
                    state.offset = Self.clampedOffset(for: value.translation.width)
                }
                .onChanged { value in
                    let resolved = Self.resolveHorizontalIntent(
                        current: swipeIntentHorizontal,
                        translation: value.translation
                    )
                    swipeIntentHorizontal = resolved
                    guard resolved == true else { return }

                    let clamped = Self.clampedOffset(for: value.translation.width)
                    let nowOver = clamped >= completeThreshold
                    if nowOver != crossedThreshold {
                        crossedThreshold = nowOver
                        if nowOver {
                            Haptics.soft()
                        }
                    }
                }
                .onEnded { value in
                    let wasHorizontal = swipeIntentHorizontal == true
                    resetTransientState()
                    guard wasHorizontal else { return }

                    let endOffset = Self.clampedOffset(for: value.translation.width)
                    let predictedX = value.predictedEndTranslation.width
                    let shouldComplete = endOffset >= completeThreshold
                        || (endOffset >= 58 && predictedX >= 135)

                    if shouldComplete {
                        onComplete()
                    }
                }
        )
        .onChange(of: gestureData.isActive) { _, isActive in
            if !isActive {
                resetTransientState()
            }
        }
        .onDisappear {
            resetTransientState()
        }
    }
}

// MARK: - Task Detail Sheet

struct UltronTaskDetailSheet: View {
    let task: UltronTask
    let channelProfile: ChannelProfile?
    let onDispatchToUltron: ((UltronTask) -> Void)?
    let onJumpToSession: ((String) -> Void)?
    let onToggleStar: () -> Void
    let onMarkResolved: () -> Void
    let onRestore: () -> Void
    let onDelete: () -> Void
    var documents: [UltronDocument] = []
    var onOpenDocument: ((UltronDocument) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var duetEmerald: Color {
        palette.isDark
            ? Color(red: 0.30, green: 0.74, blue: 0.57)
            : Color(red: 0.19, green: 0.56, blue: 0.42)
    }

    private var statusBadgeText: String {
        switch task.status {
        case .awaitingReview: return "待审阅"
        case .active: return "重要任务"
        case .resolved: return "已解决"
        }
    }

    private var statusBadgeColor: Color {
        switch task.status {
        case .awaitingReview: return .amberWarm
        case .active: return palette.secondaryInk
        case .resolved: return .jade
        }
    }

    private static let createdDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private var formattedCreatedDate: String {
        Self.createdDateFormatter.string(from: task.createdAt)
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(statusBadgeText)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(statusBadgeColor)
                                .padding(.horizontal, 8.5)
                                .padding(.vertical, 3.5)
                                .background(
                                    task.status == .awaitingReview
                                        ? palette.amberWash
                                        : (task.status == .resolved ? palette.jadeWash : palette.surfaceSoft),
                                    in: Capsule()
                                )

                            Spacer()

                            if task.status != .resolved {
                                Button {
                                    onToggleStar()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: task.isStarred ? "star.fill" : "star")
                                            .font(.system(size: 12, weight: .semibold))
                                        Text(task.isStarred ? "已标星" : "标星")
                                            .font(.caption.weight(.medium))
                                    }
                                    .foregroundStyle(task.isStarred ? Color.amberWarm : palette.secondaryInk)
                                    .padding(.horizontal, 9.5)
                                    .padding(.vertical, 4.5)
                                    .background(
                                        task.isStarred ? palette.amberWash : palette.surfaceSoft,
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(PressScaleStyle(scale: 0.95))
                            }
                        }

                        Text(verbatim: task.trimmedTitle)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(palette.ink)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)

                        if let note = task.trimmedNote {
                            Text(verbatim: note)
                                .font(.subheadline)
                                .foregroundStyle(palette.secondaryInk)
                                .lineSpacing(3.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        if let snippet = task.sourceLinePreview,
                           !snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           snippet != task.trimmedNote {
                            Text(verbatim: snippet)
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                                .lineSpacing(3)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(palette.codeSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                    }
                    .padding(16)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )

                    VStack(spacing: 0) {
                        detailMetadataRow(label: "关联频道") {
                            HStack(spacing: 6) {
                                if let profile = channelProfile {
                                    ChannelIconBadge(icon: profile.icon, tint: profile.tint, size: 20, isCircular: true)
                                    Text(verbatim: profile.trimmedName.isEmpty ? "关联频道" : profile.trimmedName)
                                        .font(.subheadline)
                                        .foregroundStyle(palette.ink)
                                } else if let name = task.channelName, !name.isEmpty {
                                    Text(verbatim: "#\(name)")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.ink)
                                } else {
                                    Text("未关联频道")
                                        .font(.subheadline)
                                        .foregroundStyle(palette.tertiaryInk)
                                }
                            }
                        }

                        if let due = task.dueLabel, !due.isEmpty {
                            Rectangle()
                                .fill(palette.hairline)
                                .frame(height: 0.6)
                                .padding(.leading, 16)

                            detailMetadataRow(label: "时间提示") {
                                Text(verbatim: due)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Color.vermilion)
                            }
                        }

                        Rectangle()
                            .fill(palette.hairline)
                            .frame(height: 0.6)
                            .padding(.leading, 16)

                        detailMetadataRow(label: "创建时间") {
                            Text(formattedCreatedDate)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(palette.secondaryInk)
                        }
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )

                    if !documents.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 5) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color.vermilion)
                                    .rotationEffect(.degrees(35))
                                Text("关联文档")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.secondaryInk)
                                Text("· \(documents.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.tertiaryInk)
                                Spacer()
                            }
                            .padding(.horizontal, 4)

                            VStack(spacing: 8) {
                                ForEach(documents) { doc in
                                    InlineDocumentPreviewCard(
                                        document: doc,
                                        palette: palette,
                                        showBranchLine: false
                                    ) {
                                        dismiss()
                                        onOpenDocument?(doc)
                                    }
                                }
                            }
                        }
                    }

                    VStack(spacing: 10) {
                        Button {
                            dismiss()
                            if task.status == .resolved {
                                onRestore()
                            } else {
                                onMarkResolved()
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: task.status == .resolved ? "arrow.counterclockwise" : "checkmark.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                Text(task.status == .resolved ? "重新打开" : "确认完成")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(task.status == .resolved ? palette.ink : Color.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(
                                task.status == .resolved ? palette.surface : duetEmerald,
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .stroke(
                                        task.status == .resolved ? palette.hairline : Color.clear,
                                        lineWidth: 0.7
                                    )
                            )
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.98))

                        if let onDispatchToUltron {
                            Button {
                                Haptics.tap()
                                dismiss()
                                onDispatchToUltron(task)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.subheadline.weight(.semibold))
                                    Text("交给 Ultron 处理")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(Color.vermilion)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12.5)
                                .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .stroke(Color.vermilion.opacity(0.24), lineWidth: 0.65)
                                )
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                        }

                        if let sessionID = task.channelID, !sessionID.isEmpty, let onJumpToSession {
                            Button {
                                Haptics.tap()
                                dismiss()
                                onJumpToSession(sessionID)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.up.forward")
                                        .font(.subheadline.weight(.medium))
                                    Text("回到原对话")
                                        .font(.subheadline.weight(.medium))
                                }
                                .foregroundStyle(palette.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12.5)
                                .background(palette.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .stroke(palette.hairline, lineWidth: 0.65)
                                )
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                        }

                        Button(role: .destructive) {
                            dismiss()
                            onDelete()
                        } label: {
                            Text("删除")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.vermilion.opacity(0.92))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
            .ultronScrollEdgeSoft(.vertical)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle("任务详情")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        Haptics.tap()
                        dismiss()
                    }
                    .foregroundStyle(palette.ink)
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
        .presentationDragIndicator(.visible)
        .modifier(CapabilitiesSheetModifier())
    }

    private func detailMetadataRow<Trailing: View>(
        label: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(palette.secondaryInk)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12.5)
    }
}

// MARK: - Read-Only Apple Reminder Detail Sheet

private struct AppleReminderDetailSheet: View {
    let reminder: ReminderDigest
    let referenceDate: Date
    let onDispatchToUltron: ((UltronTask) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    var body: some View {
        let dueText = reminder.dueLabel(relativeTo: referenceDate)

        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("Apple 提醒事项")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.secondaryInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(palette.surfaceSoft, in: Capsule())

                        if reminder.isHighPriority {
                            Text("高优先级")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.vermilion)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(palette.vermilionWash, in: Capsule())
                        }
                    }

                    Text(verbatim: reminder.title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    if let dueText {
                        Text("截止：\(dueText)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(dueText.hasPrefix("已过期") ? Color.amberWarm : palette.secondaryInk)
                    }

                    Text("Ultron 仅在本机只读同步 Apple 提醒事项，不会改写你的系统提醒库；如需勾选完成请前往「提醒事项」App。")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineSpacing(3)
                        .padding(.top, 2)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.65)
                )

                if let onDispatchToUltron {
                    Button {
                        Haptics.tap()
                        let ephemeralTask = UltronTask(
                            title: reminder.title,
                            note: "来自 Apple 提醒事项（本机只读同步）",
                            status: .active,
                            dueLabel: dueText,
                            isStarred: reminder.isHighPriority
                        )
                        dismiss()
                        onDispatchToUltron(ephemeralTask)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.subheadline.weight(.semibold))
                            Text("交给 Ultron 协助梳理")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.vermilion, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle("提醒事项")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") {
                        Haptics.tap()
                        dismiss()
                    }
                    .foregroundStyle(palette.ink)
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.fraction(0.42), .medium])
        #endif
        .presentationDragIndicator(.visible)
        .modifier(CapabilitiesSheetModifier())
    }
}

// MARK: - Memory Hub View / MemoryLedgerView (Dot-Style Chronicle Timeline + Category Ledger)

typealias MemoryLedgerView = MemoryHubView

@MainActor
struct MemoryHubView: View {
    @ObservedObject var memory: MemoryStore
    var addRequestTrigger: Int = 0
    var scrollDisabled: Bool = false
    var onScrollMetricsChange: ((HubScrollMetrics) -> Void)? = nil

    @ObservedObject private var observedRhythm: LifeRhythmStore
    private let hasExternalRhythm: Bool
    private let onAskAboutMemory: ((MemoryEntry) -> Void)?
    @ObservedObject private var cloudSync: CloudSyncEngine
    private let hasCloudSync: Bool
    private let onSyncNow: (() -> Void)?

    private static let fallbackRhythm = LifeRhythmStore(inMemory: true)
    private static let fallbackCloudSync = CloudSyncEngine(inMemory: true)
    private static let relativeSyncFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .full
        return formatter
    }()

    private static let chronicleTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let chronicleMonthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    @MainActor
    private final class DerivedCache {
        struct EntriesSummary {
            let enabledCount: Int
            let categoryCounts: [MemoryCategory: Int]
            let hasRules: Bool
            let activeSnippet: String?
        }

        private var cachedSummaryEntries: [MemoryEntry]?
        private var cachedSummary = EntriesSummary(enabledCount: 0, categoryCounts: [:], hasRules: false, activeSnippet: nil)

        private var cachedFilteredEntriesSource: [MemoryEntry]?
        private var cachedFilteredCategory: MemoryCategory?
        private var cachedFilteredEntries: [MemoryEntry] = []

        private var cachedChronicleEntries: [MemoryEntry]?
        private var cachedChronicleDay: Date?
        private var cachedChronicleSections: [ChronicleSection] = []

        func summary(for memory: MemoryStore) -> EntriesSummary {
            let entries = memory.entries
            if cachedSummaryEntries == entries {
                return cachedSummary
            }
            var enabled = 0
            var counts: [MemoryCategory: Int] = [:]
            var hasRules = false
            for entry in entries {
                let nonEmpty = !entry.trimmedText.isEmpty
                if entry.enabled && nonEmpty {
                    enabled += 1
                }
                counts[entry.category, default: 0] += 1
                if entry.category == .rule && nonEmpty {
                    hasRules = true
                }
            }
            let summary = EntriesSummary(
                enabledCount: enabled,
                categoryCounts: counts,
                hasRules: hasRules,
                activeSnippet: memory.activeContextSnippet()
            )
            cachedSummaryEntries = entries
            cachedSummary = summary
            return summary
        }

        func filteredEntries(for memory: MemoryStore, category: MemoryCategory?) -> [MemoryEntry] {
            let entries = memory.entries
            if cachedFilteredEntriesSource == entries && cachedFilteredCategory == category {
                return cachedFilteredEntries
            }
            let value = memory.entries(in: category)
            cachedFilteredEntriesSource = entries
            cachedFilteredCategory = category
            cachedFilteredEntries = value
            return value
        }

        func chronicleSections(for memory: MemoryStore, now: Date = Date(), calendar: Calendar = .current) -> [ChronicleSection] {
            let entries = memory.entries
            let day = calendar.startOfDay(for: now)
            if cachedChronicleEntries == entries && cachedChronicleDay == day {
                return cachedChronicleSections
            }
            let value = memory.chronicleSections(relativeTo: now, calendar: calendar)
            cachedChronicleEntries = entries
            cachedChronicleDay = day
            cachedChronicleSections = value
            return value
        }
    }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var displayMode: MemoryDisplayMode
    @State private var selectedCategory: MemoryCategory? = nil
    @State private var editorMode: MemoryEditorMode? = nil
    @State private var showSnippetPreview = false
    @State private var expandedProvenanceIDs: Set<UUID> = []
    @State private var derivedCache = DerivedCache()

    init(
        memory: MemoryStore,
        addRequestTrigger: Int = 0,
        scrollDisabled: Bool = false,
        onScrollMetricsChange: ((HubScrollMetrics) -> Void)? = nil,
        lifeRhythm: LifeRhythmStore? = nil,
        onAskAboutMemory: ((MemoryEntry) -> Void)? = nil,
        initialDisplayMode: MemoryDisplayMode = .chronicle,
        cloudSync: CloudSyncEngine? = nil,
        onSyncNow: (() -> Void)? = nil
    ) {
        self.memory = memory
        self.addRequestTrigger = addRequestTrigger
        self.scrollDisabled = scrollDisabled
        self.onScrollMetricsChange = onScrollMetricsChange
        self._observedRhythm = ObservedObject(wrappedValue: lifeRhythm ?? Self.fallbackRhythm)
        self.hasExternalRhythm = lifeRhythm != nil
        self.onAskAboutMemory = onAskAboutMemory
        self._displayMode = State(initialValue: initialDisplayMode)
        self._cloudSync = ObservedObject(wrappedValue: cloudSync ?? Self.fallbackCloudSync)
        self.hasCloudSync = cloudSync != nil
        self.onSyncNow = onSyncNow
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var thisWeekRhythmCue: String? {
        guard hasExternalRhythm || !observedRhythm.effectiveSignals.isEmpty else { return nil }
        if let summary = observedRhythm.todaySummaryLine(), !summary.isEmpty {
            return summary
        }
        let recent = observedRhythm.recentSignals(limit: 2)
        guard !recent.isEmpty else { return nil }
        return recent.map(\.compactDescription).joined(separator: " · ")
    }

    var body: some View {
        let summary = derivedCache.summary(for: memory)

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                mastheadSection(enabledCount: summary.enabledCount)
                if hasCloudSync {
                    cloudSyncCard
                }
                monochromeModeSegment

                if displayMode == .chronicle {
                    chronicleContent(sections: derivedCache.chronicleSections(for: memory))
                        .transition(.opacity)
                } else {
                    categoryContent(
                        summary: summary,
                        filteredEntries: derivedCache.filteredEntries(for: memory, category: selectedCategory)
                    )
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 108)
            .frame(maxWidth: .infinity)
        }
        .scrollDisabled(scrollDisabled)
        .ultronScrollEdgeSoft(.vertical)
        .modifier(HubScrollTrackerModifier(onMetricsChange: onScrollMetricsChange))
        .background(palette.paper.ignoresSafeArea())
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: displayMode)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: selectedCategory)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: memory.entries)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: showSnippetPreview)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: expandedProvenanceIDs)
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

    // MARK: - Masthead & Minimalist Monochrome Mode Switch

    private func mastheadSection(enabledCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "lock.icloud")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.vermilion)
                    Text("跨设备同步")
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
                Text("记忆与规则")
                    .font(.system(size: 30, weight: .semibold, design: .serif))
                    .foregroundStyle(palette.ink)

                Spacer()

                Button {
                    Haptics.tap()
                    editorMode = .create(defaultCategory: selectedCategory ?? .style)
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("添加")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 12.5)
                    .padding(.vertical, 7)
                    .background(palette.surface, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.7)
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .accessibilityLabel("新增个人记忆或规则")
            }

            Text("所有记忆与行为规则都会跨设备同步，可随时追溯来源、逐条开关或撤销。")
                .font(.footnote)
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }

    // MARK: - VPS Cloud Sync Status Card

    private var isCloudSyncing: Bool {
        cloudSync.status == .syncing
    }

    private var cloudSyncIcon: String {
        switch cloudSync.status {
        case .idle: return cloudSync.hasPendingChanges ? "icloud.and.arrow.up" : "icloud"
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .synced: return cloudSync.hasPendingChanges ? "icloud.and.arrow.up" : "checkmark.icloud"
        case .offline: return "icloud.slash"
        }
    }

    private var cloudSyncTint: Color {
        switch cloudSync.status {
        case .idle: return cloudSync.hasPendingChanges ? Color.amberWarm : palette.secondaryInk
        case .syncing: return palette.secondaryInk
        case .synced: return cloudSync.hasPendingChanges ? Color.amberWarm : Color.jade
        case .offline: return Color.amberWarm
        }
    }

    private var cloudSyncWash: Color {
        switch cloudSync.status {
        case .idle: return cloudSync.hasPendingChanges ? palette.amberWash : palette.surfaceSoft
        case .syncing: return palette.surfaceSoft
        case .synced: return cloudSync.hasPendingChanges ? palette.amberWash : palette.jadeWash
        case .offline: return palette.amberWash
        }
    }

    private var cloudSyncTitle: String {
        if case .synced = cloudSync.status, cloudSync.hasPendingChanges {
            return "等待同步"
        }
        return cloudSync.statusSummary
    }

    private var cloudSyncSubtitle: String {
        switch cloudSync.status {
        case .synced where !cloudSync.hasPendingChanges:
            return "已同步至 VPS · 每日加密备份至 Google Drive"
        case .syncing:
            return "正在同步至私网 VPS · 每日加密备份至 Google Drive"
        case .offline:
            return "离线暂存，连网后自动同步至 VPS · 每日加密备份至 Google Drive"
        case .synced, .idle:
            return "私网 VPS 跨设备同步 · 每日加密备份至 Google Drive"
        }
    }

    private func lastSyncedDescription(now: Date) -> String {
        guard let lastSyncedAt = cloudSync.lastSyncedAt else { return "尚未完成首次同步" }
        if now.timeIntervalSince(lastSyncedAt) < 60 { return "上次同步 · 刚刚" }
        let relative = Self.relativeSyncFormatter.localizedString(for: lastSyncedAt, relativeTo: now)
        return "上次同步 · \(relative)"
    }

    private var cloudSyncCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: cloudSyncIcon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(cloudSyncTint)
                    .symbolEffect(.pulse, options: .repeating, isActive: isCloudSyncing && !reduceMotion)
                    .frame(width: 34, height: 34)
                    .background(cloudSyncWash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentTransition(.symbolEffect(.replace))

                VStack(alignment: .leading, spacing: 3) {
                    Text(cloudSyncTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .contentTransition(.opacity)
                    Text(cloudSyncSubtitle)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button {
                    guard !isCloudSyncing else { return }
                    Haptics.tap()
                    onSyncNow?()
                } label: {
                    HStack(spacing: 5) {
                        if isCloudSyncing {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        Text("立即同步")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(isCloudSyncing ? palette.tertiaryInk : palette.ink)
                    .padding(.horizontal, 11.5)
                    .padding(.vertical, 7)
                    .background(palette.surfaceSoft, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.7)
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .disabled(isCloudSyncing || onSyncNow == nil)
                .accessibilityLabel(isCloudSyncing ? "正在同步" : "立即同步至 VPS")
            }

            TimelineView(.periodic(from: .now, by: 60)) { context in
                HStack(spacing: 5) {
                    Image(systemName: "clock")
                        .font(.system(size: 10, weight: .medium))
                    Text(lastSyncedDescription(now: context.date))
                        .font(.caption2.weight(.medium).monospacedDigit())
                    if cloudSync.revision > 0 {
                        Text("· 版本 \(cloudSync.revision)")
                            .font(.caption2.monospacedDigit())
                    }
                }
                .foregroundStyle(palette.tertiaryInk)
            }

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.6)

            Text("所有频道、任务、记忆、规则与语气设置都会跨设备同步至私网 VPS 并写入 Hermes USER.md，并由 VPS 每日加密备份至 Google Drive。")
                .font(.footnote)
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: cloudSync.status)
        .accessibilityElement(children: .contain)
    }

    private var monochromeModeSegment: some View {
        HStack(spacing: 4) {
            ForEach(MemoryDisplayMode.allCases) { mode in
                let isSelected = displayMode == mode
                Button {
                    guard displayMode != mode else { return }
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        displayMode = mode
                    }
                } label: {
                    HStack(spacing: 5.5) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        Text(mode.title)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    }
                    .foregroundStyle(isSelected ? palette.ink : palette.secondaryInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(palette.surface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(palette.hairline, lineWidth: 0.6)
                                )
                                .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(3.5)
        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.6)
        )
    }

    // MARK: - Mode 1: Dot-Style Chronicle Timeline

    @ViewBuilder
    private func chronicleContent(sections: [ChronicleSection]) -> some View {
        let rhythmCue = thisWeekRhythmCue

        if sections.isEmpty {
            VStack(spacing: 14) {
                if let rhythmCue {
                    chronicleRhythmBadge(rhythmCue)
                        .padding(.bottom, 4)
                }

                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(palette.tertiaryInk)
                    .frame(width: 50, height: 50)
                    .background(palette.surfaceSoft, in: Circle())

                VStack(spacing: 5) {
                    Text("时间线刚刚开始")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    Text("随对话轻点采纳，或手动写下沟通习惯、作息与边界，这里会慢慢长成你的个人年表。")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryInk)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }

                Button {
                    Haptics.tap()
                    editorMode = .create(defaultCategory: .style)
                } label: {
                    Label("写下第一条记忆", systemImage: "plus")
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
                    .stroke(palette.hairline, lineWidth: 0.65)
            )
        } else {
            let hasThisWeekSection = sections.contains(where: { $0.id == "this-week" })

            VStack(alignment: .leading, spacing: 22) {
                if !hasThisWeekSection, let rhythmCue {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("本周")
                            .font(.system(size: 18, weight: .semibold, design: .serif))
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 2)
                        chronicleRhythmBadge(rhythmCue)
                    }
                }

                ForEach(sections) { section in
                    chronicleSectionView(
                        section,
                        rhythmCue: section.id == "this-week" ? rhythmCue : nil
                    )
                }
            }
        }
    }

    private func chronicleSectionView(_ section: ChronicleSection, rhythmCue: String?) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(section.title)
                    .font(.system(size: 19, weight: .semibold, design: .serif))
                    .foregroundStyle(palette.ink)

                Text("· \(section.entries.count) 条")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
                    .contentTransition(.numericText(value: Double(section.entries.count)))

                Spacer()
            }
            .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 0) {
                if let rhythmCue {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 0) {
                            Circle()
                                .stroke(palette.tertiaryInk.opacity(0.55), lineWidth: 1.2)
                                .background(palette.paper, in: Circle())
                                .frame(width: 7.5, height: 7.5)
                                .padding(.top, 9)

                            Rectangle()
                                .fill(palette.hairline)
                                .frame(width: 1)
                                .frame(minHeight: 16)
                                .padding(.top, 3)
                        }
                        .frame(width: 14)

                        chronicleRhythmBadge(rhythmCue)
                            .padding(.bottom, 10)
                    }
                }

                ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                    let isLast = index == section.entries.count - 1
                    let accent = memoryCategoryAccent(for: entry.category, palette: palette)

                    HStack(alignment: .top, spacing: 12) {
                        VStack(spacing: 0) {
                            ZStack {
                                if entry.enabled {
                                    Circle()
                                        .fill(accent.opacity(palette.isDark ? 0.24 : 0.16))
                                        .frame(width: 13, height: 13)
                                }
                                Circle()
                                    .fill(entry.enabled ? accent : palette.tertiaryInk.opacity(0.42))
                                    .frame(width: 7, height: 7)
                            }
                            .frame(width: 14, height: 14)
                            .padding(.top, 16)

                            if !isLast {
                                Rectangle()
                                    .fill(palette.hairline)
                                    .frame(width: 1)
                                    .frame(maxHeight: .infinity)
                                    .padding(.top, 3)
                            }
                        }
                        .frame(width: 14)

                        chronicleEntryCard(entry)
                            .padding(.bottom, isLast ? 0 : 11)
                    }
                }
            }
        }
    }

    private func chronicleRhythmBadge(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.tertiaryInk)
            Text("生活节律 · \(text)")
                .font(.caption2)
                .foregroundStyle(palette.tertiaryInk)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(palette.surfaceSoft.opacity(0.62), in: Capsule())
    }

    private func chronicleEntryCard(_ entry: MemoryEntry) -> some View {
        let accent = memoryCategoryAccent(for: entry.category, palette: palette)
        let isExpanded = expandedProvenanceIDs.contains(entry.id)
        let provenance = entry.provenance
        let hasProvenance = provenance?.isEmpty == false

        let toggleBinding = Binding<Bool>(
            get: { entry.enabled },
            set: { _ in
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memory.toggle(id: entry.id)
                }
            }
        )

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 4.5) {
                    Image(systemName: entry.category.icon)
                        .font(.system(size: 10, weight: .semibold))
                    Text(entry.category.rawValue)
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(entry.enabled ? accent : palette.tertiaryInk)
                .padding(.horizontal, 7.5)
                .padding(.vertical, 3)
                .background(
                    entry.enabled ? accent.opacity(palette.isDark ? 0.19 : 0.10) : palette.surfaceSoft,
                    in: Capsule()
                )

                Text(Self.formatChronicleDate(entry.updatedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)

                Spacer(minLength: 4)

                Toggle("", isOn: toggleBinding)
                    .labelsHidden()
                    .tint(Color.vermilion)
                    .scaleEffect(0.84, anchor: .trailing)
                    .accessibilityLabel("启用记忆：\(entry.trimmedText)")
            }

            Button {
                Haptics.tap()
                editorMode = .edit(entry)
            } label: {
                Text(entry.trimmedText)
                    .font(.subheadline)
                    .foregroundStyle(entry.enabled ? palette.ink : palette.tertiaryInk)
                    .lineSpacing(3.5)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hasProvenance || onAskAboutMemory != nil {
                HStack(spacing: 8) {
                    if let provenance, !provenance.isEmpty {
                        Button {
                            Haptics.soft()
                            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                if isExpanded {
                                    expandedProvenanceIDs.remove(entry.id)
                                } else {
                                    expandedProvenanceIDs.insert(entry.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 4.5) {
                                Image(systemName: "quote.opening")
                                    .font(.system(size: 9, weight: .semibold))
                                Text(Self.provenanceCapsuleLabel(for: provenance))
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            }
                            .foregroundStyle(palette.secondaryInk)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(palette.surfaceSoft, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                    } else if let onAskAboutMemory {
                        Button {
                            Haptics.tap()
                            onAskAboutMemory(entry)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 9.5, weight: .medium))
                                Text("和 Ultron 回顾")
                                    .font(.caption2.weight(.medium))
                            }
                            .foregroundStyle(palette.secondaryInk)
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                            .background(palette.surfaceSoft.opacity(0.8), in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                    }

                    Spacer(minLength: 4)

                    Button {
                        Haptics.warning()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            memory.remove(id: entry.id)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .regular))
                            .foregroundStyle(palette.tertiaryInk)
                            .padding(5)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除这条记忆")
                }
            }

            if isExpanded, let provenance, !provenance.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    if let snippet = provenance.snippet, !snippet.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("来源语境")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.tertiaryInk)
                            Text("「\(snippet)」")
                                .font(.caption)
                                .foregroundStyle(palette.ink.opacity(0.86))
                                .lineSpacing(3.5)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.codeSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.55)
                        )
                    }

                    if let onAskAboutMemory {
                        Button {
                            Haptics.tap()
                            onAskAboutMemory(entry)
                        } label: {
                            HStack(spacing: 5.5) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.vermilion)
                                Text("和 Ultron 回顾这条记忆")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.ink)
                                Spacer(minLength: 4)
                                Image(systemName: "arrow.up.forward")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(palette.tertiaryInk)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8.5)
                            .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 13)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
        .contextMenu {
            memoryCardContextMenu(for: entry)
        }
    }

    // MARK: - Mode 2: Category Ledger & Rules Management

    private func categoryContent(
        summary: DerivedCache.EntriesSummary,
        filteredEntries: [MemoryEntry]
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let snippet = summary.activeSnippet {
                plaintextPreviewCard(snippet)
            }
            categoryFilterStrip(categoryCounts: summary.categoryCounts)
            entriesSection(filteredEntries: filteredEntries, hasRules: summary.hasRules)
        }
    }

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

    private func categoryFilterStrip(categoryCounts: [MemoryCategory: Int]) -> some View {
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
                        count: categoryCounts[category, default: 0],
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

    @ViewBuilder
    private func entriesSection(filteredEntries: [MemoryEntry], hasRules: Bool) -> some View {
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
                    Text("记下你的沟通习惯、作息规律、行为规则或工作背景，让 Hermes 的每一次回复都更贴合你的节奏。")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryInk)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                }

                Button {
                    Haptics.tap()
                    editorMode = .create(defaultCategory: selectedCategory ?? .style)
                } label: {
                    Label(selectedCategory == .rule ? "添加一条规则" : "添加一条偏好", systemImage: "plus")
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
                    Text(selectedCategory?.rawValue ?? "全部偏好与规则")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Text("· \(filteredEntries.count) 条")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .contentTransition(.numericText(value: Double(filteredEntries.count)))
                    Spacer()
                    if selectedCategory != .rule && !hasRules {
                        Button {
                            Haptics.tap()
                            editorMode = .create(defaultCategory: .rule)
                        } label: {
                            Text("+ 添加规则")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.secondaryInk)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)

                LazyVStack(spacing: 11) {
                    ForEach(filteredEntries) { entry in
                        chronicleEntryCard(entry)
                    }
                }

                Text("轻点卡片可编辑内容或分类，点来源胶囊可回看语境，长按可停用或删除。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
            }
        }
    }

    @ViewBuilder
    private func memoryCardContextMenu(for entry: MemoryEntry) -> some View {
        if let onAskAboutMemory {
            Button {
                Haptics.tap()
                onAskAboutMemory(entry)
            } label: {
                Label("和 Ultron 回顾这条记忆", systemImage: "sparkles")
            }
        }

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

    private func selectCategory(_ category: MemoryCategory?) {
        Haptics.soft()
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            selectedCategory = category
        }
    }

    private static func provenanceCapsuleLabel(for provenance: MemoryProvenance) -> String {
        if let channel = provenance.channelName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !channel.isEmpty {
            return channel.hasPrefix("#") ? "来自 \(channel)" : "来自 #\(channel)"
        }
        return "来自对话记录"
    }

    private static func formatChronicleDate(_ date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) {
            return "今天 \(chronicleTimeFormatter.string(from: date))"
        }
        if calendar.isDateInYesterday(date) {
            return "昨天"
        }
        return chronicleMonthDayFormatter.string(from: date)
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
