import Foundation
import CryptoKit

struct TailStatus: Decodable {
    struct NodeInfo: Decodable {
        let ID: String?
        let TailscaleIPs: [String]?
    }
    let BackendState: String
    let AuthURL: String?
    let Peer: [String: NodeInfo]?
    let SelfNode: NodeInfo?
    enum CodingKeys: String, CodingKey {
        case BackendState, AuthURL, Peer
        case SelfNode = "Self"
    }
    static func fingerprint(_ id:String) -> String {
        SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    static func read(_ node:tailscale) throws -> Self {
        var raw:UnsafeMutablePointer<CChar>?
        guard tailscale_status_json(node,&raw)==0, let raw else { throw GateError.unavailable }
        defer { free(raw) }
        return try JSONDecoder().decode(Self.self,from:Data(bytes:raw,count:strlen(raw)))
    }
    func address(for pin:String) -> String? {
        guard BackendState == "Running" else {return nil}
        for item in Peer?.values ?? [:].values {
            guard let id=item.ID,!id.isEmpty, Self.fingerprint(id)==pin else {continue}
            return item.TailscaleIPs?.first { (try? PrivateSession(node:0,peer:$0,port:443)) != nil }
        }
        return nil
    }
    static func approved(_ raw:String) -> URL? {
        guard let url=URL(string:raw), url.scheme=="https", url.host=="login.tailscale.com",
              url.user==nil, url.password==nil, url.port==nil,
              url.path.hasPrefix("/a/"), url.path.count>3 else {return nil}
        return url
    }
}

actor Tailnet {
    enum Result { case login(URL), message(String) }
    struct Snapshot: Equatable, Sendable {
        let started: Bool
        let ready: Bool
        let needsLogin: Bool
        let summary: String
        let backendState: String
    }

    private static let pollDelaysMs = [50, 60, 80, 100, 130, 180, 250]
    private static let readyTTL: Duration = .seconds(6)

    private var node: tailscale?
    private var startTask: Task<tailscale, Error>?
    private var readyUntil: ContinuousClock.Instant?
    private var generation = 0
    private let pin = Site.current.pin
    private var lastBackendState = ""
    private var lastReady = false
    private var lastNeedsLogin = false
    private var lastSummary = "尚未连接"
    private var lastVerifiedPath: String?

    private static func pollDelay(for attempt: Int) -> Duration {
        .milliseconds(pollDelaysMs[min(attempt, pollDelaysMs.count - 1)])
    }

    private static func bootNode() throws -> tailscale {
        let fm = FileManager.default
        var path = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("ZhaoxiTailnet", isDirectory: true)
        var attrs: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        #if os(iOS)
        attrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        try fm.createDirectory(at: path, withIntermediateDirectories: true, attributes: attrs)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try path.setResourceValues(values)
        let n = tailscale_new()
        guard n >= 0 else { throw GateError.unavailable }
        #if os(iOS)
        let name = "zhaoxi-ios"
        #else
        let name = "zhaoxi-mac"
        #endif
        guard ZhaoxiQuiet(n) == 0, tailscale_set_dir(n, path.path) == 0,
              tailscale_set_hostname(n, name) == 0, tailscale_start(n) == 0 else {
            _ = tailscale_close(n)
            throw GateError.unavailable
        }
        return n
    }

    private static func readStatusDetached(_ n: tailscale) async throws -> TailStatus {
        try await Task.detached(priority: .userInitiated) {
            try TailStatus.read(n)
        }.value
    }

    private static func pingDetached(_ n: tailscale, _ ip: String) async -> Int32 {
        await Task.detached(priority: .userInitiated) {
            ZhaoxiPing(n, ip)
        }.value
    }

    private func start() async throws -> tailscale {
        if let node { return node }
        if let existing = startTask {
            return try await existing.value
        }
        let gen = generation
        let task = Task.detached(priority: .userInitiated) {
            try Self.bootNode()
        }
        startTask = task
        do {
            let n = try await task.value
            if generation != gen {
                Task.detached(priority: .utility) { _ = tailscale_close(n) }
                throw GateError.unavailable
            }
            node = n
            startTask = nil
            return n
        } catch {
            if generation == gen { startTask = nil }
            throw error
        }
    }

    nonisolated func warmUp() {
        guard !Site.current.pin.isEmpty, !Site.current.cert.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            await self.performWarmUp()
        }
    }

    private func performWarmUp() async {
        guard let n = try? await start() else { return }
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(3)
        var attempt = 0
        while node == n {
            if let info = try? await Self.readStatusDetached(n), node == n {
                let snap = Self.evaluateStatus(
                    info,
                    origin: pin,
                    relay: Site.current.relayPin,
                    attempt: attempt,
                    verifiedPath: lastVerifiedPath
                )
                apply(snap)
                if snap.ready {
                    readyUntil = clock.now + Self.readyTTL
                    return
                }
                if snap.needsLogin {
                    return
                }
            }
            let now = clock.now
            guard now < deadline else { return }
            let remaining = now.duration(to: deadline)
            let delay = min(Self.pollDelay(for: attempt), remaining)
            attempt += 1
            do { try await Task.sleep(for: delay) } catch { return }
        }
    }

    func invalidateReadyCache() {
        readyUntil = nil
    }

    func resetTransport() {
        readyUntil = nil
        lastVerifiedPath = nil
        if let n = node {
            Channel(node: n).resetPool()
        }
    }

    func recordVerifiedPath(_ summary: String) {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lastVerifiedPath = trimmed
        lastSummary = trimmed
        lastReady = true
        lastNeedsLogin = false
        if lastBackendState.isEmpty {
            lastBackendState = "Running"
        }
    }

    func recordVerifiedRoute(viaRelay: Bool) {
        let label: String
        if Site.current.relayPin == nil {
            label = "私网已就绪 · 直连"
        } else {
            label = viaRelay ? "腾讯中继 · 已连接" : "Oracle 私网备用 · 已连接"
        }
        recordVerifiedPath(label)
    }

    static func shouldRequireTailnetLogin(_ info: TailStatus) -> Bool {
        info.BackendState == "NeedsLogin" && info.AuthURL != nil
    }

    static func evaluateStatus(
        _ info: TailStatus,
        origin: String,
        relay: String?,
        attempt: Int = 6,
        verifiedPath: String? = nil
    ) -> Snapshot {
        switch info.BackendState {
        case "Running":
            if Self.ready(info, origin: origin, relay: relay, attempt: attempt) {
                return Snapshot(
                    started: true,
                    ready: true,
                    needsLogin: false,
                    summary: verifiedPath ?? "私网已就绪 · 运行中",
                    backendState: info.BackendState
                )
            }
            return Snapshot(
                started: true,
                ready: false,
                needsLogin: false,
                summary: "私网启动中…",
                backendState: info.BackendState
            )
        case "NeedsLogin":
            return Snapshot(
                started: true,
                ready: false,
                needsLogin: true,
                summary: "Tailscale 需要重新授权",
                backendState: info.BackendState
            )
        case "NeedsMachineAuth":
            return Snapshot(
                started: true,
                ready: false,
                needsLogin: true,
                summary: "请在 Tailscale 管理页批准这台设备。",
                backendState: info.BackendState
            )
        case "Starting":
            let needsAuth = (info.AuthURL?.isEmpty == false)
            return Snapshot(
                started: true,
                ready: false,
                needsLogin: needsAuth,
                summary: needsAuth ? "Tailscale 需要重新授权" : "私网启动中…",
                backendState: info.BackendState
            )
        case "NoState", "Stopped":
            return Snapshot(
                started: true,
                ready: false,
                needsLogin: false,
                summary: "私网连接中…",
                backendState: info.BackendState
            )
        default:
            return Snapshot(
                started: true,
                ready: false,
                needsLogin: false,
                summary: "私网暂未就绪",
                backendState: info.BackendState
            )
        }
    }

    private func apply(_ snapshot: Snapshot) {
        lastBackendState = snapshot.backendState
        lastReady = snapshot.ready
        lastNeedsLogin = snapshot.needsLogin
        lastSummary = snapshot.summary
    }

    /// Non-blocking read-only status snapshot. Never starts a new node, dials peers, or launches auth.
    func snapshotStatus() async -> Snapshot {
        if let n = node {
            if let info = try? await Self.readStatusDetached(n), node == n {
                let snap = Self.evaluateStatus(
                    info,
                    origin: pin,
                    relay: Site.current.relayPin,
                    attempt: 6,
                    verifiedPath: lastVerifiedPath
                )
                apply(snap)
                if snap.ready {
                    readyUntil = ContinuousClock().now + Self.readyTTL
                }
            }
            guard node == n else {
                return Snapshot(started: false, ready: false, needsLogin: false, summary: "尚未连接", backendState: "")
            }
            return Snapshot(
                started: true,
                ready: lastReady,
                needsLogin: lastNeedsLogin,
                summary: lastSummary,
                backendState: lastBackendState
            )
        }
        if startTask != nil {
            return Snapshot(
                started: true,
                ready: false,
                needsLogin: false,
                summary: "私网启动中…",
                backendState: "Starting"
            )
        }
        return Snapshot(
            started: false,
            ready: false,
            needsLogin: false,
            summary: "尚未连接",
            backendState: ""
        )
    }

    // A running backend can still be waiting for its peer map.
    static func ready(_ info:TailStatus,origin:String,relay:String?,attempt:Int)->Bool {
        guard info.address(for:origin) != nil else {return false}
        guard let relay,!relay.isEmpty else {return true}
        return info.address(for:relay) != nil || attempt>=6
    }
    func channel() async throws -> Channel {
        guard !Site.current.cert.isEmpty else {throw GateError.unavailable}
        let n=try await start()
        let clock = ContinuousClock()
        if let until = readyUntil, node == n, clock.now < until {
            lastReady = true
            lastNeedsLogin = false
            if lastBackendState.isEmpty { lastBackendState = "Running" }
            if lastSummary == "尚未连接" { lastSummary = lastVerifiedPath ?? "私网已就绪 · 运行中" }
            return Channel(node: n)
        }
        let deadline = clock.now + .seconds(20)
        var attempt = 0
        while true {
            guard node==n else {throw GateError.unavailable}
            if let status=try? await Self.readStatusDetached(n) {
                guard node==n else {throw GateError.unavailable}
                let snap = Self.evaluateStatus(
                    status,
                    origin: pin,
                    relay: Site.current.relayPin,
                    attempt: attempt,
                    verifiedPath: lastVerifiedPath
                )
                apply(snap)
                if Self.ready(status,origin:pin,relay:Site.current.relayPin,attempt:attempt) {
                    readyUntil = clock.now + Self.readyTTL
                    lastReady = true
                    lastNeedsLogin = false
                    return Channel(node:n)
                }
                if Self.shouldRequireTailnetLogin(status) { throw GateError.tailnetNeedsLogin }
            }
            let now = clock.now
            guard now < deadline else { break }
            let remaining = now.duration(to: deadline)
            let delay = min(Self.pollDelay(for: attempt), remaining)
            attempt += 1
            try await Task.sleep(for: delay)
        }
        throw GateError.unavailable
    }
    func stop() -> Bool {
        generation += 1
        readyUntil = nil
        startTask?.cancel()
        startTask = nil
        lastBackendState = ""
        lastReady = false
        lastNeedsLogin = false
        lastSummary = "尚未连接"
        lastVerifiedPath = nil
        guard let n=node else {return true}
        node=nil
        return tailscale_close(n)==0
    }
    func check(allowBrowser:Bool) async throws -> Result {
        let n=try await start()
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(25)
        var attempt = 0
        while true {
            try Task.checkCancellation()
            guard node==n else {throw GateError.cancelled}
            if let info=try? await Self.readStatusDetached(n) {
                guard node==n else {throw GateError.cancelled}
                apply(Self.evaluateStatus(
                    info,
                    origin: pin,
                    relay: Site.current.relayPin,
                    attempt: attempt,
                    verifiedPath: lastVerifiedPath
                ))
                switch info.BackendState {
                case "NeedsLogin","Starting":
                    if let raw=info.AuthURL,!raw.isEmpty {
                        guard let url=TailStatus.approved(raw) else {throw GateError.invalid}
                        lastNeedsLogin = true
                        lastReady = false
                        lastSummary = "Tailscale 需要重新授权"
                        if allowBrowser {return .login(url)}
                    }
                case "NeedsMachineAuth": return .message("请在 Tailscale 管理页批准这台设备。")
                case "Running":
                    guard Self.ready(info,origin:pin,relay:Site.current.relayPin,attempt:attempt),let ip=info.address(for:pin) else {break}
                    readyUntil = clock.now + Self.readyTTL
                    if Site.current.relayPin != nil {
                        lastReady = true
                        lastNeedsLogin = false
                        lastSummary = lastVerifiedPath ?? "私网已就绪 · 运行中"
                        return .message("正在验证私网路径")
                    }
                    switch await Self.pingDetached(n,ip) {
                    case 1:
                        recordVerifiedPath("VPS 已响应 · 直连")
                        return .message("VPS 已响应 · 直连")
                    case 2:
                        recordVerifiedPath("VPS 已响应 · DERP")
                        return .message("VPS 已响应 · DERP")
                    case 3:
                        recordVerifiedPath("VPS 已响应 · Peer Relay")
                        return .message("VPS 已响应 · Peer Relay")
                    case 0:
                        recordVerifiedPath("VPS 已响应")
                        return .message("VPS 已响应")
                    default:
                        lastReady = false
                        lastSummary = "已入网，VPS 未响应。请稍后重新检测。"
                        return .message("已入网，VPS 未响应。请稍后重新检测。")
                    }
                case "NoState","Stopped":break
                default: throw GateError.unavailable
                }
            }
            let now = clock.now
            guard now < deadline else { break }
            let remaining = now.duration(to: deadline)
            let delay = min(Self.pollDelay(for: attempt), remaining)
            attempt += 1
            try await Task.sleep(for: delay)
        }
        return .message("私网尚未就绪，请检查授权和节点在线状态。")
    }
}
