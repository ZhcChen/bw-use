import Foundation

/// 代理协议。旧版只支持 HTTP（含认证），导入时按 HTTP 处理。
public enum ProxyScheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case http
    case https
    case socks5

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .http: "HTTP"
        case .https: "HTTPS"
        case .socks5: "SOCKS5"
        }
    }

    var defaultPort: Int {
        switch self {
        case .http: 8080
        case .https: 443
        case .socks5: 1080
        }
    }
}

/// 一条代理配置。密码与其他字段一起存在本机数据库（应用数据目录内，正式版与开发版各自独立）。
public struct ProxyConfig: Hashable, Sendable {
    public var scheme: ProxyScheme
    public var host: String
    public var port: Int
    public var username: String
    public var password: String

    public init(scheme: ProxyScheme = .http, host: String, port: Int, username: String = "", password: String = "") {
        self.scheme = scheme
        self.host = host
        self.port = port
        self.username = username
        self.password = password
    }

    public var hasAuth: Bool { !username.isEmpty || !password.isEmpty }

    /// 列表与预览里显示的地址，不含认证信息。
    public var endpoint: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    /// 去掉首尾空白后校验；返回第一条问题。
    public func validationIssue() -> String? {
        let host = host.trimmingCharacters(in: .whitespaces)
        if host.isEmpty { return "代理地址不能为空" }
        if host.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "@" }) { return "代理地址格式不正确：\(host)" }
        if !(1...65535).contains(port) { return "代理端口需在 1–65535 之间" }
        if username.count > 255 || password.count > 255 { return "代理用户名或密码过长" }
        return nil
    }

    public func trimmed() -> ProxyConfig {
        ProxyConfig(
            scheme: scheme,
            host: host.trimmingCharacters(in: .whitespaces),
            port: port,
            username: username.trimmingCharacters(in: .whitespaces),
            password: password
        )
    }
}

/// 代理库里保存的一条代理。
public struct SavedProxy: Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public var config: ProxyConfig

    public init(id: String, name: String, config: ProxyConfig) {
        self.id = id
        self.name = name
        self.config = config
    }
}

/// 解析用户粘贴的代理串。支持：
/// - `host:port`、`host:port:用户名:密码`（旧版格式，密码里可以再含冒号）
/// - `scheme://[用户名:密码@]host:port`
public enum ProxyParser {
    public static func parse(_ raw: String, defaultScheme: ProxyScheme = .http) -> ProxyConfig? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if let range = text.range(of: "://") {
            let schemeText = text[..<range.lowerBound].lowercased()
            let scheme: ProxyScheme
            switch schemeText {
            case "http": scheme = .http
            case "https": scheme = .https
            case "socks5", "socks5h", "socks": scheme = .socks5
            default: return nil
            }
            guard let components = URLComponents(string: text), let host = components.host, !host.isEmpty,
                  let port = components.port else { return nil }
            let config = ProxyConfig(
                scheme: scheme,
                host: host,
                port: port,
                username: components.user?.removingPercentEncoding ?? "",
                password: components.password?.removingPercentEncoding ?? ""
            )
            return config.validationIssue() == nil ? config : nil
        }

        let parts = text.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 || parts.count == 4, let port = Int(parts[1]) else { return nil }
        let config = ProxyConfig(
            scheme: defaultScheme,
            host: parts[0],
            port: port,
            username: parts.count == 4 ? parts[2] : "",
            password: parts.count == 4 ? parts[3] : ""
        )
        return config.validationIssue() == nil ? config : nil
    }
}
