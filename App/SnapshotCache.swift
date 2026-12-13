import Foundation
import Combine
import CryptoKit

// MARK: - On-Device Hardware-Protected Snapshot Cache

/// Zero-millisecond launch & session-switch snapshot cache backed by
/// `Application Support/UltronCache/` with:
/// - POSIX `0o700` directory / `0o600` file permissions
/// - `isExcludedFromBackup = true` on directory and all files
/// - iOS hardware data protection `.completeUntilFirstUserAuthentication`
/// - LRU eviction capped at 12 most recently accessed sessions
/// - Physical shredding on disable, logout, or manual purge
/// - Strict `inMemory: true` isolation (zero disk or `UserDefaults` access)
@MainActor
final class SnapshotCache: ObservableObject {
    static let enabledStorageKey = "app.zhaoxi.ultron.cache.enabled"
    static let maxCachedSessions = 12

    @Published var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !inMemory {
                defaults.set(isEnabled, forKey: Self.enabledStorageKey)
            }
            if !isEnabled {
                purgeAll()
            }
        }
    }

    @Published private(set) var cachedSessionCount: Int = 0
    @Published private(set) var cachedConversationCount: Int = 0

    let inMemory: Bool

    private let defaults: UserDefaults
    private let rootURL: URL?
    private let ioQueue = DispatchQueue(label: "app.zhaoxi.ultron.snapshotcache.io", qos: .utility)

    private var memoryConversations: [Conversation]?
    private var memoryLines: [String: [Line]] = [:]
    private var indexEntries: [CacheIndexEntry] = []
    private let generationGate = GenerationGate()

    private static let maxCachedLinesPerSession = 300
    private static let schemaVersion = 1

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) {
        self.inMemory = inMemory
        self.defaults = defaults

        if inMemory {
            self.rootURL = nil
            self.isEnabled = true
        } else {
            self.rootURL = Self.resolveCacheRootURL()
            let storedEnabled = defaults.object(forKey: Self.enabledStorageKey) as? Bool ?? true
            self.isEnabled = storedEnabled

            if storedEnabled {
                hydrateMetadataFromDisk()
            } else {
                // Ensure no leftover files remain if previously disabled.
                purgeDiskDirectorySync()
            }
        }
    }

    var hasCachedData: Bool {
        cachedSessionCount > 0 || cachedConversationCount > 0
    }

    func cacheSummary() -> String {
        if cachedSessionCount > 0 {
            return "已缓存 \(cachedSessionCount) 段对话"
        }
        if cachedConversationCount > 0 {
            return "已缓存对话列表"
        }
        return "空"
    }

    // MARK: - Conversation List Summary Cache

    func saveConversations(_ conversations: [Conversation]) {
        guard isEnabled else { return }

        memoryConversations = conversations
        cachedConversationCount = conversations.count

        guard !inMemory, let rootURL else { return }
        let payload = CachedConversationListPayload(
            version: Self.schemaVersion,
            savedAt: Date(),
            conversations: conversations.map(CachedConversation.init(conversation:))
        )
        let generation = generationGate.current()
        let gate = generationGate
        ioQueue.async {
            Self.writeConversationsToDisk(payload, rootURL: rootURL, generation: generation, gate: gate)
        }
    }

    func loadConversations() -> [Conversation] {
        guard isEnabled else { return [] }

        if let memoryConversations {
            return memoryConversations
        }
        guard !inMemory, let rootURL else { return [] }

        let fileURL = Self.conversationsFileURL(in: rootURL)
        guard let data = try? Data(contentsOf: fileURL),
              let payload = try? Self.makeDecoder().decode(CachedConversationListPayload.self, from: data),
              payload.version == Self.schemaVersion else {
            return []
        }

        let restored = payload.conversations.map { $0.toConversation() }
        memoryConversations = restored
        cachedConversationCount = restored.count
        return restored
    }

    // MARK: - Session Message Snapshot Cache (LRU <= 12)

    func saveLines(_ lines: [Line], for sessionID: String) {
        guard isEnabled else { return }
        let normalizedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedID.isEmpty else { return }

        if lines.isEmpty {
            removeLines(for: normalizedID)
            return
        }

        let trimmedLines = lines.count > Self.maxCachedLinesPerSession
            ? Array(lines.suffix(Self.maxCachedLinesPerSession))
            : lines

        memoryLines[normalizedID] = trimmedLines

        let fileName = Self.sessionFileName(for: normalizedID)
        let now = Date()
        indexEntries.removeAll { $0.sessionID == normalizedID }
        indexEntries.insert(
            CacheIndexEntry(
                sessionID: normalizedID,
                fileName: fileName,
                lastAccessedAt: now,
                lineCount: trimmedLines.count
            ),
            at: 0
        )

        var evictedFileNames: [String] = []
        if indexEntries.count > Self.maxCachedSessions {
            let overflow = indexEntries[Self.maxCachedSessions...]
            for item in overflow {
                memoryLines.removeValue(forKey: item.sessionID)
                evictedFileNames.append(item.fileName)
            }
            indexEntries = Array(indexEntries.prefix(Self.maxCachedSessions))
        }

        cachedSessionCount = indexEntries.count

        guard !inMemory, let rootURL else { return }

        let payload = CachedSessionPayload(
            version: Self.schemaVersion,
            sessionID: normalizedID,
            savedAt: now,
            lines: trimmedLines.map(CachedLine.init(line:))
        )
        let indexSnapshot = CacheIndexPayload(
            version: Self.schemaVersion,
            entries: indexEntries
        )
        let capturedEvictions = evictedFileNames
        let generation = generationGate.current()
        let gate = generationGate

        ioQueue.async {
            Self.writeSessionToDisk(
                payload: payload,
                fileName: fileName,
                index: indexSnapshot,
                evictedFileNames: capturedEvictions,
                rootURL: rootURL,
                generation: generation,
                gate: gate
            )
        }
    }

    func loadLines(for sessionID: String) -> [Line]? {
        guard isEnabled else { return nil }
        let normalizedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedID.isEmpty else { return nil }

        if let cached = memoryLines[normalizedID], !cached.isEmpty {
            touchLRU(sessionID: normalizedID)
            return cached
        }

        guard !inMemory, let rootURL else { return nil }
        guard let entry = indexEntries.first(where: { $0.sessionID == normalizedID }) else {
            return nil
        }

        let fileURL = Self.sessionFileURL(fileName: entry.fileName, in: rootURL)
        guard let data = try? Data(contentsOf: fileURL),
              let payload = try? Self.makeDecoder().decode(CachedSessionPayload.self, from: data),
              payload.version == Self.schemaVersion,
              payload.sessionID == normalizedID else {
            // Corrupt or missing cache entry; clean it out silently.
            removeLines(for: normalizedID)
            return nil
        }

        let restored = payload.lines.map { $0.toLine() }
        guard !restored.isEmpty else {
            removeLines(for: normalizedID)
            return nil
        }

        memoryLines[normalizedID] = restored
        touchLRU(sessionID: normalizedID)
        return restored
    }

    func removeLines(for sessionID: String) {
        let normalizedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedID.isEmpty else { return }

        memoryLines.removeValue(forKey: normalizedID)
        let removedEntries = indexEntries.filter { $0.sessionID == normalizedID }
        guard !removedEntries.isEmpty else { return }

        indexEntries.removeAll { $0.sessionID == normalizedID }
        cachedSessionCount = indexEntries.count

        guard !inMemory, let rootURL else { return }
        let fileNames = removedEntries.map(\.fileName)
        let indexSnapshot = CacheIndexPayload(version: Self.schemaVersion, entries: indexEntries)
        let generation = generationGate.current()
        let gate = generationGate

        ioQueue.async {
            guard gate.isCurrent(generation) else { return }
            for fileName in fileNames {
                let url = Self.sessionFileURL(fileName: fileName, in: rootURL)
                Self.shredFile(at: url)
            }
            Self.writeIndexToDisk(indexSnapshot, rootURL: rootURL)
        }
    }

    // MARK: - Physical Purge

    /// Physically shreds and deletes the entire `UltronCache` directory on disk
    /// and clears all in-memory snapshots. Used on logout, cache disable, and manual clear.
    func purgeAll() {
        generationGate.advance()
        memoryConversations = nil
        memoryLines.removeAll()
        indexEntries.removeAll()
        cachedSessionCount = 0
        cachedConversationCount = 0

        guard !inMemory else { return }
        purgeDiskDirectorySync()
    }

    /// Populates in-memory preview state only. Never touches disk or `UserDefaults`.
    func seedPreview(
        conversations: [Conversation] = [],
        linesBySession: [String: [Line]] = [:],
        enabled: Bool = true
    ) {
        guard inMemory else { return }
        isEnabled = enabled
        guard enabled else { return }
        memoryConversations = conversations
        cachedConversationCount = conversations.count
        memoryLines.removeAll()
        indexEntries.removeAll()
        let now = Date()
        for (offset, pair) in linesBySession.prefix(Self.maxCachedSessions).enumerated() {
            let sid = pair.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sid.isEmpty, !pair.value.isEmpty else { continue }
            memoryLines[sid] = pair.value
            indexEntries.append(
                CacheIndexEntry(
                    sessionID: sid,
                    fileName: Self.sessionFileName(for: sid),
                    lastAccessedAt: now.addingTimeInterval(-Double(offset)),
                    lineCount: pair.value.count
                )
            )
        }
        cachedSessionCount = indexEntries.count
    }

    // MARK: - Internal Helpers

    private func touchLRU(sessionID: String) {
        guard let existingIndex = indexEntries.firstIndex(where: { $0.sessionID == sessionID }) else {
            return
        }
        var entry = indexEntries.remove(at: existingIndex)
        entry.lastAccessedAt = Date()
        indexEntries.insert(entry, at: 0)

        guard existingIndex != 0, !inMemory, let rootURL else { return }
        let indexSnapshot = CacheIndexPayload(version: Self.schemaVersion, entries: indexEntries)
        let generation = generationGate.current()
        let gate = generationGate
        ioQueue.async {
            guard gate.isCurrent(generation) else { return }
            Self.writeIndexToDisk(indexSnapshot, rootURL: rootURL)
        }
    }

    private func hydrateMetadataFromDisk() {
        guard let rootURL else { return }
        let fm = FileManager.default
        guard fm.fileExists(atPath: rootURL.path) else {
            cachedSessionCount = 0
            cachedConversationCount = 0
            return
        }

        // Harden directory attributes if existing directory predates latest policy.
        Self.applyDirectoryProtection(at: rootURL)
        let sessionsDir = Self.sessionsDirectoryURL(in: rootURL)
        if fm.fileExists(atPath: sessionsDir.path) {
            Self.applyDirectoryProtection(at: sessionsDir)
        }

        let indexURL = Self.indexFileURL(in: rootURL)
        if let data = try? Data(contentsOf: indexURL),
           let payload = try? Self.makeDecoder().decode(CacheIndexPayload.self, from: data),
           payload.version == Self.schemaVersion {
            // Keep only entries whose backing files actually exist, sorted newest first.
            let valid = payload.entries
                .sorted { $0.lastAccessedAt > $1.lastAccessedAt }
                .filter { entry in
                    fm.fileExists(atPath: Self.sessionFileURL(fileName: entry.fileName, in: rootURL).path)
                }
            indexEntries = Array(valid.prefix(Self.maxCachedSessions))
            cachedSessionCount = indexEntries.count
        } else {
            indexEntries = []
            cachedSessionCount = 0
        }

        let convURL = Self.conversationsFileURL(in: rootURL)
        if let data = try? Data(contentsOf: convURL),
           let payload = try? Self.makeDecoder().decode(CachedConversationListPayload.self, from: data),
           payload.version == Self.schemaVersion {
            let restored = payload.conversations.map { $0.toConversation() }
            memoryConversations = restored
            cachedConversationCount = restored.count
        } else {
            memoryConversations = nil
            cachedConversationCount = 0
        }
    }

    private func purgeDiskDirectorySync() {
        guard let rootURL else { return }
        // Run synchronously on the serial I/O queue so any previously queued writes
        // drain before physical deletion, and deletion is complete before returning.
        ioQueue.sync {
            Self.shredDirectoryTree(at: rootURL)
        }
    }

    // MARK: - Nonisolated Disk I/O & Hardware Protection

    private nonisolated static func resolveCacheRootURL() -> URL? {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("UltronCache", isDirectory: true)
    }

    private nonisolated static func sessionsDirectoryURL(in rootURL: URL) -> URL {
        rootURL.appendingPathComponent("sessions", isDirectory: true)
    }

    private nonisolated static func indexFileURL(in rootURL: URL) -> URL {
        rootURL.appendingPathComponent("index.json", isDirectory: false)
    }

    private nonisolated static func conversationsFileURL(in rootURL: URL) -> URL {
        rootURL.appendingPathComponent("conversations.json", isDirectory: false)
    }

    private nonisolated static func sessionFileURL(fileName: String, in rootURL: URL) -> URL {
        sessionsDirectoryURL(in: rootURL).appendingPathComponent(fileName, isDirectory: false)
    }

    private nonisolated static func sessionFileName(for sessionID: String) -> String {
        let digest = SHA256.hash(data: Data(sessionID.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "\(hex).json"
    }

    private nonisolated static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private nonisolated static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private nonisolated static func ensureProtectedDirectories(at rootURL: URL) -> Bool {
        let fm = FileManager.default
        let sessionsURL = sessionsDirectoryURL(in: rootURL)
        var attrs: [FileAttributeKey: Any] = [
            .posixPermissions: NSNumber(value: 0o700)
        ]
        #if os(iOS)
        attrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif

        do {
            try fm.createDirectory(at: rootURL, withIntermediateDirectories: true, attributes: attrs)
            try fm.createDirectory(at: sessionsURL, withIntermediateDirectories: true, attributes: attrs)
            applyDirectoryProtection(at: rootURL)
            applyDirectoryProtection(at: sessionsURL)
            return true
        } catch {
            return false
        }
    }

    private nonisolated static func applyDirectoryProtection(at directoryURL: URL) {
        let fm = FileManager.default
        var attrs: [FileAttributeKey: Any] = [
            .posixPermissions: NSNumber(value: 0o700)
        ]
        #if os(iOS)
        attrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        try? fm.setAttributes(attrs, ofItemAtPath: directoryURL.path)

        var url = directoryURL
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? url.setResourceValues(resourceValues)
    }

    private nonisolated static func writeProtectedData(_ data: Data, to fileURL: URL) {
        do {
            #if os(iOS)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: fileURL, options: [.atomic])
            #endif

            var attrs: [FileAttributeKey: Any] = [
                .posixPermissions: NSNumber(value: 0o600)
            ]
            #if os(iOS)
            attrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
            #endif
            try? FileManager.default.setAttributes(attrs, ofItemAtPath: fileURL.path)

            var mutableURL = fileURL
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            try? mutableURL.setResourceValues(resourceValues)
        } catch {
            // Best-effort cache write; never interrupt user interaction.
        }
    }

    private nonisolated static func writeConversationsToDisk(
        _ payload: CachedConversationListPayload,
        rootURL: URL,
        generation: UInt64,
        gate: GenerationGate
    ) {
        guard gate.isCurrent(generation) else { return }
        guard ensureProtectedDirectories(at: rootURL) else { return }
        guard let data = try? makeEncoder().encode(payload) else { return }
        guard gate.isCurrent(generation) else { return }
        writeProtectedData(data, to: conversationsFileURL(in: rootURL))
    }

    private nonisolated static func writeSessionToDisk(
        payload: CachedSessionPayload,
        fileName: String,
        index: CacheIndexPayload,
        evictedFileNames: [String],
        rootURL: URL,
        generation: UInt64,
        gate: GenerationGate
    ) {
        guard gate.isCurrent(generation) else { return }
        guard ensureProtectedDirectories(at: rootURL) else { return }
        if let data = try? makeEncoder().encode(payload) {
            guard gate.isCurrent(generation) else { return }
            writeProtectedData(data, to: sessionFileURL(fileName: fileName, in: rootURL))
        }
        guard gate.isCurrent(generation) else { return }
        for evicted in evictedFileNames {
            shredFile(at: sessionFileURL(fileName: evicted, in: rootURL))
        }
        guard gate.isCurrent(generation) else { return }
        writeIndexToDisk(index, rootURL: rootURL)
    }

    private nonisolated static func writeIndexToDisk(_ index: CacheIndexPayload, rootURL: URL) {
        guard ensureProtectedDirectories(at: rootURL) else { return }
        guard let data = try? makeEncoder().encode(index) else { return }
        writeProtectedData(data, to: indexFileURL(in: rootURL))
    }

    private nonisolated static func shredFile(at fileURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 0,
           size.intValue <= 2_097_152,
           let handle = try? FileHandle(forWritingTo: fileURL) {
            let zeroChunk = Data(count: min(size.intValue, 65_536))
            var remaining = size.intValue
            try? handle.seek(toOffset: 0)
            while remaining > 0 {
                let sliceCount = min(remaining, zeroChunk.count)
                if sliceCount == zeroChunk.count {
                    try? handle.write(contentsOf: zeroChunk)
                } else {
                    try? handle.write(contentsOf: Data(count: sliceCount))
                }
                remaining -= sliceCount
            }
            try? handle.synchronize()
            try? handle.close()
        }
        try? fm.removeItem(at: fileURL)
    }

    private nonisolated static func shredDirectoryTree(at rootURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: rootURL.path) else { return }
        if let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let itemURL as URL in enumerator {
                let isFile = (try? itemURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                if isFile {
                    shredFile(at: itemURL)
                }
            }
        }
        try? fm.removeItem(at: rootURL)
    }
}

private final class GenerationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    func current() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func advance() {
        lock.lock()
        value &+= 1
        lock.unlock()
    }

    func isCurrent(_ expected: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value == expected
    }
}

// MARK: - Private Codable Wire Snapshots

private struct CacheIndexEntry: Codable, Sendable {
    let sessionID: String
    let fileName: String
    var lastAccessedAt: Date
    var lineCount: Int
}

private struct CacheIndexPayload: Codable, Sendable {
    let version: Int
    let entries: [CacheIndexEntry]
}

private struct CachedConversation: Codable, Sendable {
    let id: String
    let title: String?
    let opening: String?
    let answer: String?
    let date: Date?
    let count: Int

    init(conversation: Conversation) {
        self.id = conversation.id
        self.title = conversation.title
        self.opening = conversation.opening
        self.answer = conversation.answer
        self.date = conversation.date
        self.count = conversation.count
    }

    func toConversation() -> Conversation {
        Conversation(
            id: id,
            title: title,
            opening: opening,
            answer: answer,
            date: date,
            count: count
        )
    }
}

private struct CachedConversationListPayload: Codable, Sendable {
    let version: Int
    let savedAt: Date
    let conversations: [CachedConversation]
}

private struct CachedActivityStep: Codable, Sendable {
    let id: String
    let title: String
    let detail: String?
    let stateRaw: String
    let timestamp: Date

    init(step: ActivityStep) {
        self.id = step.id
        self.title = step.title
        self.detail = step.detail
        self.stateRaw = step.state.rawValue
        self.timestamp = step.timestamp
    }

    func toActivityStep() -> ActivityStep {
        ActivityStep(
            id: id,
            title: title,
            detail: detail,
            state: ActivityStep.State(rawValue: stateRaw) ?? .done,
            timestamp: timestamp
        )
    }
}

private struct CachedLine: Codable, Sendable {
    let mine: Bool
    let text: String
    let steps: [CachedActivityStep]

    init(line: Line) {
        self.mine = line.mine
        self.text = line.text
        self.steps = line.steps.map(CachedActivityStep.init(step:))
    }

    func toLine() -> Line {
        Line(
            mine: mine,
            text: text,
            steps: steps.map { $0.toActivityStep() }
        )
    }
}

private struct CachedSessionPayload: Codable, Sendable {
    let version: Int
    let sessionID: String
    let savedAt: Date
    let lines: [CachedLine]
}
