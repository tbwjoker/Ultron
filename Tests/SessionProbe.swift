import Foundation
import CoreGraphics

final class Fixture {
    typealias Object=[String:Any]
    private let lock = NSLock()
    private var _queue=[Object]()
    var queue:[Object] {
        get { lock.withLock { _queue } }
        set { lock.withLock { _queue = newValue } }
    }
    var sent=[String]()
    var drop=false
    var broken=false
    var isAlive=true
    var closes=0
    var failListOnce=false
    var onFailListOnce:(()->Void)?=nil
    var failAttachOnce=false
    var runningOnResume=false
    var opens=0
    var dialStreamID:Int32=0
    var emptyProjection=false
    var onlyLive=false
    var overlap=false
    var archived=false
    var waitForQueue=false
    var rejectCapabilities=false
    var capabilityCalls=0
    private var _approvalReceivedParams=[Object]()
    var approvalReceivedParams:[Object] { lock.withLock { _approvalReceivedParams } }
    private var _clientReplies=[Object]()
    var clientReplies:[Object] { lock.withLock { _clientReplies } }
    var scriptedEvents:[(String,Object)]?=nil
    var scriptedFrames:[Object]?=nil
    var openRequestsOnResume:[Object]?=nil
    var promptsOnResume:[Object]?=nil
    var onClientReply:((Object)->Void)?=nil
    var promptReplies=[(String,Object)]()
    var routineCalls=[(String,Object)]()
    var routineError:String?=nil
    var cronJobsResponse:[Object]?=nil
    var cronAddResponse:Object?=nil
    var inboxListResponse:Object?=nil
    let canonical:Bool
    init(_ canonical:Bool){self.canonical=canonical}
    func enqueue(_ frame:Object) {
        lock.withLock { _queue.append(frame) }
    }
    func open()->ChatSocket {
        opens+=1
        isAlive=true
        queue=[["params":["type":"gateway.ready","payload":["session_authority":canonical]]]]
        return .test(self)
    }
    func onClose() {
        closes+=1
        isAlive=false
    }
    func send(_ body:String) throws {
        let frame=try JSONSerialization.jsonObject(with:Data(body.utf8)) as! Object
        if frame["method"] == nil, frame["id"] is String {
            lock.withLock { _clientReplies.append(frame) }
            onClientReply?(frame)
            return
        }
        let params=frame["params"] as! Object
        let method=frame["method"] as! String
        sent.append(method)
        let id=frame["id"] as! Int
        var result:Object=[:]
        switch method {
        case "client.capabilities":
            capabilityCalls+=1
            precondition(params["server_requests"] as? Bool == true)
            if rejectCapabilities {
                enqueue(["id":id,"error":["code":-32601,"message":"method not found"]])
                return
            }
            result=["ok":true]
        case "approval.respond","clarify.respond":
            promptReplies.append((method,params))
            enqueue(["id":id,"result":["status":"resolved"]])
            enqueue(["method":"event","params":["session_id":params["session_id"] as! String,"type":"message.complete","payload":["text":"处理完成"]]])
            return
        case "approval.received":
            lock.withLock { _approvalReceivedParams.append(params) }
            result=["ok":true]
        case "session.list":
            if failListOnce {failListOnce=false;onFailListOnce?();onFailListOnce=nil;throw GateError.unavailable}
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
            if failAttachOnce {failAttachOnce=false;throw GateError.unavailable}
            result=["session_id":"live1","stored_session_id":"stored1","messages":[]]
        case "session.resume":
            if failAttachOnce {failAttachOnce=false;throw GateError.unavailable}
            if params["session_id"] as? String != "stored1" {enqueue(["id":id,"error":["code":404]]);return}
            precondition(canonical ? params["display_projection"] as? Bool==true : params["inline_images"] as? Bool==false)
            result=["session_id":"live2","stored_session_id":"stored1","messages":[["role":"user","text":"你好"],["role":"tool","text":"不可见"],["role":"assistant","content":[["type":"text","text":"收到"],["type":"thinking","text":"内部"]]]]]
            if runningOnResume {result["running"]=true}
            if let prompts = promptsOnResume {result["prompts"]=prompts}
            if let openReqs = openRequestsOnResume {result["open_requests"]=openReqs}
            if canonical {result["display_messages"]=result["messages"];result["messages"]=[]}
            if emptyProjection {result["display_messages"]=[];result["message_count"]=1}
        case "session.mutate" where params["operation"] as? String=="delete":
            precondition(canonical && params["session_id"] as? String=="stored1" && params["expected_revision"] as? Int==7
                && params["expected_generation"] as? Int==3 && (params["payload"] as? [String:Any])?.isEmpty==true)
            result=["operation":"delete","session_id":"stored1","revision":8]
        case "session.active_list":
            precondition(!canonical)
            result=["sessions":[["id":"live9","session_key":"stored1"],["id":"other","session_key":"stored2"]]]
        case "session.close":
            precondition(!canonical && params["session_id"] as? String=="live9")
            result=["closed":true]
        case "session.delete":
            precondition(!canonical && sent.contains("session.close"))
            result=["deleted":params["session_id"] as! String]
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
            if let frames=scriptedFrames {
                for rawFrame in frames {
                    var patched=rawFrame
                    if var p=patched["params"] as? Object, p["session_id"] as? String=="$SID" {
                        p["session_id"]=sid
                        patched["params"]=p
                    }
                    enqueue(patched)
                }
                scriptedFrames=nil
                return
            }
            if let events=scriptedEvents {
                for (kind,payload) in events {
                    enqueue(["method":"event","params":["session_id":sid,"type":kind,"payload":payload]])
                }
                scriptedEvents=nil
                return
            }
            for (kind,text) in [("delta","收"),("delta","到"),("complete","收到")] {
                enqueue(["method":"event","params":["session_id":sid,"type":"message."+kind,"payload":["text":text]]])
            }
            return
        case "cron.manage":
            routineCalls.append((method,params))
            if let err=routineError {
                result=["success":false,"error":err]
                break
            }
            switch params["action"] as? String {
            case "list":
                result=["success":true,"jobs":cronJobsResponse ?? [Object]()]
            case "pause","resume","remove":
                result=["success":true]
            case "add":
                result=cronAddResponse ?? ["success":true,"job_id":"job-added-1","next_run_at":"2026-12-15T09:00:00+08:00"]
            default:
                fatalError("unexpected cron.manage action")
            }
        case "inbox.list":
            routineCalls.append((method,params))
            if let err=routineError {
                result=["success":false,"error":err]
                break
            }
            result=inboxListResponse ?? ["items":[Object](),"unread_count":0]
        case "inbox.read":
            routineCalls.append((method,params))
            if let err=routineError {
                result=["success":false,"error":err]
                break
            }
            result=["success":true]
        default: fatalError("unexpected method")
        }
        enqueue(["id":id,"result":result])
    }
    func read() throws -> Data {
        let next:Object?=lock.withLock { _queue.isEmpty ? nil : _queue.removeFirst() }
        guard let next else {throw GateError.invalid}
        return try JSONSerialization.data(withJSONObject:next)
    }
}
@main struct SessionProbe {
    @MainActor static func main() async throws {
        for canonical in [false,true] {
            let f=Fixture(canonical)
            let g=Gateway()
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
                return ["exists":true,"session_id":"stored1","runtime_revision":7,"runtime_generation":3]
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
            try await g.deleteSession("stored1")
            precondition(f.sent.filter{$0=="session.mutate"}.count==(canonical ? 3:0))
            precondition(f.sent.contains("session.delete") != canonical && f.sent.contains("session.close") != canonical)
            print("PASS permanent delete",canonical)
            try g.newChat()
            precondition(g.selected==nil)
            print("PASS live socket reuse, broken socket recovery, list, restore, stream, disconnect without resubmission, missing history, new chat. canonical =",canonical)
        }
        let picker=Gateway()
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
        print("PASS empty classification")
        let rows=try Conversation.list(["sessions":[["id":"111abc","title":""],["id":"222def","preview":"你好"],["id":"333ghi","title":"周末旅行","preview":"海边散步"]]])
        precondition(Set(rows.map(\.label)).count==3 && rows[2].matches("海边") && rows[2].detail=="海边散步")
        print("PASS distinct missing titles, preview search, no attachment during listing")
        let md=MarkdownPart.parse("hello\n```swift\nlet a = 3\n```\n|A|B|\n|---|:---:|\n|1|2|")
        precondition(md == [.paragraph("hello"),.code("swift","let a = 3"),.table([["A","B"],["1","2"]])])
        let old=try JSONDecoder().decode(Credentials.self,from:Data(#"{"access_token":"x","refresh_token":"y","provider":"self-hosted","expires_at":123}"#.utf8))
        precondition(old.lastSession==nil)
        print("PASS markdown table, code and prior keychain format")
precondition(ReplyBubbles.split("第一段\n\n清单：\n\n- a\n\n- b\n\n```\nx\n\ny\n```\n\n尾") == ["第一段","清单：\n\n- a\n\n- b","```\nx\n\ny\n```","尾"])
precondition(ReplyBubbles.completed("一\n\n二还在写") == "一" && ReplyBubbles.completed("只有半段") == "" && ReplyBubbles.completed("```\na\n\nb") == "")
precondition(ReplyBubbles.split("上\n\n---\n\n下") == ["上","下"])
print("PASS reply bubbles")

        // Activity lineage & thinking redaction tests
        let lineageGateway=Gateway()
        let lineageFixture=Fixture(true)
        lineageGateway.fixture=lineageFixture.open

        // 1. Plain turn without server tool/progress events must not emit any fabricated ActivityStep
        var plainOutput=""
        var plainSteps=[ActivityStep]()
        var plainApproval:ApprovalNotice?=nil
        try await lineageGateway.turn(
            "普通提问",
            update:{ plainOutput=$0 },
            onActivity:{ plainSteps.append($0) },
            onApproval:{ plainApproval=$0 }
        )
        precondition(plainOutput=="收到" && plainSteps.isEmpty && plainApproval==nil)
        let plainLine=Line(mine:true,text:"兼容检查")
        precondition(plainLine.steps.isEmpty)

        // 2. Streaming turn with real tool.start -> tool.result -> thinking (filtered!) -> tool.error -> message.delta -> message.complete
        lineageFixture.scriptedEvents=[
            ("tool.start",[
                "call_id":"call-1",
                "tool":"calendar.list",
                "label":"读取今日日程",
                "summary":"获取今天安排",
                "arguments":["Authorization":"Bearer secret-arg-token-12345","raw":"never-expose"]
            ]),
            ("thinking",["text":"内部推理绝不可泄露","title":"thinking"]),
            ("thinking.delta",["text":"chain of thought secret"]),
            ("reasoning.delta",["text":"internal reasoning secret"]),
            ("status",["phase":"thinking","status":"正在深度推理","summary":"secret thought"]),
            ("tool.result",[
                "call_id":"call-1",
                "tool":"calendar.list",
                "error":false,
                "summary":"找到 2 场日程"
            ]),
            ("tool.start",["tool":"weather.lookup","detail":"查询东京天气"]),
            ("tool.error",["tool":"weather.lookup","error":"上游鉴权失败 Bearer super_secret_token_999"]),
            ("status",["status":"整理结果中"]),
            ("message.delta",["text":"今天有 "]),
            ("message.delta",["text":"2 场日程。"]),
            ("message.complete",["text":"今天有 2 场日程。"])
        ]
        var streamOutput=""
        var capturedSteps=[ActivityStep]()
        var streamApproval:ApprovalNotice?=nil
        try await lineageGateway.turn(
            "看看今天日程",
            update:{ streamOutput=$0 },
            onActivity:{ capturedSteps.append($0) },
            onApproval:{ streamApproval=$0 }
        )
        precondition(streamOutput=="今天有 2 场日程。" && lineageGateway.deltaCount==2 && streamApproval==nil)
        precondition(capturedSteps.count==5)
        precondition(capturedSteps[0].id=="call-1" && capturedSteps[0].title=="读取今日日程" && capturedSteps[0].detail=="获取今天安排" && capturedSteps[0].state == .running)
        precondition(capturedSteps[1].id=="call-1" && capturedSteps[1].title=="读取今日日程" && capturedSteps[1].detail=="找到 2 场日程" && capturedSteps[1].state == .done)
        precondition(capturedSteps[2].title=="weather.lookup" && capturedSteps[2].detail=="查询东京天气" && capturedSteps[2].state == .running)
        precondition(capturedSteps[3].id==capturedSteps[2].id && capturedSteps[3].title=="weather.lookup" && capturedSteps[3].state == .failed)
        precondition((capturedSteps[3].detail ?? "").contains("[已隐藏]") && !(capturedSteps[3].detail ?? "").contains("super_secret_token_999"))
        precondition(capturedSteps[4].title=="整理结果中" && capturedSteps[4].state == .running)
        let combinedActivityText=capturedSteps.map { $0.title + " " + ($0.detail ?? "") }.joined(separator:"\n")
        for forbidden in ["内部推理","chain of thought","internal reasoning","secret thought","secret-arg-token","never-expose","thinking","reasoning"] {
            precondition(!combinedActivityText.localizedCaseInsensitiveContains(forbidden), "leaked forbidden text: \(forbidden)")
        }
        let assistantLine=Line(mine:false,text:streamOutput,steps:capturedSteps)
        precondition(assistantLine.steps.count==5)
        print("PASS activity lineage stream, thinking/reasoning exclusion, secret redaction")

        // 3. approval.request emits structured ApprovalNotice and still throws GateError.cancelled
        let approvalGateway=Gateway()
        let approvalFixture=Fixture(true)
        approvalGateway.fixture=approvalFixture.open
        let longPrompt=String(repeating:"请确认执行高风险动作",count:40)
        approvalFixture.scriptedEvents=[
            ("approval.request",[
                "title":"   ",
                "action":"重启远端守护进程",
                "tool":"shell.exec",
                "summary":longPrompt + " Bearer top_secret_jwt_999",
                "arguments":["cmd":"rm -rf /never-show"]
            ])
        ]
        var capturedApproval:ApprovalNotice?=nil
        do {
            try await approvalGateway.turn(
                "帮我重启服务",
                update:{ _ in },
                onApproval:{ capturedApproval=$0 }
            )
            fatalError("expected GateError.cancelled for approval.request")
        } catch GateError.cancelled {
            guard let notice=capturedApproval else { fatalError("expected ApprovalNotice callback") }
            precondition(notice.kind == .approval)
            precondition(notice.title=="重启远端守护进程")
            guard let detail=notice.detail else { fatalError("expected sanitized approval detail") }
            precondition(detail.count <= 240 && !detail.contains("top_secret_jwt_999") && !detail.contains("never-show"))
        }

        // 4. clarify.request emits ApprovalNotice(.clarify) with length <= 240 and still throws GateError.cancelled
        let clarifyGateway=Gateway()
        let clarifyFixture=Fixture(true)
        clarifyGateway.fixture=clarifyFixture.open
        clarifyFixture.scriptedEvents=[
            ("clarify.request",[
                "title":"",
                "prompt":String(repeating:"请问你希望安排在上午还是下午？",count:30)
            ])
        ]
        var capturedClarify:ApprovalNotice?=nil
        do {
            try await clarifyGateway.turn(
                "安排明天会议",
                update:{ _ in },
                onApproval:{ capturedClarify=$0 }
            )
            fatalError("expected GateError.cancelled for clarify.request")
        } catch GateError.cancelled {
            guard let notice=capturedClarify else { fatalError("expected clarify ApprovalNotice") }
            precondition(notice.kind == .clarify)
            precondition(!notice.title.isEmpty && notice.title.count <= 240 && notice.detail==nil)
        }
        print("PASS approval.request and clarify.request structured notice + GateError.cancelled contract")

        // 4a. Old backend returning error on client.capabilities is ignored and capabilities sent once per connection
        let legacyCapGW = Gateway()
        let legacyCapFix = Fixture(true)
        legacyCapFix.rejectCapabilities = true
        legacyCapGW.fixture = legacyCapFix.open
        var legacyOut = ""
        try await legacyCapGW.turn("老后端握手") { legacyOut = $0 }
        precondition(legacyOut == "收到" && legacyCapFix.capabilityCalls == 1)
        try await legacyCapGW.turn("同连接第二回合") { legacyOut = $0 }
        precondition(legacyOut == "收到" && legacyCapFix.capabilityCalls == 1)

        // 4b. Interactive srq approval -> approval.received -> reply frame format (no redacted command echoed) -> turn completes
        let srqGW = Gateway()
        let srqFix = Fixture(true)
        srqFix.waitForQueue = true
        srqGW.fixture = srqFix.open
        srqFix.scriptedFrames = [
            [
                "jsonrpc": "2.0",
                "id": "srq-appr-0001",
                "method": "approval",
                "params": [
                    "session_id": "$SID",
                    "request_id": "req-appr-1",
                    "command": "curl -H 'Authorization: Bearer secret_approval_token_888' https://example.com",
                    "description": "检查远端服务状态",
                    "choices": ["once", "session", "always", "deny"],
                    "kind": "command",
                    "risk": "high",
                    "tool_name": "terminal"
                ]
            ]
        ]
        srqFix.onClientReply = { reply in
            if reply["id"] as? String == "srq-appr-0001" {
                srqFix.enqueue(["method": "event", "params": ["session_id": "live1", "type": "message.delta", "payload": ["text": "命令执行"]]])
                srqFix.enqueue(["method": "event", "params": ["session_id": "live1", "type": "message.complete", "payload": ["text": "命令执行完成"]]])
            }
        }
        var srqOutput = ""
        var receivedApprovalReq: ApprovalRequest? = nil
        try await srqGW.turn(
            "帮我检查远端状态",
            update: { srqOutput = $0 },
            onServerRequest: { req in
                guard case .approval(let approval) = req else { fatalError("expected approval request") }
                receivedApprovalReq = approval
                precondition(srqGW.hasPendingServerRequests)
                Task { @MainActor in
                    await srqGW.notifyApprovalReceived(approval)
                    try? await srqGW.respondToApproval(approval, choice: .once)
                }
            }
        )
        guard let approvedReq = receivedApprovalReq else { fatalError("expected srq approval callback") }
        precondition(approvedReq.id == "srq-appr-0001" && approvedReq.requestID == "req-appr-1")
        precondition(approvedReq.choices == [.once, .session, .always, .deny])
        precondition(approvedReq.risk == "high" && approvedReq.toolName == "terminal")
        precondition((approvedReq.command ?? "").contains("[已隐藏]") && !(approvedReq.command ?? "").contains("secret_approval_token_888"))
        precondition(srqOutput == "命令执行完成" && !srqGW.hasPendingServerRequests && srqFix.capabilityCalls == 1)
        precondition(srqFix.approvalReceivedParams.count == 1)
        precondition(srqFix.approvalReceivedParams[0]["session_id"] as? String == "live1")
        precondition(srqFix.approvalReceivedParams[0]["request_id"] as? String == "req-appr-1")
        precondition(srqFix.clientReplies.count == 1)
        let apprReply = srqFix.clientReplies[0]
        precondition(apprReply["jsonrpc"] as? String == "2.0" && apprReply["id"] as? String == "srq-appr-0001")
        let apprResult = apprReply["result"] as? [String: Any]
        precondition(apprResult?["choice"] as? String == "once" && apprResult?["command"] == nil && apprResult?["reason"] == nil)

        // 4c. Access denial with reason + Clarify submit (with null for skipped qid) & cancel (without answers key)
        srqFix.scriptedFrames = [
            [
                "jsonrpc": "2.0",
                "id": "srq-access-0002",
                "method": "approval",
                "params": [
                    "session_id": "$SID",
                    "request_id": "req-access-2",
                    "kind": "access",
                    "path": "/etc/shadow",
                    "access": "read",
                    "description": "读取系统文件",
                    "choices": ["once", "deny"],
                    "risk": "high"
                ]
            ]
        ]
        srqFix.onClientReply = { reply in
            switch reply["id"] as? String {
            case "srq-access-0002":
                srqFix.enqueue([
                    "jsonrpc": "2.0",
                    "id": "srq-clarify-0003",
                    "method": "clarify",
                    "params": [
                        "session_id": "live1",
                        "questions": [
                            ["qid": "q1", "question": "选择时段", "choices": ["上午", "下午"], "multi_select": false],
                            ["qid": "q2", "question": "补充备注"]
                        ]
                    ]
                ])
            case "srq-clarify-0003":
                srqFix.enqueue([
                    "jsonrpc": "2.0",
                    "id": "srq-clarify-0004",
                    "method": "clarify",
                    "params": [
                        "session_id": "live1",
                        "questions": [
                            ["qid": "q3", "question": "是否取消"]
                        ]
                    ]
                ])
            case "srq-clarify-0004":
                srqFix.enqueue(["method": "event", "params": ["session_id": "live1", "type": "message.complete", "payload": ["text": "全部处理完毕"]]])
            default:
                break
            }
        }
        var clarifyOutput = ""
        try await srqGW.turn(
            "多步审批与追问",
            update: { clarifyOutput = $0 },
            onServerRequest: { req in
                switch req {
                case .approval(let approval):
                    if case .access(let path, let mode) = approval.kind {
                        precondition(path == "/etc/shadow" && mode == .read)
                    } else {
                        fatalError("expected .access approval kind")
                    }
                    Task { @MainActor in
                        try? await srqGW.respondToApproval(approval, choice: .deny, reason: "路径受限")
                    }
                case .clarify(let clarify):
                    if clarify.id == "srq-clarify-0003" {
                        precondition(clarify.questions.count == 2 && clarify.questions[0].choices == ["上午", "下午"])
                        Task { @MainActor in
                            try? await srqGW.respondToClarify(clarify, answers: ["q1": "上午", "q2": nil])
                        }
                    } else if clarify.id == "srq-clarify-0004" {
                        Task { @MainActor in
                            try? await srqGW.respondToClarify(clarify, answers: nil)
                        }
                    }
                }
            }
        )
        precondition(clarifyOutput == "全部处理完毕")
        precondition(srqFix.clientReplies.count == 4)
        let accessRes = srqFix.clientReplies[1]["result"] as? [String: Any]
        precondition(srqFix.clientReplies[1]["id"] as? String == "srq-access-0002")
        precondition(accessRes?["choice"] as? String == "deny" && accessRes?["reason"] as? String == "路径受限")
        let clarifyRes = srqFix.clientReplies[2]["result"] as? [String: Any]
        let clarifyAnswers = clarifyRes?["answers"] as? [String: Any]
        precondition(srqFix.clientReplies[2]["id"] as? String == "srq-clarify-0003")
        precondition(clarifyAnswers?["q1"] as? String == "上午" && clarifyAnswers?["q2"] is NSNull)
        let cancelClarifyRes = srqFix.clientReplies[3]["result"] as? [String: Any]
        precondition(srqFix.clientReplies[3]["id"] as? String == "srq-clarify-0004" && cancelClarifyRes != nil && cancelClarifyRes?["answers"] == nil)

        // 4d. request.cancel dismisses cards in BOTH formats (method="event" type="request.cancel" AND direct method="request.cancel")
        let cancelGW = Gateway()
        let cancelFix = Fixture(true)
        cancelGW.fixture = cancelFix.open
        cancelFix.scriptedFrames = [
            [
                "jsonrpc": "2.0",
                "id": "srq-cancel-event",
                "method": "approval",
                "params": ["session_id": "$SID", "request_id": "req-c1", "command": "echo 1", "choices": ["once", "deny"]]
            ],
            [
                "method": "event",
                "params": ["session_id": "$SID", "type": "request.cancel", "payload": ["id": "srq-cancel-event", "method": "approval", "reason": "timeout"]]
            ],
            [
                "jsonrpc": "2.0",
                "id": "srq-cancel-direct",
                "method": "clarify",
                "params": ["session_id": "$SID", "questions": [["qid": "q1", "question": "确认吗"]]]
            ],
            [
                "jsonrpc": "2.0",
                "method": "request.cancel",
                "params": ["id": "srq-cancel-direct", "method": "clarify", "reason": "cancelled"]
            ],
            [
                "method": "event",
                "params": ["session_id": "$SID", "type": "message.complete", "payload": ["text": "撤回后回合继续完成"]]
            ]
        ]
        var seenReqIDs = [String]()
        var seenCancels = [ServerRequestCancel]()
        var cancelOut = ""
        try await cancelGW.turn(
            "测试撤回",
            update: { cancelOut = $0 },
            onServerRequest: { seenReqIDs.append($0.id) },
            onServerRequestCancel: { seenCancels.append($0) }
        )
        precondition(cancelOut == "撤回后回合继续完成")
        precondition(seenReqIDs == ["srq-cancel-event", "srq-cancel-direct"])
        precondition(seenCancels.count == 2)
        precondition(seenCancels[0].id == "srq-cancel-event" && seenCancels[0].reason == "timeout")
        precondition(seenCancels[1].id == "srq-cancel-direct" && seenCancels[1].reason == "cancelled")
        precondition(cancelFix.clientReplies.isEmpty && !cancelGW.hasPendingServerRequests)

        // 4e. Unknown server request method immediately replies with JSON-RPC error -32601 and turn continues
        let unknownGW = Gateway()
        let unknownFix = Fixture(true)
        unknownFix.waitForQueue = true
        unknownGW.fixture = unknownFix.open
        unknownFix.scriptedFrames = [
            [
                "jsonrpc": "2.0",
                "id": "srq-unknown-999",
                "method": "future.unsupported_prompt",
                "params": ["session_id": "$SID"]
            ]
        ]
        unknownFix.onClientReply = { reply in
            if reply["id"] as? String == "srq-unknown-999" {
                unknownFix.enqueue(["method": "event", "params": ["session_id": "live1", "type": "message.complete", "payload": ["text": "未知方法已拒绝并继续"]]])
            }
        }
        var unknownOut = ""
        var unknownUnexpectedReq = false
        try await unknownGW.turn(
            "测试未知方法",
            update: { unknownOut = $0 },
            onServerRequest: { _ in unknownUnexpectedReq = true }
        )
        precondition(!unknownUnexpectedReq && unknownOut == "未知方法已拒绝并继续")
        precondition(unknownFix.clientReplies.count == 1)
        let unknownReply = unknownFix.clientReplies[0]
        let unknownErr = unknownReply["error"] as? [String: Any]
        precondition(unknownReply["jsonrpc"] as? String == "2.0" && unknownReply["id"] as? String == "srq-unknown-999")
        precondition(unknownReply["result"] == nil && unknownErr?["code"] as? Int == -32601 && unknownErr?["message"] as? String == "unsupported")

        // 4f. session.resume with open_requests restores pending request, and close() clears without auto-approving
        let resumeReqGW = Gateway()
        let resumeReqFix = Fixture(true)
        resumeReqFix.runningOnResume = true
        resumeReqFix.openRequestsOnResume = [
            [
                "id": "srq-resume-net-1",
                "method": "approval",
                "params": [
                    "session_id": "live2",
                    "request_id": "req-net-1",
                    "kind": "network",
                    "host": "api.example.com",
                    "label": "外部 API",
                    "choices": ["once", "deny"],
                    "risk": "medium"
                ]
            ]
        ]
        resumeReqGW.fixture = resumeReqFix.open
        let resumedOpen = try await resumeReqGW.resume("stored1")
        precondition(resumedOpen.openRequests.count == 1 && resumedOpen.openRequests[0].id == "srq-resume-net-1")
        if case .approval(let netReq) = resumedOpen.openRequests[0],
           case .network(let host, let label) = netReq.kind {
            precondition(host == "api.example.com" && label == "外部 API")
        } else {
            fatalError("expected .network approval in resumed open_requests")
        }
        precondition(resumeReqGW.hasPendingServerRequests)
        resumeReqGW.close()
        precondition(!resumeReqGW.hasPendingServerRequests && resumeReqFix.clientReplies.isEmpty)
        print("PASS srq approval/clarify replies, capabilities handshake, request.cancel (both formats), -32601 unknown method, resume open_requests")

        // 4g. 会话权威网关：approval/clarify 是事件，回复走 approval.respond / clarify.respond
        for kind in ["approval.request", "clarify.request"] {
            let gw = Gateway()
            let fix = Fixture(true)
            fix.waitForQueue = true
            gw.fixture = fix.open
            fix.scriptedEvents = [(kind, kind == "approval.request"
                ? ["kind": "approval", "prompt_id": "p1", "execution_generation": 3, "command": "rm -rf /tmp/x", "choices": ["once", "deny"]]
                : ["kind": "clarify", "prompt_id": "p1", "execution_generation": 3, "question": "哪个？", "choices": ["甲", "乙"], "multi_select": false])]
            var shown: ServerRequest? = nil
            var output = ""
            try await gw.turn("删掉临时目录", update: { output = $0 }, onServerRequest: { req in
                shown = req
                Task { @MainActor in
                    switch req {
                    case .approval(let a): try await gw.respondToApproval(a, choice: .once)
                    case .clarify(let c): try await gw.respondToClarify(c, answers: ["p1": "乙"])
                    }
                }
            })
            precondition(shown?.id == "p1" && output == "处理完成" && fix.promptReplies.count == 1)
            let (method, params) = fix.promptReplies[0]
            precondition(params["prompt_id"] as? String == "p1" && params["execution_generation"] as? Int == 3)
            if kind == "approval.request" {
                precondition(method == "approval.respond" && params["choice"] as? String == "once" && fix.approvalReceivedParams.isEmpty)
            } else {
                precondition(method == "clarify.respond" && params["answer"] as? String == "乙")
            }
        }
        let promptResumeGW = Gateway()
        let promptResumeFix = Fixture(true)
        promptResumeFix.runningOnResume = true
        promptResumeFix.promptsOnResume = [["kind": "approval", "prompt_id": "p9", "execution_generation": 1, "command": "ls", "choices": ["once", "deny"]]]
        promptResumeGW.fixture = promptResumeFix.open
        let waiting = try await promptResumeGW.resume("stored1")
        precondition(waiting.openRequests.map(\.id) == ["p9"] && promptResumeGW.hasPendingServerRequests)
        promptResumeGW.close()
        print("PASS authority approval/clarify events answered by respond RPC, resume prompts")

        // 4h. 定时任务与收件箱 RPC：验证 cron.manage (list/pause/resume/remove/add)、inbox.list/read 参数、解析与错误抛出
        do {
            let gw = Gateway()
            let fix = Fixture(true)
            gw.fixture = fix.open
            fix.cronJobsResponse = [
                [
                    "job_id": "job-1",
                    "name": "早间简报",
                    "prompt_preview": "汇总今天日程",
                    "schedule": "0 9 * * *",
                    "repeat": "daily",
                    "deliver": "inbox",
                    "next_run_at": "2026-12-15T09:00:00.250+08:00",
                    "last_run_at": "2026-12-14T09:00:00+08:00",
                    "last_status": "ok",
                    "enabled": true,
                    "state": "active",
                    "paused_at": NSNull()
                ],
                [
                    "job_id": "job-2",
                    "name": "每周复盘",
                    "prompt_preview": "整理本周要点",
                    "schedule": "30 17 * * 5",
                    "repeat": ["times": NSNull(), "completed": 2] as [String: Any],
                    "deliver": "inbox",
                    "next_run_at": NSNull(),
                    "last_run_at": "2026-12-11T09:30:00.123456Z",
                    "last_status": "ok",
                    "enabled": false,
                    "state": "paused",
                    "paused_at": "2026-12-13T10:00:00+08:00"
                ]
            ]
            let jobs = try await gw.listRoutines()
            precondition(jobs.count == 2)
            precondition(jobs[0].id == "job-1" && jobs[0].name == "早间简报" && jobs[0].promptPreview == "汇总今天日程")
            precondition(jobs[0].enabled && !jobs[0].isPaused && jobs[0].nextRunAt != nil && jobs[0].lastRunAt != nil)
            precondition(jobs[1].id == "job-2" && !jobs[1].enabled && jobs[1].isPaused && jobs[1].nextRunAt == nil && jobs[1].lastRunAt != nil && jobs[1].pausedAt != nil)
            precondition(fix.routineCalls.count == 1 && fix.routineCalls[0].0 == "cron.manage")
            precondition(fix.routineCalls[0].1["action"] as? String == "list" && fix.routineCalls[0].1["include_disabled"] as? Bool == true)

            try await gw.pauseRoutine("job-1")
            precondition(fix.routineCalls.last?.0 == "cron.manage")
            precondition(fix.routineCalls.last?.1["action"] as? String == "pause" && fix.routineCalls.last?.1["name"] as? String == "job-1")

            try await gw.resumeRoutine("job-2")
            precondition(fix.routineCalls.last?.0 == "cron.manage")
            precondition(fix.routineCalls.last?.1["action"] as? String == "resume" && fix.routineCalls.last?.1["name"] as? String == "job-2")

            try await gw.removeRoutine("job-2")
            precondition(fix.routineCalls.last?.0 == "cron.manage")
            precondition(fix.routineCalls.last?.1["action"] as? String == "remove" && fix.routineCalls.last?.1["name"] as? String == "job-2")

            fix.cronAddResponse = [
                "success": true,
                "job_id": "job-3",
                "next_run_at": "2026-12-16T08:30:00+08:00",
                "job": [
                    "job_id": "job-3",
                    "name": "提醒喝水",
                    "prompt_preview": "提醒我喝一杯水",
                    "schedule": "2026-12-16T08:30:00+08:00",
                    "deliver": "inbox",
                    "next_run_at": "2026-12-16T08:30:00+08:00",
                    "enabled": true,
                    "state": "active"
                ] as [String: Any]
            ]
            let added = try await gw.addRoutine(name: "提醒喝水", schedule: "2026-12-16T08:30:00+08:00", prompt: "提醒我喝一杯水")
            precondition(added.jobID == "job-3" && added.nextRunAt != nil && added.job?.id == "job-3")
            precondition(fix.routineCalls.last?.0 == "cron.manage")
            precondition(fix.routineCalls.last?.1["action"] as? String == "add")
            precondition(fix.routineCalls.last?.1["name"] as? String == "提醒喝水")
            precondition(fix.routineCalls.last?.1["schedule"] as? String == "2026-12-16T08:30:00+08:00")
            precondition(fix.routineCalls.last?.1["prompt"] as? String == "提醒我喝一杯水")
            precondition(fix.routineCalls.last?.1["deliver"] as? String == "inbox")

            fix.inboxListResponse = [
                "items": [
                    [
                        "session_id": "sess-inbox-1",
                        "job_id": "job-1",
                        "job_name": "早间简报",
                        "delivered_at": 1797240000.0,
                        "preview": "今天有两场重要会议",
                        "unread": true,
                        "running": false
                    ] as [String: Any]
                ],
                "unread_count": 1
            ]
            let inbox = try await gw.listRoutineInbox()
            precondition(inbox.unreadCount == 1 && inbox.items.count == 1)
            precondition(inbox.items[0].sessionID == "sess-inbox-1" && inbox.items[0].jobID == "job-1")
            precondition(inbox.items[0].jobName == "早间简报" && inbox.items[0].preview == "今天有两场重要会议")
            precondition(inbox.items[0].unread && !inbox.items[0].running && inbox.items[0].deliveredAt != nil)
            precondition(fix.routineCalls.last?.0 == "inbox.list" && fix.routineCalls.last?.1.isEmpty == true)

            try await gw.markRoutineInboxRead("sess-inbox-1")
            precondition(fix.routineCalls.last?.0 == "inbox.read")
            precondition(fix.routineCalls.last?.1["session_id"] as? String == "sess-inbox-1" && fix.routineCalls.last?.1["read"] as? Bool == true)

            fix.routineError = "任务不存在"
            do {
                try await gw.pauseRoutine("missing")
                fatalError("expected RoutineError.server for pauseRoutine")
            } catch RoutineError.server(let msg) {
                precondition(msg == "任务不存在")
            }
            do {
                _ = try await gw.addRoutine(name: "无效", schedule: "bad", prompt: "test")
                fatalError("expected RoutineError.server for addRoutine")
            } catch RoutineError.server(let msg) {
                precondition(msg == "任务不存在")
            }
            do {
                _ = try await gw.listRoutines()
                fatalError("expected RoutineError.server for listRoutines")
            } catch RoutineError.server(let msg) {
                precondition(msg == "任务不存在")
            }

            var shanghaiCal = Calendar(identifier: .gregorian)
            shanghaiCal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
            let refNow = RoutineDateCodec.parseISO8601("2026-12-14T19:25:00+08:00")!
            let targetTime = RoutineDateCodec.parseISO8601("2026-12-14T09:00:00+08:00")!
            let localExpected = RoutineDateCodec.parseISO8601("2026-12-15T09:00:30+08:00")!
            let utcMismatch = RoutineDateCodec.parseISO8601("2026-12-15T09:00:00Z")!
            precondition(RoutineDateCodec.dailyCronExpression(for: targetTime, calendar: shanghaiCal) == "0 9 * * *")
            precondition(RoutineDateCodec.matchesLocalNextDailyRun(serverNextRunAt: localExpected, targetTime: targetTime, referenceDates: [refNow], tolerance: 120, calendar: shanghaiCal))
            precondition(!RoutineDateCodec.matchesLocalNextDailyRun(serverNextRunAt: utcMismatch, targetTime: targetTime, referenceDates: [refNow], tolerance: 120, calendar: shanghaiCal))
        }
        print("PASS cron.manage list/pause/resume/remove/add, inbox.list/read, error propagation & ISO8601/cron timezone check")
        let preamble = "[IMPORTANT: You are running as a scheduled cron job. Rules.]\n\n[CURRENT RUN TIME: Monday, 2026-12-14 19:55 CST (UTC+08:00)]\n\n喝水"
        precondition(Conversation.withoutCronPreamble(preamble) == "喝水")
        precondition(Conversation.withoutCronPreamble("[IMPORTANT: You are running as a scheduled cron job. DELIVERY") == "定时任务")
        precondition(Conversation.withoutCronPreamble("普通消息") == "普通消息")
        print("PASS scheduled-run preamble hidden")

        // 5. StructuredUserMessage parser (all 4 kinds, old & new orders) + Conversation.clean
        let plainMsg = StructuredUserMessage.parse("帮我看看 array[0] 和 [图片] 是什么")
        precondition(plainMsg.kind == .plain && plainMsg.displayText == "帮我看看 array[0] 和 [图片] 是什么" && plainMsg.attachments.isEmpty && plainMsg.summaryLabel == nil)
        let inlineMention = StructuredUserMessage.parse("请解释一下 [本机脱敏全景上下文] 是如何工作的")
        precondition(inlineMention.kind == .plain && inlineMention.attachments.isEmpty)

        // 5a. 1.2.0 Morning Brief with panoramic context, preferences, and rules
        let morning12 = """
        请结合我本机真实的全景上下文，为我生成一份 30 秒可读完的「今日晨报」：1）用一句话点出今天的精力与时间节奏；2）只列出最值得优先推进的 2–3 件事。

        [本机脱敏全景上下文]
        【当下情境】
        - 当前时间：2026年12月14日 周一 08:00
        【今明日程】
        - 10:00 评审

        [我的个人偏好]
        - [沟通风格] 直接给结论

        [请遵守以下规则]
        - 上午 9 点前不排会
        """
        let parsedMorning12 = StructuredUserMessage.parse(morning12)
        precondition(parsedMorning12.kind == .morningBrief)
        precondition(parsedMorning12.displayText == "生成今日晨报" && parsedMorning12.previewTitle == "今日晨报")
        precondition(parsedMorning12.attachments.count == 3)
        precondition(parsedMorning12.attachments[0].title == "今日端侧上下文" && parsedMorning12.attachments[0].body.contains("10:00 评审"))
        precondition(parsedMorning12.attachments[1].title == "个人偏好" && parsedMorning12.attachments[1].body.contains("直接给结论"))
        precondition(parsedMorning12.attachments[2].title == "个人规则" && parsedMorning12.attachments[2].body.contains("上午 9 点前不排会"))
        precondition(parsedMorning12.summaryLabel == "已附带端侧上下文、个人偏好与个人规则")
        precondition(Conversation.clean(morning12) == "今日晨报")
        precondition(Conversation.clean(String(morning12.prefix(40))) == "今日晨报")

        // 5b. 1.1.0 Morning Brief with schedule/health header and legacy preferences header + embedded rules
        let morning11 = """
        请结合我本机真实的日程、待办提醒与健康摘要，为我整理一份简洁清晰的「今日晨报」：梳理今天的时间节奏。

        [本机脱敏日程、提醒与健康摘要]
        - 14:00 牙医预约

        [个人长期偏好]
        - 晚上不喝咖啡
        [请遵守以下规则]
        - 周末不要安排工作与日程
        """
        let parsedMorning11 = StructuredUserMessage.parse(morning11)
        precondition(parsedMorning11.kind == .morningBrief && parsedMorning11.displayText == "生成今日晨报")
        precondition(parsedMorning11.attachments.count == 3)
        precondition(parsedMorning11.attachments[0].title == "日程、提醒与健康摘要")
        precondition(parsedMorning11.attachments[1].title == "个人偏好" && parsedMorning11.attachments[1].body == "- 晚上不喝咖啡")
        precondition(parsedMorning11.attachments[2].title == "个人规则" && parsedMorning11.attachments[2].body == "- 周末不要安排工作与日程")
        precondition(Conversation.clean(morning11) == "今日晨报")

        // 5c. Evening Unload with multi-paragraph transcript, context, and preferences
        let evening = """
        下面是我刚口述的「晚间脑力卸载」（我的目标就寝时间是 00:00）。请你像一位冷静贴心的私人秘书帮我轻巧收尾：
        1. 用 2–3 句话帮我理清今天已经推进的事情并收住思绪；

        [我的晚间口述]
        今天把私网保活修完了，感觉轻松不少。

        明天早上记得确认发版清单。

        [本机今明上下文参考]
        【明日日程】
        - 09:30 站会

        [我的个人偏好]
        - [沟通风格] 简短温和
        """
        let parsedEvening = StructuredUserMessage.parse(evening)
        precondition(parsedEvening.kind == .eveningUnload)
        precondition(parsedEvening.displayText == "今天把私网保活修完了，感觉轻松不少。\n\n明天早上记得确认发版清单。")
        precondition(parsedEvening.attachments.count == 2)
        precondition(parsedEvening.attachments[0].title == "今明上下文参考")
        precondition(parsedEvening.attachments[1].title == "个人偏好")
        precondition(parsedEvening.summaryLabel == "已附带端侧上下文与个人偏好")
        precondition(Conversation.clean(evening) == "今天把私网保活修完了，感觉轻松不少。 明天早上记得确认发版清单。")
        precondition(Conversation.clean("下面是我刚口述的「晚间脑力卸载」（我的目标就寝时间是 00:00）。") == "晚间脑力卸载")

        // 5d. Contextual OLD order (channel + panoramic + preferences + rules BEFORE user text)
        let contextualOld = """
        【频道背景 · 搬家规划】
        目标是本月底搬入新家。

        [本机脱敏全景上下文]
        【今明日程】
        - 16:00 签合同

        [我的个人偏好]
        [请遵守以下规则]
        - 预算控制在 5000 以内

        帮我对比两家搬家公司的报价。

        顺便列一个打包清单。
        """
        let parsedOld = StructuredUserMessage.parse(contextualOld)
        precondition(parsedOld.kind == .contextual)
        precondition(parsedOld.displayText == "帮我对比两家搬家公司的报价。\n\n顺便列一个打包清单。")
        precondition(parsedOld.attachments.count == 3)
        precondition(parsedOld.attachments[0].title == "频道背景 · 搬家规划")
        precondition(parsedOld.attachments[1].title == "今日端侧上下文")
        precondition(parsedOld.attachments[2].title == "个人规则")
        precondition(parsedOld.summaryLabel == "已附带频道背景、端侧上下文与个人规则")
        precondition(Conversation.clean(contextualOld) == "帮我对比两家搬家公司的报价。 顺便列一个打包清单。")

        // 5e. Contextual NEW order (user text BEFORE channel + panoramic + preferences + rules)
        let contextualNew = """
        明天下午三点帮我留出深度工作时间。

        【频道背景 · 产品迭代】
        聚焦 Ultron 1.3.0。

        [本机脱敏全景上下文]
        【日程负荷】
        - 会议 1 小时

        [我的个人偏好]
        - 深度工作时段不接杂事
        """
        let parsedNew = StructuredUserMessage.parse(contextualNew)
        precondition(parsedNew.kind == .contextual)
        precondition(parsedNew.displayText == "明天下午三点帮我留出深度工作时间。")
        precondition(parsedNew.attachments.count == 3)
        precondition(parsedNew.attachments[0].title == "频道背景 · 产品迭代")
        precondition(parsedNew.attachments[1].title == "今日端侧上下文")
        precondition(parsedNew.attachments[2].title == "个人偏好")
        precondition(Conversation.clean(contextualNew) == "明天下午三点帮我留出深度工作时间。")

        // 5f. Truncated server preview of old-order contextual message returns nil from Conversation.clean
        let truncatedOld = "[本机脱敏全景上下文]\n【当下情境】\n- 当前时间：2026年12月14日"
        precondition(StructuredUserMessage.parse(truncatedOld).kind == .contextual)
        precondition(Conversation.clean(truncatedOld) == nil)

        // 5g. v1.5 [沟通风格] & [频道专属规则] collapsible blocks (single, combined, old & new orders, inline immunity)
        let inlineToneMention = StructuredUserMessage.parse("请问 [沟通风格] 和 [频道专属规则] 在哪里设置？")
        precondition(inlineToneMention.kind == .plain && inlineToneMention.attachments.isEmpty && inlineToneMention.summaryLabel == nil)

        let toneOnlyNew = """
        帮我拟一封婉拒周五会议的简短回复。

        [沟通风格]
        - 精炼：结论先行，克制直给，省略客套与寒暄，优先用简短要点回应。
        """
        let parsedToneOnly = StructuredUserMessage.parse(toneOnlyNew)
        precondition(parsedToneOnly.kind == .contextual)
        precondition(parsedToneOnly.displayText == "帮我拟一封婉拒周五会议的简短回复。")
        precondition(parsedToneOnly.attachments.count == 1 && parsedToneOnly.attachments[0].title == "沟通风格")
        precondition(parsedToneOnly.summaryLabel == "已附带沟通风格")
        precondition(Conversation.clean(toneOnlyNew) == "帮我拟一封婉拒周五会议的简短回复。")

        let channelRulesOnlyOld = """
        [频道专属规则]
        - 路线优先步行或地铁直达
        - 住宿预算控制在每晚 1200 以内

        帮我筛选两家涩谷附近的酒店。
        """
        let parsedRulesOnly = StructuredUserMessage.parse(channelRulesOnlyOld)
        precondition(parsedRulesOnly.kind == .contextual)
        precondition(parsedRulesOnly.displayText == "帮我筛选两家涩谷附近的酒店。")
        precondition(parsedRulesOnly.attachments.count == 1 && parsedRulesOnly.attachments[0].title == "频道专属规则")
        precondition(parsedRulesOnly.attachments[0].body.contains("路线优先步行或地铁直达"))
        precondition(parsedRulesOnly.summaryLabel == "已附带频道专属规则")

        let toneAndRulesNew = """
        把下周版本发布清单整理出来。

        [沟通风格]
        - 精炼：结论先行，克制直给

        [频道专属规则]
        - 只列出必须执行的阻塞项
        """
        let parsedToneAndRulesNew = StructuredUserMessage.parse(toneAndRulesNew)
        precondition(parsedToneAndRulesNew.kind == .contextual)
        precondition(parsedToneAndRulesNew.displayText == "把下周版本发布清单整理出来。")
        precondition(parsedToneAndRulesNew.attachments.count == 2)
        precondition(parsedToneAndRulesNew.attachments[0].title == "沟通风格")
        precondition(parsedToneAndRulesNew.attachments[1].title == "频道专属规则")
        precondition(parsedToneAndRulesNew.summaryLabel == "已附带沟通风格与频道规则")
        precondition(Conversation.clean(toneAndRulesNew) == "把下周版本发布清单整理出来。")

        let toneAndRulesOld = """
        [沟通风格]
        - 陪伴：放慢节奏，先温和倾听与共情

        [频道专属规则]
        - 晚间讨论不安排具体工期

        今天有点累，想随便聊聊搬家进度。
        """
        let parsedToneAndRulesOld = StructuredUserMessage.parse(toneAndRulesOld)
        precondition(parsedToneAndRulesOld.kind == .contextual)
        precondition(parsedToneAndRulesOld.displayText == "今天有点累，想随便聊聊搬家进度。")
        precondition(parsedToneAndRulesOld.attachments.count == 2)
        precondition(parsedToneAndRulesOld.attachments[0].title == "沟通风格")
        precondition(parsedToneAndRulesOld.attachments[1].title == "频道专属规则")
        precondition(parsedToneAndRulesOld.summaryLabel == "已附带沟通风格与频道规则")

        let fullV15New = """
        明天上午帮我排两个小时深度编码。

        [本机脱敏全景上下文]
        【今明日程】
        - 10:30 产品同步

        [我的个人偏好]
        - [作息与日程] 上午优先深度工作

        [沟通风格]
        - 精炼：结论先行

        [频道专属规则]
        - 避免把评审排在上午
        """
        let parsedFullV15 = StructuredUserMessage.parse(fullV15New)
        precondition(parsedFullV15.kind == .contextual)
        precondition(parsedFullV15.displayText == "明天上午帮我排两个小时深度编码。")
        precondition(parsedFullV15.attachments.count == 4)
        precondition(parsedFullV15.attachments.map(\.title) == ["今日端侧上下文", "个人偏好", "沟通风格", "频道专属规则"])
        precondition(parsedFullV15.summaryLabel == "已附带端侧上下文与偏好")
        precondition(Conversation.clean(fullV15New) == "明天上午帮我排两个小时深度编码。")
        print("PASS StructuredUserMessage 4 kinds + old/new orders + v1.5 tone/channelRules + Conversation.clean")

        // 6. Single-flight refresh coalescing, 401 silent auto-refresh recovery, and credential preservation
        let authGW = Gateway()
        authGW.fixtureCredentials = Credentials(
            access_token: "tok-1",
            refresh_token: "ref-1",
            provider: "self-hosted",
            expires_at: Date().timeIntervalSince1970 + 120 // < 300s -> needs refresh
        )
        var refreshCount = 0
        authGW.fixtureHTTP = { path, body, _, _ in
            if path == "/auth/native/refresh" {
                refreshCount += 1
                precondition(body.contains("ref-1"))
                try await Task.sleep(for: .milliseconds(40))
                let next = Credentials(
                    access_token: "tok-2",
                    refresh_token: "ref-2",
                    provider: "self-hosted",
                    expires_at: Date().timeIntervalSince1970 + 3600
                )
                return try JSONEncoder().encode(next)
            }
            throw GateError.invalid
        }
        async let r1 = authGW.testAccessToken()
        async let r2 = authGW.testAccessToken()
        async let r3 = authGW.testAccessToken()
        async let r4 = authGW.testAccessToken(forceRefresh: true)
        async let r5: Void = authGW.ensureFreshTokenSilently()
        let tokens = try await [r1, r2, r3, r4]
        _ = await r5
        precondition(refreshCount == 1, "expected single-flight refreshCount == 1, got \(refreshCount)")
        precondition(tokens == ["tok-2", "tok-2", "tok-2", "tok-2"])
        precondition(authGW.fixtureCredentials?.refresh_token == "ref-2")
        if let note = authGW.lastDiagnosticNote {
            precondition(note.contains("auth.refresh.ok") && !note.contains("tok-2") && !note.contains("ref-2"))
        } else {
            fatalError("expected lastDiagnosticNote after refresh")
        }

        // 6a. privateRead 401 auto-refresh recovery (max 1 retry)
        var trashCalls = 0
        refreshCount = 0
        authGW.fixtureHTTP = { path, body, bearer, _ in
            if path == "/api/ultron-trash" {
                trashCalls += 1
                if bearer == "tok-2" { throw GateError.denied }
                precondition(bearer == "tok-3")
                return Data(#"{"sessions":[{"id":"s1","archived":true,"message_count":1}]}"#.utf8)
            }
            if path == "/auth/native/refresh" {
                refreshCount += 1
                precondition(body.contains("ref-2"))
                let next = Credentials(
                    access_token: "tok-3",
                    refresh_token: "ref-3",
                    provider: "self-hosted",
                    expires_at: Date().timeIntervalSince1970 + 3600
                )
                return try JSONEncoder().encode(next)
            }
            throw GateError.invalid
        }
        let recoveredTrash = try await authGW.list(archived: true)
        precondition(recoveredTrash.map(\.id) == ["s1"] && trashCalls == 2 && refreshCount == 1)

        // 6b. dial() 401 auto-refresh recovery on /api/auth/ws-ticket AND on /api/ws
        var wsTicketCalls = 0
        var wsUpgradeCalls = 0
        refreshCount = 0
        authGW.fixtureHTTP = { path, _, bearer, ticket in
            if path == "/api/auth/ws-ticket" {
                wsTicketCalls += 1
                if bearer == "tok-3" { throw GateError.denied }
                precondition(bearer == "tok-4")
                return Data(#"{"ticket":"tkt-4"}"#.utf8)
            }
            if path == "/api/ws" {
                wsUpgradeCalls += 1
                precondition(bearer == "tok-4" && ticket == "tkt-4")
                return Data("42".utf8)
            }
            if path == "/auth/native/refresh" {
                refreshCount += 1
                let next = Credentials(
                    access_token: "tok-4",
                    refresh_token: "ref-4",
                    provider: "self-hosted",
                    expires_at: Date().timeIntervalSince1970 + 3600
                )
                return try JSONEncoder().encode(next)
            }
            throw GateError.invalid
        }
        let streamID1 = try await authGW.testDialStreamID()
        precondition(streamID1 == 42 && wsTicketCalls == 2 && wsUpgradeCalls == 1 && refreshCount == 1)

        // /api/ws itself returning 401 triggers 1 refresh + fresh ticket + retry
        wsTicketCalls = 0
        wsUpgradeCalls = 0
        refreshCount = 0
        authGW.fixtureHTTP = { path, _, bearer, ticket in
            if path == "/api/auth/ws-ticket" {
                wsTicketCalls += 1
                return Data("{\"ticket\":\"tkt-\(bearer)\"}".utf8)
            }
            if path == "/api/ws" {
                wsUpgradeCalls += 1
                if bearer == "tok-4" { throw GateError.denied }
                precondition(bearer == "tok-5" && ticket == "tkt-tok-5")
                return Data("43".utf8)
            }
            if path == "/auth/native/refresh" {
                refreshCount += 1
                let next = Credentials(
                    access_token: "tok-5",
                    refresh_token: "ref-5",
                    provider: "self-hosted",
                    expires_at: Date().timeIntervalSince1970 + 3600
                )
                return try JSONEncoder().encode(next)
            }
            throw GateError.invalid
        }
        let streamID2 = try await authGW.testDialStreamID()
        precondition(streamID2 == 43 && wsTicketCalls == 2 && wsUpgradeCalls == 2 && refreshCount == 1)

        // 6c. Refresh hitting GateError.unavailable preserves credentials and propagates unavailable
        refreshCount = 0
        authGW.fixtureHTTP = { path, _, _, _ in
            if path == "/api/ultron-trash" { throw GateError.denied }
            if path == "/auth/native/refresh" {
                refreshCount += 1
                throw GateError.unavailable
            }
            throw GateError.invalid
        }
        do {
            _ = try await authGW.list(archived: true)
            fatalError("expected GateError.unavailable when refresh is unreachable")
        } catch GateError.unavailable {
            precondition(refreshCount == 1 && authGW.hasCredentials && authGW.fixtureCredentials?.refresh_token == "ref-5")
        }

        // 6d. Refresh itself returning 401 propagates GateError.denied (no retry loop)
        refreshCount = 0
        authGW.fixtureHTTP = { path, _, _, _ in
            if path == "/api/ultron-trash" { throw GateError.denied }
            if path == "/auth/native/refresh" {
                refreshCount += 1
                throw GateError.denied
            }
            throw GateError.invalid
        }
        do {
            _ = try await authGW.list(archived: true)
            fatalError("expected GateError.denied when refresh returns 401")
        } catch GateError.denied {
            precondition(refreshCount == 1)
        }

        // 6e. ensureFreshTokenSilently: skips when >= 600s, refreshes when < 600s, never throws on offline
        refreshCount = 0
        authGW.fixtureCredentials = Credentials(
            access_token: "tok-far",
            refresh_token: "ref-far",
            provider: "self-hosted",
            expires_at: Date().timeIntervalSince1970 + 900
        )
        authGW.fixtureHTTP = { path, _, _, _ in
            if path == "/auth/native/refresh" {
                refreshCount += 1
                throw GateError.unavailable
            }
            throw GateError.invalid
        }
        await authGW.ensureFreshTokenSilently()
        precondition(refreshCount == 0 && authGW.hasCredentials)

        authGW.fixtureCredentials = Credentials(
            access_token: "tok-soon",
            refresh_token: "ref-soon",
            provider: "self-hosted",
            expires_at: Date().timeIntervalSince1970 + 500 // < 600s -> prewarm attempts refresh
        )
        await authGW.ensureFreshTokenSilently()
        precondition(refreshCount == 1 && authGW.hasCredentials && authGW.fixtureCredentials?.refresh_token == "ref-soon")
        print("PASS single-flight refresh, 401 silent auto-refresh, credential preservation, silent prewarm")

        // 7. Site Local.json backwards compatibility (legacy pin/cert/relayPin vs root-only) & effectiveAuthRoot fallback
        let legacySiteJSON = Data(#"{"root":"https://hermes.example.com","pin":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","cert":"-----BEGIN CERTIFICATE-----","relayPin":"abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789"}"#.utf8)
        let parsedLegacySite = Site.parse(data: legacySiteJSON)
        precondition(parsedLegacySite.root == "https://hermes.example.com" && parsedLegacySite.isConfigured)
        let decodedLegacySite = try JSONDecoder().decode(Site.self, from: legacySiteJSON)
        precondition(decodedLegacySite.root == "https://hermes.example.com" && decodedLegacySite.isConfigured)

        let minimalSiteJSON = Data(#"{"root":"https://HERMES.Example.com:8443/"}"#.utf8)
        let parsedMinimalSite = Site.parse(data: minimalSiteJSON)
        precondition(parsedMinimalSite.root == "https://hermes.example.com:8443" && parsedMinimalSite.isConfigured)
        let decodedMinimalSite = try JSONDecoder().decode(Site.self, from: minimalSiteJSON)
        precondition(decodedMinimalSite.isConfigured)

        for badSiteRaw in [
            #"{"root":"http://hermes.example.com"}"#,
            #"{"root":"https://hermes.example.com/path"}"#,
            #"{"root":"https://unconfigured.invalid"}"#,
            #"{"root":""}"#,
            #"{}"#,
            #"not-json"#
        ] {
            let badSite = Site.parse(data: Data(badSiteRaw.utf8))
            precondition(!badSite.isConfigured && badSite.root == Site.unconfiguredRoot, "should reject site JSON: \(badSiteRaw)")
        }
        print("PASS Site Local.json legacy (pin/cert/relayPin) & root-only compatibility")

        // 8. Dead socket pre-send safe rebuild, idle probe rebuild, attach/list retry, and NEVER retry after prompt.submit
        let resilientGW = Gateway()
        let resilientFix = Fixture(true)
        resilientGW.fixture = resilientFix.open

        // 8a. list() reuses unattached socket; if dead, safely rebuilds once
        _ = try await resilientGW.list()
        precondition(resilientFix.opens == 1)
        resilientFix.failListOnce = true
        _ = try await resilientGW.list()
        precondition(resilientFix.opens == 2)

        // 8b. Reused unattached socket fails during attach() before prompt.submit -> safely rebuilds & succeeds once
        resilientFix.failAttachOnce = true
        var turnOut = ""
        try await resilientGW.turn("首句发送") { turnOut = $0 }
        precondition(turnOut == "收到" && resilientFix.opens == 3)
        precondition(resilientFix.sent.filter { $0 == "prompt.submit" }.count == 1)

        // 8c. Dead socket (ws.running == false) before turn -> silently reopens & re-attaches
        resilientFix.isAlive = false
        turnOut = ""
        try await resilientGW.turn("死链自愈") { turnOut = $0 }
        precondition(turnOut == "收到" && resilientFix.opens == 4)
        precondition(resilientFix.sent.filter { $0 == "prompt.submit" }.count == 2)

        // 8d. Idle > 20s socket fails non-mutating health probe -> silently reopens, re-attaches, sends once
        resilientGW.testMarkSocketIdle(secondsAgo: 30)
        resilientFix.failListOnce = true
        turnOut = ""
        try await resilientGW.turn("空闲探活自愈") { turnOut = $0 }
        precondition(turnOut == "收到" && resilientFix.opens == 5)
        precondition(resilientFix.sent.filter { $0 == "prompt.submit" }.count == 3)

        // 8e. Server already running on re-attach -> rejects before prompt.submit (zero duplicate send)
        resilientFix.isAlive = false
        resilientFix.runningOnResume = true
        do {
            try await resilientGW.turn("正在运行中禁止重发") { _ in }
            fatalError("expected GateError.unavailable when resumed session is already running")
        } catch GateError.unavailable {
            precondition(resilientFix.sent.filter { $0 == "prompt.submit" }.count == 3)
        }
        resilientFix.runningOnResume = false

        // 8f. Once prompt.submit is written, disconnect MUST NEVER retry!
        _ = try await resilientGW.resume("stored1")
        let opensBeforeDrop = resilientFix.opens
        let submitsBeforeDrop = resilientFix.sent.filter { $0 == "prompt.submit" }.count
        resilientFix.drop = true
        do {
            try await resilientGW.turn("绝不重发") { _ in }
            fatalError("expected GateError.unavailable on prompt.submit failure")
        } catch GateError.unavailable {
            precondition(resilientFix.opens == opensBeforeDrop)
            precondition(resilientFix.sent.filter { $0 == "prompt.submit" }.count == submitsBeforeDrop + 1)
        }
        resilientFix.drop = false
        print("PASS dead/idle socket pre-send rebuild, attach/list retry, and zero resend after prompt.submit")

        // 9. HTTPS + mTLS configuration validation, backwards compatibility, path allowlist, and fail-closed routing
        let testSuiteName = "app.zhaoxi.ultron.mtls.test.\(UUID().uuidString)"
        let isolatedDefaults = UserDefaults(suiteName: testSuiteName)!
        MTLSConfigStore.defaults = isolatedDefaults
        MTLSIdentityVault.defaults = isolatedDefaults
        MTLSIdentityVault.testIdentityProvider = { nil }
        defer {
            Site.testOverride = nil
            MTLSIdentityVault.testIdentityProvider = nil
            MTLSConfigStore.defaults = .standard
            MTLSIdentityVault.defaults = .standard
            isolatedDefaults.removePersistentDomain(forName: testSuiteName)
        }

        // 9a. MTLSConfigStore default requires client certificate, and decodes legacy 1.3.0 JSON cleanly
        precondition(MTLSConfigStore.load() == .default)
        precondition(MTLSConfigStore.load().requireClientCertificate == true)

        let rawHex64 = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        let legacyConfigJSON = Data("{\"mode\":\"direct_mtls\",\"endpoint\":\"https://legacy.example.com\",\"serverCertSHA256Pin\":\"\(rawHex64)\"}".utf8)
        let decodedLegacyConfig = try JSONDecoder().decode(MTLSConfiguration.self, from: legacyConfigJSON)
        precondition(decodedLegacyConfig.endpoint == "https://legacy.example.com")
        precondition(decodedLegacyConfig.serverCertSHA256Pin == rawHex64)
        precondition(decodedLegacyConfig.requireClientCertificate == true)
        let decodedEmptyConfig = try JSONDecoder().decode(MTLSConfiguration.self, from: Data("{}".utf8))
        precondition(decodedEmptyConfig == .default && decodedEmptyConfig.requireClientCertificate == true)

        // 9a2. Gateway.effectiveAuthRoot & MTLSConfigStore.defaultEndpointHint resolution
        Site.testOverride = Site(root: Site.unconfiguredRoot)
        precondition(MTLSConfigStore.defaultEndpointHint == nil)
        precondition(Gateway.effectiveAuthRoot == "")

        MTLSConfigStore.save(MTLSConfiguration(
            endpoint: "https://direct.example.com:8443/",
            serverCertSHA256Pin: "",
            requireClientCertificate: false
        ))
        precondition(Gateway.effectiveAuthRoot == "https://direct.example.com:8443")

        Site.testOverride = Site(root: "https://auth-origin.example.com")
        precondition(MTLSConfigStore.defaultEndpointHint == "https://auth-origin.example.com")
        precondition(Gateway.effectiveAuthRoot == "https://auth-origin.example.com")
        precondition(Gateway.root == "https://auth-origin.example.com")
        Site.testOverride = nil
        MTLSConfigStore.save(.default)

        // 9b. normalizedEndpoint valid & invalid cases
        precondition(MTLSConfigStore.normalizedEndpoint("https://hermes.example.com")?.absoluteString == "https://hermes.example.com")
        precondition(MTLSConfigStore.normalizedEndpoint("  https://HERMES.Example.com///  ")?.absoluteString == "https://hermes.example.com")
        precondition(MTLSConfigStore.normalizedEndpoint("https://hermes.example.com:8443/")?.absoluteString == "https://hermes.example.com:8443")
        precondition(MTLSConfigStore.normalizedEndpoint("https://192.0.2.10:4443")?.absoluteString == "https://192.0.2.10:4443")
        for badEndpoint in [
            "",
            "   ",
            "http://hermes.example.com",
            "http://hermes.example.com:8443",
            "wss://hermes.example.com",
            "https://",
            "https://:8443",
            "https://user@hermes.example.com",
            "https://user:pass@hermes.example.com",
            "https://hermes.example.com?x=1",
            "https://hermes.example.com?",
            "https://hermes.example.com#frag",
            "https://hermes.example.com#",
            "https://hermes.example.com/api",
            "https://hermes.example.com:99999",
            "https://hermes .example.com"
        ] {
            precondition(MTLSConfigStore.normalizedEndpoint(badEndpoint) == nil, "should reject endpoint: \(badEndpoint)")
        }

        // 9c. normalizedServerPin valid & invalid cases
        precondition(MTLSConfigStore.normalizedServerPin("") == "")
        precondition(MTLSConfigStore.normalizedServerPin("   \n ") == "")
        precondition(MTLSConfigStore.normalizedServerPin(rawHex64) == rawHex64)
        let colonUpper = "01:23:45:67:89:AB:CD:EF 01:23:45:67:89:ab:cd:ef 0123:4567:89AB:CDEF 0123:4567:89AB:CDEF"
        precondition(MTLSConfigStore.normalizedServerPin(colonUpper) == rawHex64)
        for badPin in [
            String(repeating: "a", count: 63),
            String(repeating: "a", count: 65),
            String(repeating: "g", count: 64),
            "0123-4567-" + String(repeating: "a", count: 56),
            "not-a-pin"
        ] {
            precondition(MTLSConfigStore.normalizedServerPin(badPin) == nil, "should reject pin: \(badPin)")
        }

        // 9d. Fingerprint formatting & ASN.1 notAfter parser
        let fp = MTLSIdentityVault.formattedFingerprintPrefix(for: Data("ultron-mtls-test".utf8))
        precondition(fp.count == 19 && fp.split(separator: ":").count == 4)
        func derTLV(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
            precondition(content.count < 128)
            return [tag, UInt8(content.count)] + content
        }
        let fakeValidity = derTLV(0x30, derTLV(0x17, Array("260101000000Z".utf8)) + derTLV(0x17, Array("281231235959Z".utf8)))
        let fakeTBS = derTLV(
            0x30,
            derTLV(0xA0, derTLV(0x02, [0x02])) +
            derTLV(0x02, [0x01]) +
            derTLV(0x30, []) +
            derTLV(0x30, []) +
            fakeValidity
        )
        let fakeCertDER = Data(derTLV(0x30, fakeTBS))
        guard let parsedExpiry = MTLSIdentityVault.extractCertificateNotAfter(from: fakeCertDER) else {
            fatalError("expected parsed X.509 UTCTime notAfter")
        }
        let expiryCal = Calendar(identifier: .gregorian)
        let comps = expiryCal.dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: parsedExpiry)
        precondition(comps.year == 2028 && comps.month == 12 && comps.day == 31 && comps.hour == 23 && comps.minute == 59)

        // 9e. DirectMTLSChannel path allowlist
        precondition(DirectMTLSChannel.allowedMethod(for: "/auth/native/token", body: "{}", bearer: "") == "POST")
        precondition(DirectMTLSChannel.allowedMethod(for: "/auth/native/refresh", body: "{}", bearer: "") == "POST")
        precondition(DirectMTLSChannel.allowedMethod(for: "/api/auth/ws-ticket", body: "{}", bearer: "tok") == "POST")
        precondition(DirectMTLSChannel.allowedMethod(for: "/api/status", body: "", bearer: "") == "GET")
        precondition(DirectMTLSChannel.allowedMethod(for: "/api/ultron-trash", body: "", bearer: "tok") == "GET")
        precondition(DirectMTLSChannel.allowedMethod(for: "/api/sessions/id_12-a/mutation-snapshot", body: "", bearer: "tok") == "GET")
        for blocked in [
            ("/api/status", "{}", ""),
            ("/api/ultron-trash", "", ""),
            ("/api/ultron-trash", "{}", "tok"),
            ("/api/ultron-trash?full=1", "", "tok"),
            ("/api/sessions/../mutation-snapshot", "", "tok"),
            ("/api/sessions/a/b/mutation-snapshot", "", "tok"),
            ("/api/sessions", "", "tok"),
            ("/api/ws", "", "tok"),
            ("/etc/passwd", "", "tok")
        ] {
            precondition(
                DirectMTLSChannel.allowedMethod(for: blocked.0, body: blocked.1, bearer: blocked.2) == nil,
                "should block disallowed path: \(blocked.0)"
            )
        }

        // 9f. requireClientCertificate == true strictly fails closed with GateError.mtlsNotConfigured when identity/endpoint/pin invalid
        for badCfg in [
            MTLSConfiguration(endpoint: "https://hermes.example.com", serverCertSHA256Pin: "", requireClientCertificate: true),
            MTLSConfiguration(endpoint: "http://hermes.example.com", serverCertSHA256Pin: "", requireClientCertificate: true),
            MTLSConfiguration(endpoint: "https://hermes.example.com", serverCertSHA256Pin: "badpin", requireClientCertificate: true)
        ] {
            do {
                _ = try DirectMTLSChannel(configuration: badCfg)
                fatalError("expected GateError.mtlsNotConfigured")
            } catch GateError.mtlsNotConfigured {
                // Expected fail-closed
            }
        }

        // 9g. requireClientCertificate == false allows valid HTTPS endpoints without client cert, still rejects invalid endpoint/pin
        let httpsOnlyChannel = try DirectMTLSChannel(
            configuration: MTLSConfiguration(
                endpoint: "https://hermes.example.com:8443/",
                serverCertSHA256Pin: "",
                requireClientCertificate: false
            )
        )
        precondition(httpsOnlyChannel.baseURL.absoluteString == "https://hermes.example.com:8443")
        httpsOnlyChannel.invalidate()

        let httpsPinnedChannel = try DirectMTLSChannel(
            configuration: MTLSConfiguration(
                endpoint: "https://hermes.example.com",
                serverCertSHA256Pin: colonUpper,
                requireClientCertificate: false
            )
        )
        precondition(httpsPinnedChannel.baseURL.absoluteString == "https://hermes.example.com")
        // 作废后的通道发请求 / 开 WebSocket 只能报错，不能让系统 abort
        httpsPinnedChannel.detachForNetworkChange()
        do { _ = try await httpsPinnedChannel.call("/api/status"); fatalError("expected unavailable") } catch GateError.unavailable {}
        do { _ = try await httpsPinnedChannel.openWebSocket(bearer: "b", ticket: "t"); fatalError("expected unavailable") } catch GateError.unavailable {}
        httpsPinnedChannel.invalidate()

        for badOptionalCfg in [
            MTLSConfiguration(endpoint: "", serverCertSHA256Pin: "", requireClientCertificate: false),
            MTLSConfiguration(endpoint: "http://hermes.example.com", serverCertSHA256Pin: "", requireClientCertificate: false),
            MTLSConfiguration(endpoint: "https://hermes.example.com/api", serverCertSHA256Pin: "", requireClientCertificate: false),
            MTLSConfiguration(endpoint: "https://hermes.example.com", serverCertSHA256Pin: "badpin", requireClientCertificate: false)
        ] {
            do {
                _ = try DirectMTLSChannel(configuration: badOptionalCfg)
                fatalError("expected GateError.mtlsNotConfigured for invalid endpoint/pin even when requireClientCertificate == false")
            } catch GateError.mtlsNotConfigured {
                // Expected validation rejection
            }
        }

        // 9h. MTLSConfigStore persistence & Gateway fail-closed behavior when client cert is required but missing
        MTLSConfigStore.save(MTLSConfiguration(
            endpoint: "https://hermes.example.com:8443/",
            serverCertSHA256Pin: colonUpper,
            requireClientCertificate: false
        ))
        let savedOptional = MTLSConfigStore.load()
        precondition(savedOptional.endpoint == "https://hermes.example.com:8443" && savedOptional.serverCertSHA256Pin == rawHex64 && !savedOptional.requireClientCertificate)

        MTLSConfigStore.save(MTLSConfiguration(
            endpoint: "https://hermes.example.com:8443/",
            serverCertSHA256Pin: colonUpper,
            requireClientCertificate: true
        ))
        let savedMTLS = MTLSConfigStore.load()
        precondition(savedMTLS.endpoint == "https://hermes.example.com:8443" && savedMTLS.serverCertSHA256Pin == rawHex64 && savedMTLS.requireClientCertificate)

        let mtlsGW = Gateway()
        mtlsGW.fixtureCredentials = Credentials(
            access_token: "tok-mtls",
            refresh_token: "ref-mtls",
            provider: "self-hosted",
            expires_at: Date().timeIntervalSince1970 + 3600
        )

        do {
            _ = try await mtlsGW.probeConnection()
            fatalError("expected GateError.mtlsNotConfigured from probeConnection")
        } catch GateError.mtlsNotConfigured {}

        do {
            _ = try await mtlsGW.probeDirectMTLS()
            fatalError("expected GateError.mtlsNotConfigured from probeDirectMTLS")
        } catch GateError.mtlsNotConfigured {}

        do {
            _ = try await mtlsGW.list(archived: true)
            fatalError("expected GateError.mtlsNotConfigured from privateRead")
        } catch GateError.mtlsNotConfigured {}

        do {
            _ = try await mtlsGW.testDialStreamID()
            fatalError("expected GateError.mtlsNotConfigured from dial")
        } catch GateError.mtlsNotConfigured {}

        do {
            try await mtlsGW.turn("直连未配置不应放行") { _ in }
            fatalError("expected GateError.mtlsNotConfigured from turn")
        } catch GateError.mtlsNotConfigured {}

        mtlsGW.reloadTransport()
        precondition(mtlsGW.lastDiagnosticNote?.contains("transport.direct_mtls") == true)
        print("PASS HTTPS+mTLS config/legacy decode, requireClientCertificate true/false, effectiveAuthRoot, path allowlist, X.509 expiry parse, and fail-closed isolation")

        try await cloudSyncProbes()
        try perfProbes()
        try await documentProbes()
        try await v210AuditRegressionProbes()
        try composerStackProbes()
        try channelArchiveProbes()
        try taskThreadProbes()
    }

    // MARK: - 2.0.0 Cloud Sync Probes

    @MainActor static func cloudSyncProbes() async throws {
        let syncPath = DirectMTLSChannel.cloudSyncStatePath
        precondition(syncPath == "/api/ultron-sync/state")

        // 10a. Whitelist: GET (empty body) / PUT (non-empty body), bearer mandatory, nothing else.
        precondition(DirectMTLSChannel.allowedMethod(for: syncPath, body: "", bearer: "tok") == "GET")
        precondition(DirectMTLSChannel.allowedMethod(for: syncPath, body: "{}", bearer: "tok") == "PUT")
        precondition(DirectMTLSChannel.allowedMethod(for: syncPath, body: "", bearer: "") == nil)
        precondition(DirectMTLSChannel.allowedMethod(for: syncPath, body: "{}", bearer: "") == nil)
        precondition(DirectMTLSChannel.isAllowed(method: "GET", path: syncPath, body: "", bearer: "tok"))
        precondition(DirectMTLSChannel.isAllowed(method: "put", path: syncPath, body: "{}", bearer: "tok"))
        for blocked in [
            ("GET", syncPath, "{}", "tok"),
            ("PUT", syncPath, "", "tok"),
            ("PUT", syncPath, "{}", ""),
            ("GET", syncPath, "", ""),
            ("POST", syncPath, "{}", "tok"),
            ("DELETE", syncPath, "", "tok"),
            ("PATCH", syncPath, "{}", "tok"),
            ("GET", syncPath + "?all=1", "", "tok"),
            ("GET", "/api/ultron-sync", "", "tok"),
            ("PUT", "/api/ultron-sync/state/../x", "{}", "tok"),
            ("PUT", "/api/ultron-trash", "{}", "tok"),
            ("PUT", "/api/status", "{}", "tok"),
            ("GET", "/auth/native/token", "", "")
        ] {
            precondition(
                !DirectMTLSChannel.isAllowed(method: blocked.0, path: blocked.1, body: blocked.2, bearer: blocked.3),
                "should block \(blocked.0) \(blocked.1)"
            )
        }
        precondition(DirectMTLSChannel.allowedMethod(for: syncPath + "?all=1", body: "", bearer: "tok") == nil)
        precondition(DirectMTLSChannel.isAllowed(method: "POST", path: "/auth/native/token", body: "{}", bearer: ""))
        precondition(DirectMTLSChannel.isAllowed(method: "GET", path: "/api/ultron-trash", body: "", bearer: "tok"))
        print("PASS /api/ultron-sync/state GET/PUT whitelist, bearer required, method override strict")

        // 10b. Gateway fetch/push: one silent 401 refresh, empty body rejected, 409 surfaced as conflict.
        let authGW = Gateway()
        authGW.fixtureCredentials = Credentials(
            access_token: "tok-old", refresh_token: "ref-1", provider: "self-hosted",
            expires_at: Date().timeIntervalSince1970 + 3600
        )
        var syncCalls: [String] = []
        var refreshCalls = 0
        authGW.fixtureHTTP = { path, body, bearer, _ in
            if path == "/auth/native/refresh" {
                refreshCalls += 1
                return Data(#"{"access_token":"tok-new","refresh_token":"ref-2","provider":"self-hosted","expires_at":9999999999}"#.utf8)
            }
            precondition(path == syncPath)
            syncCalls.append((body.isEmpty ? "GET " : "PUT ") + bearer)
            if bearer == "tok-old" { throw GateError.denied }
            if !body.isEmpty { throw CloudSyncTransportError.conflict(Data(#"{"revision":9}"#.utf8)) }
            return Data(#"{"revision":4,"tasks":[]}"#.utf8)
        }
        let fetched = try await authGW.fetchCloudState()
        let fetchedPayload = try CloudSyncPayload.decode(from: fetched)
        precondition(fetchedPayload.revision == 4)
        precondition(syncCalls == ["GET tok-old", "GET tok-new"] && refreshCalls == 1)
        precondition(authGW.lastDiagnosticNote?.contains("sync.pull.ok") == true)
        do {
            _ = try await authGW.pushCloudState("")
            fatalError("expected empty PUT body to be rejected")
        } catch GateError.invalid {}
        do {
            _ = try await authGW.pushCloudState("{}")
            fatalError("expected 409 conflict")
        } catch CloudSyncTransportError.conflict(let current) {
            precondition(CloudSyncPayload.acknowledgement(from: current)?.revision == 9)
        }
        precondition(refreshCalls == 1)
        let deniedGW = Gateway()
        deniedGW.fixtureCredentials = Credentials(
            access_token: "tok-x", refresh_token: "", provider: "self-hosted",
            expires_at: Date().timeIntervalSince1970 + 3600
        )
        deniedGW.fixtureHTTP = { _, _, _, _ in throw GateError.denied }
        do {
            _ = try await deniedGW.fetchCloudState()
            fatalError("expected denied without refresh token")
        } catch GateError.denied {}
        print("PASS fetchCloudState/pushCloudState single-flight 401 refresh, empty-body guard, 409 conflict passthrough")

        // 10c. CloudSyncPayload codec: round trip, tolerant decode, envelope, ack, lossy arrays.
        let stamp = Date(timeIntervalSince1970: 1_800_000_000.123)
        let payload = CloudSyncPayload(
            revision: 7,
            updatedAt: CloudSyncPayload.isoString(from: stamp),
            channels: [ChannelProfile(id: "s1", name: "旅行", icon: "airplane", tint: .slate, isPrimary: false, updatedAt: stamp, defaultTone: .concise, channelRules: ["先给结论"])],
            tasks: [UltronTask(title: "订机票", status: .awaitingReview, channelID: "s1", createdAt: stamp, updatedAt: stamp, isStarred: true)],
            memories: [MemoryEntry(category: .life, text: "咖啡偏爱浅烘", updatedAt: stamp, provenance: MemoryProvenance(channelName: "旅行", snippet: "浅烘"))],
            defaultTone: .companion,
            quietHours: SleepSchedule(bedtimeMinutes: 23 * 60, wakeMinutes: 7 * 60, gentleReminderEnabled: true)
        )
        let encoded = try payload.encodedJSONString()
        let decoded = try CloudSyncPayload.decode(from: Data(encoded.utf8))
        precondition(decoded == payload, "CloudSyncPayload round trip must be lossless")
        precondition(decoded.hasSameContent(as: payload) && !decoded.isEmpty)
        let empty = try CloudSyncPayload.decode(from: Data(#"{"revision":0}"#.utf8))
        precondition(empty.revision == 0 && empty.isEmpty && empty.defaultTone == .warm && empty.quietHours == SleepSchedule())
        let enveloped = try CloudSyncPayload.decode(from: Data(("{\"revision\":12,\"state\":" + encoded + "}").utf8))
        precondition(enveloped.revision == 12 && enveloped.tasks.first?.title == "订机票")
        let lossy = try CloudSyncPayload.decode(from: Data(#"{"revision":3,"tasks":[{"bogus":1},5,"x",{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"有效","status":"active","createdAt":"2027-01-01T00:00:00Z","updatedAt":"2027-01-01T00:00:00Z","isStarred":false}],"defaultTone":"unknown","extra":{"a":1}}"#.utf8))
        precondition(lossy.revision == 3 && lossy.tasks.count == 1 && lossy.tasks[0].title == "有效" && lossy.defaultTone == .warm)
        precondition(CloudSyncPayload.acknowledgement(from: Data(#"{"revision":5,"updatedAt":"x"}"#.utf8))?.revision == 5)
        precondition(CloudSyncPayload.acknowledgement(from: Data(#"{"ok":true}"#.utf8)) == nil)
        precondition((try? CloudSyncPayload.decode(from: Data("[]".utf8))) == nil)
        print("PASS CloudSyncPayload encode/decode round trip, tolerant + lossy decode, envelope and ack parsing")

        // 10d. Three-way merge: newest edit wins, one-sided deletions stick, unknown base never drops data.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let keep = UltronTask(title: "保留", createdAt: t0, updatedAt: t0)
        let deletedLocally = UltronTask(title: "本机已删", createdAt: t0, updatedAt: t0)
        var edited = UltronTask(title: "两端编辑", createdAt: t0, updatedAt: t0)
        let base = CloudSyncPayload(revision: 1, tasks: [keep, deletedLocally, edited])
        var localEdited = edited
        localEdited.title = "本机旧编辑"
        localEdited.updatedAt = t0.addingTimeInterval(10)
        edited.title = "远端新编辑"
        edited.updatedAt = t0.addingTimeInterval(20)
        let addedRemotely = UltronTask(title: "远端新增", createdAt: t0.addingTimeInterval(30), updatedAt: t0.addingTimeInterval(30))
        let local = CloudSyncPayload(revision: 1, tasks: [keep, localEdited], defaultTone: .concise)
        let remote = CloudSyncPayload(revision: 2, tasks: [keep, deletedLocally, edited, addedRemotely])
        let merged = CloudSyncPayload.merge(base: base, local: local, remote: remote)
        precondition(merged.revision == 2)
        precondition(Set(merged.tasks.map(\.title)) == ["保留", "远端新编辑", "远端新增"], "merge: \(merged.tasks.map(\.title))")
        precondition(merged.defaultTone == .concise)
        let union = CloudSyncPayload.merge(base: nil, local: local, remote: remote)
        precondition(union.tasks.count == 4)
        let documentBaseline = CloudSyncPayload(
            revision: 3,
            documents: [UltronDocument(title: "本地文档", content: "初稿")]
        )
        var changedDocument = documentBaseline
        changedDocument.documents[0].content = "本地新稿"
        precondition(!CloudSyncEngine.localNeedsMerge(
            local: documentBaseline,
            base: documentBaseline,
            hasPendingChanges: false,
            payloadBudgetExceeded: false
        ))
        precondition(CloudSyncEngine.localNeedsMerge(
            local: documentBaseline,
            base: documentBaseline,
            hasPendingChanges: false,
            payloadBudgetExceeded: true
        ))
        precondition(CloudSyncEngine.localNeedsMerge(
            local: changedDocument,
            base: documentBaseline,
            hasPendingChanges: false,
            payloadBudgetExceeded: false
        ))
        print("PASS three-way merge: newest edit wins, one-sided deletion sticks, base-less union keeps data")

        // 10e. CloudSyncEngine end to end across two devices sharing a fake VPS (seed, apply, conflict merge, deletion, offline).
        let server = FakeSyncServer()
        func device() -> (Gateway, ChannelStore, TaskStore, MemoryStore, LifeRhythmStore, CloudSyncEngine) {
            let gw = Gateway()
            gw.fixtureCredentials = Credentials(
                access_token: "tok-sync", refresh_token: "ref-sync", provider: "self-hosted",
                expires_at: Date().timeIntervalSince1970 + 3600
            )
            gw.fixtureHTTP = { path, body, bearer, _ in try server.handle(path: path, body: body, bearer: bearer) }
            let engine = CloudSyncEngine(inMemory: true)
            engine.debounceInterval = .milliseconds(5)
            return (gw, ChannelStore(inMemory: true), TaskStore(inMemory: true), MemoryStore(inMemory: true), LifeRhythmStore(inMemory: true), engine)
        }
        let (gwA, chA, tkA, memA, rhA, engA) = device()
        let (gwB, chB, tkB, memB, rhB, engB) = device()
        engA.attach(gateway: gwA, channels: chA, tasks: tkA, memory: memA, rhythm: rhA)
        engB.attach(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
        precondition(engA.status == .idle && engA.statusSummary == "尚未同步")

        // Seed: VPS empty (revision 0), device A has data -> pull pushes it up.
        chA.ensurePrimaryChannel(binding: "s-main")
        chA.upsert(ChannelProfile(id: "s-travel", name: "东京出行", icon: "airplane", tint: .slate))
        tkA.addTask(title: "买咖啡豆")
        memA.add(category: .life, text: "咖啡偏爱浅烘水洗")
        memA.defaultTone = .concise
        rhA.schedule = SleepSchedule(bedtimeMinutes: 23 * 60 + 45, wakeMinutes: 7 * 60)
        precondition(engA.hasPendingChanges)
        await engA.pull(gateway: gwA, channels: chA, tasks: tkA, memory: memA, rhythm: rhA)
        precondition(server.revision == 1 && engA.revision == 1 && !engA.hasPendingChanges)
        precondition(engA.statusSummary == "已同步至 VPS")
        if case .synced = engA.status {} else { fatalError("expected synced") }

        // Device B (empty) pulls and silently applies everything, without echoing a push.
        await engB.pull(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
        precondition(engB.revision == 1 && !engB.hasPendingChanges && server.puts == 1)
        precondition(chB.primaryProfile()?.id == "s-main" && chB.primaryProfile()?.name == "全部")
        precondition(chB.profile(for: "s-travel")?.name == "东京出行")
        precondition(tkB.tasks.map(\.title) == ["买咖啡豆"] && memB.entries.first?.text == "咖啡偏爱浅烘水洗")
        precondition(memB.defaultTone == .concise && rhB.schedule.bedtimeMinutes == 23 * 60 + 45)

        // B resolves the task (rev 2); A, still on rev 1, adds a task -> 409 -> 3-way merge -> rev 3.
        guard let coffee = tkB.tasks.first?.id else { fatalError("missing task") }
        tkB.markResolved(coffee)
        await engB.flush(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
        precondition(server.revision == 2 && engB.revision == 2)
        tkA.addTask(title: "订机票")
        await engA.flush(gateway: gwA, channels: chA, tasks: tkA, memory: memA, rhythm: rhA)
        precondition(server.conflicts == 1 && server.revision == 3 && engA.revision == 3 && !engA.hasPendingChanges)
        precondition(Set(tkA.tasks.map(\.title)) == ["买咖啡豆", "订机票"])
        precondition(tkA.tasks.first(where: { $0.id == coffee })?.status == .resolved, "remote resolution must win the merge")

        // B pulls rev 3, then A deletes a task and B converges on the deletion.
        await engB.pull(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
        precondition(engB.revision == 3 && Set(tkB.tasks.map(\.title)) == ["买咖啡豆", "订机票"])
        guard let ticket = tkA.tasks.first(where: { $0.title == "订机票" })?.id else { fatalError("missing ticket") }
        tkA.remove(ticket)
        await engA.flush(gateway: gwA, channels: chA, tasks: tkA, memory: memA, rhythm: rhA)
        await engB.pull(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
        precondition(engB.revision == 4 && tkB.tasks.map(\.title) == ["买咖啡豆"])

        // Offline: no throw, no UI, status .offline, change stays queued and drains on recovery.
        server.offline = true
        memB.add(category: .rule, text: "周末不要安排工作")
        await engB.flush(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
        precondition(engB.status == .offline && engB.statusSummary == "离线暂存" && engB.hasPendingChanges)
        server.offline = false
        await engB.pull(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
        precondition(!engB.hasPendingChanges && server.revision == 5 && engB.revision == 5)
        await engA.pull(gateway: gwA, channels: chA, tasks: tkA, memory: memA, rhythm: rhA)
        precondition(memA.rules.map(\.text) == ["周末不要安排工作"] && engA.revision == 5)

        // Debounced push (hooks only, no flush) lands after the debounce window.
        tkA.addTask(title: "整理收据")
        try await Task.sleep(for: .milliseconds(250))
        precondition(server.revision == 6 && !engA.hasPendingChanges, "debounced push should have landed")

        // First contact: a device upgrading with its own local data merges (union) instead of being overwritten.
        let (gwC, chC, tkC, memC, rhC, engC) = device()
        tkC.addTask(title: "本机独有任务")
        await engC.pull(gateway: gwC, channels: chC, tasks: tkC, memory: memC, rhythm: rhC)
        precondition(Set(tkC.tasks.map(\.title)) == ["买咖啡豆", "整理收据", "本机独有任务"], "first contact: \(tkC.tasks.map(\.title))")
        precondition(memC.defaultTone == .concise && server.revision == 7 && engC.revision == 7 && !engC.hasPendingChanges)

        // Placeholder cleanup keeps primary + customized channels only.
        chA.upsert(ChannelProfile(id: "s-blank", name: "", icon: "sparkles"))
        precondition(chA.clearAllNonCustomIfNeeded() == 1 && chA.profile(for: "s-blank") == nil && chA.primaryProfile() != nil)
        print("PASS CloudSyncEngine seed, silent apply, 409 three-way merge, deletion convergence, offline queue, debounce, Duet primary channel")

        try await codexRegressionProbes()
    }

    // MARK: - 2.0.0 Codex Final Audit Regression Probes

    @MainActor static func codexRegressionProbes() async throws {
        let syncPath = DirectMTLSChannel.cloudSyncStatePath

        func makeIsolatedSuite() -> (String, UserDefaults) {
            let name = "app.zhaoxi.ultron.codex.probe.\(UUID().uuidString)"
            return (name, UserDefaults(suiteName: name)!)
        }

        func makeGateway(handler: @escaping (_ path: String, _ body: String, _ bearer: String, _ ticket: String) async throws -> Data) -> Gateway {
            let gw = Gateway()
            gw.fixtureCredentials = Credentials(
                access_token: "tok-sync", refresh_token: "ref-sync", provider: "self-hosted",
                expires_at: Date().timeIntervalSince1970 + 3600
            )
            gw.fixtureHTTP = handler
            return gw
        }

        // 11a. P0 #1: Distinguish authoritative snapshots vs partial responses; partial 409 auto-GETs full doc; partial GET is rejected.
        let snapEmptyRev0 = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":0}"#.utf8))
        let snapRevOnly = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":9}"#.utf8))
        let snapPartialTasks = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":4,"tasks":[]}"#.utf8))
        let snapOkFalse = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"ok":false}"#.utf8))
        let snapFull = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":9,"channels":[],"tasks":[],"memories":[]}"#.utf8))
        let snapEnvelope = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":9,"state":{"channels":[],"tasks":[],"memories":[]}}"#.utf8))
        precondition(snapEmptyRev0.isAuthoritative)
        precondition(!snapRevOnly.isAuthoritative)
        precondition(!snapPartialTasks.isAuthoritative)
        precondition(!snapOkFalse.isAuthoritative)
        precondition(snapFull.isAuthoritative)
        precondition(snapEnvelope.isAuthoritative)
        precondition((try? CloudSyncPayload.decodeAuthoritative(from: Data(#"{"revision":9}"#.utf8))) == nil)
        precondition((try? CloudSyncPayload.decodeAuthoritative(from: Data(#"{"revision":4,"tasks":[]}"#.utf8))) == nil)
        precondition((try? CloudSyncPayload.decodeAuthoritative(from: Data(#"{"ok":false}"#.utf8))) == nil)

        do {
            let srv = FakeSyncServer()
            srv.partialConflictBody = true
            let gw1 = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
            let gw2 = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
            let ch1 = ChannelStore(inMemory: true), tk1 = TaskStore(inMemory: true), mem1 = MemoryStore(inMemory: true), rh1 = LifeRhythmStore(inMemory: true)
            let ch2 = ChannelStore(inMemory: true), tk2 = TaskStore(inMemory: true), mem2 = MemoryStore(inMemory: true), rh2 = LifeRhythmStore(inMemory: true)
            let eng1 = CloudSyncEngine(inMemory: true), eng2 = CloudSyncEngine(inMemory: true)
            eng1.attach(gateway: gw1, channels: ch1, tasks: tk1, memory: mem1, rhythm: rh1)
            eng2.attach(gateway: gw2, channels: ch2, tasks: tk2, memory: mem2, rhythm: rh2)

            tk1.addTask(title: "保留任务")
            tk1.addTask(title: "A原有任务")
            await eng1.pull(gateway: gw1, channels: ch1, tasks: tk1, memory: mem1, rhythm: rh1)
            await eng2.pull(gateway: gw2, channels: ch2, tasks: tk2, memory: mem2, rhythm: rh2)
            precondition(srv.revision == 1 && tk2.tasks.count == 2)

            // Device 2 advances server to rev 2.
            tk2.addTask(title: "B新任务")
            await eng2.flush(gateway: gw2, channels: ch2, tasks: tk2, memory: mem2, rhythm: rh2)
            precondition(srv.revision == 2)

            // Device 1 (still on rev 1) pushes -> receives partial 409 `{"revision":2}` -> must auto-GET full doc & preserve all tasks!
            let getsBefore = srv.gets
            tk1.addTask(title: "A新任务")
            await eng1.flush(gateway: gw1, channels: ch1, tasks: tk1, memory: mem1, rhythm: rh1)
            precondition(srv.conflicts == 1 && srv.gets == getsBefore + 1, "partial 409 must trigger full GET")
            precondition(srv.revision == 3 && eng1.revision == 3 && !eng1.hasPendingChanges)
            precondition(Set(tk1.tasks.map(\.title)) == ["保留任务", "A原有任务", "B新任务", "A新任务"])

            // Partial GET response `{"revision":9}` must be rejected cleanly without wiping local stores.
            let badGetGW = makeGateway { path, body, _, _ in
                precondition(path == syncPath && body.isEmpty)
                return Data(#"{"revision":9}"#.utf8)
            }
            await eng1.pull(gateway: badGetGW, channels: ch1, tasks: tk1, memory: mem1, rhythm: rh1)
            precondition(eng1.status == .offline && eng1.revision == 3 && tk1.tasks.count == 4)
        }
        print("PASS P0 #1 partial 409 auto-GET recovery & partial GET rejection")

        // Records a newer build wrote (unknown enum values) must never be merged away or overwritten.
        do {
            let srv = FakeSyncServer()
            let gw = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
            let ch = ChannelStore(inMemory: true), tk = TaskStore(inMemory: true), mem = MemoryStore(inMemory: true), rh = LifeRhythmStore(inMemory: true)
            let eng = CloudSyncEngine(inMemory: true)
            tk.addTask(title: "旧任务")
            await eng.pull(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(srv.revision == 1 && eng.revision == 1)

            var tasks = srv.document["tasks"] as! [[String: Any]]
            var future = tasks[0]
            future["id"] = UUID().uuidString
            future["status"] = "from-a-newer-build"
            tasks.append(future)
            srv.document["tasks"] = tasks
            srv.revision = 2
            srv.document["revision"] = 2

            await eng.pull(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(eng.status == .offline && eng.revision == 1 && tk.tasks.count == 1)
            precondition(eng.statusSummary == CloudSyncUnreadableData.notice)

            tk.addTask(title: "本地新任务")
            await eng.flush(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            eng.schedulePush(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            await eng.flush(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(srv.conflicts >= 1 && srv.puts == 1 && srv.revision == 2 && eng.hasPendingChanges)
            precondition((srv.document["tasks"] as! [[String: Any]]).count == 2 && tk.tasks.count == 2)

            // Once the snapshot is readable again, sync resumes and the notice clears.
            tasks[1]["status"] = "active"
            srv.document["tasks"] = tasks
            await eng.pull(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(eng.status != .offline && eng.syncWarning == nil && tk.tasks.count == 3 && !eng.hasPendingChanges)
        }
        print("PASS unreadable cloud records pause sync instead of being deleted")

        // 11b. P0 #2: Failed first-contact migration merge & empty-server reseeding persist dirty flag before PUT.
        do {
            let (suiteName, suite) = makeIsolatedSuite()
            defer { suite.removePersistentDomain(forName: suiteName) }

            let srv = FakeSyncServer()
            // Another device already seeded the VPS with rev 1.
            let gwRemote = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
            let chR = ChannelStore(inMemory: true), tkR = TaskStore(inMemory: true), memR = MemoryStore(inMemory: true), rhR = LifeRhythmStore(inMemory: true)
            let engR = CloudSyncEngine(inMemory: true)
            engR.attach(gateway: gwRemote, channels: chR, tasks: tkR, memory: memR, rhythm: rhR)
            tkR.addTask(title: "云端已有任务")
            await engR.pull(gateway: gwRemote, channels: chR, tasks: tkR, memory: memR, rhythm: rhR)
            precondition(srv.revision == 1)

            // Upgrading device already has local data stored before CloudSync existed (hasPendingChanges == false, base == nil).
            let chUp = ChannelStore(inMemory: false, defaults: suite)
            let tkUp = TaskStore(inMemory: false, defaults: suite)
            let memUp = MemoryStore(inMemory: false, defaults: suite)
            let rhUp = LifeRhythmStore(inMemory: false, defaults: suite)
            tkUp.addTask(title: "本机既有任务")
            let engUp = CloudSyncEngine(inMemory: false, defaults: suite)
            precondition(!engUp.hasPendingChanges && engUp.revision == 0)

            // First-contact pull gets rev 1, merges locally, but PUT fails!
            srv.failNextPut = true
            let gwUp = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
            await engUp.pull(gateway: gwUp, channels: chUp, tasks: tkUp, memory: memUp, rhythm: rhUp)
            precondition(engUp.status == .offline && engUp.hasPendingChanges && engUp.revision == 0)
            precondition(Set(tkUp.tasks.map(\.title)) == ["本机既有任务", "云端已有任务"])

            // Remote device advances server to rev 2 before upgrading device relaunches.
            tkR.addTask(title: "远端并发新增")
            await engR.flush(gateway: gwRemote, channels: chR, tasks: tkR, memory: memR, rhythm: rhR)
            precondition(srv.revision == 2)

            // Simulate relaunch: fresh engine & stores reading from same UserDefaults suite.
            let chRe = ChannelStore(inMemory: false, defaults: suite)
            let tkRe = TaskStore(inMemory: false, defaults: suite)
            let memRe = MemoryStore(inMemory: false, defaults: suite)
            let rhRe = LifeRhythmStore(inMemory: false, defaults: suite)
            let engRe = CloudSyncEngine(inMemory: false, defaults: suite)
            precondition(engRe.hasPendingChanges, "dirty flag must survive failed first-contact upload across relaunch")
            await engRe.pull(gateway: gwUp, channels: chRe, tasks: tkRe, memory: memRe, rhythm: rhRe)
            precondition(!engRe.hasPendingChanges && engRe.revision == 3 && srv.revision == 3)
            precondition(Set(tkRe.tasks.map(\.title)) == ["本机既有任务", "云端已有任务", "远端并发新增"])

            // Empty-server reseeding PUT failure also persists dirty flag.
            let emptySrv = FakeSyncServer()
            emptySrv.failNextPut = true
            let gwSeed = makeGateway { path, body, bearer, _ in try emptySrv.handle(path: path, body: body, bearer: bearer) }
            let tkSeed = TaskStore(inMemory: true)
            tkSeed.addTask(title: "空仓补种任务")
            let engSeed = CloudSyncEngine(inMemory: true)
            precondition(!engSeed.hasPendingChanges)
            await engSeed.pull(gateway: gwSeed, channels: ChannelStore(inMemory: true), tasks: tkSeed, memory: MemoryStore(inMemory: true), rhythm: LifeRhythmStore(inMemory: true))
            precondition(engSeed.status == .offline && engSeed.hasPendingChanges && emptySrv.revision == 0)
            await engSeed.flush(gateway: gwSeed, channels: ChannelStore(inMemory: true), tasks: tkSeed, memory: MemoryStore(inMemory: true), rhythm: LifeRhythmStore(inMemory: true))
            precondition(!engSeed.hasPendingChanges && engSeed.revision == 1 && emptySrv.revision == 1)
        }
        print("PASS P0 #2 failed first-contact merge & empty-server reseeding retain dirty flag")

        // 11c. P0 #3: Namespace isolation & post-logout protection prevent cross-account data leaks.
        do {
            let (suiteName, suite) = makeIsolatedSuite()
            defer { suite.removePersistentDomain(forName: suiteName) }

            let srvA = FakeSyncServer()
            let srvB = FakeSyncServer()
            let srvC = FakeSyncServer()
            let gwA = makeGateway { path, body, bearer, _ in try srvA.handle(path: path, body: body, bearer: bearer) }
            let gwB = makeGateway { path, body, bearer, _ in try srvB.handle(path: path, body: body, bearer: bearer) }
            let gwC = makeGateway { path, body, bearer, _ in try srvC.handle(path: path, body: body, bearer: bearer) }

            // Seed Server C with Account C's existing data.
            let tkSeedC = TaskStore(inMemory: true)
            tkSeedC.addTask(title: "C云端专属任务")
            let engSeedC = CloudSyncEngine(inMemory: true)
            await engSeedC.pull(gateway: gwC, channels: ChannelStore(inMemory: true), tasks: tkSeedC, memory: MemoryStore(inMemory: true), rhythm: LifeRhythmStore(inMemory: true))
            precondition(srvC.revision == 1 && srvC.puts == 1)

            // Shared device stores & persisted engine.
            let ch = ChannelStore(inMemory: false, defaults: suite)
            let tk = TaskStore(inMemory: false, defaults: suite)
            let mem = MemoryStore(inMemory: false, defaults: suite)
            let rh = LifeRhythmStore(inMemory: false, defaults: suite)
            let eng = CloudSyncEngine(inMemory: false, defaults: suite)
            eng.attach(gateway: gwA, channels: ch, tasks: tk, memory: mem, rhythm: rh)

            // Account A syncs private data.
            eng.configureNamespace("https://account-a.example.com")
            precondition(!eng.isProtectingForeignLocalData && eng.activeNamespace == "account-a.example.com")
            tk.addTask(title: "A私密任务")
            mem.add(category: .life, text: "A私密记忆")
            await eng.pull(gateway: gwA, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(srvA.revision == 1 && eng.revision == 1 && !eng.hasPendingChanges)

            // Switch to Account B (empty VPS): must enter protection mode and NEVER upload Account A's data.
            eng.configureNamespace("https://account-b.example.com")
            precondition(eng.isProtectingForeignLocalData && eng.revision == 0 && !eng.hasPendingChanges)
            await eng.pull(gateway: gwB, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(srvB.puts == 0 && srvB.revision == 0, "empty new account must never receive old account data")
            precondition(!eng.isProtectingForeignLocalData && tk.tasks.isEmpty && mem.entries.isEmpty)

            // User actively edits under Account B -> only Account B's edit uploads.
            eng.attach(gateway: gwB, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            tk.addTask(title: "B主动新建任务")
            await eng.flush(gateway: gwB, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(srvB.puts == 1 && srvB.revision == 1 && tk.tasks.map(\.title) == ["B主动新建任务"])

            // Switch to populated Account C -> cloud wins cleanly without union-merging Account B's task.
            eng.configureNamespace("https://account-c.example.com")
            precondition(eng.isProtectingForeignLocalData)
            await eng.pull(gateway: gwC, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(srvC.puts == 1 && eng.revision == 1 && tk.tasks.map(\.title) == ["C云端专属任务"])

            // Logout reset() + re-login to an empty account on the SAME host must also stay protected.
            eng.reset()
            precondition(eng.isProtectingForeignLocalData && eng.activeNamespace == nil)
            let srvSameHostEmpty = FakeSyncServer()
            let gwSameEmpty = makeGateway { path, body, bearer, _ in try srvSameHostEmpty.handle(path: path, body: body, bearer: bearer) }
            eng.configureNamespace("https://account-c.example.com")
            precondition(eng.isProtectingForeignLocalData)
            await eng.pull(gateway: gwSameEmpty, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(srvSameHostEmpty.puts == 0 && srvSameHostEmpty.revision == 0 && tk.tasks.isEmpty)

            // Empty namespace falls back to configured MTLS endpoint host.
            let mtlsSuiteName = "app.zhaoxi.ultron.ns.mtls.\(UUID().uuidString)"
            let mtlsSuite = UserDefaults(suiteName: mtlsSuiteName)!
            MTLSConfigStore.defaults = mtlsSuite
            defer {
                MTLSConfigStore.defaults = .standard
                mtlsSuite.removePersistentDomain(forName: mtlsSuiteName)
            }
            MTLSConfigStore.save(MTLSConfiguration(endpoint: "https://fallback-vps.example.com:8443", serverCertSHA256Pin: "", requireClientCertificate: false))
            precondition(CloudSyncEngine.normalizedNamespace("") == "fallback-vps.example.com:8443")
        }
        print("PASS P0 #3 namespace isolation, cross-account protection, post-logout guard & empty-namespace host fallback")

        // 11d. P0 #5: Server revision rollback (backup restore) does conservative union merge instead of overwriting cloud.
        do {
            let srv = FakeSyncServer()
            let gw = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
            let ch = ChannelStore(inMemory: true), tk = TaskStore(inMemory: true), mem = MemoryStore(inMemory: true), rh = LifeRhythmStore(inMemory: true)
            let eng = CloudSyncEngine(inMemory: true)
            eng.attach(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)

            let t0 = Date(timeIntervalSince1970: 1_800_000_000)
            tk.addTask(title: "原始任务")
            await eng.pull(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh) // rev 1
            tk.addTask(title: "本地较新任务")
            await eng.flush(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh) // rev 2
            tk.addTask(title: "本地最新任务")
            await eng.flush(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh) // rev 3
            precondition(eng.revision == 3 && srv.revision == 3)

            // Simulate VPS restored from an earlier Drive backup at rev 2 containing a restored-only task.
            let backupPayload = CloudSyncPayload(
                revision: 2,
                updatedAt: CloudSyncPayload.isoString(from: t0),
                channels: ch.exportProfiles(),
                tasks: [
                    tk.tasks.first(where: { $0.title == "原始任务" })!,
                    UltronTask(title: "备份恢复出的任务", createdAt: t0, updatedAt: t0)
                ],
                memories: [],
                defaultTone: .warm,
                quietHours: rh.schedule
            )
            let backupDict = try JSONSerialization.jsonObject(with: backupPayload.encodedData()) as! [String: Any]
            srv.revision = 2
            srv.document = backupDict

            await eng.pull(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(eng.revision == 3 && srv.revision == 3 && !eng.hasPendingChanges)
            precondition(Set(tk.tasks.map(\.title)) == ["原始任务", "本地较新任务", "本地最新任务", "备份恢复出的任务"])
        }
        print("PASS P0 #5 server revision rollback conservative union merge")

        // 11e. P1 #6: Relaunch date precision alignment (legacy whole-second .iso8601 + new fractional ISO) never resurrects deleted items.
        do {
            let (suiteName, suite) = makeIsolatedSuite()
            defer { suite.removePersistentDomain(forName: suiteName) }

            let srv = FakeSyncServer()
            let gwA = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
            let gwB = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }

            let chA = ChannelStore(inMemory: false, defaults: suite)
            let tkA = TaskStore(inMemory: false, defaults: suite)
            let memA = MemoryStore(inMemory: false, defaults: suite)
            let rhA = LifeRhythmStore(inMemory: false, defaults: suite)
            let engA = CloudSyncEngine(inMemory: false, defaults: suite)

            // Seed task & memory with explicit sub-second timestamps (.456s).
            let subsec = Date(timeIntervalSince1970: 1_800_000_123.456)
            let taskID = UUID()
            let memID = UUID()
            tkA.applyCloudTasks([UltronTask(id: taskID, title: "待删任务", createdAt: subsec, updatedAt: subsec)])
            memA.applyCloudState(entries: [MemoryEntry(id: memID, category: .life, text: "待删记忆", updatedAt: subsec)], defaultTone: .warm)
            await engA.pull(gateway: gwA, channels: chA, tasks: tkA, memory: memA, rhythm: rhA)
            precondition(srv.revision == 1 && engA.revision == 1)

            // Rewrite local stores in legacy whole-second `.iso8601` format (dropping .456s) to test worst-case upgrade relaunch.
            let legacyEnc = JSONEncoder()
            legacyEnc.dateEncodingStrategy = .iso8601
            suite.set(try legacyEnc.encode(tkA.exportTasks()), forKey: TaskStore.storageKey)
            suite.set(try legacyEnc.encode(memA.exportEntries()), forKey: MemoryStore.storageKey)

            // Device B pulls rev 1, deletes both the task and the memory, and pushes rev 2.
            let chB = ChannelStore(inMemory: true), tkB = TaskStore(inMemory: true), memB = MemoryStore(inMemory: true), rhB = LifeRhythmStore(inMemory: true)
            let engB = CloudSyncEngine(inMemory: true)
            engB.attach(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
            await engB.pull(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
            tkB.remove(taskID)
            memB.remove(id: memID)
            await engB.flush(gateway: gwB, channels: chB, tasks: tkB, memory: memB, rhythm: rhB)
            precondition(srv.revision == 2)

            // Device A relaunches (reloading legacy whole-second task & memory from disk, fractional base from disk),
            // makes an unrelated edit so 3-way merge runs, and pulls rev 2.
            let chRe = ChannelStore(inMemory: false, defaults: suite)
            let tkRe = TaskStore(inMemory: false, defaults: suite)
            let memRe = MemoryStore(inMemory: false, defaults: suite)
            let rhRe = LifeRhythmStore(inMemory: false, defaults: suite)
            let engRe = CloudSyncEngine(inMemory: false, defaults: suite)
            engRe.attach(gateway: gwA, channels: chRe, tasks: tkRe, memory: memRe, rhythm: rhRe)
            tkRe.addTask(title: "无关新增")
            await engRe.pull(gateway: gwA, channels: chRe, tasks: tkRe, memory: memRe, rhythm: rhRe)
            precondition(engRe.revision == 3 && !engRe.hasPendingChanges)
            precondition(tkRe.tasks.map(\.title) == ["无关新增"], "deleted task must not resurrect: \(tkRe.tasks.map(\.title))")
            precondition(memRe.entries.isEmpty, "deleted memory must not resurrect: \(memRe.entries.map(\.text))")
        }
        print("PASS P1 #6 whole-second precision normalization prevents post-relaunch deletion resurrection")

        // 11f. P1 #7: Logout reset() invalidates in-flight sync tasks so stale responses never write back.
        do {
            let ch = ChannelStore(inMemory: true), tk = TaskStore(inMemory: true), mem = MemoryStore(inMemory: true), rh = LifeRhythmStore(inMemory: true)
            let eng = CloudSyncEngine(inMemory: true)
            var releaseFetch: CheckedContinuation<Void, Never>?
            var fetchStarted = false
            let slowGW = makeGateway { path, body, _, _ in
                precondition(path == syncPath && body.isEmpty)
                fetchStarted = true
                await withCheckedContinuation { cont in
                    releaseFetch = cont
                }
                let stale = CloudSyncPayload(
                    revision: 5,
                    tasks: [UltronTask(title: "旧会话幽灵任务")]
                )
                return try stale.encodedData()
            }

            let pullTask = Task {
                await eng.pull(gateway: slowGW, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            }
            while !fetchStarted {
                await Task.yield()
            }
            // Logout while pull is suspended in-flight.
            eng.reset()
            releaseFetch?.resume()
            await pullTask.value

            precondition(eng.revision == 0 && eng.status == .idle && eng.lastSyncedAt == nil && !eng.hasPendingChanges)
            precondition(tk.tasks.isEmpty, "stale in-flight pull must never repopulate cleared stores")
        }
        print("PASS P1 #7 logout reset() invalidates in-flight sync operations")

        // 11g. P1 #8: Invalid PUT acknowledgements ({"ok":false}, missing/zero/non-advancing revision) are rejected.
        do {
            for badAck in [
                #"{"ok":false}"#,
                #"{"ok":false,"revision":99}"#,
                #"{"ok":true}"#,
                #"{"revision":0}"#,
                #"{"revision":-1}"#,
                #"{"error":"write_failed","revision":5}"#
            ] {
                precondition(CloudSyncPayload.acknowledgement(from: Data(badAck.utf8)) == nil, "should reject ack: \(badAck)")
                let gwBad = makeGateway { path, body, _, _ in
                    precondition(path == syncPath && !body.isEmpty)
                    return Data(badAck.utf8)
                }
                let ch = ChannelStore(inMemory: true), tk = TaskStore(inMemory: true), mem = MemoryStore(inMemory: true), rh = LifeRhythmStore(inMemory: true)
                let eng = CloudSyncEngine(inMemory: true)
                eng.attach(gateway: gwBad, channels: ch, tasks: tk, memory: mem, rhythm: rh)
                tk.addTask(title: "待确认任务")
                await eng.flush(gateway: gwBad, channels: ch, tasks: tk, memory: mem, rhythm: rh)
                precondition(eng.status == .offline && eng.revision == 0 && eng.hasPendingChanges, "bad ack \(badAck) must fail offline and keep dirty")
            }

            // Also reject non-advancing revision (server returns revision == sentBaseRevision).
            let srv = FakeSyncServer()
            let gwNormal = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
            let ch = ChannelStore(inMemory: true), tk = TaskStore(inMemory: true), mem = MemoryStore(inMemory: true), rh = LifeRhythmStore(inMemory: true)
            let eng = CloudSyncEngine(inMemory: true)
            eng.attach(gateway: gwNormal, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            tk.addTask(title: "首条")
            await eng.pull(gateway: gwNormal, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(eng.revision == 1)

            let gwSameRev = makeGateway { _, _, _, _ in Data(#"{"revision":1}"#.utf8) }
            tk.addTask(title: "次条")
            await eng.flush(gateway: gwSameRev, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(eng.status == .offline && eng.revision == 1 && eng.hasPendingChanges)
        }
        print("PASS P1 #8 invalid PUT acknowledgements rejected cleanly without fabricating revisions")

        // 11h. P1 #9 & #10: Gateway Keychain write failure retry on select() + login vs in-flight refresh race.
        do {
            let gw = Gateway()
            gw.fixtureCredentials = Credentials(
                access_token: "tok-1", refresh_token: "ref-1", provider: "self-hosted",
                expires_at: Date().timeIntervalSince1970 + 3600
            )
            var failVault = true
            var savedSessions: [String?] = []
            gw.fixtureVaultSave = { creds in
                if failVault { throw GateError.unavailable }
                savedSessions.append(creds.lastSession)
            }

            // First select fails in background Keychain write -> dirty stays true.
            try gw.testSelect("sess-A")
            await gw.testWaitForVaultWrites()
            precondition(gw.selected == "sess-A" && gw.credentialsPersistenceDirty)
            precondition(gw.lastDiagnosticNote?.contains("vault.save_failed") == true)

            // Same session re-selected after vault recovers -> must NOT short-circuit; retries persistence and clears dirty!
            failVault = false
            try gw.testSelect("sess-A")
            await gw.testWaitForVaultWrites()
            precondition(!gw.credentialsPersistenceDirty && savedSessions == ["sess-A"])

            // Second identical select when clean -> short-circuits with zero redundant write.
            try gw.testSelect("sess-A")
            await gw.testWaitForVaultWrites()
            precondition(savedSessions == ["sess-A"])
        }

        do {
            // P1 #10: Refresh started before or during login token exchange must NEVER overwrite newer login credentials.
            let gw = Gateway()
            gw.fixtureCredentials = Credentials(
                access_token: "tok-old", refresh_token: "ref-old", provider: "self-hosted",
                expires_at: Date().timeIntervalSince1970 + 10
            )
            var releaseRefresh: CheckedContinuation<Void, Never>?
            var refreshEntered = false
            var releaseLogin: CheckedContinuation<Void, Never>?
            var loginEntered = false
            gw.fixtureHTTP = { path, _, _, _ in
                if path == "/auth/native/refresh" {
                    refreshEntered = true
                    await withCheckedContinuation { cont in
                        releaseRefresh = cont
                    }
                    return Data(#"{"access_token":"tok-stale-refresh","refresh_token":"ref-stale-refresh","provider":"self-hosted","expires_at":9999999999}"#.utf8)
                }
                if path == "/auth/native/token" {
                    loginEntered = true
                    await withCheckedContinuation { cont in
                        releaseLogin = cont
                    }
                    return Data(#"{"access_token":"tok-fresh-login","refresh_token":"ref-fresh-login","provider":"self-hosted","expires_at":9999999999}"#.utf8)
                }
                throw GateError.invalid
            }

            // 1) Start an in-flight refresh on old credentials.
            let oldRefreshTask = Task {
                try await gw.testAccessToken(forceRefresh: true)
            }
            while !refreshEntered { await Task.yield() }

            // 2) Start login token exchange while old refresh is suspended.
            let loginTask = Task {
                try await gw.testExchangeLoginToken(code: "code-1", verifier: "ver-1")
            }
            while !loginEntered { await Task.yield() }

            // 3) Attempting another refresh DURING login token exchange must be cancelled immediately.
            do {
                _ = try await gw.testAccessToken(forceRefresh: true)
                fatalError("expected refresh during in-flight login to cancel")
            } catch GateError.cancelled {}

            // 4) Login completes first, then old refresh resumes later -> old refresh must cancel and NOT overwrite login credentials.
            releaseLogin?.resume()
            try await loginTask.value
            precondition(gw.fixtureCredentials?.access_token == "tok-fresh-login")

            releaseRefresh?.resume()
            do {
                _ = try await oldRefreshTask.value
                fatalError("expected stale refresh to throw GateError.cancelled")
            } catch GateError.cancelled {}
            precondition(gw.fixtureCredentials?.access_token == "tok-fresh-login" && gw.fixtureCredentials?.refresh_token == "ref-fresh-login")
        }
        print("PASS P1 #9 & #10 Gateway Keychain retry on dirty state & login-vs-refresh race immunity")

        // 11i. P1 #13: Cancelled Gateway.list() (both pre-cancelled and mid-flight socket-close cancel) must NOT reconnect.
        do {
            let gw = Gateway()
            let fix = Fixture(true)
            gw.fixture = fix.open
            _ = try await gw.list()
            precondition(fix.opens == 1)

            // Mid-flight cancel: socket fails during reused session.list while task gets cancelled (simulating cancelSilentHistoryPrewarm).
            fix.failListOnce = true
            var midFlightTask: Task<[Conversation], Error>?
            fix.onFailListOnce = { midFlightTask?.cancel() }
            midFlightTask = Task { () throws -> [Conversation] in
                try await gw.list()
            }
            do {
                _ = try await midFlightTask!.value
                fatalError("expected CancellationError from mid-flight cancelled list()")
            } catch is CancellationError {
                precondition(fix.opens == 1, "mid-flight cancelled list() must never reconnect (opens=\(fix.opens))")
            }

            // Pre-cancelled call also exits immediately without opening a socket.
            let preCancelled = Task { () throws -> [Conversation] in
                try await gw.list()
            }
            preCancelled.cancel()
            do {
                _ = try await preCancelled.value
                fatalError("expected CancellationError from pre-cancelled list()")
            } catch is CancellationError {
                precondition(fix.opens == 1, "pre-cancelled list() must never reconnect (opens=\(fix.opens))")
            }
        }
        print("PASS P1 #13 cancelled Gateway.list() exits immediately without reconnecting")

        // 11j. P1 #17 & P2 #18, #22: ChannelStore.detachSession + cached primaryProfile + zero redundant debounced PUT.
        do {
            let store = ChannelStore(inMemory: true)
            var mutations = 0
            store.onDidMutate = { mutations += 1 }
            store.ensurePrimaryChannel(binding: "s-main")
            store.upsert(ChannelProfile(id: "s-proj", name: "项目", icon: "briefcase", tint: .indigo))
            store.markUnread("s-main")
            precondition(store.primaryProfile()?.id == "s-main" && store.isUnread("s-main"))
            let beforeDetach = mutations

            store.detachSession("s-main")
            precondition(store.primaryProfile() == nil && store.profile(for: "s-main") == nil && !store.isUnread("s-main"))
            precondition(store.profile(for: "s-proj")?.name == "项目")
            precondition(mutations == beforeDetach + 1)

            // Detaching an unknown session is a no-op (zero extra mutation).
            store.detachSession("s-nonexistent")
            precondition(mutations == beforeDetach + 1)
        }

        do {
            // P2 #18: Debounced push skips PUT when an intervening pull already flushed pending changes.
            let srv = FakeSyncServer()
            let gw = makeGateway { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
            let ch = ChannelStore(inMemory: true), tk = TaskStore(inMemory: true), mem = MemoryStore(inMemory: true), rh = LifeRhythmStore(inMemory: true)
            let eng = CloudSyncEngine(inMemory: true)
            eng.debounceInterval = .milliseconds(50)
            eng.attach(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)

            tk.addTask(title: "单次推送验证")
            await eng.pull(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh)
            precondition(srv.puts == 1 && !eng.hasPendingChanges)
            try await Task.sleep(for: .milliseconds(140))
            precondition(srv.puts == 1, "debounced push must not emit redundant PUT after pull already synced (puts=\(srv.puts))")
        }
        print("PASS P1 #17 & P2 #18/#22 ChannelStore.detachSession, O(1) primaryProfile cache, zero redundant debounced PUT")
    }

    // MARK: - 2.0.0 Performance Probes

    static func perfProbes() throws {
        let clock = ContinuousClock()
        func elapsedMs(_ body: () -> Void) -> Double {
            let start = clock.now
            body()
            let d = start.duration(to: clock.now)
            return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        }

        // FollowUpEngine: bounded analysis + memo, deduped chips.
        var bullets = "下面是本周推进清单：\n"
        for i in 1...500 { bullets += "- 第 \(i) 项：整理接口返回与会议纪要，确认下一步负责人\n" }
        bullets += "要不要我按这个顺序帮你排进明天上午？"
        FollowUpEngine.purgeCache()
        var chips: [FollowUpChip] = []
        let cold = elapsedMs { chips = FollowUpEngine.suggestions(for: bullets, channelName: "项目") }
        var again: [FollowUpChip] = []
        let warm = elapsedMs { again = FollowUpEngine.suggestions(for: bullets, channelName: "项目") }
        precondition(!chips.isEmpty && chips.count <= 3 && Set(chips.map(\.id)).count == chips.count, "chips must be deduped")
        precondition(chips == again)
        precondition(chips.allSatisfy { $0.label.count <= FollowUpEngine.maxLabelLength })
        precondition(chips.map(\.id).contains("confirm-plan"))
        precondition(FollowUpEngine.suggestions(for: "看你指的是哪一种：\n1. 新开一段对话，直接发送 /new\n2. 接一个新平台，告诉我就行。").isEmpty, "ordinary reply gets no chips")
        let channel = AssistantActions.extract("开好了\n```ultron-action\n{\"type\":\"create_channel\",\"title\":\"#hermes\"}\n```")
        precondition(channel.display == "开好了" && channel.actions.first?.kind == .createChannel(title: "hermes"))
        precondition(!AssistantActions.channelInstruction.contains("\n\n"))
        var coldRuns: [Double] = []
        for _ in 0..<5 {
            FollowUpEngine.purgeCache()
            coldRuns.append(elapsedMs { _ = FollowUpEngine.suggestions(for: bullets, channelName: "项目") })
        }
        let coldMedian = coldRuns.sorted()[2]
        // Unoptimized (-Onone) probe build ceiling; optimized builds measure ~0.13-0.18 ms (target < 0.5 ms).
        precondition(coldMedian < 2, "FollowUpEngine cold 500-bullet analysis too slow: \(coldMedian) ms")
        precondition(warm < 0.5, "FollowUpEngine memo hit too slow: \(warm) ms")
        let short = FollowUpEngine.suggestions(for: "方案一更省钱，方案二更省时，你更倾向哪一个？")
        precondition(short.first?.id == "pick-best" && Set(short.map(\.id)).count == short.count)
        precondition(FollowUpEngine.suggestions(for: "  好的 ").isEmpty)
        print(String(format: "PASS FollowUpEngine 500 bullets cold %.3f ms (first %.3f ms), memo hit %.4f ms, deduped chips", coldMedian, cold, warm))

        // Markdown: memoized parse, equal results, Equatable MessageBody ignores closures.
        var md = "# 标题\n"
        for i in 1...300 { md += "\(i). **要点** \(i) 见 [文档](https://example.com/\(i))\n" }
        md += "```swift\nlet x = 1\n```\n|A|B|\n|---|---|\n|1|2|\n"
        MarkdownRenderCache.purge()
        var first: [MarkdownPart] = []
        let parseCold = elapsedMs { first = MarkdownPart.parse(md) }
        var second: [MarkdownPart] = []
        let parseWarm = elapsedMs { second = MarkdownPart.parse(md) }
        precondition(first == second && first == MarkdownPart.parseUncached(md) && first.count == 3)
        precondition(parseWarm < 0.5, "Markdown memo hit too slow: \(parseWarm) ms")
        if case .paragraph(let prose) = first[0] {
            precondition(ProseBlock.split(prose).count == 301 && ProseBlock.split(prose) == ProseBlock.splitUncached(prose))
        } else {
            fatalError("expected leading paragraph")
        }
        let link = MarkdownRenderCache.inlineAttributed("见 [文档](javascript:alert(1)) 与 [官网](https://example.com)")
        precondition(link != nil && link!.runs.allSatisfy { $0.link == nil || $0.link?.scheme == "https" })
        precondition(MessageBody(text: "a", plain: false, showCopyFeedback: { _ in }) == MessageBody(text: "a", plain: false))
        precondition(MessageBody(text: "a", plain: false) != MessageBody(text: "a", plain: true))
        print(String(format: "PASS Markdown memo (cold %.3f ms, hit %.4f ms), precompiled patterns, safe links, Equatable MessageBody", parseCold, parseWarm))
    }

    // MARK: - 2.1.0 Living Documents Probes

    @MainActor static func documentProbes() async throws {
        // 12a. DocumentKind metadata & tolerant Codable decoding.
        precondition(DocumentKind.allCases == [.checklist, .plan, .note, .draft, .code])
        precondition(DocumentKind.checklist.title == "清单" && DocumentKind.checklist.icon == "checklist")
        precondition(DocumentKind.plan.title == "方案" && DocumentKind.plan.icon == "map")
        precondition(DocumentKind.note.title == "纪要" && DocumentKind.note.icon == "doc.text")
        precondition(DocumentKind.draft.title == "草稿" && DocumentKind.draft.icon == "doc.richtext")
        precondition(DocumentKind.code.title == "代码" && DocumentKind.code.icon == "chevron.left.forwardslash.chevron.right")
        let decodedUnknownKind = try JSONDecoder().decode(DocumentKind.self, from: Data(#""spreadsheet""#.utf8))
        let decodedUpperKind = try JSONDecoder().decode(DocumentKind.self, from: Data(#""  PLAN  ""#.utf8))
        precondition(decodedUnknownKind == .note && decodedUpperKind == .plan)

        // 12b. DocumentStreamSplitter: plain text, single/multiple docs, attribute variations, zero-flicker streaming.
        let plainText = "今天天气很好，3 < 5 且 2 < 8，不需要文档。"
        let plainSplit = DocumentStreamSplitter.split(plainText)
        precondition(plainSplit.prose == plainText && plainSplit.completedDocs.isEmpty && plainSplit.streamingDoc == nil && !plainSplit.hasAnyDocumentMarkup)

        let multiDocRaw = """
        我帮你整理好了两份文档：

        <ultron_doc title="搬家打包清单" kind="checklist">
        - [ ] 打包书房与线材
        - [x] 预约搬家公司
        </ultron_doc>

        补充说明：第一份可以直接勾选。

        <ULTRON_DOC kind='plan' title='A > B 搬家路线'>
        ## 上午安排
        先搬大件家具。
        </ULTRON_DOC>

        <ultron_doc title="临时备忘">
        钥匙交给物业前台。
        </ultron_doc>

        <ultron_doc>
        # 临行检查
        - [ ] 关水电总阀
        </ultron_doc>

        有需要再告诉我。
        """
        let multiSplit = DocumentStreamSplitter.split(multiDocRaw)
        precondition(multiSplit.hasAnyDocumentMarkup && multiSplit.streamingDoc == nil)
        precondition(multiSplit.completedDocs.count == 4)
        precondition(multiSplit.completedDocs[0].title == "搬家打包清单" && multiSplit.completedDocs[0].kind == .checklist && multiSplit.completedDocs[0].isComplete)
        precondition(multiSplit.completedDocs[1].title == "A > B 搬家路线" && multiSplit.completedDocs[1].kind == .plan && multiSplit.completedDocs[1].isComplete)
        precondition(multiSplit.completedDocs[2].title == "临时备忘" && multiSplit.completedDocs[2].kind == .note)
        precondition(multiSplit.completedDocs[3].title == "临行检查" && multiSplit.completedDocs[3].kind == .checklist)
        precondition(multiSplit.prose.contains("我帮你整理好了两份文档：") && multiSplit.prose.contains("补充说明") && multiSplit.prose.contains("有需要再告诉我。"))
        precondition(!multiSplit.prose.contains("ultron_doc") && !multiSplit.prose.contains("<"))

        // Streaming partial opening prefixes must NEVER flash into prose.
        for partial in [
            "好的，帮你整理好了：\n<",
            "好的，帮你整理好了：\n<u",
            "好的，帮你整理好了：\n<ul",
            "好的，帮你整理好了：\n<ultron_",
            "好的，帮你整理好了：\n<ultron_doc",
            "好的，帮你整理好了：\n<ultron_doc ",
            "好的，帮你整理好了：\n<ultron_doc title=\"搬家",
            "好的，帮你整理好了：\n<ultron_doc kind='checklist' title=\"搬家清单"
        ] {
            let s = DocumentStreamSplitter.split(partial)
            precondition(s.prose == "好的，帮你整理好了：", "partial tag leaked into prose for \(partial): \(s.prose)")
            precondition(!s.prose.contains("<") && !s.prose.contains("ultron"))
            precondition(s.completedDocs.isEmpty && s.streamingDoc == nil && s.hasAnyDocumentMarkup)
        }

        // Open streaming doc with partial closing tag strips closing tag cleanly.
        let streamingRaw = """
        已经开始为你起草清单：

        <ultron_doc title="搬家清单" kind="checklist">
        - [ ] 退租结算水电
        - [ ] 打包显示器
        </ultron_d
        """
        let streamingSplit = DocumentStreamSplitter.split(streamingRaw)
        precondition(streamingSplit.hasAnyDocumentMarkup && streamingSplit.prose == "已经开始为你起草清单：")
        precondition(streamingSplit.completedDocs.isEmpty)
        guard let liveDraft = streamingSplit.streamingDoc else { fatalError("expected live streamingDoc") }
        precondition(!liveDraft.isComplete && liveDraft.title == "搬家清单" && liveDraft.kind == .checklist)
        precondition(liveDraft.content == "- [ ] 退租结算水电\n- [ ] 打包显示器" && !liveDraft.content.contains("</ultron"))

        // Completing the closing tag moves draft into completedDocs.
        let finishedSplit = DocumentStreamSplitter.split(streamingRaw + "oc>")
        precondition(finishedSplit.streamingDoc == nil && finishedSplit.completedDocs.count == 1 && finishedSplit.completedDocs[0].isComplete)
        precondition(finishedSplit.completedDocs[0].content == "- [ ] 退租结算水电\n- [ ] 打包显示器")
        print("PASS DocumentStreamSplitter multi-doc, attr order/quotes, kind inference, zero-flicker streaming")

        // 12c. Heuristic candidate detection.
        let shortChecklist = "- [ ] A\n- [ ] B\n- [ ] C\n- [ ] D"
        precondition(DocumentStreamSplitter.detectHeuristicCandidate(in: shortChecklist) == nil)
        precondition(DocumentStreamSplitter.detectHeuristicCandidate(in: multiDocRaw) == nil)

        let plainLongProse = String(repeating: "这是一段没有标题也没有列表结构的普通长段落回复内容，用来确认纯叙事文本不会被误判为文档候选。", count: 6)
        precondition(plainLongProse.count >= 200 && DocumentStreamSplitter.detectHeuristicCandidate(in: plainLongProse) == nil)

        let longChecklist = """
        # 下周搬家与退租全流程执行清单（含物业水电交接与新家开荒细节检查）
        - [ ] 提前三天通知现物业办理退租验房与水电煤气表读数拍照留存，确认押金退还周期与收款账号信息
        - [ ] 整理书房电脑主机、显示器原装泡沫箱以及各类电源线材，贴好房间编号标签避免拆箱混乱
        - [x] 对比两家搬家公司周末早班报价并确认电梯保护费与大件拆装费用明细，锁定周六上午九点发车
        - [ ] 提前将新家宽带移机与净水器滤芯更换预约到周日下午，确保入住当晚网络和饮水正常可用
        """
        guard let checklistCandidate = DocumentStreamSplitter.detectHeuristicCandidate(in: longChecklist) else {
            fatalError("expected heuristic checklist candidate")
        }
        precondition(checklistCandidate.kind == .checklist && checklistCandidate.isComplete)
        precondition(!checklistCandidate.title.isEmpty && checklistCandidate.title.count <= 22)
        precondition(checklistCandidate.content == longChecklist.trimmingCharacters(in: .whitespacesAndNewlines))

        let shortTwoHeadings = "## 阶段一\n先确认需求范围。\n\n## 阶段二\n完成开发并上线。"
        precondition(shortTwoHeadings.count < 200 && DocumentStreamSplitter.detectHeuristicCandidate(in: shortTwoHeadings) == nil)

        let longPlan = """
        ## 第一阶段：需求拆解与边界确认
        先梳理本次产品升级的核心用户路径，明确哪些能力放在首屏呈现，哪些细节折叠在二级抽屉中，确保整体节奏克制清晰，避免界面堆砌冗余信息，同时提前与各端约定好数据结构、向后兼容字段和错误降级策略。

        ## 第二阶段：引擎落地与双端验证
        完成端侧流式解析器、文档历史版本栈与私网云同步三方合并逻辑，并在 macOS 与 iOS 模拟器上运行全量回归测试，验证冷启动恢复、离线重试与并发冲突收敛，确保整个升级过程零闪烁、零卡顿、零敏感信息泄露。
        """
        precondition(longPlan.count >= 200)
        guard let planCandidate = DocumentStreamSplitter.detectHeuristicCandidate(in: longPlan) else {
            fatalError("expected heuristic plan candidate")
        }
        precondition(planCandidate.kind == .plan && planCandidate.title.count <= 22 && planCandidate.title.contains("第一阶段"))

        let shortFiveBullets = "- 第一条要点说明内容\n- 第二条要点说明内容\n- 第三条要点说明内容\n- 第四条要点说明内容\n- 第五条要点说明内容\n" + String(repeating: "补充文字", count: 35)
        precondition(shortFiveBullets.count >= 200 && shortFiveBullets.count < 240)
        precondition(DocumentStreamSplitter.detectHeuristicCandidate(in: shortFiveBullets) == nil)

        let longFiveList = """
        本次复盘整理出以下五条长期改进原则，供后续每个迭代直接参考执行：
        1. 所有网络与编解码重操作一律离开主线程执行，绝不在首屏滚动或切换会话时阻塞界面响应。
        2. 端侧持久化与云端快照统一对齐到整秒时间戳，避免冷启动重启后误判已删除记录并造成复活。
        3. 面向用户的隐私上下文在发送前保持最小必要原则，默认透明可折叠且支持按频道独立覆盖。
        4. 对话中产出的长清单与方案沉淀为可勾选可修订的活文档，避免重要结论沉没在聊天长流里。
        5. 每次发版前必须通过双端命令行探针测试与 Generic iOS Release 零警告编译验证。
        """
        precondition(longFiveList.count >= 240)
        guard let listCandidate = DocumentStreamSplitter.detectHeuristicCandidate(in: longFiveList) else {
            fatalError("expected heuristic >=5 list candidate")
        }
        precondition((listCandidate.kind == .plan || listCandidate.kind == .note) && listCandidate.title.count <= 22)
        print("PASS DocumentStreamSplitter.detectHeuristicCandidate checklist/plan/list/short thresholds")

        // 12d. DocumentBlockParser, surgical checkbox toggle, and UltronDocument computed properties.
        let sampleMarkdown = """
        先看这份总体说明。

        ## 准备工作
        - [ ] 买纸箱
          - [X] 预约货拉拉
        * 普通要点
        1. 第一步打包
        > 引用备注第一行
        > 引用备注第二行

        ---

        ### 代码片段
        ```swift
        // - [x] 代码块里的假复选框不能计入进度
        let ready = true
        ```
        """
        let sections = DocumentBlockParser.parseSections(sampleMarkdown)
        precondition(sections.count == 3)
        precondition(sections[0].heading == nil && sections[0].headingLevel == 0 && sections[0].blocks.count == 1)
        precondition(sections[1].heading == "准备工作" && sections[1].headingLevel == 2)
        precondition(sections[2].heading == "代码片段" && sections[2].headingLevel == 3)

        let prepBlocks = sections[1].blocks
        var firstCheckLine = -1
        var secondCheckLine = -1
        var sawBullet = false, sawNumbered = false, sawQuote = false, sawDivider = false
        for block in prepBlocks {
            switch block {
            case .checklist(_, let lineIdx, let checked, let text):
                if text == "买纸箱" { precondition(!checked); firstCheckLine = lineIdx }
                if text == "预约货拉拉" { precondition(checked); secondCheckLine = lineIdx }
            case .bullet(_, _, let text):
                precondition(text == "普通要点"); sawBullet = true
            case .numbered(_, _, let num, let text):
                precondition(num == "1." && text == "第一步打包"); sawNumbered = true
            case .quote(_, let text):
                precondition(text == "引用备注第一行\n引用备注第二行"); sawQuote = true
            case .divider:
                sawDivider = true
            default:
                break
            }
        }
        precondition(firstCheckLine == 3 && secondCheckLine == 4 && sawBullet && sawNumbered && sawQuote && sawDivider)
        if case .code(_, let lang, let code) = sections[2].blocks.first {
            precondition(lang == "swift" && code.contains("let ready = true"))
        } else {
            fatalError("expected fenced code block in section 2")
        }

        // Surgical checkbox toggle preserves indentation, CRLF, and every other byte verbatim.
        let crlfMarkdown = "标题\r\n  - [ ] 缩进项\r\n- [X] 已完成\r\n尾行\r\n"
        let crlfSections = DocumentBlockParser.parseSections(crlfMarkdown)
        precondition(crlfSections.count == 1 && crlfSections[0].blocks.count == 4)
        let toggled1 = DocumentBlockParser.togglingCheckbox(in: crlfMarkdown, atLineIndex: 1)
        precondition(toggled1 == "标题\r\n  - [x] 缩进项\r\n- [X] 已完成\r\n尾行\r\n")
        let toggled2 = DocumentBlockParser.togglingCheckbox(in: toggled1, atLineIndex: 2)
        precondition(toggled2 == "标题\r\n  - [x] 缩进项\r\n- [ ] 已完成\r\n尾行\r\n")
        precondition(DocumentBlockParser.togglingCheckbox(in: toggled2, atLineIndex: 0) == toggled2)
        precondition(DocumentBlockParser.togglingCheckbox(in: toggled2, atLineIndex: 99) == toggled2)

        let richDoc = UltronDocument(title: "搬家准备", kind: .checklist, content: sampleMarkdown)
        let progress = richDoc.checklistProgress
        precondition(progress.completed == 1 && progress.total == 2, "code fence checkbox must not count: \(progress)")
        let snippetDoc = UltronDocument(title: "摘要测试", kind: .note, content: "## **重点** 见 [官网](https://example.com)\n- [ ] 执行 `swift test`\n第三行不显示")
        precondition(snippetDoc.previewSnippet == "重点 见 官网\n执行 swift test")
        precondition(UltronDocument(title: "字数", kind: .note, content: "搬家清单 Swift 5.9 ready!").wordCount == 7)

        let revPrompt = DocumentBlockParser.buildRevisionPrompt(document: richDoc, instruction: "把打包步骤再细分一下")
        precondition(revPrompt.contains("搬家准备") && revPrompt.contains("checklist") && revPrompt.contains("把打包步骤再细分一下") && revPrompt.contains("<ultron_doc") && revPrompt.contains("买纸箱"))
        print("PASS DocumentBlockParser AST, surgical checkbox toggle, checklistProgress, previewSnippet, wordCount, revisionPrompt")

        // 12e. DocumentStore: dedupe, versioning (cap <= 6), undo/restore, toggleCheckbox, queries, off-main disk persistence.
        do {
            let store = DocumentStore(inMemory: true)
            var mutations = 0
            store.onDidMutate = { mutations += 1 }

            let d1 = store.upsertFromMessage(
                title: "周末采购清单",
                kind: .checklist,
                content: "- [ ] 牛奶\n- [ ] 鸡蛋",
                channelID: "ch-life",
                channelName: "生活",
                sourceMessageID: "msg-100"
            )
            precondition(store.documents.count == 1 && mutations == 1)

            // Same sourceMessageID + title + content is a pure no-op (history reload dedupe).
            let dup = store.upsertFromMessage(
                title: "  周末采购清单 ",
                kind: .checklist,
                content: "- [ ] 牛奶\n- [ ] 鸡蛋",
                channelID: "ch-life",
                channelName: "生活",
                sourceMessageID: "msg-100"
            )
            precondition(dup.id == d1.id && store.documents.count == 1 && mutations == 1)

            // Same sourceMessageID + title with updated content updates in place without duplicating.
            let updatedMsg = store.upsertFromMessage(
                title: "周末采购清单",
                kind: .checklist,
                content: "- [ ] 牛奶\n- [ ] 鸡蛋\n- [ ] 面包",
                channelID: "ch-life",
                channelName: "生活",
                sourceMessageID: "msg-100"
            )
            precondition(updatedMsg.id == d1.id && store.documents.count == 1 && mutations == 2)
            precondition(store.documents(forMessageID: "msg-100").map(\.id) == [d1.id])

            // toggleCheckbox flips in-place WITHOUT incrementing version or pushing history.
            let toggledDoc = store.toggleCheckbox(documentID: d1.id, lineIndex: 0)
            precondition(toggledDoc?.version == 1 && toggledDoc?.previousVersions.isEmpty == true)
            precondition(toggledDoc?.content == "- [x] 牛奶\n- [ ] 鸡蛋\n- [ ] 面包" && mutations == 3)

            // 8 recorded content updates push version to 9 while capping previousVersions at 6.
            for step in 1...8 {
                let res = store.updateContent(
                    id: d1.id,
                    content: "版本内容 \(step)",
                    summary: "第 \(step) 次修改",
                    recordVersion: true
                )
                precondition(res?.version == step + 1)
            }
            guard let afterEdits = store.document(id: d1.id) else { fatalError("missing doc") }
            precondition(afterEdits.version == 9 && afterEdits.previousVersions.count == 6)
            precondition(afterEdits.previousVersions.map(\.version) == [8, 7, 6, 5, 4, 3])
            precondition(afterEdits.content == "版本内容 8")

            // undoLastVersion pops v8 then v7.
            let undo1 = store.undoLastVersion(documentID: d1.id)
            precondition(undo1?.version == 8 && undo1?.content == "版本内容 7" && undo1?.previousVersions.count == 5)
            let undo2 = store.undoLastVersion(documentID: d1.id)
            precondition(undo2?.version == 7 && undo2?.content == "版本内容 6" && undo2?.previousVersions.count == 4)

            // restoreVersion restores v3 while preserving current v7 in previousVersions and advancing to v8.
            guard let snapV3 = store.document(id: d1.id)?.previousVersions.first(where: { $0.version == 3 }) else {
                fatalError("expected v3 snapshot")
            }
            let restored = store.restoreVersion(documentID: d1.id, snapshotID: snapV3.id)
            precondition(restored?.version == 8 && restored?.content == "版本内容 2" && restored?.previousVersions.first?.version == 7)

            // Pinning, task linking, channel filtering, and applyCloudDocuments (zero mutation callback).
            let linkedTask = UUID()
            let d2 = store.createManual(title: "项目方案", kind: .plan, content: "## 目标\n上线 2.1.0", channelID: "ch-work", channelName: "工作", linkedTaskID: linkedTask)
            store.togglePin(id: d1.id)
            precondition(store.documents(forChannelID: nil).first?.id == d1.id)
            precondition(store.documents(forChannelID: "ch-work").map(\.id) == [d2.id])
            precondition(store.documents(forTaskID: linkedTask).map(\.id) == [d2.id])

            let mutationsBeforeCloud = mutations
            store.applyCloudDocuments([d2])
            precondition(store.documents.map(\.id) == [d2.id] && mutations == mutationsBeforeCloud, "applyCloudDocuments must never fire onDidMutate")
        }

        // Disk persistence round-trip on serial background queue (fractional & whole-second ISO-8601).
        do {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ultron-docs-test-\(UUID().uuidString)", isDirectory: true)
            let fileURL = tempDir.appendingPathComponent("documents.json", isDirectory: false)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let diskStore = DocumentStore(inMemory: false, storageURL: fileURL)
            await diskStore.ensureLoaded()
            let created = diskStore.createManual(title: "落盘验证", kind: .note, content: "持久化正文")
            await diskStore.flushPersistence()

            let reloaded = DocumentStore(inMemory: false, storageURL: fileURL)
            await reloaded.ensureLoaded()
            precondition(reloaded.documents.count == 1 && reloaded.documents[0].id == created.id && reloaded.documents[0].title == "落盘验证")

            // Whole-second legacy `.iso8601` JSON also reloads cleanly.
            let legacyEnc = JSONEncoder()
            legacyEnc.dateEncodingStrategy = .iso8601
            try legacyEnc.encode(reloaded.exportDocuments()).write(to: fileURL, options: [.atomic])
            let reloadedLegacy = DocumentStore(inMemory: false, storageURL: fileURL)
            await reloadedLegacy.ensureLoaded()
            precondition(reloadedLegacy.documents.count == 1 && reloadedLegacy.documents[0].id == created.id)
        }
        print("PASS DocumentStore dedupe, version cap <=6, undo/restore, toggleCheckbox, queries, off-main disk persistence")

        // 12f. CloudSyncPayload & CloudSyncEngine with Living Documents (backwards compat, 3-way merge, no resurrection, 2-device sync).
        do {
            // Legacy 2.0.0 server snapshot without `documents` key stays authoritative and defaults `documents` to [].
            let legacySnap = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":5,"channels":[],"tasks":[],"memories":[]}"#.utf8))
            precondition(legacySnap.isAuthoritative && legacySnap.payload.revision == 5 && legacySnap.payload.documents.isEmpty)
            // Partial snapshot with only `documents` (missing channels/tasks/memories) must still be rejected.
            let partialDocsOnly = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":5,"documents":[]}"#.utf8))
            precondition(!partialDocsOnly.isAuthoritative)
            let malformedDocsField = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":5,"channels":[],"tasks":[],"memories":[],"documents":"bad"}"#.utf8))
            precondition(!malformedDocsField.isAuthoritative)

            // Round-trip + 3-way merge + single-side deletion staying deleted + pinned-first ordering.
            let t0 = Date(timeIntervalSince1970: 1_800_000_000.456)
            let t1 = Date(timeIntervalSince1970: 1_800_000_100.789)
            let t2 = Date(timeIntervalSince1970: 1_800_000_200.123)
            let keepDoc = UltronDocument(title: "保留文档", kind: .note, content: "原样", createdAt: t0, updatedAt: t0)
            let localDeletedDoc = UltronDocument(title: "本地删除文档", kind: .draft, content: "待删", createdAt: t0, updatedAt: t0)
            let remoteDeletedDoc = UltronDocument(title: "远端删除文档", kind: .code, content: "待远端删", createdAt: t0, updatedAt: t0)
            let editedDoc = UltronDocument(title: "并发修订文档", kind: .checklist, content: "- [ ] 项1", createdAt: t0, updatedAt: t0)
            var localEditedDoc = editedDoc
            localEditedDoc.content = "- [x] 项1"
            localEditedDoc.updatedAt = t1
            var remoteEditedDoc = editedDoc
            remoteEditedDoc.content = "- [x] 项1\n- [ ] 项2"
            remoteEditedDoc.version = 2
            remoteEditedDoc.previousVersions = [DocumentVersionSnapshot(version: 1, title: editedDoc.title, content: editedDoc.content, createdAt: t0)]
            remoteEditedDoc.pinned = true
            remoteEditedDoc.updatedAt = t2
            let localNewDoc = UltronDocument(title: "本地新增文档", kind: .plan, content: "## 计划", createdAt: t1, updatedAt: t1)
            let remoteNewDoc = UltronDocument(title: "远端新增文档", kind: .note, content: "纪要", createdAt: t1, updatedAt: t1)

            let basePayload = CloudSyncPayload(revision: 1, documents: [keepDoc, localDeletedDoc, remoteDeletedDoc, editedDoc])
            let localPayload = CloudSyncPayload(revision: 1, documents: [keepDoc, remoteDeletedDoc, localEditedDoc, localNewDoc])
            let remotePayload = CloudSyncPayload(revision: 2, documents: [keepDoc, localDeletedDoc, remoteEditedDoc, remoteNewDoc])

            let encodedPayload = try remotePayload.encodedData()
            let roundTripped = try CloudSyncPayload.decodeAuthoritative(from: encodedPayload)
            precondition(roundTripped == remotePayload && !roundTripped.isEmpty)

            let merged = CloudSyncPayload.merge(base: basePayload, local: localPayload, remote: remotePayload)
            let mergedTitles = Set(merged.documents.map(\.title))
            precondition(mergedTitles == ["保留文档", "并发修订文档", "本地新增文档", "远端新增文档"], "unexpected merged docs: \(mergedTitles)")
            precondition(merged.documents.first?.id == editedDoc.id && merged.documents.first?.pinned == true, "pinned doc must sort first")
            precondition(merged.documents.first?.content == "- [x] 项1\n- [ ] 项2" && merged.documents.first?.version == 2)

            // Whole-second relaunch precision alignment prevents deleted document resurrection (P1 #6).
            let subsecBaseDoc = UltronDocument(
                id: UUID(),
                title: "精度测试文档",
                kind: .note,
                content: "v2",
                version: 2,
                previousVersions: [DocumentVersionSnapshot(version: 1, title: "精度测试文档", content: "v1", createdAt: t0)],
                createdAt: t0,
                updatedAt: t0
            )
            let wholeSecondLocalDoc = UltronDocument(
                id: subsecBaseDoc.id,
                title: subsecBaseDoc.title,
                kind: subsecBaseDoc.kind,
                content: subsecBaseDoc.content,
                version: subsecBaseDoc.version,
                previousVersions: [DocumentVersionSnapshot(id: subsecBaseDoc.previousVersions[0].id, version: 1, title: "精度测试文档", content: "v1", createdAt: Date(timeIntervalSince1970: floor(t0.timeIntervalSince1970)))],
                createdAt: Date(timeIntervalSince1970: floor(t0.timeIntervalSince1970)),
                updatedAt: Date(timeIntervalSince1970: floor(t0.timeIntervalSince1970))
            )
            let relaunchMerge = CloudSyncPayload.merge(
                base: CloudSyncPayload(revision: 1, documents: [subsecBaseDoc]),
                local: CloudSyncPayload(revision: 1, documents: [wholeSecondLocalDoc]),
                remote: CloudSyncPayload(revision: 2, documents: [])
            )
            precondition(relaunchMerge.documents.isEmpty, "deleted doc must not resurrect after whole-second reload")

            // End-to-end two-device CloudSyncEngine with DocumentStore.
            let srv = FakeSyncServer()
            func makeDocDevice() -> (Gateway, ChannelStore, TaskStore, MemoryStore, LifeRhythmStore, DocumentStore, CloudSyncEngine) {
                let gw = Gateway()
                gw.fixtureCredentials = Credentials(
                    access_token: "tok-sync", refresh_token: "ref-sync", provider: "self-hosted",
                    expires_at: Date().timeIntervalSince1970 + 3600
                )
                gw.fixtureHTTP = { path, body, bearer, _ in try srv.handle(path: path, body: body, bearer: bearer) }
                let ch = ChannelStore(inMemory: true)
                let tk = TaskStore(inMemory: true)
                let mem = MemoryStore(inMemory: true)
                let rh = LifeRhythmStore(inMemory: true)
                let docs = DocumentStore(inMemory: true)
                let eng = CloudSyncEngine(inMemory: true)
                eng.attach(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh, documents: docs)
                return (gw, ch, tk, mem, rh, docs, eng)
            }

            let devA = makeDocDevice()
            let devB = makeDocDevice()
            let doc1 = devA.5.createManual(title: "同步清单", kind: .checklist, content: "- [ ] 项A\n- [ ] 项B")
            let doc2 = devA.5.createManual(title: "待删草稿", kind: .draft, content: "草稿内容")
            precondition(devA.6.hasPendingChanges)
            await devA.6.pull(gateway: devA.0, channels: devA.1, tasks: devA.2, memory: devA.3, rhythm: devA.4, documents: devA.5)
            precondition(srv.revision == 1 && devA.6.revision == 1 && !devA.6.hasPendingChanges)

            await devB.6.pull(gateway: devB.0, channels: devB.1, tasks: devB.2, memory: devB.3, rhythm: devB.4, documents: devB.5)
            precondition(devB.5.documents.count == 2 && !devB.6.hasPendingChanges)

            // Device B checks off an item and deletes doc2 -> rev 2.
            devB.5.toggleCheckbox(documentID: doc1.id, lineIndex: 0)
            devB.5.delete(id: doc2.id)
            await devB.6.flush(gateway: devB.0, channels: devB.1, tasks: devB.2, memory: devB.3, rhythm: devB.4, documents: devB.5)
            precondition(srv.revision == 2 && !devB.6.hasPendingChanges)

            // Device A concurrently creates doc3 and flushes -> hits 409, 3-way merges cleanly -> rev 3.
            _ = devA.5.createManual(title: "设备A新增方案", kind: .plan, content: "## 方案")
            await devA.6.flush(gateway: devA.0, channels: devA.1, tasks: devA.2, memory: devA.3, rhythm: devA.4, documents: devA.5)
            precondition(srv.revision == 3 && devA.6.revision == 3 && !devA.6.hasPendingChanges)
            precondition(Set(devA.5.documents.map(\.title)) == ["同步清单", "设备A新增方案"], "doc2 deletion must survive 409 merge")
            precondition(devA.5.document(id: doc1.id)?.content == "- [x] 项A\n- [ ] 项B")

            // Device B pulls rev 3 and converges cleanly.
            await devB.6.pull(gateway: devB.0, channels: devB.1, tasks: devB.2, memory: devB.3, rhythm: devB.4, documents: devB.5)
            precondition(Set(devB.5.documents.map(\.title)) == ["同步清单", "设备A新增方案"] && !devB.6.hasPendingChanges)
        }
        print("PASS CloudSyncPayload & CloudSyncEngine Living Documents backwards compat, 3-way merge, precision alignment, 2-device sync")
    }

    // MARK: - 2.1.0 Codex Final Audit Regression Probes

    @MainActor static func v210AuditRegressionProbes() async throws {
        func makeJWT(payload: [String: Any]) throws -> String {
            func b64url(_ data: Data) -> String {
                data.base64EncodedString()
                    .replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: "=", with: "")
            }
            let headerData = try JSONSerialization.data(withJSONObject: ["alg": "HS256", "typ": "JWT"])
            let payloadData = try JSONSerialization.data(withJSONObject: payload)
            return "\(b64url(headerData)).\(b64url(payloadData)).sig"
        }

        func makeDevice(
            server: FakeSyncServer,
            token: String = "tok-sync",
            storageURL: URL? = nil
        ) -> (gw: Gateway, ch: ChannelStore, tk: TaskStore, mem: MemoryStore, rh: LifeRhythmStore, docs: DocumentStore, eng: CloudSyncEngine) {
            let gw = Gateway()
            gw.fixtureCredentials = Credentials(
                access_token: token,
                refresh_token: "ref-sync",
                provider: "self-hosted",
                expires_at: Date().timeIntervalSince1970 + 3600
            )
            gw.fixtureHTTP = { path, body, bearer, _ in try server.handle(path: path, body: body, bearer: bearer) }
            let ch = ChannelStore(inMemory: true)
            let tk = TaskStore(inMemory: true)
            let mem = MemoryStore(inMemory: true)
            let rh = LifeRhythmStore(inMemory: true)
            let docs = storageURL != nil
                ? DocumentStore(inMemory: false, storageURL: storageURL)
                : DocumentStore(inMemory: true)
            let eng = CloudSyncEngine(inMemory: true)
            eng.attach(gateway: gw, channels: ch, tasks: tk, memory: mem, rhythm: rh, documents: docs)
            return (gw, ch, tk, mem, rh, docs, eng)
        }

        // 13a. P0-1: Pulling a newer legacy 2.0.0 payload omitting `documents` must NEVER erase 2.1.0 documents
        // (both clean-local path and dirty 3-way merge path), while an explicit `"documents": []` still deletes.
        do {
            let legacyOmitted = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":11,"channels":[],"tasks":[],"memories":[]}"#.utf8))
            precondition(legacyOmitted.isAuthoritative && !legacyOmitted.hasDocumentsField)
            let legacyEnvelope = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":11,"state":{"channels":[],"tasks":[],"memories":[]}}"#.utf8))
            precondition(legacyEnvelope.isAuthoritative && !legacyEnvelope.hasDocumentsField)
            let legacyNullDocs = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":11,"channels":[],"tasks":[],"memories":[],"documents":null}"#.utf8))
            precondition(legacyNullDocs.isAuthoritative && !legacyNullDocs.hasDocumentsField)
            let explicitEmptyDocs = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":11,"channels":[],"tasks":[],"memories":[],"documents":[]}"#.utf8))
            precondition(explicitEmptyDocs.isAuthoritative && explicitEmptyDocs.hasDocumentsField)
            let emptyRev0 = try CloudSyncPayload.decodeSnapshot(from: Data(#"{"revision":0}"#.utf8))
            precondition(emptyRev0.isAuthoritative && emptyRev0.hasDocumentsField)

            let srv = FakeSyncServer()
            let dev = makeDevice(server: srv)
            let doc1 = dev.docs.createManual(title: "搬家总清单", kind: .checklist, content: "- [x] 退租确认\n- [ ] 预约货车")
            _ = dev.docs.updateContent(id: doc1.id, content: "- [x] 退租确认\n- [ ] 预约货车\n- [ ] 打包书房", summary: "补充书房", recordVersion: true)
            let doc2 = dev.docs.createManual(title: "私密方案", kind: .plan, content: "## 里程碑\n按期发布")
            await dev.eng.pull(gateway: dev.gw, channels: dev.ch, tasks: dev.tk, memory: dev.mem, rhythm: dev.rh, documents: dev.docs)
            precondition(srv.revision == 1 && dev.eng.revision == 1 && !dev.eng.hasPendingChanges)

            // Simulate a 2.0.0 client writing rev 2 with a new task and NO `documents` key.
            let legacyTask = UltronTask(title: "旧版客户端新增任务")
            let legacyTaskJSON = try JSONSerialization.jsonObject(with: try CloudSyncPayload.makeEncoder().encode([legacyTask]))
            srv.revision = 2
            srv.document = [
                "revision": 2,
                "updatedAt": "2027-01-01T00:00:02Z",
                "channels": [],
                "tasks": legacyTaskJSON,
                "memories": [],
                "defaultTone": "warm",
                "quietHours": ["enabled": false, "startHour": 23, "startMinute": 0, "endHour": 7, "endMinute": 30]
            ]

            // Clean-local pull of rev 2 must apply the new task while keeping BOTH 2.1.0 documents + history intact.
            await dev.eng.pull(gateway: dev.gw, channels: dev.ch, tasks: dev.tk, memory: dev.mem, rhythm: dev.rh, documents: dev.docs)
            precondition(dev.eng.revision == 2 && !dev.eng.hasPendingChanges)
            precondition(dev.tk.tasks.map(\.title) == ["旧版客户端新增任务"])
            precondition(Set(dev.docs.documents.map(\.id)) == [doc1.id, doc2.id], "clean pull of legacy payload erased documents!")
            precondition(dev.docs.document(id: doc1.id)?.version == 2 && dev.docs.document(id: doc1.id)?.previousVersions.count == 1)

            // Dirty-local 3-way merge against another legacy rev 3 (no `documents` key) must ALSO preserve documents and restore them to VPS.
            dev.tk.addTask(title: "本地并发任务")
            srv.revision = 3
            srv.document["revision"] = 3
            srv.document.removeValue(forKey: "documents")
            await dev.eng.pull(gateway: dev.gw, channels: dev.ch, tasks: dev.tk, memory: dev.mem, rhythm: dev.rh, documents: dev.docs)
            precondition(srv.revision == 4 && dev.eng.revision == 4 && !dev.eng.hasPendingChanges)
            precondition(Set(dev.docs.documents.map(\.id)) == [doc1.id, doc2.id], "3-way merge with legacy payload erased documents!")
            precondition(Set(dev.tk.tasks.map(\.title)) == ["旧版客户端新增任务", "本地并发任务"])
            precondition((srv.document["documents"] as? [Any])?.count == 2, "merged push should restore documents on server")

            // Explicit `"documents": []` from a 2.1.0 client at rev 5 DOES legitimately delete all documents.
            srv.revision = 5
            srv.document["revision"] = 5
            srv.document["documents"] = []
            await dev.eng.pull(gateway: dev.gw, channels: dev.ch, tasks: dev.tk, memory: dev.mem, rhythm: dev.rh, documents: dev.docs)
            precondition(dev.eng.revision == 5 && dev.docs.documents.isEmpty, "explicit empty documents array should delete documents")
        }
        print("PASS P0-1 legacy 2.0.0 payload omitting documents preserves 2.1.0 documents across clean & 3-way merge paths")

        // 13b. P0-2: Concurrent local mutations during suspended `mergeOffMain` must NOT be overwritten by stale merge (pull + 409).
        do {
            let srv = FakeSyncServer()
            let devA = makeDevice(server: srv)
            let devB = makeDevice(server: srv)

            let sharedDoc = devA.docs.createManual(title: "并发勾选清单", kind: .checklist, content: "- [ ] 项1\n- [ ] 项2")
            await devA.eng.pull(gateway: devA.gw, channels: devA.ch, tasks: devA.tk, memory: devA.mem, rhythm: devA.rh, documents: devA.docs)
            await devB.eng.pull(gateway: devB.gw, channels: devB.ch, tasks: devB.tk, memory: devB.mem, rhythm: devB.rh, documents: devB.docs)
            precondition(srv.revision == 1 && devB.docs.document(id: sharedDoc.id)?.content == "- [ ] 项1\n- [ ] 项2")

            // Device B adds a task and pushes rev 2.
            devB.tk.addTask(title: "远端任务")
            await devB.eng.flush(gateway: devB.gw, channels: devB.ch, tasks: devB.tk, memory: devB.mem, rhythm: devB.rh, documents: devB.docs)
            precondition(srv.revision == 2)

            // Device A makes a local task edit, starts pull (triggers mergeOffMain), and DURING mergeOffMain toggles checkbox 0!
            devA.tk.addTask(title: "本地任务")
            var pullHookAttempts = 0
            devA.eng.testOnMergeOffMainCompleted = { attempt in
                pullHookAttempts += 1
                if attempt == 0 {
                    _ = devA.docs.toggleCheckbox(documentID: sharedDoc.id, lineIndex: 0)
                }
            }
            await devA.eng.pull(gateway: devA.gw, channels: devA.ch, tasks: devA.tk, memory: devA.mem, rhythm: devA.rh, documents: devA.docs)
            devA.eng.testOnMergeOffMainCompleted = nil
            precondition(pullHookAttempts == 2, "expected stale pull merge to discard and re-merge (attempts=\(pullHookAttempts))")
            precondition(devA.docs.document(id: sharedDoc.id)?.content == "- [x] 项1\n- [ ] 项2", "concurrent checkbox toggle lost during pull merge!")
            precondition(srv.revision == 3 && !devA.eng.hasPendingChanges)

            // Verify server received the concurrent checkbox toggle too.
            await devB.eng.pull(gateway: devB.gw, channels: devB.ch, tasks: devB.tk, memory: devB.mem, rhythm: devB.rh, documents: devB.docs)
            precondition(devB.docs.document(id: sharedDoc.id)?.content == "- [x] 项1\n- [ ] 项2")

            // Now test the 409 conflict path: Device B updates task to rev 4; Device A flushes (409) and toggles checkbox 1 during mergeOffMain!
            devB.tk.addTask(title: "远端冲突任务")
            await devB.eng.flush(gateway: devB.gw, channels: devB.ch, tasks: devB.tk, memory: devB.mem, rhythm: devB.rh, documents: devB.docs)
            precondition(srv.revision == 4)

            devA.tk.addTask(title: "本地冲突任务")
            var conflictHookAttempts = 0
            devA.eng.testOnMergeOffMainCompleted = { attempt in
                conflictHookAttempts += 1
                if attempt == 0 {
                    _ = devA.docs.toggleCheckbox(documentID: sharedDoc.id, lineIndex: 1)
                }
            }
            await devA.eng.flush(gateway: devA.gw, channels: devA.ch, tasks: devA.tk, memory: devA.mem, rhythm: devA.rh, documents: devA.docs)
            devA.eng.testOnMergeOffMainCompleted = nil
            precondition(conflictHookAttempts == 2, "expected stale 409 merge to discard and re-merge (attempts=\(conflictHookAttempts))")
            precondition(devA.docs.document(id: sharedDoc.id)?.content == "- [x] 项1\n- [x] 项2", "concurrent checkbox toggle lost during 409 merge!")
            precondition(srv.revision == 5 && !devA.eng.hasPendingChanges)

            // Continuous mutations across all 3 retries must NEVER overwrite fresh local edits with a stale merge.
            devB.tk.addTask(title: "远端持续冲突任务")
            await devB.eng.flush(gateway: devB.gw, channels: devB.ch, tasks: devB.tk, memory: devB.mem, rhythm: devB.rh, documents: devB.docs)
            devA.tk.addTask(title: "本地连续编辑")
            var continuousAttempts = 0
            devA.eng.testOnMergeOffMainCompleted = { attempt in
                continuousAttempts += 1
                _ = devA.docs.updateContent(id: sharedDoc.id, content: "连续修改第 \(attempt + 1) 次", recordVersion: false)
            }
            await devA.eng.pull(gateway: devA.gw, channels: devA.ch, tasks: devA.tk, memory: devA.mem, rhythm: devA.rh, documents: devA.docs)
            devA.eng.testOnMergeOffMainCompleted = nil
            precondition(continuousAttempts == 3)
            precondition(devA.docs.document(id: sharedDoc.id)?.content == "连续修改第 3 次", "stale merge overwrote active local editing!")
            precondition(devA.eng.hasPendingChanges)
        }
        print("PASS P0-2 concurrent local edits during suspended mergeOffMain survive pull, 409 conflict & retry-exhausted paths")

        // 13c. P0-3: Gateway.accountIdentifier (JWT SHA-256, zero PII) + same-endpoint account switching namespace isolation & logout reset.
        do {
            let jwtSubA = try makeJWT(payload: ["sub": "user-alpha-001", "email": "alpha@example.com"])
            let jwtSubB = try makeJWT(payload: ["sub": "user-beta-002", "email": "beta@example.com"])
            let jwtEmailOnly = try makeJWT(payload: ["email": "  Carol@Example.COM "])
            let jwtUsernameOnly = try makeJWT(payload: ["preferred_username": "DaveUser"])

            let idA = Gateway.deriveAccountIdentifier(accessToken: jwtSubA)
            let idB = Gateway.deriveAccountIdentifier(accessToken: jwtSubB)
            let idEmail = Gateway.deriveAccountIdentifier(accessToken: jwtEmailOnly)
            let idUser = Gateway.deriveAccountIdentifier(accessToken: jwtUsernameOnly)
            let idFromIDToken = Gateway.deriveAccountIdentifier(accessToken: "opaque-token", idToken: jwtSubA)

            guard let idA, let idB, let idEmail, let idUser, let idFromIDToken else {
                fatalError("expected derived account identifiers")
            }
            precondition(idA.count == 16 && idB.count == 16 && idEmail.count == 16 && idUser.count == 16)
            precondition(idA != idB && idA == idFromIDToken)
            precondition(!idA.contains("alpha") && !idEmail.contains("carol") && !idUser.contains("dave"), "zero plaintext PII allowed")
            precondition(Gateway.deriveAccountIdentifier(accessToken: "opaque-token") == nil)
            precondition(Gateway.deriveAccountIdentifier(accessToken: "not.a.valid.jwt.token") == nil)

            // Login / refresh / forget lifecycle on Gateway.
            let gwLifecycle = Gateway()
            precondition(gwLifecycle.accountIdentifier == nil)
            gwLifecycle.fixtureHTTP = { path, _, _, _ in
                if path == "/auth/native/token" {
                    return Data(#"{"access_token":"\#(jwtSubA)","refresh_token":"ref-a","provider":"self-hosted","expires_at":9999999999}"#.utf8)
                }
                if path == "/auth/native/refresh" {
                    return Data(#"{"access_token":"\#(jwtSubB)","refresh_token":"ref-b","provider":"self-hosted","expires_at":9999999999}"#.utf8)
                }
                throw GateError.invalid
            }
            try await gwLifecycle.testExchangeLoginToken(code: "c1", verifier: "v1")
            precondition(gwLifecycle.accountIdentifier == idA)
            _ = try await gwLifecycle.testAccessToken(forceRefresh: true)
            precondition(gwLifecycle.accountIdentifier == idB)
            _ = gwLifecycle.forget()
            precondition(gwLifecycle.accountIdentifier == nil)

            // Same endpoint host, switching Account A -> Account B without logout must isolate disk files & sync state.
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ultron-p03-test-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let srvA = FakeSyncServer(); srvA.expectedBearer = nil
            let srvB = FakeSyncServer(); srvB.expectedBearer = nil
            let gwA = Gateway()
            gwA.fixtureCredentials = Credentials(access_token: jwtSubA, refresh_token: "rA", provider: "self-hosted", expires_at: Date().timeIntervalSince1970 + 3600)
            gwA.fixtureHTTP = { path, body, bearer, _ in try srvA.handle(path: path, body: body, bearer: bearer) }
            let gwB = Gateway()
            gwB.fixtureCredentials = Credentials(access_token: jwtSubB, refresh_token: "rB", provider: "self-hosted", expires_at: Date().timeIntervalSince1970 + 3600)
            gwB.fixtureHTTP = { path, body, bearer, _ in try srvB.handle(path: path, body: body, bearer: bearer) }

            let ch = ChannelStore(inMemory: true), tk = TaskStore(inMemory: true), mem = MemoryStore(inMemory: true), rh = LifeRhythmStore(inMemory: true)
            let docs = DocumentStore(inMemory: false, storageURL: tempDir.appendingPathComponent("documents.json"))
            let eng = CloudSyncEngine(inMemory: true)
            eng.attach(gateway: gwA, channels: ch, tasks: tk, memory: mem, rhythm: rh, documents: docs)

            let nsA = CloudSyncEngine.resolvedNamespace(endpoint: "https://same-vps.example.com", accountIdentifier: gwA.accountIdentifier)
            let nsB = CloudSyncEngine.resolvedNamespace(endpoint: "https://same-vps.example.com", accountIdentifier: gwB.accountIdentifier)
            precondition(nsA != nsB && nsA == "same-vps.example.com#\(idA)" && nsB == "same-vps.example.com#\(idB)")

            docs.switchNamespace(nsA)
            eng.configureNamespace(nsA)
            await docs.ensureLoaded()
            _ = docs.createManual(title: "账户A私密文档", kind: .note, content: "仅账户A可见")
            await docs.flushPersistence()
            await eng.pull(gateway: gwA, channels: ch, tasks: tk, memory: mem, rhythm: rh, documents: docs)
            precondition(srvA.revision == 1 && eng.revision == 1 && docs.documents.count == 1)

            // Re-authenticate on SAME endpoint as Account B -> immediate memory wipe + foreign protection + distinct disk file.
            docs.switchNamespace(nsB)
            eng.configureNamespace(nsB)
            precondition(docs.documents.isEmpty && docs.deletedSourceKeys.isEmpty, "previous account docs leaked into memory on switch!")
            precondition(eng.isProtectingForeignLocalData && eng.revision == 0)
            await eng.pull(gateway: gwB, channels: ch, tasks: tk, memory: mem, rhythm: rh, documents: docs)
            precondition(srvB.puts == 0 && srvB.revision == 0 && docs.documents.isEmpty, "Account A data leaked to Account B VPS!")

            // Account B writes its own doc; disk now holds two distinct `documents-<hash>.json` files.
            _ = docs.createManual(title: "账户B专属文档", kind: .plan, content: "账户B正文")
            await docs.flushPersistence()
            let files = try FileManager.default.contentsOfDirectory(atPath: tempDir.path).filter { $0.hasPrefix("documents-") && $0.hasSuffix(".json") }
            precondition(files.count == 2, "expected 2 isolated namespace document files, got \(files)")

            // Logout immediately clears memory docs & tombstones.
            _ = docs.ingestFromMessage(title: "待删消息文档", kind: .note, content: "测试墓碑", channelID: "c1", channelName: "主频道", sourceMessageID: "msg-logout", sourceIndex: 0)
            if let toDel = docs.document(forSourceKey: "msg-logout#0") { docs.delete(id: toDel.id) }
            precondition(!docs.deletedSourceKeys.isEmpty)
            docs.resetForLogout()
            eng.reset()
            precondition(docs.documents.isEmpty && docs.deletedSourceKeys.isEmpty && eng.isProtectingForeignLocalData)
        }
        print("PASS P0-3 Gateway.accountIdentifier JWT SHA-256 (zero PII), same-endpoint account isolation & logout reset")

        // 13d. P1-3/4/5 + P2-5: Deterministic UUID, rename-safe O(1) dedupe, cross-device synced tombstones, fingerprint, cached progress, channel count.
        do {
            let det1 = DocumentStore.deterministicID(sourceKey: "msg-42#0")
            let det2 = DocumentStore.deterministicID(sourceKey: "msg-42#0")
            let detOther = DocumentStore.deterministicID(sourceKey: "msg-42#1")
            precondition(det1 == det2 && det1 != detOther)

            let fp1 = DocumentStore.contentFingerprint(title: "标题", content: "- [ ] 项1")
            let fp2 = DocumentStore.contentFingerprint(title: "标题", content: "- [x] 项1")
            let fp3 = DocumentStore.contentFingerprint(title: "新标题", content: "- [ ] 项1")
            precondition(fp1 != fp2 && fp1 != fp3 && fp1.count == 64)

            let srv = FakeSyncServer()
            let devA = makeDevice(server: srv)
            let devB = makeDevice(server: srv)
            let devC = makeDevice(server: srv)

            // Device A and Device B independently ingest the same assistant message BEFORE syncing -> identical deterministic UUID!
            guard let docA0 = devA.docs.ingestFromMessage(
                title: "出行清单", kind: .checklist, content: "- [ ] 护照\n- [ ] 充电器",
                channelID: "ch-trip", channelName: "旅行", sourceMessageID: "msg-trip-1", sourceIndex: 0
            ),
            let docA1 = devA.docs.ingestFromMessage(
                title: "行程安排", kind: .plan, content: "## 第一天\n抵达酒店",
                channelID: "ch-trip", channelName: "旅行", sourceMessageID: "msg-trip-1", sourceIndex: 1
            ),
            let docB0 = devB.docs.ingestFromMessage(
                title: "出行清单", kind: .checklist, content: "- [ ] 护照\n- [ ] 充电器",
                channelID: "ch-trip", channelName: "旅行", sourceMessageID: "msg-trip-1", sourceIndex: 0
            ) else {
                fatalError("expected ingestFromMessage to succeed")
            }
            precondition(docA0.id == docB0.id && docA0.sourceKey == "msg-trip-1#0")
            precondition(devA.docs.count(forChannelID: "ch-trip") == 2 && devA.docs.count(forChannelID: nil) == 2)
            precondition(devA.docs.document(forSourceKey: "msg-trip-1#0")?.id == docA0.id)

            // Sync both devices -> zero duplicate documents!
            await devA.eng.pull(gateway: devA.gw, channels: devA.ch, tasks: devA.tk, memory: devA.mem, rhythm: devA.rh, documents: devA.docs)
            await devB.eng.pull(gateway: devB.gw, channels: devB.ch, tasks: devB.tk, memory: devB.mem, rhythm: devB.rh, documents: devB.docs)
            await devA.eng.pull(gateway: devA.gw, channels: devA.ch, tasks: devA.tk, memory: devA.mem, rhythm: devA.rh, documents: devA.docs)
            precondition(devA.docs.documents.count == 2 && devB.docs.documents.count == 2)

            // Device A renames doc0 and toggles a checkbox -> syncs -> Device B pulls & reopens history -> NO duplicate, keeps rename & checkbox!
            _ = devA.docs.updateContent(id: docA0.id, title: "日本自由行终版清单", content: "- [ ] 护照\n- [ ] 充电器", recordVersion: true)
            let toggled = devA.docs.toggleCheckbox(documentID: docA0.id, lineIndex: 0)
            precondition(toggled?.checklistProgress.completed == 1 && toggled?.checklistProgress.total == 2)
            await devA.eng.flush(gateway: devA.gw, channels: devA.ch, tasks: devA.tk, memory: devA.mem, rhythm: devA.rh, documents: devA.docs)
            await devB.eng.pull(gateway: devB.gw, channels: devB.ch, tasks: devB.tk, memory: devB.mem, rhythm: devB.rh, documents: devB.docs)
            precondition(devB.docs.document(id: docA0.id)?.title == "日本自由行终版清单")
            precondition(devB.docs.document(id: docA0.id)?.checklistProgress.completed == 1)

            let reopened = devB.docs.ingestFromMessage(
                title: "出行清单", kind: .checklist, content: "- [ ] 护照\n- [ ] 充电器",
                channelID: "ch-trip", channelName: "旅行", sourceMessageID: "msg-trip-1", sourceIndex: 0
            )
            precondition(reopened?.id == docA0.id && devB.docs.documents.count == 2)
            precondition(reopened?.title == "日本自由行终版清单" && reopened?.content == "- [x] 护照\n- [ ] 充电器")

            // Device A deletes doc0 -> tombstone syncs to Device B -> Device B reopens history -> NEVER resurrects!
            // Sibling doc1 (`msg-trip-1#1`) remains alive and unblocked!
            devA.docs.delete(id: docA0.id)
            precondition(devA.docs.isSourceDeleted("msg-trip-1#0") && !devA.docs.isSourceDeleted("msg-trip-1#1"))
            precondition(devA.docs.count(forChannelID: "ch-trip") == 1)
            await devA.eng.flush(gateway: devA.gw, channels: devA.ch, tasks: devA.tk, memory: devA.mem, rhythm: devA.rh, documents: devA.docs)
            await devB.eng.pull(gateway: devB.gw, channels: devB.ch, tasks: devB.tk, memory: devB.mem, rhythm: devB.rh, documents: devB.docs)
            precondition(devB.docs.documents.map(\.id) == [docA1.id])
            precondition(devB.docs.isSourceDeleted("msg-trip-1#0") && !devB.docs.isSourceDeleted("msg-trip-1#1"))
            let attemptResurrect = devB.docs.ingestFromMessage(
                title: "出行清单", kind: .checklist, content: "- [ ] 护照\n- [ ] 充电器",
                channelID: "ch-trip", channelName: "旅行", sourceMessageID: "msg-trip-1", sourceIndex: 0
            )
            precondition(attemptResurrect == nil && devB.docs.documents.map(\.id) == [docA1.id], "deleted doc resurrected from history!")

            // Offline Device C (never synced, base == nil) ingested doc0 before syncing -> pulling tombstones suppresses resurrection!
            _ = devC.docs.ingestFromMessage(
                title: "出行清单", kind: .checklist, content: "- [ ] 护照\n- [ ] 充电器",
                channelID: "ch-trip", channelName: "旅行", sourceMessageID: "msg-trip-1", sourceIndex: 0
            )
            await devC.eng.pull(gateway: devC.gw, channels: devC.ch, tasks: devC.tk, memory: devC.mem, rhythm: devC.rh, documents: devC.docs)
            precondition(devC.docs.documents.map(\.id) == [docA1.id] && devC.docs.isSourceDeleted("msg-trip-1#0"), "base-less device resurrected tombstoned doc!")
        }
        print("PASS P1-3/4/5 & P2-5 deterministic UUID, rename-safe O(1) dedupe, cross-device tombstones, cached progress & count")

        // 13e. P1-6: Immediate synchronous mutation on cold start must NEVER overwrite existing disk `documents.json`.
        do {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ultron-p16-test-\(UUID().uuidString)", isDirectory: true)
            let fileURL = tempDir.appendingPathComponent("documents.json", isDirectory: false)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            // Seed disk with 2 existing docs + 1 tombstone.
            let seedStore = DocumentStore(inMemory: false, storageURL: fileURL)
            await seedStore.ensureLoaded()
            let existing1 = seedStore.createManual(title: "既有磁盘文档1", kind: .note, content: "不能被覆盖1")
            let existing2 = seedStore.createManual(title: "既有磁盘文档2", kind: .plan, content: "不能被覆盖2")
            if let tempDoc = seedStore.ingestFromMessage(title: "已删文档", kind: .note, content: "墓碑验证", channelID: nil, channelName: nil, sourceMessageID: "msg-disk-del", sourceIndex: 0) {
                seedStore.delete(id: tempDoc.id)
            }
            await seedStore.flushPersistence()

            // Cold launch: mutate IMMEDIATELY BEFORE awaiting `ensureLoaded()`!
            let coldStore = DocumentStore(inMemory: false, storageURL: fileURL)
            let coldDoc = coldStore.createManual(title: "冷启立改文档", kind: .checklist, content: "- [ ] 立即写入")
            await coldStore.flushPersistence()

            // Reload fresh from disk: all 3 documents AND the tombstone must be intact!
            let verifyStore = DocumentStore(inMemory: false, storageURL: fileURL)
            await verifyStore.ensureLoaded()
            precondition(Set(verifyStore.documents.map(\.id)) == [existing1.id, existing2.id, coldDoc.id], "cold-start write destroyed existing disk docs!")
            precondition(verifyStore.isSourceDeleted("msg-disk-del#0"), "cold-start write lost disk tombstones!")
        }
        print("PASS P1-6 cold-start immediate mutation merges cleanly without overwriting existing disk documents.json")

        // 13f. P1-7 & P1-8: Explicit `DocumentSaveError.exceedsSizeLimit` + Cloud payload budget auto-trims `previousVersions` & preserves basic data.
        do {
            let store = DocumentStore(inMemory: true)
            let doc = store.createManual(title: "大小限制测试", kind: .note, content: "初始内容")

            let exactLimit = String(repeating: "a", count: DocumentStore.maxDocumentUTF8Bytes)
            let ok = try store.tryUpdateContent(id: doc.id, content: exactLimit, recordVersion: false)
            precondition(ok?.content.utf8.count == DocumentStore.maxDocumentUTF8Bytes)

            let overCJK = String(repeating: "测", count: 22_000) // 66,000 UTF-8 bytes > 64,000
            do {
                _ = try store.tryUpdateContent(id: doc.id, content: overCJK, recordVersion: true)
                fatalError("expected DocumentSaveError.exceedsSizeLimit")
            } catch let error as DocumentStore.DocumentSaveError {
                precondition(error == .exceedsSizeLimit(actualBytes: overCJK.utf8.count, maxBytes: DocumentStore.maxDocumentUTF8Bytes))
            }
            // Existing content remained untouched (no silent truncation).
            precondition(store.document(id: doc.id)?.content == exactLimit)

            // Tier 1 P1-8: 8 docs × ~56 KB each + 6 full snapshots -> >2.5 MB raw, auto-trims `previousVersions` and syncs full current content!
            let srv1 = FakeSyncServer()
            let dev1 = makeDevice(server: srv1)
            var expectedCurrentBodies: [UUID: String] = [:]
            for idx in 0..<8 {
                let d = dev1.docs.createManual(title: "大版本文档\(idx)", kind: .note, content: String(repeating: "A", count: 55_000) + "-\(idx)-v0")
                for step in 1...6 {
                    let body = String(repeating: Character(UnicodeScalar(65 + step)!), count: 55_000) + "-\(idx)-v\(step)"
                    _ = try dev1.docs.tryUpdateContent(id: d.id, content: body, summary: "v\(step)", recordVersion: true)
                    expectedCurrentBodies[d.id] = body
                }
            }
            let rawBytes = try dev1.eng.localSnapshot(
                channels: dev1.ch, tasks: dev1.tk, memory: dev1.mem, rhythm: dev1.rh, documents: dev1.docs
            ).encodedData().count
            precondition(rawBytes > CloudSyncEngine.safePayloadBudgetBytes, "test fixture should exceed 2.5MB budget (actual=\(rawBytes))")

            await dev1.eng.pull(gateway: dev1.gw, channels: dev1.ch, tasks: dev1.tk, memory: dev1.mem, rhythm: dev1.rh, documents: dev1.docs)
            precondition(srv1.revision == 1 && !dev1.eng.hasPendingChanges && !dev1.eng.payloadBudgetExceeded)
            if case .synced = dev1.eng.status {} else { fatalError("expected .synced after auto-trimming version history") }
            let serverData = try JSONSerialization.data(withJSONObject: srv1.document)
            precondition(serverData.count <= CloudSyncEngine.safePayloadBudgetBytes)
            let serverPayload = try CloudSyncPayload.decodeAuthoritative(from: serverData)
            precondition(serverPayload.documents.count == 8)
            for serverDoc in serverPayload.documents {
                precondition(serverDoc.content == expectedCurrentBodies[serverDoc.id], "current document content must stay 100% intact!")
                precondition(serverDoc.previousVersions.count < 6, "old version snapshots should be auto-trimmed")
            }

            // Tier 2 P1-8: Even with zero `previousVersions`, >2.5 MB of current documents must NOT block basic data sync or stick in `.offline`.
            let srv2 = FakeSyncServer()
            let dev2 = makeDevice(server: srv2)
            for idx in 0..<48 {
                _ = dev2.docs.createManual(title: "超额文档\(idx)", kind: .note, content: String(repeating: "X", count: 56_000) + "-\(idx)")
            }
            dev2.tk.addTask(title: "预算超限时基础任务仍同步")
            await dev2.eng.pull(gateway: dev2.gw, channels: dev2.ch, tasks: dev2.tk, memory: dev2.mem, rhythm: dev2.rh, documents: dev2.docs)
            precondition(srv2.revision == 1, "basic data push must succeed even when documents exceed budget")
            precondition(dev2.eng.payloadBudgetExceeded && dev2.eng.syncWarning != nil)
            precondition(dev2.eng.status != .offline, "must provide clear readable status instead of sticking in .offline")
            precondition(dev2.eng.statusSummary.contains("上限"))
            let basicSnap = try CloudSyncPayload.decodeSnapshot(from: try JSONSerialization.data(withJSONObject: srv2.document))
            precondition(!basicSnap.hasDocumentsField && basicSnap.payload.tasks.map(\.title) == ["预算超限时基础任务仍同步"])
        }
        print("PASS P1-7 & P1-8 DocumentSaveError.exceedsSizeLimit, auto-trim previousVersions & basic-data budget resilience")

        // 13g. P2-6: Self-closing `<ultron_doc .../>` & final-mode (`isStreaming: false`) unclosed tag boundary safety.
        do {
            let selfClosing = "前文说明\n<ultron_doc title=\"A\"/>\n后续正文不能被吞掉"
            for streaming in [true, false] {
                let res = DocumentStreamSplitter.split(selfClosing, isStreaming: streaming)
                precondition(res.hasAnyDocumentMarkup && res.completedDocs.isEmpty && res.streamingDoc == nil)
                precondition(res.prose.contains("前文说明") && res.prose.contains("后续正文不能被吞掉"), "self-closing tag swallowed prose (streaming=\(streaming)): \(res.prose)")
            }

            let selfClosingThenValid = "<ultron_doc title=\"Empty\" />\n<ultron_doc title=\"a/b\" kind=\"note\">含斜杠标题的正文</ultron_doc>\n尾声"
            let resMixed = DocumentStreamSplitter.split(selfClosingThenValid, isStreaming: false)
            precondition(resMixed.completedDocs.count == 1 && resMixed.completedDocs[0].title == "a/b" && resMixed.completedDocs[0].content == "含斜杠标题的正文")
            precondition(resMixed.prose == "尾声" && resMixed.streamingDoc == nil)

            // Final mode (`isStreaming: false`): unclosed `<ultron_doc ...>` does NOT swallow following legitimate dialogue.
            let malformedFinal = "先提醒一下：\n<ultron_doc title=\"未闭合文档\">\n后续合法对话内容必须完整保留。"
            let finalRes = DocumentStreamSplitter.split(malformedFinal, isStreaming: false)
            precondition(finalRes.completedDocs.isEmpty && finalRes.streamingDoc == nil)
            precondition(finalRes.prose.contains("先提醒一下：") && finalRes.prose.contains("后续合法对话内容必须完整保留。"))

            // Final mode: unclosed opening tag (`<ultron_doc title="半截`) does NOT swallow subsequent lines.
            let malformedOpenFinal = "提示：<ultron_doc title=\"半截\n后面的合法回复"
            let openFinalRes = DocumentStreamSplitter.split(malformedOpenFinal, isStreaming: false)
            precondition(openFinalRes.completedDocs.isEmpty && openFinalRes.streamingDoc == nil)
            precondition(openFinalRes.prose.contains("后面的合法回复"))

            // Final mode: lone trailing `<` is preserved literally; streaming mode strips `\n<` and `</ultron_doc` + >8 spaces.
            let trailingLT = "比较结果：\n<"
            precondition(DocumentStreamSplitter.split(trailingLT, isStreaming: false).prose == trailingLT)
            precondition(DocumentStreamSplitter.split(trailingLT, isStreaming: true).prose == "比较结果：")

            let longSpacePartialClose = "<ultron_doc title=\"流式\">正文内容\n</ultron_doc                    "
            let streamCloseRes = DocumentStreamSplitter.split(longSpacePartialClose, isStreaming: true)
            precondition(streamCloseRes.streamingDoc?.content == "正文内容")

            let loneNewlineLTInStream = "<ultron_doc title=\"流式\">第一行\n<"
            precondition(DocumentStreamSplitter.split(loneNewlineLTInStream, isStreaming: true).streamingDoc?.content == "第一行")
            let inlineLTInStream = "<ultron_doc title=\"流式\">if a <"
            precondition(DocumentStreamSplitter.split(inlineLTInStream, isStreaming: true).streamingDoc?.content == "if a <")
        }
        print("PASS P2-6 XML self-closing tags, quoted slash attributes & final-mode vs streaming-mode boundary safety")

        // 14. ReminderActions: ultron-action extraction (streaming unclosed, malformed JSON, unknown types, >5 cap),
        // reminder matching rules, UserDefaults persistence cap (200), and StructuredUserMessage hiding `[本机操作说明]`.
        do {
            // 14a. Extraction: complete + create (with & without due) + normal code block preserved
            let mixedReply = """
            好的，确认后我帮你处理这两条提醒。

            ```swift
            let keep = true
            ```

            ```ultron-action
            {"type":"complete_reminder","title":"买牛奶"}
            ```

            ```ultron-action
            {"type":"create_reminder","title":"提交报销","due":"2026-12-15T09:00:00+08:00"}
            ```

            ```ultron-action
            {"type":"create_reminder","title":"买咖啡豆"}
            ```
            """
            let parsedMixed = AssistantActions.extract(mixedReply)
            precondition(!parsedMixed.display.contains("ultron-action") && !parsedMixed.display.contains("complete_reminder"))
            precondition(parsedMixed.display.contains("好的，确认后我帮你处理这两条提醒。") && parsedMixed.display.contains("let keep = true"))
            precondition(parsedMixed.actions.count == 3)
            if case .completeReminder(let t0) = parsedMixed.actions[0].kind {
                precondition(t0 == "买牛奶")
            } else {
                fatalError("expected completeReminder at index 0")
            }
            if case .createReminder(let t1, let due1, let hasTime1) = parsedMixed.actions[1].kind {
                precondition(t1 == "提交报销" && due1 != nil && hasTime1)
            } else {
                fatalError("expected createReminder with due at index 1")
            }
            if case .createReminder(let t2, let due2, _) = parsedMixed.actions[2].kind {
                precondition(t2 == "买咖啡豆" && due2 == nil)
            } else {
                fatalError("expected createReminder without due at index 2")
            }

            // 14b. Unclosed streaming block & partial opening fence are hidden completely
            let streamingUnclosed = "好的，这就安排：\n\n```ultron-action\n{\"type\":\"complete_reminder\",\"title\":\"半截"
            let parsedStreaming = AssistantActions.extract(streamingUnclosed)
            precondition(parsedStreaming.display == "好的，这就安排：" && parsedStreaming.actions.isEmpty)

            let partialFence = "好的\n```ultron-"
            let parsedPartialFence = AssistantActions.extract(partialFence)
            precondition(parsedPartialFence.display == "好的" && parsedPartialFence.actions.isEmpty)

            // 14c. Malformed JSON, unknown type, missing title are stripped & ignored; max 5 actions cap
            let noisyReply = """
            已整理：
            ```ultron-action
            {bad json
            ```
            ```ultron-action
            {"type":"delete_everything","title":"危险"}
            ```
            ```ultron-action
            {"type":"complete_reminder","title":"   "}
            ```
            ```ultron-action
            {"type":"create_reminder","title":"任务1"}
            ```
            ```ultron-action
            {"type":"create_reminder","title":"任务2"}
            ```
            ```ultron-action
            {"type":"create_reminder","title":"任务3"}
            ```
            ```ultron-action
            {"type":"create_reminder","title":"任务4"}
            ```
            ```ultron-action
            {"type":"create_reminder","title":"任务5"}
            ```
            ```ultron-action
            {"type":"create_reminder","title":"任务6"}
            ```
            """
            let parsedNoisy = AssistantActions.extract(noisyReply)
            precondition(parsedNoisy.display == "已整理：" && parsedNoisy.actions.count == 5)
            precondition(parsedNoisy.actions.map(\.title) == ["任务1", "任务2", "任务3", "任务4", "任务5"])

            // 14d. Matching rules: exact first, then case/whitespace-insensitive unique contains; 0 or >1 -> nil
            let pool = [
                ReminderActionItem(id: "r1", title: "买牛奶"),
                ReminderActionItem(id: "r2", title: "去超市买牛奶和面包"),
                ReminderActionItem(id: "r3", title: "Send Weekly Report"),
                ReminderActionItem(id: "r4", title: "交水费"),
                ReminderActionItem(id: "r5", title: "交电费")
            ]
            precondition(AssistantActions.matchReminder(title: "买牛奶", in: pool)?.id == "r1")
            precondition(AssistantActions.matchReminder(title: "send   weekly report", in: pool)?.id == "r3")
            precondition(AssistantActions.matchReminder(title: "WEEKLY", in: pool)?.id == "r3")
            precondition(AssistantActions.matchReminder(title: "面包", in: pool)?.id == "r2")
            precondition(AssistantActions.matchReminder(title: "交", in: pool) == nil)
            precondition(AssistantActions.matchReminder(title: "交水费和网费", in: pool) == nil)
            let deletion = AssistantActions.extract("好\n```ultron-action\n{\"type\":\"delete_reminder\",\"title\":\"交水费\"}\n```")
            precondition(deletion.actions.map(\.kind) == [.deleteReminder(title: "交水费")])
            precondition(AssistantActionStatus.deleted.shouldPersist)
            precondition(AssistantActions.matchReminder(title: "不存在的提醒", in: pool) == nil)
            let dupPool = [
                ReminderActionItem(id: "d1", title: "开会"),
                ReminderActionItem(id: "d2", title: "开会")
            ]
            precondition(AssistantActions.matchReminder(title: "开会", in: dupPool) == nil)

            // 14e. Prompt instruction generator + trigger condition + StructuredUserMessage hiding `[本机操作说明]`
            precondition(!AssistantActions.shouldAppendReminderInstructions(remindersAuthorized: false, attachedLocalSchedule: true, userText: "勾掉提醒"))
            precondition(!AssistantActions.shouldAppendReminderInstructions(remindersAuthorized: true, attachedLocalSchedule: false, userText: "今天天气不错"))
            precondition(AssistantActions.shouldAppendReminderInstructions(remindersAuthorized: true, attachedLocalSchedule: true, userText: "今天怎么安排"))
            precondition(AssistantActions.shouldAppendReminderInstructions(remindersAuthorized: true, attachedLocalSchedule: false, userText: "帮我勾掉买牛奶"))

            let manyReminders = (1...25).map { idx in
                ReminderActionItem(id: "m\(idx)", title: "待办\(idx)", dueDate: idx == 1 ? RoutineDateCodec.parseISO8601("2026-12-15T09:00:00+08:00") : nil)
            }
            let instructionBlock = AssistantActions.buildReminderInstruction(reminders: manyReminders)
            precondition(instructionBlock.hasPrefix("[本机操作说明]\n"))
            precondition(!instructionBlock.contains("\n\n"))
            precondition(instructionBlock.contains("待办20") && !instructionBlock.contains("待办21") && instructionBlock.contains("其余 5 条已省略"))

            let userWithOnlyInstruction = "帮我把买牛奶这个提醒勾掉\n\n\(instructionBlock)"
            let parsedHiddenOnly = StructuredUserMessage.parse(userWithOnlyInstruction)
            precondition(parsedHiddenOnly.displayText == "帮我把买牛奶这个提醒勾掉")
            precondition(parsedHiddenOnly.attachments.isEmpty && parsedHiddenOnly.summaryLabel == nil)
            precondition(parsedHiddenOnly.previewTitle == "帮我把买牛奶这个提醒勾掉")
            precondition(Conversation.clean(userWithOnlyInstruction) == "帮我把买牛奶这个提醒勾掉")

            let userWithContextAndInstruction = """
            帮我看下今天要做什么

            [本机脱敏全景上下文]
            【今日日程】
            - 10:00 评审

            \(instructionBlock)
            """
            let parsedCombined = StructuredUserMessage.parse(userWithContextAndInstruction)
            precondition(parsedCombined.displayText == "帮我看下今天要做什么")
            precondition(parsedCombined.attachments.count == 1 && parsedCombined.attachments[0].title == "今日端侧上下文")
            precondition(parsedCombined.summaryLabel == "已附带今日端侧上下文")
            precondition(Conversation.clean(userWithContextAndInstruction) == "帮我看下今天要做什么")

            let inlineActionHeaderMention = StructuredUserMessage.parse("请问 [本机操作说明] 是什么格式？")
            precondition(inlineActionHeaderMention.kind == .plain && inlineActionHeaderMention.displayText == "请问 [本机操作说明] 是什么格式？")

            // 14f. UserDefaults persistence & 200-entry cap
            let actionSuiteName = "app.zhaoxi.ultron.actions.test.\(UUID().uuidString)"
            let actionDefaults = UserDefaults(suiteName: actionSuiteName)!
            defer { actionDefaults.removePersistentDomain(forName: actionSuiteName) }

            let k1 = AssistantActions.storageKey(sessionID: "sess-a", rawBlock: #"{"type":"complete_reminder","title":"买牛奶"}"#)
            let k1Same = AssistantActions.storageKey(sessionID: "sess-a", rawBlock: " {\"type\":\"complete_reminder\",\"title\":\"买牛奶\"}\r\n")
            let kOtherSession = AssistantActions.storageKey(sessionID: "sess-b", rawBlock: #"{"type":"complete_reminder","title":"买牛奶"}"#)
            precondition(k1 == k1Same && k1 != kOtherSession)

            let store1 = AssistantActionStateStore(inMemory: false, defaults: actionDefaults)
            for idx in 0..<205 {
                let k = AssistantActions.storageKey(sessionID: "sess-cap", rawBlock: "{\"type\":\"create_reminder\",\"title\":\"t\(idx)\"}")
                store1.setStatus(.created, forKey: k)
            }
            precondition(store1.persistedCount == AssistantActionStateStore.maxPersistedCount)
            let store2 = AssistantActionStateStore(inMemory: false, defaults: actionDefaults)
            let oldestKey = AssistantActions.storageKey(sessionID: "sess-cap", rawBlock: "{\"type\":\"create_reminder\",\"title\":\"t0\"}")
            let newestKey = AssistantActions.storageKey(sessionID: "sess-cap", rawBlock: "{\"type\":\"create_reminder\",\"title\":\"t204\"}")
            precondition(store2.status(forKey: oldestKey) == nil && store2.status(forKey: newestKey) == .created)
        }
        print("PASS ReminderActions extract, matchReminder, UserDefaults cap & StructuredUserMessage [本机操作说明] hiding")
    }

    @MainActor static func composerStackProbes() throws {
        // ComposerStackHysteresis pure-logic state machine
        do {
            let h = ComposerStackHysteresis.standard
            precondition(h.enterRightSafetyMargin == 10 && h.exitWidthRatio == 0.65)
            precondition(h.lineWrapHeightDelta == 6 && h.singleLineHeightTolerance == 4 && h.minimumInlineWidth == 40)

            // Available inline width calculation & non-finite guards
            let chatWidth = ComposerStackHysteresis.inlineAvailableWidth(
                containerWidth: 360,
                hasLeading: true,
                leadingReserveWidth: 34,
                trailingTypingReserveWidth: 34
            )
            precondition(abs(chatWidth - 263) < 0.001, "expected 263, got \(chatWidth)")
            let taskWidth = ComposerStackHysteresis.inlineAvailableWidth(
                containerWidth: 360,
                hasLeading: false,
                leadingReserveWidth: 34,
                trailingTypingReserveWidth: 34
            )
            precondition(abs(taskWidth - 304) < 0.001, "expected 304, got \(taskWidth)")
            precondition(ComposerStackHysteresis.inlineAvailableWidth(containerWidth: 0, hasLeading: true, leadingReserveWidth: 34, trailingTypingReserveWidth: 34) == 0)
            precondition(ComposerStackHysteresis.inlineAvailableWidth(containerWidth: .nan, hasLeading: true, leadingReserveWidth: 34, trailingTypingReserveWidth: 34) == 0)
            precondition(ComposerStackHysteresis.inlineAvailableWidth(containerWidth: .infinity, hasLeading: true, leadingReserveWidth: 34, trailingTypingReserveWidth: 34) == 0)

            // Rule 1: empty / whitespace-only collapses immediately even from stacked
            precondition(!h.nextStackedState(currentlyStacked: true, text: "", inlineAvailableWidth: 260, estimatedSingleLineWidth: 240, measuredFieldHeight: 44, singleLineFieldHeight: 22))
            precondition(!h.nextStackedState(currentlyStacked: true, text: "   \n\t ", inlineAvailableWidth: 260, estimatedSingleLineWidth: 240, measuredFieldHeight: 44, singleLineFieldHeight: 22))

            // Narrow / non-finite available width preserves current state
            precondition(!h.nextStackedState(currentlyStacked: false, text: "hello", inlineAvailableWidth: 40, estimatedSingleLineWidth: 200, measuredFieldHeight: 44, singleLineFieldHeight: 22))
            precondition(h.nextStackedState(currentlyStacked: true, text: "hello", inlineAvailableWidth: 40, estimatedSingleLineWidth: 10, measuredFieldHeight: 22, singleLineFieldHeight: 22))
            precondition(!h.nextStackedState(currentlyStacked: false, text: "hello", inlineAvailableWidth: .nan, estimatedSingleLineWidth: 200, measuredFieldHeight: 44, singleLineFieldHeight: 22))
            precondition(h.nextStackedState(currentlyStacked: true, text: "hello", inlineAvailableWidth: .infinity, estimatedSingleLineWidth: 10, measuredFieldHeight: 22, singleLineFieldHeight: 22))

            // Rule 2: explicit newline always stacks regardless of short width
            precondition(h.nextStackedState(currentlyStacked: false, text: "第一行\n第二行", inlineAvailableWidth: 260, estimatedSingleLineWidth: 40, measuredFieldHeight: 22, singleLineFieldHeight: 22))
            precondition(h.nextStackedState(currentlyStacked: true, text: "a\rb", inlineAvailableWidth: 260, estimatedSingleLineWidth: 20, measuredFieldHeight: 22, singleLineFieldHeight: 22))

            // Rule 3: single-line stay vs near-right-edge entry vs soft-wrap height entry
            precondition(!h.nextStackedState(currentlyStacked: false, text: "短句", inlineAvailableWidth: 260, estimatedSingleLineWidth: 100, measuredFieldHeight: 22, singleLineFieldHeight: 22))
            precondition(!h.nextStackedState(currentlyStacked: false, text: "临界前", inlineAvailableWidth: 260, estimatedSingleLineWidth: 249, measuredFieldHeight: 22, singleLineFieldHeight: 22))
            precondition(h.nextStackedState(currentlyStacked: false, text: "贴近右边", inlineAvailableWidth: 260, estimatedSingleLineWidth: 250, measuredFieldHeight: 22, singleLineFieldHeight: 22))
            precondition(h.nextStackedState(currentlyStacked: false, text: "自动折行", inlineAvailableWidth: 260, estimatedSingleLineWidth: 180, measuredFieldHeight: 42, singleLineFieldHeight: 22))

            // Rule 4: 0.65x exit deadband prevents Pinyin commit flicker (~25% shrink stays stacked)
            precondition(h.nextStackedState(currentlyStacked: true, text: "中文拼音上屏缩短", inlineAvailableWidth: 260, estimatedSingleLineWidth: 185, measuredFieldHeight: 22, singleLineFieldHeight: 22))
            precondition(h.nextStackedState(currentlyStacked: true, text: "恰好在退出边界", inlineAvailableWidth: 260, estimatedSingleLineWidth: 169, measuredFieldHeight: 22, singleLineFieldHeight: 22))
            // Clearly short width but still wrapped height (> singleLine + 4) stays stacked
            precondition(h.nextStackedState(currentlyStacked: true, text: "仍为两行高度", inlineAvailableWidth: 260, estimatedSingleLineWidth: 120, measuredFieldHeight: 40, singleLineFieldHeight: 22))
            // Below 0.65x width AND single-line height collapses smoothly back to single line
            precondition(!h.nextStackedState(currentlyStacked: true, text: "删短了", inlineAvailableWidth: 260, estimatedSingleLineWidth: 160, measuredFieldHeight: 24, singleLineFieldHeight: 22))

            // Clamped initializer bounds
            let clamped = ComposerStackHysteresis(
                enterRightSafetyMargin: -5,
                exitWidthRatio: 1.5,
                lineWrapHeightDelta: 0,
                singleLineHeightTolerance: -2,
                minimumInlineWidth: 0
            )
            precondition(clamped.enterRightSafetyMargin == 0 && clamped.exitWidthRatio == 0.95)
            precondition(clamped.lineWrapHeightDelta == 1 && clamped.singleLineHeightTolerance == 0 && clamped.minimumInlineWidth == 1)
        }
        print("PASS ComposerStackHysteresis inline width, entry, Pinyin deadband & collapse")
    }

    @MainActor static func channelArchiveProbes() throws {
        // ChannelTint.duetPalette10, ChannelIconCatalog.duet24, soft-archive, instructions & sync dedupe
        do {
            precondition(ChannelTint.duetPalette10 == [.blush, .plum, .coral, .vermilion, .amber, .matcha, .jade, .slate, .indigo, .lavender])
            precondition(ChannelTint.allCases.count == 11 && ChannelTint.allCases.contains(.stone) && !ChannelTint.duetPalette10.contains(.stone))
            precondition(ChannelIconCatalog.duet24.count == 24 && ChannelIconCatalog.all.count == 30)
            precondition(ChannelIconCatalog.duet24 == Array(ChannelIconCatalog.all.prefix(24)))

            // Legacy local JSON without `isArchived` decodes with `isArchived == false`
            let legacyLocalJSON = Data(#"{"id":"s-legacy","name":"旧频道","icon":"airplane","tint":"slate","note":"保留说明","isPrimary":false,"updatedAt":1700000000,"channelRules":["规则1"]}"#.utf8)
            let legacyLocal = try JSONDecoder().decode(ChannelProfile.self, from: legacyLocalJSON)
            precondition(legacyLocal.id == "s-legacy" && legacyLocal.name == "旧频道" && !legacyLocal.isArchived)
            precondition(legacyLocal.note == "保留说明" && legacyLocal.channelRules == ["规则1"])

            // Round-trip `isArchived: true`
            let archivedCopy = ChannelProfile(id: "s-arch", name: "已归档", icon: "book.closed", tint: .jade, note: "旧笔记", isPrimary: false, isArchived: true)
            let decodedArchived = try JSONDecoder().decode(ChannelProfile.self, from: try JSONEncoder().encode(archivedCopy))
            precondition(decodedArchived.isArchived && decodedArchived.note == "旧笔记" && decodedArchived.tint == .jade)

            // Legacy CloudSyncPayload JSON omitting `isArchived` decodes cleanly
            let legacyCloudJSON = Data(#"{"revision":4,"channels":[{"id":"s-cloud","name":"云端旧频道","icon":"house","tint":"coral","note":"","isPrimary":true,"updatedAt":"2027-01-01T00:00:00Z","channelRules":[]}],"tasks":[],"memories":[]}"#.utf8)
            let legacyCloud = try CloudSyncPayload.decode(from: legacyCloudJSON)
            precondition(legacyCloud.channels.count == 1 && legacyCloud.channels[0].id == "s-cloud" && !legacyCloud.channels[0].isArchived && legacyCloud.channels[0].isPrimary)

            // `resolvedInstructionsSnippet()` merges multiline note + channelRules with zero blank lines & folds cleanly
            let emptyProfile = ChannelProfile(id: "s-empty", name: "空白")
            precondition(emptyProfile.resolvedInstructionsSnippet() == nil)
            let ruleProfile = ChannelProfile(
                id: "s-rules",
                name: "项目频道",
                note: "先给结论\n\n- 控制在三点内\n• 标注风险点",
                channelRules: ["控制在三点内", "给出下一步行动"]
            )
            guard let snippet = ruleProfile.resolvedInstructionsSnippet() else {
                fatalError("expected resolvedInstructionsSnippet")
            }
            precondition(snippet.hasPrefix("[频道专属规则]\n") && !snippet.contains("\n\n"))
            precondition(snippet.contains("- 先给结论") && snippet.contains("- 控制在三点内") && snippet.contains("- 标注风险点") && snippet.contains("- 给出下一步行动"))
            let snippetLines = snippet.components(separatedBy: "\n")
            precondition(snippetLines.count == 5, "expected deduplicated header + 4 bullets, got \(snippetLines)")
            let parsedInstr = StructuredUserMessage.parse("帮我看下这周进度\n\n\(snippet)")
            precondition(parsedInstr.kind == .contextual && parsedInstr.displayText == "帮我看下这周进度")
            precondition(parsedInstr.attachments.count == 1 && parsedInstr.attachments[0].title == "频道专属规则")
            precondition(parsedInstr.summaryLabel == "已附带频道专属规则")
            precondition(Conversation.clean("帮我看下这周进度\n\n\(snippet)") == "帮我看下这周进度")

            // Soft-archive & unarchive lifecycle preserves metadata and excludes archived from pinned/primary
            let store = ChannelStore(inMemory: true)
            var mutations = 0
            store.onDidMutate = { mutations += 1 }
            store.setPrimary(sessionID: "s-main", fallbackTitle: "全部")
            store.upsert(ChannelProfile(
                id: "s-trip",
                name: "东京出行",
                icon: "airplane",
                tint: .slate,
                note: "优先直飞",
                defaultTone: .concise,
                channelRules: ["预算两万内"]
            ))
            store.markUnread("s-trip")
            precondition(store.isUnread("s-trip"))

            let convs = try Conversation.list([
                "sessions": [
                    ["id": "s-main", "title": "全部", "message_count": 3],
                    ["id": "s-trip", "title": "东京出行", "message_count": 5]
                ]
            ])
            precondition(store.pinnedProfiles(matching: convs).map(\.0.id) == ["s-main", "s-trip"])
            precondition(store.secondaryProfiles(matching: convs).map(\.0.id) == ["s-trip"])

            let mutationsBeforeArchive = mutations
            store.markArchived("s-trip")
            precondition(mutations == mutationsBeforeArchive + 1)
            precondition(!store.isUnread("s-trip"))
            guard let archivedTrip = store.profile(for: "s-trip") else { fatalError("soft archive must keep profile") }
            precondition(archivedTrip.isArchived && !archivedTrip.isPrimary)
            precondition(archivedTrip.name == "东京出行" && archivedTrip.icon == "airplane" && archivedTrip.tint == .slate)
            precondition(archivedTrip.note == "优先直飞" && archivedTrip.defaultTone == .concise && archivedTrip.channelRules == ["预算两万内"])
            precondition(store.pinnedProfiles(matching: convs).map(\.0.id) == ["s-main"])
            precondition(store.secondaryProfiles(matching: convs).isEmpty)

            // Idempotent re-archive must not mutate again
            store.markArchived("s-trip")
            precondition(mutations == mutationsBeforeArchive + 1)

            // `clearAllNonCustomIfNeeded()` must not remove archived profiles (even placeholder-shaped)
            store.upsert(ChannelProfile(id: "s-arch-placeholder", name: "", icon: "sparkles", isArchived: true))
            precondition(store.clearAllNonCustomIfNeeded() == 0 && store.profile(for: "s-arch-placeholder") != nil)

            // `upsert` with `isArchived: true, isPrimary: true` forces `isPrimary = false` without stealing active primary
            store.upsert(ChannelProfile(id: "s-arch-try-primary", name: "归档试图抢主", isPrimary: true, isArchived: true))
            precondition(store.profile(for: "s-arch-try-primary")?.isPrimary == false && store.profile(for: "s-arch-try-primary")?.isArchived == true)
            precondition(store.primaryProfile()?.id == "s-main")

            // `exportProfiles()` retains archived profiles ordered after active ones
            let exported = store.exportProfiles()
            precondition(exported.first?.id == "s-main" && exported.contains(where: { $0.id == "s-trip" && $0.isArchived }))

            // `markUnarchived` restores lossless metadata and returns to pinned/secondary lists
            let mutationsBeforeUnarchive = mutations
            store.markUnarchived("s-trip")
            precondition(mutations == mutationsBeforeUnarchive + 1)
            guard let restoredTrip = store.profile(for: "s-trip") else { fatalError("missing restored profile") }
            precondition(!restoredTrip.isArchived && restoredTrip.name == "东京出行" && restoredTrip.icon == "airplane" && restoredTrip.tint == .slate)
            precondition(restoredTrip.note == "优先直飞" && restoredTrip.defaultTone == .concise && restoredTrip.channelRules == ["预算两万内"])
            precondition(store.secondaryProfiles(matching: convs).map(\.0.id) == ["s-trip"])
            store.markUnarchived("s-trip")
            precondition(mutations == mutationsBeforeUnarchive + 1)

            // `applyCloudProfiles` preserves `isArchived` and strips `isPrimary` from archived entries without firing `onDidMutate`
            let mutationsBeforeCloud = mutations
            store.applyCloudProfiles([
                ChannelProfile(id: "s-main", name: "全部", isPrimary: true, isArchived: false),
                ChannelProfile(id: "s-cloud-arch", name: "云归档", icon: "folder", tint: .plum, isPrimary: true, isArchived: true)
            ])
            precondition(mutations == mutationsBeforeCloud)
            precondition(store.primaryProfile()?.id == "s-main")
            precondition(store.profile(for: "s-cloud-arch")?.isArchived == true && store.profile(for: "s-cloud-arch")?.isPrimary == false)

            // `detachSession` permanently removes profile
            store.detachSession("s-cloud-arch")
            precondition(store.profile(for: "s-cloud-arch") == nil)

            // Disk load `normalizePrimary` strips `isPrimary` from corrupted archived entry
            let suiteName = "app.zhaoxi.ultron.wave0.channel.test.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            defer { suite.removePersistentDomain(forName: suiteName) }
            let rawCorrupt: [String: ChannelProfile] = [
                "s-main": ChannelProfile(id: "s-main", name: "全部", isPrimary: true, updatedAt: Date(timeIntervalSince1970: 1_800_000_010), isArchived: false),
                "s-bad": ChannelProfile(id: "s-bad", name: "旧主归档", isPrimary: true, updatedAt: Date(timeIntervalSince1970: 1_800_000_999), isArchived: true)
            ]
            suite.set(try JSONEncoder().encode(rawCorrupt), forKey: ChannelStore.storageKey)
            let reloaded = ChannelStore(inMemory: false, defaults: suite)
            precondition(reloaded.primaryProfile()?.id == "s-main")
            precondition(reloaded.profile(for: "s-bad")?.isArchived == true && reloaded.profile(for: "s-bad")?.isPrimary == false)

            // CloudSyncPayload.merge: archived primary with newer updatedAt must NEVER steal primary from active primary
            let t0 = Date(timeIntervalSince1970: 1_800_000_000)
            let activePrimary = ChannelProfile(id: "s-active-main", name: "全部", isPrimary: true, updatedAt: t0.addingTimeInterval(10), isArchived: false)
            let archivedNewerPrimary = ChannelProfile(id: "s-archived-main", name: "已归档旧主", isPrimary: true, updatedAt: t0.addingTimeInterval(100), isArchived: true)
            let merged = CloudSyncPayload.merge(
                base: nil,
                local: CloudSyncPayload(revision: 1, channels: [activePrimary]),
                remote: CloudSyncPayload(revision: 2, channels: [archivedNewerPrimary])
            )
            let mergedActive = merged.channels.first(where: { $0.id == "s-active-main" })
            let mergedArchived = merged.channels.first(where: { $0.id == "s-archived-main" })
            precondition(mergedActive?.isPrimary == true && mergedActive?.isArchived == false)
            precondition(mergedArchived?.isPrimary == false && mergedArchived?.isArchived == true)

            // CloudSyncPayload.merge: lone archived channel with isPrimary == true also gets demoted
            let mergedSingle = CloudSyncPayload.merge(
                base: nil,
                local: CloudSyncPayload(revision: 1, channels: [archivedNewerPrimary]),
                remote: CloudSyncPayload(revision: 2, channels: [])
            )
            precondition(mergedSingle.channels.count == 1 && mergedSingle.channels[0].isArchived && !mergedSingle.channels[0].isPrimary)
        }
        print("PASS ChannelStore soft-archive, legacy JSON decode, resolvedInstructionsSnippet & CloudSync archived-primary dedupe")
    }

    @MainActor static func taskThreadProbes() throws {
        // TaskStore.updateTask & StructuredUserMessage task thread block
        do {
            // TaskStore.updateTask
            let taskStore = TaskStore(inMemory: true)
            var taskMutations = 0
            taskStore.onDidMutate = { taskMutations += 1 }
            guard let created = taskStore.addTask(
                title: "整理报销",
                note: "含机票与打车票",
                status: .awaitingReview,
                channelID: "ch-finance",
                channelName: "财务",
                sourceLinePreview: "请整理本月报销",
                dueLabel: "周五前",
                isStarred: true
            ) else {
                fatalError("expected created task")
            }
            let mutationsAfterCreate = taskMutations

            // Missing ID & empty title return nil without mutating
            precondition(taskStore.updateTask(id: UUID(), title: "不存在", note: nil, dueLabel: nil) == nil)
            precondition(taskStore.updateTask(id: created.id, title: "   \n  ", note: "改不了", dueLabel: nil) == nil)
            precondition(taskMutations == mutationsAfterCreate)

            // Identical sanitized fields -> no-op, preserves updatedAt, does not fire onDidMutate
            let noop = taskStore.updateTask(id: created.id, title: "  整理报销  ", note: "含机票与打车票", dueLabel: "周五前")
            precondition(noop == created && noop?.updatedAt == created.updatedAt && taskMutations == mutationsAfterCreate)

            // 4-arg updateTask preserves channelID/channelName/status/createdAt/isStarred/sourceLinePreview & does not re-run extractDueHint
            guard let updated4 = taskStore.updateTask(
                id: created.id,
                title: "明天提交本月报销",
                note: "   ",
                dueLabel: nil
            ) else {
                fatalError("expected 4-arg updateTask to succeed")
            }
            precondition(taskMutations == mutationsAfterCreate + 1)
            precondition(updated4.id == created.id && updated4.title == "明天提交本月报销" && updated4.note == nil && updated4.dueLabel == nil)
            precondition(updated4.status == .awaitingReview && updated4.channelID == "ch-finance" && updated4.channelName == "财务")
            precondition(updated4.sourceLinePreview == "请整理本月报销" && updated4.createdAt == created.createdAt && updated4.resolvedAt == nil && updated4.isStarred)
            precondition(updated4.updatedAt >= created.updatedAt)

            // 6-arg updateTask updates & clears channelID/channelName
            guard let updated6 = taskStore.updateTask(
                id: created.id,
                title: "明天提交本月报销",
                note: "补充电子发票",
                dueLabel: "下周一",
                channelID: "ch-ops",
                channelName: "行政"
            ) else {
                fatalError("expected 6-arg updateTask to succeed")
            }
            precondition(updated6.note == "补充电子发票" && updated6.dueLabel == "下周一" && updated6.channelID == "ch-ops" && updated6.channelName == "行政")
            guard let clearedChannel = taskStore.updateTask(
                id: created.id,
                title: "明天提交本月报销",
                note: "补充电子发票",
                dueLabel: "下周一",
                channelID: "   ",
                channelName: nil
            ) else {
                fatalError("expected channel clear updateTask to succeed")
            }
            precondition(clearedChannel.channelID == nil && clearedChannel.channelName == nil)

            // UltronTask legacy JSON CodingKeys compatibility
            let legacyTaskData = Data(#"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964AA","title":"旧任务","status":"active","createdAt":"2026-12-01T08:00:00Z","updatedAt":"2026-12-01T08:00:00Z","isStarred":false}"#.utf8)
            let legacyTask = try CloudSyncPayload.makeDecoder().decode(UltronTask.self, from: legacyTaskData)
            precondition(legacyTask.title == "旧任务" && legacyTask.status == .active && legacyTask.note == nil && legacyTask.dueLabel == nil)

            // StructuredUserMessage.formatTaskThreadContext & [任务线程 · <title>] parsing
            precondition(StructuredUserMessage.formatTaskThreadContext(title: "  \n ") == nil)
            precondition(StructuredUserMessage.formatTaskThreadContext(title: "整理周末旅行") == "[任务线程 · 整理周末旅行]")
            guard let richBlock = StructuredUserMessage.formatTaskThreadContext(
                title: "准备\n产品评审",
                note: "第一点\n\n第二点\r\n\r\n第三点",
                dueLabel: "明晚\n20:00"
            ) else {
                fatalError("expected formatted task thread context")
            }
            precondition(richBlock.hasPrefix("[任务线程 · 准备 产品评审]\n") && !richBlock.contains("\n\n"))
            precondition(richBlock.contains("- 截止时间：明晚 20:00") && richBlock.contains("- 补充背景：第一点\n第二点\n第三点"))

            // First turn with body (user-first)
            let firstTurnMsg = "先帮我拉个提纲\n\n\(richBlock)"
            let parsedFirst = StructuredUserMessage.parse(firstTurnMsg)
            precondition(parsedFirst.kind == .contextual && parsedFirst.displayText == "先帮我拉个提纲")
            precondition(parsedFirst.previewTitle == "先帮我拉个提纲" && parsedFirst.taskTitle == "准备 产品评审")
            precondition(parsedFirst.attachments.count == 1 && parsedFirst.attachments[0].id == "0-task-thread")
            precondition(parsedFirst.attachments[0].title == "任务线程 · 准备 产品评审")
            precondition(parsedFirst.attachments[0].body.contains("截止时间：明晚 20:00") && parsedFirst.attachments[0].body.contains("补充背景：第一点\n第二点\n第三点"))
            precondition(parsedFirst.summaryLabel == "已附带任务线程")
            precondition(Conversation.clean(firstTurnMsg) == "先帮我拉个提纲")

            // Bodyless follow-up (both user-first and block-first)
            let followUpUserFirst = "酒店优先选地铁旁\n\n[任务线程 · 整理周末旅行]"
            let parsedFollowUserFirst = StructuredUserMessage.parse(followUpUserFirst)
            precondition(parsedFollowUserFirst.kind == .contextual && parsedFollowUserFirst.displayText == "酒店优先选地铁旁")
            precondition(parsedFollowUserFirst.previewTitle == "酒店优先选地铁旁" && parsedFollowUserFirst.taskTitle == "整理周末旅行")
            precondition(parsedFollowUserFirst.attachments.isEmpty && parsedFollowUserFirst.summaryLabel == nil)
            precondition(Conversation.clean(followUpUserFirst) == "酒店优先选地铁旁")

            let followUpBlockFirst = "[任务线程 · 整理周末旅行]\n\n酒店优先选地铁旁"
            let parsedFollowBlockFirst = StructuredUserMessage.parse(followUpBlockFirst)
            precondition(parsedFollowBlockFirst.kind == .contextual && parsedFollowBlockFirst.displayText == "酒店优先选地铁旁")
            precondition(parsedFollowBlockFirst.taskTitle == "整理周末旅行" && parsedFollowBlockFirst.attachments.isEmpty && parsedFollowBlockFirst.summaryLabel == nil)

            // Combined with [沟通风格]: bodyless vs with-body
            let combinedBodyless = "再压缩一版\n\n[任务线程 · 准备产品评审]\n\n[沟通风格]\n语气简洁直接"
            let parsedCombBodyless = StructuredUserMessage.parse(combinedBodyless)
            precondition(parsedCombBodyless.kind == .contextual && parsedCombBodyless.displayText == "再压缩一版")
            precondition(parsedCombBodyless.taskTitle == "准备产品评审" && parsedCombBodyless.attachments.count == 1)
            precondition(parsedCombBodyless.summaryLabel == "已附带沟通风格")

            let combinedRich = "先看核心风险\n\n\(richBlock)\n\n[沟通风格]\n语气简洁直接"
            let parsedCombRich = StructuredUserMessage.parse(combinedRich)
            precondition(parsedCombRich.kind == .contextual && parsedCombRich.displayText == "先看核心风险")
            precondition(parsedCombRich.taskTitle == "准备 产品评审" && parsedCombRich.attachments.count == 2)
            precondition(parsedCombRich.summaryLabel == "已附带任务线程与沟通风格")

            // Nested balanced brackets & alternate separators
            let nestedMsg = "[任务线程 · [P0] 修复登录]\n\n帮我看下日志"
            let parsedNested = StructuredUserMessage.parse(nestedMsg)
            precondition(parsedNested.kind == .contextual && parsedNested.taskTitle == "[P0] 修复登录" && parsedNested.displayText == "帮我看下日志")
            precondition(StructuredUserMessage.parse("改下结尾\n\n[任务线程：评审稿]").taskTitle == "评审稿")
            precondition(StructuredUserMessage.parse("改下结尾\n\n[任务线程 - 评审稿]").taskTitle == "评审稿")

            // False-positive rejection: inline mention, missing separator, empty title, multi-bracket line
            for plainText in [
                "请问 [任务线程 · 演示] 是怎么用的？",
                "[任务线程说明]\n正文内容",
                "[任务线程 ·   ]\n\n正文内容",
                "[任务线程 · A] 和 [任务线程 · B]\n\n正文内容"
            ] {
                let p = StructuredUserMessage.parse(plainText)
                precondition(p.kind == .plain && p.taskTitle == nil && p.attachments.isEmpty, "false positive for: \(plainText)")
            }

            // Backward-compatible 5-arg initializer defaults taskTitle == nil
            let legacyInitMsg = StructuredUserMessage(
                kind: .plain,
                displayText: "兼容测试",
                attachments: [],
                summaryLabel: nil,
                previewTitle: "兼容测试"
            )
            precondition(legacyInitMsg.taskTitle == nil)
        }

        // TaskThreadSlicer strict attribution, running/clarify transitions & cross-session isolation
        do {
            let taskA = UltronTask(
                title: "安排周末家庭聚餐",
                note: "预算 1500 内，避免辛辣",
                status: .active,
                channelID: "ch-family",
                channelName: "家庭事务",
                dueLabel: "周六 18:00"
            )
            let taskB = UltronTask(
                title: "准备季度复盘",
                note: "同步关键指标",
                status: .active,
                channelID: "ch-work",
                channelName: "工作"
            )
            let resolvedTask = UltronTask(
                title: "安排周末家庭聚餐",
                status: .resolved,
                channelID: "ch-family",
                channelName: "家庭事务"
            )

            // composeReplyPrompt with/without metadata & empty guard
            precondition(TaskThreadSlicer.composeReplyPrompt(for: taskA, replyText: "   \n ", includeTaskMetadata: true).isEmpty)
            let firstPrompt = TaskThreadSlicer.composeReplyPrompt(for: taskA, replyText: "先筛三家粤菜馆", includeTaskMetadata: true)
            let parsedFirstPrompt = StructuredUserMessage.parse(firstPrompt)
            precondition(parsedFirstPrompt.displayText == "先筛三家粤菜馆" && parsedFirstPrompt.taskTitle == "安排周末家庭聚餐")
            precondition(parsedFirstPrompt.attachments.count == 1 && parsedFirstPrompt.attachments[0].body.contains("周六 18:00"))

            let followPrompt = TaskThreadSlicer.composeReplyPrompt(for: taskA, replyText: "优先靠近地铁站", includeTaskMetadata: false)
            let parsedFollowPrompt = StructuredUserMessage.parse(followPrompt)
            precondition(parsedFollowPrompt.displayText == "优先靠近地铁站" && parsedFollowPrompt.taskTitle == "安排周末家庭聚餐")
            precondition(parsedFollowPrompt.attachments.isEmpty)

            // Channel lines: unrelated chatter, legacy dispatch for taskA, mapped turn for taskB, tagged reply for taskA
            let chatterUser = Line(mine: true, text: "今天天气怎么样")
            let chatterReply = Line(mine: false, text: "今天晴转多云。")
            let legacyUserA = Line(mine: true, text: "帮我一起推进这项任务：「安排周末家庭聚餐」，请给我建议。")
            let legacyStep = ActivityStep(id: "s1", title: "检索餐厅口碑", state: .done)
            let legacyReplyA = Line(mine: false, text: "推荐三家适合家庭聚餐的粤菜馆。", steps: [legacyStep])
            let mappedUserB = Line(mine: true, text: "顺便看一下这份表格")
            let mappedReplyB = Line(mine: false, text: "已核对季度数据。")
            let taggedUserA = Line(mine: true, text: followPrompt)
            let taggedReplyA = Line(mine: false, text: "已按地铁便利度重新排序。")

            let channelLines = [
                chatterUser,
                chatterReply,
                legacyUserA,
                legacyReplyA,
                mappedUserB,
                mappedReplyB,
                taggedUserA,
                taggedReplyA
            ]
            let explicitMap: [UUID: UUID] = [
                mappedUserB.id: taskB.id,
                mappedReplyB.id: taskB.id
            ]

            // Strict attribution in matching session
            let matchedSlice = TaskThreadSlicer.slice(
                for: taskA,
                from: channelLines,
                loadedSessionID: "ch-family",
                expectedSessionID: "ch-family",
                taskIDByLineID: explicitMap,
                activeDispatchedTaskID: taskA.id,
                isSessionGenerating: true,
                hasPendingClarify: false
            )
            precondition(matchedSlice.sessionID == "ch-family")
            precondition(matchedSlice.entries.map(\.id) == [legacyUserA.id, legacyReplyA.id, taggedUserA.id, taggedReplyA.id])
            precondition(matchedSlice.entries[2].displayText == "优先靠近地铁站")
            precondition(matchedSlice.assistantUpdateCount == 2)
            precondition(matchedSlice.isGeneratingForThisTask)
            precondition(matchedSlice.latestMatchedSteps == [legacyStep])

            // Explicit mapping to another task must override title match & break turn inheritance
            let overriddenReply = Line(mine: false, text: "这条实际归属其他任务")
            let overrideSlice = TaskThreadSlicer.slice(
                for: taskA,
                from: [taggedUserA, overriddenReply],
                loadedSessionID: "ch-family",
                expectedSessionID: "ch-family",
                taskIDByLineID: [taggedUserA.id: taskB.id]
            )
            precondition(overrideSlice.entries.isEmpty && overrideSlice.assistantUpdateCount == 0)

            // Pending clarify immediately stops generating flag; resolved task never generates
            let clarifySlice = TaskThreadSlicer.slice(
                for: taskA,
                from: channelLines,
                loadedSessionID: "ch-family",
                expectedSessionID: "ch-family",
                taskIDByLineID: explicitMap,
                activeDispatchedTaskID: taskA.id,
                isSessionGenerating: true,
                hasPendingClarify: true
            )
            precondition(!clarifySlice.isGeneratingForThisTask)
            precondition(
                TaskThreadSubtitleState.resolve(
                    taskStatus: taskA.status,
                    isGeneratingForThisTask: clarifySlice.isGeneratingForThisTask,
                    hasPendingClarify: true,
                    hasInputCue: false,
                    assistantUpdateCount: clarifySlice.assistantUpdateCount,
                    channelName: "家庭事务"
                ) == .needsInput(updates: 2)
            )

            let resolvedSlice = TaskThreadSlicer.slice(
                for: resolvedTask,
                from: channelLines,
                loadedSessionID: "ch-family",
                expectedSessionID: "ch-family",
                activeDispatchedTaskID: resolvedTask.id,
                isSessionGenerating: true,
                hasPendingClarify: false
            )
            precondition(!resolvedSlice.isGeneratingForThisTask)

            // Cross-session isolation: loaded session != expected/task channel MUST yield empty slice
            let crossSessionSlice = TaskThreadSlicer.slice(
                for: taskA,
                from: channelLines,
                loadedSessionID: "ch-work",
                expectedSessionID: "ch-family",
                taskIDByLineID: [taggedUserA.id: taskA.id, taggedReplyA.id: taskA.id],
                activeDispatchedTaskID: taskA.id,
                isSessionGenerating: true,
                hasPendingClarify: false,
                isSyncingSession: true
            )
            precondition(crossSessionSlice.sessionID == "ch-family")
            precondition(crossSessionSlice.entries.isEmpty && crossSessionSlice.assistantUpdateCount == 0)
            precondition(!crossSessionSlice.isGeneratingForThisTask && crossSessionSlice.isSyncingSession)
            precondition(crossSessionSlice.latestMatchedSteps.isEmpty && crossSessionSlice.latestActivityAt == nil)

            // Cross-session isolation also triggers when expectedSessionID is omitted and falls back to task.channelID
            let fallbackChannelMismatch = TaskThreadSlicer.slice(
                for: taskA,
                from: channelLines,
                loadedSessionID: "ch-other"
            )
            precondition(fallbackChannelMismatch.entries.isEmpty && !fallbackChannelMismatch.isGeneratingForThisTask)
        }
        print("PASS TaskStore.updateTask, StructuredUserMessage & TaskThreadSlicer attribution/cross-session isolation")

        // 11f. Regression probes for reminder long-title matching, relative dates,
        // and task-thread attribution that survives a title rename.
        do {
            let longTitle = String(repeating: "长标题", count: 30)
            let clipped = String(longTitle.prefix(79)) + "…"
            let matched = AssistantActions.matchReminder(
                title: clipped,
                in: [ReminderActionItem(id: "r1", title: longTitle)]
            )
            precondition(matched?.id == "r1")

            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now)!
            precondition(AssistantActions.formatDueLabel(tomorrow, hasTime: false, relativeTo: now, calendar: calendar) == "明天")

            let taskID = UUID()
            let original = UltronTask(id: taskID, title: "原任务", channelID: "session")
            let renamed = UltronTask(id: taskID, title: "改名后的任务", channelID: "session")
            let prompt = TaskThreadSlicer.composeReplyPrompt(
                for: original,
                replyText: "继续推进",
                includeTaskMetadata: true
            )
            precondition(TaskThreadSlicer.parseTaskAttributionID(from: prompt) == taskID)
            let renamedSlice = TaskThreadSlicer.slice(
                for: renamed,
                from: [Line(mine: true, text: prompt)],
                loadedSessionID: "session",
                expectedSessionID: "session"
            )
            precondition(renamedSlice.entries.count == 1)
        }
        print("PASS reminder long-title/date and renamed task-thread attribution")
    }
}

/// Minimal optimistic-concurrency VPS double for `/api/ultron-sync/state`.
final class FakeSyncServer {
    var revision = 0
    var document: [String: Any] = ["revision": 0]
    var gets = 0
    var puts = 0
    var conflicts = 0
    var offline = false
    var failNextPut = false
    var partialConflictBody = false
    var expectedBearer: String? = "tok-sync"

    func handle(path: String, body: String, bearer: String) throws -> Data {
        precondition(path == DirectMTLSChannel.cloudSyncStatePath && (expectedBearer == nil || bearer == expectedBearer))
        if offline { throw GateError.unavailable }
        if body.isEmpty {
            gets += 1
            return try JSONSerialization.data(withJSONObject: document)
        }
        if failNextPut {
            failNextPut = false
            throw GateError.unavailable
        }
        guard var incoming = try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else {
            throw GateError.invalid
        }
        let base = incoming["revision"] as? Int ?? -1
        guard base == revision else {
            conflicts += 1
            if partialConflictBody {
                throw CloudSyncTransportError.conflict(try JSONSerialization.data(withJSONObject: ["revision": revision]))
            }
            throw CloudSyncTransportError.conflict(try JSONSerialization.data(withJSONObject: document))
        }
        puts += 1
        revision += 1
        incoming["revision"] = revision
        incoming["updatedAt"] = "2027-01-01T00:00:\(String(format: "%02d", revision))Z"
        document = incoming
        return try JSONSerialization.data(withJSONObject: ["revision": revision, "updatedAt": incoming["updatedAt"]!])
    }
}
