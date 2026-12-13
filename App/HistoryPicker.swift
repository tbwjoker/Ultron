import SwiftUI

struct HistoryPicker:View {
    var items:[Conversation]
    var loading:Bool
    var error:String
    var select:(Conversation)->Void
    var reload:()->Void
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    var body:some View {
        NavigationStack {
            List {
                if loading {ProgressView("正在读取对话…")}
                else if !error.isEmpty {
                    Text(error)
                    Button("再试一次",action:reload)
                } else if items.isEmpty {Text("暂无历史对话")}
                else {
                    ForEach(items.filter{query.isEmpty || $0.label.localizedCaseInsensitiveContains(query)}) { item in
                        Button {select(item)} label:{
                            VStack(alignment:.leading,spacing:5) {
                                Text(verbatim:item.label).foregroundStyle(.primary).lineLimit(2)
                                if let date=item.date {Text(date,style:.date).font(.caption).foregroundStyle(.secondary)}
                            }
                        }
                    }
                }
            }.navigationTitle("最近对话")
            .searchable(text:$query,prompt:"搜索最近 100 条对话")
            .toolbar { ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}} }
        }.frame(minWidth:300,minHeight:390)
    }
}
