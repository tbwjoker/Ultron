import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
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

    private static var pushItems: [RootItem] {
        #if os(iOS)
        [.remotePush]
        #else
        []
        #endif
    }

    private enum RootItem: String, Hashable, CaseIterable {
        case accountAndNetwork
        case rules
        case communicationTone
        case capabilities
        case quietHours
        case remotePush
        case speakReplies
        case quickLaunch
        case appearance
        case haptics
        case linkMode
        case cloudSync
        case memory
        case shareLocation
        case snapshotCache
        case networkProtection
        case version

        var searchKeywords: [String] {
            switch self {
            case .accountAndNetwork:
                return ["账户", "连接", "直连", "https", "HTTPS", "mtls", "mTLS", "证书", "客户端证书", "p12", "pfx", "ultroncert", "base64", "Base64", "指纹", "sha256", "authentik", "Authentik", "登录", "端点", "代理", "诊断", "同步", "云端同步", "VPS", "vps", "备份", "Google Drive", "google drive", "USER.md", "account", "network", "transport", "tls", "sync", "backup"]
            case .rules:
                return ["规则", "rules", "边界", "约束", "示例", "任务", "个人助理", "同步", "VPS", "USER.md"]
            case .communicationTone:
                return ["沟通风格", "语气", "风格", "精炼", "温和", "陪伴", "回复语气", "tone", "style", "concise", "warm", "companion", "个人助理", "同步", "VPS"]
            case .capabilities:
                return ["端侧数据", "能力", "日历", "提醒", "任务", "待办", "健康", "通讯录", "生日", "通知", "语音", "capabilities"]
            case .quietHours:
                return ["安静时段", "作息", "就寝", "起床", "睡眠", "晚间", "提醒", "quiet", "sleep"]
            case .remotePush:
                return ["远程推送", "推送", "通知", "令牌", "token", "apns", "push"]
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
            case .cloudSync:
                return ["云端同步", "同步", "文档", "document", "VPS", "vps", "备份", "加密备份", "Google Drive", "google drive", "USER.md", "跨设备", "cloud", "sync", "backup", "隐私"]
            case .memory:
                return ["记忆", "时间线", "chronicle", "来源", "从对话生成记忆", "偏好", "账本", "memory", "同步", "云端同步", "VPS", "备份", "Google Drive", "USER.md", "跨设备", "隐私"]
            case .shareLocation:
                return ["共享位置", "位置", "城市", "大致区域", "精确位置", "时区", "location", "隐私"]
            case .snapshotCache:
                return ["本机秒开缓存", "缓存", "清空缓存", "秒开", "快照", "cache", "隐私"]
            case .networkProtection:
                return ["网络与连接安全", "网络", "连接安全", "连接", "直连", "https", "HTTPS", "mtls", "mTLS", "双向证书", "客户端证书", "tls", "证书", "指纹", "安全", "代理", "关于", "security"]
            case .version:
                return ["版本", "version", "关于", "build"]
            }
        }
    }

    let live: Bool
    let configured: Bool
    let authBusy: Bool
    let authStatus: String
    let deltas: Int?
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
    let diagnosticNote: String?
    let onTransportConfigChanged: (() -> Void)?
    let onProbeConnection: (() async throws -> Int)?
    @ObservedObject private var cloudSync: CloudSyncEngine
    private let hasCloudSync: Bool
    let onSyncNow: (() -> Void)?
    private let isPreviewIsolated: Bool

    private static let fallbackCloudSync = CloudSyncEngine(inMemory: true)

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
    @State private var lastLatencyMs: Int?
    @State private var probingConnection = false

    init(
        live: Bool,
        configured: Bool,
        authBusy: Bool,
        authStatus: String,
        deltas: Int?,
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
        diagnosticNote: String? = nil,
        onTransportConfigChanged: (() -> Void)? = nil,
        onProbeConnection: (() async throws -> Int)? = nil,
        initialLatencyMs: Int? = nil,
        previewMTLSConfiguration: MTLSConfiguration? = nil,
        previewMTLSIdentity: MTLSIdentitySummary? = nil,
        cloudSync: CloudSyncEngine? = nil,
        onSyncNow: (() -> Void)? = nil
    ) {
        self.live = live
        self.configured = configured
        self.authBusy = authBusy
        self.authStatus = authStatus
        self.deltas = deltas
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
        self.diagnosticNote = diagnosticNote
        self.onTransportConfigChanged = onTransportConfigChanged
        self.onProbeConnection = onProbeConnection
        self._cloudSync = ObservedObject(wrappedValue: cloudSync ?? Self.fallbackCloudSync)
        self.hasCloudSync = cloudSync != nil
        self.onSyncNow = onSyncNow

        #if DEBUG
        let previewIsolated = previewMTLSConfiguration != nil
            || previewMTLSIdentity != nil
            || initialDestination == .directMTLS
            || memoryStore.inMemory
            || lifeRhythm.inMemory
            || (cloudSync?.inMemory ?? false)
        #else
        let previewIsolated = false
        #endif
        self.isPreviewIsolated = previewIsolated

        let initialConfig: MTLSConfiguration
        let initialIdentity: MTLSIdentitySummary?
        #if DEBUG
        if previewIsolated {
            initialConfig = previewMTLSConfiguration ?? .default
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
        _lastLatencyMs = State(initialValue: initialLatencyMs)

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
        let ver = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "2.2.0"
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "20"
        return "\(ver) (\(build))"
    }

    private var isEndpointValid: Bool {
        MTLSConfigStore.normalizedEndpoint(mtlsConfig.endpoint) != nil
    }

    private var isPinValid: Bool {
        MTLSConfigStore.normalizedServerPin(mtlsConfig.serverCertSHA256Pin) != nil
    }

    private var isUsingClientCertificate: Bool {
        mtlsConfig.requireClientCertificate || mtlsIdentity != nil
    }

    private var isConnectionReady: Bool {
        isEndpointValid && isPinValid && (!mtlsConfig.requireClientCertificate || mtlsIdentity != nil)
    }

    private var connectionStatusLabel: String {
        if probingConnection {
            return isUsingClientCertificate ? "正在检测 HTTPS + mTLS…" : "正在检测 HTTPS 连接…"
        }
        if !isEndpointValid {
            return "待配置 HTTPS 端点"
        }
        if mtlsConfig.requireClientCertificate && mtlsIdentity == nil {
            return "待导入客户端证书"
        }
        if !isPinValid {
            return "服务端指纹格式有误"
        }
        let prefix = isUsingClientCertificate ? "HTTPS + mTLS 已就绪" : "HTTPS 已就绪"
        if let ms = lastLatencyMs {
            return "\(prefix) · \(ms) ms"
        }
        return prefix
    }

    private var accountTitle: String {
        live ? "已登录 Hermes" : "尚未登录"
    }

    private var accountAuthBadgeText: String? {
        live ? "Authentik" : "待登录"
    }

    private var accountStatusDotColor: Color {
        if live && isConnectionReady { return .jade }
        if live || isConnectionReady { return .amberWarm }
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

    private func isItemAvailable(_ item: RootItem) -> Bool {
        switch item {
        case .cloudSync:
            return hasCloudSync
        default:
            return true
        }
    }

    private func matches(_ item: RootItem) -> Bool {
        guard isItemAvailable(item) else { return false }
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

                        let assistantItems = visibleItems(in: [.rules, .communicationTone, .capabilities, .quietHours] + Self.pushItems)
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

                        let privacyItems = visibleItems(in: [.cloudSync, .memory, .shareLocation, .snapshotCache])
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
                value: connectionStatusLabel
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: mtlsConfig.requireClientCertificate
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: snapshotCache.isEnabled
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: memoryStore.defaultTone
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: cloudSync.status
            )
            .onAppear {
                if !isPreviewIsolated {
                    mtlsConfig = MTLSConfigStore.load()
                    mtlsIdentity = MTLSIdentityVault.summary()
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
                Text("仅移除此设备上的登录凭据、续聊指针与本机缓存，私网 VPS 上的历史对话与跨设备同步数据不会删除。")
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

            Text("试试搜索「云端同步」「规则」「沟通风格」「记忆」「HTTPS」或「安静时段」")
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

    // MARK: - Group 1: Account & Direct HTTPS + mTLS Top Card

    private var accountAndNetworkCard: some View {
        settingsGroup(title: "账户与连接") {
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
                            if probingConnection || authBusy {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Circle()
                                    .fill(accountStatusDotColor)
                                    .frame(width: 6.5, height: 6.5)
                            }
                            Text(connectionStatusLabel)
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

            if hasCloudSync {
                SettingsCardDivider(palette: palette, leadingInset: 52)
                SettingsCloudSyncRow(
                    cloudSync: cloudSync,
                    palette: palette,
                    hapticsEnabled: hapticsEnabled,
                    showDescription: false,
                    onSyncNow: onSyncNow
                )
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

        case .communicationTone:
            SettingsMenuRow(
                icon: "text.bubble",
                title: "沟通风格",
                subtitle: memoryStore.defaultTone.subtitle,
                selectedLabel: memoryStore.defaultTone.title,
                palette: palette
            ) {
                Picker(
                    "沟通风格",
                    selection: Binding(
                        get: { memoryStore.defaultTone },
                        set: { next in
                            guard next != memoryStore.defaultTone else { return }
                            fireSoftHaptic()
                            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                memoryStore.defaultTone = next
                            }
                        }
                    )
                ) {
                    Text("温和（默认）").tag(CommunicationTone.warm)
                    Text("精炼").tag(CommunicationTone.concise)
                    Text("陪伴").tag(CommunicationTone.companion)
                }
            }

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

        case .remotePush:
            #if os(iOS)
            RemotePushRow(palette: palette)
            #endif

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

        case .cloudSync:
            SettingsCloudSyncRow(
                cloudSync: cloudSync,
                palette: palette,
                hapticsEnabled: hapticsEnabled,
                showDescription: true,
                onSyncNow: onSyncNow
            )

        case .memory:
            let prefCount = memoryStore.enabledPreferenceEntries.count
            NavigationLink(value: Destination.memoryPrivacy) {
                SettingsNavRowContent(
                    icon: "square.and.pencil",
                    title: "记忆",
                    subtitle: "跨设备同步至私网 VPS · 写入 Hermes USER.md",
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
                    title: "网络与连接安全",
                    trailing: isUsingClientCertificate ? "HTTPS + mTLS" : "原生 HTTPS",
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
                Text("街道级地址与约 100 米坐标，仅随你生成或附带的内容发送。")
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
            AccountAndTransportSettingsView(
                live: live,
                configured: configured,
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
                lastLatencyMs: $lastLatencyMs,
                probingConnection: $probingConnection,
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
                onTransportConfigChanged: onTransportConfigChanged,
                onProbeConnection: onProbeConnection,
                cloudSync: cloudSync,
                hasCloudSync: hasCloudSync,
                onSyncNow: onSyncNow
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
                palette: palette,
                cloudSync: hasCloudSync ? cloudSync : nil,
                onSyncNow: onSyncNow
            ) {
                fireTapHaptic()
                navigationPath.append(.memoryLedger)
            }

        case .memoryLedger:
            PersonalMemoryView(memory: memoryStore)

        case .networkProtection:
            NetworkProtectionSettingsView(
                connectionStatusLabel: connectionStatusLabel,
                isConnectionReady: isConnectionReady,
                requireClientCertificate: mtlsConfig.requireClientCertificate,
                hasClientCertificate: mtlsIdentity != nil,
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
    var subtitle: String? = nil
    let selectedLabel: String
    let palette: UltronPalette
    @ViewBuilder let menuContent: () -> MenuContent

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            SettingsMonoIcon(icon, palette: palette)

            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(palette.ink)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
            }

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

private struct SettingsCloudSyncRow: View {
    @ObservedObject var cloudSync: CloudSyncEngine
    let palette: UltronPalette
    let hapticsEnabled: Bool
    var showDescription: Bool = false
    var onSyncNow: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let relativeSyncFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .full
        return formatter
    }()

    private var isSyncing: Bool {
        cloudSync.status == .syncing
    }

    private var statusIconName: String {
        switch cloudSync.status {
        case .idle:
            return cloudSync.hasPendingChanges ? "icloud.and.arrow.up" : "icloud"
        case .syncing:
            return "arrow.triangle.2.circlepath.icloud"
        case .synced:
            return cloudSync.hasPendingChanges ? "icloud.and.arrow.up" : "checkmark.icloud"
        case .offline:
            return "icloud.slash"
        }
    }

    private var statusTintColor: Color {
        switch cloudSync.status {
        case .synced:
            return cloudSync.hasPendingChanges ? Color.amberWarm : Color.jade
        case .offline:
            return Color.amberWarm
        case .idle:
            return cloudSync.hasPendingChanges ? Color.amberWarm : palette.ink.opacity(0.76)
        case .syncing:
            return palette.ink.opacity(0.76)
        }
    }

    private var statusDotColor: Color {
        switch cloudSync.status {
        case .synced:
            return cloudSync.hasPendingChanges ? Color.amberWarm : Color.jade
        case .offline:
            return Color.amberWarm
        case .idle:
            return cloudSync.hasPendingChanges ? Color.amberWarm : palette.tertiaryInk
        case .syncing:
            return palette.secondaryInk
        }
    }

    static func statusTitle(for cloudSync: CloudSyncEngine) -> String {
        if case .synced = cloudSync.status, cloudSync.hasPendingChanges {
            return "等待同步"
        }
        return cloudSync.statusSummary
    }

    private var statusTitle: String {
        Self.statusTitle(for: cloudSync)
    }

    private var statusSubtitle: String {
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

    static func lastSyncedText(for cloudSync: CloudSyncEngine, now: Date) -> String {
        let syncDate: Date?
        if case .synced(let date) = cloudSync.status {
            syncDate = date
        } else {
            syncDate = cloudSync.lastSyncedAt
        }
        guard let syncDate else { return "尚未同步" }
        let elapsed = now.timeIntervalSince(syncDate)
        if elapsed >= -5 && elapsed < 60 { return "刚刚" }
        return relativeSyncFormatter.localizedString(for: syncDate, relativeTo: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 12) {
                SettingsMonoIcon(statusIconName, palette: palette, tintOverride: statusTintColor)
                    .symbolEffect(.pulse, options: .repeating, isActive: isSyncing && !reduceMotion)
                    .contentTransition(.symbolEffect(.replace))

                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6.5, height: 6.5)

                    Text(statusTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }

                Spacer(minLength: 8)

                syncNowButton
            }

            VStack(alignment: .leading, spacing: 4.5) {
                Text(statusSubtitle)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)

                TimelineView(.periodic(from: .now, by: 60)) { context in
                    HStack(spacing: 6) {
                        Text("上次同步：\(Self.lastSyncedText(for: cloudSync, now: context.date))")
                        Text("·")
                        Text("修订号 #\(cloudSync.revision)")
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
                    .contentTransition(.opacity)
                }

                if showDescription {
                    Text("所有频道、文档、任务、记忆、规则与语气设置都会跨设备同步至私网 VPS、写入 Hermes USER.md，并由 VPS 每日加密备份至 Google Drive。")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            .padding(.leading, 36)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private var syncNowButton: some View {
        Button {
            guard !isSyncing else { return }
            if hapticsEnabled { Haptics.soft() }
            onSyncNow?()
        } label: {
            HStack(spacing: 5) {
                if isSyncing {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                Text(isSyncing ? "同步中" : "立即同步")
                    .font(.caption.weight(.medium))
            }
            .foregroundStyle(
                isSyncing
                    ? palette.tertiaryInk
                    : (onSyncNow == nil ? palette.secondaryInk : palette.ink.opacity(0.86))
            )
            .padding(.horizontal, 10.5)
            .padding(.vertical, 5.5)
            .background(palette.surfaceSoft, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(palette.hairline, lineWidth: 0.65)
            )
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .disabled(isSyncing || onSyncNow == nil)
        .accessibilityLabel(isSyncing ? "正在同步至 VPS" : "立即同步至 VPS")
    }
}

// MARK: - Subpage 1: Account & Direct HTTPS + mTLS Transport Settings

private struct PendingPKCS12Import: Identifiable {
    let id = UUID()
    let fileName: String
    let data: Data
}

private struct AccountAndTransportSettingsView: View {
    private enum MTLSField: Hashable {
        case endpoint
        case serverPin
        case certPassphrase
        case base64Text
        case base64Passphrase
    }

    private enum CertExpiryStatus {
        case valid
        case expiringSoon
        case expired
        case unknown
    }

    let live: Bool
    let configured: Bool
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
    @Binding var lastLatencyMs: Int?
    @Binding var probingConnection: Bool
    let onLogin: () -> Void
    let onRequestForget: () -> Void
    let onOpenScratchpad: () -> Void
    let onTransportConfigChanged: (() -> Void)?
    let onProbeConnection: (() async throws -> Int)?
    @ObservedObject var cloudSync: CloudSyncEngine
    let hasCloudSync: Bool
    let onSyncNow: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedField: MTLSField?

    @State private var showDiagnostics = false
    @State private var endpointDraft: String
    @State private var pinDraft: String
    @State private var showServerPinSection: Bool
    @State private var endpointSavedFeedback = false
    @State private var pinSavedFeedback = false
    @State private var showCertImporter = false
    @State private var pendingImport: PendingPKCS12Import?
    @State private var certPassphrase = ""
    @State private var importingCert = false
    @State private var certImportError: String?
    @State private var showBase64Importer = false
    @State private var base64Draft = ""
    @State private var base64Passphrase = ""
    @State private var importingBase64 = false
    @State private var base64ImportError: String?
    @State private var confirmRemoveIdentity = false
    @State private var certStatusMessage: String?
    @State private var certStatusIsSuccess = false
    @State private var probeError: String?

    init(
        live: Bool,
        configured: Bool,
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
        lastLatencyMs: Binding<Int?>,
        probingConnection: Binding<Bool>,
        onLogin: @escaping () -> Void,
        onRequestForget: @escaping () -> Void,
        onOpenScratchpad: @escaping () -> Void,
        onTransportConfigChanged: (() -> Void)?,
        onProbeConnection: (() async throws -> Int)?,
        cloudSync: CloudSyncEngine,
        hasCloudSync: Bool,
        onSyncNow: (() -> Void)?
    ) {
        self.live = live
        self.configured = configured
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
        self._lastLatencyMs = lastLatencyMs
        self._probingConnection = probingConnection
        self.onLogin = onLogin
        self.onRequestForget = onRequestForget
        self.onOpenScratchpad = onOpenScratchpad
        self.onTransportConfigChanged = onTransportConfigChanged
        self.onProbeConnection = onProbeConnection
        self.cloudSync = cloudSync
        self.hasCloudSync = hasCloudSync
        self.onSyncNow = onSyncNow
        _endpointDraft = State(initialValue: mtlsConfig.wrappedValue.endpoint)
        _pinDraft = State(initialValue: mtlsConfig.wrappedValue.serverCertSHA256Pin)
        _showServerPinSection = State(initialValue: !mtlsConfig.wrappedValue.serverCertSHA256Pin.isEmpty)
    }

    private static let pkcs12ContentTypes: [UTType] = [.pkcs12, .data, .item]
    private static let maxCertificateByteCount = 2 * 1024 * 1024

    private var trimmedBase64Draft: String {
        base64Draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var decodedBase64PreviewData: Data? {
        Self.decodeBase64PKCS12(from: base64Draft)
    }

    private var isBusyWithCertificateImport: Bool {
        importingCert || importingBase64
    }

    private static let certDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年MM月dd日"
        return formatter
    }()

    private var toggleTint: Color {
        SettingsChrome.toggleTint(for: palette)
    }

    private var defaultEndpointHint: String? {
        isPreviewIsolated ? nil : MTLSConfigStore.defaultEndpointHint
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

    private var isSavedEndpointValid: Bool {
        MTLSConfigStore.normalizedEndpoint(mtlsConfig.endpoint) != nil
    }

    private var isSavedPinValid: Bool {
        MTLSConfigStore.normalizedServerPin(mtlsConfig.serverCertSHA256Pin) != nil
    }

    private var isUsingClientCertificate: Bool {
        mtlsConfig.requireClientCertificate || mtlsIdentity != nil
    }

    private var isSavedConnectionReady: Bool {
        isSavedEndpointValid
            && isSavedPinValid
            && (!mtlsConfig.requireClientCertificate || mtlsIdentity != nil)
    }

    private var effectiveConfigured: Bool {
        configured || isSavedEndpointValid || isEndpointDraftValid || Site.current.isConfigured
    }

    private var connectionStatusLine: String {
        if probingConnection {
            return isUsingClientCertificate ? "正在检测 HTTPS + mTLS…" : "正在检测 HTTPS 连接…"
        }
        if !isSavedEndpointValid {
            return "待配置 HTTPS 端点"
        }
        if mtlsConfig.requireClientCertificate && mtlsIdentity == nil {
            return "待导入客户端证书"
        }
        if !isSavedPinValid {
            return "服务端指纹格式有误"
        }
        let prefix = isUsingClientCertificate ? "HTTPS + mTLS 已就绪" : "HTTPS 已就绪"
        if let ms = lastLatencyMs {
            return "\(prefix) · \(ms) ms"
        }
        return prefix
    }

    private var summaryDotColor: Color {
        if live && isSavedConnectionReady { return .jade }
        if live || isSavedConnectionReady { return .amberWarm }
        return palette.tertiaryInk
    }

    private var summarySubtitle: String {
        #if os(iOS)
        "经由 iOS 原生 HTTPS (TLS 1.3) 与系统代理直连你的私有 Hermes 服务。"
        #else
        "经由原生 HTTPS (TLS 1.3) 与系统代理直连你的私有 Hermes 服务。"
        #endif
    }

    private var diagnosticNormalizedEndpoint: String {
        if let url = MTLSConfigStore.normalizedEndpoint(mtlsConfig.endpoint) {
            return url.absoluteString
        }
        return "未配置"
    }

    private var requireClientCertificateBinding: Binding<Bool> {
        Binding(
            get: { mtlsConfig.requireClientCertificate },
            set: { enabled in
                guard enabled != mtlsConfig.requireClientCertificate else { return }
                focusedField = nil
                if hapticsEnabled { Haptics.soft() }
                var updated = mtlsConfig
                updated.requireClientCertificate = enabled
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    mtlsConfig = updated
                    lastLatencyMs = nil
                    probeError = nil
                }
                if !isPreviewIsolated {
                    MTLSConfigStore.save(updated)
                }
                onTransportConfigChanged?()
            }
        )
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                // Overview status card
                HStack(alignment: .top, spacing: 14) {
                    AssistantMark(breathing: probingConnection || authBusy)
                        .frame(width: 40, height: 40)
                        .padding(.top, 2)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(summaryDotColor)
                                .frame(width: 7, height: 7)
                            Text(connectionStatusLine)
                                .font(.headline.monospacedDigit())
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

                // 1. HTTPS Endpoint Input
                mtlsEndpointSection

                // 2. Mandatory Client Certificate (mTLS) Toggle
                mtlsRequirementSection

                // 3. Client Certificate (.p12 / .pfx)
                mtlsCertificateSection

                // 4. Optional Server Certificate SHA-256 Pin
                mtlsServerPinSection

                // 5. One-tap Connection Probe
                connectionProbeSection

                // 6. Authentik Account
                authentikSection

                // 7. Cross-Device VPS Cloud Sync & Google Drive Backup
                if hasCloudSync {
                    cloudSyncSection
                }

                // 8. Collapsible Sanitized Technical Diagnostics
                diagnosticsSection

                if !effectiveConfigured && !live {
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
            clearPendingFileImportState()
            clearBase64ImportState()
        }
        #if os(iOS)
        .sheet(isPresented: $showCertImporter, onDismiss: {
            if pendingImport != nil {
                Task { @MainActor in
                    focusedField = .certPassphrase
                }
            }
        }) {
            PKCS12DocumentPicker(contentTypes: Self.pkcs12ContentTypes) { copiedURL in
                showCertImporter = false
                handlePickedPKCS12URL(copiedURL, deleteTemporaryCopy: true)
            } onCancel: {
                showCertImporter = false
            }
            .ignoresSafeArea()
        }
        #else
        .fileImporter(
            isPresented: $showCertImporter,
            allowedContentTypes: Self.pkcs12ContentTypes
        ) { result in
            handlePKCS12FileSelection(result)
        }
        #endif
        .alert("移除客户端证书？", isPresented: $confirmRemoveIdentity) {
            Button("取消", role: .cancel) {}
            Button("移除证书", role: .destructive) {
                removeClientIdentity()
            }
        } message: {
            Text("将从此设备的数据保护钥匙串中删除 mTLS 客户端私钥与证书。移除后可随时重新导入 .p12 / .pfx / .ultroncert 或粘贴 Base64。")
        }
    }

    // MARK: - Direct HTTPS + mTLS Sections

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
                            probeError = nil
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

                if trimmedEndpointDraft.isEmpty, let hint = defaultEndpointHint {
                    SettingsCardDivider(palette: palette, leadingInset: 52)
                    HStack(spacing: 10) {
                        Text("检测到本机默认服务地址")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                            .lineLimit(1)

                        Spacer(minLength: 6)

                        Button {
                            focusedField = nil
                            endpointDraft = hint
                            commitEndpoint(showFeedback: true)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.down.doc")
                                    .font(.system(size: 10.5, weight: .medium))
                                Text("填入本机默认端点")
                                    .font(.caption.weight(.medium))
                            }
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 10.5)
                            .padding(.vertical, 5)
                            .background(palette.surfaceSoft, in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(palette.hairline, lineWidth: 0.65)
                            )
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10.5)
                }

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

    private var mtlsRequirementSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("双向证书策略")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                SettingsToggleRow(
                    icon: "key.horizontal",
                    title: "强制客户端证书 (mTLS)",
                    subtitle: nil,
                    isOn: requireClientCertificateBinding,
                    tint: toggleTint,
                    palette: palette
                )
                .disabled(probingConnection || authBusy)

                SettingsCardDivider(palette: palette, leadingInset: 52)

                Group {
                    if mtlsConfig.requireClientCertificate {
                        Text("像 SSH 密钥一样仅在 Ultron 应用内导入 .p12 / .pfx / .ultroncert 客户端证书，\(Text("无需在 iPhone 系统设置里安装描述文件或信任证书").fontWeight(.medium).foregroundStyle(palette.ink))；未导入前严格拒绝发包。")
                    } else {
                        Text("仅通过标准 HTTPS (TLS 1.3) + 系统代理 / 系统 VPN 与 Authentik 身份认证直连；若已导入客户端证书仍会自动提交。")
                    }
                }
                .font(.caption)
                .foregroundStyle(palette.secondaryInk)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )
        }
    }

    private var mtlsCertificateSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(
                mtlsConfig.requireClientCertificate
                    ? "客户端证书 (.p12 / .pfx / .ultroncert)"
                    : "客户端证书 (.p12 / .pfx / .ultroncert · 可选)"
            )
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
                        focusedField = nil
                        certStatusMessage = nil
                        certStatusIsSuccess = false
                        showCertImporter = true
                    } label: {
                        HStack(spacing: 12) {
                            SettingsMonoIcon("arrow.triangle.2.circlepath", palette: palette)
                            Text("更换证书")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.ink)
                            Spacer()
                            Text(".p12 / .pfx / .ultroncert")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowButtonStyle(palette: palette))
                    .disabled(probingConnection || authBusy || isBusyWithCertificateImport)

                    if let pending = pendingImport {
                        SettingsCardDivider(palette: palette, leadingInset: 16)
                        inlineFileUnlockPanel(for: pending)
                    }

                    SettingsCardDivider(palette: palette, leadingInset: 52)

                    base64ImportToggleRow(hasExistingIdentity: true)

                    if showBase64Importer {
                        SettingsCardDivider(palette: palette, leadingInset: 16)
                        inlineBase64ImportPanel
                    }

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
                    .disabled(probingConnection || authBusy || isBusyWithCertificateImport)
                } else {
                    Button {
                        if hapticsEnabled { Haptics.tap() }
                        focusedField = nil
                        certStatusMessage = nil
                        certStatusIsSuccess = false
                        showCertImporter = true
                    } label: {
                        HStack(spacing: 12) {
                            SettingsMonoIcon("doc.badge.plus", palette: palette)
                            VStack(alignment: .leading, spacing: 2.5) {
                                Text("从“文件”导入客户端证书")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.ink)
                                Text("支持 .p12 / .pfx / .ultroncert，私钥直存设备钥匙串")
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryInk)
                            }
                            Spacer(minLength: 8)
                            if !mtlsConfig.requireClientCertificate {
                                Text("可选")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(palette.secondaryInk)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(palette.surfaceSoft, in: Capsule())
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.tertiaryInk)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SettingsRowButtonStyle(palette: palette))
                    .disabled(probingConnection || authBusy || isBusyWithCertificateImport)

                    if let pending = pendingImport {
                        SettingsCardDivider(palette: palette, leadingInset: 16)
                        inlineFileUnlockPanel(for: pending)
                    }

                    SettingsCardDivider(palette: palette, leadingInset: 52)

                    base64ImportToggleRow(hasExistingIdentity: false)

                    if showBase64Importer {
                        SettingsCardDivider(palette: palette, leadingInset: 16)
                        inlineBase64ImportPanel
                    }
                }

                if let certStatusMessage, !certStatusMessage.isEmpty {
                    SettingsCardDivider(palette: palette, leadingInset: 52)
                    Text(certStatusMessage)
                        .font(.caption)
                        .foregroundStyle(certStatusIsSuccess ? Color.jade : Color.amberWarm)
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
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: pendingImport?.id
            )
            .animation(
                UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion),
                value: showBase64Importer
            )
        }
    }

    private func base64ImportToggleRow(hasExistingIdentity: Bool) -> some View {
        Button {
            if hapticsEnabled { Haptics.soft() }
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                if showBase64Importer {
                    clearBase64ImportState()
                    focusedField = nil
                } else {
                    clearPendingFileImportState()
                    certStatusMessage = nil
                    certStatusIsSuccess = false
                    base64ImportError = nil
                    showBase64Importer = true
                }
            }
        } label: {
            HStack(spacing: 12) {
                SettingsMonoIcon("doc.on.clipboard", palette: palette)
                VStack(alignment: .leading, spacing: 2) {
                    Text("粘贴证书文本 (Base64)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.ink)
                    if !hasExistingIdentity {
                        Text("适合 Mac → iPhone 通用剪贴板 3 秒导入")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.tertiaryInk)
                    .rotationEffect(.degrees(showBase64Importer ? 180 : 0))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsRowButtonStyle(palette: palette))
        .disabled(probingConnection || authBusy || isBusyWithCertificateImport)
    }

    private func inlineFileUnlockPanel(for pending: PendingPKCS12Import) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(palette.ink.opacity(0.82))

                Text("已选中 \(pending.fileName)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                Text(Self.formattedByteCount(pending.data.count))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
            }

            SecureField("输入导出密码", text: $certPassphrase)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                #endif
                .submitLabel(.done)
                .focused($focusedField, equals: .certPassphrase)
                .disabled(importingCert)
                .onChange(of: certPassphrase) { _, _ in
                    if certImportError != nil {
                        certImportError = nil
                    }
                }
                .onSubmit {
                    submitPendingFileImport()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.65)
                )

            if let certImportError, !certImportError.isEmpty {
                Text(certImportError)
                    .font(.caption)
                    .foregroundStyle(Color.amberWarm)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button {
                    submitPendingFileImport()
                } label: {
                    HStack(spacing: 6) {
                        if importingCert {
                            ProgressView()
                                .controlSize(.small)
                                .tint(palette.isDark ? palette.paper : Color.white)
                            Text("正在导入…")
                        } else {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("导入并写入钥匙串")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.isDark ? palette.paper : Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10.5)
                    .background(palette.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .disabled(importingCert)

                Button {
                    if hapticsEnabled { Haptics.soft() }
                    focusedField = nil
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        clearPendingFileImportState()
                    }
                } label: {
                    Text("取消")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10.5)
                        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.65)
                        )
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .disabled(importingCert)
            }

            Text("支持 .p12 / .pfx / .ultroncert（无导出密码可直接留空提交）。导入完成后立即清除口令与临时副本，仅将私钥锁入本机钥匙串。")
                .font(.caption2)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var inlineBase64ImportPanel: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("Base64 证书文本")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)

                Spacer(minLength: 6)

                if !trimmedBase64Draft.isEmpty {
                    Button("清空") {
                        if hapticsEnabled { Haptics.soft() }
                        base64Draft = ""
                        base64ImportError = nil
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .buttonStyle(.plain)
                    .disabled(importingBase64)
                }

                Button {
                    pasteBase64FromClipboard()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 10.5, weight: .medium))
                        Text("从剪贴板粘贴")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.surfaceSoft, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .disabled(importingBase64)
            }

            TextField("粘贴 Base64 编码的 .p12 内容（自动忽略空白与换行）", text: $base64Draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.caption.monospaced())
                .foregroundStyle(palette.ink)
                .lineLimit(3...5)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                #endif
                .focused($focusedField, equals: .base64Text)
                .disabled(importingBase64)
                .onChange(of: base64Draft) { _, _ in
                    if base64ImportError != nil {
                        base64ImportError = nil
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.65)
                )

            if !trimmedBase64Draft.isEmpty {
                if let decoded = decodedBase64PreviewData {
                    if decoded.count <= Self.maxCertificateByteCount {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.jade)
                            Text("已识别 Base64 证书数据 · \(Self.formattedByteCount(decoded.count))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Color.jade)
                        }
                    } else {
                        Text("证书数据超过 2 MB 上限，请确认仅粘贴了客户端证书内容。")
                            .font(.caption2)
                            .foregroundStyle(Color.amberWarm)
                    }
                } else {
                    Text("Base64 格式无效，请确认已完整复制（支持自动忽略空格与换行）。")
                        .font(.caption2)
                        .foregroundStyle(Color.amberWarm)
                }
            }

            SecureField("输入导出密码（无密码可留空）", text: $base64Passphrase)
                .textFieldStyle(.plain)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                #endif
                .submitLabel(.done)
                .focused($focusedField, equals: .base64Passphrase)
                .disabled(importingBase64)
                .onChange(of: base64Passphrase) { _, _ in
                    if base64ImportError != nil {
                        base64ImportError = nil
                    }
                }
                .onSubmit {
                    submitBase64Import()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.65)
                )

            if let base64ImportError, !base64ImportError.isEmpty {
                Text(base64ImportError)
                    .font(.caption)
                    .foregroundStyle(Color.amberWarm)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button {
                    submitBase64Import()
                } label: {
                    HStack(spacing: 6) {
                        if importingBase64 {
                            ProgressView()
                                .controlSize(.small)
                                .tint(palette.isDark ? palette.paper : Color.white)
                            Text("正在导入…")
                        } else {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("导入并写入钥匙串")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.isDark ? palette.paper : Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10.5)
                    .background(palette.ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .disabled(importingBase64 || trimmedBase64Draft.isEmpty)
                .opacity((importingBase64 || trimmedBase64Draft.isEmpty) ? 0.5 : 1)

                Button {
                    if hapticsEnabled { Haptics.soft() }
                    focusedField = nil
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        clearBase64ImportState()
                    }
                } label: {
                    Text("取消")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10.5)
                        .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.65)
                        )
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .disabled(importingBase64)
            }

            Text("在 Mac 终端运行 base64 -i client.p12 | pbcopy 即可通过通用剪贴板一键粘贴；导入成功或取消后自动清空。")
                .font(.caption2)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .transition(.opacity.combined(with: .move(edge: .top)))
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
                            probeError = nil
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

    private var connectionProbeSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("连接检测")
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
                    if probingConnection {
                        ProgressView()
                            .controlSize(.small)
                    } else if probeError != nil {
                        Text("未通过")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.amberWarm)
                    } else {
                        Text(connectionStatusLine)
                            .font(.subheadline.weight(.medium).monospacedDigit())
                            .foregroundStyle(
                                (lastLatencyMs != nil && isSavedConnectionReady)
                                    ? Color.jade
                                    : palette.secondaryInk
                            )
                            .multilineTextAlignment(.trailing)
                            .contentTransition(.opacity)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13.5)

                if let probeError, !probeError.isEmpty {
                    SettingsCardDivider(palette: palette, leadingInset: 52)
                    Text(probeError)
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
                    runConnectionProbe()
                } label: {
                    HStack(spacing: 12) {
                        SettingsMonoIcon("bolt.horizontal.circle", palette: palette)
                        Text("检测连接")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.ink)
                        Spacer()
                        if probingConnection {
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
                .disabled(probingConnection || authBusy)
                .opacity((probingConnection || authBusy) ? 0.5 : 1)
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )
        }
    }

    // MARK: - Authentik Account Section

    private var authentikSection: some View {
        let loginDisabled = authBusy || probingConnection || !effectiveConfigured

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
                    : (isUsingClientCertificate
                        ? "浏览器完成 Authentik 认证后，令牌兑换与后续全部消息将经原生 HTTPS + mTLS 双向证书直连你的私有服务。"
                        : "浏览器完成 Authentik 认证后，令牌兑换与后续全部消息将经原生 HTTPS (TLS 1.3) 与系统代理直连你的私有服务。")
            )
            .font(.caption)
            .foregroundStyle(palette.tertiaryInk)
            .padding(.horizontal, 8)
        }
    }

    // MARK: - Cloud Sync & Encrypted Backup Section

    private var cloudSyncSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("云端同步与备份")
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                SettingsCloudSyncRow(
                    cloudSync: cloudSync,
                    palette: palette,
                    hapticsEnabled: hapticsEnabled,
                    showDescription: false,
                    onSyncNow: onSyncNow
                )
            }
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )

            Text("所有频道、文档、任务、记忆、规则与语气设置都会跨设备同步至私网 VPS、写入 Hermes USER.md，并由 VPS 每日加密备份至 Google Drive。")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)
                .lineSpacing(2.5)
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
                    diagnosticRow(
                        label: "连接方式",
                        value: isUsingClientCertificate ? "原生 HTTPS (TLS 1.3) + mTLS" : "原生 HTTPS (TLS 1.3)"
                    )
                    diagnosticRow(label: "直连端点", value: diagnosticNormalizedEndpoint, monospaced: true)
                    diagnosticRow(
                        label: "客户端证书",
                        value: mtlsIdentity.map { "已导入 · \($0.sha256Prefix)" }
                            ?? (mtlsConfig.requireClientCertificate ? "未导入（强制）" : "未导入（可选）"),
                        monospaced: mtlsIdentity != nil
                    )
                    diagnosticRow(
                        label: "服务端校验",
                        value: mtlsConfig.serverCertSHA256Pin.isEmpty ? "系统受信任 CA" : "SHA-256 指纹固定"
                    )
                    if let ms = lastLatencyMs {
                        diagnosticRow(label: "最近实测延迟", value: "\(ms) ms", monospaced: true)
                    }
                    if let deltas {
                        diagnosticRow(label: "上次回复增量帧", value: "\(deltas)", monospaced: true)
                    }
                    if let diagnosticNote, !diagnosticNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        diagnosticRow(label: "状态摘要", value: diagnosticNote)
                    }
                    if hasCloudSync {
                        diagnosticRow(
                            label: "云端同步",
                            value: "\(SettingsCloudSyncRow.statusTitle(for: cloudSync)) · 修订号 #\(cloudSync.revision)",
                            monospaced: true
                        )
                        diagnosticRow(
                            label: "上次同步",
                            value: SettingsCloudSyncRow.lastSyncedText(for: cloudSync, now: Date()),
                            monospaced: true
                        )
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
            lastLatencyMs = nil
            probeError = nil
            if !isPreviewIsolated {
                MTLSConfigStore.save(updated)
            }
            onTransportConfigChanged?()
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
            lastLatencyMs = nil
            probeError = nil
            if !isPreviewIsolated {
                MTLSConfigStore.save(updated)
            }
            onTransportConfigChanged?()
        }
        if showFeedback {
            if hapticsEnabled { Haptics.soft() }
            pinSavedFeedback = true
        }
    }

    #if !os(iOS)
    private func handlePKCS12FileSelection(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            handlePickedPKCS12URL(url, deleteTemporaryCopy: false)
        case .failure(let error):
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSUserCancelledError {
                return
            }
            certStatusIsSuccess = false
            certStatusMessage = "未完成文件选取，请重试。"
        }
    }
    #endif

    private func handlePickedPKCS12URL(_ url: URL, deleteTemporaryCopy: Bool) {
        defer {
            if deleteTemporaryCopy {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               size > Self.maxCertificateByteCount {
                certStatusIsSuccess = false
                certStatusMessage = "所选文件过大，请确认选择的是有效的 .p12 / .pfx / .ultroncert 客户端证书。"
                if hapticsEnabled { Haptics.warning() }
                return
            }
            let data = try Data(contentsOf: url)
            guard !data.isEmpty, data.count <= Self.maxCertificateByteCount else {
                certStatusIsSuccess = false
                certStatusMessage = "证书文件为空或格式异常，请重新选择有效的 .p12 / .pfx / .ultroncert 文件。"
                if hapticsEnabled { Haptics.warning() }
                return
            }
            let fileName = url.lastPathComponent.isEmpty ? "client.p12" : url.lastPathComponent
            let picked = PendingPKCS12Import(fileName: fileName, data: data)
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                clearBase64ImportState()
                certStatusMessage = nil
                certStatusIsSuccess = false
                certPassphrase = ""
                certImportError = nil
                pendingImport = picked
            }
            if hapticsEnabled { Haptics.soft() }
            #if os(iOS)
            let pickedID = picked.id
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(280))
                if !showCertImporter, pendingImport?.id == pickedID, focusedField != .certPassphrase {
                    focusedField = .certPassphrase
                }
            }
            #else
            Task { @MainActor in
                focusedField = .certPassphrase
            }
            #endif
        } catch {
            certStatusIsSuccess = false
            certStatusMessage = "无法读取所选文件，请确认文件已下载至本机后重试。"
            if hapticsEnabled { Haptics.warning() }
        }
    }

    private func submitPendingFileImport() {
        guard !importingCert, let pending = pendingImport else { return }
        let secret = certPassphrase
        let payload = pending.data
        let fileName = pending.fileName
        certPassphrase = ""
        certImportError = nil
        certStatusMessage = nil
        certStatusIsSuccess = false
        importingCert = true

        if isPreviewIsolated {
            importingCert = false
            let name = fileName
                .replacingOccurrences(of: ".ultroncert", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: ".p12", with: "", options: .caseInsensitive)
                .replacingOccurrences(of: ".pfx", with: "", options: .caseInsensitive)
            let summary = MTLSIdentitySummary(
                commonName: name.isEmpty ? "ultron-client" : name,
                sha256Prefix: "7C9E:4A21:F308:B15D",
                expiresAt: Calendar.current.date(byAdding: .year, value: 1, to: Date()),
                installedAt: Date()
            )
            completeCertificateImport(summary: summary, statusNotice: "已导入 \(fileName) 并写入钥匙串。")
            return
        }

        Task { @MainActor in
            do {
                let summary = try await Task.detached(priority: .userInitiated) {
                    try MTLSIdentityVault.importPKCS12(payload, passphrase: secret)
                }.value
                importingCert = false
                completeCertificateImport(summary: summary, statusNotice: "已导入 \(fileName) 并写入钥匙串。")
            } catch GateError.invalid {
                importingCert = false
                if hapticsEnabled { Haptics.warning() }
                certImportError = "证书解析失败，请确认导出密码是否正确或文件是否为有效的 .p12 / .pfx / .ultroncert。"
                focusedField = .certPassphrase
            } catch GateError.unavailable {
                importingCert = false
                if hapticsEnabled { Haptics.warning() }
                certImportError = "无法写入设备钥匙串，请解锁设备后重试。"
            } catch {
                importingCert = false
                if hapticsEnabled { Haptics.warning() }
                certImportError = "证书导入失败，请核对文件与导出密码后重试。"
                focusedField = .certPassphrase
            }
        }
    }

    private func pasteBase64FromClipboard() {
        let clipboardText: String?
        #if os(iOS)
        clipboardText = UIPasteboard.general.string
        #else
        clipboardText = NSPasteboard.general.string(forType: .string)
        #endif

        guard let text = clipboardText,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            base64ImportError = "剪贴板中没有可用的证书文本。"
            if hapticsEnabled { Haptics.warning() }
            return
        }

        base64Draft = text
        base64ImportError = nil
        if hapticsEnabled { Haptics.soft() }
        if Self.decodeBase64PKCS12(from: text) != nil {
            focusedField = .base64Passphrase
        }
    }

    private func submitBase64Import() {
        guard !importingBase64 else { return }
        guard let payload = Self.decodeBase64PKCS12(from: base64Draft), !payload.isEmpty else {
            base64ImportError = "Base64 文本格式无效，请确认已完整复制证书文本（支持自动忽略空格与换行）。"
            if hapticsEnabled { Haptics.warning() }
            return
        }
        guard payload.count <= Self.maxCertificateByteCount else {
            base64ImportError = "证书数据超过 2 MB 上限，请确认仅复制了有效的客户端证书 Base64。"
            if hapticsEnabled { Haptics.warning() }
            return
        }

        let secret = base64Passphrase
        base64Passphrase = ""
        base64ImportError = nil
        certStatusMessage = nil
        certStatusIsSuccess = false
        importingBase64 = true

        if isPreviewIsolated {
            importingBase64 = false
            let summary = MTLSIdentitySummary(
                commonName: "ultron-clipboard",
                sha256Prefix: "7C9E:4A21:F308:B15D",
                expiresAt: Calendar.current.date(byAdding: .year, value: 1, to: Date()),
                installedAt: Date()
            )
            completeCertificateImport(summary: summary, statusNotice: "已从 Base64 文本导入证书并写入钥匙串。")
            return
        }

        Task { @MainActor in
            do {
                let summary = try await Task.detached(priority: .userInitiated) {
                    try MTLSIdentityVault.importPKCS12(payload, passphrase: secret)
                }.value
                importingBase64 = false
                completeCertificateImport(summary: summary, statusNotice: "已从 Base64 文本导入证书并写入钥匙串。")
            } catch GateError.invalid {
                importingBase64 = false
                if hapticsEnabled { Haptics.warning() }
                base64ImportError = "证书解析失败，请确认导出密码是否正确或 Base64 内容是否为有效的 .p12 / .pfx。"
                focusedField = .base64Passphrase
            } catch GateError.unavailable {
                importingBase64 = false
                if hapticsEnabled { Haptics.warning() }
                base64ImportError = "无法写入设备钥匙串，请解锁设备后重试。"
            } catch {
                importingBase64 = false
                if hapticsEnabled { Haptics.warning() }
                base64ImportError = "证书导入失败，请核对 Base64 文本与导出密码后重试。"
                focusedField = .base64Passphrase
            }
        }
    }

    private func completeCertificateImport(summary: MTLSIdentitySummary, statusNotice: String) {
        focusedField = nil
        if hapticsEnabled { Haptics.success() }
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            clearPendingFileImportState()
            clearBase64ImportState()
            mtlsIdentity = summary
            lastLatencyMs = nil
            probeError = nil
            certStatusIsSuccess = true
            certStatusMessage = statusNotice
        }
        onTransportConfigChanged?()
    }

    private func clearPendingFileImportState() {
        certPassphrase = ""
        certImportError = nil
        pendingImport = nil
    }

    private func clearBase64ImportState() {
        base64Draft = ""
        base64Passphrase = ""
        base64ImportError = nil
        showBase64Importer = false
    }

    private static func decodeBase64PKCS12(from text: String) -> Data? {
        let cleaned = text.filter { !$0.isWhitespace }
        guard !cleaned.isEmpty else { return nil }
        let remainder = cleaned.count % 4
        if remainder == 1 {
            return nil
        }
        let padded: String
        if remainder == 2 {
            padded = cleaned + "=="
        } else if remainder == 3 {
            padded = cleaned + "="
        } else {
            padded = cleaned
        }
        return Data(base64Encoded: padded)
    }

    private static func formattedByteCount(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }

    private func removeClientIdentity() {
        if !isPreviewIsolated {
            _ = MTLSIdentityVault.remove()
        }
        if hapticsEnabled { Haptics.warning() }
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            clearPendingFileImportState()
            clearBase64ImportState()
            mtlsIdentity = nil
            lastLatencyMs = nil
            probeError = nil
            certStatusMessage = nil
            certStatusIsSuccess = false
        }
        onTransportConfigChanged?()
    }

    private func runConnectionProbe() {
        guard !probingConnection else { return }
        focusedField = nil
        if hapticsEnabled { Haptics.tap() }

        let endpointOK = MTLSConfigStore.normalizedEndpoint(endpointDraft) != nil
        let pinOK = MTLSConfigStore.normalizedServerPin(pinDraft) != nil
        let activeIdentity = isPreviewIsolated ? mtlsIdentity : MTLSIdentityVault.summary()
        mtlsIdentity = activeIdentity

        guard endpointOK else {
            lastLatencyMs = nil
            probeError = "配置未完成：请先填写合法的 https:// 端点"
            if hapticsEnabled { Haptics.warning() }
            return
        }
        if mtlsConfig.requireClientCertificate && activeIdentity == nil {
            lastLatencyMs = nil
            probeError = "配置未完成：已开启强制 mTLS，请先导入 .p12 / .pfx / .ultroncert 客户端证书"
            if hapticsEnabled { Haptics.warning() }
            return
        }
        guard pinOK else {
            lastLatencyMs = nil
            probeError = "配置未完成：服务端 SHA-256 指纹需为 64 位十六进制或留空"
            if hapticsEnabled { Haptics.warning() }
            return
        }

        commitEndpoint(showFeedback: false)
        commitPin(showFeedback: false)

        let probeConfig = mtlsConfig
        let probeHandler = onProbeConnection
        let previewIsolated = isPreviewIsolated
        let fallbackPreviewMs = lastLatencyMs ?? 64

        probingConnection = true
        probeError = nil

        Task { @MainActor in
            defer { probingConnection = false }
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
                lastLatencyMs = max(1, latencyMs)
                probeError = nil
                if hapticsEnabled { Haptics.success() }
            } catch GateError.mtlsNotConfigured {
                lastLatencyMs = nil
                probeError = probeConfig.requireClientCertificate
                    ? "配置未完成：请填写合法 https:// 端点并导入客户端证书"
                    : "配置未完成：请先填写合法 https:// 端点"
                if hapticsEnabled { Haptics.warning() }
            } catch GateError.denied {
                lastLatencyMs = nil
                probeError = "服务端未返回预期的 Hermes 认证配置，请核对反代路径与端点"
                if hapticsEnabled { Haptics.warning() }
            } catch {
                lastLatencyMs = nil
                probeError = probeConfig.requireClientCertificate
                    ? "TLS / mTLS 握手或私有 Hermes 服务未就绪，请检查证书、系统代理或服务端状态"
                    : "HTTPS 握手或私有 Hermes 服务未就绪，请检查网络、系统代理或服务端状态"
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

#if os(iOS)
private struct PKCS12DocumentPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let onSelect: (URL) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelect: onSelect, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: contentTypes,
            asCopy: true
        )
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        context.coordinator.onSelect = onSelect
        context.coordinator.onCancel = onCancel
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var onSelect: (URL) -> Void
        var onCancel: () -> Void
        private var didFinish = false

        init(onSelect: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onSelect = onSelect
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !didFinish else { return }
            didFinish = true
            guard let url = urls.first else {
                onCancel()
                return
            }
            onSelect(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !didFinish else { return }
            didFinish = true
            onCancel()
        }
    }
}
#endif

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
                    Text("规则会告诉 Ultron 哪些事不该做，以及何时需要询问您；已保存的规则会自动跨设备同步至私网 VPS 并写入 Hermes USER.md。")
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
                            Text("\(trimmed.count)/300")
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

                    Text("保存后会自动跨设备同步至私网 VPS 并写入 Hermes USER.md，启用的规则将在对话与晨报中持续生效。")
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
                        guard !trimmed.isEmpty, trimmed.count <= 300 else { return }
                        if hapticsEnabled { Haptics.success() }
                        onSave(trimmed)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(trimmed.isEmpty || trimmed.count > 300 ? palette.tertiaryInk : palette.ink)
                    .disabled(trimmed.isEmpty || trimmed.count > 300)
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

                    Text("当前安静时段 \(lifeRhythm.quietHoursSummary)（目标睡眠约 \(String(format: "%.1f", lifeRhythm.schedule.targetSleepHours)) 小时）。修改后将自动跨设备同步至私网 VPS，并实时重算有效晚睡锚点，不丢弃已有手工记录。")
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
    @ObservedObject private var cloudSync: CloudSyncEngine
    private let hasCloudSync: Bool
    var onSyncNow: (() -> Void)? = nil
    var onOpenLedger: (() -> Void)? = nil

    private static let fallbackCloudSync = CloudSyncEngine(inMemory: true)

    @Environment(\.colorScheme) private var scheme

    init(
        memoryStore: MemoryStore,
        hapticsEnabled: Bool = true,
        palette: UltronPalette? = nil,
        cloudSync: CloudSyncEngine? = nil,
        onSyncNow: (() -> Void)? = nil,
        onOpenLedger: (() -> Void)? = nil
    ) {
        self.memoryStore = memoryStore
        self.hapticsEnabled = hapticsEnabled
        self.paletteOverride = palette
        self._cloudSync = ObservedObject(wrappedValue: cloudSync ?? Self.fallbackCloudSync)
        self.hasCloudSync = cloudSync != nil
        self.onSyncNow = onSyncNow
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
                // Cloud sync status card
                if hasCloudSync {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("云端同步与备份")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(palette.secondaryInk)
                            .padding(.horizontal, 6)

                        VStack(spacing: 0) {
                            SettingsCloudSyncRow(
                                cloudSync: cloudSync,
                                palette: palette,
                                hapticsEnabled: hapticsEnabled,
                                showDescription: false,
                                onSyncNow: onSyncNow
                            )
                        }
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.6)
                        )
                    }
                }

                // Toggle card: "从对话生成记忆"
                VStack(spacing: 0) {
                    SettingsToggleRow(
                        icon: "sparkles",
                        title: "从对话生成记忆",
                        subtitle: "在发送消息时轻量识别长期偏好建议，由您点击确认后写入云端同步记忆，不额外调用模型。",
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
                                subtitle: "查看、逐条开关、编辑或删除跨设备同步的偏好与规则",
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
                                subtitle: "查看、逐条开关、编辑或删除跨设备同步的偏好与规则",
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

                // Cross-device cloud sync & encrypted backup explanation card
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        SettingsMonoIcon("lock.shield", palette: palette)
                        Text("跨设备云端同步与备份")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ink)
                    }

                    Text("所有频道、文档、任务、记忆、规则与语气设置都会跨设备同步至你的私网 VPS、写入 Hermes USER.md，并由 VPS 每日加密备份至 Google Drive。除你的私有服务器与加密备份外，不会上传至任何第三方服务；已启用的偏好与规则将在对话、晨报与晚间语音卸载时持续生效。")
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

// MARK: - Subpage 6: Network & Connection Security View

struct NetworkProtectionSettingsView: View {
    let connectionStatusLabel: String
    let isConnectionReady: Bool
    let requireClientCertificate: Bool
    let hasClientCertificate: Bool
    var paletteOverride: UltronPalette? = nil

    @Environment(\.colorScheme) private var scheme

    init(
        connectionStatusLabel: String = "HTTPS + mTLS 已就绪",
        isConnectionReady: Bool = true,
        requireClientCertificate: Bool = true,
        hasClientCertificate: Bool = true,
        palette: UltronPalette? = nil
    ) {
        self.connectionStatusLabel = connectionStatusLabel
        self.isConnectionReady = isConnectionReady
        self.requireClientCertificate = requireClientCertificate
        self.hasClientCertificate = hasClientCertificate
        self.paletteOverride = palette
    }

    private var palette: UltronPalette {
        paletteOverride ?? UltronPalette(scheme: scheme)
    }

    private var isUsingMTLS: Bool {
        requireClientCertificate || hasClientCertificate
    }

    private var activeStatusTitle: String {
        isUsingMTLS ? "当前通道 · 原生 HTTPS + mTLS 直连" : "当前通道 · 原生 HTTPS 直连"
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                // Active connection status pill card
                HStack(spacing: 12) {
                    SettingsMonoIcon("lock.shield", palette: palette)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(activeStatusTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ink)
                        HStack(spacing: 6) {
                            Circle()
                                .fill(isConnectionReady ? Color.jade : palette.tertiaryInk)
                                .frame(width: 6.5, height: 6.5)
                            Text(connectionStatusLabel)
                                .font(.caption.monospacedDigit())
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

                // Section 1: Native HTTPS (TLS 1.3) & System Proxy Inheritance
                VStack(alignment: .leading, spacing: 7) {
                    Text("原生 HTTPS 与系统代理")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        protectionRow(
                            icon: "bolt",
                            title: "原生 HTTPS (TLS 1.3) 与 HTTP/2",
                            detail: "采用零磁盘缓存的临时网络会话直连你的私有 Hermes 反代端点，无需后台常驻虚拟网卡，冷启零额外等待。"
                        )
                        SettingsCardDivider(palette: palette, leadingInset: 52)
                        protectionRow(
                            icon: "network",
                            title: "原生继承系统代理 · 无内置 VPN",
                            detail: "应用内不运行内置 VPN 或第三方隧道内核，自动继承 iOS 系统代理、分流规则或系统级 VPN，不干扰其他应用的网络路由。"
                        )
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                }

                // Section 2: Optional mTLS Client Certificate
                VStack(alignment: .leading, spacing: 7) {
                    Text("可选 mTLS 客户端私钥证书")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        protectionRow(
                            icon: "key.horizontal",
                            title: "硬件数据保护钥匙串 · 零系统描述文件",
                            detail: "仅在 Ultron 应用内导入 .p12 / .pfx / .ultroncert 客户端证书（或 Base64 文本）并写入设备硬件数据保护钥匙串（仅本机解锁可用），无需在系统设置里安装描述文件或信任根证书。"
                        )
                        SettingsCardDivider(palette: palette, leadingInset: 52)
                        protectionRow(
                            icon: "hand.raised",
                            title: "强制模式严格 Fail-Closed",
                            detail: "默认开启「强制客户端证书 (mTLS)」时，未导入有效证书前严格拒绝发包；若选择关闭，则以标准 HTTPS + Authentik 身份认证连接，已导入证书仍会自动提交。"
                        )
                    }
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.6)
                    )
                }

                // Section 3: Server Pinning & Strict Redirect/Boundary Rules
                VStack(alignment: .leading, spacing: 7) {
                    Text("证书校验与请求边界")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        protectionRow(
                            icon: "checkmark.seal",
                            title: "服务端证书校验与 SHA-256 指纹固定",
                            detail: "默认严格执行系统受信任 CA 证书链校验；使用自签反代证书时可填写 64 位叶子证书 SHA-256 指纹进行固定校验。"
                        )
                        SettingsCardDivider(palette: palette, leadingInset: 52)
                        protectionRow(
                            icon: "lock.shield",
                            title: "禁止 HTTP 重定向与本地零密钥",
                            detail: "严格禁止一切 HTTP 重定向以防止 Bearer 令牌泄露或跳离目标主机；客户端本地不保存任何模型密钥，所有推理均在你的私有服务器完成。"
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
        .navigationTitle("网络与连接安全")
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
