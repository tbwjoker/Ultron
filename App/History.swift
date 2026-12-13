import Foundation
import Network
import Combine

struct Line: Identifiable {
    let id = UUID()
    let mine:Bool
    var text:String
}

struct Conversation: Identifiable {
    let id:String
    let label:String
    let date:Date?
    static func list(_ result:[String:Any]) throws -> [Self] {
        guard let rows=result["sessions"] as? [[String:Any]] else {throw GateError.invalid}
        var seen=Set<String>()
        return rows.compactMap { row in
            guard let id=(row["resolved_id"] as? String) ?? (row["id"] as? String) ?? (row["session_id"] as? String),
                  !id.isEmpty,seen.insert(id).inserted,row["archived"] as? Bool != true,
                  row["hidden"] as? Bool != true else {return nil}
            let label=["title","preview","root_title"].compactMap { row[$0] as? String }
                .map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.first{!$0.isEmpty} ?? "未命名对话"
            let time=(row["last_active_at"] as? Double) ?? (row["started_at"] as? Double)
            return Self(id:id,label:String(label.prefix(100)),date:time.map(Date.init(timeIntervalSince1970:)))
        }
    }
}

struct Transcript {
    let runtime:String
    let stored:String
    let lines:[Line]
    let running:Bool
    init(_ data:[String:Any], requested:String?) throws {
        guard let runtime=data["session_id"] as? String,!runtime.isEmpty,
              let stored=(data["stored_session_id"] as? String) ?? requested,!stored.isEmpty,
              let rows=(data["display_messages"] as? [[String:Any]]) ?? (data["messages"] as? [[String:Any]]),
              data["messages_omitted"] as? Bool != true else {throw GateError.invalid}
        self.runtime=runtime
        self.stored=stored
        self.running=data["running"] as? Bool == true
        self.lines=rows.compactMap { row in
            guard let role=row["role"] as? String,role=="user" || role=="assistant" else {return nil}
            let parts=row["content"] as? [[String:Any]]
            let txt=(row["text"] as? String) ?? (row["content"] as? String) ?? parts?.compactMap { part -> String? in
                let kind=part["type"] as? String ?? ""
                if ["text","input_text","output_text"].contains(kind) {return part["text"] as? String}
                return kind.contains("image") ? "[图片]" : nil
            }.joined(separator:"\n")
            guard let txt,!txt.isEmpty else {return nil}
            return Line(mine:role=="user",text:txt)
        }
    }
}

final class PathObserver: ObservableObject {
    @Published var revision=0
    private let monitor=NWPathMonitor()
    private var previous:String?
    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let key="\(path.status)-\(path.usesInterfaceType(.wifi))-\(path.usesInterfaceType(.cellular))-\(path.usesInterfaceType(.wiredEthernet))"
            let usable=path.status == .satisfied
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                if usable, let old=self.previous,old != key {self.revision += 1}
                self.previous=key
            }
        }
        monitor.start(queue:DispatchQueue(label:"app.zhaoxi.connectivity"))
    }
    deinit {monitor.cancel()}
}
