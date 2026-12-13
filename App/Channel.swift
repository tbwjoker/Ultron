import Foundation

struct Channel: Sendable {
    let node: Int32
    func call(_ path:String, body:String="", bearer:String="", ticket:String="", stream:Int32=0) async throws -> Data {
        try await Task.detached(priority:.userInitiated) {
            let input:[String:Any]=["path":path,"body":body,"bearer":bearer,"ticket":ticket,"stream":stream,
                                     "relayPin":Site.current.relayPin ?? "","pin":Site.current.pin,"cert":stream==0 ? Site.current.cert : ""]
            let encoded=try JSONSerialization.data(withJSONObject:input)
            var ptr:UnsafeMutablePointer<CChar>?
            let code=ZhaoxiRequest(node,String(decoding:encoded,as:UTF8.self),&ptr)
            defer { free(ptr) }
            if code==401 { throw GateError.denied }
            guard code == (path=="/api/ws" ? 101:200),let ptr else { throw GateError.unavailable }
            return Data(bytes:ptr,count:strlen(ptr))
        }.value
    }
    static func verifyReady(_ operation:() async throws -> Bool) async throws -> Bool {
        for attempt in 0..<3 {
            do {return try await operation()}
            catch GateError.unavailable where attempt<2 {
                try await Task.sleep(for:.milliseconds(500*(attempt+1)))
            }
        }
        throw GateError.unavailable
    }
    func check() async throws -> Bool {
        try await Self.verifyReady {try await checkOnce()}
    }
    private func checkOnce() async throws -> Bool {
        let data=try await call("/api/status")
        guard let status=try JSONSerialization.jsonObject(with:data) as? [String:Any],
              status["auth_required"] as? Bool == true,
              let providers=status["auth_providers"],
              String(describing:providers).contains("self-hosted") else {throw GateError.denied}
        return status["_viaRelay"] as? Bool == true
    }
}

enum ChatSocket {
    #if SESSION_TEST
    case test(Fixture)
    #endif
    case tunnel(Channel,Int32)
    var running:Bool {
        return true
    }
    func close() {
        switch self {
        #if SESSION_TEST
        case .test:break
        #endif
        case .tunnel(_,let id): Task.detached {ZhaoxiEnd(id)}
        }
    }
    func send(_ body:String) async throws {
        switch self {
        #if SESSION_TEST
        case .test(let f):try f.send(body)
        #endif
        case .tunnel(let c,let id):_ = try await c.call("send",body:body,stream:id)
        }
    }
    func read() async throws -> Data {
        switch self {
        #if SESSION_TEST
        case .test(let f):return try f.read()
        #endif
        case .tunnel(let c,let id):return try await c.call("read",stream:id)
        }
    }
}
