import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

enum MarkdownPart: Equatable {
    case paragraph(String)
    case code(String,String)
    case table([[String]])
    static func parse(_ text:String) -> [Self] {
        let lines=text.components(separatedBy:"\n")
        var i=0,parts=[Self](),plain=[String]()
        func flush() {
            let block=plain.joined(separator:"\n").trimmingCharacters(in:.newlines)
            if !block.isEmpty {parts.append(.paragraph(block))}
            plain=[]
        }
        func cells(_ row:String) -> [String] {
            var s=row.trimmingCharacters(in:.whitespaces)
            if s.first=="|" {s.removeFirst()}
            if s.last=="|" {s.removeLast()}
            return s.components(separatedBy:"|").map{$0.trimmingCharacters(in:.whitespaces)}
        }
        while i<lines.count {
            let line=lines[i]
            if line.hasPrefix("```") {
                flush()
                i+=1
                let start=i
                while i<lines.count && !lines[i].hasPrefix("```") {i+=1}
                parts.append(.code(String(line.dropFirst(3)),lines[start..<i].joined(separator:"\n")))
                i+=1
            } else if line.contains("|"),i+1<lines.count,lines[i+1].contains("|"),
                      cells(lines[i+1]).count==cells(line).count,
                      cells(lines[i+1]).allSatisfy({$0.range(of:"^:?-{3,}:?$",options:.regularExpression) != nil}) {
                flush()
                var rows=[cells(line)]
                i+=2
                while i<lines.count && lines[i].contains("|") && cells(lines[i]).count==rows[0].count {
                    rows.append(cells(lines[i]))
                    i+=1
                }
                parts.append(.table(rows))
            } else {
                plain.append(line)
                i+=1
            }
        }
        flush()
        return parts
    }
}

struct MessageBody: View {
    let text:String
    let plain:Bool
    static func copy(_ s:String) {
        #if os(iOS)
        UIPasteboard.general.setItems([["public.utf8-plain-text":s]],options:[.localOnly:true])
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s,forType:.string)
        #endif
    }
    func inline(_ text:String) -> Text {
        guard var parsed=try? AttributedString(markdown:text,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace)) else {return Text(verbatim:text)}
        for run in parsed.runs where run.link != nil {
            if !["https","http"].contains(run.link?.scheme ?? "") {parsed[run.range].link=nil}
        }
        return Text(parsed)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if plain {Text(verbatim:text)}
            else {
                ForEach(Array(MarkdownPart.parse(text).enumerated()),id:\.offset) { _,part in
                    switch part {
                    case .paragraph(let value):inline(value)
                    case .code(let language,let code):
                        VStack(alignment:.leading,spacing:8) {
                            HStack {
                                Text(language.isEmpty ? "代码":language).lineLimit(1)
                                Spacer()
                                Button("复制"){Self.copy(code)}.foregroundStyle(Color.accentColor)
                            }.font(.caption)
                            ScrollView(.horizontal) {
                                Text(verbatim:code).font(.system(.footnote,design:.monospaced)).fixedSize()
                            }
                        }.padding(12).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
                    case .table(let rows):
                        ScrollView(.horizontal) {
                            Grid(alignment:.leading,horizontalSpacing:16,verticalSpacing:9) {
                                ForEach(rows.indices,id:\.self) { i in
                                    GridRow {
                                        ForEach(rows[i].indices,id:\.self) {j in
                                            inline(rows[i][j]).fontWeight(i==0 ? .semibold:.regular).frame(maxWidth:240,alignment:.leading)
                                        }
                                    }
                                    if i==0 {Divider().gridCellUnsizedAxes(.horizontal)}
                                }
                            }.font(.subheadline).padding(10)
                        }.background(.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:10))
                    }
                }
            }
        }.textSelection(.enabled).lineSpacing(5)
        .contextMenu {Button("复制整条消息"){Self.copy(text)}}
    }
}
