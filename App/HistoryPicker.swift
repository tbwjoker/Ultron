import SwiftUI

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
    var createChannel: () -> Void
    var editChannel: (Conversation) -> Void
    var setPrimary: (Conversation) -> Void
    var isDrawer: Bool = false
    var onClose: (() -> Void)? = nil
    var onEditInstructions: ((Conversation) -> Void)? = nil
    var onCustomizeChannel: ((Conversation) -> Void)? = nil
    var unreadIDs: Set<String> = []

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var confirmArchive: Conversation?
    @State private var showAllHistory = false

    private let collapsedHistoryLimit = 5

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
        createChannel: @escaping () -> Void = {},
        editChannel: @escaping (Conversation) -> Void = { _ in },
        setPrimary: @escaping (Conversation) -> Void = { _ in },
        isDrawer: Bool = false,
        onClose: (() -> Void)? = nil,
        onEditInstructions: ((Conversation) -> Void)? = nil,
        onCustomizeChannel: ((Conversation) -> Void)? = nil,
        unreadIDs: Set<String> = []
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
        self.createChannel = createChannel
        self.editChannel = editChannel
        self.setPrimary = setPrimary
        self.isDrawer = isDrawer
        self.onClose = onClose
        self.onEditInstructions = onEditInstructions
        self.onCustomizeChannel = onCustomizeChannel
        self.unreadIDs = unreadIDs
    }

    private var palette: UltronPalette { UltronPalette(scheme: scheme) }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    private func closePicker() {
        if let onClose {
            onClose()
        } else if !isDrawer {
            dismiss()
        }
    }

    private var primaryEntry: (Conversation, ChannelProfile)? {
        channels.primaryMatch(in: items)
    }

    private var secondaryChannels: [(Conversation, ChannelProfile)] {
        channels.secondaryProfiles(matching: items)
    }

    private var pinnedIDs: Set<String> {
        var ids = Set<String>()
        if let primary = primaryEntry {
            ids.insert(primary.0.id)
        }
        for (item, _) in secondaryChannels {
            ids.insert(item.id)
        }
        return ids
    }

    private var recentUncategorizedItems: [Conversation] {
        items.filter { !$0.isEmpty && !pinnedIDs.contains($0.id) }
    }

    private var visibleUncategorizedItems: [Conversation] {
        if showAllHistory || recentUncategorizedItems.count <= collapsedHistoryLimit {
            return recentUncategorizedItems
        }
        return Array(recentUncategorizedItems.prefix(collapsedHistoryLimit))
    }

    private var searchResults: [Conversation] {
        guard isSearching else { return [] }
        return items.filter { item in
            let isVisible = !item.isEmpty || pinnedIDs.contains(item.id)
            guard isVisible else { return false }
            if item.matches(trimmedQuery) { return true }
            if let profile = channels.profile(for: item.id), profile.matches(trimmedQuery) {
                return true
            }
            return false
        }
    }

    private var emptyItems: [Conversation] {
        items.filter { $0.isEmpty && !pinnedIDs.contains($0.id) }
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

    private func groupTitle(_ date: Date?) -> String {
        guard let date else { return "更早" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "今天" }
        if cal.isDateInYesterday(date) { return "昨天" }
        if let weekAgo = cal.date(byAdding: .day, value: -7, to: Date()), date >= weekAgo {
            return "过去 7 天"
        }
        return date.formatted(.dateTime.year().month().day().locale(Locale(identifier: "zh_CN")))
    }

    private func grouped(_ list: [Conversation]) -> [(String, [Conversation])] {
        var order = [String]()
        var buckets = [String: [Conversation]]()
        for item in list {
            let key = groupTitle(item.date)
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(item)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isDrawer {
                    VStack(spacing: 0) {
                        drawerHeader
                        drawerSearchBar
                        conversationList
                    }
                    .background(palette.paper.ignoresSafeArea())
                    #if os(iOS)
                    .toolbar(.hidden, for: .navigationBar)
                    #endif
                } else {
                    conversationList
                        .searchable(text: $query, prompt: "搜索频道或对话")
                        .navigationTitle("对话")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.large)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button {
                                    Haptics.tap()
                                    newChat()
                                    closePicker()
                                } label: {
                                    Image(systemName: "square.and.pencil")
                                        .foregroundStyle(palette.ink)
                                }
                                .accessibilityLabel("新建对话")
                            }
                            if loading && !items.isEmpty {
                                ToolbarItem(placement: .automatic) {
                                    PulseDot(color: .jade, size: 6, active: true)
                                        .accessibilityLabel("正在更新对话列表")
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
                "移入垃圾桶？",
                isPresented: Binding(get: { confirmArchive != nil }, set: { if !$0 { confirmArchive = nil } }),
                presenting: confirmArchive
            ) { item in
                Button("取消", role: .cancel) {}
                Button("移入垃圾桶", role: .destructive) {
                    archive(item, true)
                }
            } message: { item in
                Text("「\(channels.displayName(for: item))」会在 Hermes 服务器上归档，你可以随时在垃圾桶中恢复，不会被永久删除。")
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
            Text("Ultron")
                .font(.system(size: 19, weight: .semibold, design: .serif))
                .foregroundStyle(palette.ink)
            if loading && !items.isEmpty {
                PulseDot(color: .jade, size: 5.5, active: true)
                    .accessibilityLabel("正在更新对话列表")
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
            Spacer(minLength: 8)
            Button {
                Haptics.tap()
                newChat()
                closePicker()
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .floatingCircleSurface(palette, size: 34)
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .accessibilityLabel("新建对话")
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
            TextField("搜索频道或对话", text: $query)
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
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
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
        .animation(
            UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
            value: query.isEmpty
        )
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
        let border = tint?.stroke(for: scheme, emphasized: isCurrent) ?? palette.hairline

        if isDrawer {
            let idleFill = elevatedCard
                ? palette.surfaceSoft.opacity(palette.isDark ? 0.48 : 0.68)
                : Color.clear
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(isCurrent ? wash : idleFill)
                .overlay {
                    if isCurrent && tint != nil {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(border, lineWidth: 0.7)
                    } else if elevatedCard {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(palette.hairline.opacity(0.75), lineWidth: 0.6)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 1.5)
        } else {
            isCurrent ? wash : palette.surface
        }
    }

    // MARK: - Main 3-Tier Conversation List

    private var conversationList: some View {
        List {
            if !error.isEmpty {
                errorSection
            }

            // Tier 1: Channels (non-search mode)
            if !isSearching {
                channelsSection
            }

            // Tier 2: Loading / Search Results / Recent Uncategorized Conversations
            if loading && items.isEmpty {
                loadingSection
            } else if isSearching {
                searchResultsSections
            } else if recentUncategorizedItems.isEmpty {
                if pinnedIDs.isEmpty {
                    emptyRecentSection
                }
            } else {
                historySection
            }

            // Tier 3: Organize & Archive (non-search mode)
            if !isSearching {
                archiveSection
            }
        }
        .modifier(HistoryListStyleModifier(isDrawer: isDrawer))
        .scrollContentBackground(.hidden)
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: recentUncategorizedItems.map(\.id)
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: showAllHistory
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: channels.profiles
        )
        .animation(
            UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
            value: channels.unreadChannelIDs
        )
        .animation(
            UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
            value: unreadIDs
        )
        .animation(
            UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
            value: emptyItems.count
        )
        .animation(
            UltronMotion.resolve(UltronMotion.chrome, reduceMotion: reduceMotion),
            value: trashItems.count
        )
        .refreshable {
            reload()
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

    private var channelsSection: some View {
        let hasPrimary = primaryEntry != nil

        return Section {
            if let (primaryItem, primaryProfile) = primaryEntry {
                let isCurrent = primaryItem.id == current
                PrimaryChannelRow(
                    item: primaryItem,
                    profile: primaryProfile,
                    isCurrent: isCurrent,
                    isUnread: isUnread(primaryItem),
                    palette: palette,
                    action: {
                        Haptics.tap()
                        select(primaryItem)
                    }
                )
                .listRowBackground(
                    rowBackground(
                        isCurrent: isCurrent,
                        tint: primaryProfile.tint,
                        cornerRadius: 14,
                        elevatedCard: true
                    )
                )
                .listRowSeparator(isDrawer ? .hidden : .automatic)
                .listRowInsets(
                    isDrawer
                        ? EdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18)
                        : EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
                )
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    archiveSwipeButton(for: primaryItem)
                }
                .contextMenu {
                    conversationContextMenu(for: primaryItem, profile: primaryProfile)
                }
            }

            ForEach(secondaryChannels, id: \.0.id) { item, profile in
                let isCurrent = item.id == current
                ProjectChannelRow(
                    item: item,
                    profile: profile,
                    showTreeBranch: hasPrimary,
                    treeLineColor: treeLineColor,
                    isCurrent: isCurrent,
                    isUnread: isUnread(item),
                    palette: palette,
                    action: {
                        Haptics.tap()
                        select(item)
                    }
                )
                .listRowBackground(
                    rowBackground(isCurrent: isCurrent, tint: profile.tint, cornerRadius: 12)
                )
                .listRowSeparator(isDrawer ? .hidden : .automatic)
                .listRowInsets(
                    isDrawer
                        ? EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 18)
                        : EdgeInsets(top: 8.5, leading: 16, bottom: 8.5, trailing: 16)
                )
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    archiveSwipeButton(for: item)
                }
                .contextMenu {
                    conversationContextMenu(for: item, profile: profile)
                }
            }

            // Crisp "+ 新建频道" entry anchored at the bottom of the channel tree
            Button {
                Haptics.tap()
                createChannel()
            } label: {
                HStack(spacing: hasPrimary ? 8 : 11) {
                    if hasPrimary {
                        ChannelTreeBranch(isLast: true, color: treeLineColor)
                            .frame(width: 24, height: 28)
                    }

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
        }
    }

    private var loadingSection: some View {
        Section {
            HStack(spacing: 12) {
                AssistantMark(breathing: true)
                    .frame(width: 24, height: 24)
                Text("正在通过私网读取对话…")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 36)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    private var emptyRecentSection: some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: "bubble.left.and.text.bubble.right")
                    .font(.title2)
                    .foregroundStyle(palette.tertiaryInk)
                Text("还没有最近对话")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                Text("回到首页直接开始一段新的交流吧。")
                    .font(.footnote)
                    .foregroundStyle(palette.tertiaryInk)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder
    private var searchResultsSections: some View {
        if searchResults.isEmpty {
            Section {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(palette.tertiaryInk)
                    Text("没有找到匹配的频道或对话")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        } else {
            let groups = grouped(searchResults)
            ForEach(Array(groups.enumerated()), id: \.element.0) { index, group in
                Section {
                    ForEach(group.1) { item in
                        let profile = channels.profile(for: item.id)
                        let isCurrent = item.id == current
                        ConversationRow(
                            item: item,
                            profile: profile,
                            isCurrent: isCurrent,
                            isUnread: isUnread(item),
                            isTrash: false,
                            palette: palette,
                            action: {
                                Haptics.tap()
                                select(item)
                            }
                        )
                        .listRowBackground(rowBackground(isCurrent: isCurrent, tint: profile?.tint))
                        .listRowSeparator(isDrawer ? .hidden : .automatic)
                        .listRowInsets(
                            isDrawer
                                ? EdgeInsets(top: 9, leading: 18, bottom: 9, trailing: 18)
                                : EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            archiveSwipeButton(for: item)
                        }
                        .contextMenu {
                            conversationContextMenu(for: item, profile: profile)
                        }
                    }
                } header: {
                    if index == 0 {
                        HStack(spacing: 5) {
                            Text("搜索结果")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(palette.secondaryInk)
                            Text("· \(group.0)")
                                .font(.footnote)
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .textCase(nil)
                    } else {
                        Text(group.0)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.tertiaryInk)
                            .textCase(nil)
                    }
                }
            }
        }
    }

    private var historySection: some View {
        let totalCount = recentUncategorizedItems.count
        let hasOverflow = totalCount > collapsedHistoryLimit

        return Section {
            ForEach(visibleUncategorizedItems) { item in
                let isCurrent = item.id == current
                ConversationRow(
                    item: item,
                    profile: nil,
                    isCurrent: isCurrent,
                    isUnread: isUnread(item),
                    isTrash: false,
                    palette: palette,
                    action: {
                        Haptics.tap()
                        select(item)
                    }
                )
                .listRowBackground(rowBackground(isCurrent: isCurrent))
                .listRowSeparator(isDrawer ? .hidden : .automatic)
                .listRowInsets(
                    isDrawer
                        ? EdgeInsets(top: 8.5, leading: 18, bottom: 8.5, trailing: 18)
                        : EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
                )
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    archiveSwipeButton(for: item)
                }
                .contextMenu {
                    conversationContextMenu(for: item, profile: nil)
                }
            }

            if hasOverflow {
                Button {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        showAllHistory.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showAllHistory ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.tertiaryInk)
                        Text(showAllHistory ? "收起历史对话" : "展开全部 \(totalCount) 条历史")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                        Spacer(minLength: 4)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(isDrawer ? Color.clear : palette.surface)
                .listRowSeparator(.hidden)
                .listRowInsets(
                    isDrawer
                        ? EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 18)
                        : EdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 16)
                )
                .accessibilityLabel(showAllHistory ? "收起历史对话" : "展开全部 \(totalCount) 条历史")
            }
        } header: {
            HStack(spacing: 5) {
                Text("历史对话")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                if hasOverflow {
                    Text("· \(totalCount) 条")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .contentTransition(.numericText(value: Double(totalCount)))
                }
            }
            .textCase(nil)
        }
    }

    private var archiveSection: some View {
        Section {
            NavigationLink {
                EmptyConversationsView(
                    items: emptyItems,
                    current: current,
                    palette: palette,
                    inDrawer: isDrawer,
                    select: { select($0) },
                    requestArchive: { item in
                        confirmArchive = item
                    }
                )
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "tray")
                        .font(.system(size: 15.5, weight: .regular))
                        .foregroundStyle(palette.ink.opacity(0.68))
                        .frame(width: 24)
                    Text("空对话")
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                    Spacer()
                    if !emptyItems.isEmpty {
                        Text("\(emptyItems.count)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                            .contentTransition(.numericText(value: Double(emptyItems.count)))
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowBackground(isDrawer ? Color.clear : palette.surface)
            .listRowSeparator(isDrawer ? .hidden : .automatic)

            NavigationLink {
                TrashConversationsView(
                    items: trashItems,
                    loading: trashLoading,
                    error: trashError,
                    channels: channels,
                    palette: palette,
                    inDrawer: isDrawer,
                    load: loadTrash,
                    restore: { item in
                        Haptics.success()
                        archive(item, false)
                    }
                )
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "archivebox")
                        .font(.system(size: 15.5, weight: .regular))
                        .foregroundStyle(palette.ink.opacity(0.68))
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("垃圾桶")
                            .font(.subheadline)
                            .foregroundStyle(palette.ink)
                        Text("服务器已归档，随时可恢复")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    Spacer()
                    if !trashItems.isEmpty {
                        Text("\(trashItems.count)")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                            .contentTransition(.numericText(value: Double(trashItems.count)))
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowBackground(isDrawer ? Color.clear : palette.surface)
            .listRowSeparator(isDrawer ? .hidden : .automatic)
        } header: {
            Text("整理与归档")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.secondaryInk)
                .textCase(nil)
        }
    }

    // MARK: - Shared Row Actions

    private func archiveSwipeButton(for item: Conversation) -> some View {
        Button {
            Haptics.warning()
            confirmArchive = item
        } label: {
            Label("归档", systemImage: "archivebox")
        }
        .tint(Color.vermilion)
    }

    @ViewBuilder
    private func conversationContextMenu(for item: Conversation, profile: ChannelProfile?) -> some View {
        Button {
            Haptics.tap()
            if let onEditInstructions {
                onEditInstructions(item)
            } else {
                editChannel(item)
            }
        } label: {
            Label("频道说明与指令", systemImage: "doc.text")
        }

        Button {
            Haptics.tap()
            if let onCustomizeChannel {
                onCustomizeChannel(item)
            } else {
                editChannel(item)
            }
        } label: {
            Label("自定义频道", systemImage: "paintbrush")
        }

        if profile?.isPrimary != true {
            Button {
                Haptics.soft()
                setPrimary(item)
            } label: {
                Label("设为主频道", systemImage: "star")
            }
        }

        Divider()

        Button {
            Haptics.warning()
            confirmArchive = item
        } label: {
            Label("归档", systemImage: "archivebox")
        }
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

// MARK: - Channel Rows

private struct PrimaryChannelRow: View {
    let item: Conversation
    let profile: ChannelProfile
    let isCurrent: Bool
    var isUnread: Bool = false
    let palette: UltronPalette
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme

    private var titleText: String {
        let name = profile.trimmedName
        return name.isEmpty ? item.label : name
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ChannelIconBadge(
                    icon: profile.icon,
                    tint: profile.tint,
                    size: 34,
                    emphasized: isCurrent,
                    isCircular: true,
                    symbolWeight: .medium,
                    useBubbleWash: isCurrent
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: titleText)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)

                    Text("您的主频道")
                        .font(.caption)
                        .foregroundStyle(
                            isCurrent
                                ? profile.tint.foreground(for: scheme)
                                : palette.secondaryInk
                        )
                        .lineLimit(1)
                }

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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ProjectChannelRow: View {
    let item: Conversation
    let profile: ChannelProfile
    let showTreeBranch: Bool
    let treeLineColor: Color
    let isCurrent: Bool
    var isUnread: Bool = false
    let palette: UltronPalette
    let action: () -> Void

    private var titleText: String {
        let name = profile.trimmedName
        return name.isEmpty ? item.label : name
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: showTreeBranch ? 8 : 11) {
                if showTreeBranch {
                    ChannelTreeBranch(isLast: false, color: treeLineColor)
                        .frame(width: 24, height: 28)
                }

                ChannelIconBadge(
                    icon: profile.icon,
                    tint: profile.tint,
                    size: 26,
                    emphasized: isCurrent,
                    isCircular: true,
                    symbolWeight: .regular,
                    useBubbleWash: isCurrent
                )

                Text(verbatim: titleText)
                    .font(.subheadline.weight((isCurrent || isUnread) ? .semibold : .medium))
                    .foregroundStyle(palette.ink)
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

// MARK: - Empty & Trash Sub-Views

private struct EmptyConversationsView: View {
    let items: [Conversation]
    let current: String?
    let palette: UltronPalette
    var inDrawer: Bool = false
    let select: (Conversation) -> Void
    let requestArchive: (Conversation) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        List {
            if items.isEmpty {
                VStack(spacing: 8) {
                    Text("没有空对话")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Text("只包含 0 条消息且无摘要的记录会收纳在这里。")
                        .font(.footnote)
                        .foregroundStyle(palette.tertiaryInk)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                Section {
                    ForEach(items) { item in
                        ConversationRow(
                            item: item,
                            profile: nil,
                            isCurrent: item.id == current,
                            isTrash: false,
                            palette: palette,
                            action: { select(item) }
                        )
                        .listRowBackground(inDrawer ? Color.clear : palette.surface)
                        .listRowSeparator(inDrawer ? .hidden : .automatic)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                requestArchive(item)
                            } label: {
                                Label("移入垃圾桶", systemImage: "archivebox")
                            }
                            .tint(Color.vermilion)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                requestArchive(item)
                            } label: {
                                Label("移入垃圾桶", systemImage: "archivebox")
                            }
                        }
                    }
                } header: {
                    Text("\(items.count) 条空白会话")
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(palette.secondaryInk)
                        .textCase(nil)
                        .contentTransition(.numericText(value: Double(items.count)))
                } footer: {
                    Text("这些记录在服务器上暂无消息内容，左滑或长按可归档至垃圾桶。")
                        .font(.footnote)
                        .foregroundStyle(palette.tertiaryInk)
                }
            }
        }
        .modifier(HistoryListStyleModifier(isDrawer: inDrawer))
        .scrollContentBackground(.hidden)
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: items.map(\.id)
        )
        .navigationTitle("空对话")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
    }
}

private struct TrashConversationsView: View {
    let items: [Conversation]
    let loading: Bool
    let error: String
    @ObservedObject var channels: ChannelStore
    let palette: UltronPalette
    var inDrawer: Bool = false
    let load: () -> Void
    let restore: (Conversation) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .foregroundStyle(Color.jade)
                        .font(.body)
                        .padding(.top, 1)
                    Text("这里是 Hermes 服务器上的已归档对话。轻点任意一条即可恢复，不会永久删除原始消息。")
                        .font(.footnote)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(3)
                }
                .padding(.vertical, 4)
                .listRowBackground(palette.jadeWash)
            }

            if !error.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(error).font(.subheadline).foregroundStyle(palette.ink)
                        Button("再试一次", action: load)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.vermilion)
                    }
                    .listRowBackground(palette.surface)
                }
            }

            if loading && items.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        AssistantMark(breathing: true)
                            .frame(width: 22, height: 22)
                        Text("正在读取已归档对话…")
                            .font(.subheadline)
                            .foregroundStyle(palette.secondaryInk)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else if items.isEmpty {
                Section {
                    Text("垃圾桶目前是空的")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(items) { item in
                        ConversationRow(
                            item: item,
                            profile: channels.profile(for: item.id),
                            isCurrent: false,
                            isTrash: true,
                            palette: palette,
                            action: { restore(item) }
                        )
                        .listRowBackground(inDrawer ? Color.clear : palette.surface)
                        .listRowSeparator(inDrawer ? .hidden : .automatic)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button {
                                restore(item)
                            } label: {
                                Label("恢复", systemImage: "arrow.uturn.backward")
                            }
                            .tint(Color.jade)
                        }
                        .contextMenu {
                            Button {
                                restore(item)
                            } label: {
                                Label("恢复对话", systemImage: "arrow.uturn.backward")
                            }
                        }
                    }
                } header: {
                    Text("已归档 · \(items.count) 条")
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(palette.secondaryInk)
                        .textCase(nil)
                        .contentTransition(.numericText(value: Double(items.count)))
                }
            }
        }
        .modifier(HistoryListStyleModifier(isDrawer: inDrawer))
        .scrollContentBackground(.hidden)
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: items.map(\.id)
        )
        .refreshable { load() }
        .navigationTitle("垃圾桶")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        .onAppear {
            if items.isEmpty && !loading {
                load()
            }
        }
    }
}
