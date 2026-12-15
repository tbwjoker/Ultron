import Foundation

/// 回复按段落拆成多个气泡；代码块、列表和紧跟标题/冒号的内容不拆开。
enum ReplyBubbles {
    static func split(_ text: String) -> [String] {
        var bubbles: [String] = []
        for block in blocks(text) where !isRule(block) {
            if let last = bubbles.last, joins(last, block) {
                bubbles[bubbles.count - 1] = last + "\n\n" + block
            } else {
                bubbles.append(block)
            }
        }
        return bubbles
    }

    /// 流式期间只显示已经写完的段落（最后一个空行之前）。
    static func completed(_ text: String) -> String {
        var inFence = false
        var end: String.Index?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if isFence(line) { inFence.toggle() }
            if !inFence, line.allSatisfy(\.isWhitespace) { end = line.startIndex }
        }
        guard let end else { return "" }
        return String(text[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func blocks(_ text: String) -> [String] {
        var result: [String] = []
        var current: [Substring] = []
        var inFence = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if isFence(line) { inFence.toggle() }
            if !inFence, line.allSatisfy(\.isWhitespace) {
                if !current.isEmpty { result.append(current.joined(separator: "\n")) }
                current = []
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { result.append(current.joined(separator: "\n")) }
        return result
    }

    private static func joins(_ previous: String, _ next: String) -> Bool {
        let lastLine = previous.split(separator: "\n").last ?? ""
        return next.first?.isWhitespace == true
            || lastLine.hasPrefix("#")
            || lastLine.hasSuffix(":") || lastLine.hasSuffix("：")
            || (isListItem(next) && isListItem(String(lastLine.drop(while: \.isWhitespace))))
    }

    /// 单独一行的 --- 只是分隔线；分了气泡就不需要它了。
    private static func isRule(_ block: String) -> Bool {
        block.range(of: #"^\s*([-*_])(\s*\1){2,}\s*$"#, options: .regularExpression) != nil
    }

    private static func isListItem(_ line: String) -> Bool {
        line.range(of: #"^([-*+]|\d+[.)、])\s"#, options: .regularExpression) != nil
    }

    private static func isFence(_ line: Substring) -> Bool {
        line.drop(while: \.isWhitespace).hasPrefix("```")
    }
}
