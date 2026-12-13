import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

enum MarkdownPart: Equatable {
    case paragraph(String)
    case code(String, String)
    case table([[String]])

    static func parse(_ text: String) -> [Self] {
        let lines = text.components(separatedBy: "\n")
        var i = 0, parts = [Self](), plain = [String]()
        func flush() {
            let block = plain.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !block.isEmpty { parts.append(.paragraph(block)) }
            plain = []
        }
        func cells(_ row: String) -> [String] {
            var s = row.trimmingCharacters(in: .whitespaces)
            if s.first == "|" { s.removeFirst() }
            if s.last == "|" { s.removeLast() }
            return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        while i < lines.count {
            let line = lines[i]
            if line.hasPrefix("```") {
                flush()
                i += 1
                let start = i
                while i < lines.count && !lines[i].hasPrefix("```") { i += 1 }
                parts.append(.code(String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), lines[start..<i].joined(separator: "\n")))
                i += 1
            } else if line.contains("|"), i + 1 < lines.count, lines[i + 1].contains("|"),
                      cells(lines[i + 1]).count == cells(line).count,
                      cells(lines[i + 1]).allSatisfy({ $0.range(of: "^:?-{3,}:?$", options: .regularExpression) != nil }) {
                flush()
                var rows = [cells(line)]
                i += 2
                while i < lines.count && lines[i].contains("|") && cells(lines[i]).count == rows[0].count {
                    rows.append(cells(lines[i]))
                    i += 1
                }
                parts.append(.table(rows))
            } else {
                plain.append(line)
                i += 1
            }
        }
        flush()
        return parts
    }
}

private enum ProseBlock: Equatable {
    case heading(Int, String)
    case quote(String)
    case bullet(String)
    case numbered(String, String)
    case rule
    case text(String)

    static func split(_ block: String) -> [Self] {
        let lines = block.components(separatedBy: "\n")
        var result = [Self]()
        var buffer = [String]()

        func flushText() {
            let joined = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { result.append(.text(joined)) }
            buffer = []
        }

        var i = 0
        while i < lines.count {
            let raw = lines[i]
            let trimmed = raw.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                flushText()
                i += 1
                continue
            }

            if trimmed.range(of: "^([-*_]\\s*){3,}$", options: .regularExpression) != nil {
                flushText()
                result.append(.rule)
                i += 1
                continue
            }

            if let match = trimmed.range(of: "^(#{1,4})\\s+(.+)$", options: .regularExpression) {
                flushText()
                let hashes = trimmed.prefix { $0 == "#" }.count
                let content = String(trimmed[match]).dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                result.append(.heading(hashes, content))
                i += 1
                continue
            }

            if trimmed.hasPrefix(">") {
                flushText()
                var quotes = [String]()
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var content = String(t.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quotes.append(content)
                    i += 1
                }
                result.append(.quote(quotes.joined(separator: "\n")))
                continue
            }

            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                flushText()
                result.append(.bullet(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)))
                i += 1
                continue
            }

            if let numRange = trimmed.range(of: "^\\d{1,3}\\.\\s+", options: .regularExpression) {
                flushText()
                let prefix = String(trimmed[numRange]).trimmingCharacters(in: .whitespaces)
                let content = String(trimmed[numRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                result.append(.numbered(prefix, content))
                i += 1
                continue
            }

            buffer.append(raw)
            i += 1
        }
        flushText()
        return result
    }
}

struct MessageBody: View {
    let text: String
    let plain: Bool
    var showCopyFeedback: ((String) -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var codeBackground: Color {
        scheme == .dark
            ? Color(red: 0.130, green: 0.125, blue: 0.119)
            : Color(red: 0.952, green: 0.946, blue: 0.933)
    }

    private var cardHeaderTint: Color {
        scheme == .dark
            ? Color.white.opacity(0.032)
            : Color.black.opacity(0.024)
    }

    private var cardShadow: Color {
        scheme == .dark
            ? Color.black.opacity(0.20)
            : Color(red: 0.20, green: 0.16, blue: 0.12).opacity(0.045)
    }

    private var hairline: Color {
        scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.075)
    }

    private var strongHairline: Color {
        scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.11)
    }

    private var secondaryInk: Color {
        scheme == .dark
            ? Color(red: 0.655, green: 0.635, blue: 0.605)
            : Color(red: 0.440, green: 0.422, blue: 0.398)
    }

    static func copy(_ s: String) {
        #if os(iOS)
        UIPasteboard.general.setItems([["public.utf8-plain-text": s]], options: [.localOnly: true])
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        #endif
    }

    func inline(_ text: String) -> Text {
        guard var parsed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return Text(verbatim: text)
        }
        for run in parsed.runs where run.link != nil {
            if !["https", "http"].contains(run.link?.scheme ?? "") {
                parsed[run.range].link = nil
            }
        }
        return Text(parsed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if plain {
                Text(verbatim: text)
                    .font(.body)
                    .lineSpacing(5.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            } else {
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(Array(MarkdownPart.parse(text).enumerated()), id: \.offset) { _, part in
                        switch part {
                        case .paragraph(let value):
                            proseView(value)
                        case .code(let language, let code):
                            CodeBlockCard(
                                language: language,
                                code: code,
                                background: codeBackground,
                                headerTint: cardHeaderTint,
                                hairline: hairline,
                                shadowColor: cardShadow,
                                secondaryInk: secondaryInk,
                                isDark: scheme == .dark,
                                onCopy: {
                                    Self.copy(code)
                                    showCopyFeedback?("代码已复制")
                                }
                            )
                        case .table(let rows):
                            tableView(rows)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: plain)
        .textSelection(.enabled)
        .contextMenu {
            Button {
                Self.copy(text)
                showCopyFeedback?("消息已复制")
            } label: {
                Label("复制整条消息", systemImage: "doc.on.doc")
            }
        }
    }

    @ViewBuilder
    private func proseView(_ value: String) -> some View {
        let blocks = ProseBlock.split(value)
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { idx, block in
                switch block {
                case .heading(let level, let content):
                    inline(content)
                        .font(headingFont(level))
                        .padding(.top, idx == 0 ? 0 : 6)
                case .quote(let content):
                    HStack(alignment: .top, spacing: 11) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(red: 0.77, green: 0.296, blue: 0.18).opacity(0.48))
                            .frame(width: 2.5)
                        inline(content)
                            .font(.body)
                            .foregroundStyle(secondaryInk)
                            .lineSpacing(5)
                    }
                    .padding(.vertical, 3)
                    .padding(.trailing, 4)
                case .bullet(let content):
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Circle()
                            .fill(secondaryInk.opacity(0.7))
                            .frame(width: 5, height: 5)
                            .offset(y: -2)
                        inline(content)
                            .font(.body)
                            .lineSpacing(5.5)
                    }
                    .padding(.leading, 3)
                case .numbered(let prefix, let content):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(prefix)
                            .font(.subheadline.monospacedDigit().weight(.medium))
                            .foregroundStyle(secondaryInk)
                            .frame(minWidth: 20, alignment: .trailing)
                        inline(content)
                            .font(.body)
                            .lineSpacing(5.5)
                    }
                case .rule:
                    Rectangle()
                        .fill(hairline)
                        .frame(height: 0.8)
                        .padding(.vertical, 4)
                case .text(let content):
                    inline(content)
                        .font(.body)
                        .lineSpacing(5.5)
                }
            }
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.weight(.semibold)
        case 2: return .headline.weight(.semibold)
        default: return .subheadline.weight(.semibold)
        }
    }

    private func tableView(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 0) {
                ForEach(rows.indices, id: \.self) { i in
                    GridRow {
                        ForEach(rows[i].indices, id: \.self) { j in
                            inline(rows[i][j])
                                .font(i == 0 ? .footnote.weight(.semibold) : .subheadline)
                                .foregroundStyle(i == 0 ? Color.primary : Color.primary.opacity(0.9))
                                .lineSpacing(3.5)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 240, alignment: .leading)
                                .padding(.vertical, i == 0 ? 10 : 9.5)
                        }
                    }
                    if i == 0 {
                        Rectangle()
                            .fill(strongHairline)
                            .frame(height: 0.9)
                            .gridCellUnsizedAxes(.horizontal)
                    } else if i < rows.count - 1 {
                        Rectangle()
                            .fill(hairline.opacity(0.6))
                            .frame(height: 0.5)
                            .gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
        }
        .background {
            ZStack(alignment: .top) {
                codeBackground
                cardHeaderTint.frame(height: 40)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(hairline, lineWidth: 0.8)
        )
        .shadow(color: cardShadow, radius: 6, x: 0, y: 2)
    }
}

private struct CodeBlockCard: View {
    let language: String
    let code: String
    let background: Color
    let headerTint: Color
    let hairline: Color
    let shadowColor: Color
    let secondaryInk: Color
    let isDark: Bool
    let onCopy: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    private var jadeColor: Color {
        Color(red: 0.23, green: 0.43, blue: 0.395)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language.isEmpty ? "code" : language.lowercased())
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
                Spacer()
                Button {
                    onCopy()
                    resetTask?.cancel()
                    withAnimation(reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.26, dampingFraction: 0.72)) {
                        copied = true
                    }
                    resetTask = Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        guard !Task.isCancelled else { return }
                        await MainActor.run {
                            withAnimation(reduceMotion ? .easeInOut(duration: 0.14) : .spring(response: 0.30, dampingFraction: 0.82)) {
                                copied = false
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(copied ? "已复制" : "复制")
                            .font(.caption.weight(.medium))
                            .contentTransition(.opacity)
                    }
                    .foregroundStyle(copied ? jadeColor : secondaryInk)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule()
                            .fill(copied ? jadeColor.opacity(isDark ? 0.20 : 0.11) : Color.clear)
                    )
                    .scaleEffect(copied && !reduceMotion ? 1.03 : 1.0)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "代码已复制" : "复制代码")
            }
            .padding(.horizontal, 13)
            .padding(.top, 8)
            .padding(.bottom, 7)
            .background(headerTint)

            Rectangle().fill(hairline).frame(height: 0.75)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.system(.footnote, design: .monospaced))
                    .lineSpacing(4.2)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 12)
            }
        }
        .background(background, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(hairline, lineWidth: 0.8)
        )
        .shadow(color: shadowColor, radius: 6, x: 0, y: 2)
        .onDisappear {
            resetTask?.cancel()
        }
    }
}
