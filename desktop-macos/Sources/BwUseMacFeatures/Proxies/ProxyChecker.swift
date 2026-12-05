import Foundation

/// 一次出口检测的结果。
public struct ExitCheck: Hashable, Sendable {
    public var ip: String
    /// ISO 3166-1 两位国家代码，如 `US`。
    public var countryCode: String
    public var region: String
    public var city: String
    /// IANA 时区，如 `America/Los_Angeles`。
    public var timezone: String
    public var latencyMs: Int
    public var checkedAt: Date

    public init(ip: String, countryCode: String, region: String, city: String, timezone: String, latencyMs: Int, checkedAt: Date) {
        self.ip = ip
        self.countryCode = countryCode
        self.region = region
        self.city = city
        self.timezone = timezone
        self.latencyMs = latencyMs
        self.checkedAt = checkedAt
    }

    /// 列表里显示的地区：`US · Los Angeles`。
    public var placeLabel: String {
        [countryCode, city.isEmpty ? region : city].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// 由出口所在国家推断的浏览器语言。
    public var suggestedLanguage: String { LocaleGuess.language(forCountry: countryCode) }
}

/// 浏览器最近一次出口检测的状态。
public enum ExitStatus: Hashable, Sendable {
    case ok(ExitCheck)
    case failed(message: String, at: Date)
}

public struct ProxyCheckError: LocalizedError, Equatable {
    public let message: String
    public var errorDescription: String? { message }
}

/// 经代理（或直连）访问 IP 查询服务，得到出口 IP、地区、时区与延迟。
/// 带认证的代理同样经本地转发（与浏览器的链路一致），所以检测通过即代表浏览器能用这条代理上网。
public enum ProxyChecker {
    /// 返回 `{ip, city, region, country, timezone}`。
    public static let defaultEndpoint = URL(string: "https://ipinfo.io/json")!
    static let timeout: TimeInterval = 15

    public static func check(proxy: ProxyConfig?, endpoint: URL = defaultEndpoint, now: @Sendable () -> Date = Date.init) async throws -> ExitCheck {
        var bridge: ProxyBridge?
        defer { bridge?.stop() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpShouldSetCookies = false
        if let proxy {
            let local = try ProxyBridge(upstream: proxy)
            let port: UInt16
            do { port = try await local.start() } catch {
                throw ProxyCheckError(message: "本地转发启动失败：\(error.localizedDescription)")
            }
            bridge = local
            configuration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: 1,
                kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPPort as String: Int(port),
                kCFNetworkProxiesHTTPSEnable as String: 1,
                kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort as String: Int(port),
            ]
        } else {
            // 直连：不走系统代理，结果才是本机真实出口
            configuration.connectionProxyDictionary = [:]
        }
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: endpoint)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let started = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw ProxyCheckError(message: proxy == nil ? "网络不可用：\(describe(error))" : "代理不可用：\(describe(error))")
        }
        let latency = Int(Date().timeIntervalSince(started) * 1000)
        guard let http = response as? HTTPURLResponse else { throw ProxyCheckError(message: "检测服务没有返回有效响应") }
        guard (200..<300).contains(http.statusCode) else {
            switch http.statusCode {
            case 407: throw ProxyCheckError(message: "代理认证失败（407），请检查用户名和密码")
            case 502 where proxy != nil: throw ProxyCheckError(message: "代理不可用：无法经代理连接（502）")
            default: throw ProxyCheckError(message: "检测服务返回 \(http.statusCode)")
            }
        }
        return try parse(data, latencyMs: latency, checkedAt: now())
    }

    static func parse(_ data: Data, latencyMs: Int, checkedAt: Date) throws -> ExitCheck {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let ip = (object["ip"] as? String)?.trimmingCharacters(in: .whitespaces), !ip.isEmpty else {
            throw ProxyCheckError(message: "检测服务返回的内容无法识别")
        }
        let timezone = object["timezone"] as? String ?? ""
        return ExitCheck(
            ip: ip,
            countryCode: (object["country"] as? String ?? "").uppercased(),
            region: object["region"] as? String ?? "",
            city: object["city"] as? String ?? "",
            timezone: TimeZone(identifier: timezone) != nil ? timezone : "",
            latencyMs: latencyMs,
            checkedAt: checkedAt
        )
    }

    static func describe(_ error: URLError) -> String {
        switch error.code {
        case .timedOut: "连接超时"
        case .cannotConnectToHost, .networkConnectionLost: "无法连接"
        case .notConnectedToInternet: "本机没有网络"
        case .secureConnectionFailed, .serverCertificateUntrusted: "安全连接失败"
        case .userAuthenticationRequired: "代理需要认证"
        default: error.localizedDescription
        }
    }
}

extension Fingerprint {
    /// 按出口检测结果改写时区（跟随代理 IP）。
    mutating func follow(timezone identifier: String, at date: Date = Date()) {
        guard let zone = TimeZone(identifier: identifier) else { return }
        timezone = identifier
        timezoneOffset = -zone.secondsFromGMT(for: date) / 60
    }
}

/// 国家 → 浏览器语言。未列出的国家用英语（美国）。
public enum LocaleGuess {
    static let table: [String: String] = [
        "CN": "zh-CN", "TW": "zh-TW", "HK": "zh-HK", "MO": "zh-HK", "SG": "en-SG",
        "JP": "ja-JP", "KR": "ko-KR", "VN": "vi-VN", "TH": "th-TH", "ID": "id-ID", "MY": "ms-MY", "PH": "en-PH", "IN": "en-IN",
        "US": "en-US", "CA": "en-CA", "GB": "en-GB", "IE": "en-IE", "AU": "en-AU", "NZ": "en-NZ", "ZA": "en-ZA",
        "DE": "de-DE", "AT": "de-AT", "CH": "de-CH", "FR": "fr-FR", "BE": "fr-BE", "ES": "es-ES", "MX": "es-MX",
        "AR": "es-AR", "CO": "es-CO", "CL": "es-CL", "PE": "es-PE", "IT": "it-IT", "PT": "pt-PT", "BR": "pt-BR",
        "NL": "nl-NL", "SE": "sv-SE", "NO": "nb-NO", "DK": "da-DK", "FI": "fi-FI", "PL": "pl-PL", "CZ": "cs-CZ",
        "RU": "ru-RU", "UA": "uk-UA", "TR": "tr-TR", "GR": "el-GR", "IL": "he-IL", "AE": "ar-AE", "SA": "ar-SA",
        "EG": "ar-EG", "HU": "hu-HU", "RO": "ro-RO",
    ]

    public static func language(forCountry code: String) -> String {
        table[code.uppercased()] ?? "en-US"
    }
}
