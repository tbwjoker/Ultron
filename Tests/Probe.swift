import Foundation

@main struct Probe {
    static func main() async throws {
        #if targetEnvironment(simulator)
        print("iOS Simulator")
        #elseif os(macOS)
        print("macOS")
        #endif
        precondition(NetworkProbe.embedded())
        precondition(PKCE.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        precondition(PKCE.readCode("GET /callback?code=z&state=x HTTP/1.1",state:"x") == "z")
        for q in ["state=y","state=x&state=x","state=x&code=t"] {
            precondition(PKCE.readCode("GET /callback?code=z&"+q+" HTTP/1.1",state:"x") == nil)
        }
        print("PASS offline init and PKCE")
        let args = CommandLine.arguments
        let a = tailscale_new(), b = tailscale_new()
        defer { _ = tailscale_close(a) }
        for n in [a,b] {
            let dir = args[2]+"/node-"+String(n)
            try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
            precondition(ZhaoxiQuiet(n)==0 && tailscale_set_dir(n,dir)==0 && tailscale_set_control_url(n,args[1])==0 && tailscale_start(n)==0)
            var ok=false
            for _ in 0..<75 {
                let state=try TailStatus.read(n)
                if let u=state.AuthURL, u.hasPrefix(args[1]+"/auth/"), let url=URL(string:u) {
                    precondition(TailStatus.approved(u)==nil)
                    let (_,response) = try await URLSession.shared.data(from:url)
                    precondition((response as? HTTPURLResponse)?.statusCode==204)
                    ok=true
                    break
                }
                try await Task.sleep(for:.milliseconds(150))
            }
            precondition(ok && tailscale_up(n)==0)
            print("PASS synthetic browser approval to node online")
        }
        precondition(TailStatus.approved("https://login.tailscale.com/a/sample") != nil)
        for url in ["http://login.tailscale.com/a/sample","https://login.tailscale.com.example.org/a/x","https://example.org/a/x","https://login.tailscale.com/other"] {
            precondition(TailStatus.approved(url)==nil)
        }
        let identity = try TailStatus.read(a).SelfNode!.ID!
        let peer = try TailStatus.read(b)
        precondition(peer.address(for:"wrong")==nil)
        guard let addr = peer.address(for:TailStatus.fingerprint(identity)) else {throw GateError.invalid}
        let response = ZhaoxiPing(b,addr)
        print("response type",response)
        precondition(response>=0)
        precondition(ZhaoxiPing(b,"127.0.0.1")<0)
        print("PASS private peer fingerprint, login host, DISCO ping")
        var listener:tailscale_listener = 0
        precondition(tailscale_listen(a,"tcp",":8081",&listener)==0)
        let ln = listener, nonce = UUID().uuidString
        let expected = "HTTP/1.1 200 OK\r\nContent-Length: 36\r\nConnection: close\r\n\r\n"+nonce
        let finished=DispatchSemaphore(value:0)
        DispatchQueue.global().async {
            defer {finished.signal()}
            var fd:tailscale_conn = 0
            guard tailscale_accept(ln,&fd)==0 else { return }
            defer { close(fd) }
            var buf = [UInt8](repeating:0,count:4096)
            guard read(fd,&buf,4096)>0 else { return }
            precondition(expected.withCString { write(fd,$0,expected.utf8.count) } == expected.utf8.count)
            // Keep the socketpair alive until the client has verified the entire response.
            precondition(read(fd,&buf,1)==1 && buf[0]==1)
        }
        for bad in ["127.0.0.1","100."+"63.255.255","100."+"128.0.0","example.com","100.64.0.1\0evil"] {
            precondition((try? PrivateSession(node:b,peer:bad,port:8081)) == nil)
        }
        let session = try PrivateSession(node:b,peer:addr,port:8081)
        try session.withConnection { fd in
            let request = "GET / HTTP/1.0\r\n\r\n"
            precondition(request.withCString { write(fd,$0,request.utf8.count) } == request.utf8.count)
            var reply = Data()
            var buf = [UInt8](repeating:0,count:4096)
            while reply.count < expected.utf8.count {
                let n = read(fd,&buf,4096)
                if n <= 0 { break }
                reply.append(contentsOf:buf.prefix(n))
            }
            precondition(reply == Data(expected.utf8),"unexpected reply length: \(reply.count)")
            var ack:UInt8=1
            precondition(write(fd,&ack,1)==1)
            precondition(finished.wait(timeout:.now()+5) == .success)
        }
        print("PASS Swift direct tsnet dial, HTTP nonce and peer limits")
        precondition(tailscale_close(b)==0)
        do { try session.withConnection { _ in throw GateError.invalid } }
        catch GateError.unavailable { print("PASS closed node refused same endpoint"); return }
        throw GateError.invalid
    }
}
