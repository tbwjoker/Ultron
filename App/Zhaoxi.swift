import SwiftUI

extension Color {
    static let vermilion = Color(red:0.77,green:0.296,blue:0.18)
    static let jade = Color(red:0.23,green:0.43,blue:0.395)
}

struct Dawn: View {
    var body: some View {
        Canvas { c, size in
            let w = size.width, h = size.height
            let sun = CGRect(x:w*0.57-h*0.32,y:h*0.09,width:h*0.64,height:h*0.64)
            c.fill(Path(ellipseIn:sun),with:.linearGradient(Gradient(colors:[.orange.opacity(0.68),.vermilion]),startPoint:.init(x:0,y:0),endPoint:.init(x:0,y:h)))
            for i in 0..<22 {
                var p = Path()
                for n in 0...160 {
                    let x = Double(n)/160, offset = Double(i)
                    let y = 0.64 + 0.113*sin(x*7.5-2.1+offset*0.092) + 0.043*sin(x*13.4+offset*0.10) + offset*0.013
                    let point = CGPoint(x:w*x,y:h*y)
                    if n == 0 { p.move(to:point) } else { p.addLine(to:point) }
                }
                c.stroke(p, with:.linearGradient(.init(colors:[.clear,Color.jade.opacity(0.7),Color.jade.opacity(0.67),.clear]),startPoint:.zero,endPoint:.init(x:w,y:0)),lineWidth:0.85)
            }
        }.accessibilityHidden(true)
    }
}

struct Item: Identifiable, Codable {
    var id = UUID()
    var text: String
    var done = false
}
struct Line: Identifiable {
    let id = UUID()
    let mine:Bool
    var text:String
}
enum SectionID:String,CaseIterable {
    case chat = "助理", day = "今天", notes = "记忆"
    var icon:String {
        switch self { case .chat:"bubble.left"; case .day:"sun.max"; case .notes:"bookmark" }
    }
}
@main struct ZhaoxiApp: App {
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
    @State private var editor:Item?
    @FocusState private var typing: Bool
    private var paper:Color { theme == .dark ? Color(white:0.094) : Color(red:0.981,green:0.975,blue:0.954) }
    private var card:Color { theme == .dark ? Color(white:0.15) : .white }
    private var greeting:String {
        switch Calendar.current.component(.hour, from:Date()) { case 5..<11:"早上好";case 11..<14:"中午好";case 14..<18:"下午好";default:"晚上好" }
    }
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Image(systemName:"sun.horizon.fill").foregroundStyle(Color.vermilion).font(.title2)
                Text("朝夕").font(.title3.weight(.semibold)).tracking(3)
                Spacer()
                Button { settings = true } label: {
                    HStack(spacing:7) {
                        Circle().fill(live ? Color.jade : .secondary.opacity(0.65)).frame(width:6,height:6)
                        Text(live ? "Hermes":"本机预览").font(.footnote)
                        Image(systemName:"chevron.down").font(.caption2)
                    }.foregroundStyle(.secondary).padding(.horizontal,12).padding(.vertical,9)
                        .background(.primary.opacity(0.045),in:Capsule())
                }.accessibilityLabel("连接设置")
            }.padding(.horizontal,22).padding(.vertical,14)
            if section == .chat { conversation }
            else { checklist }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary).padding(.horizontal).padding(.vertical,5) }
            HStack(alignment:.bottom,spacing:8) {
                TextField(section == .chat ? (live ? "问问朝夕…" : "写条待办，或输入「记住 …」") : (section == .notes ? "记下偏好…" : "添加今天的事…"),text:$draft,axis:.vertical)
                    .lineLimit(1...5).textFieldStyle(.plain).focused($typing).padding(.leading,10).padding(.vertical,12)
                    .onSubmit(send)
                Button(action:send) {
                    Image(systemName:busy ? "ellipsis" : section == .chat ? "arrow.up":"plus").font(.headline)
                        .foregroundStyle(.white).frame(width:42,height:42)
                        .background(Color.vermilion.opacity(busy ? 0.5:1),in:Circle())
                }.disabled(busy || trimmed.isEmpty).accessibilityLabel("发送")
            }.padding(9).background(card,in:RoundedRectangle(cornerRadius:28))
                .overlay(RoundedRectangle(cornerRadius:28).stroke(.primary.opacity(0.08)))
                .shadow(color:.black.opacity(0.045),radius:9,y:4).padding(.horizontal,17).padding(.vertical,10)
            if !typing {
                HStack {
                    ForEach(SectionID.allCases,id:\.self) { page in
                        Button {
                            section=page;draft="";status=""
                        } label:{
                            Label(page.rawValue,systemImage:page.icon).font(.subheadline.weight(section == page ? .semibold:.regular))
                                .foregroundStyle(section == page ? Color.vermilion : Color.secondary)
                                .frame(maxWidth:.infinity,minHeight:43).contentShape(Rectangle())
                        }.accessibilityAddTraits(section == page ? .isSelected:[])
                    }
                }.padding(.horizontal,12).padding(.bottom,8)
            }
        }.buttonStyle(.plain).frame(maxWidth:720).frame(maxWidth:.infinity).background(paper.ignoresSafeArea())
        .tint(Color.vermilion)
        .onAppear { network=NetworkProbe.embedded();live = Vault.read() != nil }
        .onChange(of:phase) { _,state in if state == .active && waiting && !checking { checkTail(false) }
            if state == .background && live && !busy { gateway.close();lines=[];status="上次连接已关闭，下次发送将开启新会话。" } }
        .sheet(isPresented:$settings) { preferences }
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
                VStack(spacing:18) {
                    if lines.isEmpty {
                        Dawn().frame(maxWidth:365).frame(height:132).padding(.top,32)
                        Text(greeting+"。").font(.system(size: 32,weight:.medium,design:.serif)).tracking(1)
                        Text(live ? "今天想从哪里开始？":"先把惦记的事放在这里。").foregroundStyle(.secondary)
                        VStack(spacing:0) {
                            shortcut("sun.max","看看今天",tasks.isEmpty ? "安排一天" : "\(tasks.filter{!$0.done}.count) 件待办") { section = .day }
                            Divider().padding(.leading,49)
                            shortcut("bookmark","记住一件事","仅本机") { section = .notes; typing = true }
                        }.background(card.opacity(0.86),in:RoundedRectangle(cornerRadius:22)).padding(.top,21)
                        if !live { Button("连接我的 Hermes") { settings=true }.foregroundStyle(Color.vermilion).font(.subheadline).padding(.vertical,7) }
                    }
                    ForEach(lines) { line in
                        HStack(alignment:.top,spacing:9) {
                            if line.mine { Spacer(minLength:38) }
                            else { Image(systemName:"sun.horizon.fill").foregroundStyle(Color.vermilion).padding(.top,3) }
                            Text(line.text).textSelection(.enabled).lineSpacing(5)
                                .padding(line.mine ? 13:0).background(line.mine ? Color.jade.opacity(0.12) : .clear,in:RoundedRectangle(cornerRadius:18))
                            if !line.mine { Spacer(minLength:5) }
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
    func shortcut(_ icon:String,_ title:String,_ tag:String,action:@escaping ()->Void)->some View {
        Button(action:action) {
            HStack(spacing:12) {
                Image(systemName:icon).frame(width:22).foregroundStyle(Color.jade)
                Text(title).font(.body.weight(.medium))
                Spacer()
                Text(tag).font(.footnote).foregroundStyle(.secondary)
                Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
            }.padding(17).contentShape(Rectangle())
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
    private func send() {
        let s=trimmed
        guard !s.isEmpty && !busy else {return}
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
            defer {busy=false}
            do {
                try await gateway.turn(s) { text in
                    if lines.count==i {lines.append(Line(mine:false,text:text))} else {lines[i].text=text}
                }
                deltas=gateway.deltaCount
            } catch GateError.denied { status="授权失效，请在连接设置里重新登录。" }
            catch GateError.cancelled { status="此操作需要确认，请回到 Conduit 处理。" }
            catch { status=privateChat ? "私网请求中断，未切换公网或重发。请检查连接。" : "对话中断，请先核对服务器历史。没有自动重发。" }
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
                    if text.hasPrefix("VPS 已响应") {
                        do {
                            let channel=try await tail.channel()
                            try await channel.check()
                            verified=true
                            result=text+" · Hermes TLS 已验证"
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
                            defer {busy=false}
                            do {
                                try await gateway.login()
                                gateway.close();lines=[];draft="";live=true;settings=false
                            } catch { status="未完成登录，请检查网络和钥匙串权限。" }
                        }
                    }.disabled(busy || checking || Site.current.pin.isEmpty)
                    if live {
                        Button("清除本机登录",role:.destructive) {
                            if gateway.forget() {live=false;lines=[];draft="";settings=false} else {status="无法移除本机凭据。"}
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
                            lines=[]
                            deltas=nil
                            status=privateChat ? "已选择仅私网，断线不会切回公网。" : "已切换至公网 HTTPS。"
                        }.disabled(busy || checking)
                    }
                    if let deltas { LabeledContent("上次回复的增量帧",value:String(deltas)) }
                    Text("首次发言将创建服务器会话，暂不支持恢复旧会话或处理审批。").font(.footnote)
                }
                Section("Tailscale 私网") {
                    Text("授权后，朝夕将作为独立设备加入你的网络。不接管系统 VPN。验证后可在上方切换通道，下次发言会新建会话。").font(.footnote)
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
