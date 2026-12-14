import Foundation
import Combine

// MARK: - Document Paragraph Annotation Model

/// A user-authored revision opinion anchored to a specific paragraph, list item, heading, quote, or code block.
struct DocumentParagraphAnnotation: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    let documentID: UUID
    /// Quoted original text of the target block in the document.
    var excerpt: String
    /// 0-based disambiguator when identical excerpts appear multiple times in the same document.
    var occurrenceIndex: Int
    /// User's requested revision opinion for this block.
    var comment: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        documentID: UUID,
        excerpt: String,
        occurrenceIndex: Int = 0,
        comment: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.documentID = documentID
        self.excerpt = excerpt
        self.occurrenceIndex = max(0, occurrenceIndex)
        self.comment = comment
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, documentID, excerpt, occurrenceIndex, comment, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        documentID = try c.decode(UUID.self, forKey: .documentID)
        excerpt = (try? c.decodeIfPresent(String.self, forKey: .excerpt)) ?? ""
        occurrenceIndex = max(0, (try? c.decodeIfPresent(Int.self, forKey: .occurrenceIndex)) ?? 0)
        comment = (try? c.decodeIfPresent(String.self, forKey: .comment)) ?? ""
        let now = Date()
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? now
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? createdAt
    }
}

// MARK: - Annotation Add Result & Block Matching Types

enum DocumentAnnotationAddResult: Equatable, Sendable {
    case added(DocumentParagraphAnnotation)
    case emptyExcerpt
    case emptyComment
    case limitReached(maxCount: Int)
}

struct DocumentAnnotatableBlock: Equatable, Sendable {
    let key: String
    let text: String
}

struct DocumentAnnotationMatchResult: Equatable, Sendable {
    var annotationsByBlockKey: [String: [DocumentParagraphAnnotation]]
    var unmatchedAnnotations: [DocumentParagraphAnnotation]
    var matchedAnnotationIDs: Set<UUID>
    var occurrenceByBlockKey: [String: Int]

    var unmatchedCount: Int {
        unmatchedAnnotations.count
    }

    func annotations(forBlockKey key: String) -> [DocumentParagraphAnnotation] {
        annotationsByBlockKey[key] ?? []
    }

    func occurrenceIndex(forBlockKey key: String) -> Int {
        occurrenceByBlockKey[key] ?? 0
    }

    func isMatched(_ annotationID: UUID) -> Bool {
        matchedAnnotationIDs.contains(annotationID)
    }
}

// MARK: - Per-Document Annotation Store (UserDefaults-Backed)

@MainActor
final class DocumentAnnotationStore: ObservableObject {
    nonisolated static let maxAnnotationsPerDocument = 20
    nonisolated static let maxExcerptLength = 2000
    nonisolated static let maxCommentLength = 1000
    nonisolated static let storageKeyPrefix = "app.zhaoxi.personal.documentAnnotations.v1."

    nonisolated static var isRunningForPreviews: Bool {
        ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

    @Published private(set) var annotations: [DocumentParagraphAnnotation] = []
    private(set) var documentID: UUID
    let inMemory: Bool

    private let userDefaults: UserDefaults

    init(
        documentID: UUID,
        inMemory: Bool = false,
        userDefaults: UserDefaults = .standard
    ) {
        self.documentID = documentID
        self.inMemory = inMemory || Self.isRunningForPreviews
        self.userDefaults = userDefaults
        if !self.inMemory {
            self.annotations = Self.loadAnnotations(for: documentID, from: userDefaults)
        }
    }

    var canAddMore: Bool {
        annotations.count < Self.maxAnnotationsPerDocument
    }

    var remainingCapacity: Int {
        max(0, Self.maxAnnotationsPerDocument - annotations.count)
    }

    func switchDocument(_ newDocumentID: UUID) {
        guard newDocumentID != documentID else { return }
        documentID = newDocumentID
        if inMemory {
            annotations = []
        } else {
            annotations = Self.loadAnnotations(for: newDocumentID, from: userDefaults)
        }
    }

    func reload() {
        guard !inMemory else { return }
        annotations = Self.loadAnnotations(for: documentID, from: userDefaults)
    }

    @discardableResult
    func add(
        excerpt: String,
        occurrenceIndex: Int = 0,
        comment: String
    ) -> DocumentAnnotationAddResult {
        guard annotations.count < Self.maxAnnotationsPerDocument else {
            return .limitReached(maxCount: Self.maxAnnotationsPerDocument)
        }
        let cleanExcerpt = Self.sanitize(excerpt, limit: Self.maxExcerptLength)
        guard !cleanExcerpt.isEmpty else {
            return .emptyExcerpt
        }
        let cleanComment = Self.sanitize(comment, limit: Self.maxCommentLength)
        guard !cleanComment.isEmpty else {
            return .emptyComment
        }

        let now = Date()
        let annotation = DocumentParagraphAnnotation(
            id: UUID(),
            documentID: documentID,
            excerpt: cleanExcerpt,
            occurrenceIndex: max(0, occurrenceIndex),
            comment: cleanComment,
            createdAt: now,
            updatedAt: now
        )
        annotations.append(annotation)
        persist()
        return .added(annotation)
    }

    @discardableResult
    func update(id: UUID, comment: String) -> Bool {
        let cleanComment = Self.sanitize(comment, limit: Self.maxCommentLength)
        guard !cleanComment.isEmpty else { return false }
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return false }
        if annotations[index].comment == cleanComment {
            return true
        }
        annotations[index].comment = cleanComment
        annotations[index].updatedAt = Date()
        persist()
        return true
    }

    func delete(id: UUID) {
        let before = annotations.count
        annotations.removeAll { $0.id == id }
        if annotations.count != before {
            persist()
        }
    }

    func clearAll() {
        let hadItems = !annotations.isEmpty
        if hadItems {
            annotations = []
        }
        persist()
    }

    // MARK: - Matching & Revision Instruction Builder

    nonisolated static func normalizeExcerpt(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Matches pending annotations to current document blocks by normalized excerpt (with occurrence tie-breaking).
    /// Annotations whose excerpt no longer exists in the current document are returned in `unmatchedAnnotations`.
    nonisolated static func match(
        annotations: [DocumentParagraphAnnotation],
        against blocks: [DocumentAnnotatableBlock]
    ) -> DocumentAnnotationMatchResult {
        var blockKeysByNormalizedText: [String: [String]] = [:]
        var occurrenceByBlockKey: [String: Int] = Dictionary(minimumCapacity: blocks.count)

        for block in blocks {
            let normalized = sanitize(block.text, limit: maxExcerptLength)
            guard !normalized.isEmpty else { continue }
            let occurrence = blockKeysByNormalizedText[normalized, default: []].count
            blockKeysByNormalizedText[normalized, default: []].append(block.key)
            occurrenceByBlockKey[block.key] = occurrence
        }

        var annotationsByBlockKey: [String: [DocumentParagraphAnnotation]] = [:]
        var unmatched: [DocumentParagraphAnnotation] = []
        var matchedIDs = Set<UUID>()

        for annotation in annotations {
            let normalized = normalizeExcerpt(annotation.excerpt)
            if !normalized.isEmpty,
               let candidates = blockKeysByNormalizedText[normalized],
               !candidates.isEmpty {
                let targetKey: String
                if annotation.occurrenceIndex >= 0 && annotation.occurrenceIndex < candidates.count {
                    targetKey = candidates[annotation.occurrenceIndex]
                } else {
                    targetKey = candidates[0]
                }
                annotationsByBlockKey[targetKey, default: []].append(annotation)
                matchedIDs.insert(annotation.id)
            } else {
                unmatched.append(annotation)
            }
        }

        return DocumentAnnotationMatchResult(
            annotationsByBlockKey: annotationsByBlockKey,
            unmatchedAnnotations: unmatched,
            matchedAnnotationIDs: matchedIDs,
            occurrenceByBlockKey: occurrenceByBlockKey
        )
    }

    /// Combines all pending annotations into a single revision instruction routed through `onRequestRevision`.
    nonisolated static func buildRevisionInstruction(from annotations: [DocumentParagraphAnnotation]) -> String {
        let validPairs: [(excerpt: String, comment: String)] = annotations.compactMap { item in
            let excerpt = normalizeExcerpt(item.excerpt)
            let comment = normalizeExcerpt(item.comment)
            guard !excerpt.isEmpty, !comment.isEmpty else { return nil }
            return (excerpt, comment)
        }
        guard !validPairs.isEmpty else { return "" }

        let entries = validPairs.enumerated().map { index, pair in
            "\(index + 1). 原文：\(pair.excerpt)\n意见：\(pair.comment)"
        }
        return entries.joined(separator: "\n\n") + "\n\n只改被点到的地方，其余保持原样"
    }

    // MARK: - Persistence Helpers

    nonisolated static func storageKey(for documentID: UUID) -> String {
        storageKeyPrefix + documentID.uuidString.lowercased()
    }

    nonisolated static func clearPersistedAnnotations(
        for documentID: UUID,
        userDefaults: UserDefaults = .standard,
        inMemory: Bool = false
    ) {
        guard !inMemory && !isRunningForPreviews else { return }
        userDefaults.removeObject(forKey: storageKey(for: documentID))
    }

    private func persist() {
        guard !inMemory else { return }
        let key = Self.storageKey(for: documentID)
        if annotations.isEmpty {
            userDefaults.removeObject(forKey: key)
            return
        }
        let capped = Array(annotations.prefix(Self.maxAnnotationsPerDocument))
        if let data = try? Self.makeEncoder().encode(capped) {
            userDefaults.set(data, forKey: key)
        }
    }

    private nonisolated static func loadAnnotations(
        for documentID: UUID,
        from userDefaults: UserDefaults
    ) -> [DocumentParagraphAnnotation] {
        let key = storageKey(for: documentID)
        guard let data = userDefaults.data(forKey: key), !data.isEmpty else {
            return []
        }
        guard let decoded = try? makeDecoder().decode([DocumentParagraphAnnotation].self, from: data) else {
            return []
        }
        var seen = Set<UUID>()
        var valid: [DocumentParagraphAnnotation] = []
        valid.reserveCapacity(min(decoded.count, maxAnnotationsPerDocument))
        for item in decoded {
            guard item.documentID == documentID, seen.insert(item.id).inserted else { continue }
            let cleanExcerpt = sanitize(item.excerpt, limit: maxExcerptLength)
            let cleanComment = sanitize(item.comment, limit: maxCommentLength)
            guard !cleanExcerpt.isEmpty, !cleanComment.isEmpty else { continue }
            valid.append(DocumentParagraphAnnotation(
                id: item.id,
                documentID: item.documentID,
                excerpt: cleanExcerpt,
                occurrenceIndex: max(0, item.occurrenceIndex),
                comment: cleanComment,
                createdAt: item.createdAt,
                updatedAt: item.updatedAt
            ))
            if valid.count >= maxAnnotationsPerDocument {
                break
            }
        }
        return valid
    }

    private nonisolated static func sanitize(_ raw: String, limit: Int) -> String {
        let normalized = normalizeExcerpt(raw)
        guard !normalized.isEmpty else { return "" }
        return normalized.count <= limit ? normalized : String(normalized.prefix(limit))
    }

    private nonisolated static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private nonisolated static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
