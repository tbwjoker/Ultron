import Foundation
import Combine
import CryptoKit

// MARK: - Document Kind

enum DocumentKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case checklist
    case plan
    case note
    case draft
    case code

    var id: String { rawValue }

    var title: String {
        switch self {
        case .checklist: return "清单"
        case .plan: return "方案"
        case .note: return "纪要"
        case .draft: return "草稿"
        case .code: return "代码"
        }
    }

    var icon: String {
        switch self {
        case .checklist: return "checklist"
        case .plan: return "map"
        case .note: return "doc.text"
        case .draft: return "doc.richtext"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let raw = try? container.decode(String.self) {
            let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self = DocumentKind(rawValue: normalized) ?? .note
        } else {
            self = .note
        }
    }

    fileprivate static func parseMarkupAttribute(_ raw: String?) -> DocumentKind? {
        guard let raw else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        if let direct = DocumentKind(rawValue: normalized) {
            return direct
        }
        switch normalized {
        case "清单", "todo", "todos", "list", "tasks":
            return .checklist
        case "方案", "计划", "roadmap", "proposal", "guide":
            return .plan
        case "纪要", "笔记", "notes", "summary", "memo", "minutes":
            return .note
        case "草稿", "邮件", "文案", "email", "letter", "copy":
            return .draft
        case "代码", "脚本", "snippet", "script", "config":
            return .code
        default:
            return nil
        }
    }
}

// MARK: - Document Version Snapshot

struct DocumentVersionSnapshot: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let version: Int
    let title: String
    let content: String
    let summary: String?
    let createdAt: Date

    init(
        id: UUID = UUID(),
        version: Int,
        title: String,
        content: String,
        summary: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.version = max(1, version)
        self.title = title
        self.content = content
        self.summary = summary
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, version, title, content, summary, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        version = max(1, (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        content = (try? c.decodeIfPresent(String.self, forKey: .content)) ?? ""
        summary = try? c.decodeIfPresent(String.self, forKey: .summary)
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
    }
}

// MARK: - Ultron Document Model

struct UltronDocument: Identifiable, Codable, Equatable, Sendable {
    static let maxVersionHistory = 6

    private struct CachedChecklistProgress: Equatable, Sendable {
        var completed: Int
        var total: Int
    }

    let id: UUID
    var title: String
    var kind: DocumentKind
    var content: String {
        didSet {
            if content != oldValue {
                cachedChecklistProgress = Self.computeChecklistProgress(in: content)
            }
        }
    }
    var channelID: String?
    var channelName: String?
    var sourceMessageID: String?
    var sourceKey: String? = nil
    var linkedTaskID: UUID?
    var version: Int
    var previousVersions: [DocumentVersionSnapshot]
    var pinned: Bool
    var createdAt: Date
    var updatedAt: Date
    private var cachedChecklistProgress: CachedChecklistProgress

    init(
        id: UUID = UUID(),
        title: String,
        kind: DocumentKind = .note,
        content: String = "",
        channelID: String? = nil,
        channelName: String? = nil,
        sourceMessageID: String? = nil,
        sourceKey: String? = nil,
        linkedTaskID: UUID? = nil,
        version: Int = 1,
        previousVersions: [DocumentVersionSnapshot] = [],
        pinned: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.content = content
        self.channelID = channelID
        self.channelName = channelName
        self.sourceMessageID = sourceMessageID
        self.sourceKey = sourceKey
        self.linkedTaskID = linkedTaskID
        self.version = max(1, version)
        self.previousVersions = Array(previousVersions.prefix(Self.maxVersionHistory))
        self.pinned = pinned
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.cachedChecklistProgress = Self.computeChecklistProgress(in: content)
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, kind, content, channelID, channelName, sourceMessageID, sourceKey, linkedTaskID
        case version, previousVersions, pinned, createdAt, updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        kind = (try? c.decodeIfPresent(DocumentKind.self, forKey: .kind)) ?? .note
        let decodedContent = (try? c.decodeIfPresent(String.self, forKey: .content)) ?? ""
        content = decodedContent
        channelID = try? c.decodeIfPresent(String.self, forKey: .channelID)
        channelName = try? c.decodeIfPresent(String.self, forKey: .channelName)
        sourceMessageID = try? c.decodeIfPresent(String.self, forKey: .sourceMessageID)
        sourceKey = try? c.decodeIfPresent(String.self, forKey: .sourceKey)
        linkedTaskID = try? c.decodeIfPresent(UUID.self, forKey: .linkedTaskID)
        version = max(1, (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1)
        let decodedVersions = (try? c.decodeIfPresent([DocumentVersionSnapshot].self, forKey: .previousVersions)) ?? []
        previousVersions = Array(decodedVersions.prefix(Self.maxVersionHistory))
        pinned = (try? c.decodeIfPresent(Bool.self, forKey: .pinned)) ?? false
        let now = Date()
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? now
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? createdAt
        cachedChecklistProgress = Self.computeChecklistProgress(in: decodedContent)
    }

    /// O(1) cached checklist progress, refreshed automatically on init and content mutations.
    var checklistProgress: (completed: Int, total: Int) {
        (cachedChecklistProgress.completed, cachedChecklistProgress.total)
    }

    private static func computeChecklistProgress(in content: String) -> CachedChecklistProgress {
        var completed = 0
        var total = 0
        var fenceChar: Character?
        var fenceLength = 0

        content.enumerateLines { line, _ in
            let stripped = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if let fence = DocumentLineScanner.parseCodeFence(stripped) {
                if let active = fenceChar {
                    if fence.char == active && fence.length >= fenceLength && fence.info.isEmpty {
                        fenceChar = nil
                        fenceLength = 0
                    }
                } else {
                    fenceChar = fence.char
                    fenceLength = fence.length
                }
                return
            }
            guard fenceChar == nil else { return }
            if let item = DocumentLineScanner.parseChecklistLine(stripped) {
                total += 1
                if item.checked {
                    completed += 1
                }
            }
        }
        return CachedChecklistProgress(completed: completed, total: total)
    }

    /// Clean 2-line preview summary with Markdown markers stripped.
    var previewSnippet: String {
        var snippetLines: [String] = []
        var fenceChar: Character?
        var fenceLength = 0

        content.enumerateLines { line, stop in
            let stripped = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if let fence = DocumentLineScanner.parseCodeFence(stripped) {
                if let active = fenceChar {
                    if fence.char == active && fence.length >= fenceLength && fence.info.isEmpty {
                        fenceChar = nil
                        fenceLength = 0
                    }
                } else {
                    fenceChar = fence.char
                    fenceLength = fence.length
                }
                return
            }

            if fenceChar == nil && DocumentLineScanner.isHorizontalRule(stripped) {
                return
            }

            let cleaned = DocumentLineScanner.stripMarkdownForSnippet(stripped, insideCode: fenceChar != nil)
            guard !cleaned.isEmpty else { return }

            let clipped = cleaned.count > 80 ? String(cleaned.prefix(80)) + "…" : cleaned
            snippetLines.append(clipped)
            if snippetLines.count >= 2 {
                stop = true
            }
        }
        return snippetLines.joined(separator: "\n")
    }

    /// Single-pass mixed CJK + Latin word count (keeps decimals/versions like `5.9` or `2.1.0` as one token).
    var wordCount: Int {
        var count = 0
        var inLatinWord = false
        let scalars = content.unicodeScalars
        var idx = scalars.startIndex
        let end = scalars.endIndex
        var prevScalar: UnicodeScalar?

        while idx < end {
            let scalar = scalars[idx]
            let nextIdx = scalars.index(after: idx)
            let nextScalar: UnicodeScalar? = nextIdx < end ? scalars[nextIdx] : nil

            if Self.isCJKOrKanaOrHangul(scalar) {
                if inLatinWord {
                    count += 1
                    inLatinWord = false
                }
                count += 1
            } else if CharacterSet.alphanumerics.contains(scalar) {
                inLatinWord = true
            } else if inLatinWord && (scalar == "'" || scalar == "-" || scalar == "’") {
                // Keep contractions and hyphenated compounds together.
            } else if inLatinWord && (scalar == "." || scalar == ","),
                      let prev = prevScalar, let next = nextScalar,
                      prev.value >= 0x30 && prev.value <= 0x39,
                      next.value >= 0x30 && next.value <= 0x39 {
                // Keep decimal numbers / semantic versions (`5.9`, `2.1.0`, `1,200`) as a single token.
            } else if inLatinWord {
                count += 1
                inLatinWord = false
            }

            prevScalar = scalar
            idx = nextIdx
        }
        if inLatinWord {
            count += 1
        }
        return count
    }

    func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        let fields: [String?] = [title, content, channelName, kind.title]
        return fields.compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(q) }
    }

    private static func isCJKOrKanaOrHangul(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, // Hiragana & Katakana
             0x3400...0x4DBF, // CJK Unified Ideographs Extension A
             0x4E00...0x9FFF, // CJK Unified Ideographs
             0xAC00...0xD7AF, // Hangul Syllables
             0xF900...0xFAFF, // CJK Compatibility Ideographs
             0x20000...0x2EBEF: // CJK Extensions B-F
            return true
        default:
            return false
        }
    }
}

// MARK: - Streaming XML Splitter & Heuristic Detector

enum DocumentStreamSplitter {
    struct ExtractedDocDraft: Equatable, Sendable {
        var title: String
        var kind: DocumentKind
        var content: String
        var isComplete: Bool
    }

    struct SplitResult: Equatable, Sendable {
        var prose: String
        var completedDocs: [ExtractedDocDraft]
        var streamingDoc: ExtractedDocDraft?
        var hasAnyDocumentMarkup: Bool
    }

    private static let openTagName = "<ultron_doc"
    private static let closeTagName = "</ultron_doc"
    private static let openTagLowerUTF8: [UInt8] = Array(openTagName.utf8)
    private static let closeTagLowerUTF8: [UInt8] = Array(closeTagName.utf8)

    /// Stateless O(n) single-pass parser for `<ultron_doc title="..." kind="...">...</ultron_doc>` blocks.
    /// - When `isStreaming == true`: suppresses partial trailing tags (`<ultron_`, `<ultron_doc title="...`, `</ultron_`)
    ///   and exposes an unclosed document as `streamingDoc` for zero-flicker live rendering.
    /// - When `isStreaming == false`: handles final messages safely — self-closing tags `<ultron_doc .../>` and malformed
    ///   unclosed tags never swallow subsequent legitimate prose or produce fake streaming drafts.
    static func split(_ rawText: String, isStreaming: Bool = true) -> SplitResult {
        guard !rawText.isEmpty else {
            return SplitResult(prose: "", completedDocs: [], streamingDoc: nil, hasAnyDocumentMarkup: false)
        }

        let utf8 = rawText.utf8
        let end = utf8.endIndex
        var cursor = utf8.startIndex
        var proseChunks: [Substring] = []
        var completedDocs: [ExtractedDocDraft] = []
        var streamingDoc: ExtractedDocDraft?
        var hasMarkup = false

        while cursor < end {
            guard let openStart = findASCIIPrefixCaseInsensitive(openTagLowerUTF8, in: rawText, from: cursor) else {
                // No complete `<ultron_doc` left: only suppress partial streaming prefixes in streaming mode.
                if isStreaming, let partialStart = findTrailingPartialOpenTag(in: rawText, from: cursor) {
                    hasMarkup = true
                    if partialStart > cursor {
                        proseChunks.append(rawText[cursor..<partialStart])
                    }
                } else {
                    proseChunks.append(rawText[cursor..<end])
                }
                cursor = end
                break
            }

            // Ensure `<ultron_doc` is followed by whitespace, `>`, `/`, or end-of-string (not `<ultron_documentfoo`).
            let afterName = utf8.index(openStart, offsetBy: openTagLowerUTF8.count)
            if afterName < end {
                let nextByte = utf8[afterName]
                if !isTagBoundaryByte(nextByte) {
                    proseChunks.append(rawText[cursor..<afterName])
                    cursor = afterName
                    continue
                }
            }

            // Scan for the closing `>` of the opening tag while respecting single/double quoted attribute values.
            guard let openEnd = findOpeningTagEnd(in: rawText, from: afterName) else {
                if isStreaming {
                    // Still streaming the opening tag attributes (e.g. `<ultron_doc title="搬家`): strip completely from prose.
                    hasMarkup = true
                    if openStart > cursor {
                        proseChunks.append(rawText[cursor..<openStart])
                    }
                    cursor = end
                    break
                } else {
                    // Malformed unclosed opening tag in final text: keep as literal prose instead of swallowing following text.
                    proseChunks.append(rawText[cursor..<afterName])
                    cursor = afterName
                    continue
                }
            }

            // Self-closing tag `<ultron_doc ... />`: never consumes following prose as an unfinished document (P2-6).
            if openEnd.isSelfClosing {
                hasMarkup = true
                if openStart > cursor {
                    proseChunks.append(rawText[cursor..<openStart])
                }
                cursor = utf8.index(after: openEnd.gtIndex)
                continue
            }

            let attrSlice = rawText[afterName..<openEnd.attrEnd]
            let attrs = parseTagAttributes(attrSlice)
            let bodyStart = utf8.index(after: openEnd.gtIndex)

            // Look for matching `</ultron_doc ...>`.
            if let closeMatch = findClosingTag(in: rawText, from: bodyStart) {
                hasMarkup = true
                if openStart > cursor {
                    proseChunks.append(rawText[cursor..<openStart])
                }
                let rawBody = String(rawText[bodyStart..<closeMatch.start])
                let draft = makeDraft(rawTitle: attrs.title, rawKind: attrs.kind, rawContent: rawBody, isComplete: true)
                completedDocs.append(draft)
                cursor = closeMatch.afterEnd
            } else if isStreaming {
                // Opened `<ultron_doc ...>` without `</ultron_doc>` yet: expose live streaming draft.
                hasMarkup = true
                if openStart > cursor {
                    proseChunks.append(rawText[cursor..<openStart])
                }
                let bodyEnd = findTrailingPartialCloseTag(in: rawText, from: bodyStart) ?? end
                let rawBody = String(rawText[bodyStart..<bodyEnd])
                streamingDoc = makeDraft(rawTitle: attrs.title, rawKind: attrs.kind, rawContent: rawBody, isComplete: false)
                cursor = end
                break
            } else {
                // Final mode with malformed unclosed `<ultron_doc ...>`: strip only the broken opening tag
                // and continue scanning from `bodyStart` so following legitimate prose is never swallowed (P2-6).
                hasMarkup = true
                if openStart > cursor {
                    proseChunks.append(rawText[cursor..<openStart])
                }
                cursor = bodyStart
            }
        }

        let finalProse: String
        if hasMarkup {
            finalProse = cleanProseAfterExtraction(proseChunks)
        } else {
            finalProse = rawText
        }

        return SplitResult(
            prose: finalProse,
            completedDocs: completedDocs,
            streamingDoc: streamingDoc,
            hasAnyDocumentMarkup: hasMarkup
        )
    }

    /// Detects structured long replies (>= 200 chars, no `<ultron_doc>`) that make strong Living Document candidates.
    static func detectHeuristicCandidate(in rawText: String) -> ExtractedDocDraft? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 200 else { return nil }
        guard !split(trimmed, isStreaming: false).hasAnyDocumentMarkup else { return nil }

        var checkboxCount = 0
        var subHeadingCount = 0
        var unorderedListCount = 0
        var orderedListCount = 0
        var firstHeading: String?
        var firstNonEmptyLine: String?
        var fenceChar: Character?
        var fenceLength = 0

        trimmed.enumerateLines { line, _ in
            let stripped = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if let fence = DocumentLineScanner.parseCodeFence(stripped) {
                if let active = fenceChar {
                    if fence.char == active && fence.length >= fenceLength && fence.info.isEmpty {
                        fenceChar = nil
                        fenceLength = 0
                    }
                } else {
                    fenceChar = fence.char
                    fenceLength = fence.length
                }
                return
            }
            guard fenceChar == nil else { return }

            let trimmedLine = stripped.trimmingCharacters(in: .whitespaces)
            guard !trimmedLine.isEmpty else { return }

            if firstNonEmptyLine == nil {
                firstNonEmptyLine = trimmedLine
            }

            if let heading = DocumentLineScanner.parseHeading(stripped) {
                if firstHeading == nil {
                    firstHeading = heading.text
                }
                if heading.level == 2 || heading.level == 3 {
                    subHeadingCount += 1
                }
                return
            }

            if DocumentLineScanner.parseChecklistLine(stripped) != nil {
                checkboxCount += 1
                unorderedListCount += 1
                return
            }

            if DocumentLineScanner.isHorizontalRule(stripped) {
                return
            }

            if DocumentLineScanner.parseBulletLine(stripped) != nil {
                unorderedListCount += 1
                return
            }

            if DocumentLineScanner.parseNumberedLine(stripped) != nil {
                orderedListCount += 1
                return
            }
        }

        let totalListItems = unorderedListCount + orderedListCount
        let detectedKind: DocumentKind
        if checkboxCount >= 3 {
            detectedKind = .checklist
        } else if subHeadingCount >= 2 {
            detectedKind = .plan
        } else if totalListItems >= 5 && trimmed.count >= 240 {
            let planHints = ["计划", "方案", "步骤", "阶段", "安排", "行程", "路线", "规划"]
            let looksLikePlan = orderedListCount >= 3 || planHints.contains { trimmed.contains($0) }
            detectedKind = looksLikePlan ? .plan : .note
        } else {
            return nil
        }

        let title = deriveTitle(firstHeading: firstHeading, firstLine: firstNonEmptyLine, fallbackKind: detectedKind)
        return ExtractedDocDraft(
            title: title,
            kind: detectedKind,
            content: trimmed,
            isComplete: true
        )
    }

    // MARK: Private Scanner Helpers

    private static func makeDraft(
        rawTitle: String?,
        rawKind: String?,
        rawContent: String,
        isComplete: Bool
    ) -> ExtractedDocDraft {
        let cleanedContent = trimOuterNewlines(rawContent)
        let explicitKind = DocumentKind.parseMarkupAttribute(rawKind)
        let resolvedKind = explicitKind ?? inferKind(from: cleanedContent)

        let decodedTitle = rawTitle.map(decodeXMLEntities)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle: String
        if !decodedTitle.isEmpty {
            resolvedTitle = decodedTitle.count > 120 ? String(decodedTitle.prefix(120)) : decodedTitle
        } else {
            resolvedTitle = deriveTitleFromContent(cleanedContent, fallbackKind: resolvedKind)
        }

        return ExtractedDocDraft(
            title: resolvedTitle,
            kind: resolvedKind,
            content: cleanedContent,
            isComplete: isComplete
        )
    }

    private static func inferKind(from content: String) -> DocumentKind {
        var hasChecklist = false
        var fenceChar: Character?
        var fenceLength = 0

        content.enumerateLines { line, stop in
            let stripped = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if let fence = DocumentLineScanner.parseCodeFence(stripped) {
                if let active = fenceChar {
                    if fence.char == active && fence.length >= fenceLength && fence.info.isEmpty {
                        fenceChar = nil
                        fenceLength = 0
                    }
                } else {
                    fenceChar = fence.char
                    fenceLength = fence.length
                }
                return
            }
            guard fenceChar == nil else { return }
            if DocumentLineScanner.parseChecklistLine(stripped) != nil {
                hasChecklist = true
                stop = true
            }
        }
        return hasChecklist ? .checklist : .note
    }

    fileprivate static func deriveTitleFromContent(_ content: String, fallbackKind: DocumentKind) -> String {
        var firstHeading: String?
        var firstLine: String?
        content.enumerateLines { line, stop in
            let stripped = line.hasSuffix("\r") ? String(line.dropLast()) : line
            let trimmed = stripped.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return }
            if firstLine == nil { firstLine = trimmed }
            if let heading = DocumentLineScanner.parseHeading(stripped) {
                firstHeading = heading.text
                stop = true
            }
        }
        return deriveTitle(firstHeading: firstHeading, firstLine: firstLine, fallbackKind: fallbackKind)
    }

    private static func deriveTitle(firstHeading: String?, firstLine: String?, fallbackKind: DocumentKind) -> String {
        let edgePunctuation = CharacterSet(charactersIn: " \t\r\n。！？!?，,、：:；;—-·\"'“”‘’「」『』【】()（）《》<>[]#*")

        func cleanCandidate(_ raw: String) -> String {
            var text = DocumentLineScanner.stripMarkdownForSnippet(raw, insideCode: false)
            // Keep first clause / sentence if it's a long lead-in sentence.
            for sep in ["。", "！", "？", "!", "?", "\n"] {
                if let idx = text.range(of: sep)?.lowerBound {
                    let prefix = String(text[..<idx]).trimmingCharacters(in: edgePunctuation)
                    if prefix.count >= 3 {
                        text = prefix
                        break
                    }
                }
            }
            text = text.trimmingCharacters(in: edgePunctuation)
            let leadIns = [
                "下面是我为你整理的", "下面是我帮你整理的", "下面是我给你整理的",
                "以下是我为你整理的", "以下是我帮你整理的", "以下是我给你整理的",
                "为你整理了一份", "帮你整理了一份", "给你整理了一份",
                "为你整理了", "帮你整理了", "给你整理了",
                "以下是", "下面是", "好的，", "好的,"
            ]
            for prefix in leadIns where text.hasPrefix(prefix) {
                let rest = String(text.dropFirst(prefix.count)).trimmingCharacters(in: edgePunctuation)
                if rest.count >= 3 {
                    text = rest
                    break
                }
            }
            if text.count > 22 {
                text = String(text.prefix(22)).trimmingCharacters(in: edgePunctuation)
            }
            return text
        }

        if let heading = firstHeading {
            let cleaned = cleanCandidate(heading)
            if !cleaned.isEmpty { return cleaned }
        }
        if let line = firstLine {
            let cleaned = cleanCandidate(line)
            if !cleaned.isEmpty { return cleaned }
        }
        return "未命名\(fallbackKind.title)"
    }

    private static func isTagBoundaryByte(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x3E || byte == 0x2F // space, tab, LF, CR, '>', '/'
    }

    private static func lowerASCII(_ byte: UInt8) -> UInt8 {
        (byte >= 0x41 && byte <= 0x5A) ? (byte + 32) : byte
    }

    private static func findASCIIPrefixCaseInsensitive(
        _ needle: [UInt8],
        in text: String,
        from start: String.UTF8View.Index
    ) -> String.UTF8View.Index? {
        let utf8 = text.utf8
        let end = utf8.endIndex
        let needleCount = needle.count
        guard needleCount > 0 else { return start }

        var idx = start
        while idx < end {
            if lowerASCII(utf8[idx]) == needle[0] {
                var probe = utf8.index(after: idx)
                var matched = 1
                while matched < needleCount && probe < end && lowerASCII(utf8[probe]) == needle[matched] {
                    probe = utf8.index(after: probe)
                    matched += 1
                }
                if matched == needleCount {
                    return idx
                }
            }
            idx = utf8.index(after: idx)
        }
        return nil
    }

    /// Detects an incomplete `<ultron_doc` prefix right at the tail of `text[from...]`, e.g. `<u`, `<ultron_`, or `\n<`.
    private static func findTrailingPartialOpenTag(
        in text: String,
        from start: String.UTF8View.Index
    ) -> String.UTF8View.Index? {
        let utf8 = text.utf8
        let end = utf8.endIndex
        guard start < end else { return nil }

        // Only need to inspect at most `openTagLowerUTF8.count - 1` trailing bytes.
        let maxPrefixLen = openTagLowerUTF8.count - 1
        var candidateStart = end
        var steps = 0
        var lastLT: String.UTF8View.Index?
        while candidateStart > start && steps < maxPrefixLen {
            candidateStart = utf8.index(before: candidateStart)
            steps += 1
            if utf8[candidateStart] == 0x3C { // '<'
                lastLT = candidateStart
                break
            }
        }
        guard let ltIndex = lastLT else { return nil }

        let tailLen = utf8.distance(from: ltIndex, to: end)
        guard tailLen >= 1 && tailLen < openTagLowerUTF8.count else { return nil }

        // A lone trailing `<` only strips if at start-of-string or right after a newline (avoids eating `"x <"`).
        if tailLen == 1 {
            if ltIndex == utf8.startIndex {
                return ltIndex
            }
            let prev = utf8[utf8.index(before: ltIndex)]
            return (prev == 0x0A || prev == 0x0D) ? ltIndex : nil
        }

        var probe = ltIndex
        for i in 0..<tailLen {
            if lowerASCII(utf8[probe]) != openTagLowerUTF8[i] {
                return nil
            }
            probe = utf8.index(after: probe)
        }
        return ltIndex
    }

    private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    /// Detects an incomplete `</ultron_doc>` prefix right at the tail of streaming doc content,
    /// e.g. `\n<`, `</`, `</ultron_`, or `</ultron_doc   ` with any amount of trailing whitespace.
    private static func findTrailingPartialCloseTag(
        in text: String,
        from start: String.UTF8View.Index
    ) -> String.UTF8View.Index? {
        let utf8 = text.utf8
        let end = utf8.endIndex
        guard start < end else { return nil }

        // First skip any trailing ASCII whitespace (valid after `</ultron_doc` before `>`).
        var trimmedEnd = end
        while trimmedEnd > start {
            let prev = utf8.index(before: trimmedEnd)
            if isASCIIWhitespace(utf8[prev]) {
                trimmedEnd = prev
            } else {
                break
            }
        }
        guard trimmedEnd > start else { return nil }
        let hadTrailingWhitespace = trimmedEnd < end

        // Look back at most `closeTagLowerUTF8.count` bytes from `trimmedEnd` for `<`.
        var cursor = trimmedEnd
        var steps = 0
        var lastLT: String.UTF8View.Index?
        while cursor > start && steps < closeTagLowerUTF8.count {
            cursor = utf8.index(before: cursor)
            steps += 1
            if utf8[cursor] == 0x3C { // '<'
                lastLT = cursor
                break
            }
        }
        guard let ltIndex = lastLT else { return nil }

        let tokenLen = utf8.distance(from: ltIndex, to: trimmedEnd)
        guard tokenLen >= 1 && tokenLen <= closeTagLowerUTF8.count else { return nil }

        if hadTrailingWhitespace {
            // Whitespace before `>` is only valid once the full `</ultron_doc` tag name has been emitted.
            guard tokenLen == closeTagLowerUTF8.count else { return nil }
        } else if tokenLen == 1 {
            // A lone trailing `<` only strips at start-of-body or immediately after a newline (never eats `a <`).
            if ltIndex == start {
                return ltIndex
            }
            let prev = utf8[utf8.index(before: ltIndex)]
            return (prev == 0x0A || prev == 0x0D) ? ltIndex : nil
        }

        var probe = ltIndex
        for i in 0..<tokenLen {
            if lowerASCII(utf8[probe]) != closeTagLowerUTF8[i] {
                return nil
            }
            probe = utf8.index(after: probe)
        }
        return ltIndex
    }

    private static func findOpeningTagEnd(
        in text: String,
        from start: String.UTF8View.Index
    ) -> (gtIndex: String.UTF8View.Index, isSelfClosing: Bool, attrEnd: String.UTF8View.Index)? {
        let utf8 = text.utf8
        let end = utf8.endIndex
        var idx = start
        var activeQuote: UInt8?
        var lastUnquotedSlashIdx: String.UTF8View.Index?

        while idx < end {
            let b = utf8[idx]
            if let q = activeQuote {
                if b == q {
                    activeQuote = nil
                }
                lastUnquotedSlashIdx = nil
            } else {
                if b == 0x22 || b == 0x27 { // '"' or '\''
                    activeQuote = b
                    lastUnquotedSlashIdx = nil
                } else if b == 0x2F { // '/'
                    lastUnquotedSlashIdx = idx
                } else if b == 0x3E { // '>'
                    if let slashIdx = lastUnquotedSlashIdx, utf8.index(after: slashIdx) == idx {
                        return (idx, true, slashIdx)
                    }
                    return (idx, false, idx)
                } else {
                    lastUnquotedSlashIdx = nil
                }
            }
            idx = utf8.index(after: idx)
        }
        return nil
    }

    private static func findClosingTag(
        in text: String,
        from start: String.UTF8View.Index
    ) -> (start: String.UTF8View.Index, afterEnd: String.UTF8View.Index)? {
        let utf8 = text.utf8
        let end = utf8.endIndex
        var search = start

        while let matchStart = findASCIIPrefixCaseInsensitive(closeTagLowerUTF8, in: text, from: search) {
            var probe = utf8.index(matchStart, offsetBy: closeTagLowerUTF8.count)
            while probe < end && (utf8[probe] == 0x20 || utf8[probe] == 0x09 || utf8[probe] == 0x0A || utf8[probe] == 0x0D) {
                probe = utf8.index(after: probe)
            }
            if probe < end && utf8[probe] == 0x3E { // '>'
                return (matchStart, utf8.index(after: probe))
            }
            search = utf8.index(matchStart, offsetBy: closeTagLowerUTF8.count)
        }
        return nil
    }

    private static func parseTagAttributes(_ slice: Substring) -> (title: String?, kind: String?) {
        var title: String?
        var kind: String?
        let utf8 = slice.utf8
        let end = utf8.endIndex
        var idx = utf8.startIndex

        func skipWhitespace() {
            while idx < end {
                let b = utf8[idx]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D {
                    idx = utf8.index(after: idx)
                } else {
                    break
                }
            }
        }

        while idx < end {
            skipWhitespace()
            guard idx < end else { break }

            let nameStart = idx
            while idx < end {
                let b = utf8[idx]
                if (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) || b == 0x5F || b == 0x2D {
                    idx = utf8.index(after: idx)
                } else {
                    break
                }
            }
            guard idx > nameStart else {
                idx = utf8.index(after: idx)
                continue
            }
            let attrName = String(slice[nameStart..<idx]).lowercased()

            skipWhitespace()
            guard idx < end && utf8[idx] == 0x3D else { // '='
                continue
            }
            idx = utf8.index(after: idx) // skip '='
            skipWhitespace()
            guard idx < end else { break }

            let value: String
            let firstByte = utf8[idx]
            if firstByte == 0x22 || firstByte == 0x27 { // '"' or '\''
                idx = utf8.index(after: idx)
                let valStart = idx
                while idx < end && utf8[idx] != firstByte {
                    idx = utf8.index(after: idx)
                }
                value = String(slice[valStart..<idx])
                if idx < end {
                    idx = utf8.index(after: idx) // skip closing quote
                }
            } else {
                let valStart = idx
                while idx < end {
                    let b = utf8[idx]
                    if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x2F {
                        break
                    }
                    idx = utf8.index(after: idx)
                }
                value = String(slice[valStart..<idx])
            }

            if attrName == "title" {
                title = value
            } else if attrName == "kind" {
                kind = value
            }
        }

        return (title, kind)
    }

    private static func decodeXMLEntities(_ raw: String) -> String {
        guard raw.contains("&") else { return raw }
        return raw
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func trimOuterNewlines(_ text: String) -> String {
        let scalars = text.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end && (scalars[start] == "\n" || scalars[start] == "\r") {
            start = scalars.index(after: start)
        }
        while end > start {
            let prev = scalars.index(before: end)
            if scalars[prev] == "\n" || scalars[prev] == "\r" {
                end = prev
            } else {
                break
            }
        }
        return String(scalars[start..<end])
    }

    private static func cleanProseAfterExtraction(_ chunks: [Substring]) -> String {
        let joined = chunks.map(String.init).joined()
        // Collapse runs of 3+ consecutive newlines down to 2 without regex backtracking (CRLF-safe).
        var collapsed = String()
        collapsed.reserveCapacity(joined.count)
        var newlineRun = 0
        for scalar in joined.unicodeScalars {
            if scalar == "\n" {
                newlineRun += 1
                if newlineRun <= 2 {
                    collapsed.unicodeScalars.append(scalar)
                }
            } else if scalar == "\r" {
                continue
            } else {
                newlineRun = 0
                collapsed.unicodeScalars.append(scalar)
            }
        }
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Interactive Document Block AST & Surgical Checkbox Toggle

enum DocumentBlockParser {
    enum DocumentBlock: Identifiable, Equatable, Sendable {
        case checklist(id: String, lineIndex: Int, checked: Bool, text: String)
        case bullet(id: String, lineIndex: Int, text: String)
        case numbered(id: String, lineIndex: Int, number: String, text: String)
        case paragraph(id: String, text: String)
        case quote(id: String, text: String)
        case code(id: String, language: String?, code: String)
        case divider(id: String)

        var id: String {
            switch self {
            case .checklist(let id, _, _, _),
                 .bullet(let id, _, _),
                 .numbered(let id, _, _, _),
                 .paragraph(let id, _),
                 .quote(let id, _),
                 .code(let id, _, _),
                 .divider(let id):
                return id
            }
        }
    }

    struct DocumentSection: Identifiable, Equatable, Sendable {
        let id: String
        let heading: String?
        let headingLevel: Int
        let blocks: [DocumentBlock]
    }

    /// Parses Markdown into structured sections and interactive blocks with exact 0-based `lineIndex` anchors.
    static func parseSections(_ markdown: String) -> [DocumentSection] {
        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return []
        }

        let rawLines = markdown.unicodeScalars
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { slice -> String in
                if let last = slice.last, last == "\r" {
                    return String(slice.dropLast())
                }
                return String(slice)
            }

        var sections: [DocumentSection] = []
        var currentID = "section-lead"
        var currentHeading: String?
        var currentLevel = 0
        var currentBlocks: [DocumentBlock] = []

        var paragraphStartLine: Int?
        var paragraphLines: [String] = []
        var quoteStartLine: Int?
        var quoteLines: [String] = []

        func flushParagraph() {
            guard let startLine = paragraphStartLine else { return }
            let text = paragraphLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                currentBlocks.append(.paragraph(id: "para-\(startLine)", text: text))
            }
            paragraphStartLine = nil
            paragraphLines.removeAll(keepingCapacity: true)
        }

        func flushQuote() {
            guard let startLine = quoteStartLine else { return }
            let text = quoteLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                currentBlocks.append(.quote(id: "quote-\(startLine)", text: text))
            }
            quoteStartLine = nil
            quoteLines.removeAll(keepingCapacity: true)
        }

        func flushSection() {
            flushParagraph()
            flushQuote()
            if currentHeading != nil || !currentBlocks.isEmpty {
                sections.append(DocumentSection(
                    id: currentID,
                    heading: currentHeading,
                    headingLevel: currentLevel,
                    blocks: currentBlocks
                ))
            }
            currentBlocks.removeAll(keepingCapacity: true)
        }

        var i = 0
        while i < rawLines.count {
            let line = rawLines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushParagraph()
                flushQuote()
                i += 1
                continue
            }

            if let fence = DocumentLineScanner.parseCodeFence(line) {
                flushParagraph()
                flushQuote()
                let codeStartLine = i
                let language = fence.info.isEmpty ? nil : fence.info
                i += 1
                var codeLines: [String] = []
                while i < rawLines.count {
                    let candidate = rawLines[i]
                    if let closing = DocumentLineScanner.parseCodeFence(candidate),
                       closing.char == fence.char,
                       closing.length >= fence.length,
                       closing.info.isEmpty {
                        i += 1
                        break
                    }
                    codeLines.append(candidate)
                    i += 1
                }
                currentBlocks.append(.code(
                    id: "code-\(codeStartLine)",
                    language: language,
                    code: codeLines.joined(separator: "\n")
                ))
                continue
            }

            if let heading = DocumentLineScanner.parseHeading(line) {
                flushSection()
                currentID = "section-\(i)"
                currentHeading = heading.text
                currentLevel = min(3, max(1, heading.level))
                i += 1
                continue
            }

            if DocumentLineScanner.isHorizontalRule(line) {
                flushParagraph()
                flushQuote()
                currentBlocks.append(.divider(id: "divider-\(i)"))
                i += 1
                continue
            }

            if let checklist = DocumentLineScanner.parseChecklistLine(line) {
                flushParagraph()
                flushQuote()
                currentBlocks.append(.checklist(
                    id: "check-\(i)",
                    lineIndex: i,
                    checked: checklist.checked,
                    text: checklist.text
                ))
                i += 1
                continue
            }

            if let bulletText = DocumentLineScanner.parseBulletLine(line) {
                flushParagraph()
                flushQuote()
                currentBlocks.append(.bullet(
                    id: "bullet-\(i)",
                    lineIndex: i,
                    text: bulletText
                ))
                i += 1
                continue
            }

            if let numbered = DocumentLineScanner.parseNumberedLine(line) {
                flushParagraph()
                flushQuote()
                currentBlocks.append(.numbered(
                    id: "num-\(i)",
                    lineIndex: i,
                    number: numbered.number,
                    text: numbered.text
                ))
                i += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                if quoteStartLine == nil {
                    quoteStartLine = i
                }
                var body = String(trimmed.dropFirst())
                if body.hasPrefix(" ") {
                    body.removeFirst()
                }
                quoteLines.append(body)
                i += 1
                continue
            }

            flushQuote()
            if paragraphStartLine == nil {
                paragraphStartLine = i
            }
            paragraphLines.append(trimmed)
            i += 1
        }

        flushSection()
        return sections
    }

    /// Flips ONLY the single checkbox character (`[ ]` <-> `[x]`) on `lineIndex`, leaving all other characters (including indentation & CRLF/LF) untouched.
    static func togglingCheckbox(in markdown: String, atLineIndex lineIndex: Int) -> String {
        guard lineIndex >= 0, !markdown.isEmpty else { return markdown }

        // Operate on UTF-8 bytes so `\r\n` is never fused into a single grapheme cluster.
        let utf8 = markdown.utf8
        let end = utf8.endIndex
        var currentLine = 0
        var lineStart = utf8.startIndex
        var cursor = utf8.startIndex

        while currentLine < lineIndex && cursor < end {
            if utf8[cursor] == 0x0A { // '\n'
                currentLine += 1
                cursor = utf8.index(after: cursor)
                lineStart = cursor
            } else {
                cursor = utf8.index(after: cursor)
            }
        }
        guard currentLine == lineIndex else { return markdown }

        var lineEnd = lineStart
        while lineEnd < end && utf8[lineEnd] != 0x0A {
            lineEnd = utf8.index(after: lineEnd)
        }
        guard lineStart < lineEnd else { return markdown }

        // Locate `[ ]` / `[x]` / `[X]` on this exact line without touching indentation, line endings, or any other byte.
        var idx = lineStart
        while idx < lineEnd && (utf8[idx] == 0x20 || utf8[idx] == 0x09) {
            idx = utf8.index(after: idx)
        }
        guard idx < lineEnd else { return markdown }
        let bullet = utf8[idx]
        guard bullet == 0x2D || bullet == 0x2A || bullet == 0x2B else { return markdown } // '-', '*', '+'
        idx = utf8.index(after: idx)

        var spacesAfterBullet = 0
        while idx < lineEnd && (utf8[idx] == 0x20 || utf8[idx] == 0x09) {
            spacesAfterBullet += 1
            idx = utf8.index(after: idx)
        }
        guard spacesAfterBullet >= 1, idx < lineEnd, utf8[idx] == 0x5B else { return markdown } // '['
        let markIdx = utf8.index(after: idx)
        guard markIdx < lineEnd else { return markdown }
        let markByte = utf8[markIdx]
        guard markByte == 0x20 || markByte == 0x78 || markByte == 0x58 else { return markdown } // ' ', 'x', 'X'

        let closeIdx = utf8.index(after: markIdx)
        guard closeIdx < lineEnd, utf8[closeIdx] == 0x5D else { return markdown } // ']'

        let afterClose = utf8.index(after: closeIdx)
        if afterClose < lineEnd {
            let nextByte = utf8[afterClose]
            guard nextByte == 0x20 || nextByte == 0x09 || nextByte == 0x0D else { return markdown } // ' ', '\t', '\r'
        }

        let replacement = (markByte == 0x20) ? "x" : " "
        var result = markdown
        result.replaceSubrange(markIdx..<closeIdx, with: replacement)
        return result
    }

    /// Builds a structured revision prompt asking Hermes to reply with a brief summary and full updated `<ultron_doc>`.
    static func buildRevisionPrompt(document: UltronDocument, instruction: String) -> String {
        let cleanTitle = document.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let safeTitle = cleanTitle.isEmpty ? "未命名文档" : cleanTitle
        let escapedTitle = safeTitle
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let cleanInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveInstruction = cleanInstruction.isEmpty ? "请优化并完善这份文档的结构与表达。" : cleanInstruction
        let body = document.content.trimmingCharacters(in: .newlines)

        return """
        请根据下面的修订指令更新文档「\(safeTitle)」（类型：\(document.kind.title) / \(document.kind.rawValue)，当前 v\(document.version)）。

        修订指令：
        \(effectiveInstruction)

        当前文档正文：
        \(body)

        输出要求：
        1. 正文部分只用 1–2 句话简明总结修改要点，不要在正文重复粘贴全文；
        2. 将更新后的完整 Markdown 文档包裹在 <ultron_doc title="\(escapedTitle)" kind="\(document.kind.rawValue)">...</ultron_doc> 中返回（如需调整标题或类型，可同步更新属性）。
        """
    }
}

// MARK: - Shared Line Scanner Helpers

private enum DocumentLineScanner {
    struct FenceInfo {
        let char: Character
        let length: Int
        let info: String
    }

    static func parseCodeFence(_ line: String) -> FenceInfo? {
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let fenceRun = trimmed.prefix { $0 == first }
        guard fenceRun.count >= 3 else { return nil }
        let rest = String(trimmed.dropFirst(fenceRun.count)).trimmingCharacters(in: .whitespaces)
        // Per CommonMark, backtick fence info strings cannot contain backticks.
        if first == "`" && rest.contains("`") { return nil }
        return FenceInfo(char: first, length: fenceRun.count, info: rest)
    }

    static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        guard trimmed.first == "#" else { return nil }
        let hashes = trimmed.prefix { $0 == "#" }
        guard hashes.count >= 1 && hashes.count <= 6 else { return nil }
        let afterHashes = trimmed.dropFirst(hashes.count)
        guard let firstAfter = afterHashes.first, firstAfter == " " || firstAfter == "\t" else { return nil }
        var text = String(afterHashes).trimmingCharacters(in: .whitespaces)
        // Strip optional closing `###` suffixes preceded by space.
        while text.hasSuffix("#") {
            let withoutTrailing = text.dropLast()
            if withoutTrailing.hasSuffix(" ") || withoutTrailing.hasSuffix("#") {
                text = String(withoutTrailing)
            } else {
                break
            }
        }
        text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (hashes.count, text)
    }

    static func isHorizontalRule(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, first == "-" || first == "*" || first == "_" else { return false }
        var markerCount = 0
        for ch in trimmed {
            if ch == first {
                markerCount += 1
            } else if ch == " " || ch == "\t" {
                continue
            } else {
                return false
            }
        }
        return markerCount >= 3
    }

    static func parseChecklistLine(_ line: String) -> (checked: Bool, text: String)? {
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        guard let bullet = trimmed.first, bullet == "-" || bullet == "*" || bullet == "+" else { return nil }
        let afterBullet = trimmed.dropFirst()
        guard let space = afterBullet.first, space == " " || space == "\t" else { return nil }
        let boxStart = afterBullet.drop { $0 == " " || $0 == "\t" }
        guard boxStart.count >= 3 else { return nil }

        let i0 = boxStart.startIndex
        let i1 = boxStart.index(after: i0)
        let i2 = boxStart.index(after: i1)
        guard boxStart[i0] == "[", boxStart[i2] == "]" else { return nil }
        let mark = boxStart[i1]
        guard mark == " " || mark == "x" || mark == "X" else { return nil }

        let afterBox = boxStart.index(after: i2)
        if afterBox < boxStart.endIndex {
            let next = boxStart[afterBox]
            guard next == " " || next == "\t" else { return nil }
        }
        let text = String(boxStart[afterBox...]).trimmingCharacters(in: .whitespaces)
        return (mark == "x" || mark == "X", text)
    }

    static func parseBulletLine(_ line: String) -> String? {
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        guard let marker = trimmed.first, marker == "-" || marker == "*" || marker == "+" || marker == "•" else {
            return nil
        }
        let rest = trimmed.dropFirst()
        guard let space = rest.first, space == " " || space == "\t" else { return nil }
        let text = String(rest).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    static func parseNumberedLine(_ line: String) -> (number: String, text: String)? {
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        let digits = trimmed.prefix { $0.isASCII && $0.isNumber }
        guard digits.count >= 1 && digits.count <= 3 else { return nil }
        let afterDigits = trimmed.dropFirst(digits.count)
        guard let sep = afterDigits.first, sep == "." || sep == ")" || sep == "、" else { return nil }
        let afterSep = afterDigits.dropFirst()
        if sep != "、" {
            guard let space = afterSep.first, space == " " || space == "\t" else { return nil }
        }
        let text = String(afterSep).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return ("\(digits).", text)
    }

    static func stripMarkdownForSnippet(_ rawLine: String, insideCode: Bool) -> String {
        var text = rawLine.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return "" }
        if insideCode {
            return collapseSpaces(text)
        }

        if let heading = parseHeading(text) {
            text = heading.text
        } else if let check = parseChecklistLine(text) {
            text = check.text
        } else if let bullet = parseBulletLine(text) {
            text = bullet
        } else if let numbered = parseNumberedLine(text) {
            text = numbered.text
        } else if text.hasPrefix(">") {
            while text.hasPrefix(">") {
                text.removeFirst()
                text = text.trimmingCharacters(in: .whitespaces)
            }
        }

        // Unwrap Markdown images `![alt](url)` and links `[label](url)` -> `alt` / `label`.
        text = unwrapMarkdownLinks(text)
        // Remove inline formatting markers while preserving text content.
        text = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
        text = stripWrappingSingleEmphasis(text)
        return collapseSpaces(text)
    }

    private static func unwrapMarkdownLinks(_ input: String) -> String {
        guard input.contains("[") && input.contains("](") else { return input }
        var out = String()
        out.reserveCapacity(input.count)
        var i = input.startIndex
        let end = input.endIndex

        while i < end {
            var bracketStart = i
            var isImage = false
            if input[i] == "!", let next = input.index(i, offsetBy: 1, limitedBy: end), next < end, input[next] == "[" {
                isImage = true
                bracketStart = next
            }
            if input[bracketStart] == "[",
               let closeBracket = input[input.index(after: bracketStart)...].firstIndex(of: "]") {
                let afterBracket = input.index(after: closeBracket)
                if afterBracket < end, input[afterBracket] == "(",
                   let closeParen = input[input.index(after: afterBracket)...].firstIndex(of: ")") {
                    let label = input[input.index(after: bracketStart)..<closeBracket]
                    out.append(contentsOf: label)
                    i = input.index(after: closeParen)
                    continue
                }
            }
            if isImage {
                out.append("!")
                i = input.index(after: i)
            } else {
                out.append(input[i])
                i = input.index(after: i)
            }
        }
        return out
    }

    private static func stripWrappingSingleEmphasis(_ input: String) -> String {
        guard input.contains("*") else { return input }
        var out = String()
        out.reserveCapacity(input.count)
        var i = input.startIndex
        let end = input.endIndex
        while i < end {
            if input[i] == "*",
               let close = input[input.index(after: i)...].firstIndex(of: "*") {
                let inner = input[input.index(after: i)..<close]
                if !inner.isEmpty && !inner.hasPrefix(" ") && !inner.hasSuffix(" ") {
                    out.append(contentsOf: inner)
                    i = input.index(after: close)
                    continue
                }
            }
            out.append(input[i])
            i = input.index(after: i)
        }
        return out
    }

    private static func collapseSpaces(_ input: String) -> String {
        var out = String()
        out.reserveCapacity(input.count)
        var prevSpace = false
        for ch in input {
            if ch == " " || ch == "\t" {
                if !prevSpace {
                    out.append(" ")
                    prevSpace = true
                }
            } else {
                out.append(ch)
                prevSpace = false
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Local On-Device Living Document Store

@MainActor
final class DocumentStore: ObservableObject {
    nonisolated static let maxDocumentUTF8Bytes: Int = 64_000
    nonisolated static let maxDeletedSourceKeys: Int = 1_000

    enum DocumentSaveError: Error, Equatable, Sendable {
        case exceedsSizeLimit(actualBytes: Int, maxBytes: Int)
    }

    @Published private(set) var documents: [UltronDocument] = []
    private(set) var deletedSourceKeys: Set<String> = []
    private(set) var activeNamespace: String? = nil

    /// Fired after every local user/assistant mutation (never for cloud applies or preview seeding).
    var onDidMutate: (() -> Void)?
    let inMemory: Bool

    private let baseDirectoryURL: URL?
    private var activeStorageURL: URL?
    private let ioQueue = DispatchQueue(label: "app.zhaoxi.ultron.documentstore.io", qos: .userInitiated)
    private let persistGate = DocumentGenerationGate()
    private var isApplyingCloud = false
    private var isHydrated: Bool
    private var pendingPersistAfterHydration = false
    private var hydrationGeneration: UInt64 = 0
    private var hydrationTask: Task<Void, Never>?
    private var mutatedIDsBeforeHydration = Set<UUID>()
    private var deletedIDsBeforeHydration = Set<UUID>()
    private var deletedSourceKeysBeforeHydration = Set<String>()
    private var deletedSourceKeyOrder: [String] = []

    // O(1) lookup & aggregation indices synchronized with `documents`.
    private var indexByID: [UUID: Int] = [:]
    private var documentBySourceKey: [String: UltronDocument] = [:]
    private var countByChannelID: [String: Int] = [:]
    private var documentsByMessageID: [String: [UltronDocument]] = [:]

    private struct MemoryNamespaceArchive {
        var documents: [UltronDocument]
        var deletedSourceKeys: [String]
    }
    private var memoryNamespaceArchives: [String: MemoryNamespaceArchive] = [:]

    private struct PersistedDocumentArchive: Codable {
        var schemaVersion: Int = 2
        var documents: [UltronDocument]
        var deletedSourceKeys: [String]

        private enum CodingKeys: String, CodingKey {
            case schemaVersion, documents, deletedSourceKeys
        }

        init(schemaVersion: Int = 2, documents: [UltronDocument], deletedSourceKeys: [String]) {
            self.schemaVersion = schemaVersion
            self.documents = documents
            self.deletedSourceKeys = deletedSourceKeys
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard c.contains(.documents) else {
                throw DecodingError.keyNotFound(
                    CodingKeys.documents,
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Missing documents array")
                )
            }
            schemaVersion = (try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)) ?? 2
            documents = (try? c.decode(LossyDocumentArray.self, forKey: .documents))?.elements ?? []
            deletedSourceKeys = (try? c.decodeIfPresent(LossyStringArray.self, forKey: .deletedSourceKeys))?.elements ?? []
        }
    }

    init(inMemory: Bool = false, storageURL: URL? = nil) {
        self.inMemory = inMemory
        if inMemory {
            self.baseDirectoryURL = nil
            self.activeStorageURL = nil
            self.isHydrated = true
        } else {
            let resolvedURL = storageURL ?? Self.defaultStorageURL()
            self.activeStorageURL = resolvedURL
            self.baseDirectoryURL = resolvedURL?.deletingLastPathComponent() ?? Self.defaultStorageDirectoryURL()
            self.isHydrated = false
            startAsyncHydration()
        }
    }

    // MARK: - Deterministic Identity & Fingerprints

    /// Stable RFC 4122 UUIDv5-formatted identifier derived via SHA-256 so two devices ingesting
    /// the same assistant message produce the exact same document UUID.
    nonisolated static func deterministicID(sourceKey: String) -> UUID {
        let namespaced = "app.zhaoxi.ultron.doc.v1:" + sourceKey
        let digest = Array(SHA256.hash(data: Data(namespaced.utf8)))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50 // version 5
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // RFC 4122 variant
        let tuple: uuid_t = (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: tuple)
    }

    /// SHA-256 hex digest over title + content for concurrent revision conflict detection (P1-2).
    nonisolated static func contentFingerprint(title: String, content: String) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(title.utf8))
        hasher.update(data: Data([0x00, 0x1F]))
        hasher.update(data: Data(content.utf8))
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func makeSourceKey(messageID: String, index: Int = 0) -> String {
        "\(messageID)#\(max(0, index))"
    }

    nonisolated static func normalizedNamespace(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "default" }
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

    // MARK: - Namespace Isolation & Logout (P0-3)

    /// Isolates local persistence to `documents-<sha256>.json` for `namespace`.
    /// Immediately cancels stale writes/hydration, clears in-memory documents & tombstones, and loads the target file.
    func switchNamespace(_ namespace: String) {
        let normalized = Self.normalizedNamespace(namespace)
        if activeNamespace == normalized {
            return
        }

        hydrationGeneration &+= 1
        hydrationTask?.cancel()
        hydrationTask = nil
        _ = persistGate.advance()
        pendingPersistAfterHydration = false
        mutatedIDsBeforeHydration.removeAll()
        deletedIDsBeforeHydration.removeAll()
        deletedSourceKeysBeforeHydration.removeAll()

        if inMemory {
            if let previous = activeNamespace {
                memoryNamespaceArchives[previous] = MemoryNamespaceArchive(
                    documents: documents,
                    deletedSourceKeys: deletedSourceKeyOrder
                )
            }
            activeNamespace = normalized
            if let saved = memoryNamespaceArchives[normalized] {
                setDeletedSourceKeys(saved.deletedSourceKeys)
                setDocuments(Self.sanitizeIncomingDocuments(saved.documents))
            } else {
                setDeletedSourceKeys([])
                setDocuments([])
            }
            isHydrated = true
            return
        }

        setDeletedSourceKeys([])
        setDocuments([])
        activeNamespace = normalized
        activeStorageURL = Self.namespacedStorageURL(in: baseDirectoryURL, namespace: normalized)
        isHydrated = false
        startAsyncHydration()
    }

    /// Immediately clears in-memory documents & tombstones and cancels any pending disk write tasks on logout.
    func resetForLogout() {
        hydrationGeneration &+= 1
        hydrationTask?.cancel()
        hydrationTask = nil
        _ = persistGate.advance()
        pendingPersistAfterHydration = false
        mutatedIDsBeforeHydration.removeAll()
        deletedIDsBeforeHydration.removeAll()
        deletedSourceKeysBeforeHydration.removeAll()
        activeNamespace = nil
        if inMemory {
            memoryNamespaceArchives.removeAll()
        }
        setDeletedSourceKeys([])
        setDocuments([])
        isHydrated = true
    }

    /// Awaits initial off-main disk hydration when not yet finished (instant no-op if already loaded or `inMemory`).
    func ensureLoaded() async {
        guard !isHydrated, let task = hydrationTask else { return }
        await task.value
    }

    /// Waits for initial hydration and any queued background disk writes to finish (useful in tests and graceful shutdown).
    func flushPersistence() async {
        guard !inMemory else { return }
        await ensureLoaded()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            ioQueue.async {
                continuation.resume()
            }
        }
    }

    // MARK: - Mutations

    /// History/message ingestion backed by immutable `sourceKey` (`"\(sourceMessageID)#\(sourceIndex)"`)
    /// and deterministic UUID. Never resurrects deleted tombstones and never overwrites an existing document's
    /// title, content, or checkbox state.
    @discardableResult
    func ingestFromMessage(
        title: String,
        kind: DocumentKind,
        content: String,
        channelID: String?,
        channelName: String?,
        sourceMessageID: String,
        sourceIndex: Int = 0,
        linkedTaskID: UUID? = nil
    ) -> UltronDocument? {
        guard let cleanSourceMessageID = Self.sanitizeOptional(sourceMessageID, limit: 160) else {
            return nil
        }
        let sourceKey = Self.makeSourceKey(messageID: cleanSourceMessageID, index: sourceIndex)
        guard !isSourceDeleted(sourceKey) else {
            return nil
        }

        if let existing = documentBySourceKey[sourceKey] {
            return existing
        }
        let detID = Self.deterministicID(sourceKey: sourceKey)
        if let existing = document(id: detID) {
            return existing
        }

        let cleanContent = Self.sanitizeContent(content)
        let cleanTitle = Self.sanitizeTitle(title, fallbackKind: kind, fallbackContent: cleanContent)
        let targetTitleKey = Self.normalizeTitleKey(cleanTitle)

        // Seamless migration for pre-fix local documents that lacked `sourceKey`: attach `sourceKey`
        // without overwriting user edits, renames, or checkboxes.
        if let legacyIndex = documents.firstIndex(where: {
            $0.sourceKey == nil && $0.sourceMessageID == cleanSourceMessageID && Self.normalizeTitleKey($0.title) == targetTitleKey
        }) {
            var migrated = documents[legacyIndex]
            migrated.sourceKey = sourceKey
            var next = documents
            next[legacyIndex] = migrated
            setDocuments(next)
            persistIfNeeded()
            return migrated
        }

        let cleanChannelID = Self.sanitizeOptional(channelID, limit: 120)
        let cleanChannelName = Self.sanitizeOptional(channelName, limit: 80)
        let now = Date()
        let doc = UltronDocument(
            id: detID,
            title: cleanTitle,
            kind: kind,
            content: cleanContent,
            channelID: cleanChannelID,
            channelName: cleanChannelName,
            sourceMessageID: cleanSourceMessageID,
            sourceKey: sourceKey,
            linkedTaskID: linkedTaskID,
            version: 1,
            previousVersions: [],
            pinned: false,
            createdAt: now,
            updatedAt: now
        )
        setDocuments(Self.sortDocuments([doc] + documents))
        recordPreHydrationMutation(id: doc.id)
        didMutate()
        return doc
    }

    /// Deduplicates by immutable `sourceKey` (`"\(sourceMessageID)#\(sourceIndex)"`) and deterministic UUID;
    /// updates in place when content/metadata changed.
    @discardableResult
    func upsertFromMessage(
        title: String,
        kind: DocumentKind,
        content: String,
        channelID: String?,
        channelName: String?,
        sourceMessageID: String?,
        sourceIndex: Int = 0,
        linkedTaskID: UUID? = nil
    ) -> UltronDocument {
        let cleanContent = Self.sanitizeContent(content)
        let cleanTitle = Self.sanitizeTitle(title, fallbackKind: kind, fallbackContent: cleanContent)
        let cleanChannelID = Self.sanitizeOptional(channelID, limit: 120)
        let cleanChannelName = Self.sanitizeOptional(channelName, limit: 80)
        let cleanSourceMessageID = Self.sanitizeOptional(sourceMessageID, limit: 160)
        let sourceKey = cleanSourceMessageID.map { Self.makeSourceKey(messageID: $0, index: sourceIndex) }

        if let sk = sourceKey, let msgID = cleanSourceMessageID {
            removeDeletedSourceKey(sk)
            let detID = Self.deterministicID(sourceKey: sk)
            let targetTitleKey = Self.normalizeTitleKey(cleanTitle)
            let existingIndex: Int? = documentBySourceKey[sk].flatMap { indexByID[$0.id] }
                ?? indexByID[detID]
                ?? documents.firstIndex(where: {
                    $0.sourceKey == nil && $0.sourceMessageID == msgID && Self.normalizeTitleKey($0.title) == targetTitleKey
                })

            if let index = existingIndex {
                var existing = documents[index]
                let nextChannelID = cleanChannelID ?? existing.channelID
                let nextChannelName = cleanChannelName ?? existing.channelName
                let nextLinkedTaskID = linkedTaskID ?? existing.linkedTaskID
                let nextSourceKey = existing.sourceKey ?? sk
                let changed = existing.title != cleanTitle
                    || existing.kind != kind
                    || existing.content != cleanContent
                    || existing.channelID != nextChannelID
                    || existing.channelName != nextChannelName
                    || existing.linkedTaskID != nextLinkedTaskID
                    || existing.sourceKey != nextSourceKey

                guard changed else { return existing }

                existing.title = cleanTitle
                existing.kind = kind
                existing.content = cleanContent
                existing.channelID = nextChannelID
                existing.channelName = nextChannelName
                existing.linkedTaskID = nextLinkedTaskID
                existing.sourceKey = nextSourceKey
                existing.updatedAt = Date()

                var next = documents
                next[index] = existing
                setDocuments(Self.sortDocuments(next))
                recordPreHydrationMutation(id: existing.id)
                didMutate()
                return existing
            }
        }

        let now = Date()
        let docID = sourceKey.map(Self.deterministicID(sourceKey:)) ?? UUID()
        let doc = UltronDocument(
            id: docID,
            title: cleanTitle,
            kind: kind,
            content: cleanContent,
            channelID: cleanChannelID,
            channelName: cleanChannelName,
            sourceMessageID: cleanSourceMessageID,
            sourceKey: sourceKey,
            linkedTaskID: linkedTaskID,
            version: 1,
            previousVersions: [],
            pinned: false,
            createdAt: now,
            updatedAt: now
        )
        setDocuments(Self.sortDocuments([doc] + documents))
        recordPreHydrationMutation(id: doc.id)
        didMutate()
        return doc
    }

    @discardableResult
    func createManual(
        title: String,
        kind: DocumentKind,
        content: String = "",
        channelID: String? = nil,
        channelName: String? = nil,
        linkedTaskID: UUID? = nil
    ) -> UltronDocument {
        let cleanContent = Self.sanitizeContent(content)
        let cleanTitle = Self.sanitizeTitle(title, fallbackKind: kind, fallbackContent: cleanContent)
        let now = Date()
        let doc = UltronDocument(
            id: UUID(),
            title: cleanTitle,
            kind: kind,
            content: cleanContent,
            channelID: Self.sanitizeOptional(channelID, limit: 120),
            channelName: Self.sanitizeOptional(channelName, limit: 80),
            sourceMessageID: nil,
            sourceKey: nil,
            linkedTaskID: linkedTaskID,
            version: 1,
            previousVersions: [],
            pinned: false,
            createdAt: now,
            updatedAt: now
        )
        setDocuments(Self.sortDocuments([doc] + documents))
        recordPreHydrationMutation(id: doc.id)
        didMutate()
        return doc
    }

    /// Validated content save that explicitly throws `DocumentSaveError.exceedsSizeLimit`
    /// when UTF-8 payload exceeds `maxDocumentUTF8Bytes` instead of silently truncating (P1-7).
    @discardableResult
    func tryUpdateContent(
        id: UUID,
        title: String? = nil,
        kind: DocumentKind? = nil,
        content: String,
        summary: String? = nil,
        recordVersion: Bool = true
    ) throws -> UltronDocument? {
        guard let index = indexByID[id] else { return nil }
        let cleanContent = Self.sanitizeContent(content)
        let actualBytes = cleanContent.utf8.count
        if actualBytes > Self.maxDocumentUTF8Bytes {
            throw DocumentSaveError.exceedsSizeLimit(actualBytes: actualBytes, maxBytes: Self.maxDocumentUTF8Bytes)
        }
        return applyContentUpdate(
            at: index,
            title: title,
            kind: kind,
            cleanContent: cleanContent,
            summary: summary,
            recordVersion: recordVersion
        )
    }

    @discardableResult
    func updateContent(
        id: UUID,
        title: String? = nil,
        kind: DocumentKind? = nil,
        content: String,
        summary: String? = nil,
        recordVersion: Bool = true
    ) -> UltronDocument? {
        guard let index = indexByID[id] else { return nil }
        let cleanContent = Self.sanitizeContent(content)
        return applyContentUpdate(
            at: index,
            title: title,
            kind: kind,
            cleanContent: cleanContent,
            summary: summary,
            recordVersion: recordVersion
        )
    }

    private func applyContentUpdate(
        at index: Int,
        title: String?,
        kind: DocumentKind?,
        cleanContent: String,
        summary: String?,
        recordVersion: Bool
    ) -> UltronDocument {
        var existing = documents[index]
        let nextTitle: String
        if let rawTitle = title {
            let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            nextTitle = trimmed.isEmpty ? existing.title : Self.sanitize(trimmed, limit: 120)
        } else {
            nextTitle = existing.title
        }
        let nextKind = kind ?? existing.kind

        let titleChanged = nextTitle != existing.title
        let contentChanged = cleanContent != existing.content
        let kindChanged = nextKind != existing.kind
        guard titleChanged || contentChanged || kindChanged else {
            return existing
        }

        let now = Date()
        if recordVersion && (titleChanged || contentChanged) {
            let snapshot = DocumentVersionSnapshot(
                id: UUID(),
                version: existing.version,
                title: existing.title,
                content: existing.content,
                summary: Self.sanitizeOptional(summary, limit: 160),
                createdAt: existing.updatedAt
            )
            var history = existing.previousVersions
            history.insert(snapshot, at: 0)
            if history.count > UltronDocument.maxVersionHistory {
                history = Array(history.prefix(UltronDocument.maxVersionHistory))
            }
            existing.previousVersions = history
            existing.version += 1
        }

        existing.title = nextTitle
        existing.kind = nextKind
        existing.content = cleanContent
        existing.updatedAt = now

        var next = documents
        next[index] = existing
        setDocuments(Self.sortDocuments(next))
        recordPreHydrationMutation(id: existing.id)
        didMutate()
        return existing
    }

    /// Toggles a checkbox line in-place without incrementing `version`, persisting immediately and triggering `onDidMutate`.
    @discardableResult
    func toggleCheckbox(documentID: UUID, lineIndex: Int) -> UltronDocument? {
        guard let index = indexByID[documentID] else { return nil }
        var existing = documents[index]
        let toggled = DocumentBlockParser.togglingCheckbox(in: existing.content, atLineIndex: lineIndex)
        guard toggled != existing.content else { return existing }

        existing.content = toggled
        existing.updatedAt = Date()

        var next = documents
        next[index] = existing
        setDocuments(Self.sortDocuments(next))
        recordPreHydrationMutation(id: existing.id)
        didMutate()
        return existing
    }

    @discardableResult
    func restoreVersion(documentID: UUID, snapshotID: UUID) -> UltronDocument? {
        guard let index = indexByID[documentID] else { return nil }
        var existing = documents[index]
        guard let snapshot = existing.previousVersions.first(where: { $0.id == snapshotID }) else { return nil }

        let now = Date()
        if existing.title != snapshot.title || existing.content != snapshot.content {
            let currentSnapshot = DocumentVersionSnapshot(
                id: UUID(),
                version: existing.version,
                title: existing.title,
                content: existing.content,
                summary: "恢复至 v\(snapshot.version) 前的版本",
                createdAt: existing.updatedAt
            )
            var history = existing.previousVersions
            history.insert(currentSnapshot, at: 0)
            if history.count > UltronDocument.maxVersionHistory {
                history = Array(history.prefix(UltronDocument.maxVersionHistory))
            }
            existing.previousVersions = history
            existing.version += 1
        }

        existing.title = snapshot.title
        existing.content = snapshot.content
        existing.updatedAt = now

        var next = documents
        next[index] = existing
        setDocuments(Self.sortDocuments(next))
        recordPreHydrationMutation(id: existing.id)
        didMutate()
        return existing
    }

    @discardableResult
    func undoLastVersion(documentID: UUID) -> UltronDocument? {
        guard let index = indexByID[documentID] else { return nil }
        var existing = documents[index]
        guard !existing.previousVersions.isEmpty else { return nil }

        let last = existing.previousVersions.removeFirst()
        existing.title = last.title
        existing.content = last.content
        existing.version = max(1, last.version)
        existing.updatedAt = Date()

        var next = documents
        next[index] = existing
        setDocuments(Self.sortDocuments(next))
        recordPreHydrationMutation(id: existing.id)
        didMutate()
        return existing
    }

    func togglePin(id: UUID) {
        guard let index = indexByID[id] else { return }
        var next = documents
        next[index].pinned.toggle()
        next[index].updatedAt = Date()
        setDocuments(Self.sortDocuments(next))
        recordPreHydrationMutation(id: id)
        didMutate()
    }

    func linkToTask(documentID: UUID, taskID: UUID?) {
        guard let index = indexByID[documentID] else { return }
        guard documents[index].linkedTaskID != taskID else { return }
        var next = documents
        next[index].linkedTaskID = taskID
        next[index].updatedAt = Date()
        setDocuments(Self.sortDocuments(next))
        recordPreHydrationMutation(id: documentID)
        didMutate()
    }

    func delete(id: UUID) {
        guard let index = indexByID[id] else { return }
        let removed = documents[index]
        var tombstones: [String] = []
        if let sk = Self.sanitizeOptional(removed.sourceKey, limit: 200) {
            tombstones.append(sk)
        }
        if let msgID = Self.sanitizeOptional(removed.sourceMessageID, limit: 160) {
            tombstones.append(msgID)
            if removed.sourceKey == nil {
                tombstones.append(Self.makeSourceKey(messageID: msgID, index: 0))
            }
        }
        if !tombstones.isEmpty {
            recordDeletedSourceKeys(tombstones)
        }

        var next = documents
        next.remove(at: index)
        setDocuments(next)
        if !isHydrated {
            deletedIDsBeforeHydration.insert(id)
            mutatedIDsBeforeHydration.remove(id)
        }
        didMutate()
    }

    // MARK: - Queries

    func isSourceDeleted(_ sourceKey: String) -> Bool {
        let clean = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        return deletedSourceKeys.contains(clean)
    }

    func document(id: UUID) -> UltronDocument? {
        guard let index = indexByID[id] else { return nil }
        return documents[index]
    }

    func document(forSourceKey sourceKey: String) -> UltronDocument? {
        let clean = sourceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        return documentBySourceKey[clean]
    }

    /// O(1) indexed document count for a channel (pass `nil` or empty string for total count).
    func count(forChannelID channelID: String?) -> Int {
        let clean = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let clean, !clean.isEmpty {
            return countByChannelID[clean] ?? 0
        }
        return documents.count
    }

    /// Pinned documents first, then sorted by `updatedAt` descending. Pass `nil` or empty string for all documents.
    func documents(forChannelID channelID: String?) -> [UltronDocument] {
        let clean = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let clean, !clean.isEmpty {
            return documents.filter { $0.channelID == clean }
        }
        return documents
    }

    func documents(forMessageID messageID: String) -> [UltronDocument] {
        let clean = messageID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }
        return documentsByMessageID[clean] ?? []
    }

    func documents(forTaskID taskID: UUID) -> [UltronDocument] {
        documents.filter { $0.linkedTaskID == taskID }
    }

    // MARK: - Cloud Sync Hooks

    func exportDocuments() -> [UltronDocument] {
        documents
    }

    func exportDeletedSourceKeys() -> [String] {
        deletedSourceKeyOrder
    }

    /// Replaces local documents with an authoritative cloud snapshot without firing `onDidMutate`.
    func applyCloudDocuments(_ incoming: [UltronDocument]) {
        applyCloudState(documents: incoming, deletedSourceKeys: deletedSourceKeyOrder)
    }

    /// Replaces local documents and synced source tombstones without firing `onDidMutate`.
    func applyCloudState(documents incoming: [UltronDocument], deletedSourceKeys incomingDeleted: [String]) {
        // Cloud state supersedes any still-running cold disk hydration.
        hydrationGeneration &+= 1
        hydrationTask?.cancel()
        hydrationTask = nil
        isHydrated = true
        pendingPersistAfterHydration = false
        mutatedIDsBeforeHydration.removeAll()
        deletedIDsBeforeHydration.removeAll()
        deletedSourceKeysBeforeHydration.removeAll()

        let cleanedDocs = Self.sanitizeIncomingDocuments(incoming)
        let cleanedDeleted = Self.sanitizeDeletedSourceKeys(incomingDeleted)
        guard cleanedDocs != documents || cleanedDeleted != deletedSourceKeyOrder else { return }

        isApplyingCloud = true
        defer { isApplyingCloud = false }
        setDeletedSourceKeys(cleanedDeleted)
        setDocuments(cleanedDocs)
        persistIfNeeded()
    }

    #if DEBUG
    /// Populates in-memory preview documents only. Never writes to disk or fires `onDidMutate`.
    func seedPreviewDocuments(_ docs: [UltronDocument]) {
        guard inMemory else { return }
        setDocuments(Self.sanitizeIncomingDocuments(docs))
    }
    #endif

    // MARK: - Sorting & Indexing

    nonisolated static func sortComparator(_ lhs: UltronDocument, _ rhs: UltronDocument) -> Bool {
        if lhs.pinned != rhs.pinned {
            return lhs.pinned
        }
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    nonisolated static func sortDocuments(_ docs: [UltronDocument]) -> [UltronDocument] {
        docs.sorted(by: sortComparator)
    }

    private func setDocuments(_ sorted: [UltronDocument]) {
        documents = sorted
        rebuildIndices()
    }

    private func rebuildIndices() {
        var byID: [UUID: Int] = Dictionary(minimumCapacity: documents.count)
        var bySourceKey: [String: UltronDocument] = [:]
        var byChannel: [String: Int] = [:]
        var byMessage: [String: [UltronDocument]] = [:]

        for (idx, doc) in documents.enumerated() {
            byID[doc.id] = idx
            if let sk = doc.sourceKey, !sk.isEmpty, bySourceKey[sk] == nil {
                bySourceKey[sk] = doc
            }
            if let ch = doc.channelID, !ch.isEmpty {
                byChannel[ch, default: 0] += 1
            }
            if let msg = doc.sourceMessageID, !msg.isEmpty {
                byMessage[msg, default: []].append(doc)
            }
        }

        indexByID = byID
        documentBySourceKey = bySourceKey
        countByChannelID = byChannel
        documentsByMessageID = byMessage
    }

    private func setDeletedSourceKeys(_ keys: [String]) {
        let cleaned = Self.sanitizeDeletedSourceKeys(keys)
        deletedSourceKeyOrder = cleaned
        deletedSourceKeys = Set(cleaned)
    }

    private func recordDeletedSourceKeys(_ keys: [String]) {
        var next = deletedSourceKeyOrder
        var seen = Set<String>()
        var prepended: [String] = []
        for raw in keys {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
            prepended.append(clean)
            if !isHydrated {
                deletedSourceKeysBeforeHydration.insert(clean)
            }
        }
        guard !prepended.isEmpty else { return }
        next.removeAll { seen.contains($0) }
        next.insert(contentsOf: prepended, at: 0)
        if next.count > Self.maxDeletedSourceKeys {
            next = Array(next.prefix(Self.maxDeletedSourceKeys))
        }
        deletedSourceKeyOrder = next
        deletedSourceKeys = Set(next)
    }

    private func removeDeletedSourceKey(_ key: String) {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if deletedSourceKeys.remove(clean) != nil {
            deletedSourceKeyOrder.removeAll { $0 == clean }
        }
        deletedSourceKeysBeforeHydration.remove(clean)
    }

    // MARK: - Off-Main Serial Persistence

    private func didMutate() {
        persistIfNeeded()
        guard !isApplyingCloud else { return }
        onDidMutate?()
    }

    private func recordPreHydrationMutation(id: UUID) {
        guard !isHydrated else { return }
        mutatedIDsBeforeHydration.insert(id)
        deletedIDsBeforeHydration.remove(id)
    }

    private func startAsyncHydration() {
        guard let fileURL = activeStorageURL else {
            isHydrated = true
            return
        }
        hydrationGeneration &+= 1
        let gen = hydrationGeneration
        let queue = ioQueue
        hydrationTask = Task { [weak self] in
            let loaded: (documents: [UltronDocument], deletedSourceKeys: [String]) = await withCheckedContinuation { continuation in
                queue.async {
                    continuation.resume(returning: Self.readArchiveFromDisk(at: fileURL))
                }
            }
            guard !Task.isCancelled, let self, self.hydrationGeneration == gen else { return }
            self.installHydratedArchive(documents: loaded.documents, deletedSourceKeys: loaded.deletedSourceKeys)
        }
    }

    private func installHydratedArchive(documents loadedDocs: [UltronDocument], deletedSourceKeys loadedDeleted: [String]) {
        isHydrated = true
        hydrationTask = nil

        let hadPreHydrationMutations = pendingPersistAfterHydration
            || !documents.isEmpty
            || !mutatedIDsBeforeHydration.isEmpty
            || !deletedIDsBeforeHydration.isEmpty
            || !deletedSourceKeysBeforeHydration.isEmpty

        let sanitizedLoaded = Self.sanitizeIncomingDocuments(loadedDocs)
        let mergedDeleted = Self.sanitizeDeletedSourceKeys(deletedSourceKeyOrder + loadedDeleted)
        setDeletedSourceKeys(mergedDeleted)

        if documents.isEmpty && deletedIDsBeforeHydration.isEmpty && deletedSourceKeysBeforeHydration.isEmpty {
            setDocuments(sanitizedLoaded)
        } else {
            let localByID = Dictionary(documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let localSourceKeys = Set(documents.compactMap(\.sourceKey))
            var merged = documents
            for diskDoc in sanitizedLoaded {
                if deletedIDsBeforeHydration.contains(diskDoc.id) { continue }
                if mutatedIDsBeforeHydration.contains(diskDoc.id) { continue }
                if localByID[diskDoc.id] != nil { continue }
                if let sk = diskDoc.sourceKey {
                    if deletedSourceKeysBeforeHydration.contains(sk) { continue }
                    if localSourceKeys.contains(sk) { continue }
                }
                merged.append(diskDoc)
            }
            setDocuments(Self.sortDocuments(merged))
        }

        mutatedIDsBeforeHydration.removeAll()
        deletedIDsBeforeHydration.removeAll()
        deletedSourceKeysBeforeHydration.removeAll()

        if hadPreHydrationMutations {
            pendingPersistAfterHydration = false
            persistIfNeeded()
        }
    }

    private func persistIfNeeded() {
        guard !inMemory, let fileURL = activeStorageURL else { return }
        guard isHydrated else {
            // Defer disk writes until initial hydration reconciles existing disk data (P1-6).
            pendingPersistAfterHydration = true
            return
        }
        pendingPersistAfterHydration = false
        let docsSnapshot = documents
        let deletedSnapshot = deletedSourceKeyOrder
        let generation = persistGate.advance()
        let gate = persistGate
        ioQueue.async {
            guard gate.isCurrent(generation) else { return }
            Self.writeArchiveToDisk(documents: docsSnapshot, deletedSourceKeys: deletedSnapshot, to: fileURL)
        }
    }

    private nonisolated static func defaultStorageDirectoryURL() -> URL? {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("Ultron", isDirectory: true)
    }

    private nonisolated static func defaultStorageURL() -> URL? {
        defaultStorageDirectoryURL()?
            .appendingPathComponent("documents.json", isDirectory: false)
    }

    private nonisolated static func namespacedStorageURL(in directoryURL: URL?, namespace: String) -> URL? {
        guard let dir = directoryURL ?? defaultStorageDirectoryURL() else { return nil }
        let digest = SHA256.hash(data: Data(namespace.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("documents-\(digest).json", isDirectory: false)
    }

    private nonisolated static func readArchiveFromDisk(at fileURL: URL) -> (documents: [UltronDocument], deletedSourceKeys: [String]) {
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else { return ([], []) }
        let decoder = makeDecoder()
        if let archive = try? decoder.decode(PersistedDocumentArchive.self, from: data) {
            return (archive.documents, archive.deletedSourceKeys)
        }
        if let decoded = try? decoder.decode([UltronDocument].self, from: data) {
            return (decoded, [])
        }
        if let lossy = try? decoder.decode(LossyDocumentArray.self, from: data) {
            return (lossy.elements, [])
        }
        return ([], [])
    }

    private nonisolated static func writeArchiveToDisk(documents docs: [UltronDocument], deletedSourceKeys: [String], to fileURL: URL) {
        let fm = FileManager.default
        let dirURL = fileURL.deletingLastPathComponent()
        var dirAttrs: [FileAttributeKey: Any] = [.posixPermissions: NSNumber(value: 0o700)]
        #if os(iOS)
        dirAttrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        do {
            try fm.createDirectory(at: dirURL, withIntermediateDirectories: true, attributes: dirAttrs)
            try? fm.setAttributes(dirAttrs, ofItemAtPath: dirURL.path)

            let archive = PersistedDocumentArchive(
                schemaVersion: 2,
                documents: docs,
                deletedSourceKeys: sanitizeDeletedSourceKeys(deletedSourceKeys)
            )
            let data = try makeEncoder().encode(archive)
            #if os(iOS)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try data.write(to: fileURL, options: [.atomic])
            #endif

            var fileAttrs: [FileAttributeKey: Any] = [.posixPermissions: NSNumber(value: 0o600)]
            #if os(iOS)
            fileAttrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
            #endif
            try? fm.setAttributes(fileAttrs, ofItemAtPath: fileURL.path)
        } catch {
            // Best-effort persistence; never crash or block main thread.
        }
    }

    private nonisolated static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, enc in
            var container = enc.singleValueContainer()
            try container.encode(DocumentDateCodec.shared.string(from: date))
        }
        return encoder
    }

    private nonisolated static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let container = try dec.singleValueContainer()
            if let raw = try? container.decode(String.self), let date = DocumentDateCodec.shared.date(from: raw) {
                return date
            }
            if let seconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: seconds)
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported document date")
        }
        return decoder
    }

    // MARK: - Sanitization

    nonisolated static func sanitizeDeletedSourceKeys(_ keys: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(min(keys.count, maxDeletedSourceKeys))
        for raw in keys {
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.count <= 200, seen.insert(clean).inserted else { continue }
            result.append(clean)
            if result.count >= maxDeletedSourceKeys { break }
        }
        return result
    }

    private nonisolated static func sanitizeIncomingDocuments(_ incoming: [UltronDocument]) -> [UltronDocument] {
        var seen = Set<UUID>()
        let cleaned: [UltronDocument] = incoming.compactMap { item in
            guard seen.insert(item.id).inserted else { return nil }
            let cleanContent = sanitizeContent(item.content)
            let cleanTitle = sanitize(item.title, limit: 120)
            guard !cleanTitle.isEmpty else { return nil }
            return UltronDocument(
                id: item.id,
                title: cleanTitle,
                kind: item.kind,
                content: cleanContent,
                channelID: sanitizeOptional(item.channelID, limit: 120),
                channelName: sanitizeOptional(item.channelName, limit: 80),
                sourceMessageID: sanitizeOptional(item.sourceMessageID, limit: 160),
                sourceKey: sanitizeOptional(item.sourceKey, limit: 200),
                linkedTaskID: item.linkedTaskID,
                version: max(1, item.version),
                previousVersions: Array(item.previousVersions.prefix(UltronDocument.maxVersionHistory)),
                pinned: item.pinned,
                createdAt: item.createdAt,
                updatedAt: item.updatedAt
            )
        }
        return sortDocuments(cleaned)
    }

    private nonisolated static func sanitize(_ raw: String, limit: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.count <= limit ? trimmed : String(trimmed.prefix(limit))
    }

    private nonisolated static func sanitizeOptional(_ raw: String?, limit: Int) -> String? {
        guard let raw else { return nil }
        let cleaned = sanitize(raw, limit: limit)
        return cleaned.isEmpty ? nil : cleaned
    }

    private nonisolated static func sanitizeTitle(_ raw: String, fallbackKind: DocumentKind, fallbackContent: String) -> String {
        let cleaned = sanitize(raw, limit: 120)
        if !cleaned.isEmpty { return cleaned }
        if !fallbackContent.isEmpty {
            return DocumentStreamSplitter.deriveTitleFromContent(fallbackContent, fallbackKind: fallbackKind)
        }
        return "未命名\(fallbackKind.title)"
    }

    /// Trims outer blank newlines only; never silently truncates document content (P1-7).
    private nonisolated static func sanitizeContent(_ raw: String) -> String {
        let scalars = raw.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end && (scalars[start] == "\n" || scalars[start] == "\r") {
            start = scalars.index(after: start)
        }
        while end > start {
            let prev = scalars.index(before: end)
            if scalars[prev] == "\n" || scalars[prev] == "\r" {
                end = prev
            } else {
                break
            }
        }
        return String(scalars[start..<end])
    }

    private nonisolated static func normalizeTitleKey(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()
    }
}

// MARK: - Private Concurrency & Date Helpers

private final class DocumentDateCodec: @unchecked Sendable {
    static let shared = DocumentDateCodec()
    private let lock = NSLock()
    private let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    func string(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return fractional.string(from: date)
    }

    func date(from raw: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return fractional.date(from: raw) ?? plain.date(from: raw)
    }
}

private final class DocumentGenerationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UInt64 = 0

    func advance() -> UInt64 {
        lock.lock()
        value &+= 1
        let next = value
        lock.unlock()
        return next
    }

    func isCurrent(_ expected: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return value == expected
    }
}

private struct LossyDocumentArray: Decodable {
    let elements: [UltronDocument]

    private struct AnyDecodable: Decodable {
        init(from decoder: Decoder) throws {}
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var items: [UltronDocument] = []
        while !container.isAtEnd {
            if let value = try? container.decode(UltronDocument.self) {
                items.append(value)
            } else {
                _ = try? container.decode(AnyDecodable.self)
            }
        }
        elements = items
    }
}

private struct LossyStringArray: Decodable {
    let elements: [String]

    private struct AnyDecodable: Decodable {
        init(from decoder: Decoder) throws {}
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var items: [String] = []
        while !container.isAtEnd {
            if let value = try? container.decode(String.self) {
                items.append(value)
            } else {
                _ = try? container.decode(AnyDecodable.self)
            }
        }
        elements = items
    }
}
