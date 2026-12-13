import SwiftUI

struct HistoryPicker:View {
    var items:[Conversation]
    var current:String?
    var loading:Bool
    var error:String
    var select:(Conversation)->Void
    var reload:()->Void
    var changeFolder:(Bool)->Void
    var archive:(Conversation,Bool)->Void
    @State private var folder=0
    @State private var target:Conversation?
    private func act(_ item:Conversation) {
        if folder==2 {archive(item,false)} else {target=item}
    }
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
            let matches=items.filter{(folder==2 || $0.isEmpty == (folder==1)) && $0.matches(query)}
            let dates=matches.map{group($0.date)}.reduce(into:[String]()){ if !$0.contains($1){$0.append($1)} }
            List {
                Picker("文件夹",selection:$folder) {
                    Text("最近").tag(0)
                    Text("空对话").tag(1)
                    Text("垃圾桶").tag(2)
                }.pickerStyle(.segmented).disabled(loading)
                .onChange(of:folder) { old,new in
                    query=""
                    if old==2 || new==2 {changeFolder(new==2)}
                }
                if folder==2 {Text("这里是 Hermes 已归档的对话。点击即可恢复，原始消息仍在服务器上。").font(.footnote).foregroundStyle(.secondary)}
                if loading {ProgressView("正在读取对话…")}
                else if !error.isEmpty {
                    Text(error)
                    Button("再试一次",action:reload)
                } else if matches.isEmpty {Text(query.isEmpty ? "这里暂无对话":"没有匹配的对话")}
                else {
                    ForEach(dates,id:\.self) { day in
                        Section(day) {
                            ForEach(matches.filter{group($0.date)==day}) { item in
                                Button {if folder==2 {act(item)} else {select(item)}} label:{
                                    VStack(alignment:.leading,spacing:6) {
                                        HStack(alignment:.firstTextBaseline) {
                                            Text(verbatim:item.label).font(.body.weight(.medium)).lineLimit(2)
                                            Spacer(minLength:8)
                                            if folder==2 {Image(systemName:"arrow.uturn.backward").foregroundStyle(.secondary)}
                                            if item.id==current {Image(systemName:"checkmark.circle.fill").foregroundStyle(Color.vermilion).accessibilityLabel("当前对话")}
                                        }
                                        if let detail=item.detail {Text(verbatim:detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)}
                                        HStack(spacing:8) {
                                            if let date=item.date {Text(date,style:.time)}
                                            if item.count>0 {Text("\(item.count) 条消息")}
                                        }.font(.caption).foregroundStyle(.secondary)
                                    }.padding(.vertical,6).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                .swipeActions(edge:.trailing,allowsFullSwipe:false) {
                                    Button {act(item)} label:{
                                        Label(folder==2 ? "恢复":"移入垃圾桶",systemImage:folder==2 ? "arrow.uturn.backward":"trash")
                                    }.tint(folder==2 ? Color.blue : Color.red)
                                }
                                .contextMenu {
                                    Button(folder==2 ? "恢复":"移入垃圾桶") {act(item)}
                                }
                            }
                        }
                    }
                }
            }.listStyle(.plain).navigationTitle("对话记录")
            .alert("移入垃圾桶？",isPresented:Binding(get:{target != nil},set:{if !$0 {target=nil}}),presenting:target) { item in
                Button("取消",role:.cancel){}
                Button("移入垃圾桶",role:.destructive){archive(item,true)}
            } message:{item in Text("「"+item.label+"」会在服务器上归档，可从垃圾桶恢复。")}
            .searchable(text:$query,prompt:"搜索标题或消息摘要")
            .toolbar { ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}} }
        }.frame(minWidth:300,minHeight:390)
    }
}
