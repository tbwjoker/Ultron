import SwiftUI

extension Color {
    static let vermilion = Color(red:0.77,green:0.296,blue:0.18)
    static let jade = Color(red:0.23,green:0.43,blue:0.395)
}

struct Item: Identifiable, Codable {
    var id = UUID()
    var text: String
    var done = false
}
enum SectionID:String,CaseIterable {
    case chat = "助理", day = "今天", notes = "记忆"
    var icon:String {
        switch self { case .chat:"bubble.left"; case .day:"checklist"; case .notes:"bookmark" }
    }
}
@main struct UltronApp: App {
    var body: some Scene {
        WindowGroup { Home().frame(minWidth:300,minHeight:420) }
        #if os(macOS)
        .defaultSize(width:510,height:790)
        .commands { CommandGroup(replacing:.newItem) {} }
        #endif
    }
}

@MainActor struct Home: View {
    @Environment(\.colorScheme) var theme
    @Environment(\.scenePhase) var phase
    @State private var section = SectionID.chat
    @State private var draft = ""
    @State private var lines:[Line] = []
    @State private var tasks:[Item] = []
    @State private var notes:[Item] = []
    @State private var busy = false
    @State private var settings = false
    @State private var live = false
    @State private var status = ""
    @State private var network = false
    @Environment(\.openURL) private var openURL
    @AppStorage("privateChat") private var privateChat=false
    @State private var verified=false
    private var tail:Tailnet {gateway.tail}
    @State private var checking = false
    @State private var waiting = false
    @State private var started = false
    @State private var result = "尚未连接"
    @State private var deltas: Int?
    @State private var gateway = Gateway(tail:Tailnet())
    @StateObject private var paths=PathObserver()
    @State private var showHistory=false
    @State private var history=[Conversation]()
    @State private var historyError=""
    @State private var needsSync=false
    @State private var pendingSync=false
    @State private var poll:Task<Void,Never>?
    @State private var editor:Item?
    @FocusState private var typing: Bool
    private var paper:Color { theme == .dark ? Color(white:0.094) : Color(red:0.982,green:0.981,blue:0.974) }
    private var card:Color { theme == .dark ? Color(white:0.15) : .white }
    private var greeting:String {
        switch Calendar.current.component(.hour, from:Date()) { case 5..<11:"早上好";case 11..<14:"中午好";case 14..<18:"下午好";default:"晚上好" }
    }
    private var pill:some View {
        Capsule().fill(card).overlay(Capsule().stroke(.primary.opacity(0.06)))
            .shadow(color:.black.opacity(0.06),radius:8,y:3)
    }
    private func openHistory() {
        typing=false
        if live {showHistory=true;loadHistory()} else {settings=true}
    }
    private func compose() {
        do {
            if live {try gateway.newChat()}
            poll?.cancel();lines=[];draft="";status="";deltas=nil;needsSync=false
            section = .chat
            typing=true
        } catch {status="无法更新本机登录记录。"}
    }
    private var header:some View {
        ZStack {
            HStack {
                Button(action:openHistory) {
                    Image(systemName:"line.3.horizontal").font(.body.weight(.medium)).frame(width:44,height:44).background(pill)
                }.accessibilityLabel("最近对话").disabled(busy)
                Spacer()
                Button {settings=true} label:{
                    Image(systemName:"person").font(.body.weight(.medium)).frame(width:44,height:44).background(pill)
                        .overlay(alignment:.bottomTrailing){
                            if live {Circle().fill(Color.jade).frame(width:9,height:9).padding(2).background(card,in:Circle())}
                        }
                }.accessibilityLabel("连接设置")
            }
            if section == .chat {
                Button {if live && gateway.selected != nil {restore()} else {settings=true}} label:{
                    AssistantMark().frame(width:36,height:36).padding(5).background(pill)
                }.disabled(busy).accessibilityLabel("同步当前对话")
            } else {Text(section.rawValue).font(.headline)}
        }.padding(.horizontal,18).padding(.vertical,10)
    }
    private var dock:some View {
        HStack(spacing:12) {
            HStack(spacing:0) {
                ForEach(SectionID.allCases,id:\.self) {page in
                    Button {
                        if section != page {section=page;draft="";status=""}
                    } label:{
                        Image(systemName:page.icon+(section==page && page != .day ? ".fill":""))
                            .font(.system(size:19,weight:.medium)).foregroundStyle(section==page ? Color.primary:Color.secondary)
                            .frame(maxWidth:.infinity,minHeight:43)
                            .background(Color.primary.opacity(section==page ? 0.065:0),in:Capsule())
                    }.accessibilityLabel(page.rawValue).accessibilityAddTraits(section==page ? .isSelected:[])
                }
            }.padding(5).background(pill)
            Button(action:compose) {
                Image(systemName:"square.and.pencil").font(.title3).frame(width:53,height:53).background(pill)
            }.accessibilityLabel("新建对话").disabled(busy)
        }.padding(.horizontal,20).padding(.bottom,8)
    }
    private var composer:some View {
        HStack(alignment:.bottom,spacing:10) {
            Menu {
                Button("最近对话",systemImage:"clock",action:openHistory)
                Button("新建对话",systemImage:"square.and.pencil",action:compose)
                Button("重新同步",systemImage:"arrow.clockwise"){restore()}.disabled(gateway.selected==nil)
            } label:{Image(systemName:"plus").frame(width:34,height:38).foregroundStyle(.secondary)}
            .disabled(busy)
            TextField(section == .chat ? (live ? "发消息…" : "添加待办，或输入「记住 …」") : (section == .notes ? "记下偏好…" : "添加今天的事…"),text:$draft,axis:.vertical)
                .lineLimit(1...5).textFieldStyle(.plain).focused($typing).padding(.vertical,9).onSubmit(send)
            Button(action:send) {
                Image(systemName:busy ? "ellipsis" : section == .chat ? "arrow.up":"plus").font(.headline)
                    .foregroundStyle(paper).frame(width:37,height:37)
                    .background(Color.primary.opacity(trimmed.isEmpty ? 0.22:1),in:Circle())
            }.disabled(busy || trimmed.isEmpty || (live && needsSync && section == .chat)).accessibilityLabel("发送")
        }.padding(8).background(card,in:RoundedRectangle(cornerRadius:27))
            .overlay(RoundedRectangle(cornerRadius:27).stroke(.primary.opacity(0.075)))
            .shadow(color:.black.opacity(0.04),radius:7,y:3).padding(.horizontal,16).padding(.vertical,13)
    }
    var body:some View {
        VStack(spacing:0) {
            header
            if section == .chat { conversation }
            else { checklist }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary).padding(.horizontal).padding(.vertical,5) }
            composer
            if !typing {dock}
        }.buttonStyle(.plain).frame(maxWidth:720).frame(maxWidth:.infinity).background(paper.ignoresSafeArea())
        .tint(Color.vermilion)
        .onAppear {
            network=NetworkProbe.embedded()
            live=Vault.read() != nil
            if live {restore()}
        }
        .onChange(of:phase) { _,state in
            if state == .active {
                if pendingSync && !busy {pendingSync=false;needsSync=true}
                if waiting && !checking {checkTail(false)}
                if live && needsSync {restore()}
            }
            if state == .background && live {
                poll?.cancel()
                needsSync=gateway.selected != nil
                if !busy {gateway.close()}
            }
        }
        .onChange(of:paths.revision) { _,_ in
            if live && phase == .active && gateway.selected != nil {
                if busy {
                    gateway.networkChangedDuringOperation()
                } else if privateChat && !needsSync {
                    busy=true
                    Task {
                        let usable=await gateway.stillConnected()
                        if !usable {pendingSync=true}
                        finishOperation()
                    }
                } else {restore()}
            }
        }
        .sheet(isPresented:$settings) { preferences }
        .sheet(isPresented:$showHistory) {
            HistoryPicker(items:history,current:gateway.selected,loading:busy,error:historyError,select:{ item in
                showHistory=false
                section = .chat
                restore(item.id)
            },reload:loadHistory)
        }
        .sheet(item:$editor) { item in
            Editor(item:item) { value in
                if section == .notes { update(&notes,value) } else { update(&tasks,value) }
            }
        }
    }
    private var trimmed:String { draft.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var conversation:some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing:18) {
                    if lines.isEmpty && !busy {
                        VStack(spacing:16) {
                            Text(Date().formatted(.dateTime.month().day().weekday().locale(Locale(identifier:"zh_CN"))))
                                .font(.subheadline).foregroundStyle(.secondary)
                            Text(greeting+"，").font(.system(size:32,weight:.medium,design:.serif))
                            Text("今天想聊点什么？").font(.system(size:29,weight:.regular,design:.serif)).padding(.top,-12)
                            if !live {
                                Button("连接我的 Hermes") {settings=true}
                                    .font(.subheadline.weight(.medium)).foregroundStyle(paper)
                                    .padding(.vertical,13).padding(.horizontal,23).background(Color.primary,in:Capsule()).padding(.top,8)
                                Text("本机预览 · 仅保留到退出").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Button(action:openHistory) {
                                    Label("继续之前的对话",systemImage:"clock.arrow.circlepath")
                                        .font(.subheadline).padding(.vertical,13).padding(.horizontal,20).background(pill)
                                }.padding(.top,8)
                            }
                        }.padding(.top,100)
                    }
                    ForEach(lines) { line in
                        HStack(alignment:.top) {
                            if line.mine {Spacer(minLength:35)}
                            MessageBody(text:line.text,plain:line.mine || (busy && lines.last?.id == line.id))
                                .padding(.horizontal,15).padding(.vertical,12)
                                .background(line.mine ? Color.primary:Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:20))
                                .foregroundStyle(line.mine ? paper:Color.primary)
                            if !line.mine {Spacer(minLength:8)}
                        }
                    }
                    if busy && !settings { ProgressView().controlSize(.small) }
                    Color.clear.frame(height:1).id("end")
                }.padding(.horizontal,22).padding(.top,10)
            }.scrollDismissesKeyboard(.interactively)
            .onChange(of:lines.last?.text) { _,_ in scroll.scrollTo("end",anchor:.bottom) }
            .onTapGesture { typing = false }
        }
    }
    private var checklist:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:16) {
                Text(section == .day ? Date().formatted(.dateTime.month().day().weekday().locale(Locale(identifier:"zh_CN"))) : "只留值得记住的事").foregroundStyle(.secondary)
                Text(section.rawValue).font(.largeTitle.bold())
                Text("原型数据仅保留到关闭应用，不会同步到 Hermes。").font(.footnote).foregroundStyle(.secondary)
                let items = section == .day ? tasks : notes
                if items.isEmpty { Text(section == .day ? "暂时没有待办。" : "还没有保存偏好。").padding(.top,48).foregroundStyle(.secondary) }
                ForEach(items) { item in
                    HStack {
                        if section == .day {
                            Button { if let i=tasks.firstIndex(where:{$0.id==item.id}) { tasks[i].done.toggle() } } label:{
                                Image(systemName:item.done ? "checkmark.circle.fill":"circle").font(.title2).foregroundStyle(Color.jade)
                            }.accessibilityLabel(item.done ? "恢复待办":"完成待办")
                        }
                        Button {editor=item} label:{
                            HStack {Text(item.text).strikethrough(item.done).multilineTextAlignment(.leading);Spacer();Image(systemName:"pencil").foregroundStyle(.secondary)}.contentShape(Rectangle())
                        }
                    }.padding(16).background(card,in:RoundedRectangle(cornerRadius:18))
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(22)
        }.onTapGesture { typing=false }
    }
    private func update(_ list:inout [Item],_ value:Item) {
        guard let i=list.firstIndex(where:{$0.id==value.id}) else {return}
        if value.text.isEmpty {list.remove(at:i)} else {list[i]=value}
    }
    private func loadHistory() {
        guard !busy else {return}
        busy=true;history=[];historyError=""
        Task {
            defer {finishOperation()}
            do {history=try await gateway.list()}
            catch {historyError="暂时无法读取对话。请检查连接或重新登录。"}
        }
    }
    private func finishOperation() {
        busy=false
        if phase == .background && live {
            gateway.close()
            needsSync=gateway.selected != nil
        }
        if pendingSync && phase == .active {
            pendingSync=false
            restore()
        }
    }
    private func restore(_ choice:String?=nil,attempt:Int=0) {
        guard live,let id=choice ?? gateway.selected else {return}
        guard !busy else {pendingSync=true;return}
        poll?.cancel()
        busy=true;needsSync=true;status="正在同步对话…"
        Task {
            defer {finishOperation()}
            do {
                let snapshot=try await gateway.resume(id)
                if choice != nil {draft="";deltas=nil;history=[]}
                lines=snapshot.lines
                needsSync=snapshot.running
                status=snapshot.running ? "服务器仍在回复，稍后同步。":""
                if snapshot.running && attempt<6 { scheduleSync(attempt+1) }
            } catch GateError.denied {status="请重新登录后同步。"}
            catch {
                status="同步失败。请在对话记录中重试或新建对话。"
                if choice == nil && attempt<2 { scheduleSync(attempt+1) }
                if choice != nil && gateway.selected==nil {needsSync=false}
            }
        }
    }
    private func scheduleSync(_ attempt:Int) {
        poll?.cancel()
        poll=Task {
            do {try await Task.sleep(for:.seconds(min(attempt*2,10)))} catch {return}
            if phase == .active && !busy && !showHistory && !settings {restore(attempt:attempt)}
        }
    }
    private func send() {
        let s=trimmed
        guard !s.isEmpty && !busy && !(live && needsSync && section == .chat) else {return}
        draft=""; typing=false;status=""
        if section == .notes { notes.append(Item(text:s));return }
        if section == .day {tasks.append(Item(text:s));return}
        lines.append(Line(mine:true,text:s))
        if !live {
            let remember = s.hasPrefix("记住")
            let value = String(s.dropFirst(remember ? 2:0)).trimmingCharacters(in:.whitespacesAndNewlines)
            if !value.isEmpty {
                if remember {notes.append(Item(text:value))} else {tasks.append(Item(text:value))}
            }
            lines.append(Line(mine:false,text:value.isEmpty ? "想让我记住什么？" : (remember ? "已放入本机记忆。":"已添加到今天的待办。")))
            return
        }
        busy=true
        deltas=nil
        let i = lines.count
        Task {
            defer {finishOperation()}
            do {
                try await gateway.turn(s) { text in
                    if lines.count==i {lines.append(Line(mine:false,text:text))} else {lines[i].text=text}
                }
                deltas=gateway.deltaCount
                needsSync=false
            } catch GateError.denied { status="授权失效，请在连接设置里重新登录。" }
            catch GateError.cancelled { status="此操作需要确认，请回到 Conduit 处理。" }
            catch {
                needsSync=gateway.selected != nil
                if needsSync && !pendingSync {scheduleSync(1)}
                status=privateChat ? "私网请求中断，未切换公网或重发。请检查连接。" : "对话中断，请先核对服务器历史。没有自动重发。" }
        }
    }
    private func checkTail(_ browser:Bool) {
        guard !checking else {return}
        verified=false
        started=true
        waiting=false
        checking=true
        result="正在检测…"
        Task {
            defer {checking=false}
            do {
                switch try await tail.check(allowBrowser:browser) {
                case .login(let url):
                    result="请完成浏览器授权，返回后重新检测。"
                    waiting=true
                    openURL(url)
                case .message(let text):
                    result=text
                    if text.hasPrefix("VPS 已响应") || text=="正在验证私网路径" {
                        do {
                            let channel=try await tail.channel()
                            let relayed=try await channel.check()
                            verified=true
                            let path=Site.current.relayPin == nil ? text : (relayed ? "腾讯中继":"Oracle 私网备用")
                            result=path+" · Hermes TLS 已验证"
                        } catch { result=text+" · Hermes 私网验证失败" }
                    }
                }
            } catch { result="连接失败，请断开后重新连接。" }
        }
    }
    private var preferences:some View {
        NavigationStack {
            Form {
                Section("账户") {
                    Text(Gateway.root)
                    Text("浏览器经 Cloudflare 登录 Authentik。私网模式下，令牌交换和聊天只走 Tailscale。模型仍由服务器调用。").font(.footnote)
                    Button(live ? "重新登录":"使用 Authentik 登录") {
                        busy=true;status=""
                        Task {
                            defer {finishOperation()}
                            do {
                                try await gateway.login()
                                gateway.close();lines=[];draft="";live=true;settings=false;needsSync=false;pendingSync=true
                            } catch { status="未完成登录，请检查网络和钥匙串权限。" }
                        }
                    }.disabled(busy || checking || Site.current.pin.isEmpty)
                    if live {
                        Button("清除本机登录",role:.destructive) {
                            if gateway.forget() {poll?.cancel();history=[];needsSync=false;live=false;lines=[];draft="";settings=false} else {status="无法移除本机凭据。"}
                        }.disabled(busy)
                        Text("仅移除本机凭据。服务器会话仍需在 Authentik 撤销。").font(.caption)
                    }
                    if busy { ProgressView() }
                    if !status.isEmpty {Text(status).font(.caption)}
                }
                Section("连接") {
                    LabeledContent("聊天通道",value:privateChat ? "仅 Tailscale" : "HTTPS · 公网")
                    if privateChat || verified {
                        Button(privateChat ? "切换到公网 HTTPS":"仅用 Tailscale 聊天") {
                            gateway.close()
                            privateChat.toggle()
                            restore()
                            deltas=nil
                            status=privateChat ? "已选择仅私网，断线不会切回公网。" : "已切换至公网 HTTPS。"
                        }.disabled(busy || checking)
                    }
                    if let deltas { LabeledContent("上次回复的增量帧",value:String(deltas)) }
                    Text("自动恢复上次对话。左上角打开最近对话。审批仍需在其他客户端处理。").font(.footnote)
                }
                Section("Tailscale 私网") {
                    Text("授权后，应用将作为独立设备加入你的网络。不接管系统 VPN。验证后可在上方切换通道，下次发言沿用原会话。").font(.footnote)
                    Text(network ? result : "内置网络未就绪")
                    Button(started ? "重新检测或授权":"连接 Tailscale") {checkTail(true)}.disabled(!network || checking || busy || Site.current.pin.isEmpty)
                    if started && !privateChat {
                        Button("断开私网，保留授权") {
                            waiting=false
                            checking=true
                            Task {
                                result = await tail.stop() ? "已断开" : "请退出应用以断开"
                                verified=false
                                started=false
                                checking=false
                            }
                        }.disabled(checking || busy)
                    }
                }
            }.formStyle(.grouped).navigationTitle("连接设置")
            .toolbar { ToolbarItem(placement:.confirmationAction) {Button("完成"){settings=false}.disabled(busy)} }
        }.frame(minWidth:300,minHeight:415).interactiveDismissDisabled(busy)
    }
}
struct Editor: View {
    @Environment(\.dismiss) private var dismiss
    @State var item:Item
    let save:(Item)->Void
    var body:some View {
        VStack(spacing:24) {
            Text("编辑").font(.title2)
            TextField("内容",text:$item.text,axis:.vertical).textFieldStyle(.roundedBorder)
            HStack {
                Button("移除",role:.destructive) {item.text="";save(item);dismiss()}
                Spacer()
                Button("取消") {dismiss()}
                Button("保存") {save(item);dismiss()}.buttonStyle(.borderedProminent).disabled(item.text.isEmpty)
            }
        }.padding(26).frame(minWidth:290,minHeight:200).presentationDetents([.medium])
    }
}
