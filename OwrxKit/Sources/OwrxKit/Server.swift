import Foundation

/// A parsed receiver address.
public struct OwrxServer: Sendable, Equatable {
    public let host: String
    public let port: Int
    public let useTLS: Bool
    public let path: String

    /// Accepts `host`, `host:port`, `[v6]:port`, http(s):// and ws(s):// URLs,
    /// with an optional base path when hosted behind a reverse proxy.
    public init?(address: String) {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        var tls = false
        for (prefix, secure) in [("http://", false), ("https://", true), ("ws://", false), ("wss://", true)]
        where text.lowercased().hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            tls = secure
            break
        }
        text = String(text.prefix { $0 != "#" && $0 != "?" })
        let slash = text.firstIndex(of: "/") ?? text.endIndex
        let authority = String(text[..<slash])
        let rest = text[slash...].trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        var host = authority
        var port = tls ? 443 : 8073
        if authority.hasPrefix("[") {
            guard let end = authority.firstIndex(of: "]") else { return nil }
            host = String(authority[authority.index(after: authority.startIndex)..<end])
            let tail = authority[authority.index(after: end)...]
            if !tail.isEmpty {
                guard tail.hasPrefix(":"), let value = Int(tail.dropFirst()) else { return nil }
                port = value
            }
        } else if authority.filter({ $0 == ":" }).count == 1, let colon = authority.firstIndex(of: ":") {
            host = String(authority[..<colon])
            guard let value = Int(authority[authority.index(after: colon)...]) else { return nil }
            port = value
        }
        guard !host.isEmpty, (1...65535).contains(port),
              !host.contains(where: { $0.isWhitespace || $0 == "@" }) else { return nil }
        self.host = host.lowercased()
        self.port = port
        self.useTLS = tls
        if rest.isEmpty {
            path = "/ws/"
        } else if rest == "ws" || rest.hasSuffix("/ws") {
            path = "/\(rest)/"
        } else {
            path = "/\(rest)/ws/"
        }
        guard url != nil else { return nil }
    }

    public var url: URL? {
        let name = host.contains(":") ? "[\(host)]" : host
        return URL(string: "\(useTLS ? "wss" : "ws")://\(name):\(port)\(path)")
    }

    /// Stable key for the Keychain and the learned profile spans.
    public var key: String { "\(host):\(port)\(path)" }
}
