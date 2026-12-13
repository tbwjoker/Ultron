import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

// MARK: - Settings Preference Keys

enum UltronSettingsKeys {
    static let speakReplies = "ultron.voice.speakReplies"
    static let appearance = "ultron.appearance"
    static let hapticsEnabled = "ultron.haptics.enabled"
    static let linksMode = "ultron.links.mode"
}

// MARK: - Settings View (Claude Duet Minimalist Monochrome Craft)

struct SettingsView: View {
    enum InitialDestination: String, Hashable, Sendable, CaseIterable {
        case root
        case accountAndNetwork
        case directMTLS
        case rules
        case quietHours
        case quickLaunch
        case memoryPrivacy
        case networkProtection
    }

    private enum Destination: Hashable {
        case accountAndNetwork
        case rules
        case capabilities
        case quietHours
        case quickLaunch
        case memoryPrivacy
        case memoryLedger
        case networkProtection
        case scratchpad
    }

    private enum RootItem: String, Hashable, CaseIterable {
        case accountAndNetwork
        case rules
        case capabilities
        case quietHours
        case speakReplies
        case quickLaunch
        case appearance
        case haptics
        case linkMode
        case memory
        case shareLocation
        case snapshotCache
        case networkProtection
        case version

        var searchKeywords: [String] {
            switch self {
            case .accountAndNetwork:
                return ["账户", "私网", "连接通道", "通道", "直连", "mtls", "mTLS", "证书", "https", "p12", "pfx", "指纹", "tailscale", "authentik", "登录", "连接", "中继", "腾讯", "oracle", "诊断", "account", "network", "transport"]
            case .rules:
                return ["规则", "rules", "边界", "约束", "示例", "个人助理"]
            case .capabilities:
                return ["端侧数据", "能力", "日历", "提醒", "健康", "通讯录", "生日", "通知", "语音", "capabilities"]
            case .quietHours:
                return ["安静时段", "作息", "就寝", "起床", "睡眠", "晚间", "提醒", "quiet", "sleep"]
            case .speakReplies:
                return ["朗读回复", "朗读", "语音", "播报", "voice", "speak"]
            case .quickLaunch:
                return ["一键打开", "快捷方式", "快捷指令", "操作按钮", "action button", "锁屏", "小组件", "轻点背面", "shortcuts"]
            case .appearance:
                return ["外观", "主题", "深色", "浅色", "跟随系统", "暗黑", "appearance", "theme", "体验"]
            case .haptics:
                return ["触感反馈", "触感", "震动", "haptics", "体验"]
            case .linkMode:
                return ["链接打开方式", "链接", "浏览器", "safari", "应用内", "links", "体验"]
            case .memory:
                return ["记忆", "从对话生成记忆", "偏好", "账本", "memory", "隐私"]
            case .shareLocation:
                return ["共享位置", "位置", "城市", "大致区域", "时区", "location", "隐私"]
            case .snapshotCache:
                return ["本机秒开缓存", "缓存", "清空缓存", "秒开", "快照", "cache", "隐私"]
            case .networkProtection:
                return ["网络与私网保护", "私网直连", "连接通道", "直连", "mtls", "mTLS", "双向证书", "tls", "证书", "安全", "tailscale", "腾讯中继", "oracle", "关于"]
            case .version:
                return ["版本", "version", "关于", "build"]
            }
        }
    }

    let live: Bool
    let configured: Bool
    let networkReady: Bool
    let checkingTail: Bool
    let tailStarted: Bool
    let tailResult: String
    let authBusy: Bool
    let authStatus: String
    let deltas: Int?
    let onCheckTail: () -> Void
    let onLogin: () -> Void
    let onForget: () -> Void
    @Binding var tasks: [Item]
    @Binding var notes: [Item]
    @ObservedObject var contextBridge: LocalContextBridge
    @ObservedObject var memoryStore: MemoryStore
    @ObservedObject var snapshotCache: SnapshotCache
    @ObservedObject var lifeRhythm: LifeRhythmStore
    @ObservedObject var voiceEngine: VoiceCaptureEngine
    let initialDestination: InitialDestination
    let onAppearSyncTailnet: (() -> Void)?
    let diagnosticNote: String?
    let tailnetConnected: Bool?
    let onTransportModeChanged: ((TransportRouteMode) -> Void)?
    let onProbeDirectMTLS: (() async throws -> Int)?
    private let isPreviewIsolated: Bool

    @AppStorage(UltronSettingsKeys.speakReplies) private var speakReplies = false
    @AppStorage(UltronSettingsKeys.appearance) private var appearanceMode = "system"
    @AppStorage(UltronSettingsKeys.hapticsEnabled) private var hapticsEnabled = true
    @AppStorage(UltronSettingsKeys.linksMode) private var linkOpenMode = "inApp"

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    @State private var navigationPath: [Destination]
    @State private var searchQuery = ""
    @State private var requestingLocation = false
    @State private var confirmForget = false
    @State private var mtlsConfig: MTLSConfiguration
    @State private var mtlsIdentity: MTLSIdentitySummary?
    @State private var mtlsLastLatencyMs: Int?
    @State private var probingMTLS = false

    init(
        live: Bool,
        configured: Bool,
        networkReady: Bool,
        checkingTail: Bool,
        tailStarted: Bool,
        tailResult: String,
        authBusy: Bool,
        authStatus: String,
        deltas: Int?,
        onCheckTail: @escaping () -> Void,
        onLogin: @escaping () -> Void,
        onForget: @escaping () -> Void,
        tasks: Binding<[Item]>,
        notes: Binding<[Item]>,
        contextBridge: LocalContextBridge,
        memoryStore: MemoryStore,
        snapshotCache: SnapshotCache,
        lifeRhythm: LifeRhythmStore,
        voiceEngine: VoiceCaptureEngine,
        initialDestination: InitialDestination = .root,
        onAppearSyncTailnet: (() -> Void)? = nil,
        diagnosticNote: String? = nil,
        tailnetConnected: Bool? = nil,
        onTransportModeChanged: ((TransportRouteMode) -> Void)? = nil,
        onProbeDirectMTLS: (() async throws -> Int)? = nil,
        initialDirectMTLSLatencyMs: Int? = nil,
        previewMTLSConfiguration: MTLSConfiguration? = nil,
        previewMTLSIdentity: MTLSIdentitySummary? = nil
    ) {
        self.live = live
        self.configured = configured
        self.networkReady = networkReady
        self.checkingTail = checkingTail
        self.tailStarted = tailStarted
        self.tailResult = tailResult
        self.authBusy = authBusy
        self.authStatus = authStatus
        self.deltas = deltas
        self.onCheckTail = onCheckTail
        self.onLogin = onLogin
        self.onForget = onForget
        self._tasks = tasks
        self._notes = notes
        self.contextBridge = contextBridge
        self.memoryStore = memoryStore
        self.snapshotCache = snapshotCache
        self.lifeRhythm = lifeRhythm
        self.voiceEngine = voiceEngine
        self.initialDestination = initialDestination
        self.onAppearSyncTailnet = onAppearSyncTailnet
        self.diagnosticNote = diagnosticNote
        self.tailnetConnected = tailnetConnected
        self.onTransportModeChanged = onTransportModeChanged
        self.onProbeDirectMTLS = onProbeDirectMTLS

        #if DEBUG
        let previewIsolated = previewMTLSConfiguration != nil
            || previewMTLSIdentity != nil
            || initialDestination == .directMTLS
            || memoryStore.inMemory
            || lifeRhythm.inMemory
        #else
        let previewIsolated = false
        #endif
        self.isPreviewIsolated = previewIsolated

        let initialConfig: MTLSConfiguration
        let initialIdentity: MTLSIdentitySummary?
        #if DEBUG
        if previewIsolated {
            if let previewMTLSConfiguration {
                initialConfig = previewMTLSConfiguration
            } else if initialDestination == .directMTLS {
                initialConfig = MTLSConfiguration(mode: .directMTLS, endpoint: "", serverCertSHA256Pin: "")
            } else {
                initialConfig = .default
            }
            initialIdentity = previewMTLSIdentity
        } else {
            initialConfig = MTLSConfigStore.load()
            initialIdentity = MTLSIdentityVault.summary()
        }
        #else
        _ = previewMTLSConfiguration
        _ = previewMTLSIdentity
        initialConfig = MTLSConfigStore.load()
        initialIdentity = MTLSIdentityVault.summary()
        #endif

        _mtlsConfig = State(initialValue: initialConfig)
        _mtlsIdentity = State(initialValue: initialIdentity)
        _mtlsLastLatencyMs = State(initialValue: initialDirectMTLSLatencyMs)

        let path: [Destination]
        switch initialDestination {
        case .root: path = []
        case .accountAndNetwork, .directMTLS: path = [.accountAndNetwork]
        case .rules: path = [.rules]
        case .quietHours: path = [.quietHours]
        case .quickLaunch: path = [.quickLaunch]
        case .memoryPrivacy: path = [.memoryPrivacy]
        case .networkProtection: path = [.networkProtection]
        }
        _navigationPath = State(initialValue: path)
    }

    private var effectiveScheme: ColorScheme {
        switch appearanceMode {
        case "light": return .light
        case "dark": return .dark
        default: return scheme
        }
    }

    private var preferredColorSchemeOverride: ColorScheme? {
        switch appearanceMode {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    private var palette: UltronPalette { UltronPalette(scheme: effectiveScheme) }

    /// High-contrast neutral charcoal toggle tint in light mode and warm graphite-taupe in dark mode.
    private var toggleTint: Color {
        SettingsChrome.toggleTint(for: palette)
    }

    private var appVersion: String {
        let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return build.isEmpty ? ver : "\(ver) (\(build))"
    }

    private var tailVerifiedFromResult: Bool {
        tailResult.contains("已验证")
            || tailResult.contains("已响应")
            || tailResult.contains("已就绪")
            || tailResult.contains("运行中")
    }

    private var isTailnetOnline: Bool {
        if let tailnetConnected {
            return tailnetConnected
        }
        if tailVerifiedFromResult {
            return true
        }
        let trimmed = tailResult.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPlaceholder = trimmed.isEmpty || trimmed == "尚未连接"
        return live && configured && networkReady && isPlaceholder
    }

    private var liveTailnetStatusLabel: String {
        if !configured { return "离线预览" }
        if !networkReady { return "内置网络未就绪" }
        if checkingTail { return "正在检测私网…" }

        let trimmed = tailResult.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("腾讯中继") {
            return "私网已就绪 · 腾讯中继"
        }
        if trimmed.contains("Oracle") {
            return "私网已就绪 · Oracle 备用"
        }
        if trimmed.contains("直连") {
            return "私网已就绪 · 直连"
        }
        if trimmed.contains("DERP") {
            return "私网已就绪 · DERP"
        }
        if trimmed.contains("Peer Relay") {
            return "私网已就绪 · Peer Relay"
        }
        if tailVerifiedFromResult {
            return trimmed
        }
        if isTailnetOnline {
            return "私网运行中"
        }
        if trimmed.isEmpty || trimmed == "尚未连接" {
            return tailStarted ? "私网连接中" : "等待连接私网"
        }
        return trimmed
    }

    private var transportMode: TransportRouteMode {
        mtlsConfig.mode
    }

    private var isMTLSEndpointValid: Bool {
        MTLSConfigStore.normalizedEndpoint(mtlsConfig.endpoint) != nil
    }

    private var isMTLSPinValid: Bool {
        MTLSConfigStore.normalizedServerPin(mtlsConfig.serverCertSHA256Pin) != nil
    }

    private var isDirectMTLSReady: Bool {
        isMTLSEndpointValid && isMTLSPinValid && mtlsIdentity != nil
    }

    private var directMTLSStatusLabel: String {
        if !configured { return "离线预览" }
        if probingMTLS { return "正在检测 HTTPS + mTLS…" }
        if !isMTLSEndpointValid && mtlsIdentity == nil {
            return "待填写端点并导入客户端证书"
        }
        if !isMTLSEndpointValid {
            return "待填写合法 https:// 端点"
        }
        if mtlsIdentity == nil {
            return "待导入客户端证书"
        }
        if !isMTLSPinValid {
            return "服务端指纹格式有误"
        }
        if let ms = mtlsLastLatencyMs {
            return "HTTPS + mTLS 已就绪 · \(ms) ms"
        }
        return "HTTPS + mTLS 已就绪"
    }

    private var activeTransportStatusLabel: String {
        transportMode == .directMTLS ? directMTLSStatusLabel : liveTailnetStatusLabel
    }

    private var isActiveTransportBusy: Bool {
        transportMode == .directMTLS ? probingMTLS : checkingTail
    }

    private var isActiveTransportReady: Bool {
        transportMode == .directMTLS ? isDirectMTLSReady : isTailnetOnline
    }

    private var accountTitle: String {
        if !configured { return "本机预览模式" }
        if live { return "已登录 Hermes" }
        return "Authentik 未登录"
    }

    private var accountAuthBadgeText: String? {
        guard configured else { return nil }
        return live ? "Authentik" : "待登录"
    }

    private var accountStatusDotColor: Color {
        if !configured { return palette.tertiaryInk }
        if live && isActiveTransportReady { return .jade }
        if live || isActiveTransportReady { return .amberWarm }
        return palette.tertiaryInk
    }

    private var capabilitiesSummaryLabel: String {
        let count = contextBridge.authorizedDimensionCount
        if count > 0 {
            return "已开启 \(count) 项"
        }
        if lifeRhythm.schedule.gentleReminderEnabled || !lifeRhythm.effectiveSignals.isEmpty {
            return "作息已启用"
        }
        return "未开启"
    }

    private var appearanceLabel: String {
        switch appearanceMode {
        case "light": return "浅色"
        case "dark": return "深色"
        default: return "跟随系统"
        }
    }

    private var linkModeLabel: String {
        linkOpenMode == "safari" ? "Safari" : "应用内浏览器"
    }

    private var trimmedQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matches(_ item: RootItem) -> Bool {
        guard !trimmedQuery.isEmpty else { return true }
        return item.searchKeywords.contains { $0.localizedCaseInsensitiveContains(trimmedQuery) }
    }

    private func visibleItems(in items: [RootItem]) -> [RootItem] {
        items.filter(matches)
    }

    private var hasAnySearchMatch: Bool {
        RootItem.allCases.contains(where: matches)
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    searchBar

                    if !hasAnySearchMatch {
                        emptySearchCard
                    } else {
                        if matches(.accountAndNetwork) {
                            accountAndNetworkCard
                        }

                        let assistantItems = visibleItems(in: [.rules, .capabilities, .quietHours])
                        if !assistantItems.isEmpty {
                            settingsGroup(title: "个人助理") {
                                renderRows(assistantItems)
                            }
                        }

                        let voiceItems = visibleItems(in: [.speakReplies, .quickLaunch])
                        if !voiceItems.isEmpty {
                            settingsGroup(title: "语音与快捷方式") {
                                renderRows(voiceItems)
                            }
                        }

                        let experienceItems = visibleItems(in: [.appearance, .haptics, .linkMode])
                        if !experienceItems.isEmpty {
                            settingsGroup(title: "体验") {
                                renderRows(experienceItems)
                            }
                        }

                        let privacyItems = visibleItems(in: [.memory, .shareLocation, .snapshotCache])
                        if !privacyItems.isEmpty {
                            settingsGroup(title: "隐私") {
                                renderRows(privacyItems)
                            }
                        }

                        let aboutItems = visibleItems(in: [.networkProtection, .version])
                        if !aboutItems.isEmpty {
                            settingsGroup(title: "关于") {
                                renderRows(aboutItems)
                            }
                        }
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 36)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .ultronScrollEdgeSoft(.vertical)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle("设置")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    doneToolbarButton
                }
            }
            .navigationDestination(for: Destination.self) { destination in
                destinationView(for: destination)
            }
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: trimmedQuery
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: activeTransportStatusLabel
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: transportMode
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: snapshotCache.isEnabled
            )
            .onAppear {
                if !isPreviewIsolated {
                    mtlsConfig = MTLSConfigStore.load()
                    mtlsIdentity = MTLSIdentityVault.summary()
                }
                if mtlsConfig.mode == .tailscale {
                    onAppearSyncTailnet?()
                }
                if !lifeRhythm.inMemory {
                    lifeRhythm.reloadFromStorage()
                }
                if !contextBridge.inMemory {
                    Task {
                        await contextBridge.refreshAllStatuses()
                    }
                }
            }
            .alert("清除本机登录？", isPresented: $confirmForget) {
                Button("取消", role: .cancel) {}
                Button("清除本机凭据", role: .destructive) {
                    onForget()
                }
            } message: {
                Text("仅移除此设备上的登录凭据、续聊指针与本机缓存，服务器上的历史对话不会删除。")
            }
        }
        .tint(palette.ink)
        .preferredColorScheme(preferredColorSchemeOverride)
        .presentationDragIndicator(.visible)
        .modifier(SettingsSheetCornerModifier())
        .frame(minWidth: 320, minHeight: 460)
        .interactiveDismissDisabled(authBusy)
    }

    // MARK: - Top Bar & Search

    @ViewBuilder
    private var doneToolbarButton: some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            Button("完成") {
                fireTapHaptic()
                dismiss()
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(palette.ink)
            .disabled(authBusy)
        } else {
            Button {
                fireTapHaptic()
                dismiss()
            } label: {
                Text("完成")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5.5)
                    .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .disabled(authBusy)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14.5, weight: .regular))
                .foregroundStyle(palette.tertiaryInk)

            TextField("搜索设置", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                #endif

            if !searchQuery.isEmpty {
                Button {
                    fireSoftHaptic()
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(palette.tertiaryInk)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索")
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            palette.surfaceSoft,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.6)
        )
    }

    private var emptySearchCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(palette.tertiaryInk)

            Text("未找到与「\(trimmedQuery)」相关的设置")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.ink)

            Text("试试搜索「规则」「mTLS」「证书」「安静时段」或「私网」")
                .font(.caption)
                .foregroundStyle(palette.secondaryInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 34)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.6)
        )
    }

    // MARK: - Group 1: Account & Adaptive Transport Top Card

    private var accountAndNetworkCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            settingsGroup(title: transportMode == .directMTLS ? "账户与连接" : "账户与私网") {
                NavigationLink(value: Destination.accountAndNetwork) {
                    HStack(spacing: 13) {
                        ZStack {
                            Circle()
                                .fill(palette.surfaceSoft)
                                .frame(width: 40, height: 40)
                            Image(systemName: live ? "person.crop.circle.badge.checkmark" : "person.crop.circle")
                                .font(.system(size: 18, weight: .regular))
                                .foregroundStyle(palette.ink.opacity(0.82))
                        }

                        VStack(alignment: .leading, spacing: 3.5) {
                            HStack(spacing: 6) {
                                Text(accountTitle)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(1)

                                if let badge = accountAuthBadgeText {
                                    Text(badge)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(live ? palette.secondaryInk : Color.amberWarm)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2)
                                        .background(
                                            live ? palette.surfaceSoft : palette.amberWash,
                                            in: Capsule()
                                        )
                                }
                            }

                            HStack(spacing: 6) {
                                if isActiveTransportBusy || authBusy {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Circle()
                                        .fill(accountStatusDotColor)
                                        .frame(width: 6.5, height: 6.5)
                                }
                                Text(activeTransportStatusLabel)
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryInk)
                                    .lineLimit(1)
                                    .contentTransition(.opacity)
                            }
                        }

                        Spacer(minLength: 8)

                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SettingsRowButtonStyle(palette: palette))
            }

            if transportMode == .tailscale {
                Text("当前使用内置 Tailscale 私网 · 点入可切换至 HTTPS + mTLS 极速直连")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
                    .padding(.horizontal, 6)
            }
        }
    }

    // MARK: - Root Row Renderer

    @ViewBuilder
    private func renderRows(_ items: [RootItem]) -> some View {
        ForEach(Array(items.enumerated()), id: \.element) { index, item in
            if index > 0 {
                SettingsCardDivider(palette: palette, leadingInset: 52)
            }
            rowView(for: item)
        }
    }

    @ViewBuilder
    private func rowView(for item: RootItem) -> some View {
        switch item {
        case .accountAndNetwork:
            EmptyView()

        case .rules:
            let activeRuleCount = memoryStore.activeRules.count
            NavigationLink(value: Destination.rules) {
                SettingsNavRowContent(
                    icon: "list.bullet.rectangle",
                    title: "规则",
                    trailing: activeRuleCount > 0 ? "\(activeRuleCount) 条" : nil,
                    palette: palette
                )
            }
            .buttonStyle(SettingsRowButtonStyle(palette: palette))

        case .capabilities:
            NavigationLink(value: Destination.capabilities) {
                SettingsNavRowContent(
                    icon: "slider.horizontal.3",
                    title: "端侧数据与能力",
                    trailing: capabilitiesSummaryLabel,
                    palette: palette
                )
            }
            .buttonStyle(SettingsRowButtonStyle(palette: palette))

        case .quietHours:
            NavigationLink(value: Destination.quietHours) {
                SettingsNavRowContent(
                    icon: "moon",
                    title: "安静时段",
                    trailing: lifeRhythm.quietHoursSummary,
                    trailingMonospaced: true,
                    palette: palette
                )
            }
            .buttonStyle(SettingsRowButtonStyle(palette: palette))

        case .speakReplies:
            SettingsToggleRow(
                icon: "speaker.wave.2",
                title: "朗读回复",
                subtitle: "仅在您发送语音消息后，Ultron 才会朗读回复。",
                isOn: $speakReplies,
                tint: toggleTint,
                palette: palette
            ) { _ in
                fireSoftHaptic()
            }

        case .quickLaunch:
            NavigationLink(value: Destination.quickLaunch) {
                SettingsNavRowContent(
                    icon: "bolt",
                    title: "一键打开 Ultron",
                    trailing: nil,
                    palette: palette
                )
            }
            .buttonStyle(SettingsRowButtonStyle(palette: palette))

        case .appearance:
            SettingsMenuRow(
                icon: "circle.lefthalf.filled",
                title: "外观",
                selectedLabel: appearanceLabel,
                palette: palette
            ) {
                Picker("外观", selection: $appearanceMode) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }
            }

        case .haptics:
            SettingsToggleRow(
                icon: "iphone.radiowaves.left.and.right",
                title: "触感反馈",
                subtitle: nil,
                isOn: $hapticsEnabled,
                tint: toggleTint,
                palette: palette
            ) { enabled in
                if enabled {
                    Haptics.soft()
                }
            }

        case .linkMode:
            SettingsMenuRow(
                icon: "safari",
                title: "链接打开方式",
                selectedLabel: linkModeLabel,
                palette: palette
            ) {
                Picker("链接打开方式", selection: $linkOpenMode) {
                    Text("应用内浏览器").tag("inApp")
                    Text("Safari").tag("safari")
                }
            }

        case .memory:
            let prefCount = memoryStore.enabledPreferenceEntries.count
            NavigationLink(value: Destination.memoryPrivacy) {
                SettingsNavRowContent(
                    icon: "brain.head.profile",
                    title: "记忆",
                    trailing: prefCount > 0 ? "\(prefCount) 条" : nil,
                    palette: palette
                )
            }
            .buttonStyle(SettingsRowButtonStyle(palette: palette))

        case .shareLocation:
            shareLocationRow

        case .snapshotCache:
            snapshotCacheRows

        case .networkProtection:
            NavigationLink(value: Destination.networkProtection) {
                SettingsNavRowContent(
                    icon: "lock.shield",
                    title: "网络与私网保护",
                    trailing: transportMode == .directMTLS ? "HTTPS + mTLS" : "私网直连",
                    palette: palette
                )
            }
            .buttonStyle(SettingsRowButtonStyle(palette: palette))

        case .version:
            HStack(spacing: 12) {
                SettingsMonoIcon("info.circle", palette: palette)
                Text("版本")
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)
                Spacer(minLength: 8)
                Text(appVersion)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(palette.secondaryInk)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13.5)
        }
    }

    // MARK: - Privacy: Share Coarse Location Row

    private var shareLocationRow: some View {
        let state = contextBridge.locationAccess
        let city = contextBridge.snapshot?.ambient?.cityName

        return HStack(alignment: .center, spacing: 12) {
            SettingsMonoIcon("location", palette: palette)

            VStack(alignment: .leading, spacing: 3) {
                Text("共享位置")
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)
                Text("仅共享大致区域（例如您所在的城市），绝不共享精确位置。")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            locationTrailingControl(state: state, cityName: city)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12.5)
    }

    @ViewBuilder
    private func locationTrailingControl(state: BridgeAccessState, cityName: String?) -> some View {
        switch state {
        case .authorized:
            Button {
                fireSoftHaptic()
                Task {
                    await contextBridge.refreshSnapshot()
                }
            } label: {
                HStack(spacing: 5) {
                    if contextBridge.isRefreshing {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    Text(cityName?.isEmpty == false ? (cityName ?? "已开启") : "已开启")
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(palette.ink.opacity(0.84))
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(palette.surfaceSoft, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(palette.hairline, lineWidth: 0.6)
                )
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .disabled(contextBridge.isRefreshing)

        case .notDetermined:
            Button {
                guard !requestingLocation else { return }
                fireTapHaptic()
                requestingLocation = true
                Task {
                    await contextBridge.requestLocationAccess()
                    requestingLocation = false
                }
            } label: {
                HStack(spacing: 4) {
                    if requestingLocation {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(requestingLocation ? "授权中" : "开启")
                        .font(.caption.weight(.medium))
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
            .disabled(requestingLocation)

        case .denied:
            Button {
                fireTapHaptic()
                openSystemLocationSettings()
            } label: {
                Text("前往授权")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(palette.surfaceSoft, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))

        case .restricted:
            Text("受限制")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)

        case .unavailable:
            Text("不可用")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
        }
    }

    // MARK: - Privacy: On-Device Instant-Launch Cache Rows

    private var snapshotCacheRows: some View {
        VStack(spacing: 0) {
            SettingsToggleRow(
                icon: "internaldrive",
                title: "本机秒开缓存",
                subtitle: snapshotCache.isEnabled
                    ? "硬件加密保护 · 排除 iCloud 备份"
                    : "已关闭，关闭时自动清理本地快照",
                isOn: $snapshotCache.isEnabled,
                tint: toggleTint,
                palette: palette
            ) { _ in
                fireSoftHaptic()
            }

            if snapshotCache.isEnabled || snapshotCache.hasCachedData {
                SettingsCardDivider(palette: palette, leadingInset: 52)

                Button {
                    fireWarningHaptic()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        snapshotCache.purgeAll()
                    }
                } label: {
                    HStack(spacing: 12) {
                        SettingsMonoIcon(
                            "trash",
                            palette: palette,
                            tintOverride: snapshotCache.hasCachedData
                                ? Color.vermilion.opacity(0.90)
                                : palette.tertiaryInk
                        )

                        Text("清空本机缓存")
                            .font(.subheadline)
                            .foregroundStyle(
                                snapshotCache.hasCachedData
                                    ? Color.vermilion.opacity(0.92)
                                    : palette.tertiaryInk
                            )

                        Spacer(minLength: 8)

                        Text(snapshotCache.cacheSummary())
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryInk)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SettingsRowButtonStyle(palette: palette))
                .disabled(!snapshotCache.hasCachedData)
            }
        }
    }

    // MARK: - Destinations

    @ViewBuilder
    private func destinationView(for destination: Destination) -> some View {
        switch destination {
        case .accountAndNetwork:
            AccountAndNetworkSettingsView(
                live: live,
                configured: configured,
                networkReady: networkReady,
                checkingTail: checkingTail,
                tailStarted: tailStarted,
                liveTailnetStatusLabel: liveTailnetStatusLabel,
                isTailnetOnline: isTailnetOnline,
                authBusy: authBusy,
                authStatus: authStatus,
                deltas: deltas,
                diagnosticNote: diagnosticNote,
                appVersion: appVersion,
                hapticsEnabled: hapticsEnabled,
                isPreviewIsolated: isPreviewIsolated,
                palette: palette,
                mtlsConfig: $mtlsConfig,
                mtlsIdentity: $mtlsIdentity,
                mtlsLastLatencyMs: $mtlsLastLatencyMs,
                probingMTLS: $probingMTLS,
                onCheckTail: {
                    fireTapHaptic()
                    onCheckTail()
                },
                onLogin: {
                    fireTapHaptic()
                    onLogin()
                },
                onRequestForget: {
                    fireWarningHaptic()
                    confirmForget = true
                },
                onOpenScratchpad: {
                    fireTapHaptic()
                    navigationPath.append(.scratchpad)
                },
                onSyncTailnet: onAppearSyncTailnet,
                onTransportModeChanged: onTransportModeChanged,
                onProbeDirectMTLS: onProbeDirectMTLS
            )

        case .rules:
            RulesSettingsView(
                memoryStore: memoryStore,
                hapticsEnabled: hapticsEnabled,
                palette: palette
            )

        case .capabilities:
            LocalDataBridgeView(
                bridge: contextBridge,
                memory: memoryStore,
                rhythm: lifeRhythm,
                voiceEngine: voiceEngine
            )

        case .quietHours:
            QuietHoursSettingsView(
                lifeRhythm: lifeRhythm,
                contextBridge: contextBridge,
                hapticsEnabled: hapticsEnabled,
                palette: palette
            )

        case .quickLaunch:
            QuickLaunchGuideView(
                hapticsEnabled: hapticsEnabled,
                palette: palette
            )

        case .memoryPrivacy:
            MemoryPrivacySettingsView(
                memoryStore: memoryStore,
                hapticsEnabled: hapticsEnabled,
                palette: palette
            ) {
                fireTapHaptic()
                navigationPath.append(.memoryLedger)
            }

        case .memoryLedger:
            PersonalMemoryView(memory: memoryStore)

        case .networkProtection:
            NetworkProtectionSettingsView(
                liveTailnetStatusLabel: liveTailnetStatusLabel,
                isTailnetOnline: isTailnetOnline,
                transportMode: transportMode,
                directMTLSStatusLabel: directMTLSStatusLabel,
                isDirectMTLSReady: isDirectMTLSReady,
                palette: palette
            )

        case .scratchpad:
            LocalScratchpadView(tasks: $tasks, notes: $notes, palette: palette)
        }
    }

    // MARK: - Section Builder & Helpers

    private func settingsGroup<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                content()
            }
            .background(
                palette.surface,
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )
        }
    }

    private func openSystemLocationSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            openURL(url)
        }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            openURL(url)
        }
        #endif
    }

    private func fireTapHaptic() {
        if hapticsEnabled { Haptics.tap() }
    }

    private func fireSoftHaptic() {
        if hapticsEnabled { Haptics.soft() }
    }

    private func fireWarningHaptic() {
        if hapticsEnabled { Haptics.warning() }
    }
}

// MARK: - Shared Monochrome Chrome Primitives

private enum SettingsChrome {
    static func toggleTint(for palette: UltronPalette) -> Color {
        palette.isDark
            ? Color(red: 0.48, green: 0.455, blue: 0.425)
            : Color(red: 0.145, green: 0.138, blue: 0.130)
    }
}

private struct SettingsMonoIcon: View {
    let systemName: String
    let palette: UltronPalette
    var tintOverride: Color? = nil

    init(_ systemName: String, palette: UltronPalette, tintOverride: Color? = nil) {
        self.systemName = systemName
        self.palette = palette
        self.tintOverride = tintOverride
    }

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16.5, weight: .regular))
            .foregroundStyle(tintOverride ?? palette.ink.opacity(0.76))
            .frame(width: 24, alignment: .center)
    }
}

private struct SettingsCardDivider: View {
    let palette: UltronPalette
    var leadingInset: CGFloat = 16

    var body: some View {
        Rectangle()
            .fill(palette.hairline)
            .frame(height: 0.6)
            .padding(.leading, leadingInset)
    }
}

private struct SettingsRowButtonStyle: ButtonStyle {
    let palette: UltronPalette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                configuration.isPressed
                    ? palette.ink.opacity(palette.isDark ? 0.07 : 0.04)
                    : Color.clear
            )
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct SettingsNavRowContent: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var trailing: String? = nil
    var trailingMonospaced: Bool = false
    let palette: UltronPalette

    var body: some View {
        HStack(spacing: 12) {
            SettingsMonoIcon(icon, palette: palette)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            if let trailing, !trailing.isEmpty {
                Group {
                    if trailingMonospaced {
                        Text(trailing)
                            .font(.subheadline.monospacedDigit())
                    } else {
                        Text(trailing)
                            .font(.subheadline)
                    }
                }
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(1)
                .contentTransition(.opacity)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.tertiaryInk)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13.5)
        .contentShape(Rectangle())
    }
}

private struct SettingsToggleRow: View {
    let icon: String
    let title: String
    let subtitle: String?
    @Binding var isOn: Bool
    let tint: Color
    let palette: UltronPalette
    var onChange: ((Bool) -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsMonoIcon(icon, palette: palette)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 10)

            Toggle("", isOn: $isOn)
                .labelsHidden()
                .tint(tint)
                .accessibilityLabel(title)
                .onChange(of: isOn) { _, next in
                    onChange?(next)
                }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, subtitle == nil ? 11.5 : 12.5)
    }
}

private struct SettingsMenuRow<MenuContent: View>: View {
    let icon: String
    let title: String
    let selectedLabel: String
    let palette: UltronPalette
    @ViewBuilder let menuContent: () -> MenuContent

    var body: some View {
        HStack(spacing: 12) {
            SettingsMonoIcon(icon, palette: palette)

            Text(title)
                .font(.subheadline)
                .foregroundStyle(palette.ink)

            Spacer(minLength: 8)

            Menu {
                menuContent()
            } label: {
                HStack(spacing: 4) {
                    Text(selectedLabel)
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                        .contentTransition(.opacity)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.tertiaryInk)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12.5)
    }
}

// MARK: - Subpage 1: Account & Transport Settings (Tailscale / HTTPS + mTLS)

private struct PendingPKCS12Import: Identifiable {
    let id = UUID()
    let fileName: String
    let data: Data
}

private struct AccountAndNetworkSettingsView: View {
    private enum MTLSField: Hashable {
        case endpoint
        case serverPin
    }

    private enum CertExpiryStatus {
        case valid
        case expiringSoon
        case expired
        case unknown
    }

    let live: Bool
    let configured: Bool
    let networkReady: Bool
    let checkingTail: Bool
    let tailStarted: Bool
    let liveTailnetStatusLabel: String
    let isTailnetOnline: Bool
    let authBusy: Bool
    let authStatus: String
    let deltas: Int?
    let diagnosticNote: String?
    let appVersion: String
    let hapticsEnabled: Bool
    let isPreviewIsolated: Bool
    let palette: UltronPalette
    @Binding var mtlsConfig: MTLSConfiguration
    @Binding var mtlsIdentity: MTLSIdentitySummary?
    @Binding var mtlsLastLatencyMs: Int?
    @Binding var probingMTLS: Bool
    let onCheckTail: () -> Void
    let onLogin: () -> Void
    let onRequestForget: () -> Void
    let onOpenScratchpad: () -> Void
    let onSyncTailnet: (() -> Void)?
    let onTransportModeChanged: ((TransportRouteMode) -> Void)?
    let onProbeDirectMTLS: (() async throws -> Int)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var segmentNamespace
    @FocusState private var focusedField: MTLSField?

    @State private var showDiagnostics = false
    @State private var endpointDraft: String
    @State private var pinDraft: String
    @State private var showServerPinSection: Bool
    @State private var endpointSavedFeedback = false
    @State private var pinSavedFeedback = false
    @State private var showCertImporter = false
    @State private var pendingImport: PendingPKCS12Import?
    @State private var confirmRemoveIdentity = false
    @State private var certStatusMessage: String?
    @State private var mtlsProbeError: String?

    init(
        live: Bool,
        configured: Bool,
        networkReady: Bool,
        checkingTail: Bool,
        tailStarted: Bool,
        liveTailnetStatusLabel: String,
        isTailnetOnline: Bool,
        authBusy: Bool,
        authStatus: String,
        deltas: Int?,
        diagnosticNote: String?,
        appVersion: String,
        hapticsEnabled: Bool,
        isPreviewIsolated: Bool,
        palette: UltronPalette,
        mtlsConfig: Binding<MTLSConfiguration>,
        mtlsIdentity: Binding<MTLSIdentitySummary?>,
        mtlsLastLatencyMs: Binding<Int?>,
        probingMTLS: Binding<Bool>,
        onCheckTail: @escaping () -> Void,
        onLogin: @escaping () -> Void,
        onRequestForget: @escaping () -> Void,
        onOpenScratchpad: @escaping () -> Void,
        onSyncTailnet: (() -> Void)?,
        onTransportModeChanged: ((TransportRouteMode) -> Void)?,
        onProbeDirectMTLS: (() async throws -> Int)?
    ) {
        self.live = live
        self.configured = configured
        self.networkReady = networkReady
        self.checkingTail = checkingTail
        self.tailStarted = tailStarted
        self.liveTailnetStatusLabel = liveTailnetStatusLabel
        self.isTailnetOnline = isTailnetOnline
        self.authBusy = authBusy
        self.authStatus = authStatus
        self.deltas = deltas
        self.diagnosticNote = diagnosticNote
        self.appVersion = appVersion
        self.hapticsEnabled = hapticsEnabled
        self.isPreviewIsolated = isPreviewIsolated
        self.palette = palette
        self._mtlsConfig = mtlsConfig
        self._mtlsIdentity = mtlsIdentity
        self._mtlsLastLatencyMs = mtlsLastLatencyMs
        self._probingMTLS = probingMTLS
        self.onCheckTail = onCheckTail
        self.onLogin = onLogin
        self.onRequestForget = onRequestForget
        self.onOpenScratchpad = onOpenScratchpad
        self.onSyncTailnet = onSyncTailnet
        self.onTransportModeChanged = onTransportModeChanged
        self.onProbeDirectMTLS = onProbeDirectMTLS
        _endpointDraft = State(initialValue: mtlsConfig.wrappedValue.endpoint)
        _pinDraft = State(initialValue: mtlsConfig.wrappedValue.serverCertSHA256Pin)
        _showServerPinSection = State(initialValue: !mtlsConfig.wrappedValue.serverCertSHA256Pin.isEmpty)
    }

    private static var pkcs12ContentTypes: [UTType] {
        var types: [UTType] = [.pkcs12]
        let pfx = UTType(filenameExtension: "pfx") ?? .data
        if !types.contains(pfx) {
            types.append(pfx)
        }
        return types
    }

    private static let certDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年MM月dd日"
        return formatter
    }()

    private var mode: TransportRouteMode {
        mtlsConfig.mode
    }

    private var isDirectMTLS: Bool {
        mode == .directMTLS
    }

    private var trimmedEndpointDraft: String {
        endpointDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedEndpointDraftURL: URL? {
        MTLSConfigStore.normalizedEndpoint(endpointDraft)
    }

    private var isEndpointDraftValid: Bool {
        normalizedEndpointDraftURL != nil
    }

    private var hasUnsavedEndpointChanges: Bool {
        let candidate = normalizedEndpointDraftURL?.absoluteString ?? trimmedEndpointDraft
        return candidate != mtlsConfig.endpoint
    }

    private var trimmedPinDraft: String {
        pinDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedPinDraft: String? {
        MTLSConfigStore.normalizedServerPin(pinDraft)
    }

    private var isPinDraftValid: Bool {
        normalizedPinDraft != nil
    }

    private var hasUnsavedPinChanges: Bool {
        let candidate = normalizedPinDraft ?? trimmedPinDraft
        return candidate != mtlsConfig.serverCertSHA256Pin
    }

    private var isSavedDirectMTLSReady: Bool {
        MTLSConfigStore.normalizedEndpoint(mtlsConfig.endpoint) != nil
            && MTLSConfigStore.normalizedServerPin(mtlsConfig.serverCertSHA256Pin) != nil
            && mtlsIdentity != nil
    }

    private var directMTLSStatusLine: String {
        if !configured { return "离线预览" }
        if probingMTLS { return "正在检测 mTLS 直连…" }
        if let ms = mtlsLastLatencyMs, isSavedDirectMTLSReady {
            return "HTTPS + mTLS 已就绪 · \(ms) ms"
        }
        if MTLSConfigStore.normalizedEndpoint(mtlsConfig.endpoint) == nil && mtlsIdentity == nil {
            return "待填写端点并导入客户端证书"
        }
        if MTLSConfigStore.normalizedEndpoint(mtlsConfig.endpoint) == nil {
            return "待填写合法 https:// 端点"
        }
        if mtlsIdentity == nil {
            return "待导入客户端证书"
        }
        if MTLSConfigStore.normalizedServerPin(mtlsConfig.serverCertSHA256Pin) == nil {
            return "服务端指纹格式有误"
        }
        return "HTTPS + mTLS 已配置"
    }

    private var isActiveModeBusy: Bool {
        isDirectMTLS ? probingMTLS : checkingTail
    }

    private var isActiveModeReady: Bool {
        isDirectMTLS ? isSavedDirectMTLSReady : isTailnetOnline
    }

    private var summaryDotColor: Color {
        if !configured { return palette.tertiaryInk }
        if live && isActiveModeReady { return .jade }
        if live || isActiveModeReady { return .amberWarm }
        return palette.tertiaryInk
    }

    private var summaryTitle: String {
        if !configured { return "本机预览模式" }
        if isDirectMTLS {
            if live && isSavedDirectMTLSReady {
                if let ms = mtlsLastLatencyMs {
                    return "HTTPS + mTLS 已就绪 · \(ms) ms"
                }
                return "已直连你的 Hermes"
            }
            if live { return "请完善 mTLS 直连配置" }
            if isSavedDirectMTLSReady { return "mTLS 已就绪，等待登录" }
            return "配置 HTTPS + mTLS 直连"
        } else {
            if live && isTailnetOnline { return "已连接你的 Hermes" }
            if live { return "已登录 Hermes" }
            if isTailnetOnline { return "私网已就绪，等待登录" }
            return "等待建立私网连接"
        }
    }

    private var summarySubtitle: String {
        if !configured { return "当前缺少服务配置，对话仅作离线本机临时演示。" }
        if isDirectMTLS {
            if live && isSavedDirectMTLSReady {
                return "所有对话、历史与令牌刷新均经由 HTTPS + mTLS 双向证书直连你的私有服务。"
            }
            if isSavedDirectMTLSReady {
                return "HTTPS 端点与客户端证书均已就绪，下一步可使用 Authentik 登录。"
            }
            return "填写私有 HTTPS 端点并导入 .p12 客户端证书，即可直接走系统网络低延迟直连。"
        } else {
            if live { return "所有对话、历史与令牌刷新均仅经由内置 Tailscale 私网直连。" }
            if isTailnetOnline { return "内置 Tailscale 私网路径已可用，下一步可使用 Authentik 登录。" }
            return "先建立内置 Tailscale 私网连接，再通过 Authentik 登录账户。"
        }
    }

    private var diagnosticNormalizedEndpoint: String {
        if let url = MTLSConfigStore.normalizedEndpoint(mtlsConfig.endpoint) {
            return url.absoluteString
        }
        return "未配置"
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                transportModeSelector

                // Overview card
                HStack(alignment: .top, spacing: 14) {
                    AssistantMark(breathing: isActiveModeBusy || authBusy)
                        .frame(width: 40, height: 40)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(summaryDotColor)
                                .frame(width: 7, height: 7)
                            Text(summaryTitle)
                                .font(.headline)
                                .foregroundStyle(palette.ink)
                                .contentTransition(.opacity)
                        }
                        Text(summarySubtitle)
                            .font(.footnote)
                            .foregroundStyle(palette.secondaryInk)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.6)
                )

                if isDirectMTLS {
                    directMTLSSections
                } else {
                    tailscaleSection
                }

                authentikSection

                diagnosticsSection

                if !configured {
                    VStack(spacing: 0) {
                        Button(action: onOpenScratchpad) {
                            SettingsNavRowContent(
                                icon: "note.text",
                                title: "离线本机临时演示",
                                subtitle: "仅存内存、退出即清空，未接入 Hermes",
                                palette: palette
                            )
                        }
                        .buttonStyle(SettingsRowButtonStyle(palette: palette))
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle("连接与账户")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onChange(of: focusedField) { previous, current in
            if previous == .endpoint && current != .endpoint {
                commitEndpoint(showFeedback: false)
            }
            if previous == .serverPin && current != .serverPin {
                commitPin(showFeedback: false)
            }
        }
        .onDisappear {
            commitEndpoint(showFeedback: false)
            commitPin(showFeedback: false)
        }
        .fileImporter(
            isPresented: $showCertImporter,
            allowedContentTypes: Self.pkcs12ContentTypes
        ) { result in
            handlePKCS12FileSelection(result)
        }
        .sheet(item: $pendingImport, onDismiss: {
            pendingImport = nil
        }) { pending in
            MTLSPassphraseSheet(
                pending: pending,
                palette: palette,
                hapticsEnabled: hapticsEnabled,
                isPreviewIsolated: isPreviewIsolated
            ) { importedSummary in
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    mtlsIdentity = importedSummary
                    mtlsLastLatencyMs = nil
                    mtlsProbeError = nil
                    certStatusMessage = nil
                    pendingImport = nil
                }
                if mtlsConfig.mode == .directMTLS {
                    onTransportModeChanged?(.directMTLS)
                }
            } onCancel: {
                pendingImport = nil
            }
        }
        .alert("移除客户端证书？", isPresented: $confirmRemoveIdentity) {
            Button("取消", role: .cancel) {}
            Button("移除证书", role: .destructive) {
                removeClientIdentity()
            }
        } message: {
            Text("将从此设备的数据保护钥匙串中删除 mTLS 客户端私钥与证书。移除后可随时重新导入 .p12 文件。")
        }
    }

    // MARK: - Transport Mode Segmented Selector

    private var transportModeSelector: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("连接通道")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 6)

            HStack(spacing: 4) {
                modeSegmentButton(mode: .tailscale, title: "内置 Tailscale 私网")
                modeSegmentButton(mode: .directMTLS, title: "HTTPS + mTLS 极速直连")
            }
            .padding(3.5)
            .background(
                palette.surfaceSoft,
                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )
            .disabled(authBusy || probingMTLS)
            .opacity((authBusy || probingMTLS) ? 0.6 : 1)
        }
    }

    private func modeSegmentButton(mode target: TransportRouteMode, title: String) -> some View {
        let selected = (mode == target)

        return Button {
            selectTransportMode(target)
        } label: {
            Text(title)
                .font(.footnote.weight(selected ? .semibold : .medium))
                .foregroundStyle(selected ? palette.ink : palette.secondaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.84)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 10)
                .padding(.vertical, 9.5)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                            .fill(palette.surface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                                    .stroke(palette.hairline, lineWidth: 0.6)
                            )
                            .shadow(color: palette.contactShadow, radius: 4, x: 0, y: 1.5)
                            .modifier(SegmentMatchedGeometryModifier(
                                id: "ultron-transport-segment",
                                namespace: segmentNamespace,
                                enabled: !reduceMotion
                            ))
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Tailscale Section (only shown in .tailscale mode)

    private var tailscaleSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Tailscale 私网")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    SettingsMonoIcon("network", palette: palette)
                    Text("私网状态")
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                    Spacer(minLength: 8)
                    if checkingTail {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text(liveTailnetStatusLabel)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isTailnetOnline ? Color.jade : palette.secondaryInk)
                            .multilineTextAlignment(.trailing)
                            .contentTransition(.opacity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13.5)

                SettingsCardDivider(palette: palette, leadingInset: 52)

                Button(action: onCheckTail) {
                    HStack(spacing: 12) {
                        SettingsMonoIcon(
                            isTailnetOnline ? "arrow.clockwise" : "bolt.horizontal.circle",
                            palette: palette
                        )
                        Text(tailStarted || isTailnetOnline ? "重新检测私网或授权" : "连接 Tailscale 私网")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.ink)
                        Spacer()
                        if checkingTail {
                            Text("检测中…")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryInk)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SettingsRowButtonStyle(palette: palette))
                .disabled(!networkReady || checkingTail || authBusy || !configured)
                .opacity((!networkReady || checkingTail || authBusy || !configured) ? 0.5 : 1)
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )

            Text("授权后 Ultron 作为独立设备加入你的私网，不接管系统 VPN，也不会降级走公网。")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .padding(.horizontal, 8)
        }
    }

    // MARK: - Direct HTTPS + mTLS Sections (only shown in .directMTLS mode)

    private var directMTLSSections: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Reassuring zero-profile explanation banner
            HStack(alignment: .top, spacing: 11) {
                SettingsMonoIcon("key.horizontal", palette: palette)
                    .padding(.top, 1)

                Text("像 SSH 密钥一样仅在 Ultron 应用内导入 .p12 客户端证书，\(Text("无需在 iPhone 系统设置里安装描述文件或信任证书").fontWeight(.medium).foregroundStyle(palette.ink))；直接走系统代理/梯子，不启动 Tailscale。")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )

            // 1. HTTPS Endpoint Input
            mtlsEndpointSection

            // 2. Client Certificate (.p12 / .pfx)
            mtlsCertificateSection

            // 3. Optional Server Certificate SHA-256 Pin
            mtlsServerPinSection

            // 4. One-tap Direct mTLS Probe
            mtlsProbeSection
        }
    }

    private var mtlsEndpointSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("HTTPS 端点")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    SettingsMonoIcon("globe", palette: palette)

                    TextField("https://hermes.yourdomain.com", text: $endpointDraft)
                        .textFieldStyle(.plain)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(palette.ink)
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        #endif
                        .submitLabel(.done)
                        .focused($focusedField, equals: .endpoint)
                        .onChange(of: endpointDraft) { _, _ in
                            endpointSavedFeedback = false
                            mtlsProbeError = nil
                        }
                        .onSubmit {
                            focusedField = nil
                            commitEndpoint(showFeedback: true)
                        }

                    if hasUnsavedEndpointChanges && (isEndpointDraftValid || trimmedEndpointDraft.isEmpty) {
                        Button {
                            focusedField = nil
                            commitEndpoint(showFeedback: true)
                        } label: {
                            Text("保存")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(palette.surfaceSoft, in: Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(palette.hairline, lineWidth: 0.65)
                                )
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
                    } else if isEndpointDraftValid {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(Color.jade)
                    } else if !trimmedEndpointDraft.isEmpty {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(Color.amberWarm)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13.5)

                if !trimmedEndpointDraft.isEmpty && !isEndpointDraftValid {
                    SettingsCardDivider(palette: palette, leadingInset: 52)
                    Text(
                        trimmedEndpointDraft.lowercased().hasPrefix("http://")
                            ? "仅支持 https:// 加密端点，拒绝明文 HTTP。"
                            : "请输入合法的 https://域名[:端口]（不含路径、查询参数或凭据）。"
                    )
                    .font(.caption)
                    .foregroundStyle(Color.amberWarm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10.5)
                }
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )

            Text(
                endpointSavedFeedback
                    ? "已保存 HTTPS 端点。"
                    : "输入你的反代 HTTPS 域名（如 https://hermes.yourdomain.com），失焦或点按保存即自动生效。"
            )
            .font(.caption)
            .foregroundStyle(endpointSavedFeedback ? Color.jade : palette.tertiaryInk)
            .padding(.horizontal, 8)
        }
    }

    private var mtlsCertificateSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("客户端证书 (.p12 / .pfx)")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                if let identity = mtlsIdentity {
                    let expiry = certExpiryStatus(for: identity.expiresAt)

                    VStack(alignment: .leading, spacing: 11) {
                        HStack(alignment: .center, spacing: 12) {
                            SettingsMonoIcon(
                                "checkmark.seal",
                                palette: palette,
                                tintOverride: expiry == .expired ? Color.vermilion : Color.jade
                            )

                            VStack(alignment: .leading, spacing: 2.5) {
                                Text(identity.commonName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(palette.ink)
                                    .lineLimit(1)
                                    .truncationMode(.middle)

                                Text("已导入本机数据保护钥匙串")
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondaryInk)
                            }

                            Spacer(minLength: 8)

                            if expiry == .expired {
                                Text("已过期")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.vermilion)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3)
                                    .background(palette.vermilionWash, in: Capsule())
                            } else if expiry == .expiringSoon {
                                Text("即将到期")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.amberWarm)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 3)
                                    .background(palette.amberWash, in: Capsule())
                            }
                        }

                        VStack(spacing: 7) {
                            diagnosticRow(label: "SHA-256 指纹", value: identity.sha256Prefix, monospaced: true)
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text("到期时间")
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryInk)
                                Spacer(minLength: 8)
                                Text(formattedCertExpiry(identity.expiresAt))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(
                                        expiry == .expired
                                            ? Color.vermilion
                                            : (expiry == .expiringSoon ? Color.amberWarm : palette.ink.opacity(0.86))
                                    )
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)

                    SettingsCardDivider(palette: palette, leadingInset: 52)

                    Button {
                        if hapticsEnabled { Haptics.tap() }
                        certStatusMessage = nil
                        showCertImporter = true
                    } label: {
                        HStack(spacing: 12) {
                            SettingsMonoIcon("arrow.triangle.2.circlepath", palette: palette)
                            Text("更换证书")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.ink)
                            Spacer()
                            Text(".p12 / .pfx")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowButtonStyle(palette: palette))
                    .disabled(probingMTLS || authBusy)

                    SettingsCardDivider(palette: palette, leadingInset: 52)

                    Button {
                        if hapticsEnabled { Haptics.warning() }
                        confirmRemoveIdentity = true
                    } label: {
                        HStack(spacing: 12) {
                            SettingsMonoIcon(
                                "trash",
                                palette: palette,
                                tintOverride: Color.vermilion.opacity(0.92)
                            )
                            Text("移除证书")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.vermilion.opacity(0.92))
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowButtonStyle(palette: palette))
                    .disabled(probingMTLS || authBusy)
                } else {
                    Button {
                        if hapticsEnabled { Haptics.tap() }
                        certStatusMessage = nil
                        showCertImporter = true
                    } label: {
                        HStack(spacing: 12) {
                            SettingsMonoIcon("doc.badge.plus", palette: palette)
                            VStack(alignment: .leading, spacing: 2.5) {
                                Text("从“文件”导入客户端证书 (.p12 / .pfx)")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.ink)
                                Text("私钥直接存入设备钥匙串，不留存原始证书文件")
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryInk)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowButtonStyle(palette: palette))
                    .disabled(probingMTLS || authBusy)
                }

                if let certStatusMessage, !certStatusMessage.isEmpty {
                    SettingsCardDivider(palette: palette, leadingInset: 52)
                    Text(certStatusMessage)
                        .font(.caption)
                        .foregroundStyle(Color.amberWarm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10.5)
                }
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )
        }
    }

    private var mtlsServerPinSection: some View {
        VStack(spacing: 0) {
            Button {
                if hapticsEnabled { Haptics.soft() }
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    showServerPinSection.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    SettingsMonoIcon("checkmark.shield", palette: palette)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("服务端证书 SHA-256 指纹（可选）")
                            .font(.subheadline)
                            .foregroundStyle(palette.ink)
                        Text(mtlsConfig.serverCertSHA256Pin.isEmpty ? "当前留空 · 系统 CA 严格校验" : "已启用 64 位证书指纹固定")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(showServerPinSection ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsRowButtonStyle(palette: palette))

            if showServerPinSection {
                SettingsCardDivider(palette: palette, leadingInset: 16)

                VStack(alignment: .leading, spacing: 10) {
                    Text("使用 Let's Encrypt / Cloudflare 等正规 HTTPS 证书时留空即可；自签反代证书请填写 64 位 SHA-256 指纹。")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                    TextField("留空使用系统 CA，或输入 64 位十六进制指纹", text: $pinDraft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.caption.monospaced())
                        .foregroundStyle(palette.ink)
                        .lineLimit(2...3)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        #endif
                        .submitLabel(.done)
                        .focused($focusedField, equals: .serverPin)
                        .onChange(of: pinDraft) { _, _ in
                            pinSavedFeedback = false
                            mtlsProbeError = nil
                        }
                        .onSubmit {
                            focusedField = nil
                            commitPin(showFeedback: true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.6)
                        )

                    HStack(spacing: 8) {
                        if pinSavedFeedback {
                            Text("已保存指纹策略")
                                .font(.caption)
                                .foregroundStyle(Color.jade)
                        } else if trimmedPinDraft.isEmpty {
                            Text("留空即严格走系统受信任 CA 校验")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryInk)
                        } else if isPinDraftValid {
                            Text("格式有效（64 位 SHA-256）")
                                .font(.caption)
                                .foregroundStyle(Color.jade)
                        } else {
                            Text("需为 64 位十六进制（支持冒号分隔），或留空")
                                .font(.caption)
                                .foregroundStyle(Color.amberWarm)
                        }

                        Spacer(minLength: 6)

                        if !trimmedPinDraft.isEmpty {
                            Button("清空") {
                                focusedField = nil
                                pinDraft = ""
                                commitPin(showFeedback: true)
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                            .buttonStyle(.plain)
                        }

                        if hasUnsavedPinChanges && isPinDraftValid {
                            Button {
                                focusedField = nil
                                commitPin(showFeedback: true)
                            } label: {
                                Text("保存")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.ink)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4.5)
                                    .background(palette.surfaceSoft, in: Capsule())
                                    .overlay(
                                        Capsule()
                                            .stroke(palette.hairline, lineWidth: 0.65)
                                    )
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.95))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .transition(.opacity)
            }
        }
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.6)
        )
    }

    private var mtlsProbeSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("直连检测")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    SettingsMonoIcon("bolt", palette: palette)
                    Text("直连状态")
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                    Spacer(minLength: 8)
                    if probingMTLS {
                        ProgressView()
                            .controlSize(.small)
                    } else if mtlsProbeError != nil {
                        Text("未通过")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.amberWarm)
                    } else {
                        Text(directMTLSStatusLine)
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(
                                (mtlsLastLatencyMs != nil && isSavedDirectMTLSReady)
                                    ? Color.jade
                                    : palette.secondaryInk
                            )
                            .multilineTextAlignment(.trailing)
                            .contentTransition(.opacity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13.5)

                if let mtlsProbeError, !mtlsProbeError.isEmpty {
                    SettingsCardDivider(palette: palette, leadingInset: 52)
                    Text(mtlsProbeError)
                        .font(.caption)
                        .foregroundStyle(Color.amberWarm)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                }

                SettingsCardDivider(palette: palette, leadingInset: 52)

                Button {
                    runMTLSProbe()
                } label: {
                    HStack(spacing: 12) {
                        SettingsMonoIcon("bolt.horizontal.circle", palette: palette)
                        Text("检测 mTLS 直连")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.ink)
                        Spacer()
                        if probingMTLS {
                            Text("检测中…")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryInk)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SettingsRowButtonStyle(palette: palette))
                .disabled(probingMTLS || authBusy)
                .opacity((probingMTLS || authBusy) ? 0.5 : 1)
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )
        }
    }

    // MARK: - Authentik Account Section (Shared Across Modes)

    private var authentikSection: some View {
        let loginDisabled = isDirectMTLS
            ? (authBusy || probingMTLS || !configured)
            : (authBusy || checkingTail || !configured)

        return VStack(alignment: .leading, spacing: 7) {
            Text("Authentik 身份账户")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                Button {
                    focusedField = nil
                    commitEndpoint(showFeedback: false)
                    commitPin(showFeedback: false)
                    onLogin()
                } label: {
                    HStack(spacing: 12) {
                        SettingsMonoIcon("person.badge.key", palette: palette)
                        Text(live ? "重新使用 Authentik 登录" : "使用 Authentik 登录")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.ink)
                        Spacer()
                        if authBusy {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13.5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SettingsRowButtonStyle(palette: palette))
                .disabled(loginDisabled)
                .opacity(loginDisabled ? 0.5 : 1)

                if !authStatus.isEmpty {
                    SettingsCardDivider(palette: palette, leadingInset: 52)
                    Text(authStatus)
                        .font(.caption)
                        .foregroundStyle(Color.amberWarm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                }

                if live {
                    SettingsCardDivider(palette: palette, leadingInset: 52)
                    Button(action: onRequestForget) {
                        HStack(spacing: 12) {
                            SettingsMonoIcon(
                                "rectangle.portrait.and.arrow.right",
                                palette: palette,
                                tintOverride: Color.vermilion.opacity(0.92)
                            )
                            Text("清除本机登录")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.vermilion.opacity(0.92))
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowButtonStyle(palette: palette))
                    .disabled(authBusy)
                }
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )

            Text(
                live
                    ? "登录凭据仅加密保存在此设备钥匙串中。清除本机登录不会撤销服务器会话。"
                    : (isDirectMTLS
                        ? "浏览器完成 Authentik 认证后，令牌兑换与后续全部消息将经 HTTPS + mTLS 双向证书直连私有服务。"
                        : "浏览器完成 Authentik 认证后，令牌兑换与后续全部消息仅走内置 Tailscale 私网。")
            )
            .font(.caption)
            .foregroundStyle(palette.tertiaryInk)
            .padding(.horizontal, 8)
        }
    }

    // MARK: - Collapsible Sanitized Technical Diagnostics

    private var diagnosticsSection: some View {
        VStack(spacing: 0) {
            Button {
                if hapticsEnabled { Haptics.soft() }
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    showDiagnostics.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    SettingsMonoIcon("waveform.path.ecg", palette: palette)
                    Text("技术诊断")
                        .font(.subheadline)
                        .foregroundStyle(palette.ink)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                        .rotationEffect(.degrees(showDiagnostics ? 180 : 0))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsRowButtonStyle(palette: palette))

            if showDiagnostics {
                SettingsCardDivider(palette: palette, leadingInset: 16)
                VStack(spacing: 10) {
                    if isDirectMTLS {
                        diagnosticRow(label: "连接通道", value: "HTTPS + mTLS 极速直连")
                        diagnosticRow(label: "直连端点", value: diagnosticNormalizedEndpoint, monospaced: true)
                        diagnosticRow(
                            label: "客户端证书",
                            value: mtlsIdentity.map { "已导入 · \($0.sha256Prefix)" } ?? "未导入",
                            monospaced: mtlsIdentity != nil
                        )
                        diagnosticRow(
                            label: "服务端校验",
                            value: mtlsConfig.serverCertSHA256Pin.isEmpty ? "系统 CA" : "SHA-256 指纹固定"
                        )
                        if let ms = mtlsLastLatencyMs {
                            diagnosticRow(label: "最近实测延迟", value: "\(ms) ms", monospaced: true)
                        }
                    } else {
                        diagnosticRow(label: "服务根地址", value: Gateway.root, monospaced: true)
                        diagnosticRow(label: "连接通道", value: "内置 Tailscale 私网")
                    }
                    if let deltas {
                        diagnosticRow(label: "上次回复增量帧", value: "\(deltas)", monospaced: true)
                    }
                    if let diagnosticNote, !diagnosticNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        diagnosticRow(label: "状态摘要", value: diagnosticNote)
                    }
                    diagnosticRow(label: "客户端版本", value: appVersion, monospaced: true)

                    Text("所有模型推理均在你的私有服务器完成，客户端本地不存储模型密钥。")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .transition(.opacity)
            }
        }
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.6)
        )
    }

    // MARK: - Actions & Helpers

    private func selectTransportMode(_ target: TransportRouteMode) {
        guard target != mtlsConfig.mode else { return }
        focusedField = nil
        commitEndpoint(showFeedback: false)
        commitPin(showFeedback: false)
        if hapticsEnabled { Haptics.soft() }

        var updated = mtlsConfig
        updated.mode = target
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            mtlsConfig = updated
            mtlsProbeError = nil
        }
        if !isPreviewIsolated {
            MTLSConfigStore.save(updated)
        }
        onTransportModeChanged?(target)
        if target == .tailscale {
            onSyncTailnet?()
        }
    }

    private func commitEndpoint(showFeedback: Bool) {
        let trimmed = trimmedEndpointDraft
        let nextValue: String
        if trimmed.isEmpty {
            nextValue = ""
        } else if let normalized = MTLSConfigStore.normalizedEndpoint(trimmed) {
            nextValue = normalized.absoluteString
            endpointDraft = nextValue
        } else {
            return
        }

        let changed = (nextValue != mtlsConfig.endpoint)
        if changed {
            var updated = mtlsConfig
            updated.endpoint = nextValue
            mtlsConfig = updated
            mtlsLastLatencyMs = nil
            mtlsProbeError = nil
            if !isPreviewIsolated {
                MTLSConfigStore.save(updated)
            }
            if updated.mode == .directMTLS {
                onTransportModeChanged?(.directMTLS)
            }
        }
        if showFeedback {
            if hapticsEnabled { Haptics.soft() }
            endpointSavedFeedback = true
        }
    }

    private func commitPin(showFeedback: Bool) {
        guard let normalized = MTLSConfigStore.normalizedServerPin(pinDraft) else {
            return
        }
        pinDraft = normalized
        let changed = (normalized != mtlsConfig.serverCertSHA256Pin)
        if changed {
            var updated = mtlsConfig
            updated.serverCertSHA256Pin = normalized
            mtlsConfig = updated
            mtlsLastLatencyMs = nil
            mtlsProbeError = nil
            if !isPreviewIsolated {
                MTLSConfigStore.save(updated)
            }
            if updated.mode == .directMTLS {
                onTransportModeChanged?(.directMTLS)
            }
        }
        if showFeedback {
            if hapticsEnabled { Haptics.soft() }
            pinSavedFeedback = true
        }
    }

    private func handlePKCS12FileSelection(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            do {
                if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                   size > 2 * 1024 * 1024 {
                    certStatusMessage = "所选文件过大，请确认选择的是有效的 .p12 或 .pfx 客户端证书。"
                    if hapticsEnabled { Haptics.warning() }
                    return
                }
                let data = try Data(contentsOf: url)
                guard !data.isEmpty, data.count <= 2 * 1024 * 1024 else {
                    certStatusMessage = "证书文件为空或格式异常，请重新选择有效的 .p12 / .pfx 文件。"
                    if hapticsEnabled { Haptics.warning() }
                    return
                }
                certStatusMessage = nil
                let fileName = url.lastPathComponent.isEmpty ? "client.p12" : url.lastPathComponent
                pendingImport = PendingPKCS12Import(fileName: fileName, data: data)
            } catch {
                certStatusMessage = "无法读取所选文件，请确认文件已下载至本机后重试。"
                if hapticsEnabled { Haptics.warning() }
            }

        case .failure(let error):
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
                return
            }
            certStatusMessage = "未完成文件选取，请重试。"
        }
    }

    private func removeClientIdentity() {
        if !isPreviewIsolated {
            _ = MTLSIdentityVault.remove()
        }
        if hapticsEnabled { Haptics.warning() }
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            mtlsIdentity = nil
            mtlsLastLatencyMs = nil
            mtlsProbeError = nil
            certStatusMessage = nil
        }
        if mtlsConfig.mode == .directMTLS {
            onTransportModeChanged?(.directMTLS)
        }
    }

    private func runMTLSProbe() {
        guard !probingMTLS else { return }
        focusedField = nil
        if hapticsEnabled { Haptics.tap() }

        let endpointOK = MTLSConfigStore.normalizedEndpoint(endpointDraft) != nil
        let pinOK = MTLSConfigStore.normalizedServerPin(pinDraft) != nil
        let activeIdentity = isPreviewIsolated ? mtlsIdentity : MTLSIdentityVault.summary()
        mtlsIdentity = activeIdentity

        guard endpointOK, activeIdentity != nil else {
            mtlsLastLatencyMs = nil
            mtlsProbeError = "请先填写合法 https:// 端点并导入客户端证书"
            if hapticsEnabled { Haptics.warning() }
            return
        }
        guard pinOK else {
            mtlsLastLatencyMs = nil
            mtlsProbeError = "服务端 SHA-256 指纹格式有误，请填写 64 位十六进制或留空"
            if hapticsEnabled { Haptics.warning() }
            return
        }

        commitEndpoint(showFeedback: false)
        commitPin(showFeedback: false)

        let probeConfig = mtlsConfig
        let probeHandler = onProbeDirectMTLS
        let previewIsolated = isPreviewIsolated
        let fallbackPreviewMs = mtlsLastLatencyMs ?? 64

        probingMTLS = true
        mtlsProbeError = nil

        Task { @MainActor in
            defer { probingMTLS = false }
            do {
                let latencyMs: Int
                if let probeHandler {
                    latencyMs = try await probeHandler()
                } else if previewIsolated {
                    try await Task.sleep(for: .milliseconds(160))
                    latencyMs = fallbackPreviewMs
                } else {
                    let channel = try DirectMTLSChannel(configuration: probeConfig)
                    defer { channel.invalidate() }
                    latencyMs = try await channel.probeLatencyMs()
                }
                mtlsLastLatencyMs = max(1, latencyMs)
                mtlsProbeError = nil
                if hapticsEnabled { Haptics.success() }
            } catch GateError.mtlsNotConfigured {
                mtlsLastLatencyMs = nil
                mtlsProbeError = "请先填写合法 https:// 端点并导入客户端证书"
                if hapticsEnabled { Haptics.warning() }
            } catch {
                mtlsLastLatencyMs = nil
                mtlsProbeError = "mTLS 握手或私网服务未就绪"
                if hapticsEnabled { Haptics.warning() }
            }
        }
    }

    private func certExpiryStatus(for date: Date?) -> CertExpiryStatus {
        guard let date else { return .unknown }
        let now = Date()
        if date <= now { return .expired }
        if date.timeIntervalSince(now) <= 30 * 24 * 3600 { return .expiringSoon }
        return .valid
    }

    private func formattedCertExpiry(_ date: Date?) -> String {
        guard let date else { return "未声明" }
        return Self.certDateFormatter.string(from: date)
    }

    private func diagnosticRow(label: String, value: String, monospaced: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.caption)
                .foregroundStyle(palette.secondaryInk)
            Spacer(minLength: 8)
            Group {
                if monospaced {
                    Text(value)
                        .font(.caption.monospaced())
                } else {
                    Text(value)
                        .font(.caption)
                }
            }
            .foregroundStyle(palette.ink.opacity(0.86))
            .lineLimit(1)
            .truncationMode(.middle)
        }
    }
}

private struct SegmentMatchedGeometryModifier: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}

private struct MTLSPassphraseSheet: View {
    let pending: PendingPKCS12Import
    let palette: UltronPalette
    let hapticsEnabled: Bool
    let isPreviewIsolated: Bool
    let onImported: (MTLSIdentitySummary) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool

    @State private var passphrase = ""
    @State private var importing = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Selected certificate file pill
                    HStack(spacing: 12) {
                        SettingsMonoIcon("key.horizontal", palette: palette)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pending.fileName)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text("PKCS#12 客户端证书")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )

                    // Passphrase field
                    VStack(alignment: .leading, spacing: 8) {
                        Text("证书保护口令")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)

                        SecureField("输入导出 .p12 时设置的口令（无口令可留空）", text: $passphrase)
                            .textFieldStyle(.plain)
                            .font(.subheadline)
                            .foregroundStyle(palette.ink)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            #endif
                            .submitLabel(.done)
                            .focused($isFocused)
                            .disabled(importing)
                            .onSubmit {
                                submitImport()
                            }
                    }
                    .padding(16)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )

                    if let errorMessage, !errorMessage.isEmpty {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(Color.amberWarm)
                            .lineSpacing(2.5)
                            .padding(.horizontal, 6)
                    }

                    Text("私钥与证书链将直接写入设备数据保护钥匙串（仅本机解锁可用），口令与原始 .p12 文件在导入后立即清除，绝不写入磁盘。")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineSpacing(3)
                        .padding(.horizontal, 6)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 28)
            }
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle("导入客户端证书")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        passphrase = ""
                        onCancel()
                        dismiss()
                    }
                    .foregroundStyle(palette.secondaryInk)
                    .disabled(importing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if importing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Button("导入") {
                            submitImport()
                        }
                        .fontWeight(.semibold)
                        .foregroundStyle(palette.ink)
                    }
                }
            }
            .onAppear {
                isFocused = true
            }
            .onDisappear {
                passphrase = ""
            }
        }
        .tint(palette.ink)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .modifier(SettingsSheetCornerModifier())
        .interactiveDismissDisabled(importing)
    }

    private func submitImport() {
        guard !importing else { return }
        let secret = passphrase
        let payload = pending.data
        passphrase = ""
        errorMessage = nil
        importing = true

        if isPreviewIsolated {
            importing = false
            let name = pending.fileName
                .replacingOccurrences(of: ".p12", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: ".pfx", with: "", options: .caseInsensitive)
            let summary = MTLSIdentitySummary(
                commonName: name.isEmpty ? "ultron-client" : name,
                sha256Prefix: "7C9E:4A21:F308:B15D",
                expiresAt: Calendar.current.date(byAdding: .year, value: 1, to: Date()),
                installedAt: Date()
            )
            if hapticsEnabled { Haptics.success() }
            onImported(summary)
            dismiss()
            return
        }

        Task {
            do {
                let summary = try await Task.detached(priority: .userInitiated) {
                    try MTLSIdentityVault.importPKCS12(payload, passphrase: secret)
                }.value
                importing = false
                if hapticsEnabled { Haptics.success() }
                onImported(summary)
                dismiss()
            } catch GateError.invalid {
                importing = false
                if hapticsEnabled { Haptics.warning() }
                errorMessage = "证书解析失败，请确认口令是否正确或文件是否为有效的 .p12 / .pfx。"
                isFocused = true
            } catch GateError.unavailable {
                importing = false
                if hapticsEnabled { Haptics.warning() }
                errorMessage = "无法写入设备钥匙串，请解锁设备后重试。"
            } catch {
                importing = false
                if hapticsEnabled { Haptics.warning() }
                errorMessage = "证书导入失败，请核对文件与口令后重试。"
                isFocused = true
            }
        }
    }
}

// MARK: - Subpage 2: Rules Settings View (Claude Duet Style)

struct RulesSettingsView: View {
    @ObservedObject var memoryStore: MemoryStore
    var hapticsEnabled: Bool = true
    var paletteOverride: UltronPalette? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var editorMode: RuleEditorMode? = nil
    @State private var isEditingList = false

    init(
        memoryStore: MemoryStore,
        hapticsEnabled: Bool = true,
        palette: UltronPalette? = nil
    ) {
        self.memoryStore = memoryStore
        self.hapticsEnabled = hapticsEnabled
        self.paletteOverride = palette
    }

    private var palette: UltronPalette {
        paletteOverride ?? UltronPalette(scheme: scheme)
    }

    private var toggleTint: Color {
        SettingsChrome.toggleTint(for: palette)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                // Top card: Duet-style explanation + "+ 添加规则" row
                VStack(spacing: 0) {
                    Text("规则会告诉 Ultron 哪些事不该做，以及何时需要询问您。")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(3.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 15)

                    SettingsCardDivider(palette: palette, leadingInset: 16)

                    Button {
                        if hapticsEnabled { Haptics.tap() }
                        editorMode = .create
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(palette.ink.opacity(0.82))
                                .frame(width: 22, alignment: .center)
                            Text("添加规则")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.ink)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowButtonStyle(palette: palette))
                }
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.6)
                )

                // Added rules list (supports toggle, edit, and delete)
                if !memoryStore.rules.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("已添加规则")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(palette.secondaryInk)
                            Spacer()
                            Text("已启用 \(memoryStore.activeRules.count) / \(memoryStore.rules.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .padding(.horizontal, 6)

                        VStack(spacing: 0) {
                            let rules = memoryStore.rules
                            ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                                if index > 0 {
                                    SettingsCardDivider(palette: palette, leadingInset: 16)
                                }
                                ruleRow(rule)
                            }
                        }
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.6)
                        )
                    }
                }

                // Examples card (one-tap "+" to add)
                VStack(alignment: .leading, spacing: 7) {
                    Text("示例")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        let examples = MemoryStore.ruleExamples
                        ForEach(Array(examples.enumerated()), id: \.offset) { index, example in
                            if index > 0 {
                                SettingsCardDivider(palette: palette, leadingInset: 16)
                            }
                            exampleRow(example)
                        }
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle("规则")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !memoryStore.rules.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(isEditingList ? "完成" : "管理") {
                        if hapticsEnabled { Haptics.soft() }
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            isEditingList.toggle()
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                }
            }
        }
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: memoryStore.rules
        )
        .animation(
            UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
            value: isEditingList
        )
        .onChange(of: memoryStore.rules.isEmpty) { _, isEmpty in
            if isEmpty {
                isEditingList = false
            }
        }
        .sheet(item: $editorMode) { mode in
            RuleEditorSheet(
                mode: mode,
                palette: palette,
                hapticsEnabled: hapticsEnabled
            ) { text in
                switch mode {
                case .create:
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        _ = memoryStore.addRule(text)
                    }
                case .edit(var existing):
                    existing.text = text
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        memoryStore.update(existing)
                    }
                }
            } onDelete: { id in
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memoryStore.remove(id: id)
                }
            }
        }
    }

    private func ruleRow(_ rule: MemoryEntry) -> some View {
        let toggleBinding = Binding<Bool>(
            get: { rule.enabled },
            set: { _ in
                if hapticsEnabled { Haptics.soft() }
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memoryStore.toggle(id: rule.id)
                }
            }
        )

        return HStack(alignment: .center, spacing: 12) {
            if isEditingList {
                Button {
                    if hapticsEnabled { Haptics.warning() }
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        memoryStore.remove(id: rule.id)
                    }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 18, weight: .regular))
                        .foregroundStyle(Color.vermilion.opacity(0.90))
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("删除规则：\(rule.trimmedText)")
            }

            Button {
                if hapticsEnabled { Haptics.tap() }
                editorMode = .edit(rule)
            } label: {
                Text(rule.trimmedText)
                    .font(.subheadline)
                    .foregroundStyle(rule.enabled ? palette.ink : palette.tertiaryInk)
                    .lineSpacing(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isEditingList {
                Toggle("", isOn: toggleBinding)
                    .labelsHidden()
                    .tint(toggleTint)
                    .accessibilityLabel("启用规则：\(rule.trimmedText)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .contextMenu {
            Button {
                editorMode = .edit(rule)
            } label: {
                Label("编辑规则", systemImage: "pencil")
            }

            Button {
                if hapticsEnabled { Haptics.soft() }
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memoryStore.toggle(id: rule.id)
                }
            } label: {
                Label(
                    rule.enabled ? "暂时停用" : "重新启用",
                    systemImage: rule.enabled ? "pause.circle" : "checkmark.circle"
                )
            }

            Divider()

            Button(role: .destructive) {
                if hapticsEnabled { Haptics.warning() }
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    memoryStore.remove(id: rule.id)
                }
            } label: {
                Label("删除规则", systemImage: "trash")
            }
        }
    }

    private func exampleRow(_ example: String) -> some View {
        let alreadyAdded = memoryStore.hasRule(example)

        return HStack(spacing: 12) {
            Text(example)
                .font(.subheadline)
                .foregroundStyle(alreadyAdded ? palette.tertiaryInk : palette.ink)
                .lineSpacing(2.5)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                guard !alreadyAdded else { return }
                if hapticsEnabled { Haptics.success() }
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    _ = memoryStore.addRule(example)
                }
            } label: {
                Image(systemName: alreadyAdded ? "checkmark" : "plus")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(alreadyAdded ? palette.tertiaryInk : palette.ink.opacity(0.78))
                    .frame(width: 30, height: 30)
                    .background(
                        alreadyAdded ? palette.surfaceSoft.opacity(0.6) : palette.surfaceSoft,
                        in: Circle()
                    )
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .disabled(alreadyAdded)
            .accessibilityLabel(alreadyAdded ? "已添加示例规则：\(example)" : "添加示例规则：\(example)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12.5)
    }
}

private enum RuleEditorMode: Identifiable {
    case create
    case edit(MemoryEntry)

    var id: String {
        switch self {
        case .create: return "create-rule"
        case .edit(let entry): return entry.id.uuidString
        }
    }
}

private struct RuleEditorSheet: View {
    let mode: RuleEditorMode
    let palette: UltronPalette
    let hapticsEnabled: Bool
    let onSave: (String) -> Void
    let onDelete: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var isFocused: Bool

    init(
        mode: RuleEditorMode,
        palette: UltronPalette,
        hapticsEnabled: Bool,
        onSave: @escaping (String) -> Void,
        onDelete: @escaping (UUID) -> Void
    ) {
        self.mode = mode
        self.palette = palette
        self.hapticsEnabled = hapticsEnabled
        self.onSave = onSave
        self.onDelete = onDelete
        switch mode {
        case .create:
            _text = State(initialValue: "")
        case .edit(let entry):
            _text = State(initialValue: entry.text)
        }
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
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
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("规则内容")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.secondaryInk)
                            Spacer()
                            Text("\(min(trimmed.count, 300))/300")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(trimmed.count > 300 ? Color.amberWarm : palette.tertiaryInk)
                        }

                        TextField("例如：周末不要安排工作与日程", text: $text, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(.body)
                            .foregroundStyle(palette.ink)
                            .lineLimit(3...6)
                            .focused($isFocused)
                    }
                    .padding(16)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.7)
                    )

                    Text("仅保存在本机账本中，启用的规则会在你附带偏好或生成晨报时明确告知 Ultron 遵守。")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineSpacing(2.5)
                        .padding(.horizontal, 6)

                    if let id = editingID {
                        Button {
                            if hapticsEnabled { Haptics.warning() }
                            onDelete(id)
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "trash")
                                    .font(.subheadline)
                                Text("删除这条规则")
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
                        .padding(.top, 6)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 28)
            }
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle(isEditing ? "编辑规则" : "添加规则")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                    .foregroundStyle(palette.secondaryInk)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "保存" : "添加") {
                        guard !trimmed.isEmpty else { return }
                        if hapticsEnabled { Haptics.success() }
                        onSave(trimmed)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(trimmed.isEmpty ? palette.tertiaryInk : palette.ink)
                    .disabled(trimmed.isEmpty)
                }
            }
            .onAppear {
                isFocused = true
            }
        }
        .tint(palette.ink)
        .presentationDragIndicator(.visible)
        .modifier(SettingsSheetCornerModifier())
    }
}

// MARK: - Subpage 3: Quiet Hours Settings View

struct QuietHoursSettingsView: View {
    @ObservedObject var lifeRhythm: LifeRhythmStore
    @ObservedObject var contextBridge: LocalContextBridge
    var hapticsEnabled: Bool = true
    var paletteOverride: UltronPalette? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var requestingNotifications = false

    init(
        lifeRhythm: LifeRhythmStore,
        contextBridge: LocalContextBridge,
        hapticsEnabled: Bool = true,
        palette: UltronPalette? = nil
    ) {
        self.lifeRhythm = lifeRhythm
        self.contextBridge = contextBridge
        self.hapticsEnabled = hapticsEnabled
        self.paletteOverride = palette
    }

    private var palette: UltronPalette {
        paletteOverride ?? UltronPalette(scheme: scheme)
    }

    private var toggleTint: Color {
        SettingsChrome.toggleTint(for: palette)
    }

    private var bedtimeBinding: Binding<Date> {
        Binding(
            get: { Self.dateFromMinutes(lifeRhythm.schedule.bedtimeMinutes) },
            set: { date in
                if hapticsEnabled { Haptics.soft() }
                var next = lifeRhythm.schedule
                next.bedtimeMinutes = Self.minutesFromDate(date)
                lifeRhythm.schedule = next
            }
        )
    }

    private var wakeBinding: Binding<Date> {
        Binding(
            get: { Self.dateFromMinutes(lifeRhythm.schedule.wakeMinutes) },
            set: { date in
                if hapticsEnabled { Haptics.soft() }
                var next = lifeRhythm.schedule
                next.wakeMinutes = Self.minutesFromDate(date)
                lifeRhythm.schedule = next
            }
        )
    }

    private var gentleReminderBinding: Binding<Bool> {
        Binding(
            get: { lifeRhythm.schedule.gentleReminderEnabled },
            set: { enabled in
                if hapticsEnabled { Haptics.soft() }
                var next = lifeRhythm.schedule
                next.gentleReminderEnabled = enabled
                lifeRhythm.schedule = next
            }
        )
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                // Schedule pickers card
                VStack(alignment: .leading, spacing: 7) {
                    Text("作息时间")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            SettingsMonoIcon("moon", palette: palette)
                            DatePicker(
                                "目标就寝时间",
                                selection: bedtimeBinding,
                                displayedComponents: .hourAndMinute
                            )
                            .font(.subheadline)
                            .foregroundStyle(palette.ink)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                        SettingsCardDivider(palette: palette, leadingInset: 52)

                        HStack(spacing: 12) {
                            SettingsMonoIcon("sunrise", palette: palette)
                            DatePicker(
                                "目标起床时间",
                                selection: wakeBinding,
                                displayedComponents: .hourAndMinute
                            )
                            .font(.subheadline)
                            .foregroundStyle(palette.ink)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )

                    Text("当前安静时段 \(lifeRhythm.quietHoursSummary)（目标睡眠约 \(String(format: "%.1f", lifeRhythm.schedule.targetSleepHours)) 小时）。修改后将实时重算有效晚睡锚点，不丢弃已有手工记录。")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineSpacing(2.5)
                        .padding(.horizontal, 8)
                }

                // Gentle late-night reminder card
                VStack(alignment: .leading, spacing: 7) {
                    Text("晚间温和提醒")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        SettingsToggleRow(
                            icon: "bell",
                            title: "超过休息时间温和轻提醒",
                            subtitle: "每晚最多提醒 1 次，配合快捷指令自动化使用，不刷屏不说教。",
                            isOn: gentleReminderBinding,
                            tint: toggleTint,
                            palette: palette
                        )

                        if lifeRhythm.schedule.gentleReminderEnabled && contextBridge.notificationAccess == .notDetermined {
                            SettingsCardDivider(palette: palette, leadingInset: 52)
                            Button {
                                guard !requestingNotifications else { return }
                                if hapticsEnabled { Haptics.tap() }
                                requestingNotifications = true
                                Task {
                                    await contextBridge.requestNotificationAccess()
                                    requestingNotifications = false
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    SettingsMonoIcon("bell.badge", palette: palette)
                                    Text(requestingNotifications ? "正在请求通知权限…" : "开启本机通知权限以送达提醒")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.ink)
                                    Spacer()
                                    if requestingNotifications {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(palette.tertiaryInk)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(SettingsRowButtonStyle(palette: palette))
                            .disabled(requestingNotifications)
                        }
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                }

                // Local rhythm logs cleanup
                VStack(alignment: .leading, spacing: 7) {
                    Text("本机节律日志")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        Button {
                            if hapticsEnabled { Haptics.warning() }
                            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                lifeRhythm.purgeSignals()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                SettingsMonoIcon(
                                    "waveform.path",
                                    palette: palette,
                                    tintOverride: lifeRhythm.signals.isEmpty
                                        ? palette.tertiaryInk
                                        : Color.vermilion.opacity(0.90)
                                )
                                Text("清除生活信号日志")
                                    .font(.subheadline)
                                    .foregroundStyle(
                                        lifeRhythm.signals.isEmpty
                                            ? palette.tertiaryInk
                                            : Color.vermilion.opacity(0.92)
                                    )
                                Spacer()
                                Text(lifeRhythm.signals.isEmpty ? "暂无记录" : "\(lifeRhythm.effectiveSignals.count) 条有效")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.tertiaryInk)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13.5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(SettingsRowButtonStyle(palette: palette))
                        .disabled(lifeRhythm.signals.isEmpty)
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )

                    Text("仅保留近 7 天本机生活节律锚点，绝不后台静默上传。")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .padding(.horizontal, 8)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle("安静时段")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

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
}

// MARK: - Subpage 4: Quick Launch Guide View (AppIntents)

struct QuickLaunchGuideView: View {
    var hapticsEnabled: Bool = true
    var paletteOverride: UltronPalette? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL

    init(hapticsEnabled: Bool = true, palette: UltronPalette? = nil) {
        self.hapticsEnabled = hapticsEnabled
        self.paletteOverride = palette
    }

    private var palette: UltronPalette {
        paletteOverride ?? UltronPalette(scheme: scheme)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                // Intro card
                VStack(alignment: .leading, spacing: 8) {
                    Text("通过系统快捷指令一键唤起 Ultron")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                    Text("Ultron 已注册「语音交代 Ultron」「打开 Ultron 今日晨报」「告诉 Ultron」与「向 Ultron 记录生活状态」四项系统快捷指令，可绑定到任意硬件或锁屏入口。")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.6)
                )

                guideCard(
                    icon: "iphone",
                    title: "iPhone 操作按钮（Action Button）",
                    steps: [
                        "打开系统「设置」→「操作按钮」",
                        "左右滑动切换至「快捷指令」，点按「选取快捷指令」",
                        "搜索并选择「语音交代 Ultron」或「告诉 Ultron」"
                    ]
                )

                guideCard(
                    icon: "lock",
                    title: "锁屏小组件与控制中心",
                    steps: [
                        "长按锁屏画面 → 轻点「自定」→ 选择「锁定屏幕」",
                        "点击小组件区或底部控制按钮 → 选择「快捷指令」",
                        "绑定「语音交代 Ultron」或「打开 Ultron 今日晨报」"
                    ]
                )

                guideCard(
                    icon: "hand.tap",
                    title: "轻点背面（所有 iPhone 通用）",
                    steps: [
                        "打开系统「设置」→「辅助功能」→「触控」→「轻点背面」",
                        "选择「轻点两下」或「轻点三下」",
                        "在底部快捷指令列表中勾选「语音交代 Ultron」"
                    ]
                )

                Button {
                    if hapticsEnabled { Haptics.tap() }
                    if let url = URL(string: "shortcuts://") {
                        openURL(url)
                    }
                } label: {
                    HStack(spacing: 8) {
                        SettingsMonoIcon("square.2.layers.3d.top.filled", palette: palette)
                        Text("打开系统「快捷指令」")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.ink)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle("一键打开 Ultron")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func guideCard(icon: String, title: String, steps: [String]) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                SettingsMonoIcon(icon, palette: palette)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(steps.enumerated()), id: \.offset) { idx, step in
                    HStack(alignment: .top, spacing: 9) {
                        Text("\(idx + 1)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.secondaryInk)
                            .frame(width: 18, height: 18)
                            .background(palette.surfaceSoft, in: Circle())
                            .padding(.top, 1)

                        Text(step)
                            .font(.footnote)
                            .foregroundStyle(palette.ink.opacity(0.88))
                            .lineSpacing(2.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.6)
        )
    }
}

// MARK: - Subpage 5: Memory Privacy Settings View (Claude Duet Style)

struct MemoryPrivacySettingsView: View {
    @ObservedObject var memoryStore: MemoryStore
    var hapticsEnabled: Bool = true
    var paletteOverride: UltronPalette? = nil
    var onOpenLedger: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme

    init(
        memoryStore: MemoryStore,
        hapticsEnabled: Bool = true,
        palette: UltronPalette? = nil,
        onOpenLedger: (() -> Void)? = nil
    ) {
        self.memoryStore = memoryStore
        self.hapticsEnabled = hapticsEnabled
        self.paletteOverride = palette
        self.onOpenLedger = onOpenLedger
    }

    private var palette: UltronPalette {
        paletteOverride ?? UltronPalette(scheme: scheme)
    }

    private var toggleTint: Color {
        SettingsChrome.toggleTint(for: palette)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                // Toggle card: "从对话生成记忆"
                VStack(spacing: 0) {
                    SettingsToggleRow(
                        icon: "sparkles",
                        title: "从对话生成记忆",
                        subtitle: "在发送消息时于本机轻量识别长期偏好建议，由您点击确认后才写入账本，不额外调用模型。",
                        isOn: $memoryStore.autoExtractCandidates,
                        tint: toggleTint,
                        palette: palette
                    ) { _ in
                        if hapticsEnabled { Haptics.soft() }
                    }
                }
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.6)
                )

                // Ledger management entry
                VStack(spacing: 0) {
                    if let onOpenLedger {
                        Button(action: onOpenLedger) {
                            SettingsNavRowContent(
                                icon: "person.text.rectangle",
                                title: "个人记忆账本",
                                subtitle: "查看、逐条开关、编辑或删除全部本机偏好与规则",
                                trailing: "已启用 \(memoryStore.enabledEntries.count) 条",
                                palette: palette
                            )
                        }
                        .buttonStyle(SettingsRowButtonStyle(palette: palette))
                    } else {
                        NavigationLink {
                            PersonalMemoryView(memory: memoryStore)
                        } label: {
                            SettingsNavRowContent(
                                icon: "person.text.rectangle",
                                title: "个人记忆账本",
                                subtitle: "查看、逐条开关、编辑或删除全部本机偏好与规则",
                                trailing: "已启用 \(memoryStore.enabledEntries.count) 条",
                                palette: palette
                            )
                        }
                        .buttonStyle(SettingsRowButtonStyle(palette: palette))
                    }
                }
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.6)
                )

                // Local transparency explanation card
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        SettingsMonoIcon("lock.shield", palette: palette)
                        Text("本机透明存储说明")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ink)
                    }

                    Text("所有记忆与行为规则仅存储在这台设备本地，不会同步至第三方云端，也不会在后台静默上传。只有在您显式附带偏好、或主动发起「今日晨报」与「晚间语音卸载」时，已启用条目才会以明文附带给你的私有 Hermes 助理。")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.6)
                )
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle("记忆")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: - Subpage 6: Network & Private Protection View

struct NetworkProtectionSettingsView: View {
    let liveTailnetStatusLabel: String
    let isTailnetOnline: Bool
    let transportMode: TransportRouteMode
    let directMTLSStatusLabel: String?
    let isDirectMTLSReady: Bool
    var paletteOverride: UltronPalette? = nil

    @Environment(\.colorScheme) private var scheme

    init(
        liveTailnetStatusLabel: String = "私网直连",
        isTailnetOnline: Bool = true,
        transportMode: TransportRouteMode = .tailscale,
        directMTLSStatusLabel: String? = nil,
        isDirectMTLSReady: Bool = false,
        palette: UltronPalette? = nil
    ) {
        self.liveTailnetStatusLabel = liveTailnetStatusLabel
        self.isTailnetOnline = isTailnetOnline
        self.transportMode = transportMode
        self.directMTLSStatusLabel = directMTLSStatusLabel
        self.isDirectMTLSReady = isDirectMTLSReady
        self.paletteOverride = palette
    }

    private var palette: UltronPalette {
        paletteOverride ?? UltronPalette(scheme: scheme)
    }

    private var activeStatusReady: Bool {
        transportMode == .directMTLS ? isDirectMTLSReady : isTailnetOnline
    }

    private var activeStatusTitle: String {
        transportMode == .directMTLS ? "当前通道 · HTTPS + mTLS 极速直连" : "当前通道 · 内置 Tailscale 私网"
    }

    private var activeStatusDetail: String {
        if transportMode == .directMTLS {
            return directMTLSStatusLabel ?? "HTTPS + mTLS 双向证书直连"
        }
        return liveTailnetStatusLabel
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                // Active transport status pill card
                HStack(spacing: 12) {
                    SettingsMonoIcon("lock.shield", palette: palette)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(activeStatusTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ink)
                        HStack(spacing: 6) {
                            Circle()
                                .fill(activeStatusReady ? Color.jade : palette.tertiaryInk)
                                .frame(width: 6.5, height: 6.5)
                            Text(activeStatusDetail)
                                .font(.caption)
                                .foregroundStyle(palette.secondaryInk)
                        }
                    }
                    Spacer()
                }
                .padding(16)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.6)
                )

                // Mode 1: Embedded Tailscale + Tencent Relay
                VStack(alignment: .leading, spacing: 7) {
                    Text("模式一 · 内置 Tailscale 私网与腾讯中继")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        protectionRow(
                            icon: "network",
                            title: "沙盒内独立 Tailscale 节点",
                            detail: "Ultron 在应用沙盒内运行独立 Tailscale 节点，不接管系统 VPN，也不影响手机上其他应用的代理与路由。"
                        )
                        SettingsCardDivider(palette: palette, leadingInset: 52)
                        protectionRow(
                            icon: "arrow.triangle.branch",
                            title: "腾讯中继优先 · Oracle 备用",
                            detail: "优先通过腾讯日本私网中继建立低抖动通道；中继建连失败时自动回退至 Oracle 原私网节点。"
                        )
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                }

                // Mode 2: HTTPS + mTLS Mutual Certificate Direct
                VStack(alignment: .leading, spacing: 7) {
                    Text("模式二 · HTTPS + mTLS 双向证书直连")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        protectionRow(
                            icon: "key.horizontal",
                            title: "应用内客户端证书 · 零系统描述文件",
                            detail: "仅在 Ultron 应用内导入 .p12 / .pfx 客户端证书并写入设备数据保护钥匙串，无需在系统设置中安装描述文件或信任根证书。"
                        )
                        SettingsCardDivider(palette: palette, leadingInset: 52)
                        protectionRow(
                            icon: "bolt",
                            title: "原生 HTTP/2 与系统网络加速",
                            detail: "采用零磁盘缓存的临时会话直连反代端点，天然继承系统代理与网络加速；切至此模式时自动停用并跳过 Tailscale。"
                        )
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                }

                // Shared Fail-Closed Security Guarantees
                VStack(alignment: .leading, spacing: 7) {
                    Text("双通道共同安全底线")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        protectionRow(
                            icon: "checkmark.seal",
                            title: "TLS 1.3 端到端与证书校验",
                            detail: "两种模式均强制 TLS 1.3；支持服务端证书 SHA-256 指纹固定或系统受信任 CA 严格校验，并禁止一切 HTTP 重定向。"
                        )
                        SettingsCardDivider(palette: palette, leadingInset: 52)
                        protectionRow(
                            icon: "hand.raised",
                            title: "严格 Fail-Closed · 绝不静默降级裸公网",
                            detail: "证书缺失、校验不匹配或通道未就绪时立即中止连接，绝不跨模式静默回退，也绝不降级至裸公网；客户端本地不保存任何模型密钥。"
                        )
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 36)
            .frame(maxWidth: .infinity)
        }
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle("网络与私网保护")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func protectionRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsMonoIcon(icon, palette: palette)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

// MARK: - Sheet Corner Modifier & Offline Local Prototype Sandbox

private struct SettingsSheetCornerModifier: ViewModifier {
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

private struct LocalScratchpadView: View {
    @Binding var tasks: [Item]
    @Binding var notes: [Item]
    let palette: UltronPalette

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab = 0
    @State private var input = ""
    @State private var editing: Item?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("类型", selection: $tab) {
                    Text("今天").tag(0)
                    Text("记忆").tag(1)
                }
                .pickerStyle(.segmented)

                Text("离线本机临时演示数据仅保留在内存中，退出应用即清空，不会同步到 Hermes。")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryInk)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 8)

            List {
                let items = tab == 0 ? tasks : notes
                if items.isEmpty {
                    Text(tab == 0 ? "暂时没有临时待办。" : "暂时没有临时记忆。")
                        .font(.subheadline)
                        .foregroundStyle(palette.tertiaryInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                } else {
                    ForEach(items) { item in
                        HStack(spacing: 12) {
                            if tab == 0 {
                                Button {
                                    if let idx = tasks.firstIndex(where: { $0.id == item.id }) {
                                        UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
                                            tasks[idx].done.toggle()
                                        }
                                        Haptics.soft()
                                    }
                                } label: {
                                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(Color.jade)
                                        .contentTransition(.symbolEffect(.replace))
                                }
                                .buttonStyle(.plain)
                            }
                            Button { editing = item } label: {
                                HStack {
                                    Text(item.text)
                                        .strikethrough(item.done)
                                        .foregroundStyle(item.done ? palette.tertiaryInk : palette.ink)
                                    Spacer()
                                    Image(systemName: "pencil")
                                        .font(.footnote)
                                        .foregroundStyle(palette.tertiaryInk)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .listRowBackground(palette.surface)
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
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: tab
            )

            let canAdd = !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            HStack(spacing: 10) {
                TextField(tab == 0 ? "添加临时待办…" : "记一条临时偏好…", text: $input)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(palette.surface, in: Capsule())
                    .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.8))
                    .onSubmit(addItem)
                Button(action: addItem) {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 36, height: 36)
                        .background(
                            canAdd
                                ? palette.ink
                                : palette.tertiaryInk.opacity(0.35),
                            in: Circle()
                        )
                        .scaleEffect(canAdd ? 1.0 : 0.94)
                        .animation(
                            UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion),
                            value: canAdd
                        )
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .disabled(!canAdd)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle("离线本机临时演示")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(item: $editing) { item in
            Editor(item: item) { updated in
                if tab == 0 {
                    update(&tasks, updated)
                } else {
                    update(&notes, updated)
                }
            }
        }
    }

    private func addItem() {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            if tab == 0 { tasks.append(Item(text: trimmed)) }
            else { notes.append(Item(text: trimmed)) }
        }
        input = ""
        Haptics.soft()
    }

    private func update(_ list: inout [Item], _ value: Item) {
        guard let i = list.firstIndex(where: { $0.id == value.id }) else { return }
        if value.text.isEmpty { list.remove(at: i) } else { list[i] = value }
    }
}
