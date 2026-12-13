import Foundation

struct Site: Decodable {
    let root, pin, cert: String
    let relayPin: String?
    static let current: Site = {
        if let url=Bundle.main.url(forResource:"Local",withExtension:"json"),
           let data=try? Data(contentsOf:url),
           let s=try? JSONDecoder().decode(Site.self,from:data),
           let parts=URLComponents(string:s.root),parts.scheme=="https",
           let host=parts.host,!host.isEmpty,s.root=="https://"+host,
           s.pin.count==64,s.pin.allSatisfy({$0.isHexDigit}) { return s }
        return Site(root:"https://unconfigured.invalid",pin:"",cert:"",relayPin:nil)
    }()
}
