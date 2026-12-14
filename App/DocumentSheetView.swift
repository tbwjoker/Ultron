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
    /// Crisp Claude Duet inline link blue tuned for warm paper & dark charcoal.
    static func linkBlue(_ palette: UltronPalette) -> Color {
        palette.isDark
            ? Color(red: 0.45, green: 0.69, blue: 0.94)
            : Color(red: 0.16, green: 0.44, blue: 0.72)
    }

    static func linkBlueWash(_ palette: UltronPalette) -> Color {
        linkBlue(palette).opacity(palette.isDark ? 0.18 : 0.095)
    }

    static func linkBlueBorder(_ palette: UltronPalette) -> Color {
        linkBlue(palette).opacity(palette.isDark ? 0.30 : 0.20)
    }

    /// Warm Duet emerald for checkmarks & completed progress badges.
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
            return "\(max(1, Int(elapsed / 60)))分钟前"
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

// MARK: - 1. Inline Document Chip View (Claude Duet Blue Inline Pill)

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
        let emerald = DuetDocumentStyle.emerald(palette)
        let progress = document.checklistProgress
        let allDone = progress.total > 0 && progress.completed == progress.total

        Button {
            Haptics.tap()
            onOpen()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: document.kind.icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(blue)

                Text(verbatim: document.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(blue)
                    .lineLimit(1)

                if progress.total > 0 {
                    HStack(spacing: 2.5) {
                        if allDone {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                        }
                        Text("\(progress.completed)/\(progress.total)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                    }
                    .foregroundStyle(allDone ? emerald : blue.opacity(0.88))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        allDone ? DuetDocumentStyle.emeraldWash(palette) : blue.opacity(palette.isDark ? 0.16 : 0.10),
                        in: Capsule()
                    )
                } else if document.version > 1 {
                    Text("v\(document.version)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(blue.opacity(0.82))
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(blue.opacity(palette.isDark ? 0.16 : 0.10), in: Capsule())
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(blue.opacity(0.62))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6.5)
            .background(DuetDocumentStyle.linkBlueWash(palette), in: Capsule())
            .overlay(
                Capsule()
                    .stroke(DuetDocumentStyle.linkBlueBorder(palette), lineWidth: 0.7)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(accessibilitySummary(progress: progress))
    }

    private func accessibilitySummary(progress: (completed: Int, total: Int)) -> String {
        if progress.total > 0 {
            return "打开\(document.kind.title)：\(document.title)，已完成 \(progress.completed) 项，共 \(progress.total) 项"
        }
        return "打开\(document.kind.title)：\(document.title)"
    }
}

// MARK: - 2. Inline Document Preview Card (Chat Stream & Task Branch Card)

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
            HStack(alignment: .top, spacing: 6) {
                DuetBranchConnectorShape()
                    .stroke(
                        palette.tertiaryInk.opacity(palette.isDark ? 0.42 : 0.34),
                        style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round)
                    )
                    .frame(width: 14)
                    .padding(.top, -4)
                    .accessibilityHidden(true)

                cardButton
            }
            .padding(.leading, 18)
        } else {
            cardButton
        }
    }

    private var cardButton: some View {
        let accent = DuetDocumentStyle.kindAccent(document.kind, palette: palette)
        let emerald = DuetDocumentStyle.emerald(palette)
        let progress = document.checklistProgress
        let allDone = progress.total > 0 && progress.completed == progress.total
        let snippet = document.previewSnippet

        return Button {
            Haptics.tap()
            onOpen()
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 9) {
                    ZStack {
                        Circle()
                            .fill(DuetDocumentStyle.kindWash(document.kind, palette: palette))
                        Image(systemName: document.kind.icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)

                    HStack(spacing: 5) {
                        Text(verbatim: document.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)

                        if document.pinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.vermilion.opacity(0.88))
                                .rotationEffect(.degrees(35))
                        }

                        if document.version > 1 {
                            Text("v\(document.version)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(palette.secondaryInk)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(palette.surfaceSoft, in: Capsule())
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if progress.total > 0 {
                        if allDone {
                            HStack(spacing: 3) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                Text("全部完成")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(emerald)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(DuetDocumentStyle.emeraldWash(palette), in: Capsule())
                        } else {
                            HStack(spacing: 3.5) {
                                Image(systemName: "checklist")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(emerald.opacity(0.85))
                                Text("\(progress.completed)/\(progress.total)")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(palette.secondaryInk)
                            }
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3.5)
                            .background(palette.surfaceSoft, in: Capsule())
                        }
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.tertiaryInk)
                }

                if !snippet.isEmpty {
                    Text(verbatim: snippet)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .lineSpacing(3)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if progress.total > 0 {
                    GeometryReader { geo in
                        let fraction = min(1.0, max(0.0, CGFloat(progress.completed) / CGFloat(progress.total)))
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(palette.surfaceSoft)
                            Capsule()
                                .fill(emerald.opacity(allDone ? 0.92 : 0.72))
                                .frame(width: max(progress.completed > 0 ? 6 : 0, geo.size.width * fraction))
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 1)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.7)
            )
            .shadow(color: palette.shadow.opacity(0.75), radius: 5, x: 0, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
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
        if document.pinned {
            parts.append("已固定")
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

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                if isRevising {
                    revisingStatusBanner
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else if !isEditing,
                          !doc.previousVersions.isEmpty,
                          doc.version > 1,
                          dismissedUndoBannerVersion != doc.version {
                    versionUndoBanner(doc: doc)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let feedback = inlineFeedback {
                    inlineFeedbackPill(feedback)
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                }

                if isEditing {
                    editorContentView
                } else {
                    readingHeaderView(doc: doc, linkedTask: linkedTask)
                    readingSectionsView(doc: doc)
                }
            }
            .frame(maxWidth: 700, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 12)
            .padding(.bottom, showRevisionBar && !isEditing ? 28 : 52)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .ultronScrollEdgeSoft(.vertical)
        .ultronSafeAreaBar(edge: .top, palette: palette) {
            topFloatingControlBar(doc: doc)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if showRevisionBar && !isEditing {
                revisionComposerBar(doc: doc)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(UltronMotion.resolve(UltronMotion.morph, reduceMotion: reduceMotion), value: isEditing)
        .animation(UltronMotion.resolve(UltronMotion.gentle, reduceMotion: reduceMotion), value: showRevisionBar)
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
        .confirmationDialog(
            "删除这篇文档？",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除文档", role: .destructive) {
                Haptics.warning()
                let idToDelete = doc.id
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

    private func topFloatingControlBar(doc: UltronDocument) -> some View {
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

    private func versionUndoBanner(doc: UltronDocument) -> some View {
        let emerald = DuetDocumentStyle.emerald(palette)

        return HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(emerald)

            Text("已更新至 v\(doc.version)")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(palette.ink)

            Text("·")
                .font(.caption)
                .foregroundStyle(palette.tertiaryInk)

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
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.vermilion)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button {
                Haptics.soft()
                UltronMotion.perform(UltronMotion.gentle, reduceMotion: reduceMotion) {
                    dismissedUndoBannerVersion = doc.version
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(palette.tertiaryInk)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("隐藏版本更新提示")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7.5)
        .background(palette.surface, in: Capsule())
        .overlay(
            Capsule()
                .stroke(palette.hairline, lineWidth: 0.7)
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

    // MARK: - Reading Title & Metadata Pills

    private func readingHeaderView(doc: UltronDocument, linkedTask: UltronTask?) -> some View {
        let progress = doc.checklistProgress
        let allDone = progress.total > 0 && progress.completed == progress.total
        let emerald = DuetDocumentStyle.emerald(palette)
        let accent = DuetDocumentStyle.kindAccent(doc.kind, palette: palette)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                HStack(spacing: 4.5) {
                    Image(systemName: doc.kind.icon)
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(doc.kind.title)
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(DuetDocumentStyle.kindWash(doc.kind, palette: palette), in: Capsule())

                if doc.pinned {
                    HStack(spacing: 3.5) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .rotationEffect(.degrees(35))
                        Text("已固定")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(Color.vermilion)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(palette.vermilionWash, in: Capsule())
                }
            }

            Text(verbatim: doc.title)
                .font(.title2.weight(.bold))
                .foregroundStyle(palette.ink)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    metaPill(icon: "calendar", text: DocumentDateFormatters.shortDate(doc.updatedAt))

                    if let channelName = doc.channelName, !channelName.isEmpty {
                        metaPill(icon: "number", text: channelName)
                    }

                    Button {
                        Haptics.soft()
                        showVersionHistory = true
                    } label: {
                        HStack(spacing: 3.5) {
                            Text("v\(doc.version)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                            if !doc.previousVersions.isEmpty {
                                Image(systemName: "clock.arrow.circlepath")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                        }
                        .foregroundStyle(palette.secondaryInk)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(palette.surfaceSoft, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .accessibilityLabel("查看版本历史，当前第 \(doc.version) 版")

                    if progress.total > 0 {
                        HStack(spacing: 4.5) {
                            Image(systemName: allDone ? "checkmark.circle.fill" : "checklist")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(emerald)
                            Text(allDone ? "已全部完成" : "\(progress.completed)/\(progress.total) 已完成")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(allDone ? emerald : palette.ink.opacity(0.86))
                                .contentTransition(.numericText(value: Double(progress.completed)))
                        }
                        .padding(.horizontal, 9.5)
                        .padding(.vertical, 5)
                        .background(
                            allDone ? DuetDocumentStyle.emeraldWash(palette) : palette.surfaceSoft,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(allDone ? DuetDocumentStyle.emeraldBorder(palette) : Color.clear, lineWidth: 0.65)
                        )
                    }

                    if let linkedTask {
                        let isResolved = linkedTask.status == .resolved
                        Button {
                            Haptics.tap()
                            onOpenTask?(linkedTask)
                        } label: {
                            HStack(spacing: 4.5) {
                                Image(systemName: isResolved ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(isResolved ? emerald : DuetDocumentStyle.linkBlue(palette))
                                Text(verbatim: linkedTask.trimmedTitle)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(isResolved ? emerald : DuetDocumentStyle.linkBlue(palette))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9.5)
                            .padding(.vertical, 5)
                            .background(
                                isResolved ? DuetDocumentStyle.emeraldWash(palette) : DuetDocumentStyle.linkBlueWash(palette),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isResolved ? DuetDocumentStyle.emeraldBorder(palette) : DuetDocumentStyle.linkBlueBorder(palette),
                                        lineWidth: 0.65
                                    )
                            )
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .disabled(onOpenTask == nil)
                        .accessibilityLabel("关联任务：\(linkedTask.trimmedTitle)")
                    }
                }
                .padding(.vertical, 1)
            }

            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.7)
                .padding(.top, 2)
        }
    }

    private func metaPill(icon: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.tertiaryInk)
            Text(verbatim: text)
                .font(.caption2.weight(.medium))
                .foregroundStyle(palette.secondaryInk)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(palette.surfaceSoft, in: Capsule())
    }

    // MARK: - Interactive Document Sections

    @ViewBuilder
    private func readingSectionsView(doc: UltronDocument) -> some View {
        let sections = DocumentSectionCache.sections(for: doc.content)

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
                    documentSectionView(section: section, doc: doc)
                }
            }
        }
    }

    private func documentSectionView(
        section: DocumentBlockParser.DocumentSection,
        doc: UltronDocument
    ) -> some View {
        let isCollapsible = section.heading != nil && section.headingLevel >= 2 && !section.blocks.isEmpty
        let isCollapsed = isCollapsible && collapsedSectionIDs.contains(section.id)

        return VStack(alignment: .leading, spacing: 10) {
            if let heading = section.heading {
                if isCollapsible {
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
                                Text("\(section.blocks.count) 项")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(palette.tertiaryInk)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2)
                                    .background(palette.surfaceSoft, in: Capsule())
                            }

                            Spacer(minLength: 0)
                        }
                        .padding(.top, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(heading)，\(isCollapsed ? "已折叠" : "已展开")")
                } else {
                    MarkdownRenderCache.inlineText(heading)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(palette.ink)
                        .padding(.top, 4)
                        .textSelection(.enabled)
                }
            }

            if !isCollapsed {
                VStack(alignment: .leading, spacing: 9.5) {
                    ForEach(section.blocks) { block in
                        documentBlockView(block: block, doc: doc)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private func documentBlockView(
        block: DocumentBlockParser.DocumentBlock,
        doc: UltronDocument
    ) -> some View {
        switch block {
        case .checklist(_, let lineIndex, let checked, let text):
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
                onCopyText: {
                    Haptics.soft()
                    MessageBody.copy(text)
                    showFeedback("已复制条目")
                }
            )

        case .bullet(_, _, let text):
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
                Button {
                    Haptics.soft()
                    MessageBody.copy(text)
                    showFeedback("已复制条目")
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
            }

        case .numbered(_, _, let number, let text):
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

        case .paragraph(_, let text):
            MarkdownRenderCache.inlineText(text)
                .font(.body)
                .foregroundStyle(palette.ink.opacity(0.92))
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .quote(_, let text):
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

        case .code(_, let language, let code):
            DocumentCodeBlockCard(
                language: language,
                code: code,
                palette: palette
            ) {
                MessageBody.copy(code)
                Haptics.success()
                showFeedback("代码已复制")
            }

        case .divider:
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.75)
                .padding(.vertical, 6)
        }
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

    // MARK: - Bottom Revision Request Composer (Zero-Freeze Glass)

    private func revisionComposerBar(doc: UltronDocument) -> some View {
        let canSend = !trimmedRevisionInstruction.isEmpty && !isRevising

        return VStack(spacing: 8) {
            if trimmedRevisionInstruction.isEmpty && !isRevising {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(Self.quickRevisionSuggestions(for: doc.kind), id: \.self) { hint in
                            Button {
                                Haptics.soft()
                                revisionInstruction = hint
                                scheduleRevisionFocus(delayMilliseconds: 20)
                            } label: {
                                Text(hint)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(palette.secondaryInk)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5.5)
                                    .background(palette.surface, in: Capsule())
                                    .overlay(
                                        Capsule()
                                            .stroke(palette.hairline, lineWidth: 0.65)
                                    )
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.96))
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField("向 Ultron 提出修改请求", text: $revisionInstruction, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .foregroundStyle(palette.ink)
                    .lineLimit(1...4)
                    .focused($revisionFieldFocused)
                    .padding(.leading, 14)
                    .padding(.vertical, 10)
                    #if os(iOS)
                    .submitLabel(.send)
                    #endif
                    .onSubmit {
                        submitRevision(doc: doc)
                    }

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
                                .font(.system(size: 14.5, weight: .bold))
                                .foregroundStyle(
                                    canSend ? palette.composerActionForeground : palette.tertiaryInk.opacity(0.65)
                                )
                        }
                    }
                    .frame(width: 34, height: 34)
                    .background(
                        canSend ? palette.composerActionFill : palette.surfaceSoft,
                        in: Circle()
                    )
                }
                .buttonStyle(PressScaleStyle(scale: 0.93))
                .disabled(!canSend)
                .padding(.trailing, 7)
                .padding(.bottom, 7)
                .accessibilityLabel("发送修改请求")
            }
            .frame(minHeight: 48)
            .ultronGlass(
                .regular,
                in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                interactive: false,
                palette: palette
            )
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(
                        revisionFieldFocused ? palette.focusBorder : palette.hairline,
                        lineWidth: revisionFieldFocused ? 1.05 : 0.7
                    )
                    .allowsHitTesting(false)
            }
            .shadow(
                color: revisionFieldFocused ? palette.focusGlow : palette.ambientShadow.opacity(0.45),
                radius: 10,
                x: 0,
                y: 3
            )
            .padding(.horizontal, 16)
        }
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

                Button {
                    Haptics.tap()
                    onCreateDocument()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 12.5, weight: .bold))
                        Text("新建文档")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.ink)
                    .padding(.horizontal, 13)
                    .frame(height: 38)
                    .ultronGlass(.regular, in: Capsule(), interactive: true, palette: palette)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel("在此频道新建文档")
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

    // MARK: - 重要任务 Section

    private func importantTasksSection(tasks: [UltronTask]) -> some View {
        let emerald = DuetDocumentStyle.emerald(palette)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("重要任务")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                if !tasks.isEmpty {
                    Text("· \(tasks.count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .contentTransition(.numericText(value: Double(tasks.count)))
                }
                Spacer()
            }
            .padding(.horizontal, 2)

            if tasks.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(emerald)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("一切平静")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.ink.opacity(0.90))
                        Text("这个频道目前没有待处理的任务")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryInk)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 15)
                .background(
                    palette.surface.opacity(palette.isDark ? 0.50 : 0.72),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            palette.tertiaryInk.opacity(palette.isDark ? 0.26 : 0.22),
                            style: StrokeStyle(lineWidth: 0.9, dash: [5, 4.5])
                        )
                )
            } else {
                LazyVStack(spacing: 8) {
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

        return HStack(alignment: .top, spacing: 11) {
            Button {
                triggerTaskCompletion(task)
            } label: {
                ZStack {
                    if isCompleting {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 19.5, weight: .semibold))
                            .foregroundStyle(emerald)
                            .transition(.scale(scale: 0.72).combined(with: .opacity))
                    } else {
                        Circle()
                            .stroke(
                                task.status == .awaitingReview
                                    ? Color.amberWarm.opacity(0.75)
                                    : (task.isStarred ? Color.amberWarm.opacity(0.70) : palette.tertiaryInk.opacity(0.48)),
                                lineWidth: 1.5
                            )
                            .frame(width: 18.5, height: 18.5)
                        if task.isStarred && task.status != .awaitingReview {
                            Image(systemName: "star.fill")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(Color.amberWarm)
                        }
                    }
                }
                .frame(width: 21, height: 21)
                .scaleEffect(isCompleting && !reduceMotion ? 1.12 : 1.0)
                .animation(UltronMotion.resolve(UltronMotion.pop, reduceMotion: reduceMotion), value: isCompleting)
                .padding(.top, 1.5)
                .contentShape(Rectangle().inset(by: -7))
            }
            .buttonStyle(.plain)
            .disabled(isCompleting)
            .accessibilityLabel("确认完成「\(task.trimmedTitle)」")

            Button {
                Haptics.tap()
                onOpenTask(task)
            } label: {
                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: task.trimmedTitle)
                            .font(.subheadline.weight(.medium))
                            .strikethrough(isCompleting, color: palette.tertiaryInk.opacity(0.75))
                            .foregroundStyle(isCompleting ? palette.tertiaryInk : palette.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        Text(DocumentDateFormatters.relativeDate(task.updatedAt))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    }

                    if task.status == .awaitingReview || task.dueLabel != nil || task.trimmedNote != nil {
                        HStack(spacing: 6) {
                            if task.status == .awaitingReview {
                                Text("待审阅")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.amberWarm)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2)
                                    .background(palette.amberWash, in: Capsule())
                            }
                            if let due = task.dueLabel, !due.isEmpty {
                                Text(verbatim: due)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(Color.vermilion.opacity(0.92))
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2)
                                    .background(palette.vermilionWash, in: Capsule())
                            }
                            if let note = task.trimmedNote {
                                Text(verbatim: note)
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryInk)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 13.5)
        .padding(.vertical, 11.5)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(isCompleting ? DuetDocumentStyle.emeraldBorder(palette) : palette.hairline, lineWidth: isCompleting ? 0.9 : 0.65)
        )
        .opacity(isCompleting ? 0.78 : 1.0)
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

    // MARK: - 在此创建的内容 (2-Up Document Card Wall)

    private func createdDocumentsSection(docs: [UltronDocument]) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 11),
            GridItem(.flexible(), spacing: 11)
        ]

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("在此创建的内容")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.secondaryInk)
                if !docs.isEmpty {
                    Text("· \(docs.count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                        .contentTransition(.numericText(value: Double(docs.count)))
                }
                Spacer()
                Button {
                    Haptics.tap()
                    onCreateDocument()
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                        Text("新建文档")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(DuetDocumentStyle.linkBlue(palette))
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 4.5)
                    .background(DuetDocumentStyle.linkBlueWash(palette), in: Capsule())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
            }
            .padding(.horizontal, 2)

            if docs.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(palette.tertiaryInk)
                    Text("还没有在这里沉淀文档")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.ink.opacity(0.88))
                    Text("与 Ultron 整理清单、方案或草稿后，会以可勾选卡片自动沉淀在这里。")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryInk)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                    Button {
                        Haptics.tap()
                        onCreateDocument()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .bold))
                            Text("新建文档")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(palette.composerActionForeground)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(palette.composerActionFill, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 22)
                .padding(.vertical, 26)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 0.65)
                )
            } else {
                LazyVGrid(columns: columns, spacing: 11) {
                    ForEach(docs) { doc in
                        channelDocumentGridCard(doc)
                            .ultronZoomSource(id: "hub-\(doc.id.uuidString)", in: zoomNamespace, cornerRadius: 16)
                    }
                }
            }
        }
    }

    private func channelDocumentGridCard(_ doc: UltronDocument) -> some View {
        let accent = DuetDocumentStyle.kindAccent(doc.kind, palette: palette)
        let emerald = DuetDocumentStyle.emerald(palette)
        let progress = doc.checklistProgress
        let allDone = progress.total > 0 && progress.completed == progress.total
        let snippet = doc.previewSnippet

        return Button {
            Haptics.tap()
            onOpenDocument(doc)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(DuetDocumentStyle.kindWash(doc.kind, palette: palette))
                        Image(systemName: doc.kind.icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)

                    if doc.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.vermilion.opacity(0.88))
                            .rotationEffect(.degrees(35))
                    }

                    Spacer(minLength: 4)

                    if progress.total > 0 {
                        HStack(spacing: 2.5) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8.5, weight: .bold))
                            Text("\(progress.completed)/\(progress.total)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                        }
                        .foregroundStyle(allDone ? emerald : palette.secondaryInk)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(
                            allDone ? DuetDocumentStyle.emeraldWash(palette) : palette.surfaceSoft,
                            in: Capsule()
                        )
                    } else if doc.version > 1 {
                        Text("v\(doc.version)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    }
                }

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

                Spacer(minLength: 2)

                HStack(spacing: 4) {
                    Text(DocumentDateFormatters.shortDate(doc.updatedAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(palette.tertiaryInk)
                    if doc.version > 1 && progress.total > 0 {
                        Text("· v\(doc.version)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(palette.tertiaryInk)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(palette.hairline, lineWidth: 0.7)
            )
            .shadow(color: palette.shadow.opacity(0.65), radius: 5, x: 0, y: 2)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.975))
        .accessibilityLabel("打开\(doc.kind.title)：\(doc.title)")
    }
}
