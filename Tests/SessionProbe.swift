import Foundation

final class Fixture {
    typealias Object=[String:Any]
    var queue=[Object]()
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
    var scriptedEvents:[(String,Object)]?=nil
    let canonical:Bool
    init(_ canonical:Bool){self.canonical=canonical}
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
        let params=frame["params"] as! Object
        let method=frame["method"] as! String
        sent.append(method)
        let id=frame["id"] as! Int
        var result:Object=[:]
        switch method {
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
            if params["session_id"] as? String != "stored1" {queue.append(["id":id,"error":["code":404]]);return}
            precondition(canonical ? params["display_projection"] as? Bool==true : params["inline_images"] as? Bool==false)
            result=["session_id":"live2","stored_session_id":"stored1","messages":[["role":"user","text":"你好"],["role":"tool","text":"不可见"],["role":"assistant","content":[["type":"text","text":"收到"],["type":"thinking","text":"内部"]]]]]
            if runningOnResume {result["running"]=true}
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
            if let events=scriptedEvents {
                for (kind,payload) in events {
                    queue.append(["method":"event","params":["session_id":sid,"type":kind,"payload":payload]])
                }
                scriptedEvents=nil
                return
            }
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
        let cold = elapsedMs { chips = FollowUpEngine.suggestions(for: bullets, channelName: "项目", hasTodaySchedule: true) }
        var again: [FollowUpChip] = []
        let warm = elapsedMs { again = FollowUpEngine.suggestions(for: bullets, channelName: "项目", hasTodaySchedule: true) }
        precondition(!chips.isEmpty && chips.count <= 3 && Set(chips.map(\.id)).count == chips.count, "chips must be deduped")
        precondition(chips == again)
        precondition(chips.allSatisfy { $0.label.count <= FollowUpEngine.maxLabelLength })
        precondition(chips.map(\.id).contains("confirm-plan") || chips.map(\.id).contains("summarize-3"))
        var coldRuns: [Double] = []
        for _ in 0..<5 {
            FollowUpEngine.purgeCache()
            coldRuns.append(elapsedMs { _ = FollowUpEngine.suggestions(for: bullets, channelName: "项目", hasTodaySchedule: true) })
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

    func handle(path: String, body: String, bearer: String) throws -> Data {
        precondition(path == DirectMTLSChannel.cloudSyncStatePath && bearer == "tok-sync")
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
