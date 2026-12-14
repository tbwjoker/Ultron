import Foundation
import AuthenticationServices
import Network
import CryptoKit
import Security

enum GateError: Error { case unavailable, denied, mtlsNotConfigured, invalid, cancelled }
struct Credentials: Codable {
    let access_token, refresh_token, provider: String
    let expires_at: Double
    var lastSession: String? = nil
}
enum Vault {
    static var key: [String: Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"app.zhaoxi.personal.hermes",
         kSecAttrAccount as String:"owner", kSecUseDataProtectionKeychain as String:true]
    }
    static func read() -> Credentials? {
        var query = key
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from:data)
    }
    static func save(_ value: Credentials) throws {
        let data = try JSONEncoder().encode(value)
        var record = key
        record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        record[kSecValueData as String] = data
        let status = SecItemAdd(record as CFDictionary,nil)
        if status == errSecDuplicateItem {
            guard SecItemUpdate(key as CFDictionary,[kSecValueData as String:data] as CFDictionary) == errSecSuccess else { throw GateError.unavailable }
        } else if status != errSecSuccess { throw GateError.unavailable }
    }
    static func remove() -> Bool {
        let s = SecItemDelete(key as CFDictionary)
        return s == errSecSuccess || s == errSecItemNotFound
    }
}
enum PKCE {
    static func encoded(_ bytes: Data) -> String {
        bytes.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
    static func random() -> String {
        encoded(SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) })
    }
    static func challenge(_ verifier: String) -> String {
        encoded(Data(SHA256.hash(data:Data(verifier.utf8))))
    }
    static func readCode(_ line: String, state: String) -> String? {
        let parts = line.split(separator:" ")
        guard parts.count == 3, parts[0] == "GET", parts[1].hasPrefix("/callback?"),
              let url = URLComponents(string:String(parts[1])), url.fragment == nil,
              let q = url.queryItems, q.filter({$0.name=="state"}).count == 1,
              q.first(where:{$0.name=="state"})?.value == state, q.filter({$0.name=="code"}).count == 1,
              let code = q.first(where:{$0.name=="code"})?.value, !code.isEmpty else { return nil }
        return code
    }
}
@MainActor final class Login: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var web: ASWebAuthenticationSession?
    private var listener: NWListener?
    private var completion: CheckedContinuation<String,Error>?
    private var timer: Task<Void,Never>?
    private var window: ASPresentationAnchor?
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window! }
    private func finish(_ result:Result<String,Error>) {
        guard let callback = completion else { return }
        completion = nil
        timer?.cancel()
        listener?.cancel()
        listener = nil
        web?.cancel()
        web = nil
        callback.resume(with:result)
    }
    func authorize(verifier:String) async throws -> String {
        guard let authRoot = Site.normalizedRoot(Gateway.effectiveAuthRoot),
              let authorizeBase = URLComponents(string: authRoot + "/auth/native/authorize") else {
            throw GateError.mtlsNotConfigured
        }
        #if os(iOS)
        window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        #else
        window = NSApp.keyWindow
        #endif
        guard window != nil else { throw GateError.unavailable }
        let state = PKCE.random()
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:.any)
        let server = try NWListener(using:params)
        listener = server
        return try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            timer = Task { [weak self] in
                do { try await Task.sleep(for:.seconds(180)) } catch { return }
                self?.finish(.failure(GateError.cancelled))
            }
            server.stateUpdateHandler = { [weak self] status in
                Task { @MainActor in
                    guard let self, let port = self.listener?.port, case .ready = status else {
                        if case .failed = status { self?.finish(.failure(GateError.unavailable)) }
                        return
                    }
                    var u = authorizeBase
                    u.queryItems = ["provider":"self-hosted","code_challenge_method":"S256","code_challenge":PKCE.challenge(verifier),"state":state,"redirect_uri":"http://127.0.0.1:\(port.rawValue)/callback"].map { URLQueryItem(name:$0.key,value:$0.value) }
                    guard let authorizeURL = u.url else {
                        self.finish(.failure(GateError.unavailable))
                        return
                    }
                    let browser = ASWebAuthenticationSession(url:authorizeURL,callbackURLScheme:nil) { [weak self] _,_ in
                        Task { @MainActor in self?.finish(.failure(GateError.cancelled)) }
                    }
                    browser.presentationContextProvider = self
                    self.web = browser
                    if !browser.start() { self.finish(.failure(GateError.unavailable)) }
                }
            }
            server.newConnectionHandler = { [weak self] conn in
                conn.start(queue:.main)
                conn.receive(minimumIncompleteLength:1,maximumLength:8192) { [weak self] data,_,_,_ in
                    guard let data, let line = String(decoding:data,as:UTF8.self).components(separatedBy:"\r\n").first,
                          let code = PKCE.readCode(line,state:state) else { conn.cancel(); return }
                    let answer = "HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\nReturn to the app."
                    conn.send(content:Data(answer.utf8),completion:.contentProcessed { _ in conn.cancel() })
                    Task { @MainActor in self?.finish(.success(code)) }
                }
            }
            server.start(queue:.main)
        }
    }
}
