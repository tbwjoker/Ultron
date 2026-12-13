import SwiftUI

struct HistoryPicker:View {
    var items:[Conversation]
    var current:String?
    var loading:Bool
    var error:String
    var select:(Conversation)->Void
    var reload:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    private func group(_ date:Date?) -> String {
        guard let date else {return "更早"}
        let cal=Calendar.current
        if cal.isDateInToday(date) {return "今天"}
        if cal.isDateInYesterday(date) {return "昨天"}
        return date.formatted(.dateTime.year().month().day().locale(Locale(identifier:"zh_CN")))
    }
    var body:some View {
        NavigationStack {
            let matches=items.filter{$0.matches(query)}
            let dates=matches.map{group($0.date)}.reduce(into:[String]()){ if !$0.contains($1){$0.append($1)} }
            List {
                if loading {ProgressView("正在读取对话…")}
                else if !error.isEmpty {
                    Text(error)
                    Button("再试一次",action:reload)
                } else if matches.isEmpty {Text(items.isEmpty ? "暂无历史对话":"没有匹配的对话")}
                else {
                    ForEach(dates,id:\.self) { day in
                        Section(day) {
                            ForEach(matches.filter{group($0.date)==day}) { item in
                                Button {select(item)} label:{
                                    VStack(alignment:.leading,spacing:6) {
                                        HStack(alignment:.firstTextBaseline) {
                                            Text(verbatim:item.label).font(.body.weight(.medium)).lineLimit(2)
                                            Spacer(minLength:8)
                                            if item.id==current {Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.vermilion).accessibilityLabel("当前对话")}
                                        }
                                        if let detail=item.detail {Text(verbatim:detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)}
                                        HStack(spacing:8) {
                                            if let date=item.date {Text(date,style:.time)}
                                            if item.count>0 {Text("\(item.count) 条消息")}
                                        }.font(.caption).foregroundStyle(.secondary)
                                    }.padding(.vertical,6).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }.listStyle(.plain).navigationTitle("最近对话")
            .searchable(text:$query,prompt:"搜索标题或消息摘要")
            .toolbar { ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}} }
        }.frame(minWidth:300,minHeight:390)
    }
}
