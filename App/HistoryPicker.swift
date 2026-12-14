import SwiftUI

/// Pure Claude Duet channel drawer:
/// `全部 · 您的主频道` pinned first → tree of project channels (+ legacy non-empty conversations folded in as channels)
/// → `+ 新建频道` → a soft collapsible `已归档 N >` row with one-tap `↺` restore.
/// Empty sessions are never surfaced as their own section.
struct HistoryPicker: View {
    var items: [Conversation]
    var trashItems: [Conversation]
    var current: String?
    var loading: Bool
    var trashLoading: Bool
    var error: String
    var trashError: String
    @ObservedObject var channels: ChannelStore
    var select: (Conversation) -> Void
    var newChat: () -> Void
    var reload: () -> Void
    var loadTrash: () -> Void
    var archive: (Conversation, Bool) -> Void
    /// Permanent removal from the server; offered only when provided.
    var delete: ((Conversation) -> Void)? = nil
    var createChannel: () -> Void
    var editChannel: (Conversation) -> Void
    /// Retained for backward compatibility with existing callers; the active channel context menu no longer exposes a primary toggle.
    var setPrimary: (Conversation) -> Void
    var isDrawer: Bool = false
    /// Enables top-to-bottom staggered channel row fade-in when the drawer opens.
    var animateRowEntrance: Bool = false
    var onClose: (() -> Void)? = nil
    var onEditInstructions: ((Conversation) -> Void)? = nil
    var onCustomizeChannel: ((Conversation) -> Void)? = nil
    var unreadIDs: Set<String> = []
    /// Opens the primary channel. Defaults to selecting the bound primary conversation, or `newChat` when none exists yet.
    var selectPrimary: (() -> Void)? = nil
    /// Restores an archived channel. Defaults to `archive(item, false)`.
    var restoreArchived: ((Conversation) -> Void)? = nil
    /// Optional quiet sync caption (e.g. `CloudSyncEngine.statusSummary`).
    var syncSummary: String? = nil
    /// Indicates archived items have already been fetched from the server; when `true` and `trashItems` is empty, hides the empty `已归档` section.
    var hasLoadedTrash: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var confirmDelete: Conversation?
    @State private var showArchived = false
    @State private var showAllLegacy = false
    @State private var rowsRevealed = false

    private let collapsedLegacyLimit = 6

    init(
        items: [Conversation],
        trashItems: [Conversation],
        current: String?,
        loading: Bool,
        trashLoading: Bool,
        error: String,
        trashError: String,
        channels: ChannelStore,
        select: @escaping (Conversation) -> Void,
        newChat: @escaping () -> Void,
        reload: @escaping () -> Void,
        loadTrash: @escaping () -> Void,
        archive: @escaping (Conversation, Bool) -> Void,
        delete: ((Conversation) -> Void)? = nil,
        createChannel: @escaping () -> Void = {},
        editChannel: @escaping (Conversation) -> Void = { _ in },
        setPrimary: @escaping (Conversation) -> Void = { _ in },
        isDrawer: Bool = false,
        animateRowEntrance: Bool = false,
        onClose: (() -> Void)? = nil,
        onEditInstructions: ((Conversation) -> Void)? = nil,
        onCustomizeChannel: ((Conversation) -> Void)? = nil,
        unreadIDs: Set<String> = [],
        selectPrimary: (() -> Void)? = nil,
        restoreArchived: ((Conversation) -> Void)? = nil,
        syncSummary: String? = nil,
        hasLoadedTrash: Bool = false
    ) {
        self.items = items
        self.trashItems = trashItems
        self.current = current
        self.loading = loading
        self.trashLoading = trashLoading
        self.error = error
        self.trashError = trashError
        self._channels = ObservedObject(wrappedValue: channels)
        self.select = select
        self.newChat = newChat
        self.reload = reload
        self.loadTrash = loadTrash
        self.archive = archive
        self.delete = delete
        self.createChannel = createChannel
        self.editChannel = editChannel
        self.setPrimary = setPrimary
        self.isDrawer = isDrawer
        self.animateRowEntrance = animateRowEntrance
        self.onClose = onClose
        self.onEditInstructions = onEditInstructions
        self.onCustomizeChannel = onCustomizeChannel
        self.unreadIDs = unreadIDs
        self.selectPrimary = selectPrimary
        self.restoreArchived = restoreArchived
        self.syncSummary = syncSummary
        self.hasLoadedTrash = hasLoadedTrash
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    private var shouldStaggerRows: Bool {
        isDrawer && animateRowEntrance && !reduceMotion
    }

    private var areRowsRevealed: Bool {
        !shouldStaggerRows || rowsRevealed
    }

    private func closePicker() {
        if let onClose {
            onClose()
        } else if !isDrawer {
            dismiss()
        }
    }

    // MARK: - Drawer Model (computed once per body pass)

    private struct ChannelEntry: Identifiable {
        let item: Conversation
        let profile: ChannelProfile?
        var id: String { item.id }
    }

    private struct DrawerModel {
        /// Primary conversation (bound or synthesized from the primary profile); `nil` before the first message.
        let primaryItem: Conversation?
        let primaryProfile: ChannelProfile?
        let projects: [ChannelEntry]
        let legacy: [ChannelEntry]
    }

    private func buildModel() -> DrawerModel {
        let archivedIDs = Set(trashItems.map(\.id))
        let activeItems = items.filter { !archivedIDs.contains($0.id) }
        let pinned = channels.pinnedProfiles(matching: activeItems)
        let primaryMatch = pinned.first { $0.1.isPrimary }
        let projects = pinned
            .filter { !$0.1.isPrimary }
            .map { ChannelEntry(item: $0.0, profile: $0.1) }

        // Only associate「全部」with a real, active (unarchived) session so an archived primary never leaves a ghost row.
        let primaryItem = primaryMatch?.0
        let primaryProfile = primaryMatch?.1

        var pinnedIDs = Set(projects.map(\.id))
        if let primaryItem { pinnedIDs.insert(primaryItem.id) }
        let legacy = activeItems
            .filter { !$0.isEmpty && !pinnedIDs.contains($0.id) }
            .map { ChannelEntry(item: $0, profile: nil) }

        return DrawerModel(primaryItem: primaryItem, primaryProfile: primaryProfile, projects: projects, legacy: legacy)
    }

    private func searchResults(in model: DrawerModel) -> [ChannelEntry] {
        guard isSearching else { return [] }
        var results: [ChannelEntry] = []
        if let primaryItem = model.primaryItem,
           ChannelStore.primaryChannelName.localizedCaseInsensitiveContains(trimmedQuery)
            || primaryItem.matches(trimmedQuery)
            || (model.primaryProfile?.matches(trimmedQuery) ?? false) {
            results.append(ChannelEntry(item: primaryItem, profile: model.primaryProfile))
        }
        for entry in model.projects + model.legacy {
            if entry.item.matches(trimmedQuery) || (entry.profile?.matches(trimmedQuery) ?? false) {
                results.append(entry)
            }
        }
        return results
    }

    private func isUnread(_ item: Conversation) -> Bool {
        guard item.id != current else { return false }
        return unreadIDs.contains(item.id) || channels.isUnread(item.id)
    }

    private var treeLineColor: Color {
        palette.isDark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.12)
    }

    private func openPrimary(_ model: DrawerModel) {
        Haptics.tap()
        if let selectPrimary {
            selectPrimary()
        } else if let primaryItem = model.primaryItem {
            select(primaryItem)
        } else {
            newChat()
        }
        if model.primaryItem == nil || selectPrimary != nil {
            closePicker()
        }
    }

    private func restore(_ item: Conversation) {
        Haptics.success()
        if let restoreArchived {
            restoreArchived(item)
        } else {
            archive(item, false)
        }
    }

    var body: some View {
        let model = buildModel()
        NavigationStack {
            Group {
                if isDrawer {
                    VStack(spacing: 0) {
                        drawerHeader
                        drawerSearchBar
                        channelList(model)
                    }
                    .background(palette.drawerPlane.ignoresSafeArea())
                    .task {
                        guard shouldStaggerRows, !rowsRevealed else { return }
                        try? await Task.sleep(for: .milliseconds(16))
                        guard !Task.isCancelled else { return }
                        rowsRevealed = true
                    }
                    #if os(iOS)
                    .toolbar(.hidden, for: .navigationBar)
                    #endif
                } else {
                    channelList(model)
                        .searchable(text: $query, prompt: "搜索频道")
                        .navigationTitle("频道")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.large)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button {
                                    Haptics.tap()
                                    createChannel()
                                } label: {
                                    Image(systemName: "plus")
                                        .foregroundStyle(palette.ink)
                                }
                                .accessibilityLabel("新建频道")
                            }
                            if loading && !items.isEmpty {
                                ToolbarItem(placement: .automatic) {
                                    PulseDot(color: .jade, size: 6, active: true)
                                        .accessibilityLabel("正在更新频道")
                                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                                }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") {
                                    Haptics.tap()
                                    closePicker()
                                }
                                .fontWeight(.medium)
                                .foregroundStyle(Color.vermilion)
                            }
                        }
                }
            }
            .alert(
                "删除这个频道？",
                isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                presenting: confirmDelete
            ) { item in
                Button("取消", role: .cancel) {}
                Button("删除", role: .destructive) {
                    delete?(item)
                }
            } message: { item in
                Text("「\(channels.displayName(for: item))」和里面的对话会从 Hermes 服务器删掉，删了就找不回来了。")
            }
        }
        .tint(Color.vermilion)
        .modifier(HistoryPresentationModifier(isDrawer: isDrawer))
    }

    // MARK: - Drawer Chrome

    private var drawerHeader: some View {
        HStack(spacing: 10) {
            AssistantMark(breathing: loading && !items.isEmpty)
                .frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text("Ultron")
                    .font(.system(size: 19, weight: .semibold, design: .serif))
                    .foregroundStyle(palette.ink)
                if let syncSummary, !syncSummary.isEmpty {
                    Text(syncSummary)
                        .font(.caption2)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            if loading && !items.isEmpty {
                PulseDot(color: .jade, size: 5.5, active: true)
                    .accessibilityLabel("正在更新频道")
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
            Spacer(minLength: 8)
            Button {
                Haptics.tap()
                createChannel()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .floatingCircleSurface(palette, size: 34)
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .accessibilityLabel("新建频道")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var drawerSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .regular))
                .foregroundStyle(palette.tertiaryInk)
            TextField("搜索频道", text: $query)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                #if os(iOS)
                .submitLabel(.search)
                #endif
            if !query.isEmpty {
                Button {
                    Haptics.soft()
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.tertiaryInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.6)
        )
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    // MARK: - Row Backgrounds

    @ViewBuilder
    private func rowBackground(
        isCurrent: Bool,
        tint: ChannelTint? = nil,
        cornerRadius: CGFloat = 12,
        elevatedCard: Bool = false
    ) -> some View {
        let wash = tint?.wash(for: scheme) ?? palette.vermilionWash

        if isDrawer {
            // Only the current channel carries a fill; everything else sits directly on the plane.
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(isCurrent ? palette.drawerSelection : Color.clear)
                .padding(.horizontal, 10)
                .padding(.vertical, 1.5)
        } else {
            isCurrent ? wash : palette.surface
        }
    }

    private var channelRowInsets: EdgeInsets {
        isDrawer
            ? EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 18)
            : EdgeInsets(top: 8.5, leading: 16, bottom: 8.5, trailing: 16)
    }

    private var shouldShowArchivedSection: Bool {
        if !trashItems.isEmpty || trashLoading || !trashError.isEmpty || showArchived {
            return true
        }
        return !hasLoadedTrash
    }

    // MARK: - Channel Drawer List

    private func channelList(_ model: DrawerModel) -> some View {
        List {
            if !error.isEmpty {
                errorSection
            }

            if isSearching {
                searchSection(searchResults(in: model), primaryID: model.primaryItem?.id)
            } else {
                let visibleLegacyCount = (showAllLegacy || model.legacy.count <= collapsedLegacyLimit)
                    ? model.legacy.count
                    : min(model.legacy.count, collapsedLegacyLimit)
                let hasLegacyToggle = (model.legacy.count - visibleLegacyCount) > 0
                    || (showAllLegacy && model.legacy.count > collapsedLegacyLimit)
                let showLoadingRow = loading && items.isEmpty
                let archivedStartIndex = 1 + model.projects.count + visibleLegacyCount + (hasLegacyToggle ? 1 : 0) + (showLoadingRow ? 1 : 0) + 1
                channelsSection(model)
                if shouldShowArchivedSection {
                    archivedSection(startRowIndex: archivedStartIndex)
                }
            }
        }
        .modifier(HistoryListStyleModifier(isDrawer: isDrawer))
        .scrollContentBackground(.hidden)
        .ultronScrollEdgeSoft(.vertical)
        .background((isDrawer ? palette.drawerPlane : palette.paper).ignoresSafeArea())
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: channels.profiles
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: showArchived
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: showAllLegacy
        )
        .animation(
            UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
            value: trashItems.count
        )
        .onChange(of: trashItems.count) { oldCount, newCount in
            if newCount == 0 && oldCount > 0 && hasLoadedTrash && showArchived && !trashLoading && trashError.isEmpty {
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    showArchived = false
                }
            }
        }
        .refreshable {
            reload()
            if showArchived {
                loadTrash()
            }
        }
    }

    // MARK: - Sections

    private var errorSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark")
                        .foregroundStyle(Color.amberWarm)
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                }
                Button {
                    Haptics.tap()
                    reload()
                } label: {
                    Label("重新读取", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.vermilion)
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 6)
            .listRowBackground(isDrawer ? palette.surfaceSoft : palette.surface)
        }
    }

    private func channelsSection(_ model: DrawerModel) -> some View {
        let primaryIsCurrent: Bool = {
            if let primaryItem = model.primaryItem {
                return primaryItem.id == current
            }
            return current == nil
        }()
        let visibleLegacy = (showAllLegacy || model.legacy.count <= collapsedLegacyLimit)
            ? model.legacy
            : Array(model.legacy.prefix(collapsedLegacyLimit))
        let hiddenLegacyCount = model.legacy.count - visibleLegacy.count
        let treeEntries = model.projects + visibleLegacy
        let hasLegacyToggle = hiddenLegacyCount > 0 || (showAllLegacy && model.legacy.count > collapsedLegacyLimit)
        let showLoadingRow = loading && items.isEmpty
        let legacyToggleIndex = 1 + treeEntries.count
        let loadingRowIndex = legacyToggleIndex + (hasLegacyToggle ? 1 : 0)
        let createChannelIndex = loadingRowIndex + (showLoadingRow ? 1 : 0)

        return Section {
            // 1. 全部 · 您的主频道 — always the first row, even before the first message.
            PrimaryChannelRow(
                item: model.primaryItem,
                profile: model.primaryProfile,
                isCurrent: primaryIsCurrent,
                isUnread: model.primaryItem.map(isUnread) ?? false,
                palette: palette,
                action: { openPrimary(model) }
            )
            .modifier(DrawerRowStaggerModifier(revealed: areRowsRevealed, index: 0, reduceMotion: reduceMotion))
            .listRowBackground(
                rowBackground(
                    isCurrent: primaryIsCurrent,
                    tint: model.primaryProfile?.tint ?? .vermilion,
                    cornerRadius: 14,
                    elevatedCard: true
                )
                .modifier(DrawerRowStaggerModifier(revealed: areRowsRevealed, index: 0, reduceMotion: reduceMotion))
            )
            .listRowSeparator(.hidden)
            .listRowInsets(
                isDrawer
                    ? EdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18)
                    : EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
            )
            .contextMenu {
                if let primaryItem = model.primaryItem {
                    primaryContextMenu(for: primaryItem)
                }
            }

            // 2. Project channels + legacy conversations folded in as channels (tree guide).
            ForEach(Array(treeEntries.enumerated()), id: \.element.id) { idx, entry in
                let rowIndex = 1 + idx
                let isCurrent = entry.item.id == current
                ProjectChannelRow(
                    item: entry.item,
                    profile: entry.profile,
                    treeLineColor: treeLineColor,
                    isCurrent: isCurrent,
                    isUnread: isUnread(entry.item),
                    palette: palette,
                    action: {
                        Haptics.tap()
                        select(entry.item)
                    }
                )
                .modifier(DrawerRowStaggerModifier(revealed: areRowsRevealed, index: rowIndex, reduceMotion: reduceMotion))
                .listRowBackground(
                    rowBackground(isCurrent: isCurrent, tint: entry.profile?.tint ?? .stone, cornerRadius: 12)
                        .modifier(DrawerRowStaggerModifier(revealed: areRowsRevealed, index: rowIndex, reduceMotion: reduceMotion))
                )
                .listRowSeparator(.hidden)
                .listRowInsets(channelRowInsets)
                .contextMenu {
                    conversationContextMenu(for: entry.item, profile: entry.profile)
                }
            }

            if hasLegacyToggle {
                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        showAllLegacy.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        ChannelTreeBranch(isLast: false, color: treeLineColor)
                            .frame(width: 24, height: 24)
                        Text(showAllLegacy ? "收起" : "其余 \(hiddenLegacyCount) 个频道")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.tertiaryInk)
                        Image(systemName: showAllLegacy ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.tertiaryInk)
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .modifier(DrawerRowStaggerModifier(revealed: areRowsRevealed, index: legacyToggleIndex, reduceMotion: reduceMotion))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(channelRowInsets)
            }

            if showLoadingRow {
                HStack(spacing: 8) {
                    ChannelTreeBranch(isLast: false, color: treeLineColor)
                        .frame(width: 24, height: 24)
                    PulseDot(color: .jade, size: 5.5, active: true)
                    Text("正在通过私网读取频道…")
                        .font(.footnote)
                        .foregroundStyle(palette.tertiaryInk)
                    Spacer(minLength: 4)
                }
                .modifier(DrawerRowStaggerModifier(revealed: areRowsRevealed, index: loadingRowIndex, reduceMotion: reduceMotion))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(channelRowInsets)
            }

            // 3. + 新建频道 anchored at the bottom of the tree.
            Button {
                Haptics.tap()
                createChannel()
            } label: {
                HStack(spacing: 8) {
                    ChannelTreeBranch(isLast: true, color: treeLineColor)
                        .frame(width: 24, height: 28)
                    ZStack {
                        Circle()
                            .fill(palette.surfaceSoft.opacity(0.75))
                        Circle()
                            .stroke(palette.hairline, lineWidth: 0.7)
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(palette.secondaryInk)
                    }
                    .frame(width: 26, height: 26)
                    Text("新建频道")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer(minLength: 4)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(DrawerRowStaggerModifier(revealed: areRowsRevealed, index: createChannelIndex, reduceMotion: reduceMotion))
            .listRowBackground(isDrawer ? Color.clear : palette.surface)
            .listRowSeparator(.hidden)
            .listRowInsets(
                isDrawer
                    ? EdgeInsets(top: 5.5, leading: 18, bottom: 6, trailing: 18)
                    : EdgeInsets(top: 8.5, leading: 16, bottom: 9, trailing: 16)
            )
            .accessibilityLabel("新建频道")
        } header: {
            Text("频道")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.secondaryInk)
                .textCase(nil)
                .modifier(DrawerRowStaggerModifier(revealed: areRowsRevealed, index: 0, reduceMotion: reduceMotion))
        }
    }

    @ViewBuilder
    private func searchSection(_ results: [ChannelEntry], primaryID: String?) -> some View {
        Section {
            if results.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(palette.tertiaryInk)
                    Text("没有找到匹配的频道")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                ForEach(results) { entry in
                    let isCurrent = entry.item.id == current
                    let isPrimaryEntry = entry.profile?.isPrimary == true || (primaryID != nil && entry.item.id == primaryID)
                    ConversationRow(
                        item: entry.item,
                        profile: entry.profile,
                        isCurrent: isCurrent,
                        isUnread: isUnread(entry.item),
                        isTrash: false,
                        palette: palette,
                        action: {
                            Haptics.tap()
                            select(entry.item)
                        }
                    )
                    .listRowBackground(rowBackground(isCurrent: isCurrent, tint: entry.profile?.tint))
                    .listRowSeparator(isDrawer ? .hidden : .automatic)
                    .listRowInsets(
                        isDrawer
                            ? EdgeInsets(top: 9, leading: 18, bottom: 9, trailing: 18)
                            : EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
                    )
                    .contextMenu {
                        if isPrimaryEntry {
                            primaryContextMenu(for: entry.item)
                        } else {
                            conversationContextMenu(for: entry.item, profile: entry.profile)
                        }
                    }
                }
            }
        } header: {
            Text("搜索结果")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.secondaryInk)
                .textCase(nil)
        }
    }

    // MARK: - Archived (collapsible, restore with ↺)

    private func archivedSection(startRowIndex: Int) -> some View {
        Section {
            Button {
                Haptics.soft()
                let expanding = !showArchived
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    showArchived = expanding
                }
                if expanding && (trashItems.isEmpty || !trashError.isEmpty) && !trashLoading {
                    loadTrash()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "archivebox")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(palette.tertiaryInk)
                        .frame(width: 22)
                    Text(trashItems.isEmpty ? "已归档" : "已归档 \(trashItems.count)")
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(palette.secondaryInk)
                        .contentTransition(.numericText(value: Double(trashItems.count)))
                    Spacer(minLength: 4)
                    if trashLoading && showArchived {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(showArchived ? 90 : 0))
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(DrawerRowStaggerModifier(revealed: areRowsRevealed, index: startRowIndex, reduceMotion: reduceMotion))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(channelRowInsets)
            .accessibilityLabel(trashItems.isEmpty ? "已归档" : "已归档，\(trashItems.count) 个")
            .accessibilityHint(showArchived ? "收起已归档频道" : "展开已归档频道")

            if showArchived {
                if !trashError.isEmpty {
                    HStack(spacing: 8) {
                        Text(trashError)
                            .font(.footnote)
                            .foregroundStyle(palette.secondaryInk)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button("再试一次") {
                            Haptics.tap()
                            loadTrash()
                        }
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color.vermilion)
                        .buttonStyle(.plain)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(channelRowInsets)
                } else if trashItems.isEmpty && !trashLoading {
                    Text("没有已归档的频道")
                        .font(.footnote)
                        .foregroundStyle(palette.tertiaryInk)
                        .padding(.leading, 32)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(channelRowInsets)
                }

                ForEach(trashItems) { item in
                    ArchivedChannelRow(
                        item: item,
                        profile: channels.profile(for: item.id),
                        palette: palette,
                        restore: { restore(item) }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(channelRowInsets)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .contextMenu {
                        archivedContextMenu(for: item)
                    }
                }
            }
        }
    }

    // MARK: - Shared Row Actions

    private func menuDisplayName(for item: Conversation, profile: ChannelProfile?) -> String {
        let rawName: String
        if let profileName = profile?.trimmedName, !profileName.isEmpty {
            rawName = profileName
        } else {
            rawName = channels.displayName(for: item).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let resolved = rawName.isEmpty ? "频道" : rawName
        if resolved.count > 14 {
            return String(resolved.prefix(14)) + "…"
        }
        return resolved
    }

    @ViewBuilder
    private func primaryContextMenu(for item: Conversation) -> some View {
        Section {
            Button {
                Haptics.tap()
                if let onEditInstructions {
                    onEditInstructions(item)
                } else {
                    editChannel(item)
                }
            } label: {
                Label("指令", systemImage: "doc.text")
            }

            Button {
                Haptics.tap()
                if let onCustomizeChannel {
                    onCustomizeChannel(item)
                } else {
                    editChannel(item)
                }
            } label: {
                Label("自定义 #\(ChannelStore.primaryChannelName)", systemImage: "square.and.pencil")
            }
        }
    }

    @ViewBuilder
    private func conversationContextMenu(for item: Conversation, profile: ChannelProfile?) -> some View {
        if profile?.isPrimary == true {
            primaryContextMenu(for: item)
        } else {
            Section {
                Button {
                    Haptics.tap()
                    if let onEditInstructions {
                        onEditInstructions(item)
                    } else {
                        editChannel(item)
                    }
                } label: {
                    Label("指令", systemImage: "doc.text")
                }

                Button {
                    Haptics.tap()
                    if let onCustomizeChannel {
                        onCustomizeChannel(item)
                    } else {
                        editChannel(item)
                    }
                } label: {
                    Label("自定义 #\(menuDisplayName(for: item, profile: profile))", systemImage: "square.and.pencil")
                }

                Button {
                    Haptics.soft()
                    archive(item, true)
                } label: {
                    Label("归档", systemImage: "archivebox")
                }
            }

            deleteMenuSection(for: item)
        }
    }

    @ViewBuilder
    private func archivedContextMenu(for item: Conversation) -> some View {
        Section {
            Button {
                restore(item)
            } label: {
                Label("取消归档", systemImage: "arrow.uturn.backward")
            }
        }

        deleteMenuSection(for: item)
    }

    @ViewBuilder
    private func deleteMenuSection(for item: Conversation) -> some View {
        if delete != nil {
            Section {
                Button(role: .destructive) {
                    Haptics.warning()
                    confirmDelete = item
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        }
    }
}

// MARK: - Drawer Row Staggered Fade-In

private struct DrawerRowStaggerModifier: ViewModifier {
    let revealed: Bool
    let index: Int
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .animation(
                reduceMotion
                    ? UltronMotion.reduced
                    : UltronMotion.drawerRowFade.delay(
                        UltronMotion.drawerRowDelay(index: index, reduceMotion: false)
                    ),
                value: revealed
            )
    }
}

// MARK: - Channel Rows

private struct PrimaryChannelRow: View {
    let item: Conversation?
    let profile: ChannelProfile?
    let isCurrent: Bool
    var isUnread: Bool = false
    let palette: UltronPalette
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var tint: ChannelTint { profile?.tint ?? .vermilion }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ChannelIconBadge(
                    icon: profile?.icon ?? "sparkles",
                    tint: tint,
                    size: 34,
                    emphasized: isCurrent,
                    isCircular: true,
                    symbolWeight: .medium,
                    useBubbleWash: isCurrent
                )

                HStack(spacing: 5) {
                    Text(ChannelStore.primaryChannelName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    Text("·")
                        .font(.callout)
                        .foregroundStyle(palette.tertiaryInk)
                    Text("您的主频道")
                        .font(.subheadline)
                        .foregroundStyle(isCurrent ? tint.foreground(for: scheme) : palette.secondaryInk)
                }
                .lineLimit(1)

                Spacer(minLength: 8)

                HStack(spacing: 7) {
                    if let time = compactChannelTime(item?.date) {
                        Text(time)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    if isUnread {
                        ChannelUnreadDot()
                            .transition(.opacity.combined(with: .scale(scale: 0.7)))
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("全部，您的主频道")
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}

private struct ProjectChannelRow: View {
    let item: Conversation
    let profile: ChannelProfile?
    let treeLineColor: Color
    let isCurrent: Bool
    var isUnread: Bool = false
    let palette: UltronPalette
    let action: () -> Void

    private var titleText: String {
        if let name = profile?.trimmedName, !name.isEmpty {
            return name
        }
        return item.label
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ChannelTreeBranch(isLast: false, color: treeLineColor)
                    .frame(width: 24, height: 28)

                ChannelIconBadge(
                    icon: profile?.icon ?? "bubble.left",
                    tint: profile?.tint ?? .stone,
                    size: 26,
                    emphasized: isCurrent,
                    isCircular: true,
                    symbolWeight: .regular,
                    useBubbleWash: isCurrent
                )

                Text(verbatim: titleText)
                    .font(.subheadline.weight((isCurrent || isUnread) ? .semibold : .medium))
                    .foregroundStyle(profile == nil && !isCurrent ? palette.secondaryInk : palette.ink)
                    .lineLimit(1)

                Spacer(minLength: 8)

                HStack(spacing: 7) {
                    if let time = compactChannelTime(item.date) {
                        Text(time)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    if isUnread {
                        ChannelUnreadDot()
                            .transition(.opacity.combined(with: .scale(scale: 0.7)))
                    }
                }
            }
            .padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ArchivedChannelRow: View {
    let item: Conversation
    let profile: ChannelProfile?
    let palette: UltronPalette
    let restore: () -> Void

    private var titleText: String {
        if let name = profile?.trimmedName, !name.isEmpty {
            return name
        }
        return item.label
    }

    private var iconSymbol: String {
        let trimmed = profile?.icon.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "bubble.left" : trimmed
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconSymbol)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(palette.tertiaryInk)
                .frame(width: 24, height: 24)
                .padding(.leading, 10)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: titleText)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)
                if let time = compactChannelTime(item.date) {
                    Text(time)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                }
            }

            Spacer(minLength: 8)

            Button(action: restore) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(palette.tertiaryInk)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .accessibilityLabel("取消归档「\(titleText)」")
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
    }
}

// MARK: - Compact Time Formatter

private func compactChannelTime(_ date: Date?) -> String? {
    guard let date else { return nil }
    let cal = Calendar.current
    if cal.isDateInToday(date) {
        return date.formatted(date: .omitted, time: .shortened)
    }
    if cal.isDateInYesterday(date) {
        return "昨天"
    }
    if cal.isDate(date, equalTo: Date(), toGranularity: .year) {
        return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits))
    }
    return date.formatted(.dateTime.year(.twoDigits).month(.defaultDigits).day(.defaultDigits))
}

// MARK: - Quiet Terracotta Unread Dot & Tree Branch Guide

private struct ChannelUnreadDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        ZStack {
            if !reduceMotion {
                Circle()
                    .fill(Color.vermilion.opacity(0.22))
                    .frame(width: 12, height: 12)
                    .scaleEffect(breathing ? 1.16 : 0.78)
                    .opacity(breathing ? 0.14 : 0.55)
            }
            Circle()
                .fill(Color.vermilion)
                .frame(width: 7, height: 7)
        }
        .frame(width: 12, height: 12)
        .onAppear {
            syncBreathing()
        }
        .onChange(of: reduceMotion) { _, _ in
            syncBreathing()
        }
        .accessibilityLabel("有新回复")
    }

    private func syncBreathing() {
        guard !reduceMotion else {
            breathing = false
            return
        }
        withAnimation(.easeInOut(duration: 2.1).repeatForever(autoreverses: true)) {
            breathing = true
        }
    }
}

private struct ChannelTreeBranch: View {
    let isLast: Bool
    let color: Color

    var body: some View {
        GeometryReader { geo in
            let trunkX: CGFloat = 17
            let midY = geo.size.height * 0.5
            let endX = geo.size.width
            let curveRadius: CGFloat = min(6.5, max(3, endX - trunkX))
            let topExtend: CGFloat = -11
            let bottomExtend: CGFloat = geo.size.height + 11

            Path { path in
                // Vertical trunk descending from above into this row
                path.move(to: CGPoint(x: trunkX, y: topExtend))
                if isLast {
                    path.addLine(to: CGPoint(x: trunkX, y: midY - curveRadius))
                    path.addQuadCurve(
                        to: CGPoint(x: trunkX + curveRadius, y: midY),
                        control: CGPoint(x: trunkX, y: midY)
                    )
                    path.addLine(to: CGPoint(x: endX, y: midY))
                } else {
                    path.addLine(to: CGPoint(x: trunkX, y: bottomExtend))
                    path.move(to: CGPoint(x: trunkX, y: midY - curveRadius))
                    path.addQuadCurve(
                        to: CGPoint(x: trunkX + curveRadius, y: midY),
                        control: CGPoint(x: trunkX, y: midY)
                    )
                    path.addLine(to: CGPoint(x: endX, y: midY))
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - List & Presentation Modifiers

private struct HistoryListStyleModifier: ViewModifier {
    let isDrawer: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        if isDrawer {
            content
                .listStyle(.grouped)
                .contentMargins(.top, 2, for: .scrollContent)
        } else {
            content.listStyle(.insetGrouped)
        }
        #else
        content.listStyle(.inset)
        #endif
    }
}

private struct HistoryPresentationModifier: ViewModifier {
    let isDrawer: Bool

    func body(content: Content) -> some View {
        if isDrawer {
            content
        } else {
            content
                .presentationDragIndicator(.visible)
                .modifier(HistorySheetCornerModifier())
                .frame(minWidth: 320, minHeight: 420)
        }
    }
}

private struct HistorySheetCornerModifier: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
        } else {
            content.presentationCornerRadius(28)
        }
        #else
        content
        #endif
    }
}

// MARK: - Conversation Row

private struct ConversationRow: View {
    let item: Conversation
    var profile: ChannelProfile? = nil
    let isCurrent: Bool
    var isUnread: Bool = false
    let isTrash: Bool
    let palette: UltronPalette
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var titleText: String {
        if let name = profile?.trimmedName, !name.isEmpty {
            return name
        }
        return item.label
    }

    private var formattedTime: String? {
        guard let date = item.date else { return nil }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if cal.isDateInYesterday(date) {
            return "昨天 " + date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: "zh_CN")))
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 8) {
                    if let profile {
                        ChannelIconBadge(
                            icon: profile.icon,
                            tint: profile.tint,
                            size: 22,
                            emphasized: isCurrent,
                            isCircular: true,
                            symbolWeight: .regular,
                            useBubbleWash: isCurrent
                        )
                    } else if isCurrent {
                        Circle()
                            .fill(Color.vermilion)
                            .frame(width: 6.5, height: 6.5)
                            .accessibilityLabel("当前对话")
                    }

                    Text(verbatim: titleText)
                        .font(.body.weight((isCurrent || isUnread) ? .semibold : .medium))
                        .foregroundStyle(palette.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Spacer(minLength: 8)

                    if isTrash {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .font(.body)
                            .foregroundStyle(Color.jade)
                    } else {
                        HStack(spacing: 7) {
                            if let time = formattedTime {
                                Text(time)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.tertiaryInk)
                            }
                            if isUnread {
                                ChannelUnreadDot()
                                    .transition(.opacity.combined(with: .scale(scale: 0.7)))
                            }
                        }
                    }
                }

                if let detail = item.detail {
                    Text(verbatim: detail)
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                        .lineLimit(1)
                }

                HStack(spacing: 8) {
                    if let profile, profile.isPrimary {
                        Text("主频道")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(profile.tint.foreground(for: scheme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(profile.tint.wash(for: scheme), in: Capsule())
                    }
                    if isTrash, let time = formattedTime {
                        Text(time)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    if item.count > 0 {
                        Text("\(item.count) 条消息")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                            .contentTransition(.numericText(value: Double(item.count)))
                    } else if item.isEmpty {
                        Text("空白会话")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
