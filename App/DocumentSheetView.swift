import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - Zoom Transition Cross-Version Wrappers

extension View {
    @ViewBuilder
    func ultronZoomSource<ID: Hashable>(id: ID, in namespace: Namespace.ID, cornerRadius: CGFloat = 14) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            self.matchedTransitionSource(id: id, in: namespace) { configuration in
                configuration.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            }
        } else {
            self
        }
    }

    @ViewBuilder
    func ultronZoomDestination<ID: Hashable>(id: ID?, in namespace: Namespace.ID) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *), let id {
            self.navigationTransition(.zoom(sourceID: id, in: namespace))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

// MARK: - Shared Duet Document Styling, Formatters & Section Parse Cache

private enum DuetDocumentStyle {
    /// Exact Claude Duet inline link blue (09:49 reference).
    static func linkBlue(_ palette: UltronPalette) -> Color {
        palette.isDark
            ? Color(red: 0.47, green: 0.67, blue: 0.95)
            : Color(red: 0.196, green: 0.408, blue: 0.710)
    }

    static func linkBlueWash(_ palette: UltronPalette) -> Color {
        linkBlue(palette).opacity(palette.isDark ? 0.18 : 0.095)
    }

    /// Warm Duet amber-brown for needs-review task rings & subtitles (09:51 reference).
    static func reviewBrown(_ palette: UltronPalette) -> Color {
        palette.isDark
            ? Color(red: 0.85, green: 0.67, blue: 0.38)
            : Color(red: 0.54, green: 0.39, blue: 0.16)
    }

    /// Warm Duet emerald for checkmarks & completed confirmations.
    static func emerald(_ palette: UltronPalette) -> Color {
        palette.isDark
            ? Color(red: 0.30, green: 0.74, blue: 0.57)
            : Color(red: 0.19, green: 0.56, blue: 0.42)
    }

    static func emeraldWash(_ palette: UltronPalette) -> Color {
        emerald(palette).opacity(palette.isDark ? 0.20 : 0.115)
    }

    static func emeraldBorder(_ palette: UltronPalette) -> Color {
        emerald(palette).opacity(palette.isDark ? 0.32 : 0.22)
    }

    static func kindAccent(_ kind: DocumentKind, palette: UltronPalette) -> Color {
        switch kind {
        case .checklist:
            return emerald(palette)
        case .plan:
            return linkBlue(palette)
        case .note:
            return palette.isDark
                ? Color(red: 0.88, green: 0.50, blue: 0.39)
                : Color.vermilion
        case .draft:
            return Color.amberWarm
        case .code:
            return palette.isDark
                ? Color(red: 0.67, green: 0.64, blue: 0.88)
                : Color(red: 0.42, green: 0.39, blue: 0.66)
        }
    }

    static func kindWash(_ kind: DocumentKind, palette: UltronPalette) -> Color {
        kindAccent(kind, palette: palette).opacity(palette.isDark ? 0.20 : 0.11)
    }
}

private enum DocumentDateFormatters {
    static let monthDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    static let monthDayTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    static let hourMinute: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func shortDate(_ date: Date) -> String {
        monthDay.string(from: date)
    }

    static func versionTimestamp(_ date: Date) -> String {
        monthDayTime.string(from: date)
    }

    static func relativeDate(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let elapsed = now.timeIntervalSince(date)
        if elapsed >= 0 && elapsed < 60 {
            return "刚刚"
        }
        if elapsed >= 60 && elapsed < 3600 {
            return "\(max(1, Int(elapsed / 60)))分钟"
        }
        if calendar.isDateInToday(date) {
            return "今天 \(hourMinute.string(from: date))"
        }
        if calendar.isDateInYesterday(date) {
            return "昨天 \(hourMinute.string(from: date))"
        }
        return monthDay.string(from: date)
    }
}

private enum DocumentSectionCache {
    private final class Box {
        let sections: [DocumentBlockParser.DocumentSection]
        init(_ sections: [DocumentBlockParser.DocumentSection]) {
            self.sections = sections
        }
    }

    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 128
        c.totalCostLimit = 4 << 20
        return c
    }()

    static func sections(for markdown: String) -> [DocumentBlockParser.DocumentSection] {
        let key = markdown as NSString
        if let hit = cache.object(forKey: key) {
            return hit.sections
        }
        let parsed = DocumentBlockParser.parseSections(markdown)
        cache.setObject(Box(parsed), forKey: key, cost: markdown.utf8.count)
        return parsed
    }
}

private struct DuetBranchConnectorShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let startX = rect.minX + 1.5
        let targetY = min(rect.maxY - 6, max(16, rect.height * 0.44))
        let radius: CGFloat = min(9, max(4, (rect.maxX - startX) * 0.55))

        path.move(to: CGPoint(x: startX, y: rect.minY))
        path.addLine(to: CGPoint(x: startX, y: max(rect.minY, targetY - radius)))
        path.addQuadCurve(
            to: CGPoint(x: startX + radius, y: targetY),
            control: CGPoint(x: startX, y: targetY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: targetY))
        return path
    }
}

private struct DocumentSheetChromeModifier: ViewModifier {
    let minWidth: CGFloat
    let idealWidth: CGFloat
    let minHeight: CGFloat
    let idealHeight: CGFloat

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
        } else {
            content.presentationCornerRadius(28)
        }
        #else
        content.frame(minWidth: minWidth, idealWidth: idealWidth, minHeight: minHeight, idealHeight: idealHeight)
        #endif
    }
}

// MARK: - 1. Inline Document Chip View (1:1 Claude Duet Inline Underlined Link)

struct InlineDocumentChipView: View {
    let document: UltronDocument
    let palette: UltronPalette
    let onOpen: () -> Void

    init(document: UltronDocument, palette: UltronPalette, onOpen: @escaping () -> Void) {
        self.document = document
        self.palette = palette
        self.onOpen = onOpen
    }

    var body: some View {
        let blue = DuetDocumentStyle.linkBlue(palette)
        let progress = document.checklistProgress

        Button {
            Haptics.tap()
            onOpen()
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: "doc.text")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(blue)

                Text(verbatim: document.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(blue)
                    .underline(true, color: blue.opacity(0.60))
                    .lineLimit(1)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel(accessibilitySummary(progress: progress))
    }

    private func accessibilitySummary(progress: (completed: Int, total: Int)) -> String {
        if progress.total > 0 {
            return "打开\(document.kind.title)：\(document.title)，已完成 \(progress.completed) 项，共 \(progress.total) 项"
        }
        return "打开\(document.kind.title)：\(document.title)"
    }
}

// MARK: - 2. Inline Document Preview Card (Restrained Task Branch Card)

struct InlineDocumentPreviewCard: View {
    let document: UltronDocument
    let palette: UltronPalette
    let showBranchLine: Bool
    let onOpen: () -> Void

    init(
        document: UltronDocument,
        palette: UltronPalette,
        showBranchLine: Bool = false,
        onOpen: @escaping () -> Void
    ) {
        self.document = document
        self.palette = palette
        self.showBranchLine = showBranchLine
        self.onOpen = onOpen
    }

    var body: some View {
        if showBranchLine {
            HStack(alignment: .top, spacing: 6.5) {
                DuetBranchConnectorShape()
                    .stroke(
                        palette.tertiaryInk.opacity(palette.isDark ? 0.36 : 0.28),
                        style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: 18)
                    .padding(.top, -4)
                    .accessibilityHidden(true)

                cardButton
            }
            .padding(.leading, 9.5)
        } else {
            cardButton
        }
    }

    private var cardButton: some View {
        let progress = document.checklistProgress
        let snippet = document.previewSnippet

        return Button {
            Haptics.tap()
            onOpen()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 13.5, weight: .regular))
                        .foregroundStyle(palette.secondaryInk)
                        .accessibilityHidden(true)

                    Text(verbatim: document.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if progress.total > 0 {
                        Text("\(progress.completed)/\(progress.total)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(palette.tertiaryInk.opacity(0.75))
                }

                if !snippet.isEmpty {
                    Text(verbatim: snippet)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(2.5)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 12.5)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.985))
        .accessibilityLabel(cardAccessibilityLabel(progress: progress))
    }

    private func cardAccessibilityLabel(progress: (completed: Int, total: Int)) -> String {
        var parts = ["打开\(document.kind.title)：\(document.title)"]
        if document.version > 1 {
            parts.append("第 \(document.version) 版")
        }
        if progress.total > 0 {
            if progress.completed == progress.total {
                parts.append("全部完成")
            } else {
                parts.append("已完成 \(progress.completed) 项，共 \(progress.total) 项")
            }
        }
        return parts.joined(separator: "，")
    }
}

// MARK: - 3. Streaming Document Pill View (Zero XML Flicker)

struct StreamingDocumentPillView: View {
    let title: String
    let kind: DocumentKind
    let palette: UltronPalette

    init(title: String, kind: DocumentKind, palette: UltronPalette) {
        self.title = title
        self.kind = kind
        self.palette = palette
    }

    var body: some View {
        let accent = DuetDocumentStyle.kindAccent(kind, palette: palette)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = cleanTitle.isEmpty ? "正在整理\(kind.title)" : cleanTitle

        HStack(spacing: 9) {
            PulseDot(color: accent, size: 6.5, active: true)

            Image(systemName: kind.icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(accent)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(verbatim: resolvedTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(1)

                ShimmerText(
                    "正在为你整理\(kind.title)…",
                    font: .caption,
                    baseColor: palette.secondaryInk
                )
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accent.opacity(palette.isDark ? 0.28 : 0.20), lineWidth: 0.75)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("正在生成\(kind.title)：\(resolvedTitle)")
    }
}

// MARK: - 4. Document Candidate Banner View (One-Tap Promote Long Reply)

struct DocumentCandidateBannerView: View {
    let title: String
    let kind: DocumentKind
    let palette: UltronPalette
    let onPromote: () -> Void

    init(title: String, kind: DocumentKind, palette: UltronPalette, onPromote: @escaping () -> Void) {
        self.title = title
        self.kind = kind
        self.palette = palette
        self.onPromote = onPromote
    }

    var body: some View {
        let accent = DuetDocumentStyle.kindAccent(kind, palette: palette)
        let blue = DuetDocumentStyle.linkBlue(palette)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)

        Button {
            Haptics.tap()
            onPromote()
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(DuetDocumentStyle.kindWash(kind, palette: palette))
                    Image(systemName: kind.icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("收进可勾选文档")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)

                    if !cleanTitle.isEmpty {
                        Text(verbatim: cleanTitle)
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryInk)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                HStack(spacing: 3.5) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                    Text("收进")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(blue)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(DuetDocumentStyle.linkBlueWash(palette), in: Capsule())
            }
            .padding(.horizontal, 11.5)
            .padding(.vertical, 8.5)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityLabel("将「\(cleanTitle.isEmpty ? kind.title : cleanTitle)」收进可勾选文档")
    }
}

// MARK: - 5. Full-Screen Collaborative Document Sheet (Claude Duet 00-08-18)

@MainActor
struct DocumentSheetView: View {
    let documentID: UUID
    @ObservedObject var documentStore: DocumentStore
    @ObservedObject var taskStore: TaskStore
    let palette: UltronPalette
    let isRevising: Bool
    let revisionStatusText: String?
    let initialShowRevisionBar: Bool
    let restoredRevisionToken: UUID?
    let restoredRevisionInstruction: String?
    let onConsumeRestoredRevision: (() -> Void)?
    let onRequestRevision: (UltronDocument, String) -> Bool
    let onCreateTaskFromLine: ((String, UltronDocument) -> Void)?
    let onOpenTask: ((UltronTask) -> Void)?
    let onDelete: ((UUID) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isEditing = false
    @State private var editTitleDraft = ""
    @State private var editContentDraft = ""
    @State private var editKindDraft: DocumentKind = .note
    @State private var editUndoStack: [String] = []
    @State private var editRedoStack: [String] = []
    @State private var suppressedHistoryDraft: String? = nil
    @State private var editSaveError: String? = nil

    @State private var showRevisionBar: Bool
    @State private var revisionInstruction = ""
    @FocusState private var revisionFieldFocused: Bool
    @State private var revisionFocusTask: Task<Void, Never>?

    @State private var collapsedSectionIDs: Set<String> = []
    @State private var showVersionHistory = false
    @State private var showDeleteConfirmation = false
    @State private var dismissedUndoBannerVersion: Int? = nil

    @State private var inlineFeedback: String? = nil
    @State private var feedbackDismissTask: Task<Void, Never>?

    @StateObject private var annotationStore: DocumentAnnotationStore
    @State private var activeAnnotationComposer: DocumentAnnotationComposerRequest? = nil
    @State private var activeAnnotationsList: DocumentAnnotationsListMode? = nil

    init(
        documentID: UUID,
        documentStore: DocumentStore,
        taskStore: TaskStore,
        palette: UltronPalette,
        isRevising: Bool = false,
        revisionStatusText: String? = nil,
        initialShowRevisionBar: Bool = false,
        restoredRevisionToken: UUID? = nil,
        restoredRevisionInstruction: String? = nil,
        onConsumeRestoredRevision: (() -> Void)? = nil,
        onRequestRevision: @escaping (UltronDocument, String) -> Bool,
        onCreateTaskFromLine: ((String, UltronDocument) -> Void)? = nil,
        onOpenTask: ((UltronTask) -> Void)? = nil,
        onDelete: ((UUID) -> Void)? = nil
    ) {
        self.documentID = documentID
        self.documentStore = documentStore
        self.taskStore = taskStore
        self.palette = palette
        self.isRevising = isRevising
        self.revisionStatusText = revisionStatusText
        self.initialShowRevisionBar = initialShowRevisionBar
        self.restoredRevisionToken = restoredRevisionToken
        self.restoredRevisionInstruction = restoredRevisionInstruction
        self.onConsumeRestoredRevision = onConsumeRestoredRevision
        self.onRequestRevision = onRequestRevision
        self.onCreateTaskFromLine = onCreateTaskFromLine
        self.onOpenTask = onOpenTask
        self.onDelete = onDelete
        self._showRevisionBar = State(initialValue: initialShowRevisionBar)
        self._annotationStore = StateObject(
            wrappedValue: DocumentAnnotationStore(
                documentID: documentID,
                inMemory: documentStore.inMemory
            )
        )
    }

    private var liveDocument: UltronDocument? {
        documentStore.document(id: documentID)
    }

    private var trimmedRevisionInstruction: String {
        revisionInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var documentCanvas: Color {
        palette.isDark
            ? palette.paper
            : Color(red: 0.992, green: 0.989, blue: 0.982)
    }

    var body: some View {
        Group {
            if let doc = liveDocument {
                documentBody(for: doc)
            } else {
                missingDocumentView
            }
        }
        .background(documentCanvas.ignoresSafeArea())
        #if os(iOS)
        .presentationDragIndicator(.hidden)
        #endif
        .modifier(DocumentSheetChromeModifier(minWidth: 560, idealWidth: 660, minHeight: 560, idealHeight: 720))
        .onAppear {
            applyRestoredRevisionInstructionIfNeeded()
            if initialShowRevisionBar && !isEditing && !documentStore.inMemory {
                scheduleRevisionFocus(delayMilliseconds: 90)
            }
        }
        .onChange(of: documentID) { _, newID in
            activeAnnotationComposer = nil
            activeAnnotationsList = nil
            annotationStore.switchDocument(newID)
        }
        .onChange(of: restoredRevisionToken) { _, _ in
            applyRestoredRevisionInstructionIfNeeded()
        }
        .onDisappear {
            revisionFocusTask?.cancel()
            revisionFocusTask = nil
            feedbackDismissTask?.cancel()
            feedbackDismissTask = nil
        }
    }

    // MARK: - Main Document Layout

    private func documentBody(for doc: UltronDocument) -> some View {
        let linkedTask = doc.linkedTaskID.flatMap { taskID in
            taskStore.tasks.first(where: { $0.id == taskID })
        }
        let sections = DocumentSectionCache.sections(for: doc.content)
        let annotatableBlocks = Self.collectAnnotatableBlocks(from: sections)
        let matchResult = DocumentAnnotationStore.match(
            annotations: annotationStore.annotations,
            against: annotatableBlocks
        )
        let childAnnotationCounts = Self.childAnnotationCountsBySection(
            sections: sections,
            matchResult: matchResult
        )
        let hasPendingAnnotations = !annotationStore.annotations.isEmpty
        let showsBottomBar = !isEditing && (showRevisionBar || hasPendingAnnotations)

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                if isRevising {
                    revisingStatusBanner
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let feedback = inlineFeedback {
                    inlineFeedbackPill(feedback)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }

                if isEditing {
                    editorContentView
                } else {
                    readingHeaderView(doc: doc)
                    readingSectionsView(
                        doc: doc,
                        sections: sections,
                        matchResult: matchResult,
                        childAnnotationCounts: childAnnotationCounts
                    )
                }
            }
            .frame(maxWidth: 700, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, showsBottomBar ? 28 : 56)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .ultronScrollEdgeSoft(.vertical)
        .ultronSafeAreaBar(edge: .top, palette: palette) {
            topFloatingControlBar(doc: doc, linkedTask: linkedTask)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showsBottomBar {
                VStack(spacing: 8) {
                    if hasPendingAnnotations {
                        pendingAnnotationsBar(
                            doc: doc,
                            unmatchedCount: matchResult.unmatchedCount
                        )
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if showRevisionBar {
                        revisionComposerBar(doc: doc)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .background {
                    LinearGradient(
                        stops: [
                            .init(color: documentCanvas.opacity(0.0), location: 0.0),
                            .init(color: documentCanvas.opacity(0.92), location: 0.35),
                            .init(color: documentCanvas, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea(.container, edges: .bottom)
                    .allowsHitTesting(false)
                }
            }
        }
        .animation(UltronMotion.resolve(UltronMotion.morph, reduceMotion: reduceMotion), value: isEditing)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: showRevisionBar)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: annotationStore.annotations)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: isRevising)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: doc.version)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: collapsedSectionIDs)
        .animation(UltronMotion.resolve(UltronMotion.toast, reduceMotion: reduceMotion), value: inlineFeedback)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: editSaveError)
        .sheet(isPresented: $showVersionHistory) {
            DocumentVersionHistorySheet(
                document: doc,
                palette: palette
            ) { snapshot in
                Haptics.success()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    _ = documentStore.restoreVersion(documentID: doc.id, snapshotID: snapshot.id)
                }
                showFeedback("已恢复至 v\(snapshot.version)")
            }
        }
        .sheet(item: $activeAnnotationComposer) { request in
            DocumentAnnotationComposerSheet(
                request: request,
                currentCount: annotationStore.annotations.count,
                palette: palette,
                disableAutoFocus: annotationStore.inMemory,
                onAdd: { excerpt, occurrenceIndex, comment in
                    handleAddAnnotation(excerpt: excerpt, occurrenceIndex: occurrenceIndex, comment: comment)
                },
                onUpdate: { annotationID, comment in
                    handleUpdateAnnotation(id: annotationID, comment: comment)
                },
                onDelete: { annotationID in
                    handleDeleteAnnotation(id: annotationID)
                }
            )
        }
        .sheet(item: $activeAnnotationsList) { listMode in
            DocumentAnnotationsListSheet(
                annotationStore: annotationStore,
                mode: listMode,
                annotatableBlocks: annotatableBlocks,
                palette: palette,
                isRevising: isRevising,
                disableAutoFocus: annotationStore.inMemory,
                onRequestRevisionFromAnnotations: {
                    submitAnnotatedRevision(doc: doc)
                },
                onShowFeedback: { message in
                    showFeedback(message)
                }
            )
        }
        .confirmationDialog(
            "删除这篇文档？",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除文档", role: .destructive) {
                Haptics.warning()
                let idToDelete = doc.id
                annotationStore.clearAll()
                documentStore.delete(id: idToDelete)
                onDelete?(idToDelete)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("「\(doc.title)」及其历史版本将从本地与云端同步移除。")
        }
        .onChange(of: doc.version) { _, newVersion in
            if dismissedUndoBannerVersion != nil && dismissedUndoBannerVersion != newVersion {
                dismissedUndoBannerVersion = nil
            }
        }
    }

    // MARK: - Top Floating Liquid Glass Control Bar (Claude Duet 00-08-18)

    private func topFloatingControlBar(doc: UltronDocument, linkedTask: UltronTask?) -> some View {
        UltronGlassContainer(spacing: 10) {
            HStack(spacing: 10) {
                if isEditing {
                    Button {
                        Haptics.tap()
                        cancelEditing()
                    } label: {
                        Text("取消")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 15)
                            .frame(height: 40)
                            .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .accessibilityLabel("取消编辑")

                    Spacer(minLength: 8)

                    HStack(spacing: 2) {
                        Button {
                            performEditUndo()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(editUndoStack.isEmpty ? palette.tertiaryInk.opacity(0.45) : palette.ink)
                                .frame(width: 38, height: 38)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(editUndoStack.isEmpty)
                        .accessibilityLabel("撤销编辑")

                        Rectangle()
                            .fill(palette.hairline)
                            .frame(width: 0.7, height: 18)

                        Button {
                            performEditRedo()
                        } label: {
                            Image(systemName: "arrow.uturn.forward")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(editRedoStack.isEmpty ? palette.tertiaryInk.opacity(0.45) : palette.ink)
                                .frame(width: 38, height: 38)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(editRedoStack.isEmpty)
                        .accessibilityLabel("重做编辑")
                    }
                    .padding(.horizontal, 4)
                    .frame(height: 40)
                    .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)

                    Button {
                        commitEditing(doc: doc)
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(palette.composerActionForeground)
                            .frame(width: 40, height: 40)
                            .background(palette.composerActionFill, in: Circle())
                            .shadow(color: palette.contactShadow, radius: 3, x: 0, y: 1)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.94))
                    .accessibilityLabel("完成编辑")
                } else {
                    Button {
                        Haptics.tap()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .floatingCircleSurface(palette, size: 40)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.94))
                    .accessibilityLabel("关闭文档")

                    Spacer(minLength: 8)

                    HStack(spacing: 2) {
                        Button {
                            Haptics.tap()
                            toggleRevisionBar()
                        } label: {
                            Image(systemName: showRevisionBar ? "bubble.left.fill" : "bubble.left")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(showRevisionBar ? palette.composerActionForeground : palette.ink)
                                .frame(width: 34, height: 34)
                                .background(
                                    showRevisionBar ? palette.composerActionFill : Color.clear,
                                    in: Circle()
                                )
                                .contentShape(Circle())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.93))
                        .accessibilityLabel(showRevisionBar ? "收起修改请求输入栏" : "向 Ultron 提出修改请求")

                        ShareLink(
                            item: "# \(doc.title)\n\n\(doc.content)",
                            subject: Text(doc.title)
                        ) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.ink)
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("分享文档")

                        Menu {
                            Button {
                                Haptics.tap()
                                beginEditing(doc: doc)
                            } label: {
                                Label("编辑正文", systemImage: "pencil")
                            }

                            Button {
                                Haptics.tap()
                                showVersionHistory = true
                            } label: {
                                Label(
                                    doc.previousVersions.isEmpty ? "版本历史（v\(doc.version)）" : "版本历史（\(doc.previousVersions.count + 1) 个版本）",
                                    systemImage: "clock.arrow.circlepath"
                                )
                            }

                            Button {
                                Haptics.soft()
                                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                    documentStore.togglePin(id: doc.id)
                                }
                                showFeedback(doc.pinned ? "已取消固定" : "已固定到频道")
                            } label: {
                                Label(
                                    doc.pinned ? "取消固定" : "固定到频道",
                                    systemImage: doc.pinned ? "pin.slash" : "pin"
                                )
                            }

                            if let linkedTask, let onOpenTask {
                                Button {
                                    Haptics.tap()
                                    onOpenTask(linkedTask)
                                } label: {
                                    Label("查看关联任务", systemImage: "checklist")
                                }
                            }

                            Button {
                                Haptics.success()
                                MessageBody.copy("# \(doc.title)\n\n\(doc.content)")
                                showFeedback("已复制 Markdown")
                            } label: {
                                Label("复制 Markdown", systemImage: "doc.on.doc")
                            }

                            Divider()

                            Button(role: .destructive) {
                                Haptics.warning()
                                showDeleteConfirmation = true
                            } label: {
                                Label("删除文档", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(palette.ink)
                                .frame(width: 36, height: 36)
                                .contentShape(Circle())
                        }
                        #if os(macOS)
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        #endif
                        .accessibilityLabel("更多文档操作")
                    }
                    .padding(.horizontal, 4)
                    .frame(height: 40)
                    .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)
        }
    }

    // MARK: - Revising & Version Undo Banners

    private var revisingStatusBanner: some View {
        HStack(spacing: 9) {
            PulseDot(color: Color.vermilion, size: 6.5, active: true)
            ShimmerText(
                revisionStatusText ?? "Ultron 正在按你的要求修订文档…",
                font: .footnote.weight(.medium),
                baseColor: palette.ink.opacity(0.84)
            )
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9.5)
        .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(Color.vermilion.opacity(palette.isDark ? 0.30 : 0.20), lineWidth: 0.7)
        )
    }

    private func inlineFeedbackPill(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(DuetDocumentStyle.emerald(palette))
            Text(verbatim: text)
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.ink)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6.5)
        .background(palette.surface, in: Capsule())
        .overlay(
            Capsule()
                .stroke(palette.hairline, lineWidth: 0.65)
        )
    }

    // MARK: - Reading Title & Minimalist Single-Line Metadata (1:1 Duet 00-08-18)

    private func readingHeaderView(doc: UltronDocument) -> some View {
        let progress = doc.checklistProgress
        let showInlineUndo = !doc.previousVersions.isEmpty
            && doc.version > 1
            && dismissedUndoBannerVersion != doc.version

        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: doc.title)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(palette.ink)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            HStack(spacing: 5) {
                Text(DocumentDateFormatters.shortDate(doc.updatedAt))
                    .foregroundStyle(palette.tertiaryInk)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)

                if let channelName = doc.channelName?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !channelName.isEmpty {
                    Text("·")
                        .foregroundStyle(palette.tertiaryInk.opacity(0.75))
                    Text(verbatim: channelName)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Text("·")
                    .foregroundStyle(palette.tertiaryInk.opacity(0.75))

                Button {
                    Haptics.soft()
                    showVersionHistory = true
                } label: {
                    Text("v\(doc.version)")
                        .monospacedDigit()
                        .foregroundStyle(palette.tertiaryInk)
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
                .accessibilityLabel("查看版本历史，当前第 \(doc.version) 版")

                if progress.total > 0 {
                    Text("·")
                        .foregroundStyle(palette.tertiaryInk.opacity(0.75))
                    Text("已完成 \(progress.completed)/\(progress.total)")
                        .monospacedDigit()
                        .foregroundStyle(palette.tertiaryInk)
                        .contentTransition(.numericText(value: Double(progress.completed)))
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                }

                if showInlineUndo {
                    Text("·")
                        .foregroundStyle(palette.tertiaryInk.opacity(0.75))
                    Button {
                        Haptics.soft()
                        let restored = UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            documentStore.undoLastVersion(documentID: doc.id)
                        }
                        if let restored {
                            showFeedback("已撤销至 v\(restored.version)")
                        }
                    } label: {
                        Text("撤销")
                            .fontWeight(.medium)
                            .foregroundStyle(DuetDocumentStyle.linkBlue(palette))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(2)
                    .accessibilityLabel("撤销最近一次文档修订")
                }

                Spacer(minLength: 0)
            }
            .font(.footnote)
            .lineLimit(1)
        }
        .padding(.bottom, 4)
    }

    // MARK: - Interactive Document Sections

    @ViewBuilder
    private func readingSectionsView(
        doc: UltronDocument,
        sections: [DocumentBlockParser.DocumentSection],
        matchResult: DocumentAnnotationMatchResult,
        childAnnotationCounts: [String: Int]
    ) -> some View {
        if sections.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("这份文档还没有正文内容。")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
                HStack(spacing: 10) {
                    Button {
                        Haptics.tap()
                        beginEditing(doc: doc)
                    } label: {
                        Label("开始编辑", systemImage: "pencil")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(palette.ink)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8.5)
                            .background(palette.surface, in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(palette.hairline, lineWidth: 0.7)
                            )
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))

                    Button {
                        Haptics.tap()
                        if !showRevisionBar {
                            toggleRevisionBar()
                        }
                    } label: {
                        Label("让 Ultron 起草", systemImage: "sparkles")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.vermilion)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8.5)
                            .background(palette.vermilionWash, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                }
            }
            .padding(.top, 8)
        } else {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(sections) { section in
                    documentSectionView(
                        section: section,
                        doc: doc,
                        matchResult: matchResult,
                        childAnnotationCount: childAnnotationCounts[section.id] ?? 0
                    )
                }
            }
        }
    }

    private func documentSectionView(
        section: DocumentBlockParser.DocumentSection,
        doc: UltronDocument,
        matchResult: DocumentAnnotationMatchResult,
        childAnnotationCount: Int
    ) -> some View {
        let isCollapsible = section.heading != nil && section.headingLevel >= 2 && !section.blocks.isEmpty
        let isCollapsed = isCollapsible && collapsedSectionIDs.contains(section.id)

        return VStack(alignment: .leading, spacing: 10) {
            if let heading = section.heading {
                let headingKey = Self.headingBlockKey(sectionID: section.id)
                let headingAnnotations = matchResult.annotations(forBlockKey: headingKey)
                let headingOccurrence = matchResult.occurrenceIndex(forBlockKey: headingKey)
                let canAnnotateHeading = !DocumentAnnotationStore.normalizeExcerpt(heading).isEmpty

                if isCollapsible {
                    annotatedBlockContainer(
                        blockKey: headingKey,
                        annotations: headingAnnotations,
                        excerpt: heading,
                        occurrenceIndex: headingOccurrence
                    ) {
                        Button {
                            Haptics.soft()
                            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                if collapsedSectionIDs.contains(section.id) {
                                    collapsedSectionIDs.remove(section.id)
                                } else {
                                    collapsedSectionIDs.insert(section.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(palette.tertiaryInk)
                                    .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                                    .frame(width: 14)

                                MarkdownRenderCache.inlineText(heading)
                                    .font(section.headingLevel == 2 ? .headline.weight(.semibold) : .subheadline.weight(.semibold))
                                    .foregroundStyle(palette.ink)
                                    .multilineTextAlignment(.leading)

                                if isCollapsed {
                                    Text("· \(section.blocks.count) 项")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(palette.tertiaryInk)

                                    if childAnnotationCount > 0 {
                                        Text("· \(childAnnotationCount) 条意见")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(DuetDocumentStyle.reviewBrown(palette))
                                    }
                                }

                                Spacer(minLength: 0)
                            }
                            .padding(.top, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if canAnnotateHeading {
                                Button {
                                    requestAddAnnotation(excerpt: heading, occurrenceIndex: headingOccurrence)
                                } label: {
                                    Label("对这段提意见", systemImage: "text.bubble")
                                }
                            }
                            Button {
                                Haptics.soft()
                                MessageBody.copy(heading)
                                showFeedback("已复制标题")
                            } label: {
                                Label("复制标题", systemImage: "doc.on.doc")
                            }
                        }
                        .accessibilityLabel("\(heading)，\(isCollapsed ? "已折叠" : "已展开")")
                    }
                } else {
                    annotatedBlockContainer(
                        blockKey: headingKey,
                        annotations: headingAnnotations,
                        excerpt: heading,
                        occurrenceIndex: headingOccurrence
                    ) {
                        MarkdownRenderCache.inlineText(heading)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(palette.ink)
                            .padding(.top, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .contentShape(Rectangle())
                            .contextMenu {
                                if canAnnotateHeading {
                                    Button {
                                        requestAddAnnotation(excerpt: heading, occurrenceIndex: headingOccurrence)
                                    } label: {
                                        Label("对这段提意见", systemImage: "text.bubble")
                                    }
                                }
                                Button {
                                    Haptics.soft()
                                    MessageBody.copy(heading)
                                    showFeedback("已复制标题")
                                } label: {
                                    Label("复制标题", systemImage: "doc.on.doc")
                                }
                            }
                    }
                }
            }

            if !isCollapsed {
                VStack(alignment: .leading, spacing: 9.5) {
                    ForEach(section.blocks) { block in
                        documentBlockView(
                            block: block,
                            doc: doc,
                            matchResult: matchResult
                        )
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private func documentBlockView(
        block: DocumentBlockParser.DocumentBlock,
        doc: UltronDocument,
        matchResult: DocumentAnnotationMatchResult
    ) -> some View {
        let blockAnnotations = matchResult.annotations(forBlockKey: block.id)
        let occurrenceIndex = matchResult.occurrenceIndex(forBlockKey: block.id)

        switch block {
        case .checklist(_, let lineIndex, let checked, let text):
            let canAnnotate = !DocumentAnnotationStore.normalizeExcerpt(text).isEmpty
            annotatedBlockContainer(
                blockKey: block.id,
                annotations: blockAnnotations,
                excerpt: text,
                occurrenceIndex: occurrenceIndex
            ) {
                DocumentChecklistRow(
                    text: text,
                    checked: checked,
                    palette: palette,
                    canCreateTask: !checked && onCreateTaskFromLine != nil,
                    onToggle: {
                        if !checked {
                            Haptics.success()
                        } else {
                            Haptics.soft()
                        }
                        UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
                            _ = documentStore.toggleCheckbox(documentID: doc.id, lineIndex: lineIndex)
                        }
                    },
                    onCreateTask: {
                        Haptics.tap()
                        onCreateTaskFromLine?(text, doc)
                        showFeedback("已转为一条任务")
                    },
                    onAddAnnotation: canAnnotate ? {
                        requestAddAnnotation(excerpt: text, occurrenceIndex: occurrenceIndex)
                    } : nil,
                    onCopyText: {
                        Haptics.soft()
                        MessageBody.copy(text)
                        showFeedback("已复制条目")
                    }
                )
            }

        case .bullet(_, _, let text):
            let canAnnotate = !DocumentAnnotationStore.normalizeExcerpt(text).isEmpty
            annotatedBlockContainer(
                blockKey: block.id,
                annotations: blockAnnotations,
                excerpt: text,
                occurrenceIndex: occurrenceIndex
            ) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(palette.secondaryInk.opacity(0.65))
                        .frame(width: 5, height: 5)
                        .offset(y: -2)
                    MarkdownRenderCache.inlineText(text)
                        .font(.body)
                        .foregroundStyle(palette.ink.opacity(0.92))
                        .lineSpacing(5.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(.leading, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .contextMenu {
                    if let onCreateTaskFromLine {
                        Button {
                            Haptics.tap()
                            onCreateTaskFromLine(text, doc)
                            showFeedback("已转为一条任务")
                        } label: {
                            Label("转为一条任务", systemImage: "checklist.checked")
                        }
                    }
                    if canAnnotate {
                        Button {
                            requestAddAnnotation(excerpt: text, occurrenceIndex: occurrenceIndex)
                        } label: {
                            Label("对这段提意见", systemImage: "text.bubble")
                        }
                    }
                    Button {
                        Haptics.soft()
                        MessageBody.copy(text)
                        showFeedback("已复制条目")
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                }
            }

        case .numbered(_, _, let number, let text):
            let canAnnotate = !DocumentAnnotationStore.normalizeExcerpt(text).isEmpty
            annotatedBlockContainer(
                blockKey: block.id,
                annotations: blockAnnotations,
                excerpt: text,
                occurrenceIndex: occurrenceIndex
            ) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: number)
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.secondaryInk)
                        .frame(minWidth: 22, alignment: .trailing)
                    MarkdownRenderCache.inlineText(text)
                        .font(.body)
                        .foregroundStyle(palette.ink.opacity(0.92))
                        .lineSpacing(5.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .contextMenu {
                    if canAnnotate {
                        Button {
                            requestAddAnnotation(excerpt: text, occurrenceIndex: occurrenceIndex)
                        } label: {
                            Label("对这段提意见", systemImage: "text.bubble")
                        }
                    }
                    Button {
                        Haptics.soft()
                        MessageBody.copy(text)
                        showFeedback("已复制条目")
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                }
            }

        case .paragraph(_, let text):
            let canAnnotate = !DocumentAnnotationStore.normalizeExcerpt(text).isEmpty
            annotatedBlockContainer(
                blockKey: block.id,
                annotations: blockAnnotations,
                excerpt: text,
                occurrenceIndex: occurrenceIndex
            ) {
                MarkdownRenderCache.inlineText(text)
                    .font(.body)
                    .foregroundStyle(palette.ink.opacity(0.92))
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .contentShape(Rectangle())
                    .contextMenu {
                        if canAnnotate {
                            Button {
                                requestAddAnnotation(excerpt: text, occurrenceIndex: occurrenceIndex)
                            } label: {
                                Label("对这段提意见", systemImage: "text.bubble")
                            }
                        }
                        Button {
                            Haptics.soft()
                            MessageBody.copy(text)
                            showFeedback("已复制段落")
                        } label: {
                            Label("复制", systemImage: "doc.on.doc")
                        }
                    }
            }

        case .quote(_, let text):
            let canAnnotate = !DocumentAnnotationStore.normalizeExcerpt(text).isEmpty
            annotatedBlockContainer(
                blockKey: block.id,
                annotations: blockAnnotations,
                excerpt: text,
                occurrenceIndex: occurrenceIndex
            ) {
                HStack(alignment: .top, spacing: 11) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.vermilion.opacity(0.50))
                        .frame(width: 2.5)
                    MarkdownRenderCache.inlineText(text)
                        .font(.body)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(5.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .contextMenu {
                    if canAnnotate {
                        Button {
                            requestAddAnnotation(excerpt: text, occurrenceIndex: occurrenceIndex)
                        } label: {
                            Label("对这段提意见", systemImage: "text.bubble")
                        }
                    }
                    Button {
                        Haptics.soft()
                        MessageBody.copy(text)
                        showFeedback("已复制引用")
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                }
            }

        case .code(_, let language, let code):
            let canAnnotate = !DocumentAnnotationStore.normalizeExcerpt(code).isEmpty
            annotatedBlockContainer(
                blockKey: block.id,
                annotations: blockAnnotations,
                excerpt: code,
                occurrenceIndex: occurrenceIndex
            ) {
                DocumentCodeBlockCard(
                    language: language,
                    code: code,
                    palette: palette
                ) {
                    MessageBody.copy(code)
                    Haptics.success()
                    showFeedback("代码已复制")
                }
                .contextMenu {
                    if canAnnotate {
                        Button {
                            requestAddAnnotation(excerpt: code, occurrenceIndex: occurrenceIndex)
                        } label: {
                            Label("对这段提意见", systemImage: "text.bubble")
                        }
                    }
                    Button {
                        MessageBody.copy(code)
                        Haptics.success()
                        showFeedback("代码已复制")
                    } label: {
                        Label("复制代码", systemImage: "doc.on.doc")
                    }
                }
            }

        case .divider:
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.75)
                .padding(.vertical, 6)
        }
    }

    private func annotatedBlockContainer<Content: View>(
        blockKey: String,
        annotations: [DocumentParagraphAnnotation],
        excerpt: String,
        occurrenceIndex: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let hasAnnotations = !annotations.isEmpty

        return HStack(alignment: .top, spacing: hasAnnotations ? 8 : 0) {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)

            if hasAnnotations {
                annotationMarkerButton(
                    blockKey: blockKey,
                    annotations: annotations,
                    excerpt: excerpt,
                    occurrenceIndex: occurrenceIndex
                )
                .padding(.top, 1)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .padding(.horizontal, hasAnnotations ? 10 : 0)
        .padding(.vertical, hasAnnotations ? 7 : 0)
        .background(
            hasAnnotations ? palette.amberWash.opacity(palette.isDark ? 0.45 : 0.42) : Color.clear,
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(
                    hasAnnotations ? Color.amberWarm.opacity(palette.isDark ? 0.24 : 0.18) : Color.clear,
                    lineWidth: 0.7
                )
                .allowsHitTesting(false)
        )
        .padding(.horizontal, hasAnnotations ? -10 : 0)
    }

    private func annotationMarkerButton(
        blockKey: String,
        annotations: [DocumentParagraphAnnotation],
        excerpt: String,
        occurrenceIndex: Int
    ) -> some View {
        let brown = DuetDocumentStyle.reviewBrown(palette)
        let count = annotations.count

        return Button {
            Haptics.tap()
            openAnnotationInspector(
                blockKey: blockKey,
                annotations: annotations,
                excerpt: excerpt,
                occurrenceIndex: occurrenceIndex
            )
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "text.bubble.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                if count > 1 {
                    Text("\(count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                }
            }
            .foregroundStyle(brown)
            .padding(.horizontal, count > 1 ? 7 : 6.5)
            .padding(.vertical, 4.5)
            .background(palette.amberWash, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.amberWarm.opacity(palette.isDark ? 0.34 : 0.24), lineWidth: 0.7)
            )
            .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(PressScaleStyle(scale: 0.92))
        .accessibilityLabel(count == 1 ? "查看或修改这段的意见" : "查看这段的 \(count) 条修改意见")
    }

    // MARK: - Inline Markdown Editor Mode

    private var editorContentView: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let editSaveError {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.amberWarm)
                        .padding(.top, 1.5)

                    Text(verbatim: editSaveError)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(palette.ink)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    Button {
                        Haptics.soft()
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            self.editSaveError = nil
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(palette.tertiaryInk)
                            .frame(width: 22, height: 22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭保存错误提示")
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(palette.amberWash, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(Color.amberWarm.opacity(palette.isDark ? 0.36 : 0.28), lineWidth: 0.8)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("文档标题")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                TextField("输入标题", text: $editTitleDraft)
                    .textFieldStyle(.plain)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.7)
                    )
                    .onChange(of: editTitleDraft) { _, _ in
                        if editSaveError != nil {
                            editSaveError = nil
                        }
                    }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(DocumentKind.allCases) { kind in
                        let selected = editKindDraft == kind
                        let accent = DuetDocumentStyle.kindAccent(kind, palette: palette)
                        Button {
                            Haptics.soft()
                            editKindDraft = kind
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: kind.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(kind.title)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                            }
                            .foregroundStyle(selected ? accent : palette.secondaryInk)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6.5)
                            .background(
                                selected ? DuetDocumentStyle.kindWash(kind, palette: palette) : palette.surface,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        selected ? accent.opacity(0.45) : palette.hairline,
                                        lineWidth: selected ? 0.9 : 0.65
                                    )
                            )
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                    }
                }
                .padding(.vertical, 1)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Markdown 正文")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)
                    Spacer()
                    Text("支持 - [ ] 可勾选清单与 ## 折叠章节")
                        .font(.caption2)
                        .foregroundStyle(palette.tertiaryInk)
                }

                TextEditor(text: $editContentDraft)
                    .font(.body)
                    .foregroundStyle(palette.ink)
                    .lineSpacing(5)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 360)
                    .padding(12)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.7)
                    )
                    .onChange(of: editContentDraft) { oldValue, newValue in
                        if editSaveError != nil {
                            editSaveError = nil
                        }
                        if let suppressed = suppressedHistoryDraft, suppressed == newValue {
                            suppressedHistoryDraft = nil
                            return
                        }
                        suppressedHistoryDraft = nil
                        guard oldValue != newValue else { return }
                        if editUndoStack.last != oldValue {
                            editUndoStack.append(oldValue)
                            if editUndoStack.count > 40 {
                                editUndoStack.removeFirst()
                            }
                        }
                        editRedoStack.removeAll()
                    }
            }
        }
    }

    // MARK: - Bottom Revision Request Composer (Adaptive Multiline Capsule, Zero-Freeze Glass)

    private func revisionComposerBar(doc: UltronDocument) -> some View {
        let canSend = !trimmedRevisionInstruction.isEmpty && !isRevising
        let actionSize = UltronDockMetrics.composerActionSize

        return AdaptiveComposerContainer(
            text: revisionInstruction,
            sessionIdentity: doc.id.uuidString,
            hasLeading: true,
            leadingReserveWidth: actionSize,
            trailingTypingReserveWidth: actionSize,
            cornerRadiusSingle: UltronDockMetrics.composerCornerRadius,
            cornerRadiusStacked: UltronDockMetrics.composerExpandedCornerRadius,
            minHeight: UltronDockMetrics.composerMinHeight,
            isFocused: revisionFieldFocused,
            isVoiceActive: false,
            isVoiceCancelling: false,
            palette: palette,
            appliesGlassShell: true,
            leading: {
                Menu {
                    ForEach(Self.quickRevisionSuggestions(for: doc.kind), id: \.self) { hint in
                        Button {
                            Haptics.soft()
                            revisionInstruction = hint
                            scheduleRevisionFocus(delayMilliseconds: 20)
                        } label: {
                            Text(hint)
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(isRevising ? palette.tertiaryInk : palette.ink.opacity(0.86))
                        .frame(width: actionSize, height: actionSize)
                        .contentShape(Circle())
                }
                #if os(macOS)
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                #endif
                .disabled(isRevising)
                .accessibilityLabel("插入常用修改请求")
            },
            field: {
                TextField("向 Ultron 提出修改请求", text: $revisionInstruction, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .foregroundStyle(palette.ink)
                    .lineLimit(1...4)
                    .focused($revisionFieldFocused)
                    .padding(.vertical, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    #if os(iOS)
                    .submitLabel(.send)
                    #endif
                    .onSubmit {
                        submitRevision(doc: doc)
                    }
            },
            trailing: {
                Button {
                    submitRevision(doc: doc)
                } label: {
                    Group {
                        if isRevising {
                            ProgressView()
                                .controlSize(.small)
                                .tint(palette.composerActionForeground)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(
                                    canSend ? palette.composerActionForeground : palette.composerActionForeground.opacity(0.65)
                                )
                        }
                    }
                    .frame(width: actionSize, height: actionSize)
                    .background(
                        canSend ? palette.composerActionFill : palette.composerActionFill.opacity(0.32),
                        in: Circle()
                    )
                    .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle(scale: 0.93))
                .disabled(!canSend)
                .accessibilityLabel(isRevising ? "正在修订文档" : "发送修改请求")
            }
        )
    }

    // MARK: - Bottom Pending Annotations Bar

    private func pendingAnnotationsBar(doc: UltronDocument, unmatchedCount: Int) -> some View {
        let count = annotationStore.annotations.count
        let brown = DuetDocumentStyle.reviewBrown(palette)

        return HStack(spacing: 10) {
            Button {
                Haptics.tap()
                activeAnnotationsList = .all
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(palette.amberWash)
                        Image(systemName: "text.bubble.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(brown)
                    }
                    .frame(width: 28, height: 28)

                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 4) {
                            Text("\(count) 条意见")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.ink)
                                .contentTransition(.numericText(value: Double(count)))

                            Image(systemName: "chevron.up")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(palette.tertiaryInk)
                        }

                        if unmatchedCount > 0 {
                            Text("含 \(unmatchedCount) 条原段已变更")
                                .font(.caption2)
                                .foregroundStyle(brown)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
            .accessibilityLabel("查看全部 \(count) 条修改意见\(unmatchedCount > 0 ? "，其中 \(unmatchedCount) 条原段已变更" : "")")

            Spacer(minLength: 8)

            Button {
                submitAnnotatedRevision(doc: doc)
            } label: {
                HStack(spacing: 5.5) {
                    if isRevising {
                        ProgressView()
                            .controlSize(.small)
                            .tint(palette.composerActionForeground)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    Text("让 Ultron 修改")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(
                    isRevising
                        ? palette.composerActionForeground.opacity(0.65)
                        : palette.composerActionForeground
                )
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(
                    isRevising
                        ? palette.composerActionFill.opacity(0.36)
                        : palette.composerActionFill,
                    in: Capsule()
                )
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .disabled(isRevising)
            .accessibilityLabel(isRevising ? "正在修订文档" : "将 \(count) 条意见发给 Ultron 修改")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 7)
        .frame(minHeight: 50)
        .ultronGlass(
            .regular,
            in: RoundedRectangle(cornerRadius: 25, style: .continuous),
            interactive: false,
            palette: palette
        )
        .overlay {
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
                .allowsHitTesting(false)
        }
        .shadow(
            color: palette.ambientShadow.opacity(0.45),
            radius: 10,
            x: 0,
            y: 3
        )
    }

    // MARK: - Missing Document Fallback

    private var missingDocumentView: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.text")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(palette.tertiaryInk)
            Text("文档已不存在")
                .font(.headline)
                .foregroundStyle(palette.ink)
            Button("关闭") {
                Haptics.tap()
                dismiss()
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(palette.surface, in: Capsule())
            .overlay(Capsule().stroke(palette.hairline, lineWidth: 0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Actions

    private func toggleRevisionBar() {
        let next = !showRevisionBar
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            showRevisionBar = next
        }
        if next {
            scheduleRevisionFocus(delayMilliseconds: 25)
        } else {
            revisionFocusTask?.cancel()
            revisionFieldFocused = false
        }
    }

    private func scheduleRevisionFocus(delayMilliseconds: Int) {
        revisionFocusTask?.cancel()
        revisionFocusTask = Task { @MainActor in
            if delayMilliseconds > 0 {
                try? await Task.sleep(for: .milliseconds(delayMilliseconds))
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled, showRevisionBar, !isEditing else { return }
            revisionFieldFocused = true
        }
    }

    private func applyRestoredRevisionInstructionIfNeeded() {
        guard restoredRevisionToken != nil,
              let instruction = restoredRevisionInstruction?.trimmingCharacters(in: .whitespacesAndNewlines),
              !instruction.isEmpty else { return }
        if trimmedRevisionInstruction.isEmpty {
            revisionInstruction = instruction
        }
        if !showRevisionBar && !isEditing {
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                showRevisionBar = true
            }
        }
        onConsumeRestoredRevision?()
    }

    private func submitRevision(doc: UltronDocument) {
        let instruction = trimmedRevisionInstruction
        guard !instruction.isEmpty, !isRevising else { return }
        Haptics.tap()
        let accepted = onRequestRevision(doc, instruction)
        if accepted {
            revisionInstruction = ""
            revisionFieldFocused = false
        }
    }

    private func requestAddAnnotation(excerpt: String, occurrenceIndex: Int) {
        let cleanExcerpt = DocumentAnnotationStore.normalizeExcerpt(excerpt)
        guard !cleanExcerpt.isEmpty else { return }
        guard annotationStore.canAddMore else {
            Haptics.warning()
            showFeedback("每篇文档最多保留 \(DocumentAnnotationStore.maxAnnotationsPerDocument) 条意见，请先处理或删减")
            return
        }
        Haptics.tap()
        activeAnnotationComposer = DocumentAnnotationComposerRequest(
            mode: .add(excerpt: cleanExcerpt, occurrenceIndex: occurrenceIndex)
        )
    }

    private func openAnnotationInspector(
        blockKey: String,
        annotations: [DocumentParagraphAnnotation],
        excerpt: String,
        occurrenceIndex: Int
    ) {
        guard !annotations.isEmpty else { return }
        if annotations.count == 1, let single = annotations.first {
            activeAnnotationComposer = DocumentAnnotationComposerRequest(
                mode: .edit(annotation: single, isOrphaned: false)
            )
        } else {
            activeAnnotationsList = .block(
                blockKey: blockKey,
                excerpt: excerpt,
                occurrenceIndex: occurrenceIndex
            )
        }
    }

    @discardableResult
    private func handleAddAnnotation(excerpt: String, occurrenceIndex: Int, comment: String) -> Bool {
        let result = UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            annotationStore.add(excerpt: excerpt, occurrenceIndex: occurrenceIndex, comment: comment)
        }
        switch result {
        case .added:
            Haptics.success()
            showFeedback("已添加修改意见")
            return true
        case .limitReached(let maxCount):
            Haptics.warning()
            showFeedback("每篇文档最多保留 \(maxCount) 条意见")
            return false
        case .emptyExcerpt, .emptyComment:
            return false
        }
    }

    @discardableResult
    private func handleUpdateAnnotation(id: UUID, comment: String) -> Bool {
        let updated = UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            annotationStore.update(id: id, comment: comment)
        }
        if updated {
            Haptics.success()
            showFeedback("已更新修改意见")
        }
        return updated
    }

    private func handleDeleteAnnotation(id: UUID) {
        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
            annotationStore.delete(id: id)
        }
        showFeedback("已删除意见")
    }

    private func submitAnnotatedRevision(doc: UltronDocument) {
        guard !isRevising else { return }
        let instruction = DocumentAnnotationStore.buildRevisionInstruction(from: annotationStore.annotations)
        guard !instruction.isEmpty else { return }
        Haptics.tap()
        let accepted = onRequestRevision(doc, instruction)
        if accepted {
            Haptics.success()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                annotationStore.clearAll()
            }
            activeAnnotationsList = nil
            showFeedback("已将修改意见发给 Ultron")
        }
    }

    private static func headingBlockKey(sectionID: String) -> String {
        "\(sectionID)-heading"
    }

    private static func annotatableText(for block: DocumentBlockParser.DocumentBlock) -> String? {
        let raw: String
        switch block {
        case .checklist(_, _, _, let text):
            raw = text
        case .bullet(_, _, let text):
            raw = text
        case .numbered(_, _, _, let text):
            raw = text
        case .paragraph(_, let text):
            raw = text
        case .quote(_, let text):
            raw = text
        case .code(_, _, let code):
            raw = code
        case .divider:
            return nil
        }
        let normalized = DocumentAnnotationStore.normalizeExcerpt(raw)
        return normalized.isEmpty ? nil : raw
    }

    private static func collectAnnotatableBlocks(
        from sections: [DocumentBlockParser.DocumentSection]
    ) -> [DocumentAnnotatableBlock] {
        var result: [DocumentAnnotatableBlock] = []
        for section in sections {
            if let heading = section.heading,
               !DocumentAnnotationStore.normalizeExcerpt(heading).isEmpty {
                result.append(DocumentAnnotatableBlock(
                    key: headingBlockKey(sectionID: section.id),
                    text: heading
                ))
            }
            for block in section.blocks {
                if let text = annotatableText(for: block) {
                    result.append(DocumentAnnotatableBlock(key: block.id, text: text))
                }
            }
        }
        return result
    }

    private static func childAnnotationCountsBySection(
        sections: [DocumentBlockParser.DocumentSection],
        matchResult: DocumentAnnotationMatchResult
    ) -> [String: Int] {
        var counts: [String: Int] = [:]
        for section in sections {
            var total = 0
            for block in section.blocks {
                total += matchResult.annotations(forBlockKey: block.id).count
            }
            if total > 0 {
                counts[section.id] = total
            }
        }
        return counts
    }

    private func beginEditing(doc: UltronDocument) {
        revisionFocusTask?.cancel()
        revisionFieldFocused = false
        editTitleDraft = doc.title
        editContentDraft = doc.content
        editKindDraft = doc.kind
        editUndoStack = []
        editRedoStack = []
        suppressedHistoryDraft = nil
        editSaveError = nil
        UltronMotion.perform(UltronMotion.morph, reduceMotion: reduceMotion) {
            isEditing = true
        }
    }

    private func cancelEditing() {
        UltronMotion.perform(UltronMotion.morph, reduceMotion: reduceMotion) {
            isEditing = false
        }
        editUndoStack = []
        editRedoStack = []
        suppressedHistoryDraft = nil
        editSaveError = nil
    }

    private func commitEditing(doc: UltronDocument) {
        do {
            let updated = try documentStore.tryUpdateContent(
                id: doc.id,
                title: editTitleDraft,
                kind: editKindDraft,
                content: editContentDraft,
                summary: "手动编辑",
                recordVersion: true
            )
            guard updated != nil else { return }
            Haptics.success()
            editSaveError = nil
            UltronMotion.perform(UltronMotion.morph, reduceMotion: reduceMotion) {
                isEditing = false
            }
            editUndoStack = []
            editRedoStack = []
            suppressedHistoryDraft = nil
            showFeedback("已保存修改")
        } catch let saveError as DocumentStore.DocumentSaveError {
            Haptics.warning()
            switch saveError {
            case .exceedsSizeLimit(let actualBytes, let maxBytes):
                let actualKB = String(format: "%.1f", Double(actualBytes) / 1000.0)
                let maxKB = max(1, maxBytes / 1000)
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    editSaveError = "文档约 \(actualKB) KB，超出 \(maxKB) KB 同步上限，请精简后再保存"
                }
            }
        } catch {
            Haptics.warning()
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                editSaveError = "保存失败，请稍后重试"
            }
        }
    }

    private func performEditUndo() {
        guard let previous = editUndoStack.popLast() else { return }
        Haptics.soft()
        if editRedoStack.last != editContentDraft {
            editRedoStack.append(editContentDraft)
            if editRedoStack.count > 40 {
                editRedoStack.removeFirst()
            }
        }
        suppressedHistoryDraft = previous
        editContentDraft = previous
    }

    private func performEditRedo() {
        guard let next = editRedoStack.popLast() else { return }
        Haptics.soft()
        if editUndoStack.last != editContentDraft {
            editUndoStack.append(editContentDraft)
            if editUndoStack.count > 40 {
                editUndoStack.removeFirst()
            }
        }
        suppressedHistoryDraft = next
        editContentDraft = next
    }

    private func showFeedback(_ message: String) {
        feedbackDismissTask?.cancel()
        UltronMotion.perform(UltronMotion.toast, reduceMotion: reduceMotion) {
            inlineFeedback = message
        }
        feedbackDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                inlineFeedback = nil
            }
        }
    }

    private static func quickRevisionSuggestions(for kind: DocumentKind) -> [String] {
        switch kind {
        case .checklist:
            return ["按优先级重新排序", "补充时间节点", "精简重复项"]
        case .plan:
            return ["把关键步骤拆成勾选清单", "补充风险与备选方案", "更简洁清晰"]
        case .note:
            return ["提炼 3 条行动项", "整理成结构化清单", "精简篇幅"]
        case .draft:
            return ["语气更柔和自然", "更简短直接", "补充结尾行动号召"]
        case .code:
            return ["补充中文注释", "检查边界情况", "精简实现"]
        }
    }
}

// MARK: - Interactive Document Checklist Row (Duet Emerald Checkmark)

private struct DocumentChecklistRow: View {
    let text: String
    let checked: Bool
    let palette: UltronPalette
    let canCreateTask: Bool
    let onToggle: () -> Void
    let onCreateTask: () -> Void
    let onAddAnnotation: (() -> Void)?
    let onCopyText: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var popPulse = false
    @State private var pulseTask: Task<Void, Never>?

    var body: some View {
        let emerald = DuetDocumentStyle.emerald(palette)

        HStack(alignment: .top, spacing: 11) {
            Button {
                if !checked && !reduceMotion {
                    popPulse = true
                    pulseTask?.cancel()
                    pulseTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(190))
                        guard !Task.isCancelled else { return }
                        popPulse = false
                    }
                }
                onToggle()
            } label: {
                ZStack {
                    if checked {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(emerald)
                            .transition(.scale(scale: 0.72).combined(with: .opacity))
                    } else {
                        Circle()
                            .stroke(palette.tertiaryInk.opacity(0.55), lineWidth: 1.55)
                            .frame(width: 19, height: 19)
                    }
                }
                .frame(width: 22, height: 22)
                .scaleEffect(popPulse && !reduceMotion ? 1.18 : 1.0)
                .animation(UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion), value: popPulse)
                .animation(UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion), value: checked)
                .padding(.top, 1.5)
                .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(checked ? "取消勾选：\(text)" : "勾选完成：\(text)")

            MarkdownRenderCache.inlineText(text)
                .font(.body)
                .strikethrough(checked, color: palette.tertiaryInk.opacity(0.75))
                .foregroundStyle(checked ? palette.tertiaryInk : palette.ink.opacity(0.92))
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    onToggle()
                }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button {
                onToggle()
            } label: {
                Label(checked ? "取消勾选" : "勾选完成", systemImage: checked ? "circle" : "checkmark.circle")
            }

            if canCreateTask {
                Button {
                    onCreateTask()
                } label: {
                    Label("转为一条任务", systemImage: "checklist.checked")
                }
            }

            if let onAddAnnotation {
                Button {
                    onAddAnnotation()
                } label: {
                    Label("对这段提意见", systemImage: "text.bubble")
                }
            }

            Button {
                onCopyText()
            } label: {
                Label("复制条目", systemImage: "doc.on.doc")
            }
        }
        .onDisappear {
            pulseTask?.cancel()
            pulseTask = nil
        }
    }
}

// MARK: - Document Code Block Card

private struct DocumentCodeBlockCard: View {
    let language: String?
    let code: String
    let palette: UltronPalette
    let onCopy: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        let emerald = DuetDocumentStyle.emerald(palette)
        let headerTint = palette.isDark ? Color.white.opacity(0.032) : Color.black.opacity(0.024)

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text((language?.isEmpty == false ? language! : "code").lowercased())
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(1)

                Spacer()

                Button {
                    onCopy()
                    resetTask?.cancel()
                    UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
                        copied = true
                    }
                    resetTask = Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        guard !Task.isCancelled else { return }
                        UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                            copied = false
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(copied ? "已复制" : "复制")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(copied ? emerald : palette.secondaryInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(copied ? DuetDocumentStyle.emeraldWash(palette) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "代码已复制" : "复制代码")
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(headerTint)

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.7)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(palette.ink.opacity(0.92))
                    .lineSpacing(4.2)
                    .fixedSize(horizontal: true, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 12)
            }
        }
        .background(palette.codeSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.75)
        )
        .onDisappear {
            resetTask?.cancel()
        }
    }
}

// MARK: - Document Version History Sheet

private struct DocumentVersionHistorySheet: View {
    let document: UltronDocument
    let palette: UltronPalette
    let onRestore: (DocumentVersionSnapshot) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    currentVersionCard

                    if document.previousVersions.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 22, weight: .light))
                                .foregroundStyle(palette.tertiaryInk)
                            Text("暂无更早的历史版本")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.secondaryInk)
                            Text("当你手动保存编辑或让 Ultron 修订文档后，旧版本会自动留存在这里，可随时一键恢复。")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryInk)
                                .multilineTextAlignment(.center)
                                .lineSpacing(3)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 28)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.65)
                        )
                    } else {
                        Text("历史版本 · 最多保留 \(UltronDocument.maxVersionHistory) 份")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.secondaryInk)
                            .padding(.horizontal, 4)
                            .padding(.top, 4)

                        LazyVStack(spacing: 10) {
                            ForEach(document.previousVersions) { snapshot in
                                snapshotCard(snapshot)
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
            .ultronScrollEdgeSoft(.vertical)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle("版本历史")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        Haptics.tap()
                        dismiss()
                    }
                    .foregroundStyle(palette.ink)
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
        .presentationDragIndicator(.visible)
        .modifier(DocumentSheetChromeModifier(minWidth: 420, idealWidth: 480, minHeight: 420, idealHeight: 520))
    }

    private var currentVersionCard: some View {
        let emerald = DuetDocumentStyle.emerald(palette)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Text("v\(document.version)")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(emerald)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(DuetDocumentStyle.emeraldWash(palette), in: Capsule())

                Text("当前版本")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.ink)

                Spacer()

                Text(DocumentDateFormatters.versionTimestamp(document.updatedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
            }

            Text(verbatim: document.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)

            Text("\(document.wordCount) 字")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(palette.secondaryInk)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DuetDocumentStyle.emeraldBorder(palette), lineWidth: 0.85)
        )
    }

    private func snapshotCard(_ snapshot: DocumentVersionSnapshot) -> some View {
        let preview = snapshot.content
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(2)
            .joined(separator: " ")

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("v\(snapshot.version)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.secondaryInk)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.surfaceSoft, in: Capsule())

                if let summary = snapshot.summary, !summary.isEmpty {
                    Text(verbatim: summary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.ink.opacity(0.88))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text(DocumentDateFormatters.versionTimestamp(snapshot.createdAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
            }

            if !preview.isEmpty {
                Text(verbatim: preview)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryInk)
                    .lineLimit(2)
                    .lineSpacing(2.5)
            }

            HStack {
                Spacer()
                Button {
                    onRestore(snapshot)
                    dismiss()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("恢复此版本")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(Color.vermilion)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(palette.vermilionWash, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
            }
        }
        .padding(14)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(palette.hairline, lineWidth: 0.65)
        )
    }
}

// MARK: - Paragraph Annotation Sheets & Cards

private struct DocumentAnnotationComposerRequest: Identifiable, Equatable {
    enum Mode: Equatable {
        case add(excerpt: String, occurrenceIndex: Int)
        case edit(annotation: DocumentParagraphAnnotation, isOrphaned: Bool)
    }

    let id = UUID()
    let mode: Mode
}

private enum DocumentAnnotationsListMode: Identifiable, Equatable {
    case all
    case block(blockKey: String, excerpt: String, occurrenceIndex: Int)

    var id: String {
        switch self {
        case .all:
            return "all"
        case .block(let blockKey, _, let occurrenceIndex):
            return "block-\(blockKey)-\(occurrenceIndex)"
        }
    }
}

private struct DocumentAnnotationExcerptCard: View {
    let excerpt: String
    let isOrphaned: Bool
    let palette: UltronPalette

    var body: some View {
        let brown = DuetDocumentStyle.reviewBrown(palette)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("引用原文")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryInk)

                if isOrphaned {
                    Text("原段在新版本中未找到")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(brown)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(palette.amberWash, in: Capsule())
                }

                Spacer(minLength: 0)
            }

            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.amberWarm.opacity(palette.isDark ? 0.72 : 0.62))
                    .frame(width: 2.5)

                MarkdownRenderCache.inlineText(excerpt)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
                    .lineSpacing(3.5)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.surfaceSoft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.65)
            )
        }
    }
}

private struct DocumentAnnotationComposerSheet: View {
    let request: DocumentAnnotationComposerRequest
    let currentCount: Int
    let palette: UltronPalette
    let disableAutoFocus: Bool
    let onAdd: (String, Int, String) -> Bool
    let onUpdate: (UUID, String) -> Bool
    let onDelete: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var commentDraft: String
    @FocusState private var commentFieldFocused: Bool
    @State private var focusTask: Task<Void, Never>?

    init(
        request: DocumentAnnotationComposerRequest,
        currentCount: Int,
        palette: UltronPalette,
        disableAutoFocus: Bool,
        onAdd: @escaping (String, Int, String) -> Bool,
        onUpdate: @escaping (UUID, String) -> Bool,
        onDelete: @escaping (UUID) -> Void
    ) {
        self.request = request
        self.currentCount = currentCount
        self.palette = palette
        self.disableAutoFocus = disableAutoFocus
        self.onAdd = onAdd
        self.onUpdate = onUpdate
        self.onDelete = onDelete
        switch request.mode {
        case .add:
            self._commentDraft = State(initialValue: "")
        case .edit(let annotation, _):
            self._commentDraft = State(initialValue: annotation.comment)
        }
    }

    private var isEditingExisting: Bool {
        if case .edit = request.mode {
            return true
        }
        return false
    }

    private var excerpt: String {
        switch request.mode {
        case .add(let excerpt, _):
            return excerpt
        case .edit(let annotation, _):
            return annotation.excerpt
        }
    }

    private var isOrphaned: Bool {
        if case .edit(_, let isOrphaned) = request.mode {
            return isOrphaned
        }
        return false
    }

    private var trimmedComment: String {
        commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCommit: Bool {
        !trimmedComment.isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    DocumentAnnotationExcerptCard(
                        excerpt: excerpt,
                        isOrphaned: isOrphaned,
                        palette: palette
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("修改意见")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.secondaryInk)
                            Spacer()
                            if !isEditingExisting {
                                Text("\(currentCount)/\(DocumentAnnotationStore.maxAnnotationsPerDocument)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.tertiaryInk)
                            }
                        }

                        TextField(
                            "写下这段希望如何修改…",
                            text: $commentDraft,
                            axis: .vertical
                        )
                        .textFieldStyle(.plain)
                        .font(.body)
                        .foregroundStyle(palette.ink)
                        .lineSpacing(4)
                        .lineLimit(4...8)
                        .focused($commentFieldFocused)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(
                                    commentFieldFocused ? palette.focusBorder : palette.hairline,
                                    lineWidth: commentFieldFocused ? 1.0 : 0.7
                                )
                                .allowsHitTesting(false)
                        )
                    }

                    if case .edit(let annotation, _) = request.mode {
                        Button(role: .destructive) {
                            Haptics.warning()
                            onDelete(annotation.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "trash")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("删除这条意见")
                                    .font(.subheadline.weight(.medium))
                            }
                            .foregroundStyle(Color.vermilion)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .stroke(Color.vermilion.opacity(palette.isDark ? 0.30 : 0.20), lineWidth: 0.7)
                            )
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .ultronScrollEdgeSoft(.vertical)
            .background(palette.paper.ignoresSafeArea())
            .navigationTitle(isEditingExisting ? "修改意见" : "对这段提意见")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        Haptics.tap()
                        dismiss()
                    }
                    .foregroundStyle(palette.secondaryInk)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditingExisting ? "保存" : "添加") {
                        commit()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(canCommit ? palette.ink : palette.tertiaryInk)
                    .disabled(!canCommit)
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
        .presentationDragIndicator(.visible)
        .modifier(DocumentSheetChromeModifier(minWidth: 420, idealWidth: 480, minHeight: 340, idealHeight: 400))
        .onAppear {
            if !disableAutoFocus {
                focusTask?.cancel()
                focusTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled else { return }
                    commentFieldFocused = true
                }
            }
        }
        .onDisappear {
            focusTask?.cancel()
            focusTask = nil
        }
    }

    private func commit() {
        let comment = trimmedComment
        guard !comment.isEmpty else { return }
        switch request.mode {
        case .add(let excerpt, let occurrenceIndex):
            if onAdd(excerpt, occurrenceIndex, comment) {
                dismiss()
            }
        case .edit(let annotation, _):
            if onUpdate(annotation.id, comment) {
                dismiss()
            }
        }
    }
}

private struct DocumentAnnotationsListSheet: View {
    private enum AnnotationListRoute: Hashable {
        case edit(UUID)
        case addForBlock(excerpt: String, occurrenceIndex: Int)
    }

    @ObservedObject var annotationStore: DocumentAnnotationStore
    let mode: DocumentAnnotationsListMode
    let annotatableBlocks: [DocumentAnnotatableBlock]
    let palette: UltronPalette
    let isRevising: Bool
    let disableAutoFocus: Bool
    let onRequestRevisionFromAnnotations: () -> Void
    let onShowFeedback: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var navigationPath: [AnnotationListRoute] = []
    @State private var showClearAllConfirmation = false

    private var matchResult: DocumentAnnotationMatchResult {
        DocumentAnnotationStore.match(
            annotations: annotationStore.annotations,
            against: annotatableBlocks
        )
    }

    private var displayedAnnotations: [DocumentParagraphAnnotation] {
        switch mode {
        case .all:
            return annotationStore.annotations
        case .block(let blockKey, _, _):
            return matchResult.annotations(forBlockKey: blockKey)
        }
    }

    private var navigationTitleText: String {
        switch mode {
        case .all:
            return "待处理意见（\(annotationStore.annotations.count)）"
        case .block:
            return "该段修改意见"
        }
    }

    var body: some View {
        let liveMatch = matchResult
        let items = displayedAnnotations
        let isAllMode: Bool = {
            if case .all = mode { return true }
            return false
        }()

        NavigationStack(path: $navigationPath) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if case .block(_, let excerpt, let occurrenceIndex) = mode {
                        DocumentAnnotationExcerptCard(
                            excerpt: excerpt,
                            isOrphaned: false,
                            palette: palette
                        )

                        HStack {
                            Text("共 \(items.count) 条意见")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.secondaryInk)
                            Spacer()
                            Button {
                                if annotationStore.canAddMore {
                                    Haptics.tap()
                                    navigationPath.append(.addForBlock(excerpt: excerpt, occurrenceIndex: occurrenceIndex))
                                } else {
                                    Haptics.warning()
                                    onShowFeedback("每篇文档最多保留 \(DocumentAnnotationStore.maxAnnotationsPerDocument) 条意见")
                                }
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text("再提一条")
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(DuetDocumentStyle.reviewBrown(palette))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(palette.amberWash, in: Capsule())
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.96))
                        }
                        .padding(.horizontal, 2)
                    } else {
                        HStack(spacing: 6) {
                            Text("共 \(items.count)/\(DocumentAnnotationStore.maxAnnotationsPerDocument) 条")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.secondaryInk)

                            if liveMatch.unmatchedCount > 0 {
                                Text("· \(liveMatch.unmatchedCount) 条原段已变更")
                                    .font(.caption)
                                    .foregroundStyle(DuetDocumentStyle.reviewBrown(palette))
                            }

                            Spacer()

                            if !items.isEmpty {
                                Button {
                                    Haptics.warning()
                                    showClearAllConfirmation = true
                                } label: {
                                    Text("清空全部")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Color.vermilion)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 4)
                    }

                    if items.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "text.bubble")
                                .font(.system(size: 22, weight: .light))
                                .foregroundStyle(palette.tertiaryInk)
                            Text("暂无待处理意见")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(palette.secondaryInk)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(palette.hairline, lineWidth: 0.65)
                        )
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(items) { item in
                                annotationCard(
                                    item,
                                    showExcerpt: isAllMode,
                                    isOrphaned: isAllMode && !liveMatch.isMatched(item.id)
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
            .ultronScrollEdgeSoft(.vertical)
            .background(palette.paper.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isAllMode && !items.isEmpty {
                    VStack(spacing: 0) {
                        Button {
                            onRequestRevisionFromAnnotations()
                        } label: {
                            HStack(spacing: 6) {
                                if isRevising {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(palette.composerActionForeground)
                                } else {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 12.5, weight: .semibold))
                                }
                                Text("让 Ultron 修改")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(
                                isRevising
                                    ? palette.composerActionForeground.opacity(0.65)
                                    : palette.composerActionForeground
                            )
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(
                                isRevising
                                    ? palette.composerActionFill.opacity(0.36)
                                    : palette.composerActionFill,
                                in: Capsule()
                            )
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                        .disabled(isRevising)
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                        .padding(.bottom, 14)
                    }
                    .background(palette.paper.opacity(0.95))
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(palette.hairline)
                            .frame(height: 0.6)
                    }
                }
            }
            .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: items)
            .navigationTitle(navigationTitleText)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        Haptics.tap()
                        dismiss()
                    }
                    .foregroundStyle(palette.ink)
                }
            }
            .navigationDestination(for: AnnotationListRoute.self) { route in
                switch route {
                case .edit(let annotationID):
                    if let target = annotationStore.annotations.first(where: { $0.id == annotationID }) {
                        DocumentAnnotationDetailEditorView(
                            mode: .edit(target, isOrphaned: !liveMatch.isMatched(target.id)),
                            palette: palette,
                            disableAutoFocus: disableAutoFocus,
                            onCommit: { newComment in
                                let ok = UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                    annotationStore.update(id: target.id, comment: newComment)
                                }
                                if ok {
                                    Haptics.success()
                                    onShowFeedback("已更新修改意见")
                                    if !navigationPath.isEmpty {
                                        navigationPath.removeLast()
                                    }
                                }
                            },
                            onDelete: {
                                Haptics.warning()
                                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                    annotationStore.delete(id: target.id)
                                }
                                onShowFeedback("已删除意见")
                                if !navigationPath.isEmpty {
                                    navigationPath.removeLast()
                                }
                            }
                        )
                    } else {
                        Color.clear
                            .onAppear {
                                if !navigationPath.isEmpty {
                                    navigationPath.removeLast()
                                }
                            }
                    }

                case .addForBlock(let excerpt, let occurrenceIndex):
                    DocumentAnnotationDetailEditorView(
                        mode: .add(excerpt: excerpt, occurrenceIndex: occurrenceIndex),
                        palette: palette,
                        disableAutoFocus: disableAutoFocus,
                        onCommit: { newComment in
                            let result = UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                                annotationStore.add(
                                    excerpt: excerpt,
                                    occurrenceIndex: occurrenceIndex,
                                    comment: newComment
                                )
                            }
                            switch result {
                            case .added:
                                Haptics.success()
                                onShowFeedback("已添加修改意见")
                                if !navigationPath.isEmpty {
                                    navigationPath.removeLast()
                                }
                            case .limitReached(let maxCount):
                                Haptics.warning()
                                onShowFeedback("每篇文档最多保留 \(maxCount) 条意见")
                            case .emptyExcerpt, .emptyComment:
                                break
                            }
                        },
                        onDelete: nil
                    )
                }
            }
            .confirmationDialog(
                "清空全部待处理意见？",
                isPresented: $showClearAllConfirmation,
                titleVisibility: .visible
            ) {
                Button("清空全部", role: .destructive) {
                    Haptics.warning()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        annotationStore.clearAll()
                    }
                    onShowFeedback("已清空修改意见")
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将移除这篇文档的 \(annotationStore.annotations.count) 条未发送意见。")
            }
            .onChange(of: items.isEmpty) { _, isEmpty in
                if isEmpty {
                    dismiss()
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        #endif
        .presentationDragIndicator(.visible)
        .modifier(DocumentSheetChromeModifier(minWidth: 440, idealWidth: 500, minHeight: 420, idealHeight: 540))
    }

    private func annotationCard(
        _ item: DocumentParagraphAnnotation,
        showExcerpt: Bool,
        isOrphaned: Bool
    ) -> some View {
        let brown = DuetDocumentStyle.reviewBrown(palette)

        return VStack(alignment: .leading, spacing: 9) {
            if showExcerpt {
                VStack(alignment: .leading, spacing: 5) {
                    if isOrphaned {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.circle")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("原段已变更 · 仍可查看或删除")
                                .font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(brown)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.amberWash, in: Capsule())
                    }

                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(Color.amberWarm.opacity(palette.isDark ? 0.68 : 0.56))
                            .frame(width: 2)

                        MarkdownRenderCache.inlineText(item.excerpt)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                            .lineSpacing(3)
                            .lineLimit(3)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(verbatim: item.comment)
                .font(.subheadline)
                .foregroundStyle(palette.ink)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 10) {
                Text(DocumentDateFormatters.relativeDate(item.updatedAt))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)

                Spacer()

                Button {
                    Haptics.tap()
                    navigationPath.append(.edit(item.id))
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "pencil")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("修改")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(palette.secondaryInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.surfaceSoft, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))

                Button(role: .destructive) {
                    Haptics.soft()
                    UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                        annotationStore.delete(id: item.id)
                    }
                    onShowFeedback("已删除意见")
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("删除")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(Color.vermilion)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.vermilionWash, in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
            }
        }
        .padding(14)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    isOrphaned ? Color.amberWarm.opacity(palette.isDark ? 0.34 : 0.24) : palette.hairline,
                    lineWidth: isOrphaned ? 0.8 : 0.65
                )
        )
    }
}

private struct DocumentAnnotationDetailEditorView: View {
    enum Mode {
        case edit(DocumentParagraphAnnotation, isOrphaned: Bool)
        case add(excerpt: String, occurrenceIndex: Int)
    }

    let mode: Mode
    let palette: UltronPalette
    let disableAutoFocus: Bool
    let onCommit: (String) -> Void
    let onDelete: (() -> Void)?

    @State private var commentDraft: String
    @FocusState private var commentFieldFocused: Bool
    @State private var focusTask: Task<Void, Never>?

    init(
        mode: Mode,
        palette: UltronPalette,
        disableAutoFocus: Bool,
        onCommit: @escaping (String) -> Void,
        onDelete: (() -> Void)?
    ) {
        self.mode = mode
        self.palette = palette
        self.disableAutoFocus = disableAutoFocus
        self.onCommit = onCommit
        self.onDelete = onDelete
        switch mode {
        case .edit(let annotation, _):
            self._commentDraft = State(initialValue: annotation.comment)
        case .add:
            self._commentDraft = State(initialValue: "")
        }
    }

    private var isEditingExisting: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var excerpt: String {
        switch mode {
        case .edit(let annotation, _):
            return annotation.excerpt
        case .add(let excerpt, _):
            return excerpt
        }
    }

    private var isOrphaned: Bool {
        if case .edit(_, let isOrphaned) = mode {
            return isOrphaned
        }
        return false
    }

    private var trimmedComment: String {
        commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                DocumentAnnotationExcerptCard(
                    excerpt: excerpt,
                    isOrphaned: isOrphaned,
                    palette: palette
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text("修改意见")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryInk)

                    TextField(
                        "写下这段希望如何修改…",
                        text: $commentDraft,
                        axis: .vertical
                    )
                    .textFieldStyle(.plain)
                    .font(.body)
                    .foregroundStyle(palette.ink)
                    .lineSpacing(4)
                    .lineLimit(4...8)
                    .focused($commentFieldFocused)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(
                                commentFieldFocused ? palette.focusBorder : palette.hairline,
                                lineWidth: commentFieldFocused ? 1.0 : 0.7
                            )
                            .allowsHitTesting(false)
                    )
                }

                if let onDelete {
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "trash")
                                .font(.system(size: 13, weight: .semibold))
                            Text("删除这条意见")
                                .font(.subheadline.weight(.medium))
                        }
                        .foregroundStyle(Color.vermilion)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(palette.vermilionWash, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(Color.vermilion.opacity(palette.isDark ? 0.30 : 0.20), lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 24)
        }
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .navigationTitle(isEditingExisting ? "修改意见" : "对这段提意见")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isEditingExisting ? "保存" : "添加") {
                    let comment = trimmedComment
                    guard !comment.isEmpty else { return }
                    onCommit(comment)
                }
                .fontWeight(.semibold)
                .foregroundStyle(!trimmedComment.isEmpty ? palette.ink : palette.tertiaryInk)
                .disabled(trimmedComment.isEmpty)
            }
        }
        .onAppear {
            if !disableAutoFocus {
                focusTask?.cancel()
                focusTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    guard !Task.isCancelled else { return }
                    commentFieldFocused = true
                }
            }
        }
        .onDisappear {
            focusTask?.cancel()
            focusTask = nil
        }
    }
}

// MARK: - 6. Channel Hub Sheet View (Claude Duet 频道中枢 00-10-01 02:08)

@MainActor
struct ChannelHubSheetView: View {
    let channelName: String
    let channelIcon: String
    let channelTint: ChannelTint
    let channelID: String?
    let channelInstruction: String?
    @ObservedObject var documentStore: DocumentStore
    @ObservedObject var taskStore: TaskStore
    let palette: UltronPalette
    let zoomNamespace: Namespace.ID
    let onEditChannel: (() -> Void)?
    let onOpenDocument: (UltronDocument) -> Void
    let onCreateDocument: () -> Void
    let onToggleTaskComplete: (UltronTask) -> Void
    let onOpenTask: (UltronTask) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var completingTaskIDs: Set<UUID> = []
    @State private var completionTasks: [UUID: Task<Void, Never>] = [:]

    init(
        channelName: String,
        channelIcon: String,
        channelTint: ChannelTint,
        channelID: String?,
        channelInstruction: String?,
        documentStore: DocumentStore,
        taskStore: TaskStore,
        palette: UltronPalette,
        zoomNamespace: Namespace.ID,
        onEditChannel: (() -> Void)? = nil,
        onOpenDocument: @escaping (UltronDocument) -> Void,
        onCreateDocument: @escaping () -> Void,
        onToggleTaskComplete: @escaping (UltronTask) -> Void,
        onOpenTask: @escaping (UltronTask) -> Void
    ) {
        self.channelName = channelName
        self.channelIcon = channelIcon
        self.channelTint = channelTint
        self.channelID = channelID
        self.channelInstruction = channelInstruction
        self.documentStore = documentStore
        self.taskStore = taskStore
        self.palette = palette
        self.zoomNamespace = zoomNamespace
        self.onEditChannel = onEditChannel
        self.onOpenDocument = onOpenDocument
        self.onCreateDocument = onCreateDocument
        self.onToggleTaskComplete = onToggleTaskComplete
        self.onOpenTask = onOpenTask
    }

    private var cleanChannelID: String? {
        let trimmed = channelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed : nil
    }

    private var unresolvedTasks: [UltronTask] {
        let filtered = taskStore.tasks.filter { task in
            guard task.status != .resolved else { return false }
            if let cleanChannelID {
                return task.channelID == cleanChannelID
            }
            return true
        }
        return filtered.sorted { lhs, rhs in
            if lhs.status != rhs.status {
                return lhs.status == .awaitingReview
            }
            if lhs.isStarred != rhs.isStarred {
                return lhs.isStarred
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    private var channelDocuments: [UltronDocument] {
        documentStore.documents(forChannelID: cleanChannelID)
    }

    private var trimmedInstruction: String? {
        let cleaned = channelInstruction?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleaned?.isEmpty == false) ? cleaned : nil
    }

    var body: some View {
        let tasks = unresolvedTasks
        let docs = channelDocuments

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                channelHeroHeader(taskCount: tasks.count, documentCount: docs.count)
                importantTasksSection(tasks: tasks)
                createdDocumentsSection(docs: docs)
            }
            .frame(maxWidth: 700, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 42)
            .frame(maxWidth: .infinity)
        }
        .ultronScrollEdgeSoft(.vertical)
        .background(palette.paper.ignoresSafeArea())
        .ultronSafeAreaBar(edge: .top, palette: palette) {
            topBar
        }
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: tasks)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: docs)
        #if os(iOS)
        .presentationDragIndicator(.hidden)
        #endif
        .modifier(DocumentSheetChromeModifier(minWidth: 520, idealWidth: 600, minHeight: 520, idealHeight: 680))
        .onDisappear {
            flushPendingTaskCompletions()
        }
    }

    private var topBar: some View {
        UltronGlassContainer(spacing: 10) {
            HStack {
                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .floatingCircleSurface(palette, size: 40)
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel("关闭频道中枢")

                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 4)
        }
    }

    // MARK: - Channel Hero Header

    private func channelHeroHeader(taskCount: Int, documentCount: Int) -> some View {
        VStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                ChannelIconBadge(
                    icon: channelIcon,
                    tint: channelTint,
                    size: 74,
                    isCircular: true,
                    symbolWeight: .medium,
                    useBubbleWash: true
                )

                if let onEditChannel {
                    Button {
                        Haptics.tap()
                        onEditChannel()
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.ink)
                            .frame(width: 26, height: 26)
                            .background(palette.surface, in: Circle())
                            .overlay(
                                Circle()
                                    .stroke(palette.hairline, lineWidth: 0.8)
                            )
                            .shadow(color: palette.shadow, radius: 4, x: 0, y: 1.5)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.92))
                    .offset(x: 3, y: 3)
                    .accessibilityLabel("编辑频道设置")
                }
            }

            VStack(spacing: 5) {
                Text(verbatim: channelName.isEmpty ? "频道中枢" : channelName)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(palette.ink)
                    .multilineTextAlignment(.center)

                Text("\(taskCount) 项待办 · \(documentCount) 篇文档")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.tertiaryInk)
            }

            if let instruction = trimmedInstruction {
                Text(verbatim: instruction)
                    .font(.footnote)
                    .foregroundStyle(palette.secondaryInk)
                    .lineSpacing(3.5)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 0.65)
                    )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 2)
    }

    // MARK: - 重要任务 Section (1:1 Duet Frameless Flat Rows)

    private func importantTasksSection(tasks: [UltronTask]) -> some View {
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                Text("重要任务")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
                if !tasks.isEmpty {
                    Text("· \(tasks.count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(palette.secondaryInk)
                        .contentTransition(.numericText(value: Double(tasks.count)))
                }
                Spacer()
            }

            if tasks.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.tertiaryInk)
                    Text("一切平静")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                }
                .padding(.vertical, 8)
            } else {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(tasks) { task in
                        channelTaskRow(task)
                    }
                }
            }
        }
    }

    private func channelTaskRow(_ task: UltronTask) -> some View {
        let isCompleting = completingTaskIDs.contains(task.id)
        let emerald = DuetDocumentStyle.emerald(palette)
        let reviewBrown = DuetDocumentStyle.reviewBrown(palette)
        let isReview = task.status == .awaitingReview
        let reviewPrefix: String = {
            let joined = [task.title, task.note ?? "", task.sourceLinePreview ?? ""].joined(separator: " ")
            if joined.contains("输入") || joined.contains("补充") || joined.contains("澄清") || joined.contains("?") || joined.contains("？") {
                return "需要您输入"
            }
            return "待您确认"
        }()
        let plainSubtitleParts: [String] = [
            task.dueLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
            task.trimmedNote ?? task.sourceLinePreview
        ].compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }

        return HStack(alignment: .top, spacing: 12) {
            Button {
                triggerTaskCompletion(task)
            } label: {
                ZStack {
                    if isCompleting {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(emerald)
                            .transition(.scale(scale: 0.72).combined(with: .opacity))
                    } else if isReview {
                        Circle()
                            .stroke(palette.tertiaryInk.opacity(palette.isDark ? 0.28 : 0.24), lineWidth: 1.8)
                        Circle()
                            .trim(from: 0.0, to: 0.64)
                            .stroke(
                                AngularGradient(
                                    gradient: Gradient(stops: [
                                        .init(color: reviewBrown.opacity(0.18), location: 0.0),
                                        .init(color: reviewBrown, location: 0.42),
                                        .init(color: reviewBrown.opacity(0.62), location: 0.64)
                                    ]),
                                    center: .center
                                ),
                                style: StrokeStyle(lineWidth: 1.85, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-82))
                    } else {
                        Circle()
                            .stroke(
                                task.isStarred ? reviewBrown.opacity(0.60) : palette.tertiaryInk.opacity(palette.isDark ? 0.42 : 0.36),
                                lineWidth: 1.5
                            )
                    }
                }
                .frame(width: 22, height: 22)
                .scaleEffect(isCompleting && !reduceMotion ? 1.12 : 1.0)
                .animation(UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion), value: isCompleting)
                .padding(.top, 1)
                .contentShape(Rectangle().inset(by: -8))
            }
            .buttonStyle(.plain)
            .disabled(isCompleting)
            .accessibilityLabel("确认完成「\(task.trimmedTitle)」")

            Button {
                Haptics.tap()
                onOpenTask(task)
            } label: {
                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: task.trimmedTitle)
                            .font(.system(size: 16, weight: .semibold))
                            .strikethrough(isCompleting, color: palette.tertiaryInk.opacity(0.75))
                            .foregroundStyle(isCompleting ? palette.tertiaryInk : palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 6)

                        Text(DocumentDateFormatters.relativeDate(task.updatedAt))
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                            .lineLimit(1)
                    }

                    if isReview {
                        let summary = task.trimmedNote ?? task.sourceLinePreview
                        Text(Self.reviewSubtitleAttributedString(
                            prefix: reviewPrefix,
                            summary: summary,
                            prefixColor: isCompleting ? emerald : reviewBrown,
                            summaryColor: palette.tertiaryInk
                        ))
                        .font(.system(size: 13.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    } else if !plainSubtitleParts.isEmpty {
                        Text(verbatim: plainSubtitleParts.joined(separator: " · "))
                            .font(.system(size: 13.5))
                            .foregroundStyle(palette.tertiaryInk)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .opacity(isCompleting ? 0.72 : 1.0)
    }

    private static func reviewSubtitleAttributedString(
        prefix: String,
        summary: String?,
        prefixColor: Color,
        summaryColor: Color
    ) -> AttributedString {
        var result = AttributedString(prefix)
        result.foregroundColor = prefixColor
        if let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            var separator = AttributedString(" · ")
            separator.foregroundColor = prefixColor.opacity(0.75)
            result.append(separator)

            var body = AttributedString(summary)
            body.foregroundColor = summaryColor
            result.append(body)
        }
        return result
    }

    private func triggerTaskCompletion(_ task: UltronTask) {
        guard !completingTaskIDs.contains(task.id),
              let liveTask = taskStore.tasks.first(where: { $0.id == task.id }),
              liveTask.status != .resolved else { return }
        let taskID = liveTask.id
        Haptics.success()
        if reduceMotion {
            commitTaskCompletion(taskID: taskID)
            return
        }
        UltronMotion.perform(UltronMotion.pop, reduceMotion: reduceMotion) {
            completingTaskIDs.insert(taskID)
        }
        completionTasks[taskID]?.cancel()
        completionTasks[taskID] = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            completionTasks.removeValue(forKey: taskID)
            guard completingTaskIDs.remove(taskID) != nil else { return }
            UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                commitTaskCompletion(taskID: taskID)
            }
        }
    }

    private func commitTaskCompletion(taskID: UUID) {
        guard let latest = taskStore.tasks.first(where: { $0.id == taskID }),
              latest.status != .resolved else { return }
        onToggleTaskComplete(latest)
    }

    private func flushPendingTaskCompletions() {
        let pendingIDs = Array(completingTaskIDs)
        for pending in completionTasks.values {
            pending.cancel()
        }
        completionTasks.removeAll()
        completingTaskIDs.removeAll()
        for id in pendingIDs {
            commitTaskCompletion(taskID: id)
        }
    }

    // MARK: - 在此创建的内容 (Restrained 2-Up White Paper Cards)

    private func createdDocumentsSection(docs: [UltronDocument]) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 11),
            GridItem(.flexible(), spacing: 11)
        ]

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 5) {
                Text("在此创建的内容")
                    .font(.subheadline)
                    .foregroundStyle(palette.secondaryInk)
                if !docs.isEmpty {
                    Text("· \(docs.count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(palette.secondaryInk)
                        .contentTransition(.numericText(value: Double(docs.count)))
                }
                Spacer()
                Button {
                    Haptics.tap()
                    onCreateDocument()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .medium))
                        Text("新建")
                            .font(.footnote.weight(.medium))
                    }
                    .foregroundStyle(palette.secondaryInk)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("在此频道新建文档")
            }

            if docs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("还没有沉淀文档")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondaryInk)
                    Text("与 Ultron 整理清单、方案或草稿后，会以可勾选卡片自动沉淀在这里。")
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryInk)
                        .lineSpacing(3)
                }
                .padding(.vertical, 10)
            } else {
                LazyVGrid(columns: columns, spacing: 11) {
                    ForEach(docs) { doc in
                        channelDocumentGridCard(doc)
                            .ultronZoomSource(id: "hub-\(doc.id.uuidString)", in: zoomNamespace, cornerRadius: 14)
                    }
                }
            }
        }
    }

    private func channelDocumentGridCard(_ doc: UltronDocument) -> some View {
        let progress = doc.checklistProgress
        let snippet = doc.previewSnippet

        return Button {
            Haptics.tap()
            onOpenDocument(doc)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                Text(verbatim: doc.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(verbatim: snippet.isEmpty ? "空白\(doc.kind.title)" : snippet)
                    .font(.caption)
                    .foregroundStyle(snippet.isEmpty ? palette.tertiaryInk : palette.secondaryInk)
                    .lineSpacing(2.5)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Text(DocumentDateFormatters.shortDate(doc.updatedAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                    if progress.total > 0 {
                        Text("· \(progress.completed)/\(progress.total)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    } else if doc.version > 1 {
                        Text("· v\(doc.version)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 136, alignment: .topLeading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.975))
        .accessibilityLabel("打开\(doc.kind.title)：\(doc.title)")
    }
}
