import Foundation

struct Site: Equatable, Decodable, Sendable {
    static let unconfiguredRoot = "https://unconfigured.invalid"

    let root: String

    private enum CodingKeys: String, CodingKey {
        case root
    }

    init(root: String) {
        self.root = root
    }

    var isConfigured: Bool {
        Self.normalizedRoot(root) != nil
    }

    /// Strictly validates `https://<host>[:port]` and rejects `http://`, userinfo, path, query, fragment, or `unconfigured.invalid`.
    static func normalizedRoot(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace }),
              !trimmed.contains("?"),
              !trimmed.contains("#"),
              let parts = URLComponents(string: trimmed),
              parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty,
              host.lowercased() != "unconfigured.invalid",
              parts.user == nil,
              parts.password == nil,
              parts.query == nil,
              parts.percentEncodedQuery == nil,
              parts.fragment == nil,
              parts.percentEncodedFragment == nil,
              parts.path.isEmpty else {
            return nil
        }
        if let port = parts.port, !(1...65535).contains(port) {
            return nil
        }
        var canonical = URLComponents()
        canonical.scheme = "https"
        canonical.host = host.lowercased()
        canonical.port = parts.port
        return canonical.url?.absoluteString
    }

    /// Parses Local.json bytes while ignoring legacy Tailscale fields (`pin`, `cert`, `relayPin`).
    static func parse(data: Data) -> Site {
        if let decoded = try? JSONDecoder().decode(Site.self, from: data),
           let normalized = normalizedRoot(decoded.root) {
            return Site(root: normalized)
        }
        return Site(root: unconfiguredRoot)
    }

    private static let bundled: Site = {
        if let url = Bundle.main.url(forResource: "Local", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            return parse(data: data)
        }
        return Site(root: unconfiguredRoot)
    }()

    #if SESSION_TEST
    static var testOverride: Site? = nil
    static var current: Site { testOverride ?? bundled }
    #else
    static var current: Site { bundled }
    #endif
}
