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
    private let http: URLSession
    let tail: Tailnet
    private var usePrivate:Bool { UserDefaults.standard.bool(forKey:"privateChat") }
    private var socket: ChatSocket?
    private var sessionID: String?
    private var authority = false
    private var count = 0
    private(set) var deltaCount = 0
    private var memory: Credentials?
    private var deadline: Task<Void,Never>?
    init(tail:Tailnet) {
        self.tail=tail
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForRequest = 20
        http = URLSession(configuration:c,delegate:NoRedirect(),delegateQueue:nil)
    }
    private func post(_ path:String, _ body:[String:String], bearer:String? = nil) async throws -> Data {
        if usePrivate {
            let c=try await tail.channel()
            let json=String(decoding:try JSONEncoder().encode(body),as:UTF8.self)
            return try await c.call(path,body:json,bearer:bearer ?? "")
        }
        var r = URLRequest(url:URL(string:Self.root+path)!)
        r.httpMethod = "POST"
        r.httpBody = try JSONEncoder().encode(body)
        r.setValue("application/json",forHTTPHeaderField:"Content-Type")
        if let bearer { r.setValue("Bearer "+bearer,forHTTPHeaderField:"Authorization") }
        let (b,response) = try await http.data(for:r)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 401 { throw GateError.denied }
        guard status == 200 else { throw GateError.unavailable }
        return b
    }
    private func store(_ data:Data) throws {
        let v = try JSONDecoder().decode(Credentials.self,from:data)
        guard v.provider == "self-hosted", !v.access_token.isEmpty, !v.refresh_token.isEmpty else { throw GateError.invalid }
        try Vault.save(v)
        memory = v
    }
    func login() async throws {
        let login = Login()
        let verifier = PKCE.random()
        let code = try await login.authorize(verifier:verifier)
        try store(await post("/auth/native/token",["code":code,"code_verifier":verifier]))
    }
    func forget() -> Bool {
        close()
        memory = nil
        return Vault.remove()
    }
    func close() {
        deadline?.cancel()
        socket?.close()
        socket = nil
        sessionID = nil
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
    private func connect() async throws -> ChatSocket {
        if let socket, socket.running, sessionID != nil { return socket }
        guard let v = memory ?? Vault.read() else { throw GateError.denied }
        if v.expires_at < Date().timeIntervalSince1970+60 {
            try store(await post("/auth/native/refresh",["provider":"self-hosted","refresh_token":v.refresh_token]))
        }
        let token = (memory ?? v).access_token
        let data = try await post("/api/auth/ws-ticket",[:],bearer:token)
        guard let ticket = (try JSONSerialization.jsonObject(with:data) as? Object)?["ticket"] as? String, !ticket.isEmpty else { throw GateError.invalid }
        let ws:ChatSocket
        if usePrivate {
            let c=try await tail.channel()
            let reply=try await c.call("/api/ws",bearer:token,ticket:ticket)
            guard let id=Int32(String(decoding:reply,as:UTF8.self)),id>0 else {throw GateError.invalid}
            ws = .tunnel(c,id)
        } else {
            var url = URLComponents(string:Self.root + "/api/ws")!
            url.scheme = "wss"
            url.queryItems = [.init(name:"ticket",value:ticket)]
            var req = URLRequest(url:url.url!)
            req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
            let task = http.webSocketTask(with:req)
            task.resume()
            ws = .web(task)
        }
        socket = ws
        while true {
            let f = try await read(ws)
            guard let event = f["params"] as? Object, event["type"] as? String == "gateway.ready" else { continue }
            authority = (event["payload"] as? Object)?["session_authority"] as? Bool == true
            break
        }
        let id = try await rpc(ws,"session.create",authority ? ["source":"gui"] : ["cols":96,"source":"desktop"])
        while true {
            let f = try await read(ws)
            if f["id"] as? Int != id { continue }
            guard let sid = (f["result"] as? Object)?["session_id"] as? String,!sid.isEmpty else { throw GateError.invalid }
            sessionID = sid
            return ws
        }
    }
    func turn(_ text:String, update:(String)->Void) async throws {
        deltaCount = 0
        deadline = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(120)) } catch { return }
            self?.close()
        }
        defer { deadline?.cancel() }
        do {
            let ws = try await connect()
            guard let sid = sessionID else { throw GateError.invalid }
            var params:Object = ["session_id":sid,"text":text]
            if authority { params["submission_id"] = UUID().uuidString.lowercased() }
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
