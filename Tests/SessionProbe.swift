import Foundation

final class Fixture {
    typealias Object=[String:Any]
    var queue=[Object]()
    var sent=[String]()
    var drop=false
    var broken=false
    var opens=0
    var emptyProjection=false
    var onlyLive=false
    var overlap=false
    var archived=false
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
            if canonical && params["scope"] as? String=="live" {
                precondition(params["picker"] as? Bool==true && params["limit"] as? Int==100)
                var live=[Object]()
                if onlyLive || overlap {
                    live=[["id":"current","message_count":10,"last_active_at":90000.0,"preview":"当前会话"],
                          ["id":"private","hidden":true],["id":"trash","archived":true]]
                }
                if overlap {live.append(["id":"stored1","preview":"新摘要","message_count":8,"last_active_at":86401.0])}
                result=["sessions":live]
                break
            }
            precondition(!canonical || params["scope"] as? String=="stored")
            if onlyLive {result=["sessions":[Object]()];break}
            result=["sessions":[["id":"stored1","title":"未命名对话","message_count":6,"started_at":86400.0],["id":"hidden","hidden":true],["id":"stored1"]]]
        case "session.transcript":
            precondition(canonical && params["session_id"] as? String=="stored1")
            result=["session_id":"stored1","rows":[["role":"user","text":"整理明天的安排"]]]
        case "session.create":
            result=["session_id":"live1","stored_session_id":"stored1","messages":[]]
        case "session.resume":
            if params["session_id"] as? String != "stored1" {queue.append(["id":id,"error":["code":404]]);return}
            precondition(canonical ? params["display_projection"] as? Bool==true : params["inline_images"] as? Bool==false)
            result=["session_id":"live2","stored_session_id":"stored1","messages":[["role":"user","text":"你好"],["role":"tool","text":"不可见"],["role":"assistant","content":[["type":"text","text":"收到"],["type":"thinking","text":"内部"]]]]]
            if canonical {result["display_messages"]=result["messages"];result["messages"]=[]}
            if emptyProjection {result["display_messages"]=[];result["message_count"]=1}
        case "session.archive","session.mutate":
            precondition(params["session_id"] as? String=="stored1")
            if canonical {
                precondition(method=="session.mutate" && params["expected_revision"] as? Int==7 && params["operation"] as? String=="archive")
                archived=(params["payload"] as! [String:Bool])["archived"]!
            } else {archived=params["archived"] as! Bool}
            result=["operation":"archive","session_id":"stored1","archived":archived,"revision":8]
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
            g.fixtureRead={path in
                if path=="/api/ultron-trash" {return ["sessions":[["id":"stored1","archived":f.archived,"message_count":2]]]}
                precondition(path=="/api/sessions/stored1/mutation-snapshot")
                return ["exists":true,"session_id":"stored1","runtime_revision":7]
            }
            if canonical {
                f.emptyProjection=true
                let recovered=try await g.resume("stored1")
                precondition(recovered.lines.first?.text=="整理明天的安排")
            }
            try await g.setArchived("stored1",true)
            let trash=try await g.list(archived:true)
            precondition(g.selected==nil && trash.count==1)
            try await g.setArchived("stored1",false)
            let restored=try await g.list(archived:true)
            precondition(restored.isEmpty && !f.archived)
            print("PASS archive, clear selected, restore",canonical)
            try g.newChat()
            precondition(g.selected==nil)
            print("PASS live socket reuse, broken socket recovery, list, restore, stream, disconnect without resubmission, missing history, new chat. canonical =",canonical)
        }
        let picker=Gateway(tail:Tailnet())
        let sample=Fixture(true)
        picker.fixture=sample.open
        sample.onlyLive=true
        let current=try await picker.list()
        precondition(current.map(\.id)==["current"] && current[0].count==10 && !current[0].isEmpty)
        sample.onlyLive=false;sample.overlap=true
        let merged=try await picker.list()
        precondition(merged.map(\.id)==["current","stored1"] && merged[1].count==8)
        precondition(!sample.sent.contains("session.resume") && !sample.sent.contains("session.mutate"))
        print("PASS empty stored + live only, overlapping IDs, ordering, hidden and archived excluded")
        let empty=try Conversation.list(["sessions":[["id":"zero","message_count":0],["id":"unknown"],["id":"content","message_count":0,"preview":"text"]]])
        precondition(empty.map(\.isEmpty)==[true,false,false])
        let nodes=TailStatus(BackendState:"Running",AuthURL:nil,Peer:["one":.init(ID:"vps",TailscaleIPs:["100.70.1.2"])],SelfNode:nil)
        let pin=TailStatus.fingerprint("vps")
        precondition(!Tailnet.ready(nodes,origin:pin,relay:"missing",attempt:0))
        precondition(Tailnet.ready(nodes,origin:pin,relay:"missing",attempt:6))
        var tries=0
        let ok=try await Channel.verifyReady {tries+=1;if tries<3 {throw GateError.unavailable};return true}
        precondition(ok && tries==3)
        tries=0
        do {_=try await Channel.verifyReady {tries+=1;throw GateError.denied};fatalError()} catch GateError.denied {}
        precondition(tries==1)
        print("PASS empty classification, missing projection, delayed peers, 3rd status, no auth retry")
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
