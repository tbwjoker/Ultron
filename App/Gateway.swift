import Foundation
import CryptoKit

@MainActor final class Gateway {
    /// Effective Authentik authorization origin: prefers valid `Site.current.root` (from Local.json),
    /// otherwise falls back to the saved `MTLSConfigStore` HTTPS endpoint.
    nonisolated static var effectiveAuthRoot: String {
        if Site.current.isConfigured {
            return Site.current.root
        }
        if let normalized = MTLSConfigStore.normalizedEndpoint(MTLSConfigStore.load().endpoint) {
            return normalized.absoluteString
        }
        return ""
    }
    nonisolated static var root: String { effectiveAuthRoot }
    private var socket: ChatSocket?
    private var directChannel: DirectMTLSChannel?
    private var directChannelConfig: MTLSConfiguration?
    private var directChannelHasIdentity = false
    private var directChannelIdentityGeneration: UInt64 = 0
    private var sessionID: String?
    private var authority = false
    private var count = 0
    private(set) var deltaCount = 0
    private var memory: Credentials?
    private var deadline: Task<Void,Never>?
    private var refreshTask: Task<String, Error>?
    private var refreshSequence = 0
    private var credentialGeneration = 0
    private var loginInFlightCount = 0
    private var persistenceSequence: UInt64 = 0
    private(set) var credentialsPersistenceDirty = false
    private var lastSocketActivity: ContinuousClock.Instant?
    private(set) var lastDiagnosticNote: String?
    private(set) var selected:String?
    private(set) var accountIdentifier: String?
    private var running=false
    private var openings=[String:String]()
    #if SESSION_TEST
    var fixtureRead: ((String)throws->Object)?
    var fixture: (() -> ChatSocket)?
    var fixtureHTTP: ((_ path: String, _ body: String, _ bearer: String, _ ticket: String) async throws -> Data)?
    var fixtureVaultSave: ((Credentials) throws -> Void)?
    var fixtureCredentials: Credentials? {
        get { memory }
        set {
            credentialGeneration += 1
            refreshTask?.cancel()
            refreshTask = nil
            credentialsPersistenceDirty = false
            memory = newValue
            selected = newValue?.lastSession
            accountIdentifier = Self.deriveAccountIdentifier(accessToken: newValue?.access_token)
        }
    }
    var idleProbeThreshold: Duration = .seconds(20)
    #else
    private let idleProbeThreshold: Duration = .seconds(20)
    #endif
    private static let diagnosticFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
    private func recordDiagnostic(_ stage: String) {
        let stamp = Self.diagnosticFormatter.string(from: Date())
        lastDiagnosticNote = "\(stamp) · \(stage)"
    }
    private static func errorCode(_ error: Error) -> String {
        switch error {
        case GateError.unavailable: return "unavailable"
        case GateError.denied: return "denied"
        case GateError.mtlsNotConfigured: return "mtls_unconfigured"
        case GateError.invalid: return "invalid"
        case GateError.cancelled: return "cancelled"
        default: return "error"
        }
    }
    var hasCredentials: Bool { memory != nil }

    /// Derives a stable, PII-free 16-hex-character account identifier from a JWT access or ID token
    /// (`sub`, falling back to `email` or `preferred_username`, hashed with SHA-256).
    nonisolated static func deriveAccountIdentifier(accessToken: String?, idToken: String? = nil) -> String? {
        guard let rawIdentity = extractJWTIdentityClaim(from: accessToken) ?? extractJWTIdentityClaim(from: idToken) else {
            return nil
        }
        let digest = SHA256.hash(data: Data(rawIdentity.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func extractJWTIdentityClaim(from rawToken: String?) -> String? {
        guard let token = rawToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty,
              token.utf8.count <= 65_536 else {
            return nil
        }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty else {
            return nil
        }
        guard let payloadData = decodeBase64URL(String(parts[1])),
              let payload = (try? JSONSerialization.jsonObject(with: payloadData)) as? [String: Any] else {
            return nil
        }
        if let sub = payload["sub"] as? String {
            let trimmed = sub.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        } else if let num = payload["sub"] as? NSNumber,
                  CFGetTypeID(num) != CFBooleanGetTypeID() {
            let text = num.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        if let email = payload["email"] as? String {
            let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !normalized.isEmpty { return normalized }
        }
        if let username = payload["preferred_username"] as? String {
            let normalized = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !normalized.isEmpty { return normalized }
        }
        return nil
    }

    private nonisolated static func decodeBase64URL(_ input: String) -> Data? {
        var base64 = input
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: base64)
    }
    private func resolvedDirectChannel() throws -> DirectMTLSChannel {
        let cfg = MTLSConfigStore.load()
        let hasIdentity = MTLSIdentityVault.hasIdentity()
        let identityGen = MTLSIdentityVault.identityGeneration
        if let existing = directChannel,
           directChannelConfig == cfg,
           directChannelHasIdentity == hasIdentity,
           directChannelIdentityGeneration == identityGen,
           (!cfg.requireClientCertificate || hasIdentity) {
            return existing
        }
        resetDirectChannel()
        let created = try DirectMTLSChannel(configuration: cfg)
        directChannel = created
        directChannelConfig = cfg
        directChannelHasIdentity = hasIdentity
        directChannelIdentityGeneration = identityGen
        return created
    }
    private func resetDirectChannel() {
        directChannel?.invalidate()
        directChannel = nil
        directChannelConfig = nil
        directChannelHasIdentity = false
        directChannelIdentityGeneration = 0
    }
    /// Closes active sockets and resets the cached HTTPS + mTLS channel after endpoint/certificate changes.
    func reloadTransport() {
        close()
        resetDirectChannel()
        recordDiagnostic("transport.direct_mtls")
    }
    /// Probes the currently saved HTTPS + mTLS endpoint & certificate configuration and returns RTT in milliseconds.
    func probeConnection() async throws -> Int {
        let probe = try DirectMTLSChannel(configuration: MTLSConfigStore.load())
        defer { probe.invalidate() }
        do {
            let latency = try await probe.probeLatencyMs()
            recordDiagnostic("mtls.probe.ok")
            return latency
        } catch {
            recordDiagnostic("mtls.probe.\(Self.errorCode(error))")
            throw error
        }
    }
    /// Alias for `probeConnection()`.
    func probeDirectMTLS() async throws -> Int {
        try await probeConnection()
    }
    private func loadStoredCredentials() -> Credentials? {
        if let memory { return memory }
        #if SESSION_TEST
        if fixtureHTTP != nil || fixture != nil || fixtureRead != nil { return nil }
        #endif
        return Vault.read()
    }
    private func canAttemptSilentRefresh() -> Bool {
        guard let v = loadStoredCredentials() else { return false }
        return !v.refresh_token.isEmpty
    }
    init() {
        #if !SESSION_TEST
        if let creds = Vault.read() {
            memory = creds
            selected = creds.lastSession
            accountIdentifier = Self.deriveAccountIdentifier(accessToken: creds.access_token)
        }
        #endif
    }
    private func post(
        _ path: String,
        _ body: [String: String],
        bearer: String? = nil,
        direct: DirectMTLSChannel? = nil
    ) async throws -> Data {
        let json = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
        #if SESSION_TEST
        if let fixtureHTTP {
            return try await fixtureHTTP(path, json, bearer ?? "", "")
        }
        #endif
        let activeDirect: DirectMTLSChannel
        if let direct {
            activeDirect = direct
        } else {
            activeDirect = try resolvedDirectChannel()
        }
        return try await activeDirect.call(path, body: json, bearer: bearer ?? "")
    }
    private func store(_ data:Data, isLogin: Bool = false) throws {
        var v = try JSONDecoder().decode(Credentials.self,from:data)
        guard v.provider == "self-hosted", !v.access_token.isEmpty, !v.refresh_token.isEmpty else { throw GateError.invalid }
        v.lastSession=selected
        memory = v
        let idToken = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["id_token"] as? String
        let derivedAccountID = Self.deriveAccountIdentifier(accessToken: v.access_token, idToken: idToken)
        if isLogin {
            accountIdentifier = derivedAccountID
        } else if let derivedAccountID {
            accountIdentifier = derivedAccountID
        }
        #if SESSION_TEST
        if fixtureHTTP == nil || fixtureVaultSave != nil {
            persistCredentials(v)
        }
        #else
        persistCredentials(v)
        #endif
    }
    private final class VaultWriteGate: @unchecked Sendable {
        private let lock = NSLock()
        private var version: UInt64 = 0

        func current() -> UInt64 {
            lock.lock()
            defer { lock.unlock() }
            return version
        }

        func advance() {
            lock.lock()
            version &+= 1
            lock.unlock()
        }

        func isCurrent(_ expected: UInt64) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return version == expected
        }
    }
    /// Serial background executor for every Keychain write so `SecItemAdd`/`SecItemUpdate` never block the main thread.
    /// All writes (session selection, token refresh) are funnelled through this one queue, preserving write order.
    private nonisolated static let vaultQueue = DispatchQueue(label: "app.zhaoxi.ultron.vault.persist", qos: .userInitiated)
    private nonisolated static let vaultWriteGate = VaultWriteGate()
    private struct PendingCredentialWrite: @unchecked Sendable { let value: Credentials }
    private struct VaultSaveClosure: @unchecked Sendable { let run: (Credentials) throws -> Void }
    private func persistCredentials(_ creds: Credentials) {
        persistenceSequence &+= 1
        let seq = persistenceSequence
        let gen = credentialGeneration
        let gateVersion = Self.vaultWriteGate.current()
        credentialsPersistenceDirty = true
        let pending = PendingCredentialWrite(value: creds)
        #if SESSION_TEST
        let customSave = fixtureVaultSave.map(VaultSaveClosure.init(run:))
        #else
        let customSave: VaultSaveClosure? = nil
        #endif
        Self.vaultQueue.async { [weak self] in
            guard Self.vaultWriteGate.isCurrent(gateVersion) else { return }
            let succeeded: Bool
            do {
                if let customSave {
                    try customSave.run(pending.value)
                } else {
                    try Vault.save(pending.value)
                }
                succeeded = true
            } catch {
                succeeded = false
            }
            Task { @MainActor [weak self] in
                guard let self, self.credentialGeneration == gen else { return }
                if succeeded {
                    if self.persistenceSequence == seq {
                        self.credentialsPersistenceDirty = false
                    }
                } else {
                    self.credentialsPersistenceDirty = true
                    self.recordDiagnostic("vault.save_failed")
                }
            }
        }
    }
    #if SESSION_TEST
    /// Blocks until every queued Keychain write has completed (tests only).
    func testDrainVaultWrites() {
        Self.vaultQueue.sync {}
    }
    /// Awaits completion of all queued Keychain writes and their MainActor state updates (tests only).
    func testWaitForVaultWrites() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            Self.vaultQueue.async {
                continuation.resume()
            }
        }
        await Task.yield()
    }
    func testSelect(_ id: String?) throws {
        try select(id)
    }
    func testExchangeLoginToken(code: String, verifier: String) async throws {
        try await exchangeLoginToken(code: code, verifier: verifier, direct: nil)
    }
    #endif
    private func exchangeLoginToken(code: String, verifier: String, direct: DirectMTLSChannel?) async throws {
        loginInFlightCount += 1
        defer { loginInFlightCount -= 1 }
        credentialGeneration += 1
        let exchangeGen = credentialGeneration
        refreshTask?.cancel()
        refreshTask = nil
        let tokenData = try await post("/auth/native/token", ["code": code, "code_verifier": verifier], direct: direct)
        guard credentialGeneration == exchangeGen else { throw GateError.cancelled }
        // Advance generation again immediately before installing credentials so any refresh started
        // while token exchange was suspended can never overwrite the newly logged-in session (P1 #10).
        credentialGeneration += 1
        refreshTask?.cancel()
        refreshTask = nil
        try store(tokenData, isLogin: true)
    }
    func login() async throws {
        do {
            let direct = try resolvedDirectChannel()
            _ = try await direct.probeLatencyMs()
            let login = Login()
            let verifier = PKCE.random()
            let code = try await login.authorize(verifier: verifier)
            try await exchangeLoginToken(code: code, verifier: verifier, direct: direct)
            recordDiagnostic("auth.login.mtls_ok")
        } catch {
            recordDiagnostic("auth.login.\(Self.errorCode(error))")
            throw error
        }
    }
    private func select(_ id:String?) throws {
        #if SESSION_TEST
        if (fixture != nil || fixtureHTTP != nil) && fixtureVaultSave == nil { selected = id; return }
        #endif
        // Only short-circuit when already selected AND the previous Keychain persistence succeeded (P1 #9).
        if !credentialsPersistenceDirty, id == selected, let memory, memory.lastSession == id { return }
        guard var creds=loadStoredCredentials() else {throw GateError.denied}
        creds.lastSession=id
        memory=creds
        selected=id
        persistCredentials(creds)
    }
    func newChat() throws {
        try select(nil)
        close()
    }
    func forget() -> Bool {
        Self.vaultWriteGate.advance()
        persistenceSequence &+= 1
        credentialsPersistenceDirty = false
        credentialGeneration += 1
        refreshTask?.cancel()
        refreshTask = nil
        close()
        openings.removeAll()
        selected=nil
        memory = nil
        accountIdentifier = nil
        recordDiagnostic("auth.forget")
        // Drain queued background writes first so a stale write can never resurrect removed credentials.
        return Self.vaultQueue.sync { Vault.remove() }
    }
    private var streaming=false
    private var grace:Task<Void,Never>?
    func networkChangedDuringOperation() {
        if streaming {
            directChannel?.detachForNetworkChange()
            directChannel = nil
            directChannelConfig = nil
            directChannelHasIdentity = false
            directChannelIdentityGeneration = 0
        } else {
            resetDirectChannel()
        }
        guard streaming, grace == nil else {return}
        grace=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(5))} catch {return}
            guard !Task.isCancelled,let self,self.streaming else {return}
            self.close()
        }
    }
    private func clearGrace() {
        grace?.cancel()
        grace=nil
    }
    // Only called when no other operation owns the WebSocket reader.
    func stillConnected() async -> Bool {
        guard !streaming,!running,sessionID != nil,let ws=socket,ws.running else {return false}
        #if !SESSION_TEST
        guard let v=loadStoredCredentials(),v.expires_at > Date().timeIntervalSince1970+60 else {return false}
        #endif
        timeout(2)
        defer {deadline?.cancel()}
        do {
            let params:Object=authority ? ["scope":"stored","limit":1,"picker":true] : ["limit":1]
            _=try Conversation.list(await request(ws,"session.list",params))
            if socket != nil {
                lastSocketActivity = ContinuousClock().now
                return true
            }
            return false
        } catch {
            close()
            resetDirectChannel()
            return false
        }
    }
    func close() {
        clearGrace()
        deadline?.cancel()
        socket?.close()
        socket = nil
        sessionID = nil
        running=false
        lastSocketActivity = nil
    }
    typealias Object = [String:Any]
    private func read(_ ws:ChatSocket) async throws -> Object {
        let data = try await ws.read()
        guard let frame = try JSONSerialization.jsonObject(with:data) as? Object else { throw GateError.invalid }
        lastSocketActivity = ContinuousClock().now
        return frame
    }
    private func rpc(_ ws:ChatSocket,_ method:String,_ params:Object) async throws -> Int {
        count += 1
        let id = count
        let body:Object = ["id":id,"jsonrpc":"2.0","method":method,"params":params]
        let bytes = try JSONSerialization.data(withJSONObject:body)
        try await ws.send(String(decoding:bytes,as:UTF8.self))
        lastSocketActivity = ContinuousClock().now
        return id
    }
    private func dial() async throws -> ChatSocket {
        #if SESSION_TEST
        if let fixture { return fixture() }
        #endif
        guard loadStoredCredentials() != nil else { throw GateError.denied }
        #if SESSION_TEST
        if fixtureHTTP != nil {
            do {
                return try await dialWithAutoRefresh(direct: nil)
            } catch GateError.unavailable {
                recordDiagnostic("dial.unavailable")
                throw GateError.unavailable
            } catch GateError.denied {
                recordDiagnostic("dial.denied")
                throw GateError.denied
            }
        }
        #endif
        do {
            let direct = try resolvedDirectChannel()
            return try await dialWithAutoRefresh(direct: direct)
        } catch GateError.mtlsNotConfigured {
            recordDiagnostic("dial.mtls_unconfigured")
            throw GateError.mtlsNotConfigured
        } catch GateError.unavailable {
            resetDirectChannel()
            recordDiagnostic("dial.unavailable")
            throw GateError.unavailable
        } catch GateError.denied {
            recordDiagnostic("dial.denied")
            throw GateError.denied
        }
    }
    private func dialWithAutoRefresh(direct: DirectMTLSChannel? = nil) async throws -> ChatSocket {
        var token = try await accessToken(direct: direct)
        for attempt in 0..<2 {
            do {
                let data = try await post("/api/auth/ws-ticket", [:], bearer: token, direct: direct)
                guard let ticket = (try JSONSerialization.jsonObject(with: data) as? Object)?["ticket"] as? String,
                      !ticket.isEmpty else { throw GateError.invalid }
                if let direct {
                    let ws = try await direct.openWebSocket(bearer: token, ticket: ticket)
                    recordDiagnostic("dial.mtls_ok")
                    return .direct(ws)
                }
                #if SESSION_TEST
                if let fixtureHTTP {
                    let reply = try await fixtureHTTP("/api/ws", "", token, ticket)
                    guard let id = Int32(String(decoding: reply, as: UTF8.self)), id > 0 else {
                        throw GateError.invalid
                    }
                    let fake = Fixture(true)
                    fake.dialStreamID = id
                    recordDiagnostic("dial.ok")
                    return .test(fake)
                }
                #endif
                throw GateError.unavailable
            } catch GateError.denied where attempt == 0 && canAttemptSilentRefresh() {
                recordDiagnostic("dial.401_retry")
                token = try await accessToken(direct: direct, forceRefresh: true, replacing: token)
            }
        }
        throw GateError.denied
    }
    private func accessToken(
        direct: DirectMTLSChannel? = nil,
        forceRefresh: Bool = false,
        replacing failedToken: String? = nil,
        leadTime: TimeInterval = 300
    ) async throws -> String {
        if let existing = refreshTask {
            return try await existing.value
        }
        guard let v = loadStoredCredentials() else { throw GateError.denied }
        let now = Date().timeIntervalSince1970
        if forceRefresh {
            if let failedToken, v.access_token != failedToken, v.expires_at >= now + leadTime {
                if credentialsPersistenceDirty, let current = memory {
                    persistCredentials(current)
                }
                return v.access_token
            }
        } else if v.expires_at >= now + leadTime {
            if credentialsPersistenceDirty, let current = memory {
                persistCredentials(current)
            }
            return v.access_token
        }
        guard loginInFlightCount == 0 else { throw GateError.cancelled }
        guard !v.refresh_token.isEmpty else { throw GateError.denied }
        let id = refreshSequence + 1
        refreshSequence = id
        let gen = credentialGeneration
        let refreshToken = v.refresh_token
        let task = Task<String, Error> { @MainActor [weak self] in
            guard let self else { throw GateError.cancelled }
            defer {
                if self.refreshSequence == id {
                    self.refreshTask = nil
                }
            }
            do {
                let data = try await self.post(
                    "/auth/native/refresh",
                    ["provider": "self-hosted", "refresh_token": refreshToken],
                    direct: direct
                )
                guard self.credentialGeneration == gen, self.loginInFlightCount == 0 else {
                    throw GateError.cancelled
                }
                try self.store(data, isLogin: false)
                guard let updated = self.memory else { throw GateError.invalid }
                self.recordDiagnostic("auth.refresh.ok")
                return updated.access_token
            } catch {
                self.recordDiagnostic("auth.refresh.\(Self.errorCode(error))")
                throw error
            }
        }
        refreshTask = task
        return try await task.value
    }
    /// Silently refreshes the access token if it expires within 10 minutes (or is already expired).
    /// Shares the single-flight refresh lock; never throws and never clears stored credentials.
    func ensureFreshTokenSilently() async {
        if credentialsPersistenceDirty, let current = memory {
            persistCredentials(current)
        }
        guard let v = loadStoredCredentials(), !v.refresh_token.isEmpty else { return }
        let remaining = v.expires_at - Date().timeIntervalSince1970
        guard remaining < 600 else { return }
        do {
            _ = try await accessToken(direct: nil, forceRefresh: false, leadTime: 600)
        } catch {
            recordDiagnostic("auth.prewarm.\(Self.errorCode(error))")
        }
    }
    #if SESSION_TEST
    func testAccessToken(forceRefresh: Bool = false) async throws -> String {
        try await accessToken(direct: nil, forceRefresh: forceRefresh)
    }
    func testDialStreamID() async throws -> Int32 {
        let ws = try await dial()
        switch ws {
        case .direct: return -2
        case .test(let f): return f.dialStreamID
        }
    }
    func testMarkSocketIdle(secondsAgo: Int) {
        lastSocketActivity = ContinuousClock().now - .seconds(secondsAgo)
    }
    #endif
    private func privateRead(_ path: String) async throws -> Object {
        #if SESSION_TEST
        if let fixtureRead { return try fixtureRead(path) }
        #endif
        guard loadStoredCredentials() != nil else { throw GateError.denied }
        #if SESSION_TEST
        if fixtureHTTP != nil {
            do {
                return try await privateReadWithAutoRefresh(path, direct: nil)
            } catch GateError.unavailable {
                recordDiagnostic("read.unavailable")
                throw GateError.unavailable
            } catch GateError.denied {
                recordDiagnostic("read.denied")
                throw GateError.denied
            }
        }
        #endif
        do {
            let direct = try resolvedDirectChannel()
            return try await privateReadWithAutoRefresh(path, direct: direct)
        } catch GateError.mtlsNotConfigured {
            recordDiagnostic("read.mtls_unconfigured")
            throw GateError.mtlsNotConfigured
        } catch GateError.unavailable {
            resetDirectChannel()
            recordDiagnostic("read.unavailable")
            throw GateError.unavailable
        } catch GateError.denied {
            recordDiagnostic("read.denied")
            throw GateError.denied
        }
    }
    private func privateReadWithAutoRefresh(_ path: String, direct: DirectMTLSChannel? = nil) async throws -> Object {
        var token = try await accessToken(direct: direct)
        for attempt in 0..<2 {
            do {
                let bytes: Data
                if let direct {
                    bytes = try await direct.call(path, bearer: token)
                } else {
                    #if SESSION_TEST
                    if let fixtureHTTP {
                        bytes = try await fixtureHTTP(path, "", token, "")
                    } else {
                        throw GateError.unavailable
                    }
                    #else
                    throw GateError.unavailable
                    #endif
                }
                guard let result = try JSONSerialization.jsonObject(with: bytes) as? Object else {
                    throw GateError.invalid
                }
                return result
            } catch GateError.denied where attempt == 0 && canAttemptSilentRefresh() {
                recordDiagnostic("read.401_retry")
                token = try await accessToken(direct: direct, forceRefresh: true, replacing: token)
            }
        }
        throw GateError.denied
    }

    // MARK: - Cross-Device Cloud Sync (`/api/ultron-sync/state`)

    /// Reads the cross-device Ultron state document (`GET /api/ultron-sync/state`).
    /// Shares the single-flight refresh task and retries exactly once after a silent refresh on 401.
    func fetchCloudState() async throws -> Data {
        try await cloudSyncRequest(method: "GET", body: "")
    }

    /// Writes the cross-device Ultron state document (`PUT /api/ultron-sync/state`).
    /// Throws `CloudSyncTransportError.conflict(serverState)` when the server revision moved on (HTTP 409).
    func pushCloudState(_ jsonBody: String) async throws -> Data {
        guard !jsonBody.isEmpty else { throw GateError.invalid }
        return try await cloudSyncRequest(method: "PUT", body: jsonBody)
    }

    private func cloudSyncRequest(method: String, body: String) async throws -> Data {
        let path = DirectMTLSChannel.cloudSyncStatePath
        let stage = method == "GET" ? "sync.pull" : "sync.push"
        guard loadStoredCredentials() != nil else { throw GateError.denied }
        var direct: DirectMTLSChannel?
        #if SESSION_TEST
        if fixtureHTTP == nil { direct = try resolvedDirectChannel() }
        #else
        direct = try resolvedDirectChannel()
        #endif
        do {
            var token = try await accessToken(direct: direct)
            for attempt in 0..<2 {
                do {
                    let bytes: Data
                    if let direct {
                        bytes = try await direct.callMethod(method, path: path, body: body, bearer: token)
                    } else {
                        #if SESSION_TEST
                        guard let fixtureHTTP,
                              DirectMTLSChannel.isAllowed(method: method, path: path, body: body, bearer: token) else {
                            throw GateError.unavailable
                        }
                        bytes = try await fixtureHTTP(path, body, token, "")
                        #else
                        throw GateError.unavailable
                        #endif
                    }
                    recordDiagnostic("\(stage).ok")
                    return bytes
                } catch GateError.denied where attempt == 0 && canAttemptSilentRefresh() {
                    recordDiagnostic("\(stage).401_retry")
                    token = try await accessToken(direct: direct, forceRefresh: true, replacing: token)
                }
            }
            throw GateError.denied
        } catch let conflict as CloudSyncTransportError {
            recordDiagnostic("\(stage).conflict")
            throw conflict
        } catch {
            // Never reset the shared mTLS channel here: a background sync failure must not tear down a live chat stream.
            recordDiagnostic("\(stage).\(Self.errorCode(error))")
            throw error
        }
    }
    func setArchived(_ id:String,_ archived:Bool) async throws {
        timeout(35)
        defer {deadline?.cancel()}
        do {
            let ws=try await open()
            let result:Object
            if authority {
                let state=try await privateRead("/api/sessions/"+id+"/mutation-snapshot")
                guard state["exists"] as? Bool == true,state["session_id"] as? String == id,
                      let revision=state["runtime_revision"] as? Int,revision>=0 else {throw GateError.invalid}
                result=try await request(ws,"session.mutate",["session_id":id,"request_id":UUID().uuidString,
                    "expected_revision":revision,"operation":"archive","payload":["archived":archived]])
                guard result["operation"] as? String=="archive",result["session_id"] as? String==id else {throw GateError.invalid}
            } else {
                result=try await request(ws,"session.archive",["session_id":id,"archived":archived])
            }
            guard result["archived"] as? Bool==archived else {throw GateError.invalid}
            if archived {
                openings[id]=nil
                if selected==id {try newChat()}
            }
        } catch {close();throw error}
    }
    private func open() async throws -> ChatSocket {
        if let socket {
            if socket.running { return socket }
            close()
        }
        let ws=try await dial()
        socket = ws
        while true {
            let f = try await read(ws)
            guard let event = f["params"] as? Object, event["type"] as? String == "gateway.ready" else { continue }
            authority = (event["payload"] as? Object)?["session_authority"] as? Bool == true
            break
        }
        lastSocketActivity = ContinuousClock().now
        return ws
    }
    private func request(_ ws:ChatSocket,_ method:String,_ params:Object) async throws -> Object {
        let id=try await rpc(ws,method,params)
        while true {
            let f=try await read(ws)
            guard f["id"] as? Int == id else {continue}
            guard let result=f["result"] as? Object else {throw GateError.invalid}
            return result
        }
    }
    private func attach(_ ws:ChatSocket,stored:String?) async throws -> Transcript {
        var params:Object=authority ? ["source":"gui"] : ["cols":96,"source":"desktop"]
        if let stored {
            params["session_id"]=stored
            if authority {params["display_projection"]=true}
            else {params["inline_images"]=false}
        }
        let data=try await request(ws,stored == nil ? "session.create":"session.resume",params)
        var snapshot=try? Transcript(data,requested:stored)
        if let stored,authority,snapshot?.lines.isEmpty != false {
            let page=try await request(ws,"session.transcript",["session_id":stored,"limit":100,"order":"latest","inline_images":false])
            guard page["session_id"] as? String==stored,let rows=page["rows"] as? [Object] else {throw GateError.invalid}
            var filled=data
            filled["display_messages"]=rows
            filled["messages_omitted"]=false
            snapshot=try Transcript(filled,requested:stored)
        }
        guard let snapshot else {throw GateError.invalid}
        if stored != nil && !snapshot.running && snapshot.lines.isEmpty && (data["message_count"] as? Int ?? 0)>0 {throw GateError.invalid}
        if snapshot.stored != selected { try select(snapshot.stored) }
        if let opening=Conversation.clean(snapshot.lines.first(where:{$0.mine})?.text) {
            openings[snapshot.stored]=opening
        }
        sessionID=snapshot.runtime
        running=snapshot.running
        return snapshot
    }
    private func timeout(_ seconds:Int) {
        deadline?.cancel()
        deadline=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(seconds))} catch {return}
            self?.close()
        }
    }
    private func isSocketIdle(now: ContinuousClock.Instant = ContinuousClock().now) -> Bool {
        guard let last = lastSocketActivity else { return true }
        return last.duration(to: now) > idleProbeThreshold
    }
    private func fetchActiveList() async throws -> [Conversation] {
        let ws=try await open()
        let params:Object=authority ? ["scope":"stored","limit":100,"picker":true] : ["limit":100]
        var rows=try Conversation.list(await request(ws,"session.list",params))
        if authority {
            // An attached conversation can disappear from stored until its last viewer closes.
            let live=try Conversation.list(await request(ws,"session.list",["scope":"live","limit":100,"picker":true]))
            var seen=Set<String>()
            rows=(live+rows).filter {seen.insert($0.id).inserted}
                .sorted {($0.date ?? .distantPast) > ($1.date ?? .distantPast)}
            rows=Array(rows.prefix(100))
        }
        var remaining=8
        for index in rows.indices where rows[index].opening==nil {
            try Task.checkCancellation()
            let id=rows[index].id
            rows[index].opening=openings[id]
            guard authority,remaining>0,rows[index].title==nil,rows[index].opening==nil else {continue}
            remaining-=1
            // Read only the opening rows. Never resume a conversation just to label it.
            guard let result=try? await request(ws,"session.transcript",["session_id":id,"order":"oldest","limit":3,"inline_images":false]),
                  let messages=result["rows"] as? [Object] else {break}
            let first=messages.first{$0["role"] as? String=="user"}
            rows[index].opening=Conversation.clean(first?["text"]) ?? Conversation.clean(first?["content"])
        }
        return rows
    }
    func list(archived:Bool=false) async throws -> [Conversation] {
        try Task.checkCancellation()
        if archived {return try await Conversation.list(privateRead("/api/ultron-trash"),archived:true)}
        timeout(30)
        defer {deadline?.cancel()}
        let reused = (socket != nil)
        do {
            return try await fetchActiveList()
        } catch {
            close()
            try Task.checkCancellation()
            if reused, case GateError.unavailable = error {
                recordDiagnostic("list.retry")
                timeout(30)
                do { return try await fetchActiveList() }
                catch {
                    close()
                    try Task.checkCancellation()
                    recordDiagnostic("list.\(Self.errorCode(error))")
                    throw error
                }
            }
            recordDiagnostic("list.\(Self.errorCode(error))")
            throw error
        }
    }
    func resume(_ id:String) async throws -> Transcript {
        try Task.checkCancellation()
        let reuseUnattached = (sessionID == nil && socket?.running == true)
        if !reuseUnattached {
            close()
        }
        timeout(35)
        defer {deadline?.cancel()}
        do {
            return try await attach(open(),stored:id)
        } catch {
            close()
            try Task.checkCancellation()
            if reuseUnattached, case GateError.unavailable = error {
                recordDiagnostic("resume.retry")
                do {return try await attach(open(),stored:id)}
                catch {
                    close()
                    try Task.checkCancellation()
                    recordDiagnostic("resume.\(Self.errorCode(error))")
                    throw error
                }
            }
            recordDiagnostic("resume.\(Self.errorCode(error))")
            throw error
        }
    }
    private func prepareSocketForTurn() async throws -> ChatSocket {
        if let existing = socket {
            if !existing.running {
                recordDiagnostic("turn.dead_reopen")
                close()
            } else if isSocketIdle() {
                // Non-mutating health check before prompt.submit with a tight deadline.
                timeout(4)
                do {
                    let params: Object = authority ? ["scope": "stored", "limit": 1, "picker": true] : ["limit": 1]
                    _ = try Conversation.list(await request(existing, "session.list", params))
                    timeout(120)
                } catch {
                    recordDiagnostic("turn.idle_reopen")
                    close()
                    timeout(120)
                }
            }
        }
        let reusedUnattached = (socket != nil && sessionID == nil)
        var ws = try await open()
        if sessionID == nil {
            do {
                _ = try await attach(ws, stored: selected)
            } catch GateError.unavailable where reusedUnattached {
                recordDiagnostic("turn.attach_retry")
                close()
                ws = try await open()
                _ = try await attach(ws, stored: selected)
            }
        }
        return ws
    }
    func turn(
        _ text: String,
        update: (String) -> Void,
        onActivity: ((ActivityStep) -> Void)? = nil,
        onApproval: ((ApprovalNotice) -> Void)? = nil
    ) async throws {
        deltaCount = 0
        timeout(120)
        defer {deadline?.cancel()}
        do {
            let ws = try await prepareSocketForTurn()
            guard !running else {throw GateError.unavailable}
            guard let sid = sessionID else { throw GateError.invalid }
            var params:Object = ["session_id":sid,"text":text]
            if authority { params["submission_id"] = UUID().uuidString.lowercased() }
            if let key=selected,openings[key]==nil,let summary=Conversation.clean(text) {openings[key]=summary}
            streaming=true
            defer {clearGrace();streaming=false}
            // Point of no return: never retry after prompt.submit has been written.
            let id = try await rpc(ws,"prompt.submit",params)
            var answer = ""
            var tracker = ActivityTracker()
            while true {
                let f = try await read(ws)
                if f["id"] as? Int == id && f["error"] != nil { throw GateError.invalid }
                guard f["method"] as? String == "event",let e = f["params"] as? Object,e["session_id"] as? String == sid else { continue }
                let payload = e["payload"] as? Object
                let fragment = payload?["text"] as? String ?? ""
                let eventType = e["type"] as? String ?? ""
                switch eventType {
                case "message.delta":
                    guard !fragment.isEmpty else { continue }
                    clearGrace()
                    deltaCount += 1
                    answer += fragment
                    update(answer)
                    await Task.yield()
                case "message.complete":
                    guard payload?["error"] == nil || payload?["error"] is NSNull else { throw GateError.invalid }
                    guard !fragment.isEmpty || !answer.isEmpty else { throw GateError.invalid }
                    update(fragment.isEmpty ? answer : fragment)
                    recordDiagnostic("turn.ok")
                    return
                case "approval.request", "clarify.request":
                    if let onApproval {
                        let kind: ApprovalNotice.Kind = (eventType == "clarify.request") ? .clarify : .approval
                        onApproval(Self.parseApprovalNotice(kind: kind, payload: payload))
                    }
                    throw GateError.cancelled
                case "error": throw GateError.invalid
                default:
                    if let step = tracker.consume(type: eventType, event: e, payload: payload) {
                        clearGrace()
                        if let onActivity {
                            onActivity(step)
                            await Task.yield()
                        }
                    }
                }
            }
        } catch {
            recordDiagnostic("turn.\(Self.errorCode(error))")
            close()
            throw error
        }
    }

    private static let redactionPatterns: [NSRegularExpression] = [
        #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"#,
        #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----"#,
        #"(?i)\bBearer\s+[A-Za-z0-9\-._~+/]+=*"#,
        #"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"#,
        #"\b(?:sk-[A-Za-z0-9_-]{16,}|gh[pou]_[A-Za-z0-9]{20,}|tskey-[A-Za-z0-9_-]{12,}|AIza[A-Za-z0-9_-]{20,}|xox[baprs]-[A-Za-z0-9-]{16,})\b"#,
        #"(?i)\b(?:api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|secret[_-]?key|password|passwd|authorization|cookie)\s*[:=]\s*\S+"#
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static func sanitizeDisplayText(_ value: Any?, limit: Int) -> String? {
        guard let raw = value as? String, limit > 0 else { return nil }
        var text = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        for regex in redactionPatterns {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "[已隐藏]")
        }
        text = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !text.isEmpty, text != "[已隐藏]" else { return nil }
        if text.count > limit {
            return limit > 1 ? String(text.prefix(limit - 1)) + "…" : String(text.prefix(limit))
        }
        return text
    }

    private static func extractNestedLabel(_ value: Any?, limit: Int) -> String? {
        if let text = sanitizeDisplayText(value, limit: limit) { return text }
        guard let nested = value as? Object else { return nil }
        for key in ["label", "title", "name"] {
            if let text = sanitizeDisplayText(nested[key], limit: limit) { return text }
        }
        return nil
    }

    private static func parseApprovalNotice(kind: ApprovalNotice.Kind, payload: Object?) -> ApprovalNotice {
        let titleCandidates: [String?] = [
            sanitizeDisplayText(payload?["title"], limit: 240),
            sanitizeDisplayText(payload?["action"], limit: 240),
            extractNestedLabel(payload?["tool"], limit: 240),
            sanitizeDisplayText(payload?["summary"], limit: 240),
            sanitizeDisplayText(payload?["prompt"], limit: 240),
            sanitizeDisplayText(payload?["message"], limit: 240)
        ]
        let fallbackTitle = (kind == .clarify) ? "需要补充说明" : "需要确认操作"
        let title = titleCandidates.compactMap { $0 }.first ?? fallbackTitle

        let detailCandidates: [String?] = [
            sanitizeDisplayText(payload?["summary"], limit: 240),
            sanitizeDisplayText(payload?["prompt"], limit: 240),
            sanitizeDisplayText(payload?["message"], limit: 240),
            sanitizeDisplayText(payload?["action"], limit: 240),
            extractNestedLabel(payload?["tool"], limit: 240),
            sanitizeDisplayText(payload?["title"], limit: 240)
        ]
        let detail = detailCandidates.compactMap { $0 }.first {
            $0.caseInsensitiveCompare(title) != .orderedSame
        }
        return ApprovalNotice(kind: kind, title: title, detail: detail, timestamp: Date())
    }

    @MainActor private struct ActivityTracker {
        private struct RunningEntry {
            let id: String
            var title: String
            var keys: Set<String>
        }

        private static let excludedTokens = [
            "thinking", "reasoning", "thought", "scratchpad", "chain_of_thought", "internal"
        ]
        private static let excludedLabels: Set<String> = [
            "thinking", "thinking...", "thinking…",
            "reasoning", "reasoning...", "reasoning…",
            "thought", "internal_thought", "chain_of_thought", "scratchpad"
        ]
        private static let doneStatusWords: Set<String> = [
            "done", "complete", "completed", "finish", "finished", "success", "succeeded", "ok"
        ]
        private static let failedStatusWords: Set<String> = [
            "error", "fail", "failed", "failure", "cancelled", "canceled", "timeout", "denied"
        ]
        private static let runningStatusWords: Set<String> = [
            "running", "started", "start", "in_progress", "pending", "working", "executing"
        ]
        private static let bareStateWords: Set<String> = doneStatusWords
            .union(failedStatusWords)
            .union(runningStatusWords)

        private var titlesByID: [String: String] = [:]
        private var prettyTitleIDs: Set<String> = []
        private var runningEntries: [RunningEntry] = []
        private var nextSequence = 0

        mutating func consume(type rawType: String, event: Object, payload: Object?) -> ActivityStep? {
            let type = rawType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !type.isEmpty, !Self.isExcludedEventType(type) else { return nil }
            guard let baseState = Self.baseState(for: type) else { return nil }
            guard !Self.isExcludedPayload(payload) else { return nil }

            let state = Self.resolvedState(base: baseState, payload: payload)
            let isStatusEvent = ["status", "progress", "agent.status", "agent.progress"].contains(type)
            let explicitID = Self.extractID(event: event, payload: payload)
            let parsed = Self.extractTitleInfo(payload: payload, allowMessageFallback: isStatusEvent)

            if let candidate = parsed.title, Self.isExcludedLabel(candidate) { return nil }
            if parsed.keys.contains(where: { Self.isExcludedLabel($0) }) { return nil }

            let id: String
            let title: String

            if let explicitID {
                id = explicitID
                if let pretty = parsed.prettyTitle {
                    title = pretty
                    titlesByID[id] = pretty
                    prettyTitleIDs.insert(id)
                } else if prettyTitleIDs.contains(id), let existing = titlesByID[id] {
                    title = existing
                } else if let raw = parsed.title {
                    title = raw
                    titlesByID[id] = raw
                } else if let existing = titlesByID[id] {
                    title = existing
                } else {
                    return nil
                }
                if state == .running {
                    upsertRunning(id: id, title: title, keys: parsed.keys)
                } else {
                    runningEntries.removeAll { $0.id == id }
                }
            } else if state == .running {
                guard let rawTitle = parsed.title else { return nil }
                if isStatusEvent, let idx = matchRunningIndex(keys: parsed.keys) {
                    id = runningEntries[idx].id
                    title = parsed.prettyTitle ?? runningEntries[idx].title
                    runningEntries[idx].title = title
                    runningEntries[idx].keys.formUnion(parsed.keys)
                    titlesByID[id] = title
                } else {
                    nextSequence += 1
                    id = "step-\(nextSequence)"
                    title = rawTitle
                    titlesByID[id] = title
                    if parsed.prettyTitle != nil { prettyTitleIDs.insert(id) }
                    upsertRunning(id: id, title: title, keys: parsed.keys)
                }
            } else {
                if let idx = matchRunningIndex(keys: parsed.keys) {
                    let matched = runningEntries.remove(at: idx)
                    id = matched.id
                    title = parsed.prettyTitle ?? matched.title
                    titlesByID[id] = title
                    if parsed.prettyTitle != nil { prettyTitleIDs.insert(id) }
                } else if let rawTitle = parsed.title {
                    nextSequence += 1
                    id = "step-\(nextSequence)"
                    title = rawTitle
                    titlesByID[id] = title
                    if parsed.prettyTitle != nil { prettyTitleIDs.insert(id) }
                } else if let latest = runningEntries.popLast() {
                    id = latest.id
                    title = latest.title
                } else {
                    return nil
                }
            }

            let detail = Self.extractDetail(payload: payload, title: title, state: state)
            return ActivityStep(id: id, title: title, detail: detail, state: state, timestamp: Date())
        }

        private mutating func upsertRunning(id: String, title: String, keys: Set<String>) {
            var mergedKeys = keys
            mergedKeys.insert(title.lowercased())
            if let idx = runningEntries.firstIndex(where: { $0.id == id }) {
                runningEntries[idx].title = title
                runningEntries[idx].keys.formUnion(mergedKeys)
            } else {
                runningEntries.append(RunningEntry(id: id, title: title, keys: mergedKeys))
            }
        }

        private func matchRunningIndex(keys: Set<String>) -> Int? {
            guard !keys.isEmpty else { return nil }
            return runningEntries.lastIndex { !$0.keys.isDisjoint(with: keys) }
        }

        private static func isExcludedEventType(_ type: String) -> Bool {
            excludedTokens.contains { type.contains($0) }
        }

        private static func isExcludedPayload(_ payload: Object?) -> Bool {
            guard let payload else { return false }
            for key in ["kind", "type", "phase", "stage", "category", "role"] {
                if let value = payload[key] as? String {
                    let lower = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if excludedTokens.contains(where: { lower.contains($0) }) {
                        return true
                    }
                }
            }
            return false
        }

        private static func isExcludedLabel(_ label: String) -> Bool {
            let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return excludedLabels.contains(lower)
        }

        private static func baseState(for type: String) -> ActivityStep.State? {
            switch type {
            case "tool.start", "tool.call", "tool.use", "tool.started", "tool.invoke", "tool.running", "tool.progress",
                 "tool_call", "tool_call.start",
                 "step.start", "step.started", "step.progress",
                 "status", "progress", "agent.status", "agent.progress",
                 "task.start", "task.progress":
                return .running
            case "tool.end", "tool.result", "tool.complete", "tool.completed", "tool.done", "tool.finish", "tool.finished",
                 "tool_call.end", "tool_call.result", "tool_call.complete",
                 "step.end", "step.complete", "step.completed", "step.done",
                 "task.complete", "task.done":
                return .done
            case "tool.error", "tool.fail", "tool.failed",
                 "tool_call.error", "tool_call.failed",
                 "step.error", "step.failed",
                 "task.error", "task.failed":
                return .failed
            default:
                return nil
            }
        }

        private static func boolValue(_ value: Any?) -> Bool? {
            if let num = value as? NSNumber, CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue
            }
            return nil
        }

        private static func resolvedState(base: ActivityStep.State, payload: Object?) -> ActivityStep.State {
            guard let payload else { return base }
            if boolValue(payload["is_error"]) == true || boolValue(payload["ok"]) == false || boolValue(payload["success"]) == false {
                return .failed
            }
            if let err = payload["error"], !(err is NSNull) {
                if let num = err as? NSNumber {
                    if CFGetTypeID(num) == CFBooleanGetTypeID() {
                        if num.boolValue { return .failed }
                    } else if num.intValue != 0 {
                        return .failed
                    }
                } else if let s = err as? String {
                    if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .failed }
                } else if let obj = err as? Object {
                    if !obj.isEmpty { return .failed }
                } else {
                    return .failed
                }
            }
            for key in ["state", "status"] {
                if let raw = payload[key] as? String {
                    let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if failedStatusWords.contains(lower) { return .failed }
                    if base == .running && doneStatusWords.contains(lower) { return .done }
                }
            }
            if base == .running && (boolValue(payload["done"]) == true || boolValue(payload["completed"]) == true) {
                return .done
            }
            return base
        }

        private static func cleanID(_ value: Any?) -> String? {
            if let s = value as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed.count <= 120 else { return nil }
                return trimmed
            }
            if let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
                return num.stringValue
            }
            return nil
        }

        private static func extractID(event: Object, payload: Object?) -> String? {
            if let payload {
                for key in ["call_id", "tool_call_id", "step_id", "task_id", "id"] {
                    if let id = cleanID(payload[key]) { return id }
                }
            }
            for key in ["call_id", "tool_call_id", "step_id", "task_id"] {
                if let id = cleanID(event[key]) { return id }
            }
            return nil
        }

        private static func extractTitleInfo(
            payload: Object?,
            allowMessageFallback: Bool
        ) -> (prettyTitle: String?, title: String?, keys: Set<String>) {
            guard let payload else { return (nil, nil, []) }
            let pretty = [
                Gateway.sanitizeDisplayText(payload["label"], limit: 80),
                Gateway.sanitizeDisplayText(payload["title"], limit: 80)
            ].compactMap { $0 }.first

            let toolNames = [
                Gateway.sanitizeDisplayText(payload["tool_name"], limit: 80),
                Gateway.extractNestedLabel(payload["tool"], limit: 80),
                Gateway.sanitizeDisplayText(payload["name"], limit: 80),
                Gateway.sanitizeDisplayText(payload["step_name"], limit: 80),
                Gateway.extractNestedLabel(payload["step"], limit: 80),
                Gateway.sanitizeDisplayText(payload["action"], limit: 80)
            ].compactMap { $0 }

            let statusFallback: String? = {
                guard let status = Gateway.sanitizeDisplayText(payload["status"], limit: 80) else { return nil }
                return bareStateWords.contains(status.lowercased()) ? nil : status
            }()

            let messageFallback: String? = allowMessageFallback ? [
                Gateway.sanitizeDisplayText(payload["summary"], limit: 80),
                Gateway.sanitizeDisplayText(payload["message"], limit: 80)
            ].compactMap { $0 }.first : nil

            let resolved = pretty ?? toolNames.first ?? statusFallback ?? messageFallback
            var keys = Set<String>()
            if let pretty { keys.insert(pretty.lowercased()) }
            for name in toolNames { keys.insert(name.lowercased()) }
            if let resolved { keys.insert(resolved.lowercased()) }
            return (pretty, resolved, keys)
        }

        private static func extractDetail(
            payload: Object?,
            title: String,
            state: ActivityStep.State
        ) -> String? {
            guard let payload else { return nil }
            var candidates: [String?] = [
                Gateway.sanitizeDisplayText(payload["summary"], limit: 120),
                Gateway.sanitizeDisplayText(payload["detail"], limit: 120),
                Gateway.sanitizeDisplayText(payload["description"], limit: 120),
                Gateway.sanitizeDisplayText(payload["message"], limit: 120),
                Gateway.sanitizeDisplayText(payload["subtitle"], limit: 120),
                Gateway.sanitizeDisplayText(payload["display"], limit: 120)
            ]
            if state == .failed {
                candidates.append(Gateway.sanitizeDisplayText(payload["error_message"], limit: 120))
                if let errStr = Gateway.sanitizeDisplayText(payload["error"], limit: 120) {
                    candidates.append(errStr)
                } else if let errObj = payload["error"] as? Object {
                    candidates.append(Gateway.sanitizeDisplayText(errObj["message"], limit: 120))
                }
            }
            for candidate in candidates.compactMap({ $0 }) {
                if candidate.caseInsensitiveCompare(title) == .orderedSame { continue }
                if bareStateWords.contains(candidate.lowercased()) { continue }
                if isExcludedLabel(candidate) { continue }
                return candidate
            }
            return nil
        }
    }
}
