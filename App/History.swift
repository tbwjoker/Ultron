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
    let title:String?
    var opening:String?
    let answer:String?
    let date:Date?
    let count:Int
    var isEmpty:Bool {count == 0 && opening == nil && answer == nil}
    var label:String {
        if isEmpty && title == nil {return "空对话 · " + String(id.suffix(6))}
        if let name=title ?? opening ?? answer {return String(name.prefix(100))}
        return "对话 · " + String(id.suffix(6))
    }
    var detail:String? {
        [opening,answer].compactMap{$0}.first{String($0.prefix(100)) != label}
    }
    func matches(_ query:String) -> Bool {
        let q=query.trimmingCharacters(in:.whitespacesAndNewlines)
        return q.isEmpty || [label,opening,answer].compactMap{$0}.contains{$0.localizedCaseInsensitiveContains(q)}
    }
    static func clean(_ value:Any?) -> String? {
        guard let raw=value as? String else {return nil}
        let text=raw.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ")
        guard !text.isEmpty,!["未命名对话","新对话","untitled","new chat","untitled conversation"].contains(text.lowercased()) else {return nil}
        return String(text.prefix(240))
    }
    static func list(_ result:[String:Any], archived:Bool=false) throws -> [Self] {
        guard let rows=result["sessions"] as? [[String:Any]] else {throw GateError.invalid}
        var seen=Set<String>()
        return rows.compactMap { row in
            guard let id=(row["resolved_id"] as? String) ?? (row["id"] as? String) ?? (row["session_id"] as? String),
                  !id.isEmpty,(row["archived"] as? Bool ?? false)==archived,row["hidden"] as? Bool != true,
                  seen.insert(id).inserted else {return nil}
            let time=(row["last_active_at"] as? Double) ?? (row["started_at"] as? Double)
            let date=time.flatMap{$0>0 ? Date(timeIntervalSince1970:$0):nil}
            return Self(id:id,title:clean(row["title"]) ?? clean(row["root_title"]),opening:clean(row["preview"]),
                        answer:clean(row["last_reply"]),date:date,count:row["message_count"] as? Int ?? -1)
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
            let txt=[row["text"],row["content"]].compactMap{$0 as? String}.first{!$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty} ?? parts?.compactMap { part -> String? in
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
