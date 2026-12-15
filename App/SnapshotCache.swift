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
/// - In-memory LRU hot cache warmed on a background serial queue right after launch, so session switches
///   and cold-start restores are served from memory instead of synchronous main-actor disk reads + JSON decoding
/// - Physical shredding on disable, logout, or manual purge
/// - Strict `inMemory: true` isolation (zero disk or `UserDefaults` access)
@MainActor
final class SnapshotCache: ObservableObject {
    static let enabledStorageKey = "app.zhaoxi.ultron.cache.enabled"
    nonisolated static let maxCachedSessions = 12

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
    private var metadataLoaded = false
    private let generationGate = GenerationGate()

    private static let maxCachedLinesPerSession = 300
    private nonisolated static let schemaVersion = 1

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) {
        self.inMemory = inMemory
        self.defaults = defaults

        if inMemory {
            self.rootURL = nil
            self.isEnabled = true
            self.metadataLoaded = true
        } else {
            self.rootURL = Self.resolveCacheRootURL()
            let storedEnabled = defaults.object(forKey: Self.enabledStorageKey) as? Bool ?? true
            self.isEnabled = storedEnabled

            if storedEnabled {
                hydrateMetadataFromDiskAsync()
            } else {
                // Ensure no leftover files remain if previously disabled (off the main actor).
                self.metadataLoaded = true
                purgeDiskDirectoryAsync()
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
        guard !inMemory, !metadataLoaded, let rootURL else { return [] }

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
        let fileName: String
        if let entry = indexEntries.first(where: { $0.sessionID == normalizedID }) {
            fileName = entry.fileName
        } else if !metadataLoaded {
            fileName = Self.sessionFileName(for: normalizedID)
        } else {
            return nil
        }

        // Rare fallback (hot cache not warmed yet): prefer `loadLinesAsync(for:)` from new call sites.
        guard let restored = Self.readSessionLines(
            fileName: fileName,
            sessionID: normalizedID,
            rootURL: rootURL
        ) else {
            // Corrupt, missing or empty cache entry; clean it out silently.
            if metadataLoaded {
                removeLines(for: normalizedID)
            }
            return nil
        }

        memoryLines[normalizedID] = restored
        touchLRU(sessionID: normalizedID)
        return restored
    }

    /// Memory-first lookup that performs any disk read + JSON decode on the background I/O queue,
    /// never on the main actor. Safe to call for every session switch.
    func loadLinesAsync(for sessionID: String) async -> [Line]? {
        guard isEnabled else { return nil }
        let normalizedID = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedID.isEmpty else { return nil }

        if let cached = memoryLines[normalizedID], !cached.isEmpty {
            touchLRU(sessionID: normalizedID)
            return cached
        }
        guard !inMemory, let rootURL else { return nil }

        let fileName: String
        let knownIndexed: Bool
        if let entry = indexEntries.first(where: { $0.sessionID == normalizedID }) {
            fileName = entry.fileName
            knownIndexed = true
        } else if !metadataLoaded {
            // Deterministic filename lets cold-launch hydration read off-main even before index hydration finishes.
            fileName = Self.sessionFileName(for: normalizedID)
            knownIndexed = false
        } else {
            return nil
        }

        let generation = generationGate.current()
        let restored: [Line]? = await withCheckedContinuation { continuation in
            ioQueue.async {
                continuation.resume(
                    returning: Self.readSessionLines(fileName: fileName, sessionID: normalizedID, rootURL: rootURL)
                )
            }
        }

        guard isEnabled, generationGate.isCurrent(generation) else { return nil }
        if let cached = memoryLines[normalizedID], !cached.isEmpty {
            touchLRU(sessionID: normalizedID)
            return cached
        }
        guard let restored else {
            if knownIndexed {
                removeLines(for: normalizedID)
            }
            return nil
        }
        memoryLines[normalizedID] = restored
        touchLRU(sessionID: normalizedID)
        return restored
    }

    /// Decodes the given sessions into the hot cache on the background I/O queue (no main-actor disk work).
    func prefetchLines(for sessionIDs: [String]) {
        guard isEnabled, !inMemory, let rootURL else { return }
        let targets: [(String, String)] = sessionIDs.compactMap { raw in
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, memoryLines[id] == nil,
                  let entry = indexEntries.first(where: { $0.sessionID == id }) else { return nil }
            return (id, entry.fileName)
        }
        guard !targets.isEmpty else { return }
        scheduleBackgroundDecode(targets, rootURL: rootURL)
    }

    /// Whether `sessionID` is already resident in the in-memory hot cache.
    func isHot(_ sessionID: String) -> Bool {
        let id = sessionID.trimmingCharacters(in: .whitespacesAndNewlines)
        return memoryLines[id]?.isEmpty == false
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

    /// Physically shreds and deletes the entire `UltronCache` directory on disk (on the serial I/O queue,
    /// never blocking the main thread) and clears all in-memory snapshots immediately.
    /// Used on logout, cache disable, and manual clear.
    func purgeAll() {
        generationGate.advance()
        memoryConversations = nil
        memoryLines.removeAll()
        indexEntries.removeAll()
        cachedSessionCount = 0
        cachedConversationCount = 0
        metadataLoaded = true

        guard !inMemory else { return }
        purgeDiskDirectoryAsync()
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

    private func scheduleBackgroundDecode(_ targets: [(String, String)], rootURL: URL) {
        let generation = generationGate.current()
        let gate = generationGate
        ioQueue.async { [weak self] in
            var decoded: [(String, [Line])] = []
            for (sessionID, fileName) in targets {
                guard gate.isCurrent(generation) else { return }
                if let lines = Self.readSessionLines(fileName: fileName, sessionID: sessionID, rootURL: rootURL) {
                    decoded.append((sessionID, lines))
                }
            }
            guard !decoded.isEmpty, gate.isCurrent(generation) else { return }
            let batch = decoded
            Task { @MainActor [weak self] in
                self?.installDecoded(batch, generation: generation)
            }
        }
    }

    private func installDecoded(_ batch: [(String, [Line])], generation: UInt64) {
        guard isEnabled, generationGate.isCurrent(generation) else { return }
        for (sessionID, lines) in batch where memoryLines[sessionID] == nil {
            guard indexEntries.contains(where: { $0.sessionID == sessionID }) else { continue }
            memoryLines[sessionID] = lines
        }
    }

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

    private func hydrateMetadataFromDiskAsync() {
        guard let rootURL else {
            metadataLoaded = true
            return
        }
        let generation = generationGate.current()
        let gate = generationGate
        ioQueue.async { [weak self] in
            guard gate.isCurrent(generation) else { return }
            let fm = FileManager.default
            guard fm.fileExists(atPath: rootURL.path) else {
                Task { @MainActor [weak self] in
                    self?.installHydratedDiskState(
                        entries: [],
                        conversations: nil,
                        decodedSessions: [],
                        generation: generation
                    )
                }
                return
            }

            Self.applyDirectoryProtection(at: rootURL)
            let sessionsDir = Self.sessionsDirectoryURL(in: rootURL)
            if fm.fileExists(atPath: sessionsDir.path) {
                Self.applyDirectoryProtection(at: sessionsDir)
            }

            var loadedEntries: [CacheIndexEntry] = []
            let indexURL = Self.indexFileURL(in: rootURL)
            if let data = try? Data(contentsOf: indexURL),
               let payload = try? Self.makeDecoder().decode(CacheIndexPayload.self, from: data),
               payload.version == Self.schemaVersion {
                let valid = payload.entries
                    .sorted { $0.lastAccessedAt > $1.lastAccessedAt }
                    .filter { entry in
                        fm.fileExists(atPath: Self.sessionFileURL(fileName: entry.fileName, in: rootURL).path)
                    }
                loadedEntries = Array(valid.prefix(Self.maxCachedSessions))
            }

            var loadedConversations: [Conversation]? = nil
            let convURL = Self.conversationsFileURL(in: rootURL)
            if let data = try? Data(contentsOf: convURL),
               let payload = try? Self.makeDecoder().decode(CachedConversationListPayload.self, from: data),
               payload.version == Self.schemaVersion {
                loadedConversations = payload.conversations.map { $0.toConversation() }
            }

            var decodedSessions: [(String, [Line])] = []
            for entry in loadedEntries {
                guard gate.isCurrent(generation) else { return }
                if let lines = Self.readSessionLines(
                    fileName: entry.fileName,
                    sessionID: entry.sessionID,
                    rootURL: rootURL
                ) {
                    decodedSessions.append((entry.sessionID, lines))
                }
            }

            guard gate.isCurrent(generation) else { return }
            let capturedEntries = loadedEntries
            let capturedConversations = loadedConversations
            let capturedSessions = decodedSessions
            Task { @MainActor [weak self] in
                self?.installHydratedDiskState(
                    entries: capturedEntries,
                    conversations: capturedConversations,
                    decodedSessions: capturedSessions,
                    generation: generation
                )
            }
        }
    }

    private func installHydratedDiskState(
        entries: [CacheIndexEntry],
        conversations: [Conversation]?,
        decodedSessions: [(String, [Line])],
        generation: UInt64
    ) {
        guard isEnabled, generationGate.isCurrent(generation) else { return }
        metadataLoaded = true

        // Preserve any fresher in-memory entries written before background hydration finished.
        if indexEntries.isEmpty {
            indexEntries = entries
        } else {
            let existingIDs = Set(indexEntries.map(\.sessionID))
            let merged = indexEntries + entries.filter { !existingIDs.contains($0.sessionID) }
            indexEntries = Array(merged.prefix(Self.maxCachedSessions))
        }
        cachedSessionCount = indexEntries.count

        if memoryConversations == nil, let conversations {
            memoryConversations = conversations
            cachedConversationCount = conversations.count
        }

        for (sessionID, lines) in decodedSessions where memoryLines[sessionID] == nil {
            guard indexEntries.contains(where: { $0.sessionID == sessionID }) else { continue }
            memoryLines[sessionID] = lines
        }
    }

    private func purgeDiskDirectoryAsync() {
        guard let rootURL else { return }
        // Runs on the serial I/O queue: any older writes skip via generationGate, and any newer
        // writes enqueued after purgeAll() execute strictly after directory shredding finishes.
        ioQueue.async {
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

    private nonisolated static func readSessionLines(fileName: String, sessionID: String, rootURL: URL) -> [Line]? {
        let fileURL = sessionFileURL(fileName: fileName, in: rootURL)
        guard let data = try? Data(contentsOf: fileURL),
              let payload = try? makeDecoder().decode(CachedSessionPayload.self, from: data),
              payload.version == schemaVersion,
              payload.sessionID == sessionID else {
            return nil
        }
        let restored = payload.lines.map { $0.toLine() }
        return restored.isEmpty ? nil : restored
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
    let at: Date?

    init(line: Line) {
        self.at = line.at
        self.mine = line.mine
        self.text = line.text
        self.steps = line.steps.map(CachedActivityStep.init(step:))
    }

    func toLine() -> Line {
        Line(
            mine: mine,
            text: text,
            steps: steps.map { $0.toActivityStep() },
            at: at
        )
    }
}

private struct CachedSessionPayload: Codable, Sendable {
    let version: Int
    let sessionID: String
    let savedAt: Date
    let lines: [CachedLine]
}
