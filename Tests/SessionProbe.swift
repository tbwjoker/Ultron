import Foundation

final class Fixture {
    typealias Object=[String:Any]
    var queue=[Object]()
    var sent=[String]()
    var drop=false
    var broken=false
    var opens=0
    let canonical:Bool
    init(_ canonical:Bool){self.canonical=canonical}
    func open()->ChatSocket {
        opens+=1
        queue=[["params":["type":"gateway.ready","payload":["session_authority":canonical]]]]
        return .test(self)
    }
    func send(_ body:String) throws {
        let frame=try JSONSerialization.jsonObject(with:Data(body.utf8)) as! Object
        let params=frame["params"] as! Object
        let method=frame["method"] as! String
        sent.append(method)
        let id=frame["id"] as! Int
        var result:Object=[:]
        switch method {
        case "session.list":
            if broken {throw GateError.unavailable}
            precondition(!canonical || params["scope"] as? String=="stored")
            result=["sessions":[["id":"stored1","title":"未命名对话","message_count":6,"started_at":86400.0],["id":"hidden","hidden":true],["id":"stored1"]]]
        case "session.transcript":
            precondition(canonical && params["session_id"] as? String=="stored1")
            result=["rows":[["role":"user","text":"整理明天的安排"]]]
        case "session.create":
            result=["session_id":"live1","stored_session_id":"stored1","messages":[]]
        case "session.resume":
            if params["session_id"] as? String != "stored1" {queue.append(["id":id,"error":["code":404]]);return}
            precondition(canonical ? params["display_projection"] as? Bool==true : params["inline_images"] as? Bool==false)
            result=["session_id":"live2","stored_session_id":"stored1","messages":[["role":"user","text":"你好"],["role":"tool","text":"不可见"],["role":"assistant","content":[["type":"text","text":"收到"],["type":"thinking","text":"内部"]]]]]
            if canonical {result["display_messages"]=result["messages"];result["messages"]=[]}
        case "prompt.submit":
            let sid=params["session_id"] as! String
            precondition(sid==(sent.contains("session.resume") ? "live2":"live1"))
            precondition(!canonical || params["submission_id"] != nil)
            if drop {throw GateError.unavailable}
            for (kind,text) in [("delta","收"),("delta","到"),("complete","收到")] {
                queue.append(["method":"event","params":["session_id":sid,"type":"message."+kind,"payload":["text":text]]])
            }
            return
        default: fatalError("unexpected method")
        }
        queue.append(["id":id,"result":result])
    }
    func read() throws -> Data {
        guard !queue.isEmpty else {throw GateError.invalid}
        return try JSONSerialization.data(withJSONObject:queue.removeFirst())
    }
}
@main struct SessionProbe {
    @MainActor static func main() async throws {
        for canonical in [false,true] {
            let f=Fixture(canonical)
            let g=Gateway(tail:Tailnet())
            g.fixture=f.open
            let list=try await g.list()
            precondition(list.count==1 && list[0].id=="stored1")
            precondition(list[0].count==6 && list[0].date != nil && list[0].label != "未命名对话")
            if canonical {precondition(list[0].matches("明天"))}
            precondition(!f.sent.contains("session.resume"))
            var output=""
            try await g.turn("你好"){output=$0}
            precondition(g.deltaCount==2 && output=="收到")
            let alive=await g.stillConnected()
            precondition(alive && f.opens==1 && f.sent.last=="session.list")
            f.broken=true
            let offline=await g.stillConnected()
            precondition(!offline)
            f.broken=false
            precondition(g.selected=="stored1")
            let snapshot=try await g.resume(g.selected!)
            precondition(f.opens==2)
            precondition(snapshot.lines.map(\.text)==["你好","收到"])
            f.drop=true
            do {try await g.turn("续聊"){_ in};fatalError("expected dropped connection")} catch GateError.unavailable {}
            f.drop=false
            _=try await g.resume(g.selected!)
            do {_=try await g.resume("missing");fatalError("unexpected resume")} catch GateError.invalid {}
            precondition(g.selected=="stored1" && f.sent.filter{$0=="prompt.submit"}.count==2 && f.sent.filter{$0=="session.create"}.count==1)
            try g.newChat()
            precondition(g.selected==nil)
            print("PASS live socket reuse, broken socket recovery, list, restore, stream, disconnect without resubmission, missing history, new chat. canonical =",canonical)
        }
        let rows=try Conversation.list(["sessions":[["id":"111abc","title":""],["id":"222def","preview":"你好"],["id":"333ghi","title":"周末旅行","preview":"海边散步"]]])
        precondition(Set(rows.map(\.label)).count==3 && rows[2].matches("海边") && rows[2].detail=="海边散步")
        print("PASS distinct missing titles, preview search, no attachment during listing")
        let md=MarkdownPart.parse("hello\n```swift\nlet a = 3\n```\n|A|B|\n|---|:---:|\n|1|2|")
        precondition(md == [.paragraph("hello"),.code("swift","let a = 3"),.table([["A","B"],["1","2"]])])
        let old=try JSONDecoder().decode(Credentials.self,from:Data(#"{"access_token":"x","refresh_token":"y","provider":"self-hosted","expires_at":123}"#.utf8))
        precondition(old.lastSession==nil)
        print("PASS markdown table, code and prior keychain format")
    }
}
