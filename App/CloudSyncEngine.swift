import Foundation
import Combine
import CryptoKit

/// The server snapshot holds records this build cannot decode (e.g. written by a newer app).
/// Merging it would read them as deletions and the next PUT would erase them, so sync stops instead.
struct CloudSyncUnreadableData: Error {
    static let notice = "云端有本版本无法识别的数据，已暂停同步，请更新 App"
}

// MARK: - Cross-Device Wire Document (`/api/ultron-sync/state`)

/// Whole-state document exchanged with the private VPS.
///
/// Wire contract (JSON, camelCase keys, ISO-8601 dates):
/// - `GET  /api/ultron-sync/state` -> the stored document, or `{"revision":0}` when nothing has been stored yet.
/// - `PUT  /api/ultron-sync/state` with the full document whose `revision` is the *base* revision the client last saw.
///   The server accepts only when `revision` equals its current revision, stores the document with `revision + 1`,
///   and replies `200` with at least `{"revision": <new>}`. Otherwise it replies `409` with its current document.
/// Unknown keys are ignored and every field is optional on decode, so older/newer clients interoperate.
struct CloudSyncPayload: Codable, Equatable, Sendable {
    struct DecodedSnapshot: Sendable {
        let payload: CloudSyncPayload
        let isAuthoritative: Bool
        let hasDocumentsField: Bool
    }

    var revision: Int
    var updatedAt: String?
    var channels: [ChannelProfile]
    var tasks: [UltronTask]
    var memories: [MemoryEntry]
    var defaultTone: CommunicationTone
    var quietHours: SleepSchedule
    var documents: [UltronDocument]
    var deletedDocumentSourceKeys: [String]
    /// Collection elements dropped while decoding; never encoded.
    private(set) var unreadableElementCount = 0

    static let empty = CloudSyncPayload()

    init(
        revision: Int = 0,
        updatedAt: String? = nil,
        channels: [ChannelProfile] = [],
        tasks: [UltronTask] = [],
        memories: [MemoryEntry] = [],
        defaultTone: CommunicationTone = .warm,
        quietHours: SleepSchedule = SleepSchedule(),
        documents: [UltronDocument] = [],
        deletedDocumentSourceKeys: [String] = []
    ) {
        self.revision = revision
        self.updatedAt = updatedAt
        self.channels = channels
        self.tasks = tasks
        self.memories = memories
        self.defaultTone = defaultTone
        self.quietHours = quietHours
        self.documents = documents
        self.deletedDocumentSourceKeys = DocumentStore.sanitizeDeletedSourceKeys(deletedDocumentSourceKeys)
    }

    private enum CodingKeys: String, CodingKey {
        case revision, updatedAt, channels, tasks, memories, defaultTone, quietHours, documents, deletedDocumentSourceKeys
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        revision = max(0, (try? c.decodeIfPresent(Int.self, forKey: .revision)) ?? 0)
        updatedAt = try? c.decodeIfPresent(String.self, forKey: .updatedAt)
        var unreadable = 0
        func elements<Element: Decodable>(_ key: CodingKeys) -> [Element] {
            guard let array = try? c.decodeIfPresent(LossyArray<Element>.self, forKey: key) else { return [] }
            unreadable += array.droppedCount
            return array.elements
        }
        channels = elements(.channels)
        tasks = elements(.tasks)
        memories = elements(.memories)
        defaultTone = (try? c.decodeIfPresent(CommunicationTone.self, forKey: .defaultTone)) ?? .warm
        quietHours = (try? c.decodeIfPresent(SleepSchedule.self, forKey: .quietHours)) ?? SleepSchedule()
        documents = elements(.documents)
        deletedDocumentSourceKeys = DocumentStore.sanitizeDeletedSourceKeys(elements(.deletedDocumentSourceKeys))
        unreadableElementCount = unreadable
    }

    /// No channels, tasks, memories or documents (tone and quiet hours alone never count as user data).
    var isEmpty: Bool {
        channels.isEmpty && tasks.isEmpty && memories.isEmpty && documents.isEmpty
    }

    /// Content equality ignoring `revision`, `updatedAt`, and sub-second timestamp drift.
    func hasSameContent(as other: CloudSyncPayload) -> Bool {
        var lhs = Self.normalized(self)
        var rhs = Self.normalized(other)
        lhs.revision = 0
        rhs.revision = 0
        lhs.updatedAt = nil
        rhs.updatedAt = nil
        return lhs == rhs
    }

    // MARK: Coding

    private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let plainFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let codingLock = NSLock()

    static func isoString(from date: Date) -> String {
        codingLock.lock()
        defer { codingLock.unlock() }
        return fractionalFormatter.string(from: date)
    }

    static func date(fromISO raw: String) -> Date? {
        codingLock.lock()
        defer { codingLock.unlock() }
        return fractionalFormatter.date(from: raw) ?? plainFormatter.date(from: raw)
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, enc in
            var container = enc.singleValueContainer()
            try container.encode(isoString(from: date))
        }
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let container = try dec.singleValueContainer()
            if let raw = try? container.decode(String.self), let date = date(fromISO: raw) {
                return date
            }
            if let seconds = try? container.decode(Double.self) {
                // Tolerate epoch seconds from hand-written server fixtures.
                return Date(timeIntervalSince1970: seconds)
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported date")
        }
        return decoder
    }

    private struct BasicPayloadWire: Encodable {
        let revision: Int
        let updatedAt: String?
        let channels: [ChannelProfile]
        let tasks: [UltronTask]
        let memories: [MemoryEntry]
        let defaultTone: CommunicationTone
        let quietHours: SleepSchedule
    }

    func encodedData() throws -> Data {
        try Self.makeEncoder().encode(self)
    }

    /// Encodes only core collections while omitting `documents` and `deletedDocumentSourceKeys`,
    /// so receivers preserve their existing local documents (P0-1) when documents exceed payload budget (P1-8).
    func encodedDataOmittingDocuments() throws -> Data {
        let wire = BasicPayloadWire(
            revision: revision,
            updatedAt: updatedAt,
            channels: channels,
            tasks: tasks,
            memories: memories,
            defaultTone: defaultTone,
            quietHours: quietHours
        )
        return try Self.makeEncoder().encode(wire)
    }

    func encodedJSONString() throws -> String {
        String(decoding: try encodedData(), as: UTF8.self)
    }

    /// Decodes a bare document or a `{"state": {...}}` envelope and reports whether the JSON
    /// represents an authoritative full snapshot and whether `"documents"` was explicitly supplied.
    static func decodeSnapshot(from data: Data) throws -> DecodedSnapshot {
        guard !data.isEmpty else { throw GateError.invalid }
        let object = try JSONSerialization.jsonObject(with: data)
        guard let dict = object as? [String: Any] else { throw GateError.invalid }

        let source: [String: Any]
        let decodeData: Data
        if let rawState = dict["state"] {
            if let state = rawState as? [String: Any] {
                var inner = state
                // Envelope metadata (outer `revision`) is authoritative over the stored document's own field.
                if let rev = dict["revision"] { inner["revision"] = rev }
                source = inner
                decodeData = try JSONSerialization.data(withJSONObject: inner)
            } else if rawState is NSNull {
                source = dict
                decodeData = data
            } else {
                throw GateError.invalid
            }
        } else {
            source = dict
            decodeData = data
        }

        let payload = try makeDecoder().decode(CloudSyncPayload.self, from: decodeData)
        let authoritative = isAuthoritativeDictionary(source, decodedRevision: payload.revision)
        let isEmptyRev0 = authoritative && payload.revision == 0 && payload.isEmpty && source["documents"] == nil
        let hasDocumentsField = (source["documents"] is [Any]) || isEmptyRev0
        return DecodedSnapshot(
            payload: payload,
            isAuthoritative: authoritative,
            hasDocumentsField: hasDocumentsField
        )
    }

    /// Strictly decodes an authoritative snapshot with field-presence metadata; rejects partial payloads.
    static func decodeAuthoritativeSnapshot(from data: Data) throws -> DecodedSnapshot {
        let snapshot = try decodeSnapshot(from: data)
        guard snapshot.isAuthoritative else { throw GateError.invalid }
        guard snapshot.payload.unreadableElementCount == 0 else { throw CloudSyncUnreadableData() }
        return snapshot
    }

    /// Strictly decodes an authoritative full snapshot; rejects revision-only or partial payloads.
    static func decodeAuthoritative(from data: Data) throws -> CloudSyncPayload {
        try decodeAuthoritativeSnapshot(from: data).payload
    }

    /// Decodes a bare document or a `{"state": {...}}` envelope permissively.
    static func decode(from data: Data) throws -> CloudSyncPayload {
        try decodeSnapshot(from: data).payload
    }

    private static func isAuthoritativeDictionary(_ dict: [String: Any], decodedRevision: Int) -> Bool {
        guard let revNumber = dict["revision"] as? NSNumber,
              CFGetTypeID(revNumber) != CFBooleanGetTypeID(),
              revNumber.intValue >= 0,
              Double(revNumber.intValue) == revNumber.doubleValue else {
            return false
        }
        let collectionKeys = ["channels", "tasks", "memories"]
        if collectionKeys.allSatisfy({ dict[$0] is [Any] }) {
            // Backwards-compatible with pre-2.1.0 servers that omit `documents` / `deletedDocumentSourceKeys`;
            // if present and non-null, they must be arrays.
            if let docs = dict["documents"], !(docs is NSNull), !(docs is [Any]) {
                return false
            }
            if let deleted = dict["deletedDocumentSourceKeys"], !(deleted is NSNull), !(deleted is [Any]) {
                return false
            }
            return true
        }
        if decodedRevision == 0 && revNumber.intValue == 0 {
            // Explicit empty server document `{"revision": 0}`: missing collections are allowed,
            // but any present collection key must be an array (or null).
            return (collectionKeys + ["documents", "deletedDocumentSourceKeys"]).allSatisfy { key in
                guard let value = dict[key], !(value is NSNull) else { return true }
                return value is [Any]
            }
        }
        return false
    }

    /// Reads only a valid positive acknowledged `revision` / `updatedAt` from a PUT response (never applies its contents).
    /// Rejects error envelopes such as `{"ok":false}` or missing/non-positive revisions.
    static func acknowledgement(from data: Data) -> (revision: Int, updatedAt: String?)? {
        guard !data.isEmpty,
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let ok = dict["ok"] as? NSNumber,
           CFGetTypeID(ok) == CFBooleanGetTypeID(),
           !ok.boolValue {
            return nil
        }
        if let err = dict["error"], !(err is NSNull) {
            if let s = err as? String {
                if !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
            } else if let n = err as? NSNumber {
                if CFGetTypeID(n) == CFBooleanGetTypeID() ? n.boolValue : n.intValue != 0 { return nil }
            } else {
                return nil
            }
        }
        let source = (dict["state"] as? [String: Any]).map { state -> [String: Any] in
            var merged = state
            if let rev = dict["revision"] { merged["revision"] = rev }
            return merged
        } ?? dict
        guard let number = source["revision"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              Double(number.intValue) == number.doubleValue,
              number.intValue > 0 else { return nil }
        return (number.intValue, source["updatedAt"] as? String)
    }

    // MARK: Three-Way Merge

    /// Merges `local` and `remote` against the last synced `base` (when known).
    /// - Items edited on either side keep the newest `updatedAt`.
    /// - Items deleted on one side and untouched on the other stay deleted.
    /// - Without a base, collections are unioned (nothing is ever silently dropped).
    /// - When `remoteHasDocuments == false` (legacy 2.0.0 payload omitting `"documents"`), local documents
    ///   and tombstones are preserved intact instead of treating omission as remote deletion (P0-1).
    /// - Tone and quiet hours prefer whichever side changed relative to base (local wins ties).
    static func merge(
        base rawBase: CloudSyncPayload?,
        local rawLocal: CloudSyncPayload,
        remote rawRemote: CloudSyncPayload,
        remoteHasDocuments: Bool = true
    ) -> CloudSyncPayload {
        // Align all three sides to whole-second timestamp precision for exact "untouched since base"
        // equality across local persistence relaunches, while preserving full-precision stamps for tie-breaking.
        let normBase = rawBase.map(normalized)
        let normLocal = normalized(rawLocal)
        let normRemote = normalized(rawRemote)
        var merged = rawLocal
        merged.revision = rawRemote.revision
        merged.updatedAt = rawRemote.updatedAt
        merged.channels = mergeCollection(
            normalizedBase: normBase?.channels,
            local: rawLocal.channels,
            normalizedLocal: normLocal.channels,
            remote: rawRemote.channels,
            normalizedRemote: normRemote.channels,
            id: { $0.id },
            stamp: { $0.updatedAt }
        )
        let activePrimaries = merged.channels
            .filter { $0.isPrimary && !$0.isArchived }
            .sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.id < $1.id
            }
        let hasArchivedPrimary = merged.channels.contains { $0.isPrimary && $0.isArchived }
        if activePrimaries.count > 1 || hasArchivedPrimary {
            let winner = activePrimaries.first?.id
            merged.channels = merged.channels.map { profile in
                var copy = profile
                if copy.isArchived || copy.id != winner {
                    copy.isPrimary = false
                }
                return copy
            }
        }
        merged.tasks = mergeCollection(
            normalizedBase: normBase?.tasks,
            local: rawLocal.tasks,
            normalizedLocal: normLocal.tasks,
            remote: rawRemote.tasks,
            normalizedRemote: normRemote.tasks,
            id: { $0.id.uuidString },
            stamp: { $0.updatedAt }
        ).sorted { $0.createdAt > $1.createdAt }
        merged.memories = mergeCollection(
            normalizedBase: normBase?.memories,
            local: rawLocal.memories,
            normalizedLocal: normLocal.memories,
            remote: rawRemote.memories,
            normalizedRemote: normRemote.memories,
            id: { $0.id.uuidString },
            stamp: { $0.updatedAt }
        )
        if remoteHasDocuments {
            let mergedDeletedKeys = mergeDeletedSourceKeys(
                base: normBase?.deletedDocumentSourceKeys,
                local: rawLocal.deletedDocumentSourceKeys,
                remote: rawRemote.deletedDocumentSourceKeys
            )
            let mergedDeletedSet = Set(mergedDeletedKeys)
            let localIDs = Set(rawLocal.documents.map(\.id))
            let remoteIDs = Set(rawRemote.documents.map(\.id))
            let baseNormByID = Dictionary((normBase?.documents ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let localNormByID = Dictionary(normLocal.documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let remoteNormByID = Dictionary(normRemote.documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let localDeletedSet = Set(rawLocal.deletedDocumentSourceKeys)
            let remoteDeletedSet = Set(rawRemote.deletedDocumentSourceKeys)

            let rawMergedDocs = mergeCollection(
                normalizedBase: normBase?.documents,
                local: rawLocal.documents,
                normalizedLocal: normLocal.documents,
                remote: rawRemote.documents,
                normalizedRemote: normRemote.documents,
                id: { $0.id.uuidString },
                stamp: { $0.updatedAt }
            )

            // Cross-device tombstone protection (P1-3): an un-synced history copy on one device must not
            // resurrect a document that the other device explicitly deleted and tombstoned.
            merged.documents = rawMergedDocs.filter { doc in
                guard let sk = doc.sourceKey, !sk.isEmpty, mergedDeletedSet.contains(sk) else {
                    return true
                }
                let inLocal = localIDs.contains(doc.id)
                let inRemote = remoteIDs.contains(doc.id)
                if inLocal && !inRemote && remoteDeletedSet.contains(sk) {
                    if normBase == nil { return false }
                    if let nb = baseNormByID[doc.id], nb == localNormByID[doc.id] { return false }
                }
                if inRemote && !inLocal && localDeletedSet.contains(sk) {
                    if normBase == nil { return false }
                    if let nb = baseNormByID[doc.id], nb == remoteNormByID[doc.id] { return false }
                }
                return true
            }.sorted(by: DocumentStore.sortComparator)
            merged.deletedDocumentSourceKeys = mergedDeletedKeys
        } else {
            // Legacy 2.0.0 payload omitted `"documents"`: keep same-account local documents & tombstones intact (P0-1).
            merged.documents = rawLocal.documents.sorted(by: DocumentStore.sortComparator)
            merged.deletedDocumentSourceKeys = DocumentStore.sanitizeDeletedSourceKeys(
                rawLocal.deletedDocumentSourceKeys + rawRemote.deletedDocumentSourceKeys
            )
        }
        if let normBase {
            let localToneChanged = normLocal.defaultTone != normBase.defaultTone
            merged.defaultTone = localToneChanged ? rawLocal.defaultTone : rawRemote.defaultTone
            let localQuietChanged = normLocal.quietHours != normBase.quietHours
            merged.quietHours = localQuietChanged ? rawLocal.quietHours : rawRemote.quietHours
        } else if rawRemote.revision == 0 && rawRemote.isEmpty {
            // Server was wiped to an empty rev-0 baseline: preserve local tone & quiet hours.
            merged.defaultTone = rawLocal.defaultTone
            merged.quietHours = rawLocal.quietHours
        } else {
            // First contact with populated server or restored backup: keep remote tone & quiet hours.
            merged.defaultTone = rawRemote.defaultTone
            merged.quietHours = rawRemote.quietHours
        }
        return merged
    }

    private static func mergeDeletedSourceKeys(base: [String]?, local: [String], remote: [String]) -> [String] {
        let cleanLocal = DocumentStore.sanitizeDeletedSourceKeys(local)
        let cleanRemote = DocumentStore.sanitizeDeletedSourceKeys(remote)
        guard let base else {
            return DocumentStore.sanitizeDeletedSourceKeys(cleanLocal + cleanRemote)
        }
        let baseSet = Set(DocumentStore.sanitizeDeletedSourceKeys(base))
        let localSet = Set(cleanLocal)
        let remoteSet = Set(cleanRemote)
        var kept: [String] = []
        var seen = Set<String>()

        for key in cleanLocal {
            guard seen.insert(key).inserted else { continue }
            // Keep if still present remotely, or newly added locally since base.
            if remoteSet.contains(key) || !baseSet.contains(key) {
                kept.append(key)
            }
        }
        for key in cleanRemote {
            guard seen.insert(key).inserted else { continue }
            // Keep if newly added remotely since base.
            if localSet.contains(key) || !baseSet.contains(key) {
                kept.append(key)
            }
        }
        return DocumentStore.sanitizeDeletedSourceKeys(kept)
    }

    private static func wholeSecond(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    /// Whole-second timestamp normalization (in-memory, zero JSON round-trip) so equality
    /// comparisons remain identical before and after local persistence relaunches.
    static func normalized(_ payload: CloudSyncPayload) -> CloudSyncPayload {
        var copy = payload
        copy.channels = payload.channels.map { ch in
            var c = ch
            c.updatedAt = wholeSecond(c.updatedAt)
            return c
        }
        copy.tasks = payload.tasks.map { task in
            UltronTask(
                id: task.id,
                title: task.title,
                note: task.note,
                status: task.status,
                channelID: task.channelID,
                channelName: task.channelName,
                sourceLinePreview: task.sourceLinePreview,
                dueLabel: task.dueLabel,
                createdAt: wholeSecond(task.createdAt),
                updatedAt: wholeSecond(task.updatedAt),
                resolvedAt: task.resolvedAt.map(wholeSecond),
                isStarred: task.isStarred
            )
        }
        copy.memories = payload.memories.map { mem in
            var m = mem
            m.updatedAt = wholeSecond(m.updatedAt)
            return m
        }
        copy.documents = payload.documents.map { doc in
            UltronDocument(
                id: doc.id,
                title: doc.title,
                kind: doc.kind,
                content: doc.content,
                channelID: doc.channelID,
                channelName: doc.channelName,
                sourceMessageID: doc.sourceMessageID,
                sourceKey: doc.sourceKey,
                linkedTaskID: doc.linkedTaskID,
                version: doc.version,
                previousVersions: doc.previousVersions.map { snap in
                    DocumentVersionSnapshot(
                        id: snap.id,
                        version: snap.version,
                        title: snap.title,
                        content: snap.content,
                        summary: snap.summary,
                        createdAt: wholeSecond(snap.createdAt)
                    )
                },
                pinned: doc.pinned,
                createdAt: wholeSecond(doc.createdAt),
                updatedAt: wholeSecond(doc.updatedAt)
            )
        }
        copy.deletedDocumentSourceKeys = DocumentStore.sanitizeDeletedSourceKeys(payload.deletedDocumentSourceKeys).sorted()
        return copy
    }

    private static func mergeCollection<T: Equatable>(
        normalizedBase: [T]?,
        local: [T],
        normalizedLocal: [T],
        remote: [T],
        normalizedRemote: [T],
        id: (T) -> String,
        stamp: (T) -> Date
    ) -> [T] {
        let baseNormMap = Dictionary((normalizedBase ?? []).map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        let localMap = Dictionary(local.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        let localNormMap = Dictionary(normalizedLocal.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        let remoteMap = Dictionary(remote.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })
        let remoteNormMap = Dictionary(normalizedRemote.map { (id($0), $0) }, uniquingKeysWith: { first, _ in first })

        var result: [T] = []
        var emitted = Set<String>()

        func resolve(_ key: String) -> T? {
            let l = localMap[key]
            let r = remoteMap[key]
            let nl = localNormMap[key]
            let nr = remoteNormMap[key]
            let nb = baseNormMap[key]
            switch (l, r) {
            case let (l?, r?):
                if nl == nr { return r }
                // True three-way: whichever side is untouched since base yields to the other side's edit.
                if let nb {
                    if nb == nl { return r }
                    if nb == nr { return l }
                }
                // Both edited: newest `updatedAt` wins, local on ties.
                return stamp(r) > stamp(l) ? r : l
            case let (l?, nil):
                // Remote deleted it if base had it and local did not touch it since.
                if let nb, nb == nl { return nil }
                return l
            case let (nil, r?):
                // Local deleted it if base had it and remote did not touch it since.
                if let nb, nb == nr { return nil }
                return r
            case (nil, nil):
                return nil
            }
        }

        for item in local {
            let key = id(item)
            guard emitted.insert(key).inserted else { continue }
            if let value = resolve(key) { result.append(value) }
        }
        var remoteOnly: [T] = []
        for item in remote {
            let key = id(item)
            guard emitted.insert(key).inserted else { continue }
            if let value = resolve(key) { remoteOnly.append(value) }
        }
        return remoteOnly + result
    }
}

/// Decodes arrays element-by-element, skipping malformed entries instead of failing the whole document.
private struct LossyArray<Element: Decodable>: Decodable {
    let elements: [Element]
    let droppedCount: Int

    private struct AnyDecodable: Decodable {
        // Accepts any JSON value so a malformed element is always consumed (the container always advances).
        init(from decoder: Decoder) throws {}
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var items: [Element] = []
        var dropped = 0
        while !container.isAtEnd {
            if let value = try? container.decode(Element.self) {
                items.append(value)
            } else {
                _ = try? container.decode(AnyDecodable.self)
                dropped += 1
            }
        }
        elements = items
        droppedCount = dropped
    }
}

// MARK: - Cloud Sync Engine

/// Silent, debounced cross-device sync of channels, tasks, memories, default tone and quiet hours through the private VPS.
/// Never presents UI errors: failures degrade to `.offline` and keep local changes queued until the next attempt.
@MainActor
final class CloudSyncEngine: ObservableObject {
    enum SyncStatus: Equatable {
        case idle
        case syncing
        case synced(Date)
        case offline
    }

    static let revisionStorageKey = "app.zhaoxi.ultron.cloudsync.revision.v1"
    static let lastSyncedStorageKey = "app.zhaoxi.ultron.cloudsync.lastSynced.v1"
    static let dirtyStorageKey = "app.zhaoxi.ultron.cloudsync.dirty.v1"
    static let baseStorageKey = "app.zhaoxi.ultron.cloudsync.base.v1"
    static let lastNamespaceStorageKey = "app.zhaoxi.ultron.cloudsync.lastNamespace.v1"
    static let loggedOutStorageKey = "app.zhaoxi.ultron.cloudsync.loggedOut.v1"
    static let foreignProtectionStorageKey = "app.zhaoxi.ultron.cloudsync.foreignProtection.v1"

    nonisolated static let safePayloadBudgetBytes: Int = 2_500_000

    @Published private(set) var status: SyncStatus = .idle
    @Published private(set) var revision: Int = 0
    @Published private(set) var lastSyncedAt: Date? = nil
    /// Local changes that have not been acknowledged by the VPS yet.
    @Published private(set) var hasPendingChanges = false
    /// Actionable human-readable sync notice (e.g. when documents exceed payload budget).
    @Published private(set) var syncWarning: String? = nil
    /// True when local documents exceed `safePayloadBudgetBytes` even after trimming version history.
    @Published private(set) var payloadBudgetExceeded = false

    /// Active identity namespace (endpoint host / account scope).
    private(set) var activeNamespace: String? = nil
    /// When true, local stores may belong to a prior account/endpoint: next pull treats cloud as authoritative
    /// and never auto-uploads leftover local data.
    private(set) var isProtectingForeignLocalData = false

    var statusSummary: String {
        if let syncWarning, !syncWarning.isEmpty {
            return syncWarning
        }
        switch status {
        case .idle: return hasPendingChanges ? "等待同步" : "尚未同步"
        case .syncing: return "正在同步…"
        case .synced: return hasPendingChanges ? "等待同步" : "已同步至 VPS"
        case .offline: return "离线暂存"
        }
    }

    let inMemory: Bool
    private let defaults: UserDefaults
    /// Debounce applied by `schedulePush` before writing to the VPS.
    var debounceInterval: Duration = .milliseconds(800)

    #if SESSION_TEST
    /// Deterministic hook invoked on MainActor right after `mergeOffMain` returns, before generation check (tests P0-2).
    var testOnMergeOffMainCompleted: (@MainActor (_ attempt: Int) async -> Void)?
    #endif

    private var base: CloudSyncPayload?
    private var baseLoadTask: Task<CloudSyncPayload?, Never>?
    private var baseLoadGeneration: UInt64 = 0
    private var mutationGeneration = 0
    private var syncGeneration: UInt64 = 0
    private var pushTask: Task<Void, Never>?
    private var operationTail: Task<Void, Never>?
    private weak var attachedDocuments: DocumentStore?
    private static let maxConflictRetries = 2
    private static let maxConcurrentMergeRetries = 3

    static func localNeedsMerge(
        local: CloudSyncPayload,
        base: CloudSyncPayload?,
        hasPendingChanges: Bool,
        payloadBudgetExceeded: Bool
    ) -> Bool {
        hasPendingChanges
            || payloadBudgetExceeded
            || (base == nil && !local.isEmpty)
            || (base.map { !local.hasSameContent(as: $0) } ?? false)
    }

    // In-memory namespace bookkeeping (mirrors persisted keys when `inMemory == true`).
    private struct MemoryNamespaceState {
        var revision: Int = 0
        var lastSyncedAt: Date? = nil
        var hasPendingChanges: Bool = false
        var base: CloudSyncPayload? = nil
    }
    private var memoryNamespaces: [String: MemoryNamespaceState] = [:]
    private var memoryLastSyncedNamespace: String? = nil
    private var memoryDidLogout: Bool = false

    init(inMemory: Bool = false, defaults: UserDefaults = .standard) {
        self.inMemory = inMemory
        self.defaults = defaults
        guard !inMemory else { return }
        isProtectingForeignLocalData = defaults.bool(forKey: Self.foreignProtectionStorageKey)
            || defaults.bool(forKey: Self.loggedOutStorageKey)
        revision = max(0, defaults.integer(forKey: Self.revisionStorageKey))
        if let stamp = defaults.object(forKey: Self.lastSyncedStorageKey) as? Double {
            lastSyncedAt = Date(timeIntervalSince1970: stamp)
        }
        hasPendingChanges = defaults.bool(forKey: Self.dirtyStorageKey)
        if let data = defaults.data(forKey: Self.baseStorageKey) {
            scheduleBaseDecode(from: data)
        }
    }

    // MARK: Namespace Isolation

    /// Normalizes a caller-supplied namespace (preserving any `#<account>` suffix while normalizing
    /// the endpoint host/port before `#`); empty input falls back to the configured endpoint host.
    static func normalizedNamespace(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmed.isEmpty {
            if let hashIndex = trimmed.firstIndex(of: "#") {
                let endpointPart = String(trimmed[..<hashIndex])
                let suffixPart = String(trimmed[trimmed.index(after: hashIndex)...])
                let normalizedHost: String
                if let url = MTLSConfigStore.normalizedEndpoint(endpointPart),
                   let host = url.host, !host.isEmpty {
                    if let port = url.port {
                        normalizedHost = "\(host.lowercased()):\(port)"
                    } else {
                        normalizedHost = host.lowercased()
                    }
                } else {
                    normalizedHost = endpointPart
                }
                if suffixPart.isEmpty {
                    return normalizedHost.isEmpty ? "default" : normalizedHost
                }
                return "\(normalizedHost)#\(suffixPart)"
            }
            if let url = MTLSConfigStore.normalizedEndpoint(trimmed),
               let host = url.host, !host.isEmpty {
                if let port = url.port { return "\(host.lowercased()):\(port)" }
                return host.lowercased()
            }
            return trimmed
        }
        if let url = MTLSConfigStore.normalizedEndpoint(MTLSConfigStore.load().endpoint),
           let host = url.host, !host.isEmpty {
            if let port = url.port { return "\(host.lowercased()):\(port)" }
            return host.lowercased()
        }
        if let authRoot = Site.normalizedRoot(Gateway.effectiveAuthRoot),
           let url = URL(string: authRoot),
           let host = url.host, !host.isEmpty {
            if let port = url.port { return "\(host.lowercased()):\(port)" }
            return host.lowercased()
        }
        return "default"
    }

    /// Builds an account-scoped namespace string from an endpoint/host and `Gateway.accountIdentifier`.
    static func resolvedNamespace(endpoint: String, accountIdentifier: String?) -> String {
        let baseHost = normalizedNamespace(endpoint)
        let suffix = accountIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let suffix, !suffix.isEmpty {
            return "\(baseHost)#\(suffix)"
        }
        return "\(baseHost)#signed-in"
    }

    /// Scopes sync bookkeeping (`revision`, `base`, `hasPendingChanges`) to an account / endpoint identity.
    /// Switching to a different identity from the last synced one (or logging in after `reset()`) enters
    /// foreign-data protection mode so leftover local records are never auto-uploaded into the new account.
    func configureNamespace(_ namespace: String) {
        let normalized = Self.normalizedNamespace(namespace)
        if activeNamespace == normalized {
            return
        }

        let previousActive = activeNamespace
        let lastSynced = loadLastSyncedNamespace()
        let loggedOut = loadDidLogout()

        syncGeneration &+= 1
        pushTask?.cancel()
        pushTask = nil
        operationTail?.cancel()
        operationTail = nil
        baseLoadTask?.cancel()
        baseLoadTask = nil

        let switchedFromSyncedIdentity = (lastSynced != nil && lastSynced != normalized)
        let switchedAfterActiveSync = (previousActive != nil && previousActive != normalized && (revision > 0 || base != nil))
        let enteringProtection = loggedOut || switchedFromSyncedIdentity || switchedAfterActiveSync

        activeNamespace = normalized
        status = .idle
        syncWarning = nil
        payloadBudgetExceeded = false

        if enteringProtection {
            setForeignLocalProtection(true)
            revision = 0
            lastSyncedAt = nil
            base = nil
            hasPendingChanges = false
            clearNamespaceStorage(for: normalized)
            attachedDocuments?.switchNamespace(normalized)
        } else {
            loadNamespaceState(for: normalized, allowLegacyFallback: lastSynced == nil)
            if let docs = attachedDocuments, docs.activeNamespace != normalized,
               (!docs.inMemory || docs.activeNamespace != nil) {
                docs.switchNamespace(normalized)
            }
        }
    }

    private func storageKey(_ baseKey: String, namespace: String? = nil) -> String {
        guard let ns = namespace ?? activeNamespace, !ns.isEmpty else {
            return baseKey
        }
        let digest = SHA256.hash(data: Data(ns.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return "\(baseKey).ns.\(digest)"
    }

    private func loadLastSyncedNamespace() -> String? {
        if inMemory { return memoryLastSyncedNamespace }
        return defaults.string(forKey: Self.lastNamespaceStorageKey)
    }

    private func recordSyncedNamespace() {
        guard let ns = activeNamespace, !ns.isEmpty else { return }
        if inMemory {
            memoryLastSyncedNamespace = ns
        } else {
            defaults.set(ns, forKey: Self.lastNamespaceStorageKey)
        }
    }

    private func loadDidLogout() -> Bool {
        if inMemory { return memoryDidLogout }
        return defaults.bool(forKey: Self.loggedOutStorageKey)
    }

    private func setDidLogout(_ value: Bool) {
        if inMemory {
            memoryDidLogout = value
        } else {
            defaults.set(value, forKey: Self.loggedOutStorageKey)
        }
    }

    private func setForeignLocalProtection(_ value: Bool) {
        isProtectingForeignLocalData = value
        guard !inMemory else { return }
        defaults.set(value, forKey: Self.foreignProtectionStorageKey)
    }

    private func clearForeignLocalProtection() {
        setForeignLocalProtection(false)
        setDidLogout(false)
    }

    private func clearNamespaceStorage(for namespace: String) {
        if inMemory {
            memoryNamespaces.removeValue(forKey: namespace)
            return
        }
        for key in [Self.revisionStorageKey, Self.lastSyncedStorageKey, Self.dirtyStorageKey, Self.baseStorageKey] {
            defaults.removeObject(forKey: storageKey(key, namespace: namespace))
        }
    }

    private func loadNamespaceState(for namespace: String, allowLegacyFallback: Bool) {
        if inMemory {
            if let saved = memoryNamespaces[namespace] {
                revision = saved.revision
                lastSyncedAt = saved.lastSyncedAt
                hasPendingChanges = saved.hasPendingChanges
                base = saved.base
            } else {
                revision = 0
                lastSyncedAt = nil
                hasPendingChanges = false
                base = nil
            }
            return
        }

        isProtectingForeignLocalData = defaults.bool(forKey: Self.foreignProtectionStorageKey)
            || defaults.bool(forKey: Self.loggedOutStorageKey)

        let revKey = storageKey(Self.revisionStorageKey, namespace: namespace)
        let syncedKey = storageKey(Self.lastSyncedStorageKey, namespace: namespace)
        let dirtyKey = storageKey(Self.dirtyStorageKey, namespace: namespace)
        let baseKey = storageKey(Self.baseStorageKey, namespace: namespace)

        let hasNamespacedData = defaults.object(forKey: revKey) != nil
            || defaults.object(forKey: syncedKey) != nil
            || defaults.object(forKey: dirtyKey) != nil
            || defaults.data(forKey: baseKey) != nil

        if hasNamespacedData {
            revision = max(0, defaults.integer(forKey: revKey))
            if let stamp = defaults.object(forKey: syncedKey) as? Double {
                lastSyncedAt = Date(timeIntervalSince1970: stamp)
            } else {
                lastSyncedAt = nil
            }
            hasPendingChanges = defaults.bool(forKey: dirtyKey)
            base = nil
            if let data = defaults.data(forKey: baseKey) {
                scheduleBaseDecode(from: data)
            }
            return
        }

        if allowLegacyFallback {
            let hasLegacy = defaults.object(forKey: Self.revisionStorageKey) != nil
                || defaults.object(forKey: Self.lastSyncedStorageKey) != nil
                || defaults.bool(forKey: Self.dirtyStorageKey)
                || defaults.data(forKey: Self.baseStorageKey) != nil
            if hasLegacy {
                revision = max(0, defaults.integer(forKey: Self.revisionStorageKey))
                if let stamp = defaults.object(forKey: Self.lastSyncedStorageKey) as? Double {
                    lastSyncedAt = Date(timeIntervalSince1970: stamp)
                } else {
                    lastSyncedAt = nil
                }
                hasPendingChanges = defaults.bool(forKey: Self.dirtyStorageKey)
                base = nil
                // Migrate legacy metadata into the namespaced keys.
                defaults.set(revision, forKey: revKey)
                if let lastSyncedAt {
                    defaults.set(lastSyncedAt.timeIntervalSince1970, forKey: syncedKey)
                }
                defaults.set(hasPendingChanges, forKey: dirtyKey)
                if let legacyBase = defaults.data(forKey: Self.baseStorageKey) {
                    defaults.set(legacyBase, forKey: baseKey)
                    scheduleBaseDecode(from: legacyBase)
                }
                return
            }
        }

        revision = 0
        lastSyncedAt = nil
        hasPendingChanges = false
        base = nil
    }

    private func scheduleBaseDecode(from data: Data) {
        let gen = syncGeneration
        baseLoadGeneration = gen
        baseLoadTask?.cancel()
        baseLoadTask = Task.detached(priority: .userInitiated) {
            try? CloudSyncPayload.decode(from: data)
        }
    }

    private func ensureBaseLoaded(generation gen: UInt64) async {
        guard let task = baseLoadTask else { return }
        let loadGen = baseLoadGeneration
        let decoded = await task.value
        guard gen == syncGeneration, loadGen == syncGeneration else { return }
        if base == nil {
            base = decoded
        }
        baseLoadTask = nil
    }

    // MARK: Wiring

    /// Convenience: routes every store's mutation hook into `schedulePush`. Call once after the stores exist.
    func attach(
        gateway: Gateway,
        channels: ChannelStore,
        tasks: TaskStore,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        documents: DocumentStore? = nil
    ) {
        attachedDocuments = documents
        let trigger: () -> Void = { [weak self, weak gateway, weak channels, weak tasks, weak memory, weak rhythm, weak documents] in
            guard let self, let gateway, let channels, let tasks, let memory, let rhythm else { return }
            self.schedulePush(
                gateway: gateway,
                channels: channels,
                tasks: tasks,
                memory: memory,
                rhythm: rhythm,
                documents: documents
            )
        }
        channels.onDidMutate = trigger
        tasks.onDidMutate = trigger
        memory.onDidMutate = trigger
        rhythm.onScheduleDidMutate = trigger
        documents?.onDidMutate = trigger
    }

    // MARK: Snapshot / Apply

    func localSnapshot(
        channels: ChannelStore,
        tasks: TaskStore,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        documents: DocumentStore? = nil
    ) -> CloudSyncPayload {
        CloudSyncPayload(
            revision: revision,
            updatedAt: CloudSyncPayload.isoString(from: Date()),
            channels: channels.exportProfiles(),
            tasks: tasks.exportTasks(),
            memories: memory.exportEntries(),
            defaultTone: memory.defaultTone,
            quietHours: rhythm.schedule,
            documents: documents?.exportDocuments() ?? [],
            deletedDocumentSourceKeys: documents?.exportDeletedSourceKeys() ?? []
        )
    }

    private func apply(
        _ payload: CloudSyncPayload,
        channels: ChannelStore,
        tasks: TaskStore,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        documents: DocumentStore? = nil
    ) {
        channels.applyCloudProfiles(payload.channels)
        tasks.applyCloudTasks(payload.tasks)
        memory.applyCloudState(entries: payload.memories, defaultTone: payload.defaultTone)
        rhythm.applyCloudSchedule(payload.quietHours)
        documents?.applyCloudState(
            documents: payload.documents,
            deletedSourceKeys: payload.deletedDocumentSourceKeys
        )
    }

    // MARK: Off-Main Document Workers (P1 #11, P1-8)

    private struct PreparedPushPayload: Sendable {
        let payload: CloudSyncPayload
        let body: String
        let byteCount: Int
        let trimmedVersionHistory: Bool
        let omittedDocumentsForBudget: Bool
    }

    private enum PayloadBudgetError: Error {
        case exceedsTransportLimit(actualBytes: Int, maxBytes: Int)
    }

    private nonisolated static func decodeAuthoritativeSnapshotOffMain(
        _ data: Data
    ) async throws -> CloudSyncPayload.DecodedSnapshot {
        try await Task.detached(priority: .userInitiated) {
            try CloudSyncPayload.decodeAuthoritativeSnapshot(from: data)
        }.value
    }

    private nonisolated static func mergeOffMain(
        base: CloudSyncPayload?,
        local: CloudSyncPayload,
        remote: CloudSyncPayload,
        remoteHasDocuments: Bool
    ) async -> (merged: CloudSyncPayload, matchesRemote: Bool) {
        await Task.detached(priority: .userInitiated) {
            let merged = CloudSyncPayload.merge(
                base: base,
                local: local,
                remote: remote,
                remoteHasDocuments: remoteHasDocuments
            )
            let matchesRemote = merged.hasSameContent(as: remote)
            return (merged, matchesRemote)
        }.value
    }

    /// Encodes a push payload off-main while enforcing `budgetBytes` (2.5 MB safe ceiling) and `maxTransportBytes`:
    /// 1. Encodes full payload as-is if within budget.
    /// 2. If over budget, progressively trims `previousVersions` snapshots across documents while keeping full current content.
    /// 3. If documents alone still exceed budget, falls back to syncing core collections omitting `"documents"` so basic data
    ///    never stalls (P1-8) and receivers preserve existing documents (P0-1).
    private nonisolated static func preparePushPayloadOffMain(
        _ payload: CloudSyncPayload,
        budgetBytes: Int,
        maxTransportBytes: Int
    ) async throws -> PreparedPushPayload {
        try await Task.detached(priority: .userInitiated) {
            let effectiveBudget = min(budgetBytes, maxTransportBytes)
            let fullData = try payload.encodedData()
            if fullData.count <= effectiveBudget {
                return PreparedPushPayload(
                    payload: payload,
                    body: String(decoding: fullData, as: UTF8.self),
                    byteCount: fullData.count,
                    trimmedVersionHistory: false,
                    omittedDocumentsForBudget: false
                )
            }

            // Tier 1: Auto-trim older `previousVersions` snapshots while keeping current document content complete.
            if payload.documents.contains(where: { !$0.previousVersions.isEmpty }) {
                for maxKeep in [3, 1, 0] {
                    var trimmed = payload
                    trimmed.documents = payload.documents.map { doc in
                        guard doc.previousVersions.count > maxKeep else { return doc }
                        var copy = doc
                        copy.previousVersions = maxKeep == 0 ? [] : Array(doc.previousVersions.prefix(maxKeep))
                        return copy
                    }
                    let trimmedData = try trimmed.encodedData()
                    if trimmedData.count <= effectiveBudget {
                        return PreparedPushPayload(
                            payload: trimmed,
                            body: String(decoding: trimmedData, as: UTF8.self),
                            byteCount: trimmedData.count,
                            trimmedVersionHistory: true,
                            omittedDocumentsForBudget: false
                        )
                    }
                }
            }

            // Tier 2: Documents alone exceed budget even with zero version snapshots.
            // Sync core collections without `"documents"` so tasks/channels/memories are never blocked.
            let basicData = try payload.encodedDataOmittingDocuments()
            if basicData.count <= maxTransportBytes {
                var basicPayload = payload
                basicPayload.documents = []
                basicPayload.deletedDocumentSourceKeys = []
                return PreparedPushPayload(
                    payload: basicPayload,
                    body: String(decoding: basicData, as: UTF8.self),
                    byteCount: basicData.count,
                    trimmedVersionHistory: true,
                    omittedDocumentsForBudget: true
                )
            }

            throw PayloadBudgetError.exceedsTransportLimit(actualBytes: basicData.count, maxBytes: maxTransportBytes)
        }.value
    }

    private nonisolated static func encodeDataOffMain(_ payload: CloudSyncPayload) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            try? payload.encodedData()
        }.value
    }

    /// Runs `mergeOffMain` and strictly verifies `mutationGeneration == capturedMutationGen` BEFORE applying.
    /// If local stores mutated while suspended, discards the stale merge, re-snapshots, and retries up to 3 times (P0-2).
    private func mergeAndApplySafely(
        base mergeBase: CloudSyncPayload?,
        remote: CloudSyncPayload,
        remoteHasDocuments: Bool,
        channels: ChannelStore,
        tasks: TaskStore,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        documents: DocumentStore?,
        generation gen: UInt64
    ) async -> (applied: Bool, merged: CloudSyncPayload?, matchesRemote: Bool, mutationGen: Int)? {
        for attempt in 0..<Self.maxConcurrentMergeRetries {
            guard gen == syncGeneration else { return nil }
            let capturedMutationGen = mutationGeneration
            let local = localSnapshot(
                channels: channels,
                tasks: tasks,
                memory: memory,
                rhythm: rhythm,
                documents: documents
            )
            let (merged, matchesRemote) = await Self.mergeOffMain(
                base: mergeBase,
                local: local,
                remote: remote,
                remoteHasDocuments: remoteHasDocuments
            )
            guard gen == syncGeneration else { return nil }
            #if SESSION_TEST
            if let hook = testOnMergeOffMainCompleted {
                await hook(attempt)
            }
            guard gen == syncGeneration else { return nil }
            #endif
            if mutationGeneration != capturedMutationGen {
                // Concurrent local mutation happened while `mergeOffMain` was suspended: discard stale merge & re-merge.
                continue
            }
            apply(merged, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm, documents: documents)
            return (applied: true, merged: merged, matchesRemote: matchesRemote, mutationGen: capturedMutationGen)
        }
        // Still actively mutating after 3 retries: refuse to overwrite fresh local edits with a stale merge.
        guard gen == syncGeneration else { return nil }
        return (applied: false, merged: nil, matchesRemote: false, mutationGen: mutationGeneration)
    }

    private func preservedRemoteForLegacyPull(
        _ remote: CloudSyncPayload,
        remoteHasDocuments: Bool,
        local: CloudSyncPayload
    ) -> CloudSyncPayload {
        guard !remoteHasDocuments else { return remote }
        var preserved = remote
        preserved.documents = local.documents
        preserved.deletedDocumentSourceKeys = local.deletedDocumentSourceKeys
        return preserved
    }

    // MARK: Pull

    /// Fetches the VPS document and silently reconciles it with the local stores:
    /// - under foreign-account protection -> cloud is strictly authoritative (never leaks old-account data);
    /// - server revision rollback (`0 < remote.revision < revision`) -> conservative union merge (`base = nil`) and push;
    /// - remote newer (or local empty while remote has data) -> applied locally (3-way merged if local has unpushed edits);
    /// - remote uninitialized (`revision == 0`) while local has data -> local is marked dirty and pushed to seed the VPS;
    /// - pending local edits -> pushed.
    func pull(
        gateway: Gateway,
        channels: ChannelStore,
        tasks: TaskStore,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        documents: DocumentStore? = nil
    ) async {
        let resolvedDocs = documents ?? attachedDocuments
        await enqueue { [weak self] gen in
            await self?.performPull(
                gateway: gateway, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm,
                documents: resolvedDocs,
                generation: gen
            )
        }
    }

    private func performPull(
        gateway: Gateway,
        channels: ChannelStore,
        tasks: TaskStore,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        documents: DocumentStore?,
        generation gen: UInt64
    ) async {
        guard gen == syncGeneration else { return }
        await ensureBaseLoaded(generation: gen)
        await documents?.ensureLoaded()
        guard gen == syncGeneration else { return }

        status = .syncing
        let remoteData: Data
        do {
            remoteData = try await gateway.fetchCloudState()
        } catch {
            guard gen == syncGeneration else { return }
            status = .offline
            return
        }
        guard gen == syncGeneration else { return }

        let remoteSnap: CloudSyncPayload.DecodedSnapshot
        do {
            remoteSnap = try await Self.decodeAuthoritativeSnapshotOffMain(remoteData)
        } catch {
            guard gen == syncGeneration else { return }
            if error is CloudSyncUnreadableData { syncWarning = CloudSyncUnreadableData.notice }
            status = .offline
            return
        }
        guard gen == syncGeneration else { return }
        let remote = remoteSnap.payload

        // Foreign-account / post-logout protection (P0 #3): cloud is authoritative, even when empty.
        if isProtectingForeignLocalData {
            apply(remote, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm, documents: documents)
            revision = remote.revision
            base = remote
            syncWarning = nil
            payloadBudgetExceeded = false
            clearForeignLocalProtection()
            recordSyncedNamespace()
            markClean(generation: mutationGeneration)
            await markSynced(generation: gen)
            return
        }

        let currentMutationGen = mutationGeneration
        let local = localSnapshot(channels: channels, tasks: tasks, memory: memory, rhythm: rhythm, documents: documents)

        // Server revision rollback / lineage discontinuity (P0 #5).
        if remote.revision < revision {
            if remote.revision == 0 && remote.isEmpty {
                if !local.isEmpty {
                    setPendingChanges(true)
                    await performPush(
                        gateway: gateway, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm,
                        documents: documents,
                        generation: gen,
                        overrideBaseRevision: 0,
                        forceNilMergeBase: true
                    )
                    return
                }
                revision = 0
                base = remote
                syncWarning = nil
                payloadBudgetExceeded = false
                recordSyncedNamespace()
                markClean(generation: currentMutationGen)
                await markSynced(generation: gen)
                return
            }

            // Restored backup (remote.revision > 0 and < local revision): union merge conservatively with base = nil.
            guard let outcome = await mergeAndApplySafely(
                base: nil,
                remote: remote,
                remoteHasDocuments: remoteSnap.hasDocumentsField,
                channels: channels,
                tasks: tasks,
                memory: memory,
                rhythm: rhythm,
                documents: documents,
                generation: gen
            ) else { return }
            guard outcome.applied else {
                setPendingChanges(true)
                status = .idle
                return
            }
            if outcome.matchesRemote && !hasPendingChanges && mutationGeneration == outcome.mutationGen {
                revision = remote.revision
                base = outcome.merged ?? remote
                syncWarning = nil
                payloadBudgetExceeded = false
                recordSyncedNamespace()
                markClean(generation: outcome.mutationGen)
                await markSynced(generation: gen)
            } else {
                setPendingChanges(true)
                await performPush(
                    gateway: gateway, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm,
                    documents: documents,
                    generation: gen,
                    overrideBaseRevision: remote.revision,
                    forceNilMergeBase: true
                )
            }
            return
        }

        // Empty uninitialized server at rev 0.
        if remote.revision == 0 && remote.isEmpty {
            if !local.isEmpty {
                // Persist dirty before starting reseeding upload (P0 #2).
                setPendingChanges(true)
                await performPush(
                    gateway: gateway, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm,
                    documents: documents,
                    generation: gen,
                    overrideBaseRevision: 0,
                    forceNilMergeBase: false
                )
                return
            }
            revision = 0
            base = remote
            syncWarning = nil
            payloadBudgetExceeded = false
            recordSyncedNamespace()
            markClean(generation: currentMutationGen)
            await markSynced(generation: gen)
            return
        }

        // A device that has never synced (no base) but holds data must merge, never be overwritten.
        let localNeedsMerge = Self.localNeedsMerge(
            local: local,
            base: base,
            hasPendingChanges: hasPendingChanges,
            payloadBudgetExceeded: payloadBudgetExceeded
        )

        if remote.revision > revision || (local.isEmpty && !remote.isEmpty && !hasPendingChanges) {
            if localNeedsMerge {
                let mergeBase = base
                guard let outcome = await mergeAndApplySafely(
                    base: mergeBase,
                    remote: remote,
                    remoteHasDocuments: remoteSnap.hasDocumentsField,
                    channels: channels,
                    tasks: tasks,
                    memory: memory,
                    rhythm: rhythm,
                    documents: documents,
                    generation: gen
                ) else { return }
                guard outcome.applied else {
                    setPendingChanges(true)
                    status = .idle
                    return
                }
                if outcome.matchesRemote && mutationGeneration == outcome.mutationGen {
                    revision = remote.revision
                    base = outcome.merged ?? remote
                    syncWarning = nil
                    payloadBudgetExceeded = false
                    recordSyncedNamespace()
                    markClean(generation: outcome.mutationGen)
                    await markSynced(generation: gen)
                } else {
                    // Persist dirty before upload; only advance confirmed revision/base after PUT ack (P0 #2).
                    setPendingChanges(true)
                    await performPush(
                        gateway: gateway, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm,
                        documents: documents,
                        generation: gen,
                        overrideBaseRevision: remote.revision,
                        forceNilMergeBase: mergeBase == nil
                    )
                }
            } else {
                // Preserve same-account local documents when a legacy 2.0.0 payload omits `"documents"` (P0-1).
                let effectiveRemote = preservedRemoteForLegacyPull(
                    remote,
                    remoteHasDocuments: remoteSnap.hasDocumentsField,
                    local: local
                )
                apply(effectiveRemote, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm, documents: documents)
                revision = effectiveRemote.revision
                base = effectiveRemote
                syncWarning = nil
                payloadBudgetExceeded = false
                recordSyncedNamespace()
                await markSynced(generation: gen)
            }
            return
        }

        if hasPendingChanges {
            await performPush(
                gateway: gateway, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm,
                documents: documents,
                generation: gen
            )
            return
        }

        base = preservedRemoteForLegacyPull(remote, remoteHasDocuments: remoteSnap.hasDocumentsField, local: local)
        if !payloadBudgetExceeded {
            syncWarning = nil
        }
        recordSyncedNamespace()
        await markSynced(generation: gen)
    }

    // MARK: Push

    /// Debounces (800 ms) and pushes the latest local state to `PUT /api/ultron-sync/state`.
    /// On `409` the server document is 3-way merged and the push retried; offline failures stay queued silently.
    func schedulePush(
        gateway: Gateway,
        channels: ChannelStore,
        tasks: TaskStore,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        documents: DocumentStore? = nil
    ) {
        let resolvedDocs = documents ?? attachedDocuments
        mutationGeneration &+= 1
        setPendingChanges(true)
        if case .synced = status {
            status = .idle
        }
        pushTask?.cancel()
        let delay = debounceInterval
        let scheduledGen = syncGeneration
        pushTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.syncGeneration == scheduledGen else { return }
            await self.enqueue { [weak self] gen in
                // Re-check dirtiness before uploading so an intervening pull/flush eliminates redundant PUTs (P2 #18).
                guard let self, gen == scheduledGen, self.hasPendingChanges else { return }
                await self.performPush(
                    gateway: gateway, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm,
                    documents: resolvedDocs,
                    generation: gen
                )
            }
        }
    }

    /// Pushes immediately (skipping the debounce), e.g. when the app moves to background.
    func flush(
        gateway: Gateway,
        channels: ChannelStore,
        tasks: TaskStore,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        documents: DocumentStore? = nil
    ) async {
        let resolvedDocs = documents ?? attachedDocuments
        pushTask?.cancel()
        pushTask = nil
        guard hasPendingChanges else { return }
        await enqueue { [weak self] gen in
            guard let self, self.hasPendingChanges else { return }
            await self.performPush(
                gateway: gateway, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm,
                documents: resolvedDocs,
                generation: gen
            )
        }
    }

    private func performPush(
        gateway: Gateway,
        channels: ChannelStore,
        tasks: TaskStore,
        memory: MemoryStore,
        rhythm: LifeRhythmStore,
        documents: DocumentStore?,
        generation gen: UInt64,
        attempt: Int = 0,
        overrideBaseRevision: Int? = nil,
        forceNilMergeBase: Bool = false
    ) async {
        guard gen == syncGeneration else { return }
        // Never upload leftover local data before the new identity reconciles via pull (P0 #3).
        guard !isProtectingForeignLocalData else {
            status = .offline
            return
        }
        await ensureBaseLoaded(generation: gen)
        await documents?.ensureLoaded()
        guard gen == syncGeneration else { return }

        // Always persist dirty flag before starting any upload (P0 #2).
        setPendingChanges(true)

        let mutationGen = mutationGeneration
        var outgoing = localSnapshot(channels: channels, tasks: tasks, memory: memory, rhythm: rhythm, documents: documents)
        if let overrideBaseRevision {
            outgoing.revision = overrideBaseRevision
        }
        let sentBaseRevision = outgoing.revision

        status = .syncing
        let prepared: PreparedPushPayload
        do {
            prepared = try await Self.preparePushPayloadOffMain(
                outgoing,
                budgetBytes: Self.safePayloadBudgetBytes,
                maxTransportBytes: DirectMTLSChannel.maxBytes
            )
        } catch PayloadBudgetError.exceedsTransportLimit {
            guard gen == syncGeneration else { return }
            payloadBudgetExceeded = true
            syncWarning = "同步数据超出体积上限，请精简旧记录"
            status = .idle
            return
        } catch {
            guard gen == syncGeneration else { return }
            status = .offline
            return
        }
        guard gen == syncGeneration else { return }

        do {
            let reply = try await gateway.pushCloudState(prepared.body)
            guard gen == syncGeneration else { return }
            // Strictly require a valid positive revision strictly advancing sentBaseRevision (P1 #8).
            guard let ack = CloudSyncPayload.acknowledgement(from: reply),
                  ack.revision > 0,
                  ack.revision > sentBaseRevision else {
                status = .offline
                return
            }
            revision = ack.revision
            var stored = prepared.payload
            stored.revision = ack.revision
            stored.updatedAt = ack.updatedAt ?? outgoing.updatedAt
            if prepared.omittedDocumentsForBudget {
                // Keep prior synced document baseline intact so future merges never mistake omission for deletion.
                stored.documents = base?.documents ?? []
                stored.deletedDocumentSourceKeys = base?.deletedDocumentSourceKeys ?? []
                base = stored
                payloadBudgetExceeded = true
                syncWarning = "文档总大小超出同步上限，基础数据已同步"
                recordSyncedNamespace()
                markClean(generation: mutationGen)
                lastSyncedAt = Date()
                status = .idle
                await persistState(generation: gen)
            } else {
                base = stored
                payloadBudgetExceeded = false
                syncWarning = nil
                recordSyncedNamespace()
                markClean(generation: mutationGen)
                await markSynced(generation: gen)
            }
        } catch CloudSyncTransportError.conflict(let serverData) {
            guard gen == syncGeneration else { return }
            guard attempt < Self.maxConflictRetries else {
                status = .offline
                return
            }
            // Only accept a 409 payload if it is an authoritative full snapshot; otherwise GET full state (P0 #1).
            let remoteSnap: CloudSyncPayload.DecodedSnapshot
            if let decoded = try? await Self.decodeAuthoritativeSnapshotOffMain(serverData) {
                guard gen == syncGeneration else { return }
                remoteSnap = decoded
            } else {
                guard gen == syncGeneration else { return }
                let fetchedData: Data
                do {
                    fetchedData = try await gateway.fetchCloudState()
                } catch {
                    guard gen == syncGeneration else { return }
                    status = .offline
                    return
                }
                guard gen == syncGeneration else { return }
                do {
                    remoteSnap = try await Self.decodeAuthoritativeSnapshotOffMain(fetchedData)
                } catch {
                    guard gen == syncGeneration else { return }
                    if error is CloudSyncUnreadableData { syncWarning = CloudSyncUnreadableData.notice }
                    status = .offline
                    return
                }
                guard gen == syncGeneration else { return }
            }

            let remote = remoteSnap.payload
            let isRollback = remote.revision < revision
            let mergeBase: CloudSyncPayload? = (forceNilMergeBase || isRollback) ? nil : base
            guard let outcome = await mergeAndApplySafely(
                base: mergeBase,
                remote: remote,
                remoteHasDocuments: remoteSnap.hasDocumentsField,
                channels: channels,
                tasks: tasks,
                memory: memory,
                rhythm: rhythm,
                documents: documents,
                generation: gen
            ) else { return }
            guard outcome.applied else {
                setPendingChanges(true)
                status = .idle
                return
            }
            if outcome.matchesRemote && mutationGeneration == outcome.mutationGen {
                revision = remote.revision
                base = outcome.merged ?? remote
                syncWarning = nil
                payloadBudgetExceeded = false
                recordSyncedNamespace()
                markClean(generation: outcome.mutationGen)
                await markSynced(generation: gen)
                return
            }
            // Keep hasPendingChanges = true (already persisted); retry PUT against remote.revision.
            await performPush(
                gateway: gateway, channels: channels, tasks: tasks, memory: memory, rhythm: rhythm,
                documents: documents,
                generation: gen,
                attempt: attempt + 1,
                overrideBaseRevision: remote.revision,
                forceNilMergeBase: mergeBase == nil
            )
        } catch {
            guard gen == syncGeneration else { return }
            status = .offline
        }
    }

    // MARK: Serialization & Persistence

    private func enqueue(_ operation: @escaping @MainActor (UInt64) async -> Void) async {
        let enqueuedGen = syncGeneration
        let previous = operationTail
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.syncGeneration == enqueuedGen else { return }
            await operation(enqueuedGen)
        }
        operationTail = task
        await task.value
    }

    private func markSynced(generation gen: UInt64) async {
        guard gen == syncGeneration else { return }
        let now = Date()
        lastSyncedAt = now
        status = .synced(now)
        await persistState(generation: gen)
    }

    private func markClean(generation: Int) {
        guard generation == mutationGeneration else { return }
        setPendingChanges(false)
    }

    private func setPendingChanges(_ value: Bool) {
        let changed = (hasPendingChanges != value)
        hasPendingChanges = value
        if inMemory {
            if let ns = activeNamespace {
                var state = memoryNamespaces[ns] ?? MemoryNamespaceState()
                state.hasPendingChanges = value
                memoryNamespaces[ns] = state
            }
            return
        }
        if changed || value {
            defaults.set(value, forKey: storageKey(Self.dirtyStorageKey))
        }
    }

    private func persistState(generation gen: UInt64) async {
        guard gen == syncGeneration else { return }
        if inMemory {
            if let ns = activeNamespace {
                memoryNamespaces[ns] = MemoryNamespaceState(
                    revision: revision,
                    lastSyncedAt: lastSyncedAt,
                    hasPendingChanges: hasPendingChanges,
                    base: base
                )
            }
            return
        }
        let revKey = storageKey(Self.revisionStorageKey)
        let syncedKey = storageKey(Self.lastSyncedStorageKey)
        let dirtyKey = storageKey(Self.dirtyStorageKey)
        let baseKey = storageKey(Self.baseStorageKey)
        let capturedRevision = revision
        let capturedSyncedAt = lastSyncedAt
        let capturedDirty = hasPendingChanges
        let capturedBase = base

        defaults.set(capturedRevision, forKey: revKey)
        if let capturedSyncedAt {
            defaults.set(capturedSyncedAt.timeIntervalSince1970, forKey: syncedKey)
        }
        defaults.set(capturedDirty, forKey: dirtyKey)

        if let capturedBase {
            let encoded = await Self.encodeDataOffMain(capturedBase)
            guard gen == syncGeneration else { return }
            if let encoded {
                defaults.set(encoded, forKey: baseKey)
            }
        }
    }

    /// Forgets all sync bookkeeping (e.g. on logout), invalidates any in-flight sync work,
    /// and marks the logout boundary so a subsequent login never leaks leftover local data.
    /// Never touches the VPS.
    func reset() {
        syncGeneration &+= 1
        pushTask?.cancel()
        pushTask = nil
        operationTail?.cancel()
        operationTail = nil
        baseLoadTask?.cancel()
        baseLoadTask = nil

        let previousNamespace = activeNamespace
        activeNamespace = nil
        revision = 0
        lastSyncedAt = nil
        base = nil
        status = .idle
        hasPendingChanges = false
        syncWarning = nil
        payloadBudgetExceeded = false
        setDidLogout(true)
        setForeignLocalProtection(true)
        attachedDocuments?.resetForLogout()

        if inMemory {
            if let previousNamespace {
                memoryNamespaces.removeValue(forKey: previousNamespace)
            }
            return
        }
        if let previousNamespace {
            clearNamespaceStorage(for: previousNamespace)
        }
        for key in [Self.revisionStorageKey, Self.lastSyncedStorageKey, Self.dirtyStorageKey, Self.baseStorageKey] {
            defaults.removeObject(forKey: key)
        }
    }

    #if DEBUG
    /// Populates in-memory preview state only. Never touches `UserDefaults` or the network.
    func seedPreview(status: SyncStatus, revision: Int = 3) {
        guard inMemory else { return }
        self.status = status
        self.revision = max(0, revision)
        if case .synced(let date) = status {
            lastSyncedAt = date
        }
    }
    #endif
}
