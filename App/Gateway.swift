import Foundation

enum NetworkProbe {
    // No start, up, listen or dial. This allocates an offline handle only.
    static func embedded() -> Bool {
        let node = tailscale_new()
        guard node >= 0 else { return false }
        let ok = tailscale_set_logfd(node, -1) == 0 && tailscale_set_ephemeral(node,1) == 0 && tailscale_set_hostname(node,"zhaoxi-preview") == 0
        return tailscale_close(node) == 0 && ok
    }
}
@MainActor final class Gateway {
    static let root = Site.current.root
    let tail: Tailnet
    private var socket: ChatSocket?
    private var sessionID: String?
    private var authority = false
    private var count = 0
    private(set) var deltaCount = 0
    private var memory: Credentials?
    private var deadline: Task<Void,Never>?
    private(set) var selected:String?
    private var running=false
    private var openings=[String:String]()
    #if SESSION_TEST
    var fixtureRead: ((String)throws->Object)?
    var fixture: (() -> ChatSocket)?
    #endif
    init(tail:Tailnet) {
        self.tail=tail
        #if !SESSION_TEST
        selected=Vault.read()?.lastSession
        #endif
    }
    private func post(_ path:String, _ body:[String:String], bearer:String? = nil) async throws -> Data {
        let c=try await tail.channel()
        let json=String(decoding:try JSONEncoder().encode(body),as:UTF8.self)
        return try await c.call(path,body:json,bearer:bearer ?? "")
    }
    private func store(_ data:Data) throws {
        var v = try JSONDecoder().decode(Credentials.self,from:data)
        guard v.provider == "self-hosted", !v.access_token.isEmpty, !v.refresh_token.isEmpty else { throw GateError.invalid }
        v.lastSession=selected
        try Vault.save(v)
        memory = v
    }
    func login() async throws {
        let channel=try await tail.channel()
        _ = try await channel.check()
        let login = Login()
        let verifier = PKCE.random()
        let code = try await login.authorize(verifier:verifier)
        try store(await post("/auth/native/token",["code":code,"code_verifier":verifier]))
    }
    private func select(_ id:String?) throws {
        #if SESSION_TEST
        if fixture != nil {selected=id;return}
        #endif
        guard var creds=memory ?? Vault.read() else {throw GateError.denied}
        creds.lastSession=id
        try Vault.save(creds)
        memory=creds
        selected=id
    }
    func newChat() throws {
        try select(nil)
        close()
    }
    func forget() -> Bool {
        close()
        openings.removeAll()
        selected=nil
        memory = nil
        return Vault.remove()
    }
    private var streaming=false
    private var grace:Task<Void,Never>?
    func networkChangedDuringOperation() {
        guard streaming, grace == nil else {return}
        grace=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(5))} catch {return}
            guard !Task.isCancelled,let self,self.streaming else {return}
            self.close()
        }
    }
    private func clearGrace() {
        grace?.cancel()
        grace=nil
    }
    // Only called when no other operation owns the WebSocket reader.
    func stillConnected() async -> Bool {
        guard !streaming,!running,sessionID != nil,let ws=socket,ws.running else {return false}
        #if !SESSION_TEST
        guard let v=memory ?? Vault.read(),v.expires_at > Date().timeIntervalSince1970+60 else {return false}
        #endif
        timeout(2)
        defer {deadline?.cancel()}
        do {
            let params:Object=authority ? ["scope":"stored","limit":1,"picker":true] : ["limit":1]
            _=try Conversation.list(await request(ws,"session.list",params))
            return socket != nil
        } catch {close();return false}
    }
    func close() {
        clearGrace()
        deadline?.cancel()
        socket?.close()
        socket = nil
        sessionID = nil
        running=false
    }
    typealias Object = [String:Any]
    private func read(_ ws:ChatSocket) async throws -> Object {
        let data = try await ws.read()
        guard let frame = try JSONSerialization.jsonObject(with:data) as? Object else { throw GateError.invalid }
        return frame
    }
    private func rpc(_ ws:ChatSocket,_ method:String,_ params:Object) async throws -> Int {
        count += 1
        let id = count
        let body:Object = ["id":id,"jsonrpc":"2.0","method":method,"params":params]
        let bytes = try JSONSerialization.data(withJSONObject:body)
        try await ws.send(String(decoding:bytes,as:UTF8.self))
        return id
    }
    private func dial() async throws -> ChatSocket {
        #if SESSION_TEST
        if let fixture {return fixture()}
        #endif
        let token=try await accessToken()
        let data = try await post("/api/auth/ws-ticket",[:],bearer:token)
        guard let ticket = (try JSONSerialization.jsonObject(with:data) as? Object)?["ticket"] as? String, !ticket.isEmpty else { throw GateError.invalid }
        let c=try await tail.channel()
        let reply=try await c.call("/api/ws",bearer:token,ticket:ticket)
        guard let id=Int32(String(decoding:reply,as:UTF8.self)),id>0 else {throw GateError.invalid}
        return .tunnel(c,id)
    }
    private func accessToken() async throws -> String {
        guard let v = memory ?? Vault.read() else { throw GateError.denied }
        if v.expires_at < Date().timeIntervalSince1970+60 {
            try store(await post("/auth/native/refresh",["provider":"self-hosted","refresh_token":v.refresh_token]))
        }
        return (memory ?? v).access_token
    }
    private func privateRead(_ path:String) async throws -> Object {
        #if SESSION_TEST
        if let fixtureRead {return try fixtureRead(path)}
        #endif
        let token=try await accessToken()
        let channel=try await tail.channel()
        let bytes=try await channel.call(path,bearer:token)
        guard let result=try JSONSerialization.jsonObject(with:bytes) as? Object else {throw GateError.invalid}
        return result
    }
    func setArchived(_ id:String,_ archived:Bool) async throws {
        timeout(35)
        defer {deadline?.cancel()}
        do {
            let ws=try await open()
            let result:Object
            if authority {
                let state=try await privateRead("/api/sessions/"+id+"/mutation-snapshot")
                guard state["exists"] as? Bool == true,state["session_id"] as? String == id,
                      let revision=state["runtime_revision"] as? Int,revision>=0 else {throw GateError.invalid}
                result=try await request(ws,"session.mutate",["session_id":id,"request_id":UUID().uuidString,
                    "expected_revision":revision,"operation":"archive","payload":["archived":archived]])
                guard result["operation"] as? String=="archive",result["session_id"] as? String==id else {throw GateError.invalid}
            } else {
                result=try await request(ws,"session.archive",["session_id":id,"archived":archived])
            }
            guard result["archived"] as? Bool==archived else {throw GateError.invalid}
            if archived {
                openings[id]=nil
                if selected==id {try newChat()}
            }
        } catch {close();throw error}
    }
    private func open() async throws -> ChatSocket {
        if let socket,socket.running {return socket}
        let ws=try await dial()
        socket = ws
        while true {
            let f = try await read(ws)
            guard let event = f["params"] as? Object, event["type"] as? String == "gateway.ready" else { continue }
            authority = (event["payload"] as? Object)?["session_authority"] as? Bool == true
            break
        }
        return ws
    }
    private func request(_ ws:ChatSocket,_ method:String,_ params:Object) async throws -> Object {
        let id=try await rpc(ws,method,params)
        while true {
            let f=try await read(ws)
            guard f["id"] as? Int == id else {continue}
            guard let result=f["result"] as? Object else {throw GateError.invalid}
            return result
        }
    }
    private func attach(_ ws:ChatSocket,stored:String?) async throws -> Transcript {
        var params:Object=authority ? ["source":"gui"] : ["cols":96,"source":"desktop"]
        if let stored {
            params["session_id"]=stored
            if authority {params["display_projection"]=true}
            else {params["inline_images"]=false}
        }
        let data=try await request(ws,stored == nil ? "session.create":"session.resume",params)
        var snapshot=try? Transcript(data,requested:stored)
        if let stored,authority,snapshot?.lines.isEmpty != false {
            let page=try await request(ws,"session.transcript",["session_id":stored,"limit":100,"order":"latest","inline_images":false])
            guard page["session_id"] as? String==stored,let rows=page["rows"] as? [Object] else {throw GateError.invalid}
            var filled=data
            filled["display_messages"]=rows
            filled["messages_omitted"]=false
            snapshot=try Transcript(filled,requested:stored)
        }
        guard let snapshot else {throw GateError.invalid}
        if stored != nil && !snapshot.running && snapshot.lines.isEmpty && (data["message_count"] as? Int ?? 0)>0 {throw GateError.invalid}
        if snapshot.stored != selected { try select(snapshot.stored) }
        if let opening=Conversation.clean(snapshot.lines.first(where:{$0.mine})?.text) {
            openings[snapshot.stored]=opening
        }
        sessionID=snapshot.runtime
        running=snapshot.running
        return snapshot
    }
    private func timeout(_ seconds:Int) {
        deadline?.cancel()
        deadline=Task { [weak self] in
            do {try await Task.sleep(for:.seconds(seconds))} catch {return}
            self?.close()
        }
    }
    func list(archived:Bool=false) async throws -> [Conversation] {
        if archived {return try await Conversation.list(privateRead("/api/ultron-trash"),archived:true)}
        timeout(30)
        defer {deadline?.cancel()}
        do {
            let ws=try await open()
            let params:Object=authority ? ["scope":"stored","limit":100,"picker":true] : ["limit":100]
            var rows=try Conversation.list(await request(ws,"session.list",params))
            if authority {
                // An attached conversation can disappear from stored until its last viewer closes.
                let live=try Conversation.list(await request(ws,"session.list",["scope":"live","limit":100,"picker":true]))
                var seen=Set<String>()
                rows=(live+rows).filter {seen.insert($0.id).inserted}
                    .sorted {($0.date ?? .distantPast) > ($1.date ?? .distantPast)}
                rows=Array(rows.prefix(100))
            }
            var remaining=8
            for index in rows.indices where rows[index].opening==nil {
                let id=rows[index].id
                rows[index].opening=openings[id]
                guard authority,remaining>0,rows[index].title==nil,rows[index].opening==nil else {continue}
                remaining-=1
                // Read only the opening rows. Never resume a conversation just to label it.
                guard let result=try? await request(ws,"session.transcript",["session_id":id,"order":"oldest","limit":3,"inline_images":false]),
                      let messages=result["rows"] as? [Object] else {break}
                let first=messages.first{$0["role"] as? String=="user"}
                rows[index].opening=Conversation.clean(first?["text"]) ?? Conversation.clean(first?["content"])
            }
            return rows
        } catch {close();throw error}
    }
    func resume(_ id:String) async throws -> Transcript {
        close()
        timeout(35)
        defer {deadline?.cancel()}
        do {return try await attach(open(),stored:id)}
        catch {close();throw error}
    }
    func turn(_ text:String, update:(String)->Void) async throws {
        deltaCount = 0
        timeout(120)
        defer {deadline?.cancel()}
        do {
            let ws=try await open()
            if sessionID == nil { _=try await attach(ws,stored:selected) }
            guard !running else {throw GateError.unavailable}
            guard let sid = sessionID else { throw GateError.invalid }
            var params:Object = ["session_id":sid,"text":text]
            if authority { params["submission_id"] = UUID().uuidString.lowercased() }
            if let key=selected,openings[key]==nil,let summary=Conversation.clean(text) {openings[key]=summary}
            streaming=true
            defer {clearGrace();streaming=false}
            let id = try await rpc(ws,"prompt.submit",params)
            var answer = ""
            while true {
                let f = try await read(ws)
                if f["id"] as? Int == id && f["error"] != nil { throw GateError.invalid }
                guard f["method"] as? String == "event",let e = f["params"] as? Object,e["session_id"] as? String == sid else { continue }
                let payload = e["payload"] as? Object
                let fragment = payload?["text"] as? String ?? ""
                switch e["type"] as? String {
                case "message.delta":
                    guard !fragment.isEmpty else { continue }
                    clearGrace()
                    deltaCount += 1
                    answer += fragment
                    update(answer)
                    await Task.yield()
                case "message.complete":
                    guard payload?["error"] == nil || payload?["error"] is NSNull else { throw GateError.invalid }
                    guard !fragment.isEmpty || !answer.isEmpty else { throw GateError.invalid }
                    update(fragment.isEmpty ? answer : fragment)
                    return
                case "approval.request","clarify.request": throw GateError.cancelled
                case "error": throw GateError.invalid
                default: break
                }
            }
        } catch { close(); throw error }
    }
}
