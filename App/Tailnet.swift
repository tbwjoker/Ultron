import Foundation
import CryptoKit

struct TailStatus: Decodable {
    struct NodeInfo: Decodable {
        let ID: String?
        let TailscaleIPs: [String]?
    }
    let BackendState: String
    let AuthURL: String?
    let Peer: [String: NodeInfo]?
    let SelfNode: NodeInfo?
    enum CodingKeys: String, CodingKey {
        case BackendState, AuthURL, Peer
        case SelfNode = "Self"
    }
    static func fingerprint(_ id:String) -> String {
        SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
    }
    static func read(_ node:tailscale) throws -> Self {
        var raw:UnsafeMutablePointer<CChar>?
        guard tailscale_status_json(node,&raw)==0, let raw else { throw GateError.unavailable }
        defer { free(raw) }
        return try JSONDecoder().decode(Self.self,from:Data(bytes:raw,count:strlen(raw)))
    }
    func address(for pin:String) -> String? {
        guard BackendState == "Running" else {return nil}
        for item in Peer?.values ?? [:].values {
            guard let id=item.ID,!id.isEmpty, Self.fingerprint(id)==pin else {continue}
            return item.TailscaleIPs?.first { (try? PrivateSession(node:0,peer:$0,port:443)) != nil }
        }
        return nil
    }
    static func approved(_ raw:String) -> URL? {
        guard let url=URL(string:raw), url.scheme=="https", url.host=="login.tailscale.com",
              url.user==nil, url.password==nil, url.port==nil,
              url.path.hasPrefix("/a/"), url.path.count>3 else {return nil}
        return url
    }
}

actor Tailnet {
    enum Result { case login(URL), message(String) }
    private var node:tailscale?
    private let pin=Site.current.pin

    private func start() throws -> tailscale {
        if let node {return node}
        let fm=FileManager.default
        var path=try fm.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("ZhaoxiTailnet",isDirectory:true)
        var attrs:[FileAttributeKey:Any] = [.posixPermissions:0o700]
        #if os(iOS)
        attrs[.protectionKey] = FileProtectionType.completeUntilFirstUserAuthentication
        #endif
        try fm.createDirectory(at:path,withIntermediateDirectories:true,attributes:attrs)
        var values=URLResourceValues()
        values.isExcludedFromBackup=true
        try path.setResourceValues(values)
        let n=tailscale_new()
        guard n>=0 else {throw GateError.unavailable}
        #if os(iOS)
        let name="zhaoxi-ios"
        #else
        let name="zhaoxi-mac"
        #endif
        guard ZhaoxiQuiet(n)==0, tailscale_set_dir(n,path.path)==0,
              tailscale_set_hostname(n,name)==0, tailscale_start(n)==0 else {
            _=tailscale_close(n)
            throw GateError.unavailable
        }
        node=n
        return n
    }
    func channel() async throws -> Channel {
        guard !Site.current.cert.isEmpty else {throw GateError.unavailable}
        let n=try start()
        for _ in 0..<20 {
            guard node==n else {throw GateError.unavailable}
            if try TailStatus.read(n).address(for:pin) != nil {return Channel(node:n)}
            try await Task.sleep(for:.milliseconds(400))
        }
        throw GateError.unavailable
    }
    func stop() -> Bool {
        guard let n=node else {return true}
        node=nil
        return tailscale_close(n)==0
    }
    func check(allowBrowser:Bool) async throws -> Result {
        let n=try start()
        for _ in 0..<20 {
            try Task.checkCancellation()
            guard node==n else {throw GateError.cancelled}
            let info=try TailStatus.read(n)
            switch info.BackendState {
            case "NeedsLogin","Starting":
                if let raw=info.AuthURL,!raw.isEmpty {
                    guard let url=TailStatus.approved(raw) else {throw GateError.invalid}
                    return allowBrowser ? .login(url) : .message("等待授权，请在浏览器完成登录。")
                }
            case "NeedsMachineAuth": return .message("请在 Tailscale 管理页批准这台设备。")
            case "Running":
                guard let ip=info.address(for:pin) else { return .message("已入网，未找到指定 VPS。请检查网络账号与访问规则。") }
                if Site.current.relayPin != nil {return .message("正在验证私网路径")}
                switch ZhaoxiPing(n,ip) {
                case 1:return .message("VPS 已响应 · 直连")
                case 2:return .message("VPS 已响应 · DERP")
                case 3:return .message("VPS 已响应 · Peer Relay")
                case 0:return .message("VPS 已响应")
                default:return .message("已入网，VPS 未响应。请稍后重新检测。")
                }
            default: throw GateError.unavailable
            }
            try await Task.sleep(for:.milliseconds(500))
        }
        return .message("节点仍在准备，请稍后重试。")
    }
}
