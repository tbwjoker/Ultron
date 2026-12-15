import Foundation
import CoreGraphics
import Security
import CryptoKit

// MARK: - HTTPS + mTLS Direct Transport (Pure Foundation + Security + CryptoKit)

struct MTLSIdentitySummary: Equatable, Codable, Sendable {
    let commonName: String
    let sha256Prefix: String
    let expiresAt: Date?
    let installedAt: Date
}

struct MTLSConfiguration: Equatable, Codable, Sendable {
    var endpoint: String
    var serverCertSHA256Pin: String
    var requireClientCertificate: Bool

    static let `default` = MTLSConfiguration(
        endpoint: "",
        serverCertSHA256Pin: "",
        requireClientCertificate: true
    )

    init(
        endpoint: String = "",
        serverCertSHA256Pin: String = "",
        requireClientCertificate: Bool = true
    ) {
        self.endpoint = endpoint
        self.serverCertSHA256Pin = serverCertSHA256Pin
        self.requireClientCertificate = requireClientCertificate
    }

    private enum CodingKeys: String, CodingKey {
        case endpoint
        case serverCertSHA256Pin
        case requireClientCertificate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.endpoint = try container.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
        self.serverCertSHA256Pin = try container.decodeIfPresent(String.self, forKey: .serverCertSHA256Pin) ?? ""
        self.requireClientCertificate = try container.decodeIfPresent(Bool.self, forKey: .requireClientCertificate) ?? true
    }
}

enum MTLSConfigStore {
    private static let storageKey = "app.zhaoxi.ultron.mtls.config.v1"

    private final class ConfigCache: @unchecked Sendable {
        private let lock = NSLock()
        private var loaded = false
        private var value: MTLSConfiguration = .default

        func get() -> MTLSConfiguration? {
            lock.lock()
            defer { lock.unlock() }
            return loaded ? value : nil
        }

        func set(_ config: MTLSConfiguration) {
            lock.lock()
            loaded = true
            value = config
            lock.unlock()
        }

        func invalidate() {
            lock.lock()
            loaded = false
            value = .default
            lock.unlock()
        }
    }

    private static let cache = ConfigCache()

    #if SESSION_TEST
    static var defaults: UserDefaults = .standard {
        didSet { cache.invalidate() }
    }
    #else
    private static var defaults: UserDefaults { .standard }
    #endif

    /// Strictly validates `https://<host>[:port]`. Rejects `http://`, empty host, userinfo, path, query, or fragment.
    static func normalizedEndpoint(_ raw: String) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace }),
              !trimmed.contains("?"),
              !trimmed.contains("#"),
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.percentEncodedQuery == nil,
              components.fragment == nil,
              components.percentEncodedFragment == nil,
              components.path.isEmpty else {
            return nil
        }
        if let port = components.port, !(1...65535).contains(port) {
            return nil
        }
        var canonical = URLComponents()
        canonical.scheme = "https"
        canonical.host = host.lowercased()
        canonical.port = components.port
        return canonical.url
    }

    /// Empty string means strict system CA verification (returns `""`).
    /// Non-empty input strips whitespace and `:` and requires exactly 64 hex chars (lowercased).
    static func normalizedServerPin(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return ""
        }
        let cleaned = trimmed.filter { !$0.isWhitespace && $0 != ":" }.lowercased()
        guard cleaned.count == 64,
              cleaned.unicodeScalars.allSatisfy({
                  ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 102)
              }) else {
            return nil
        }
        return cleaned
    }

    static func load() -> MTLSConfiguration {
        if let cached = cache.get() {
            return cached
        }
        let resolved: MTLSConfiguration
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(MTLSConfiguration.self, from: data) {
            resolved = decoded
        } else {
            resolved = .default
        }
        cache.set(resolved)
        return resolved
    }

    static func save(_ config: MTLSConfiguration) {
        var sanitized = config
        if let normalizedURL = normalizedEndpoint(config.endpoint) {
            sanitized.endpoint = normalizedURL.absoluteString
        } else {
            sanitized.endpoint = config.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let normalizedPin = normalizedServerPin(config.serverCertSHA256Pin) {
            sanitized.serverCertSHA256Pin = normalizedPin
        } else {
            sanitized.serverCertSHA256Pin = config.serverCertSHA256Pin.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let data = try? JSONEncoder().encode(sanitized) {
            defaults.set(data, forKey: storageKey)
        }
        cache.set(sanitized)
    }

    static var defaultEndpointHint: String? {
        guard Site.current.isConfigured else { return nil }
        return Site.current.root
    }
}

enum MTLSIdentityVault {
    static let service = "app.zhaoxi.personal.mtls"
    private static let chainLabel = "app.zhaoxi.personal.mtls.chain"
    private static let summaryStorageKey = "app.zhaoxi.ultron.mtls.identity.summary.v1"

    private final class IdentityCache: @unchecked Sendable {
        private let lock = NSLock()
        private var identityLoaded = false
        private var cachedIdentity: (identity: SecIdentity, chain: [SecCertificate])?
        private var summaryLoaded = false
        private var cachedSummary: MTLSIdentitySummary?
        private var generation: UInt64 = 0

        func getIdentity() -> (hit: Bool, value: (identity: SecIdentity, chain: [SecCertificate])?) {
            lock.lock()
            defer { lock.unlock() }
            return (identityLoaded, cachedIdentity)
        }

        func setIdentity(
            _ value: (identity: SecIdentity, chain: [SecCertificate])?,
            summary: MTLSIdentitySummary? = nil,
            updateSummary: Bool = false,
            bumpGeneration: Bool = false
        ) {
            lock.lock()
            identityLoaded = true
            cachedIdentity = value
            if updateSummary {
                summaryLoaded = true
                cachedSummary = summary
            }
            if bumpGeneration {
                generation &+= 1
            }
            lock.unlock()
        }

        func getSummary() -> (hit: Bool, value: MTLSIdentitySummary?) {
            lock.lock()
            defer { lock.unlock() }
            return (summaryLoaded, cachedSummary)
        }

        func setSummary(_ value: MTLSIdentitySummary?) {
            lock.lock()
            summaryLoaded = true
            cachedSummary = value
            lock.unlock()
        }

        func invalidate() {
            lock.lock()
            identityLoaded = false
            cachedIdentity = nil
            summaryLoaded = false
            cachedSummary = nil
            generation &+= 1
            lock.unlock()
        }

        var currentGeneration: UInt64 {
            lock.lock()
            defer { lock.unlock() }
            return generation
        }
    }

    private static let cache = IdentityCache()

    /// Monotonically incremented whenever the installed mTLS identity is imported, removed, or invalidated.
    static var identityGeneration: UInt64 {
        cache.currentGeneration
    }

    static func invalidateCache() {
        cache.invalidate()
    }

    #if SESSION_TEST
    static var defaults: UserDefaults = .standard {
        didSet { cache.invalidate() }
    }
    static var testIdentityProvider: (() -> (identity: SecIdentity, chain: [SecCertificate])?)? = nil {
        didSet { cache.invalidate() }
    }
    #else
    private static var defaults: UserDefaults { .standard }
    #endif

    private static var tagData: Data { Data(service.utf8) }

    /// Imports a PKCS#12 (.p12/.pfx) bundle into the dedicated Data Protection Keychain (`app.zhaoxi.personal.mtls`).
    /// Raw PKCS#12 bytes and passphrase are never written to disk or UserDefaults.
    static func importPKCS12(_ data: Data, passphrase: String) throws -> MTLSIdentitySummary {
        guard !data.isEmpty else { throw GateError.invalid }
        var rawItems: CFArray?
        let options: [String: Any] = [kSecImportExportPassphrase as String: passphrase]
        let status = SecPKCS12Import(data as CFData, options as CFDictionary, &rawItems)
        guard status == errSecSuccess,
              let items = rawItems as? [[String: Any]],
              let match = items.first(where: { $0[kSecImportItemIdentity as String] != nil }),
              let identityRef = match[kSecImportItemIdentity as String] else {
            throw GateError.invalid
        }
        let identity = identityRef as! SecIdentity

        var leafRef: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &leafRef) == errSecSuccess, let leaf = leafRef else {
            throw GateError.invalid
        }
        var keyRef: SecKey?
        guard SecIdentityCopyPrivateKey(identity, &keyRef) == errSecSuccess, let privateKey = keyRef else {
            throw GateError.invalid
        }

        let leafDER = SecCertificateCopyData(leaf) as Data
        let rawChain = (match[kSecImportItemCertChain as String] as? [SecCertificate]) ?? []
        let intermediates = rawChain.filter { (SecCertificateCopyData($0) as Data) != leafDER }

        _ = remove()

        let baseIdentityAdd: [String: Any] = [
            kSecValueRef as String: identity,
            kSecAttrLabel as String: service,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var addStatus = SecItemAdd(baseIdentityAdd as CFDictionary, nil)
        if addStatus != errSecSuccess && addStatus != errSecDuplicateItem {
            // Fallback for platforms that require storing private key and certificate items individually.
            let keyRecord: [String: Any] = [
                kSecClass as String: kSecClassKey,
                kSecValueRef as String: privateKey,
                kSecAttrLabel as String: service,
                kSecAttrApplicationTag as String: tagData,
                kSecUseDataProtectionKeychain as String: true,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let certRecord: [String: Any] = [
                kSecClass as String: kSecClassCertificate,
                kSecValueRef as String: leaf,
                kSecAttrLabel as String: service,
                kSecUseDataProtectionKeychain as String: true,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let keyStatus = SecItemAdd(keyRecord as CFDictionary, nil)
            let certStatus = SecItemAdd(certRecord as CFDictionary, nil)
            guard (keyStatus == errSecSuccess || keyStatus == errSecDuplicateItem),
                  (certStatus == errSecSuccess || certStatus == errSecDuplicateItem) else {
                _ = remove()
                throw GateError.unavailable
            }
            addStatus = errSecSuccess
        }
        guard addStatus == errSecSuccess || addStatus == errSecDuplicateItem else {
            _ = remove()
            throw GateError.unavailable
        }

        for cert in intermediates {
            let chainRecord: [String: Any] = [
                kSecClass as String: kSecClassCertificate,
                kSecValueRef as String: cert,
                kSecAttrLabel as String: chainLabel,
                kSecUseDataProtectionKeychain as String: true,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            ]
            let chainStatus = SecItemAdd(chainRecord as CFDictionary, nil)
            if chainStatus != errSecSuccess && chainStatus != errSecDuplicateItem {
                _ = remove()
                throw GateError.unavailable
            }
        }

        let verified = loadIdentityFromKeychain()
        guard verified.status == errSecSuccess, let loaded = verified.value else {
            _ = remove()
            throw GateError.unavailable
        }

        let summary = buildSummary(from: leaf, installedAt: Date())
        saveSummary(summary)
        cache.setIdentity(loaded, summary: summary, updateSummary: true, bumpGeneration: true)
        return summary
    }

    private static func loadIdentityFromKeychain() -> (status: OSStatus, value: (identity: SecIdentity, chain: [SecCertificate])?) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecAttrLabel as String: service,
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let result else {
            return (status, nil)
        }
        let identity = result as! SecIdentity

        let chainQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: chainLabel,
            kSecUseDataProtectionKeychain as String: true,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var chainResult: CFTypeRef?
        let chain: [SecCertificate]
        if SecItemCopyMatching(chainQuery as CFDictionary, &chainResult) == errSecSuccess,
           let certs = chainResult as? [SecCertificate] {
            chain = certs
        } else {
            chain = []
        }
        return (errSecSuccess, (identity, chain))
    }

    static func loadIdentity() -> (identity: SecIdentity, chain: [SecCertificate])? {
        #if SESSION_TEST
        if let provider = testIdentityProvider {
            return provider()
        }
        #endif
        let cached = cache.getIdentity()
        if cached.hit {
            return cached.value
        }
        let fetched = loadIdentityFromKeychain()
        if fetched.status == errSecSuccess || fetched.status == errSecItemNotFound {
            cache.setIdentity(fetched.value, bumpGeneration: false)
        }
        return fetched.value
    }

    static func hasIdentity() -> Bool {
        loadIdentity() != nil
    }

    static func summary() -> MTLSIdentitySummary? {
        #if SESSION_TEST
        if testIdentityProvider != nil {
            guard let loaded = loadIdentity() else { return nil }
            if let data = defaults.data(forKey: summaryStorageKey),
               let cached = try? JSONDecoder().decode(MTLSIdentitySummary.self, from: data) {
                return cached
            }
            var leafRef: SecCertificate?
            guard SecIdentityCopyCertificate(loaded.identity, &leafRef) == errSecSuccess, let leaf = leafRef else {
                return nil
            }
            let rebuilt = buildSummary(from: leaf, installedAt: Date())
            saveSummary(rebuilt)
            return rebuilt
        }
        #endif
        let cachedSummary = cache.getSummary()
        if cachedSummary.hit {
            return cachedSummary.value
        }
        guard let loaded = loadIdentity() else {
            if cache.getIdentity().hit {
                cache.setSummary(nil)
            }
            return nil
        }
        if let data = defaults.data(forKey: summaryStorageKey),
           let decoded = try? JSONDecoder().decode(MTLSIdentitySummary.self, from: data) {
            cache.setSummary(decoded)
            return decoded
        }
        var leafRef: SecCertificate?
        guard SecIdentityCopyCertificate(loaded.identity, &leafRef) == errSecSuccess, let leaf = leafRef else {
            return nil
        }
        let rebuilt = buildSummary(from: leaf, installedAt: Date())
        saveSummary(rebuilt)
        cache.setSummary(rebuilt)
        return rebuilt
    }

    static func remove() -> Bool {
        defaults.removeObject(forKey: summaryStorageKey)
        let queries: [[String: Any]] = [
            [
                kSecClass as String: kSecClassIdentity,
                kSecAttrLabel as String: service,
                kSecUseDataProtectionKeychain as String: true
            ],
            [
                kSecClass as String: kSecClassCertificate,
                kSecAttrLabel as String: service,
                kSecUseDataProtectionKeychain as String: true
            ],
            [
                kSecClass as String: kSecClassCertificate,
                kSecAttrLabel as String: chainLabel,
                kSecUseDataProtectionKeychain as String: true
            ],
            [
                kSecClass as String: kSecClassKey,
                kSecAttrLabel as String: service,
                kSecUseDataProtectionKeychain as String: true
            ],
            [
                kSecClass as String: kSecClassKey,
                kSecAttrApplicationTag as String: tagData,
                kSecUseDataProtectionKeychain as String: true
            ]
        ]
        var allOK = true
        for query in queries {
            let status = SecItemDelete(query as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound {
                allOK = false
            }
        }
        cache.setIdentity(nil, summary: nil, updateSummary: true, bumpGeneration: true)
        return allOK
    }

    static func sha256Hex(for der: Data) -> String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    static func formattedFingerprintPrefix(for der: Data) -> String {
        let prefix = String(sha256Hex(for: der).uppercased().prefix(16))
        var groups: [String] = []
        var idx = prefix.startIndex
        while idx < prefix.endIndex {
            let end = prefix.index(idx, offsetBy: 4, limitedBy: prefix.endIndex) ?? prefix.endIndex
            groups.append(String(prefix[idx..<end]))
            idx = end
        }
        return groups.joined(separator: ":")
    }

    static func extractCertificateNotAfter(from der: Data) -> Date? {
        let bytes = [UInt8](der)
        func readTLV(at pos: Int) -> (tag: UInt8, contentStart: Int, contentEnd: Int, nextPos: Int)? {
            guard pos + 2 <= bytes.count else { return nil }
            let tag = bytes[pos]
            let firstLen = bytes[pos + 1]
            var cursor = pos + 2
            let length: Int
            if firstLen & 0x80 == 0 {
                length = Int(firstLen)
            } else {
                let count = Int(firstLen & 0x7F)
                guard count > 0, count <= 4, cursor + count <= bytes.count else { return nil }
                var acc = 0
                for _ in 0..<count {
                    acc = (acc << 8) | Int(bytes[cursor])
                    cursor += 1
                }
                length = acc
            }
            guard length >= 0, cursor + length <= bytes.count else { return nil }
            return (tag, cursor, cursor + length, cursor + length)
        }

        guard let certSeq = readTLV(at: 0), certSeq.tag == 0x30,
              let tbsSeq = readTLV(at: certSeq.contentStart), tbsSeq.tag == 0x30 else { return nil }
        var pos = tbsSeq.contentStart
        if let version = readTLV(at: pos), version.tag == 0xA0 {
            pos = version.nextPos
        }
        guard let serial = readTLV(at: pos), serial.tag == 0x02,
              let sigAlg = readTLV(at: serial.nextPos), sigAlg.tag == 0x30,
              let issuer = readTLV(at: sigAlg.nextPos), issuer.tag == 0x30,
              let validity = readTLV(at: issuer.nextPos), validity.tag == 0x30,
              let notBefore = readTLV(at: validity.contentStart),
              let notAfter = readTLV(at: notBefore.nextPos),
              notAfter.tag == 0x17 || notAfter.tag == 0x18,
              let raw = String(bytes: bytes[notAfter.contentStart..<notAfter.contentEnd], encoding: .ascii) else {
            return nil
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss'Z'"
        if notAfter.tag == 0x17 {
            guard raw.count == 13, raw.hasSuffix("Z"), let yy = Int(raw.prefix(2)) else { return nil }
            let century = yy >= 50 ? "19" : "20"
            return formatter.date(from: century + raw)
        }
        return formatter.date(from: raw)
    }

    private static func buildSummary(from leaf: SecCertificate, installedAt: Date) -> MTLSIdentitySummary {
        let cn = (SecCertificateCopySubjectSummary(leaf) as String?)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let der = SecCertificateCopyData(leaf) as Data
        return MTLSIdentitySummary(
            commonName: (cn?.isEmpty == false ? cn! : "Client Certificate"),
            sha256Prefix: formattedFingerprintPrefix(for: der),
            expiresAt: extractCertificateNotAfter(from: der),
            installedAt: installedAt
        )
    }

    private static func saveSummary(_ summary: MTLSIdentitySummary) {
        if let encoded = try? JSONEncoder().encode(summary) {
            defaults.set(encoded, forKey: summaryStorageKey)
        }
    }
}

final class DirectWebSocket: @unchecked Sendable {
    private static let maxBufferedMessages = 512
    private static let pingInterval: Duration = .seconds(20)

    private let task: URLSessionWebSocketTask
    private let onTeardown: (() -> Void)?
    private let lock = NSLock()
    private var alive = true
    private var closedByClient = false
    private var streamEnded = false
    private var buffer: [Data] = []
    private var waiter: CheckedContinuation<Data, Error>?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?

    init(task: URLSessionWebSocketTask, onTeardown: (() -> Void)? = nil) {
        self.task = task
        self.onTeardown = onTeardown
        self.receiveTask = Task.detached(priority: .userInitiated) { [weak self] in
            await self?.runReceiveLoop()
        }
        self.pingTask = Task.detached(priority: .utility) { [weak self] in
            await self?.runPingLoop()
        }
    }

    var isAlive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return alive
    }

    func markDead() {
        let pendingWaiter: CheckedContinuation<Data, Error>?
        let rTask: Task<Void, Never>?
        let pTask: Task<Void, Never>?
        lock.lock()
        alive = false
        streamEnded = true
        pendingWaiter = waiter
        waiter = nil
        rTask = receiveTask
        pTask = pingTask
        receiveTask = nil
        pingTask = nil
        lock.unlock()

        pTask?.cancel()
        rTask?.cancel()
        task.cancel(with: .goingAway, reason: nil)
        pendingWaiter?.resume(throwing: GateError.unavailable)
        onTeardown?()
    }

    func close() {
        let pendingWaiter: CheckedContinuation<Data, Error>?
        let rTask: Task<Void, Never>?
        let pTask: Task<Void, Never>?
        lock.lock()
        alive = false
        closedByClient = true
        streamEnded = true
        buffer.removeAll()
        pendingWaiter = waiter
        waiter = nil
        rTask = receiveTask
        pTask = pingTask
        receiveTask = nil
        pingTask = nil
        lock.unlock()

        pTask?.cancel()
        rTask?.cancel()
        task.cancel(with: .normalClosure, reason: nil)
        pendingWaiter?.resume(throwing: GateError.unavailable)
        onTeardown?()
    }

    func send(_ body: String) async throws {
        guard isAlive else { throw GateError.unavailable }
        do {
            try await task.send(.string(body))
        } catch {
            markDead()
            throw GateError.unavailable
        }
    }

    func read() async throws -> Data {
        let data: Data = try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if closedByClient {
                    lock.unlock()
                    continuation.resume(throwing: GateError.unavailable)
                    return
                }
                if !buffer.isEmpty {
                    let next = buffer.removeFirst()
                    lock.unlock()
                    continuation.resume(returning: next)
                    return
                }
                if streamEnded {
                    lock.unlock()
                    continuation.resume(throwing: GateError.unavailable)
                    return
                }
                let previous = waiter
                waiter = continuation
                lock.unlock()
                previous?.resume(throwing: GateError.unavailable)
            }
        }, onCancel: {
            cancelRead()
        })
        guard data.count <= DirectMTLSChannel.maxBytes,
              (try? JSONSerialization.jsonObject(with: data)) != nil else {
            markDead()
            throw GateError.unavailable
        }
        return data
    }

    private func cancelRead() {
        let pendingWaiter: CheckedContinuation<Data, Error>?
        let rTask: Task<Void, Never>?
        let pTask: Task<Void, Never>?
        lock.lock()
        pendingWaiter = waiter
        waiter = nil
        guard pendingWaiter != nil else {
            lock.unlock()
            return
        }
        alive = false
        streamEnded = true
        rTask = receiveTask
        pTask = pingTask
        receiveTask = nil
        pingTask = nil
        lock.unlock()

        pTask?.cancel()
        rTask?.cancel()
        task.cancel(with: .goingAway, reason: nil)
        pendingWaiter?.resume(throwing: CancellationError())
        onTeardown?()
    }

    private func runReceiveLoop() async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                let payload: Data
                switch message {
                case .string(let text):
                    payload = Data(text.utf8)
                case .data(let raw):
                    payload = raw
                @unknown default:
                    continue
                }
                enqueue(payload)
            } catch {
                markDead()
                return
            }
        }
    }

    private func enqueue(_ data: Data) {
        let pendingWaiter: CheckedContinuation<Data, Error>?
        var overflowed = false
        lock.lock()
        if closedByClient || streamEnded {
            lock.unlock()
            return
        }
        if let w = waiter {
            waiter = nil
            pendingWaiter = w
        } else {
            pendingWaiter = nil
            if buffer.count < Self.maxBufferedMessages {
                buffer.append(data)
            } else {
                overflowed = true
            }
        }
        lock.unlock()

        if overflowed {
            markDead()
            return
        }
        pendingWaiter?.resume(returning: data)
    }

    private func runPingLoop() async {
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: Self.pingInterval)
            } catch {
                return
            }
            guard isAlive else { return }
            let ok = await sendPingOnce()
            if !ok {
                markDead()
                return
            }
        }
    }

    private func sendPingOnce() async -> Bool {
        await withCheckedContinuation { continuation in
            task.sendPing { error in
                continuation.resume(returning: error == nil)
            }
        }
    }
}

final class DirectMTLSChannel: NSObject, URLSessionDelegate, URLSessionTaskDelegate, URLSessionWebSocketDelegate, @unchecked Sendable {
    static let maxBytes = 4 << 20
    private static let snapshotPattern = try! NSRegularExpression(
        pattern: #"^/api/sessions/[a-zA-Z0-9_-]{1,192}/mutation-snapshot$"#
    )
    private static let queryAllowed: CharacterSet = {
        var set = CharacterSet()
        set.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return set
    }()

    let baseURL: URL
    private let expectedHost: String
    private let serverPin: String
    private let requireClientCertificate: Bool
    private let identityProvider: () -> (identity: SecIdentity, chain: [SecCertificate])?
    private var session: URLSession!

    private let wsLock = NSLock()
    private var invalidated = false
    /// 底层 URLSession 已作废：再往上面建任务系统会直接 abort。
    private var retired = false
    private var pendingHandshakes: [Int: CheckedContinuation<Void, Error>] = [:]
    private var activeSockets: [Int: DirectWebSocket] = [:]

    init(
        configuration: MTLSConfiguration,
        identityProvider: @escaping () -> (identity: SecIdentity, chain: [SecCertificate])? = MTLSIdentityVault.loadIdentity
    ) throws {
        guard let normalizedURL = MTLSConfigStore.normalizedEndpoint(configuration.endpoint),
              let host = normalizedURL.host, !host.isEmpty else {
            throw GateError.mtlsNotConfigured
        }
        guard let normalizedPin = MTLSConfigStore.normalizedServerPin(configuration.serverCertSHA256Pin) else {
            throw GateError.mtlsNotConfigured
        }
        if configuration.requireClientCertificate, identityProvider() == nil {
            throw GateError.mtlsNotConfigured
        }
        self.baseURL = normalizedURL
        self.expectedHost = host.lowercased()
        self.serverPin = normalizedPin
        self.requireClientCertificate = configuration.requireClientCertificate
        self.identityProvider = identityProvider
        super.init()

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.waitsForConnectivity = false
        sessionConfig.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        sessionConfig.urlCache = nil
        sessionConfig.httpCookieStorage = nil
        sessionConfig.httpShouldSetCookies = false
        sessionConfig.tlsMinimumSupportedProtocolVersion = .TLSv12
        sessionConfig.timeoutIntervalForRequest = 20
        sessionConfig.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: sessionConfig, delegate: self, delegateQueue: nil)
    }

    /// Cross-device Ultron state document (`GET` to read, `PUT` with a non-empty JSON body to write).
    static let cloudSyncStatePath = "/api/ultron-sync/state"

    static func allowedMethod(for path: String, body: String = "", bearer: String = "") -> String? {
        switch path {
        case "/auth/native/token", "/auth/native/refresh", "/api/auth/ws-ticket":
            return "POST"
        case "/api/status":
            guard body.isEmpty else { return nil }
            return "GET"
        case "/api/ultron-trash":
            guard !bearer.isEmpty, body.isEmpty else { return nil }
            return "GET"
        case cloudSyncStatePath:
            guard !bearer.isEmpty else { return nil }
            return body.isEmpty ? "GET" : "PUT"
        default:
            guard !bearer.isEmpty, body.isEmpty else { return nil }
            let range = NSRange(path.startIndex..<path.endIndex, in: path)
            guard snapshotPattern.firstMatch(in: path, options: [], range: range) != nil else {
                return nil
            }
            return "GET"
        }
    }

    static func matchesLeafPin(trust: SecTrust, expectedLowerHex: String) -> Bool {
        guard !expectedLowerHex.isEmpty,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return false
        }
        let der = SecCertificateCopyData(leaf) as Data
        return MTLSIdentityVault.sha256Hex(for: der) == expectedLowerHex
    }

    /// Strict whitelist for an explicit HTTP method override.
    /// `/api/ultron-sync/state` accepts `GET` (empty body) and `PUT` (non-empty body), both requiring a bearer.
    /// Every other path only accepts the single method returned by `allowedMethod(for:body:bearer:)`.
    static func isAllowed(method rawMethod: String, path: String, body: String = "", bearer: String = "") -> Bool {
        let method = rawMethod.uppercased()
        if path == cloudSyncStatePath {
            guard !bearer.isEmpty else { return false }
            switch method {
            case "GET": return body.isEmpty
            case "PUT": return !body.isEmpty
            default: return false
            }
        }
        return allowedMethod(for: path, body: body, bearer: bearer) == method
    }

    func call(_ path: String, body: String = "", bearer: String = "") async throws -> Data {
        guard let method = Self.allowedMethod(for: path, body: body, bearer: bearer) else {
            throw GateError.unavailable
        }
        return try await perform(method: method, path: path, body: body, bearer: bearer)
    }

    /// Same transport guarantees as `call` (full mTLS, zero redirects, 401 -> `GateError.denied`,
    /// 200 + valid JSON <= 4 MB) with an explicit, whitelisted HTTP method.
    /// A `409` on `PUT /api/ultron-sync/state` throws `CloudSyncTransportError.conflict` carrying the server's current state.
    func callMethod(_ method: String, path: String, body: String = "", bearer: String = "") async throws -> Data {
        guard Self.isAllowed(method: method, path: path, body: body, bearer: bearer) else {
            throw GateError.unavailable
        }
        return try await perform(method: method.uppercased(), path: path, body: body, bearer: bearer)
    }

    private func perform(method: String, path: String, body: String, bearer: String) async throws -> Data {
        guard let url = URL(string: baseURL.absoluteString + path) else {
            throw GateError.unavailable
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        if method == "POST" || method == "PUT" {
            request.httpBody = Data(body.utf8)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await transfer(request)
        } catch {
            throw GateError.unavailable
        }
        guard let http = response as? HTTPURLResponse else {
            throw GateError.unavailable
        }
        if http.statusCode == 401 {
            throw GateError.denied
        }
        if http.statusCode == 409, method == "PUT", path == Self.cloudSyncStatePath {
            let valid = data.count <= Self.maxBytes && (try? JSONSerialization.jsonObject(with: data)) != nil
            throw CloudSyncTransportError.conflict(valid ? data : Data())
        }
        guard http.statusCode == 200,
              data.count <= Self.maxBytes,
              (try? JSONSerialization.jsonObject(with: data)) != nil else {
            throw GateError.unavailable
        }
        return data
    }

    /// 在锁内建任务，和作废互斥。
    private func transfer(_ request: URLRequest) async throws -> (Data, URLResponse) {
        final class Box: @unchecked Sendable { var task: URLSessionDataTask? }
        let box = Box()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                wsLock.lock()
                guard !retired else {
                    wsLock.unlock()
                    continuation.resume(throwing: GateError.unavailable)
                    return
                }
                let task = session.dataTask(with: request) { data, response, error in
                    if let data, let response {
                        continuation.resume(returning: (data, response))
                    } else {
                        continuation.resume(throwing: error ?? GateError.unavailable)
                    }
                }
                box.task = task
                let cancelled = Task.isCancelled
                wsLock.unlock()
                task.resume()
                if cancelled { task.cancel() }
            }
        } onCancel: {
            wsLock.withLock { box.task }?.cancel()
        }
    }

    func openWebSocket(bearer: String, ticket: String) async throws -> DirectWebSocket {
        guard !bearer.isEmpty, !ticket.isEmpty else {
            throw GateError.unavailable
        }
        guard let escapedTicket = ticket.addingPercentEncoding(withAllowedCharacters: Self.queryAllowed),
              var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw GateError.unavailable
        }
        components.scheme = "wss"
        components.path = "/api/ws"
        components.percentEncodedQuery = "ticket=\(escapedTicket)"
        guard let wsURL = components.url else {
            throw GateError.unavailable
        }

        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 20
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")

        guard let wsTask = wsLock.withLock({ retired ? nil : session.webSocketTask(with: request) }) else {
            throw GateError.unavailable
        }
        wsTask.maximumMessageSize = Self.maxBytes
        let taskID = wsTask.taskIdentifier

        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                wsLock.lock()
                if Task.isCancelled {
                    wsLock.unlock()
                    wsTask.cancel(with: .goingAway, reason: nil)
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if invalidated {
                    wsLock.unlock()
                    wsTask.cancel(with: .goingAway, reason: nil)
                    continuation.resume(throwing: GateError.unavailable)
                    return
                }
                pendingHandshakes[taskID] = continuation
                wsLock.unlock()
                wsTask.resume()
            }
        }, onCancel: {
            let continuation = wsLock.withLock {
                pendingHandshakes.removeValue(forKey: taskID)
            }
            wsTask.cancel(with: .goingAway, reason: nil)
            continuation?.resume(throwing: CancellationError())
        })

        let socket = DirectWebSocket(task: wsTask) { [weak self] in
            self?.removeSocket(for: taskID)
        }
        let registered: Bool = wsLock.withLock {
            if invalidated { return false }
            activeSockets[taskID] = socket
            return true
        }
        guard registered else {
            socket.close()
            throw GateError.unavailable
        }
        return socket
    }

    func probeLatencyMs() async throws -> Int {
        let clock = ContinuousClock()
        let start = clock.now
        let data = try await call("/api/status")
        guard let status = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              status["auth_required"] as? Bool == true,
              let providers = status["auth_providers"],
              String(describing: providers).contains("self-hosted") else {
            throw GateError.denied
        }
        let elapsed = start.duration(to: clock.now)
        let ms = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        return max(1, ms)
    }

    func invalidate() {
        let handshakes: [CheckedContinuation<Void, Error>]
        let sockets: [DirectWebSocket]
        wsLock.lock()
        invalidated = true
        retired = true
        handshakes = Array(pendingHandshakes.values)
        pendingHandshakes.removeAll()
        sockets = Array(activeSockets.values)
        activeSockets.removeAll()
        wsLock.unlock()

        for continuation in handshakes {
            continuation.resume(throwing: GateError.unavailable)
        }
        for socket in sockets {
            socket.markDead()
        }
        session.invalidateAndCancel()
    }

    /// Retires the underlying URLSession for future requests without terminating an already-active WebSocket immediately.
    func detachForNetworkChange() {
        wsLock.withLock { retired = true }
        session.finishTasksAndInvalidate()
    }

    private func removeSocket(for taskID: Int) {
        wsLock.lock()
        activeSockets.removeValue(forKey: taskID)
        wsLock.unlock()
    }

    // MARK: - URLSessionDelegate / URLSessionTaskDelegate / URLSessionWebSocketDelegate

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Strictly forbid HTTP redirects to prevent leaking bearer tokens or escaping the pinned host.
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleChallenge(challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleChallenge(challenge, completionHandler: completionHandler)
    }

    private func handleChallenge(
        _ challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let method = challenge.protectionSpace.authenticationMethod
        if method == NSURLAuthenticationMethodClientCertificate {
            if let loaded = identityProvider() {
                let certs: [Any]? = loaded.chain.isEmpty ? nil : loaded.chain
                let credential = URLCredential(identity: loaded.identity, certificates: certs, persistence: .none)
                completionHandler(.useCredential, credential)
                return
            }
            if requireClientCertificate {
                completionHandler(.cancelAuthenticationChallenge, nil)
            } else {
                completionHandler(.useCredential, nil)
            }
            return
        }
        if method == NSURLAuthenticationMethodServerTrust {
            guard let trust = challenge.protectionSpace.serverTrust,
                  challenge.protectionSpace.host.lowercased() == expectedHost else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            if !serverPin.isEmpty {
                guard Self.matchesLeafPin(trust: trust, expectedLowerHex: serverPin) else {
                    completionHandler(.cancelAuthenticationChallenge, nil)
                    return
                }
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            var cfError: CFError?
            if SecTrustEvaluateWithError(trust, &cfError) {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
            return
        }
        completionHandler(.cancelAuthenticationChallenge, nil)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        wsLock.lock()
        let continuation = pendingHandshakes.removeValue(forKey: webSocketTask.taskIdentifier)
        wsLock.unlock()
        continuation?.resume(returning: ())
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        wsLock.lock()
        let socket = activeSockets.removeValue(forKey: webSocketTask.taskIdentifier)
        wsLock.unlock()
        socket?.markDead()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let taskID = task.taskIdentifier
        wsLock.lock()
        let handshake = pendingHandshakes.removeValue(forKey: taskID)
        let socket = activeSockets.removeValue(forKey: taskID)
        wsLock.unlock()

        if let handshake {
            let statusCode = (task.response as? HTTPURLResponse)?.statusCode
            handshake.resume(throwing: statusCode == 401 ? GateError.denied : GateError.unavailable)
        }
        socket?.markDead()
    }
}

/// Transport-level outcome for optimistic-concurrency writes to `/api/ultron-sync/state`.
enum CloudSyncTransportError: Error, Equatable {
    /// Server rejected the write because its revision moved on; carries the server's current state JSON (may be empty).
    case conflict(Data)
}

enum ChatSocket {
    #if SESSION_TEST
    case test(Fixture)
    #endif
    case direct(DirectWebSocket)
    var running: Bool {
        switch self {
        #if SESSION_TEST
        case .test(let f): return f.isAlive
        #endif
        case .direct(let ws): return ws.isAlive
        }
    }
    func close() {
        switch self {
        #if SESSION_TEST
        case .test(let f): f.onClose()
        #endif
        case .direct(let ws): ws.close()
        }
    }
    func send(_ body: String) async throws {
        switch self {
        #if SESSION_TEST
        case .test(let f): try f.send(body)
        #endif
        case .direct(let ws): try await ws.send(body)
        }
    }
    func read() async throws -> Data {
        switch self {
        #if SESSION_TEST
        case .test(let f): return try f.read()
        #endif
        case .direct(let ws): return try await ws.read()
        }
    }
}

// MARK: - Adaptive Composer Stack Hysteresis (Pure Logic, SessionProbe Testable)

/// Pure-function hysteresis state machine deciding single-line vs two-row stacked composer layout.
/// Uses an exit deadband (`exitWidthRatio`, default 0.65) so Chinese Pinyin IME candidate commits
/// that shorten rendered text width never flicker back to single-line mode.
struct ComposerStackHysteresis: Equatable, Sendable {
    /// Safety margin before the trailing action button that triggers early expansion to two rows.
    let enterRightSafetyMargin: CGFloat
    /// Ratio of single-line available width below which a stacked composer may collapse back.
    let exitWidthRatio: CGFloat
    /// Height increase over the measured single-line baseline that confirms soft wrapping.
    let lineWrapHeightDelta: CGFloat
    /// Tolerance above single-line baseline when verifying a stacked field has returned to one line.
    let singleLineHeightTolerance: CGFloat
    /// Minimum valid single-line width required before making width-based stack decisions.
    let minimumInlineWidth: CGFloat

    static let standard = ComposerStackHysteresis()

    init(
        enterRightSafetyMargin: CGFloat = 10,
        exitWidthRatio: CGFloat = 0.65,
        lineWrapHeightDelta: CGFloat = 6,
        singleLineHeightTolerance: CGFloat = 4,
        minimumInlineWidth: CGFloat = 40
    ) {
        self.enterRightSafetyMargin = max(0, enterRightSafetyMargin)
        self.exitWidthRatio = min(max(exitWidthRatio, 0.1), 0.95)
        self.lineWrapHeightDelta = max(1, lineWrapHeightDelta)
        self.singleLineHeightTolerance = max(0, singleLineHeightTolerance)
        self.minimumInlineWidth = max(1, minimumInlineWidth)
    }

    /// Computes the available single-line text field width while typing (single trailing action button).
    static func inlineAvailableWidth(
        containerWidth: CGFloat,
        hasLeading: Bool,
        leadingReserveWidth: CGFloat,
        trailingTypingReserveWidth: CGFloat,
        horizontalPadding: CGFloat = 15,
        horizontalSpacing: CGFloat = 7,
        fieldHorizontalInset: CGFloat = 0
    ) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else { return 0 }
        let safeSpacing = max(0, horizontalSpacing)
        let safeLeading = hasLeading && leadingReserveWidth > 0
            ? (leadingReserveWidth + safeSpacing)
            : 0
        let safeTrailing = trailingTypingReserveWidth > 0
            ? (trailingTypingReserveWidth + safeSpacing)
            : 0
        let reserved = max(0, horizontalPadding) + safeLeading + safeTrailing + max(0, fieldHorizontalInset)
        return max(0, containerWidth - reserved)
    }

    /// Evaluates whether the composer should be in two-row stacked mode (`true`) or single-line mode (`false`).
    func nextStackedState(
        currentlyStacked: Bool,
        text: String,
        inlineAvailableWidth: CGFloat,
        estimatedSingleLineWidth: CGFloat,
        measuredFieldHeight: CGFloat,
        singleLineFieldHeight: CGFloat
    ) -> Bool {
        // Rule 1: Empty / whitespace-only text collapses immediately (e.g. after send or clear).
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // Guard against unmeasured / collapsed layout width before making width-based decisions.
        guard inlineAvailableWidth.isFinite, inlineAvailableWidth > minimumInlineWidth else {
            return currentlyStacked
        }

        // Rule 2: Explicit newline always forces two-row stacked mode.
        if text.contains(where: \.isNewline) {
            return true
        }

        let safeEstimatedWidth = estimatedSingleLineWidth.isFinite ? max(0, estimatedSingleLineWidth) : 0
        let safeMeasuredHeight = measuredFieldHeight.isFinite ? max(0, measuredFieldHeight) : 0
        let safeSingleLineHeight = singleLineFieldHeight.isFinite ? max(0, singleLineFieldHeight) : 0

        if !currentlyStacked {
            // Rule 3: Enter stacked mode when text wrapped or approaches the trailing button.
            let didWrap = safeSingleLineHeight > 0
                && safeMeasuredHeight > safeSingleLineHeight + lineWrapHeightDelta
            let nearEdge = safeEstimatedWidth >= (inlineAvailableWidth - enterRightSafetyMargin)
            return didWrap || nearEdge
        } else {
            // Rule 4: Hysteresis lock — exit only when clearly shorter than exit ratio AND single-line tall.
            let clearlyShort = safeEstimatedWidth < (inlineAvailableWidth * exitWidthRatio)
            let isSingleLineHeight = safeSingleLineHeight <= 0
                || safeMeasuredHeight <= safeSingleLineHeight + singleLineHeightTolerance
            return !(clearlyShort && isSingleLineHeight)
        }
    }
}
