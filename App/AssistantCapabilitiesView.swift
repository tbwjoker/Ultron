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
    var onUserDragChange: ((Bool) -> Void)? = nil

    @State private var isUserInteracting = false
    @State private var isDecelerating = false

    private static func bucket(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0 }
        return (value / 8).rounded() * 8
    }

    func body(content: Content) -> some View {
        if onMetricsChange != nil || onUserDragChange != nil {
            if #available(iOS 18.0, macOS 15.0, *) {
                content
                    .onScrollGeometryChange(for: HubScrollMetrics.self) { geo in
                        let rawOffset = geo.contentOffset.y + geo.contentInsets.top
                        return HubScrollMetrics(
                            offsetY: Self.bucket(rawOffset),
                            contentHeight: Self.bucket(geo.contentSize.height),
                            viewportHeight: Self.bucket(geo.containerSize.height)
                        )
                    } action: { previous, next in
                        guard previous != next, let onMetricsChange else { return }
                        if isUserInteracting {
                            onMetricsChange(next)
                            return
                        }
                        if isDecelerating && next.isNearTop {
                            onMetricsChange(next)
                            return
                        }
                        // Ignore non-user layout shifts so dynamic list updates never falsely collapse the dock;
                        // only forward safe non-collapsing transitions (becoming unscrollable or resetting to top).
                        let wasScrollable = max(0, previous.contentHeight - previous.viewportHeight) > 24
                        let isScrollable = max(0, next.contentHeight - next.viewportHeight) > 24
                        if (wasScrollable && !isScrollable) || (!previous.isNearTop && next.isNearTop) {
                            onMetricsChange(next)
                        }
                    }
                    .onScrollPhaseChange { _, newPhase in
                        let interacting = (newPhase == .interacting)
                        let decelerating = (newPhase == .decelerating)
                        if isUserInteracting != interacting {
                            isUserInteracting = interacting
                            onUserDragChange?(interacting)
                        }
                        isDecelerating = decelerating
                    }
                    .onDisappear {
                        if isUserInteracting {
                            isUserInteracting = false
                            onUserDragChange?(false)
                        }
                        isDecelerating = false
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
    @State private var schedulingTestNotification = false
    @State private var testNotificationStatus: String? = nil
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

            // Section 5: Local Notifications
            Section {
                notificationBridgeRow
                    .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                    .listRowBackground(palette.surface)
            } header: {
                Text("本机通知")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .textCase(nil)
            } footer: {
                Text("当前仅支持本机通知，没有远程推送。App 被划掉后只有定时任务的到点提醒，任务执行结果的内容需要打开 App 后再拉取。")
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
                    privacyNote: "仅保留未完成项标题、截止时间与高优先级标记；在 Ultron 内打勾完成将直接同步回系统提醒事项。"
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if bridge.remindersAccess == .denied || bridge.remindersAccess == .restricted {
                Text(
                    bridge.remindersAccess == .restricted
                        ? "当前设备受系统策略限制，无法读取提醒事项。"
                        : "当前未授予提醒事项访问权限，可在系统设置中随时重新开启。"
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
                    Text("当前位置")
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
                    header: "位置与时区情境 · 所见即所得",
                    timestamp: updatedTimeLabel,
                    bodyText: ambientSummary.isEmpty
                        ? (bridge.isRefreshing && bridge.snapshot == nil ? "正在获取位置与时区…" : "暂未定位到位置，可轻点刷新重试。")
                        : ambientSummary,
                    isEmpty: ambientSummary.isEmpty,
                    privacyNote: "街道级地址与约 100 米精度坐标，仅在你生成晨报、晚间卸载或主动附带时发给 Hermes，发出后随对话保存；不做后台定位。系统里关闭「精确位置」后只给城市。"
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if bridge.locationAccess == .denied || bridge.locationAccess == .restricted {
                Text("当前未允许使用期间访问位置，可在系统设置中随时重新开启。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(2)
            } else {
                Text("用于识别当下所在位置与时区，帮晨报、日程和附近相关的问题更贴合实际。")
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

    // MARK: - Local Notification Row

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
                    Text("本机通知")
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

            if bridge.notificationAccess != .unavailable && bridge.notificationAccess != .restricted {
                HStack(spacing: 10) {
                    Button {
                        triggerTestNotification()
                    } label: {
                        HStack(spacing: 5) {
                            if schedulingTestNotification {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "bell.and.waves.left.and.right")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            Text("15 秒后发测试通知")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(palette.surfaceSoft, in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(palette.hairline, lineWidth: 0.65)
                        )
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .disabled(schedulingTestNotification)

                    if let status = testNotificationStatus {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(
                                status == "已安排，现在可以划掉 App" ? Color.jade : Color.amberWarm
                            )
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func triggerTestNotification() {
        guard !schedulingTestNotification else { return }
        Haptics.tap()
        if bridge.inMemory {
            testNotificationStatus = "已安排，现在可以划掉 App"
            return
        }
        schedulingTestNotification = true
        testNotificationStatus = nil
        Task {
            await bridge.requestNotificationAccess()
            if bridge.notificationAccess == .authorized {
                let ok = await RoutineNotificationScheduler.scheduleTestNotification()
                testNotificationStatus = ok ? "已安排，现在可以划掉 App" : "未能安排测试通知，请稍后重试"
            } else {
                testNotificationStatus = "未获得通知权限，请在系统设置中开启"
            }
            schedulingTestNotification = false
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
            return "只有本机通知，没有远程推送。App 被划掉后定时任务到点仍会提醒，但执行结果的内容需要打开 App 后再拉取。"
        case .notDetermined:
            return "只有本机通知，没有远程推送。开启后可在定时任务到点与夜间休息时弹出提醒；App 被划掉后只有到点提醒，结果内容要打开才拉取。"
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

// MARK: - Today Hub View (1:1 Claude Duet 09:51 Frameless Minimalist Tasks Workspace)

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
    var isActiveTab: Bool = true

    @ObservedObject private var observedTasks: TaskStore
    @ObservedObject private var observedChannels: ChannelStore
    @ObservedObject private var observedDocuments: DocumentStore
    @ObservedObject private var observedRoutines: RoutineStore
    private let history: [Conversation]
    private let onDispatchTaskToUltron: ((UltronTask) -> Void)?
    private let onJumpToSession: ((String) -> Void)?
    private let onShowToast: ((String, String?, (() -> Void)?) -> Void)?
    private let onOpenDocument: ((UltronDocument, String?) -> Void)?
    private let onTaskCompletedToast: ((UltronTask) -> Void)?
    private let zoomNamespace: Namespace.ID?
    private let onReminderCompletedToast: ((ReminderDigest) -> Void)?
    private let onCreateRoutine: ((_ prompt: String, _ date: Date, _ repeatKind: RoutineRepeatKind) async -> String?)?
    private let onToggleRoutinePause: ((RoutineJob) -> Void)?
    private let onDeleteRoutine: ((RoutineJob) -> Void)?
    private let onOpenRoutineInboxItem: ((RoutineInboxItem) -> Void)?
    private let onOpenTask: ((UltronTask, String?) -> Void)?
    private let runningTaskIDs: Set<UUID>
    private let pendingInputTaskIDs: Set<UUID>

    private static let fallbackTaskStore = TaskStore(inMemory: true)
    private static let fallbackChannelStore = ChannelStore(inMemory: true)
    private static let fallbackDocumentStore = DocumentStore(inMemory: true)
    private static let fallbackRoutineStore = RoutineStore(inMemory: true)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedChannelID: String? = nil
    @State private var explicitlySelectedAllChannels = false
    @State private var taskFilter: TaskFilterKind = .all
    @State private var isSearchExpanded = false
    @State private var searchQuery = ""
    @FocusState private var searchFieldFocused: Bool

    @State private var isReviewExpanded = true
    @State private var isActiveExpanded = true
    @State private var isRoutinesExpanded = true
    @State private var isResolvedExpanded = false
    @State private var showAllReminders = false

    @State private var selectedTaskForDetail: UltronTask? = nil
    @State private var selectedReminderForDetail: ReminderDigest? = nil
    @State private var showNewRoutineSheet = false
    @State private var routinePendingDelete: RoutineJob? = nil

    @State private var localUndoToast: LocalUndoToast? = nil
    @State private var localToastDismissTask: Task<Void, Never>? = nil
    @State private var completingTaskIDs: Set<UUID> = []
    @State private var completionDelayTasks: [UUID: Task<Void, Never>] = [:]
    @State private var completingReminderIDs: Set<String> = []
    @State private var reminderCompletionDelayTasks: [String: Task<Void, Never>] = [:]
    @State private var pendingRemindersByID: [String: ReminderDigest] = [:]
    @State private var activeReminderWriteIDs: Set<String> = []
    @State private var pendingDocumentAfterDetailDismiss: UltronDocument? = nil
    @State private var isHubVisible = false
    @State private var derivedCache = DerivedCache()

    private struct LocalUndoToast: Identifiable {
        let id = UUID()
        let message: String
        let isError: Bool
        let undoAction: (() -> Void)?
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
                for conv in history where profiles[conv.id]?.isArchived == false {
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
                guard profiles[conv.id]?.isArchived == false else { return nil }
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
        isActiveTab: Bool = true,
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
        zoomNamespace: Namespace.ID? = nil,
        onReminderCompletedToast: ((ReminderDigest) -> Void)? = nil,
        routineStore: RoutineStore? = nil,
        onCreateRoutine: ((_ prompt: String, _ date: Date, _ repeatKind: RoutineRepeatKind) async -> String?)? = nil,
        onToggleRoutinePause: ((RoutineJob) -> Void)? = nil,
        onDeleteRoutine: ((RoutineJob) -> Void)? = nil,
        onOpenRoutineInboxItem: ((RoutineInboxItem) -> Void)? = nil,
        onOpenTask: ((UltronTask, String?) -> Void)? = nil,
        runningTaskIDs: Set<UUID> = [],
        pendingInputTaskIDs: Set<UUID> = []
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
        self.isActiveTab = isActiveTab
        self._observedTasks = ObservedObject(wrappedValue: taskStore ?? Self.fallbackTaskStore)
        self._observedChannels = ObservedObject(wrappedValue: channels ?? Self.fallbackChannelStore)
        self._observedDocuments = ObservedObject(wrappedValue: documentStore ?? Self.fallbackDocumentStore)
        self._observedRoutines = ObservedObject(wrappedValue: routineStore ?? Self.fallbackRoutineStore)
        self.history = history
        self.onDispatchTaskToUltron = onDispatchTaskToUltron
        self.onJumpToSession = onJumpToSession
        self.onShowToast = onShowToast
        self.onOpenDocument = onOpenDocument
        self.onTaskCompletedToast = onTaskCompletedToast
        self.zoomNamespace = zoomNamespace
        self.onReminderCompletedToast = onReminderCompletedToast
        self.onCreateRoutine = onCreateRoutine
        self.onToggleRoutinePause = onToggleRoutinePause
        self.onDeleteRoutine = onDeleteRoutine
        self.onOpenRoutineInboxItem = onOpenRoutineInboxItem
        self.onOpenTask = onOpenTask
        self.runningTaskIDs = runningTaskIDs
        self.pendingInputTaskIDs = pendingInputTaskIDs
        _ = previewExpandPulseDetail
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var isIndicatorAnimationActive: Bool {
        isActiveTab && isHubVisible
    }

    private static var bottomDockClearance: CGFloat {
        // Reserve breathing room above the floating 3-tab dock (`barHeight`) + floating task composer (`composerMinHeight`)
        // plus inter-bar spacing & fade headroom, anchored to `UltronDockMetrics`.
        UltronDockMetrics.barHeight + UltronDockMetrics.composerMinHeight + 54
    }

    private static func taskZoomSourceID(for taskID: UUID) -> String {
        "today-task-\(taskID.uuidString)"
    }

    private var duetEmerald: Color {
        palette.isDark
            ? Color(red: 0.30, green: 0.74, blue: 0.57)
            : Color(red: 0.19, green: 0.56, blue: 0.42)
    }

    private var duetReviewBrown: Color {
        palette.isDark
            ? Color(red: 0.85, green: 0.67, blue: 0.38)
            : Color(red: 0.54, green: 0.39, blue: 0.16)
    }

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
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
            .filter { !seen.contains($0.id) && !$0.isArchived }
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
                  observedChannels.profile(for: cid)?.isArchived != true,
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

    private func displayChannelOption(from channelOptions: [ChannelFilterOption]) -> ChannelFilterOption? {
        if let selectedChannelID {
            return channelOptions.first(where: { $0.id == selectedChannelID })
        }
        guard !explicitlySelectedAllChannels, !observedTasks.tasks.isEmpty else {
            return nil
        }
        var soleID: String?
        for task in observedTasks.tasks {
            guard let cid = task.channelID?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !cid.isEmpty else {
                return nil
            }
            if let existing = soleID {
                if existing != cid { return nil }
            } else {
                soleID = cid
            }
        }
        guard let soleID else { return nil }
        return channelOptions.first(where: { $0.id == soleID })
    }

    // MARK: - Body

    var body: some View {
        let channelOptions = availableChannelOptions
        let activeChannel = displayChannelOption(from: channelOptions)
        let buckets = filteredTaskBuckets
        let appleReminders = filteredAppleReminders
        let docsByTaskID = derivedCache.documentsByTaskID(store: observedDocuments)
        let routineUnreadInbox = filteredRoutineInbox
        let routineJobs = filteredRoutineJobs
        let hasRoutineItems = !routineUnreadInbox.isEmpty || !routineJobs.isEmpty
        let hasReviewItems = !buckets.review.isEmpty
        let hasActiveItems = !buckets.important.isEmpty || !appleReminders.isEmpty
        let hasResolvedItems = !buckets.resolved.isEmpty
        let hasOpenItems = hasReviewItems || hasActiveItems
        let showEmptyState = !hasOpenItems && !hasRoutineItems && (trimmedSearchQuery.isEmpty || !hasResolvedItems)

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                topFilterAndSearchBar(channelOptions: channelOptions, activeChannel: activeChannel)

                if isSearchExpanded {
                    compactSearchField
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if taskFilter != .all {
                    activeFilterStrip
                        .transition(.opacity)
                }

                if hasReviewItems {
                    taskSection(
                        title: "等你处理",
                        tasks: buckets.review,
                        reminders: [],
                        docsByTaskID: docsByTaskID,
                        isExpanded: isReviewExpanded,
                        isEmphasized: true
                    ) {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            isReviewExpanded.toggle()
                        }
                    }

                    if hasActiveItems {
                        Rectangle()
                            .fill(palette.hairline)
                            .frame(height: 0.5)
                    }
                }

                if hasActiveItems {
                    taskSection(
                        title: "进行中",
                        tasks: buckets.important,
                        reminders: appleReminders,
                        docsByTaskID: docsByTaskID,
                        isExpanded: isActiveExpanded,
                        isEmphasized: false
                    ) {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            isActiveExpanded.toggle()
                        }
                    }
                }

                if showEmptyState {
                    calmEmptyStateView
                }

                if hasReviewItems || hasActiveItems || showEmptyState {
                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 0.5)
                }

                scheduledRoutinesSection(
                    unreadInbox: routineUnreadInbox,
                    jobs: routineJobs
                )

                if hasResolvedItems {
                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 0.5)

                    resolvedTasksSection(buckets.resolved)
                        .padding(.top, 2)
                }

                if let toast = localUndoToast {
                    localUndoBanner(toast)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            // Reserve bottom breathing room above the floating Duet task-entry bar + 3-tab dock overlay via `UltronDockMetrics`.
            .padding(.bottom, Self.bottomDockClearance)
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
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isReviewExpanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isActiveExpanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isRoutinesExpanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isResolvedExpanded)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: observedTasks.tasks)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: observedRoutines.jobs)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: observedRoutines.inbox)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: observedRoutines.errorMessage)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: observedDocuments.documents)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: bridge.snapshot)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: localUndoToast?.id)
        .task(id: isActiveTab) {
            guard isActiveTab, !bridge.inMemory else { return }
            rhythm.reloadFromStorage()
            await bridge.refreshAllStatuses()
            if bridge.hasAnyAuthorization && bridge.snapshot == nil {
                await bridge.refreshSnapshot()
            }
        }
        .onAppear {
            isHubVisible = true
        }
        .onChange(of: observedChannels.profiles) { _, profiles in
            if let selected = selectedChannelID,
               profiles[selected] == nil || profiles[selected]?.isArchived == true {
                selectedChannelID = nil
                explicitlySelectedAllChannels = true
            }
        }
        .onChange(of: isActiveTab) { wasActive, isNowActive in
            if wasActive && !isNowActive {
                searchFieldFocused = false
                cleanupOnLeaveOrDisappear()
            }
        }
        .onDisappear {
            isHubVisible = false
            cleanupOnLeaveOrDisappear()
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
                referenceDate: Date(),
                onDispatchToUltron: onDispatchTaskToUltron,
                onCompleteReminder: {
                    completeReminder(reminder)
                }
            )
        }
        .sheet(isPresented: $showNewRoutineSheet) {
            NewRoutineSheet { prompt, date, repeatKind in
                if let onCreateRoutine {
                    return await onCreateRoutine(prompt, date, repeatKind)
                }
                return "请先连接 Hermes 后再新建定时任务"
            }
        }
        .alert(
            "删除定时任务？",
            isPresented: Binding(
                get: { routinePendingDelete != nil },
                set: { if !$0 { routinePendingDelete = nil } }
            ),
            presenting: routinePendingDelete
        ) { job in
            Button("取消", role: .cancel) {
                routinePendingDelete = nil
            }
            Button("删除", role: .destructive) {
                let target = job
                routinePendingDelete = nil
                Haptics.warning()
                onDeleteRoutine?(target)
            }
        } message: { _ in
            Text("该任务不会再运行，此操作无法撤销。")
        }
    }

    // MARK: - 1. 1:1 Duet 09:51 Frameless Channel Picker & Bare Utility Icons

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
                        explicitlySelectedAllChannels = true
                    }
                } label: {
                    HStack {
                        Text("全部频道")
                        if selectedChannelID == nil && (explicitlySelectedAllChannels || activeChannel == nil) {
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
                                explicitlySelectedAllChannels = false
                            }
                        } label: {
                            HStack {
                                Label(
                                    option.isPrimary ? "\(option.name)（主频道）" : option.name,
                                    systemImage: option.icon
                                )
                                if selectedChannelID == option.id || (selectedChannelID == nil && activeChannel?.id == option.id) {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if let activeChannel {
                        ChannelIconBadge(
                            icon: activeChannel.icon,
                            tint: activeChannel.tint,
                            size: 19,
                            cornerRadius: 4.5,
                            isCircular: false
                        )
                    } else {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(palette.secondaryInk)
                    }

                    Text(activeChannel?.name ?? "全部频道")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)

                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.ink.opacity(0.70))
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            #if os(macOS)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            #else
            .buttonStyle(.plain)
            #endif
            .accessibilityLabel("筛选频道，当前：\(activeChannel?.name ?? "全部频道")")

            Spacer(minLength: 8)

            HStack(spacing: 12) {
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
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(
                            (isSearchExpanded || !trimmedSearchQuery.isEmpty)
                                ? palette.ink
                                : palette.ink.opacity(0.72)
                        )
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSearchExpanded ? "关闭任务搜索" : "搜索任务")

                Menu {
                    ForEach(Self.filterMenuOrder) { kind in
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
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(taskFilter == .all ? palette.ink.opacity(0.72) : palette.ink)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())

                        if taskFilter != .all {
                            Circle()
                                .fill(Color.vermilion)
                                .frame(width: 5.5, height: 5.5)
                                .offset(x: -2, y: 3)
                        }
                    }
                }
                #if os(macOS)
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                #else
                .buttonStyle(.plain)
                #endif
                .accessibilityLabel("筛选任务状态，当前：\(Self.filterMenuTitle(for: taskFilter))")
            }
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
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(searchFieldFocused ? palette.focusBorder : palette.hairline, lineWidth: searchFieldFocused ? 0.9 : 0.6)
        )
    }

    private var activeFilterStrip: some View {
        HStack(spacing: 6) {
            Text("筛选：\(Self.filterMenuTitle(for: taskFilter))")
                .font(.footnote)
                .foregroundStyle(palette.secondaryInk)
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    taskFilter = .all
                }
            } label: {
                Text("清除")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.ink.opacity(0.75))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清除筛选")
            Spacer()
        }
    }

    // MARK: - 2. 1:1 Duet 09:51 Frameless Flat Task List

    private func taskSection(
        title: String,
        tasks: [UltronTask],
        reminders: [ReminderDigest],
        docsByTaskID: [UUID: [UltronDocument]],
        isExpanded: Bool,
        isEmphasized: Bool,
        onToggle: @escaping () -> Void
    ) -> some View {
        let totalCount = tasks.count + reminders.count
        let visibleReminders = (showAllReminders || reminders.count <= 8)
            ? reminders
            : Array(reminders.prefix(8))

        return VStack(alignment: .leading, spacing: 14) {
            collapsibleSectionHeader(
                title: title,
                count: totalCount,
                isExpanded: isExpanded,
                isEmphasized: isEmphasized,
                action: onToggle
            )

            if isExpanded {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(tasks) { task in
                        let linkedDocs = docsByTaskID[task.id] ?? []
                        VStack(alignment: .leading, spacing: 8) {
                            swipeableTaskRow(task)

                            ForEach(linkedDocs) { doc in
                                linkedDocumentBranchCard(doc, taskID: task.id)
                            }
                        }
                    }

                    if !visibleReminders.isEmpty {
                        let referenceDate = Date()
                        ForEach(visibleReminders) { reminder in
                            appleReminderRow(reminder, referenceDate: referenceDate)
                        }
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
            card.ultronZoomSource(id: zoomID, in: zoomNamespace, cornerRadius: 13)
        } else {
            card
        }
    }

    @ViewBuilder
    private func applyTaskZoomSource<Row: View>(_ row: Row, id: String) -> some View {
        if let zoomNamespace {
            row.ultronZoomSource(id: id, in: zoomNamespace, cornerRadius: 12)
        } else {
            row
        }
    }

    private func openTask(_ task: UltronTask, zoomSourceID: String?) {
        Haptics.tap()
        searchFieldFocused = false
        if let onOpenTask {
            onOpenTask(task, zoomSourceID)
        } else {
            selectedTaskForDetail = task
        }
    }

    private func swipeableTaskRow(_ task: UltronTask) -> some View {
        let isCompleting = completingTaskIDs.contains(task.id)
        let isRunning = runningTaskIDs.contains(task.id)
        let hasPendingInput = pendingInputTaskIDs.contains(task.id)
        let indicatorState = TaskIndicatorState.resolve(
            for: task,
            isRunning: isRunning,
            isCompleting: isCompleting,
            hasPendingInputRequest: hasPendingInput
        )
        let zoomID = Self.taskZoomSourceID(for: task.id)

        let row = DuetSwipeableTaskRow(
            palette: palette,
            reduceMotion: reduceMotion,
            isDimmed: isCompleting,
            leadingDisabled: isCompleting,
            leadingAccessibilityLabel: "标记「\(task.trimmedTitle)」为完成",
            leadingAccessibilityValue: indicatorState.accessibilityLabel,
            onLeadingTap: {
                confirmCompleteTaskWithCheckmark(task)
            },
            onComplete: {
                completeTask(task)
            },
            onTap: {
                guard !completingTaskIDs.contains(task.id) else { return }
                openTask(task, zoomSourceID: zoomNamespace != nil ? zoomID : nil)
            },
            leading: {
                TaskStatusIndicatorView(
                    state: indicatorState,
                    size: .row,
                    palette: palette,
                    isActive: isIndicatorAnimationActive,
                    phaseSeed: task.id.hashValue
                )
                .padding(.top, 1)
            },
            bodyContent: {
                duetTaskRowBody(task, indicatorState: indicatorState, isCompleting: isCompleting)
            }
        )

        return applyTaskZoomSource(row, id: zoomID)
            .contextMenu {
                taskContextMenu(for: task)
            }
    }

    private func duetTaskRowBody(
        _ task: UltronTask,
        indicatorState: TaskIndicatorState,
        isCompleting: Bool
    ) -> some View {
        let summaryText = task.trimmedNote ?? task.sourceLinePreview
        let resolvedChannelName: String? = {
            if let cid = task.channelID?.trimmingCharacters(in: .whitespacesAndNewlines),
               !cid.isEmpty,
               let profileName = observedChannels.profile(for: cid)?.trimmedName,
               !profileName.isEmpty {
                return profileName
            }
            let fallback = task.channelName?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (fallback?.isEmpty == false) ? fallback : nil
        }()
        let showChannel = selectedChannelID == nil
            && explicitlySelectedAllChannels
            && resolvedChannelName != nil

        let plainSubtitleParts: [String] = [
            task.dueLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
            showChannel ? resolvedChannelName : nil,
            summaryText?.trimmingCharacters(in: .whitespacesAndNewlines)
        ].compactMap { part in
            guard let part, !part.isEmpty else { return nil }
            return part
        }
        let combinedSummary = plainSubtitleParts.isEmpty ? nil : plainSubtitleParts.joined(separator: " · ")

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: task.trimmedTitle)
                    .font(.system(size: 16, weight: .semibold))
                    .strikethrough(isCompleting, color: palette.tertiaryInk.opacity(0.75))
                    .foregroundStyle(isCompleting ? palette.tertiaryInk : palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 6)

                Text(Self.formatTaskRelativeTime(task.updatedAt))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
                    .lineLimit(1)
            }

            switch indicatorState {
            case .completing:
                Text(Self.statusSubtitleAttributedString(
                    prefix: "已完成",
                    summary: combinedSummary,
                    prefixColor: palette.taskReviewEmerald,
                    summaryColor: palette.tertiaryInk
                ))
                .font(.system(size: 13.5))
                .lineLimit(1)
                .truncationMode(.tail)
            case .inProgress:
                Text(Self.statusSubtitleAttributedString(
                    prefix: "进行中",
                    summary: combinedSummary,
                    prefixColor: palette.taskRunningArc,
                    summaryColor: palette.tertiaryInk
                ))
                .font(.system(size: 13.5))
                .lineLimit(1)
                .truncationMode(.tail)
            case .awaitingReview(needsInput: true):
                Text(Self.statusSubtitleAttributedString(
                    prefix: "需要您输入",
                    summary: combinedSummary,
                    prefixColor: palette.taskNeedsInputAmber,
                    summaryColor: palette.tertiaryInk
                ))
                .font(.system(size: 13.5))
                .lineLimit(1)
                .truncationMode(.tail)
            case .awaitingReview(needsInput: false):
                Text(Self.statusSubtitleAttributedString(
                    prefix: "待审阅",
                    summary: combinedSummary,
                    prefixColor: palette.taskReviewEmerald,
                    summaryColor: palette.tertiaryInk
                ))
                .font(.system(size: 13.5))
                .lineLimit(1)
                .truncationMode(.tail)
            case .todo, .resolved:
                if let combinedSummary {
                    Text(verbatim: combinedSummary)
                        .font(.system(size: 13.5))
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func appleReminderRow(_ item: ReminderDigest, referenceDate: Date) -> some View {
        let isCompleting = completingReminderIDs.contains(item.id)
        let isWriting = activeReminderWriteIDs.contains(item.id)
        let indicatorState: TaskIndicatorState = isCompleting
            ? .completing
            : .todo(isStarred: item.isHighPriority)

        return DuetSwipeableTaskRow(
            palette: palette,
            reduceMotion: reduceMotion,
            isDimmed: isCompleting,
            leadingDisabled: isCompleting || isWriting,
            leadingAccessibilityLabel: "标记「\(item.title)」为完成",
            leadingAccessibilityValue: indicatorState.accessibilityLabel,
            onLeadingTap: {
                confirmCompleteReminderWithCheckmark(item)
            },
            onComplete: {
                completeReminder(item)
            },
            onTap: {
                guard !completingReminderIDs.contains(item.id),
                      !activeReminderWriteIDs.contains(item.id) else { return }
                Haptics.tap()
                searchFieldFocused = false
                selectedReminderForDetail = item
            },
            leading: {
                TaskStatusIndicatorView(
                    state: indicatorState,
                    size: .row,
                    palette: palette,
                    isActive: isIndicatorAnimationActive,
                    phaseSeed: item.id.hashValue
                )
                .padding(.top, 1)
            },
            bodyContent: {
                appleReminderRowBody(item, referenceDate: referenceDate, isCompleting: isCompleting)
            }
        )
        .contextMenu {
            reminderContextMenu(for: item, referenceDate: referenceDate)
        }
    }

    private func appleReminderRowBody(
        _ item: ReminderDigest,
        referenceDate: Date,
        isCompleting: Bool
    ) -> some View {
        let dueText = item.dueLabel(relativeTo: referenceDate)
        let isOverdue = dueText?.hasPrefix("已过期") == true

        return VStack(alignment: .leading, spacing: 3.5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: item.title)
                    .font(.system(size: 16, weight: .semibold))
                    .strikethrough(isCompleting, color: palette.tertiaryInk.opacity(0.75))
                    .foregroundStyle(isCompleting ? palette.tertiaryInk : palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 6)

                Text("提醒")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.tertiaryInk)
            }

            if let dueText {
                Text(dueText)
                    .font(.system(size: 13.5).monospacedDigit())
                    .foregroundStyle(isCompleting ? palette.tertiaryInk : (isOverdue ? duetReviewBrown : palette.tertiaryInk))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func reminderContextMenu(for item: ReminderDigest, referenceDate: Date) -> some View {
        Button {
            completeReminder(item)
        } label: {
            Label("标记为完成", systemImage: "checkmark.circle")
        }

        if let onDispatchTaskToUltron {
            Button {
                Haptics.tap()
                let ephemeralTask = UltronTask(
                    title: item.title,
                    note: "来自 Apple 提醒事项",
                    status: .active,
                    dueLabel: item.dueLabel(relativeTo: referenceDate),
                    isStarred: item.isHighPriority
                )
                onDispatchTaskToUltron(ephemeralTask)
            } label: {
                Label("交给 Ultron 协助梳理", systemImage: "sparkles")
            }
        }
    }

    // MARK: - 3. Calm Frameless Empty State ("✓ 一切平静")

    private var calmEmptyStateView: some View {
        let isSearching = !trimmedSearchQuery.isEmpty
        let isFiltered = selectedChannelID != nil || taskFilter != .all

        return VStack(alignment: .leading, spacing: 10) {
            if isSearching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(palette.tertiaryInk)
                    Text("未找到与「\(trimmedSearchQuery)」相关的任务")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                }

                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        searchQuery = ""
                    }
                } label: {
                    Text("清空搜索")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.ink.opacity(0.75))
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(duetEmerald.opacity(0.85))
                    Text("一切平静")
                        .font(.system(size: 15.5, weight: .medium))
                        .foregroundStyle(palette.secondaryInk)
                }
                .padding(.vertical, 10)

                if isFiltered {
                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            selectedChannelID = nil
                            explicitlySelectedAllChannels = true
                            taskFilter = .all
                        }
                    } label: {
                        Text("查看全部频道任务")
                            .font(.footnote)
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 3.5 Scheduled Routines & Unread Inbox Section ("已计划 · N")

    private var filteredRoutineInbox: [RoutineInboxItem] {
        let runningItems = observedRoutines.inbox.filter(\.running)
        let unreadOnlyItems = observedRoutines.inbox.filter { $0.unread && !$0.running }
        // 定时任务的会话不再列在侧栏，读过的结果仍要能从这里找回：保留最近 5 条。
        let readItems = observedRoutines.inbox.filter { !$0.unread && !$0.running }.prefix(5)
        let activeItems = runningItems + unreadOnlyItems + readItems
        guard !trimmedSearchQuery.isEmpty else { return activeItems }
        return activeItems.filter {
            $0.jobName.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || $0.preview.localizedCaseInsensitiveContains(trimmedSearchQuery)
        }
    }

    private var filteredRoutineJobs: [RoutineJob] {
        let jobs = observedRoutines.jobs
        guard !trimmedSearchQuery.isEmpty else { return jobs }
        return jobs.filter {
            $0.displayName.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || $0.promptPreview.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || $0.schedule.localizedCaseInsensitiveContains(trimmedSearchQuery)
        }
    }

    private func scheduledRoutinesSection(
        unreadInbox: [RoutineInboxItem],
        jobs: [RoutineJob]
    ) -> some View {
        let totalCount = jobs.count + unreadInbox.filter { $0.unread || $0.running }.count
        let hasUnreadInbox = unreadInbox.contains(where: \.unread)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        isRoutinesExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        if hasUnreadInbox {
                            Circle()
                                .fill(Color.vermilion)
                                .frame(width: 6, height: 6)
                        }
                        Text("已计划 · \(totalCount)")
                            .font(.system(size: 14, weight: unreadInbox.isEmpty ? .regular : .semibold).monospacedDigit())
                            .foregroundStyle(palette.secondaryInk)
                            .contentTransition(.numericText(value: Double(totalCount)))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.secondaryInk.opacity(0.85))
                            .rotationEffect(.degrees(isRoutinesExpanded ? 0 : -90))
                        if observedRoutines.isLoading {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 8)

                Button {
                    openNewRoutineSheet()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("新建")
                            .font(.system(size: 13.5, weight: .medium))
                    }
                    .foregroundStyle(Color.vermilion)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(palette.vermilionWash, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .accessibilityLabel("新建定时任务")
            }

            if let error = observedRoutines.errorMessage, !error.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.amberWarm)
                        .padding(.top, 1.5)
                    Text(verbatim: error)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        observedRoutines.errorMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.tertiaryInk)
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭错误提示")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(palette.amberWash, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .transition(.opacity)
            }

            if isRoutinesExpanded {
                if unreadInbox.isEmpty && jobs.isEmpty {
                    Text(
                        trimmedSearchQuery.isEmpty
                            ? "暂无定时任务，点右侧「新建」让 Ultron 按时提醒或自动汇总。"
                            : "未找到与「\(trimmedSearchQuery)」相关的定时任务"
                    )
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(2.5)
                    .padding(.vertical, 2)
                    .transition(.opacity)
                } else {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(unreadInbox) { item in
                            routineInboxRow(item)
                        }

                        ForEach(jobs) { job in
                            routineJobRow(job)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func openNewRoutineSheet() {
        Haptics.tap()
        if !bridge.inMemory {
            Task {
                await bridge.requestNotificationAccess()
            }
        }
        showNewRoutineSheet = true
    }

    private func routineInboxRow(_ item: RoutineInboxItem) -> some View {
        let previewText = item.preview.isEmpty
            ? (item.running ? "正在执行定时任务…" : "定时任务已完成，打开查看结果")
            : item.preview

        return Button {
            Haptics.tap()
            searchFieldFocused = false
            if let onOpenRoutineInboxItem {
                onOpenRoutineInboxItem(item)
            } else {
                onJumpToSession?(item.sessionID)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                if item.running {
                    TaskStatusIndicatorView(
                        state: .inProgress,
                        size: .row,
                        palette: palette,
                        isActive: isIndicatorAnimationActive,
                        phaseSeed: item.id.hashValue
                    )
                    .padding(.top, 1)
                } else {
                    ZStack {
                        Circle()
                            .fill(item.unread ? Color.vermilion : palette.tertiaryInk.opacity(0.35))
                            .frame(width: 8, height: 8)
                    }
                    .frame(width: 22, height: 22)
                    .padding(.top, 1)
                }

                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: item.jobName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        if let delivered = item.deliveredAt {
                            Text(Self.formatTaskRelativeTime(delivered))
                                .font(.system(size: 13).monospacedDigit())
                                .foregroundStyle(palette.tertiaryInk)
                                .lineLimit(1)
                        }
                    }

                    if item.running {
                        Text(Self.statusSubtitleAttributedString(
                            prefix: "进行中",
                            summary: previewText,
                            prefixColor: palette.taskRunningArc,
                            summaryColor: palette.secondaryInk
                        ))
                        .font(.system(size: 13.5))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .lineSpacing(2)
                    } else {
                        Text(verbatim: previewText)
                            .font(.system(size: 13.5))
                            .foregroundStyle(palette.secondaryInk)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .lineSpacing(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.top, 5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.running ? "正在执行的定时任务：\(item.jobName)" : "未读定时任务结果：\(item.jobName)")
    }

    private func routineJobRow(_ job: RoutineJob) -> some View {
        let isJobPending = observedRoutines.pendingJobIDs.contains(job.id)
        let subtitle = job.subtitleLabel()

        return Menu {
            Button {
                Haptics.soft()
                onToggleRoutinePause?(job)
            } label: {
                Label(
                    job.isPaused ? "继续" : "暂停",
                    systemImage: job.isPaused ? "play.circle" : "pause.circle"
                )
            }

            Divider()

            Button(role: .destructive) {
                Haptics.warning()
                routinePendingDelete = job
            } label: {
                Label("删除…", systemImage: "trash")
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                if isJobPending {
                    TaskStatusIndicatorView(
                        state: .inProgress,
                        size: .row,
                        palette: palette,
                        isActive: isIndicatorAnimationActive,
                        phaseSeed: job.id.hashValue
                    )
                    .padding(.top, 1)
                } else {
                    Image(systemName: job.isPaused ? "pause.circle" : "clock")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(job.isPaused ? palette.tertiaryInk : palette.secondaryInk)
                        .frame(width: 22, height: 22)
                        .padding(.top, 1)
                }

                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: job.displayName)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(job.isPaused ? palette.secondaryInk : palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 6)

                        if let repeatBadge = job.repeatBadge {
                            Text(verbatim: repeatBadge)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.tertiaryInk)
                                .lineLimit(1)
                        }
                    }

                    Text(verbatim: subtitle)
                        .font(.system(size: 13.5).monospacedDigit())
                        .foregroundStyle(job.isPaused ? Color.amberWarm : palette.tertiaryInk)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
            .opacity(isJobPending ? 0.65 : 1.0)
        }
        #if os(macOS)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        #else
        .buttonStyle(.plain)
        #endif
        .disabled(isJobPending)
        .accessibilityLabel("\(job.displayName)，\(subtitle)")
    }

    // MARK: - 4. 1:1 Duet 历史 · N > Section

    private func resolvedTasksSection(_ items: [UltronTask]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            collapsibleSectionHeader(
                title: "历史",
                count: items.count,
                isExpanded: isResolvedExpanded
            ) {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    isResolvedExpanded.toggle()
                }
            }

            if isResolvedExpanded {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(items) { task in
                        resolvedTaskRow(task)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func resolvedTaskRow(_ task: UltronTask) -> some View {
        let zoomID = Self.taskZoomSourceID(for: task.id)
        let row = HStack(alignment: .top, spacing: 12) {
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    observedTasks.restoreStatus(task.id, to: .active)
                }
            } label: {
                TaskStatusIndicatorView(
                    state: .resolved,
                    size: .row,
                    palette: palette,
                    isActive: false,
                    phaseSeed: task.id.hashValue
                )
                .padding(.top, 1)
                .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("恢复「\(task.trimmedTitle)」为未完成")

            Button {
                openTask(task, zoomSourceID: zoomNamespace != nil ? zoomID : nil)
            } label: {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(verbatim: task.trimmedTitle)
                        .font(.system(size: 15.5, weight: .regular))
                        .strikethrough(true, color: palette.tertiaryInk.opacity(0.65))
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let resolvedAt = task.resolvedAt {
                        Text("完成于 \(Self.formatTaskRelativeTime(resolvedAt))")
                            .font(.caption.monospacedDigit())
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
                Text("恢复")
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        return applyTaskZoomSource(row, id: zoomID)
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

    // MARK: - Section Header, Context Menu, Completion & Local Undo Fallback

    private func collapsibleSectionHeader(
        title: String,
        count: Int,
        isExpanded: Bool,
        isEmphasized: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isEmphasized {
                    Circle()
                        .fill(duetReviewBrown)
                        .frame(width: 6, height: 6)
                }
                Text("\(title) · \(count)")
                    .font(.system(size: 14, weight: isEmphasized ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(isEmphasized ? duetReviewBrown : palette.secondaryInk)
                    .contentTransition(.numericText(value: Double(count)))
                Image(systemName: "chevron.down")
                    .font(.system(size: 10.5, weight: isEmphasized ? .semibold : .medium))
                    .foregroundStyle(isEmphasized ? duetReviewBrown.opacity(0.85) : palette.secondaryInk.opacity(0.85))
                    .rotationEffect(.degrees(isExpanded ? 0 : -90))
                Spacer()
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private static func statusSubtitleAttributedString(
        prefix: String,
        summary: String?,
        prefixColor: Color,
        summaryColor: Color
    ) -> AttributedString {
        var result = AttributedString(prefix)
        result.foregroundColor = prefixColor
        if let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            var separator = AttributedString(" · ")
            separator.foregroundColor = prefixColor.opacity(0.75)
            result.append(separator)

            var body = AttributedString(summary)
            body.foregroundColor = summaryColor
            result.append(body)
        }
        return result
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

    private func cleanupOnLeaveOrDisappear() {
        localToastDismissTask?.cancel()
        localToastDismissTask = nil
        localUndoToast = nil
        pendingDocumentAfterDetailDismiss = nil
        flushPendingTaskCompletions()
        flushPendingReminderCompletions()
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

    private func confirmCompleteReminderWithCheckmark(_ item: ReminderDigest) {
        guard !completingReminderIDs.contains(item.id),
              !activeReminderWriteIDs.contains(item.id),
              bridge.snapshot?.pendingReminders.contains(where: { $0.id == item.id }) == true else {
            return
        }
        let reminderID = item.id
        Haptics.success()
        if reduceMotion {
            Task { @MainActor in
                await finalizeReminderCompletion(item, hapticAlreadyFired: true)
            }
            return
        }
        UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
            completingReminderIDs.insert(reminderID)
        }
        pendingRemindersByID[reminderID] = item
        reminderCompletionDelayTasks[reminderID]?.cancel()
        reminderCompletionDelayTasks[reminderID] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            reminderCompletionDelayTasks.removeValue(forKey: reminderID)
            guard completingReminderIDs.remove(reminderID) != nil else { return }
            let target = pendingRemindersByID.removeValue(forKey: reminderID) ?? item
            await finalizeReminderCompletion(target, hapticAlreadyFired: true)
        }
    }

    private func flushPendingReminderCompletions() {
        let pendingItems = completingReminderIDs.compactMap { id in
            pendingRemindersByID[id] ?? bridge.snapshot?.pendingReminders.first(where: { $0.id == id })
        }
        for pending in reminderCompletionDelayTasks.values {
            pending.cancel()
        }
        reminderCompletionDelayTasks.removeAll()
        completingReminderIDs.removeAll()
        pendingRemindersByID.removeAll()
        guard !pendingItems.isEmpty else { return }

        let targetBridge = bridge
        let toastCallback = onReminderCompletedToast
        Task { @MainActor in
            for item in pendingItems {
                let succeeded = await targetBridge.setReminderCompleted(item, completed: true)
                if succeeded {
                    toastCallback?(item)
                }
            }
        }
    }

    private func completeReminder(_ item: ReminderDigest) {
        guard !activeReminderWriteIDs.contains(item.id) else { return }
        reminderCompletionDelayTasks.removeValue(forKey: item.id)?.cancel()
        completingReminderIDs.remove(item.id)
        pendingRemindersByID.removeValue(forKey: item.id)
        Task { @MainActor in
            await finalizeReminderCompletion(item, hapticAlreadyFired: false)
        }
    }

    private func finalizeReminderCompletion(_ item: ReminderDigest, hapticAlreadyFired: Bool) async {
        guard !activeReminderWriteIDs.contains(item.id),
              bridge.snapshot?.pendingReminders.contains(where: { $0.id == item.id }) == true else {
            return
        }
        activeReminderWriteIDs.insert(item.id)
        defer { activeReminderWriteIDs.remove(item.id) }

        if !hapticAlreadyFired {
            Haptics.success()
        }

        let targetBridge = bridge
        let succeeded = await targetBridge.setReminderCompleted(item, completed: true)
        guard succeeded else {
            Haptics.warning()
            let failureMessage = "未能同步至 Apple 提醒事项，请稍后重试"
            if let onShowToast {
                onShowToast(failureMessage, nil, nil)
            } else {
                presentLocalUndoToast(message: failureMessage, isError: true, undo: nil)
            }
            return
        }

        if let onReminderCompletedToast {
            onReminderCompletedToast(item)
            return
        }

        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortTitle = title.count > 16 ? String(title.prefix(15)) + "…" : title
        let message = "已完成「\(shortTitle)」"
        let undo: () -> Void = {
            Haptics.soft()
            Task { @MainActor in
                _ = await targetBridge.setReminderCompleted(item, completed: false)
            }
        }

        if let onShowToast {
            onShowToast(message, "撤销", undo)
        } else {
            presentLocalUndoToast(message: message, undo: undo)
        }
    }

    private func presentLocalUndoToast(
        message: String,
        isError: Bool = false,
        undo: (() -> Void)?
    ) {
        localToastDismissTask?.cancel()
        let toast = LocalUndoToast(message: message, isError: isError, undoAction: undo)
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
            Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(toast.isError ? Color.amberWarm : Color.jade)
            Text(toast.message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
            Spacer(minLength: 6)
            if let undoAction = toast.undoAction {
                Button("撤销") {
                    localToastDismissTask?.cancel()
                    undoAction()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        localUndoToast = nil
                    }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.vermilion)
                .buttonStyle(.plain)
            }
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

    // MARK: - Formatting & Time Helpers

    private static let filterMenuOrder: [TaskFilterKind] = [.all, .awaitingReview, .important]

    private static func filterMenuTitle(for kind: TaskFilterKind) -> String {
        switch kind {
        case .all: return "全部"
        case .important: return "进行中"
        case .awaitingReview: return "等你处理"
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
        if calendar.isDate(date, inSameDayAs: now) {
            return "今天 \(formatHourMinute(date))"
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(formatHourMinute(date))"
        }
        return taskMonthDayFormatter.string(from: date)
    }

    private static func formatHourMinute(_ date: Date) -> String {
        hourMinuteFormatter.string(from: date)
    }
}

// MARK: - Claude Duet Right-Swipe-to-Complete Interactive Teaching Row

private struct DuetSwipeableTaskRow<Leading: View, BodyContent: View>: View {
    private struct SwipeGestureData: Equatable {
        var isActive: Bool = false
        var offset: CGFloat = 0
        var isHorizontal: Bool? = nil
    }

    let palette: UltronPalette
    let reduceMotion: Bool
    let isDimmed: Bool
    let leadingDisabled: Bool
    let leadingAccessibilityLabel: String
    let leadingAccessibilityValue: String
    let onLeadingTap: () -> Void
    let onComplete: () -> Void
    let onTap: () -> Void
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let bodyContent: () -> BodyContent

    @GestureState private var gestureData = SwipeGestureData()
    @State private var swipeIntentHorizontal: Bool? = nil
    @State private var crossedThreshold = false
    @State private var lastHorizontalSwipeEndedAt: Date = .distantPast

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

    private var canFireTap: Bool {
        !gestureData.isActive
            && dragOffset < 4
            && swipeIntentHorizontal != true
            && Date().timeIntervalSince(lastHorizontalSwipeEndedAt) > 0.25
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
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(mintTrackFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .opacity(min(1.0, Double(dragOffset / 34.0)))
            }

            ZStack(alignment: .leading) {
                HStack(alignment: .top, spacing: 12) {
                    Button {
                        guard canFireTap else { return }
                        onLeadingTap()
                    } label: {
                        leading()
                            .contentShape(Rectangle().inset(by: -8))
                    }
                    .buttonStyle(.plain)
                    .disabled(leadingDisabled)
                    .accessibilityLabel(leadingAccessibilityLabel)
                    .accessibilityValue(leadingAccessibilityValue)

                    Button {
                        guard canFireTap else { return }
                        onTap()
                    } label: {
                        bodyContent()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .opacity(isTeachingVisible ? 0 : (isDimmed ? 0.72 : 1.0))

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
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.paper)
            .offset(x: dragOffset)
            .animation(
                gestureData.isActive
                    ? nil
                    : UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: dragOffset
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: dragOffset > 1 ? 12 : 0, style: .continuous))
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
                    if wasHorizontal {
                        lastHorizontalSwipeEndedAt = Date()
                    }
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
            lastHorizontalSwipeEndedAt = .distantPast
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
        case .awaitingReview: return "等你处理"
        case .active: return "进行中"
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

// MARK: - Apple Reminder Detail Sheet

private struct AppleReminderDetailSheet: View {
    let reminder: ReminderDigest
    let referenceDate: Date
    let onDispatchToUltron: ((UltronTask) -> Void)?
    var onCompleteReminder: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var duetEmerald: Color {
        palette.isDark
            ? Color(red: 0.30, green: 0.74, blue: 0.57)
            : Color(red: 0.19, green: 0.56, blue: 0.42)
    }

    var body: some View {
        let dueText = reminder.dueLabel(relativeTo: referenceDate)

        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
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

                        Text("已连接系统「提醒事项」，在 Ultron 内打勾完成将直接同步回 Apple 提醒事项并支持撤销。")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )

                    VStack(spacing: 10) {
                        if let onCompleteReminder {
                            Button {
                                dismiss()
                                onCompleteReminder()
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.subheadline.weight(.semibold))
                                    Text("标记为已完成")
                                        .font(.subheadline.weight(.semibold))
                                }
                                .foregroundStyle(Color.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13.5)
                                .background(duetEmerald, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                        }

                        if let onDispatchToUltron {
                            Button {
                                Haptics.tap()
                                let ephemeralTask = UltronTask(
                                    title: reminder.title,
                                    note: "来自 Apple 提醒事项",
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
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .ultronScrollEdgeSoft(.vertical)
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
        .presentationDetents([.medium, .large])
        #endif
        .presentationDragIndicator(.visible)
        .modifier(CapabilitiesSheetModifier())
    }
}

// MARK: - Memory Hub View / MemoryLedgerView (1:1 Duet Frameless Documents & Memory Workbench)

typealias MemoryLedgerView = MemoryHubView

@MainActor
struct MemoryHubView: View {
    private enum WorkspaceTab: Hashable {
        case documents
        case memory
    }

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
    @ObservedObject private var observedDocuments: DocumentStore
    private let hasExternalDocuments: Bool
    private let onOpenDocument: ((UltronDocument) -> Void)?
    private let onCreateDocument: (() -> Void)?

    private static let fallbackRhythm = LifeRhythmStore(inMemory: true)
    private static let fallbackCloudSync = CloudSyncEngine(inMemory: true)
    private static let fallbackDocumentStore = DocumentStore(inMemory: true)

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

    @State private var activeTab: WorkspaceTab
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
        onSyncNow: (() -> Void)? = nil,
        documentStore: DocumentStore? = nil,
        onOpenDocument: ((UltronDocument) -> Void)? = nil,
        onCreateDocument: (() -> Void)? = nil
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
        self._observedDocuments = ObservedObject(wrappedValue: documentStore ?? Self.fallbackDocumentStore)
        self.hasExternalDocuments = documentStore != nil
        self.onOpenDocument = onOpenDocument
        self.onCreateDocument = onCreateDocument
        self._activeTab = State(initialValue: documentStore != nil ? .documents : .memory)
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var monochromeToggleTint: Color {
        palette.isDark
            ? Color(red: 0.48, green: 0.455, blue: 0.425)
            : Color(red: 0.145, green: 0.138, blue: 0.130)
    }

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
                topWorkbenchHeader

                if activeTab == .documents {
                    documentsContent
                        .transition(.opacity)
                } else {
                    memoryWorkspaceContent(summary: summary)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            // Reserve constant bottom breathing room (>= 96pt) above the independent floating 3-tab dock overlay.
            .padding(.bottom, 116)
            .frame(maxWidth: .infinity)
        }
        .scrollDisabled(scrollDisabled)
        .ultronScrollEdgeSoft(.vertical)
        .modifier(HubScrollTrackerModifier(onMetricsChange: onScrollMetricsChange))
        .background(palette.paper.ignoresSafeArea())
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: activeTab)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: displayMode)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: selectedCategory)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: memory.entries)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: observedDocuments.documents)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: showSnippetPreview)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: expandedProvenanceIDs)
        .onChange(of: addRequestTrigger) { _, _ in
            Haptics.tap()
            if activeTab == .documents, let onCreateDocument {
                onCreateDocument()
            } else {
                editorMode = .create(defaultCategory: selectedCategory ?? .style)
            }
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

    // MARK: - Minimalist 1-Line Frameless Segment Switch & Quiet Sync Line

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
        case .idle: return cloudSync.hasPendingChanges ? Color.amberWarm : palette.tertiaryInk
        case .syncing: return palette.secondaryInk
        case .synced: return cloudSync.hasPendingChanges ? Color.amberWarm : palette.tertiaryInk
        case .offline: return Color.amberWarm
        }
    }

    private var quietSyncStatusText: String {
        switch cloudSync.status {
        case .synced where !cloudSync.hasPendingChanges:
            return "已同步至 VPS · Google Drive 每日加密备份"
        case .syncing:
            return "正在同步至 VPS · Google Drive 每日加密备份"
        case .offline:
            return "离线暂存 · 连网后自动同步至 VPS"
        case .synced, .idle:
            return cloudSync.hasPendingChanges
                ? "有待同步变更 · 轻点立即同步至 VPS"
                : "已同步至 VPS · Google Drive 每日加密备份"
        }
    }

    private var topWorkbenchHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 20) {
                framelessTabButton(title: "文档", tab: .documents)
                framelessTabButton(title: "记忆与规则", tab: .memory)

                Spacer(minLength: 8)

                HStack(spacing: 12) {
                    if hasCloudSync {
                        Button {
                            guard !isCloudSyncing else { return }
                            Haptics.soft()
                            onSyncNow?()
                        } label: {
                            Image(systemName: cloudSyncIcon)
                                .font(.system(size: 15.5, weight: .regular))
                                .foregroundStyle(cloudSyncTint)
                                .symbolEffect(.pulse, options: .repeating, isActive: isCloudSyncing && !reduceMotion)
                                .frame(width: 30, height: 30)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isCloudSyncing || onSyncNow == nil)
                        .accessibilityLabel(isCloudSyncing ? "正在同步" : "立即同步至 VPS")
                    }

                    Button {
                        Haptics.tap()
                        if activeTab == .documents, let onCreateDocument {
                            onCreateDocument()
                        } else {
                            editorMode = .create(defaultCategory: selectedCategory ?? .style)
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17.5, weight: .regular))
                            .foregroundStyle(palette.ink.opacity(0.76))
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(activeTab == .documents && onCreateDocument == nil && !hasExternalDocuments)
                    .accessibilityLabel(activeTab == .documents ? "新建文档" : "新增记忆或规则")
                }
            }

            if hasCloudSync {
                Button {
                    guard !isCloudSyncing else { return }
                    Haptics.soft()
                    onSyncNow?()
                } label: {
                    Text(quietSyncStatusText)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isCloudSyncing || onSyncNow == nil)
                .accessibilityLabel("\(quietSyncStatusText)，轻点手动同步")
            }
        }
    }

    private func framelessTabButton(title: String, tab: WorkspaceTab) -> some View {
        let isSelected = activeTab == tab
        return Button {
            guard activeTab != tab else { return }
            Haptics.soft()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                activeTab = tab
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 17, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? palette.ink : palette.tertiaryInk)
                    .lineLimit(1)

                Rectangle()
                    .fill(isSelected ? palette.ink : Color.clear)
                    .frame(height: 1.75)
            }
            .fixedSize(horizontal: true, vertical: false)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Tab A: Documents Minimalist List

    @ViewBuilder
    private var documentsContent: some View {
        let docs = observedDocuments.documents

        if docs.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("暂无文档")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(palette.secondaryInk)

                Text("与 Ultron 整理的清单、计划或纪要会自动保存在这里，支持随时勾选与跨设备同步。")
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)

                if let onCreateDocument {
                    Button {
                        Haptics.tap()
                        onCreateDocument()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                            Text("新建文档")
                                .font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(palette.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8.5)
                        .background(palette.surface, in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(palette.hairline, lineWidth: 0.65)
                        )
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    .padding(.top, 2)
                }
            }
            .padding(.top, 18)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(docs.enumerated()), id: \.element.id) { index, doc in
                    if index > 0 {
                        Rectangle()
                            .fill(palette.hairline)
                            .frame(height: 0.5)
                            .padding(.leading, 34)
                    }
                    documentFlatRow(doc)
                }
            }
            .padding(.top, 2)
        }
    }

    private func documentFlatRow(_ doc: UltronDocument) -> some View {
        let progress = doc.checklistProgress
        let dateText = Self.formatChronicleDate(doc.updatedAt)
        var metaParts: [String] = [dateText]
        if let channel = doc.channelName?.trimmingCharacters(in: .whitespacesAndNewlines), !channel.isEmpty {
            metaParts.append(channel)
        }
        if progress.total > 0 {
            metaParts.append("\(progress.completed)/\(progress.total)")
        } else if doc.version > 1 {
            metaParts.append("v\(doc.version)")
        }

        return Button {
            Haptics.tap()
            onOpenDocument?(doc)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: doc.kind.icon)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(palette.secondaryInk)
                    .frame(width: 22, height: 22)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3.5) {
                    Text(verbatim: doc.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)

                    Text(verbatim: metaParts.joined(separator: " · "))
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.tertiaryInk.opacity(0.60))
                    .padding(.top, 5)
            }
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let onOpenDocument {
                Button {
                    Haptics.tap()
                    onOpenDocument(doc)
                } label: {
                    Label("打开文档", systemImage: "doc.text")
                }
            }
            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    observedDocuments.togglePin(id: doc.id)
                }
            } label: {
                Label(doc.pinned ? "取消固定" : "固定置顶", systemImage: doc.pinned ? "pin.slash" : "pin")
            }
            Button {
                Haptics.success()
                MessageBody.copy("# \(doc.title)\n\n\(doc.content)")
            } label: {
                Label("复制 Markdown", systemImage: "doc.on.doc")
            }
            Divider()
            Button(role: .destructive) {
                Haptics.warning()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    observedDocuments.delete(id: doc.id)
                }
            } label: {
                Label("删除文档", systemImage: "trash")
            }
        }
    }

    // MARK: - Tab B: De-Boxed Memory & Rules View

    private func memoryWorkspaceContent(summary: DerivedCache.EntriesSummary) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                ForEach(MemoryDisplayMode.allCases) { mode in
                    let isSelected = displayMode == mode
                    Button {
                        guard displayMode != mode else { return }
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            displayMode = mode
                        }
                    } label: {
                        Text(mode.title)
                            .font(.footnote.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? palette.ink : palette.tertiaryInk)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 8)

                if summary.activeSnippet != nil {
                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            showSnippetPreview.toggle()
                        }
                    } label: {
                        Text(showSnippetPreview ? "收起明文" : "预览明文")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if showSnippetPreview, let snippet = summary.activeSnippet {
                Text(snippet)
                    .font(.caption)
                    .foregroundStyle(palette.ink.opacity(0.86))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(
                        palette.codeSurface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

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
    }

    // MARK: - Mode 1: Frameless Chronicle Timeline

    @ViewBuilder
    private func chronicleContent(sections: [ChronicleSection]) -> some View {
        let rhythmCue = thisWeekRhythmCue

        if sections.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if let rhythmCue {
                    Text("生活节律 · \(rhythmCue)")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                }

                Text("暂无记忆或规则")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(palette.secondaryInk)

                Text("记下你的沟通习惯、作息规律或行为边界，可随时逐条开关、追溯来源或撤销。")
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(3.5)

                Button {
                    Haptics.tap()
                    editorMode = .create(defaultCategory: .style)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                        Text("写下第一条记忆")
                            .font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8.5)
                    .background(palette.surface, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .padding(.top, 2)
            }
            .padding(.top, 10)
        } else {
            let hasThisWeekSection = sections.contains(where: { $0.id == "this-week" })

            VStack(alignment: .leading, spacing: 22) {
                if !hasThisWeekSection, let rhythmCue {
                    Text("本周 · \(rhythmCue)")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(section.title) · \(section.entries.count)")
                    .font(.system(size: 14, weight: .regular).monospacedDigit())
                    .foregroundStyle(palette.secondaryInk)
                    .contentTransition(.numericText(value: Double(section.entries.count)))

                if let rhythmCue {
                    Text("· \(rhythmCue)")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 0)
            }

            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        Rectangle()
                            .fill(palette.hairline)
                            .frame(height: 0.5)
                    }
                    framelessMemoryRow(entry)
                }
            }
        }
    }

    private func framelessMemoryRow(_ entry: MemoryEntry) -> some View {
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

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 6) {
                    Text(entry.category.rawValue)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(entry.enabled ? accent : palette.tertiaryInk)

                    Text("·")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk.opacity(0.65))

                    Text(Self.formatChronicleDate(entry.updatedAt))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                }

                Spacer(minLength: 4)

                Toggle("", isOn: toggleBinding)
                    .labelsHidden()
                    .tint(monochromeToggleTint)
                    .scaleEffect(0.82, anchor: .trailing)
                    .accessibilityLabel("启用记忆：\(entry.trimmedText)")
            }

            Button {
                Haptics.tap()
                editorMode = .edit(entry)
            } label: {
                Text(entry.trimmedText)
                    .font(.system(size: 15))
                    .foregroundStyle(entry.enabled ? palette.ink : palette.tertiaryInk)
                    .lineSpacing(3.5)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hasProvenance || onAskAboutMemory != nil {
                HStack(spacing: 12) {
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
                            HStack(spacing: 4) {
                                Text(Self.provenanceCapsuleLabel(for: provenance))
                                    .font(.caption)
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8.5, weight: .medium))
                                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            }
                            .foregroundStyle(palette.tertiaryInk)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else if let onAskAboutMemory {
                        Button {
                            Haptics.tap()
                            onAskAboutMemory(entry)
                        } label: {
                            Text("和 Ultron 回顾")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryInk)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer(minLength: 4)

                    Button {
                        Haptics.warning()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            memory.remove(id: entry.id)
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(palette.tertiaryInk.opacity(0.75))
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("删除这条记忆")
                }
            }

            if isExpanded, let provenance, !provenance.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if let snippet = provenance.snippet, !snippet.isEmpty {
                        Text("「\(snippet)」")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) {
                                Rectangle()
                                    .fill(palette.hairline)
                                    .frame(width: 2)
                            }
                    }

                    if let onAskAboutMemory {
                        Button {
                            Haptics.tap()
                            onAskAboutMemory(entry)
                        } label: {
                            Text("和 Ultron 回顾这条记忆 →")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.secondaryInk)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.vertical, 13)
        .contextMenu {
            memoryCardContextMenu(for: entry)
        }
    }

    // MARK: - Mode 2: Frameless Category Ledger & Rules Management

    private func categoryContent(
        summary: DerivedCache.EntriesSummary,
        filteredEntries: [MemoryEntry]
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            categoryFilterStrip(categoryCounts: summary.categoryCounts)
            entriesSection(filteredEntries: filteredEntries, hasRules: summary.hasRules)
        }
    }

    private func categoryFilterStrip(categoryCounts: [MemoryCategory: Int]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                hubFilterTab(
                    title: "全部",
                    count: memory.entries.count,
                    isSelected: selectedCategory == nil
                ) {
                    selectCategory(nil)
                }

                ForEach(MemoryCategory.allCases) { category in
                    hubFilterTab(
                        title: category.rawValue,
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

    private func hubFilterTab(
        title: String,
        count: Int,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.footnote.weight(isSelected ? .semibold : .regular))
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .opacity(isSelected ? 0.78 : 0.60)
                }
            }
            .foregroundStyle(isSelected ? palette.ink : palette.tertiaryInk)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func entriesSection(filteredEntries: [MemoryEntry], hasRules: Bool) -> some View {
        if filteredEntries.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(selectedCategory == nil ? "暂无偏好或规则" : "「\(selectedCategory?.rawValue ?? "")」下暂无条目")
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(palette.secondaryInk)

                Text("记下你的沟通习惯、作息规律或行为规则，让 Hermes 的每次回复都更贴合你的节奏。")
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
                    .lineSpacing(3.5)

                Button {
                    Haptics.tap()
                    editorMode = .create(defaultCategory: selectedCategory ?? .style)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                        Text(selectedCategory == .rule ? "添加一条规则" : "添加一条偏好")
                            .font(.subheadline.weight(.medium))
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8.5)
                    .background(palette.surface, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .padding(.top, 2)
            }
            .padding(.top, 8)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("\(selectedCategory?.rawValue ?? "全部") · \(filteredEntries.count)")
                        .font(.system(size: 14, weight: .regular).monospacedDigit())
                        .foregroundStyle(palette.secondaryInk)
                        .contentTransition(.numericText(value: Double(filteredEntries.count)))
                    Spacer()
                    if selectedCategory != .rule && !hasRules {
                        Button {
                            Haptics.tap()
                            editorMode = .create(defaultCategory: .rule)
                        } label: {
                            Text("+ 添加规则")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .buttonStyle(.plain)
                    }
                }

                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 {
                            Rectangle()
                                .fill(palette.hairline)
                                .frame(height: 0.5)
                        }
                        framelessMemoryRow(entry)
                    }
                }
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

private struct NewRoutineSheet: View {
    let onSubmit: (_ prompt: String, _ date: Date, _ repeatKind: RoutineRepeatKind) async -> String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var prompt: String = ""
    @State private var scheduledDate: Date = NewRoutineSheet.defaultInitialDate()
    @State private var repeatKind: RoutineRepeatKind = .once
    @State private var isSubmitting = false
    @State private var errorText: String? = nil
    @FocusState private var promptFocused: Bool

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var trimmedPrompt: String {
        prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        !trimmedPrompt.isEmpty
            && !isSubmitting
            && (repeatKind != .once || scheduledDate > Date())
    }

    private static func defaultInitialDate() -> Date {
        let cal = Calendar.current
        let now = Date()
        if let nextHour = cal.date(byAdding: .hour, value: 1, to: now) {
            let comps = cal.dateComponents([.year, .month, .day, .hour], from: nextHour)
            if let rounded = cal.date(from: comps), rounded > now {
                return rounded
            }
        }
        return now.addingTimeInterval(3600)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    promptCard
                    repeatAndTimeCard

                    if let errorText, !errorText.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.amberWarm)
                                .padding(.top, 1.5)
                            Text(verbatim: errorText)
                                .font(.footnote)
                                .foregroundStyle(palette.ink)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.amberWash, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .ultronScrollEdgeSoft(.vertical)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle("新建定时任务")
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
                    .disabled(isSubmitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        commit()
                    } label: {
                        if isSubmitting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("确定")
                                .fontWeight(.semibold)
                        }
                    }
                    .foregroundStyle(canSubmit ? Color.vermilion : palette.tertiaryInk)
                    .disabled(!canSubmit)
                }
            }
            .interactiveDismissDisabled(isSubmitting)
        }
        .tint(Color.vermilion)
        .presentationDragIndicator(.visible)
        .modifier(CapabilitiesSheetModifier())
    }

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                Text("内容")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)

                TextField("例如：每天早上汇总今日日程和重点待办", text: $prompt, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .foregroundStyle(palette.ink)
                    .lineLimit(3...7)
                    .focused($promptFocused)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(
                        promptFocused ? palette.focusBorder : palette.hairline,
                        lineWidth: promptFocused ? 1.1 : 0.65
                    )
            )

            if !trimmedPrompt.isEmpty {
                Text("任务名称：\(RoutineJob.derivedName(from: trimmedPrompt))")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.horizontal, 6)
            } else {
                Text("必填，任务名称自动取内容前 20 个字。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.horizontal, 6)
            }
        }
        .animation(
            UltronMotion.resolve(UltronMotion.composer, reduceMotion: reduceMotion),
            value: promptFocused
        )
    }

    private var repeatAndTimeCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("重复")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)

                Picker("重复", selection: $repeatKind) {
                    ForEach(RoutineRepeatKind.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.6)

            if repeatKind == .once {
                DatePicker(
                    "时间",
                    selection: $scheduledDate,
                    in: Date()...,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.ink)
                .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
            } else {
                DatePicker(
                    "时间",
                    selection: $scheduledDate,
                    displayedComponents: .hourAndMinute
                )
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.ink)
                .environment(\.locale, Locale(identifier: "zh_Hans_CN"))
            }
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
        .onChange(of: repeatKind) { _, newValue in
            guard newValue == .once, scheduledDate <= Date() else { return }
            scheduledDate = Self.defaultInitialDate()
        }
    }

    private func commit() {
        guard canSubmit else { return }
        Haptics.tap()
        promptFocused = false
        isSubmitting = true
        errorText = nil
        let capturedPrompt = trimmedPrompt
        let capturedDate = scheduledDate
        let capturedRepeat = repeatKind

        Task { @MainActor in
            let failure = await onSubmit(capturedPrompt, capturedDate, capturedRepeat)
            isSubmitting = false
            if let failure {
                Haptics.warning()
                errorText = failure
            } else {
                Haptics.success()
                dismiss()
            }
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
