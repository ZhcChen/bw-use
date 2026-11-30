import Foundation
import Network

/// 本地代理转发：Chrome 的 `--proxy-server` 不支持用户名密码，带认证的代理由应用在 127.0.0.1 上开一个
/// 不需要认证的 HTTP 代理，收到请求后带上认证信息转给上游（HTTP / HTTPS / SOCKS5）。
///
/// - 只监听回环地址，端口由系统分配（正式版与开发版同时运行也不会冲突）；
/// - `CONNECT`（HTTPS 流量）建立隧道后原样双向转发；
/// - 普通 HTTP 请求按单个请求转发（强制 `Connection: close`），不做长连接复用。
public final class ProxyBridge: @unchecked Sendable {
    public let upstream: ProxyConfig
    private let listener: NWListener
    private let queue = DispatchQueue(label: "org.nsngc.bw-use.proxy-bridge")
    private var links: [ObjectIdentifier: Link] = [:]
    private var stopped = false

    static let maxHeaderBytes = 64 * 1024
    static let connectTimeout: TimeInterval = 20

    public init(upstream: ProxyConfig) throws {
        self.upstream = upstream
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters)
    }

    /// 开始监听，返回系统分配的端口。
    public func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            let once = Once()
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if let port = self?.listener.port?.rawValue { once.run { continuation.resume(returning: port) } }
                case .failed(let error):
                    once.run { continuation.resume(throwing: error) }
                case .cancelled:
                    once.run { continuation.resume(throwing: CancellationError()) }
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: queue)
        }
    }

    public var port: UInt16? { listener.port?.rawValue }

    public func stop() {
        queue.async { [self] in
            stopped = true
            listener.cancel()
            links.values.forEach { $0.cancel() }
            links.removeAll()
        }
    }

    // MARK: 连接处理

    private func accept(_ connection: NWConnection) {
        guard !stopped else { connection.cancel(); return }
        let client = Link(connection, queue: queue)
        track(client)
        client.start()
        Task { [weak self] in
            guard let self else { client.cancel(); return }
            do {
                try await self.handle(client)
            } catch {
                client.cancel()
            }
        }
    }

    private func track(_ link: Link) {
        let key = ObjectIdentifier(link)
        queue.async { [weak self] in self?.links[key] = link }
        link.onClose = { [weak self] in self?.queue.async { self?.links.removeValue(forKey: key) } }
    }

    private func handle(_ client: Link) async throws {
        let (head, rest) = try await client.readHeader(limit: Self.maxHeaderBytes)
        guard let request = HTTPRequestHead(head) else {
            try await client.send(Self.response(400, "Bad Request"))
            client.cancel()
            return
        }
        if request.method == "CONNECT" {
            guard let target = HostPort(request.target, defaultPort: 443) else {
                try await client.send(Self.response(400, "Bad Request"))
                client.cancel()
                return
            }
            let upstreamLink: Link
            do {
                upstreamLink = try await openTunnel(to: target)
            } catch {
                try? await client.send(Self.response(502, "Bad Gateway"))
                client.cancel()
                return
            }
            try await client.send(Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))
            if !rest.isEmpty { try await upstreamLink.send(rest) }
            pipe(client, upstreamLink)
        } else {
            guard let url = URLComponents(string: request.target), let host = url.host, !host.isEmpty else {
                try await client.send(Self.response(400, "Bad Request"))
                client.cancel()
                return
            }
            let target = HostPort(host: host, port: url.port ?? (url.scheme == "https" ? 443 : 80))
            let upstreamLink: Link
            let forwarded: Data
            do {
                switch upstream.scheme {
                case .http, .https:
                    upstreamLink = try await connectUpstream()
                    forwarded = request.rewritten(absoluteForm: true, proxyAuthorization: basicAuth)
                case .socks5:
                    upstreamLink = try await socksConnect(to: target)
                    forwarded = request.rewritten(absoluteForm: false, proxyAuthorization: nil)
                }
            } catch {
                try? await client.send(Self.response(502, "Bad Gateway"))
                client.cancel()
                return
            }
            try await upstreamLink.send(forwarded + rest)
            pipe(client, upstreamLink)
        }
    }

    private var basicAuth: String? {
        guard upstream.hasAuth else { return nil }
        return "Basic " + Data("\(upstream.username):\(upstream.password)".utf8).base64EncodedString()
    }

    /// 经上游建立到目标的隧道。
    private func openTunnel(to target: HostPort) async throws -> Link {
        switch upstream.scheme {
        case .socks5:
            return try await socksConnect(to: target)
        case .http, .https:
            let link = try await connectUpstream()
            var head = "CONNECT \(target.authority) HTTP/1.1\r\nHost: \(target.authority)\r\n"
            if let basicAuth { head += "Proxy-Authorization: \(basicAuth)\r\n" }
            head += "\r\n"
            try await link.send(Data(head.utf8))
            let (response, extra) = try await link.readHeader(limit: Self.maxHeaderBytes)
            guard let status = HTTPRequestHead.statusCode(response), (200..<300).contains(status) else {
                link.cancel()
                throw BridgeError.upstreamRejected
            }
            if !extra.isEmpty { link.pushBack(extra) }
            return link
        }
    }

    private func connectUpstream() async throws -> Link {
        let parameters: NWParameters = upstream.scheme == .https ? .tls : .tcp
        let connection = NWConnection(
            host: NWEndpoint.Host(upstream.host),
            port: NWEndpoint.Port(rawValue: UInt16(clamping: upstream.port)) ?? 1080,
            using: parameters
        )
        let link = Link(connection, queue: queue)
        track(link)
        try await link.connect(timeout: Self.connectTimeout)
        return link
    }

    /// SOCKS5 握手（RFC 1928 / 1929），目标用域名形式交给上游解析，DNS 不在本机发生。
    private func socksConnect(to target: HostPort) async throws -> Link {
        let link = try await connectUpstream()
        do {
            try await link.send(Data(upstream.hasAuth ? [5, 2, 0, 2] : [5, 1, 0]))
            let method = try await link.read(exactly: 2)
            guard method[0] == 5 else { throw BridgeError.socks("版本不符") }
            switch method[1] {
            case 0: break
            case 2:
                let user = Array(upstream.username.utf8.prefix(255))
                let pass = Array(upstream.password.utf8.prefix(255))
                try await link.send(Data([1, UInt8(user.count)] + user + [UInt8(pass.count)] + pass))
                let auth = try await link.read(exactly: 2)
                guard auth[1] == 0 else { throw BridgeError.socks("认证失败") }
            default:
                throw BridgeError.socks("不支持的认证方式")
            }
            let host = Array(target.host.utf8.prefix(255))
            try await link.send(Data([5, 1, 0, 3, UInt8(host.count)] + host + [UInt8(target.port >> 8), UInt8(target.port & 0xff)]))
            let reply = try await link.read(exactly: 4)
            guard reply[1] == 0 else { throw BridgeError.socks("连接目标失败（\(reply[1])）") }
            switch reply[3] {
            case 1: _ = try await link.read(exactly: 4 + 2)
            case 4: _ = try await link.read(exactly: 16 + 2)
            case 3:
                let length = try await link.read(exactly: 1)
                _ = try await link.read(exactly: Int(length[0]) + 2)
            default: throw BridgeError.socks("地址类型错误")
            }
            return link
        } catch {
            link.cancel()
            throw error
        }
    }

    /// 双向转发，任一端关闭后两端都关闭。
    private func pipe(_ a: Link, _ b: Link) {
        let forward: @Sendable (Link, Link) async -> Void = { from, to in
            do {
                while let chunk = try await from.receiveChunk() {
                    try await to.send(chunk)
                }
            } catch {}
            from.cancel()
            to.cancel()
        }
        Task { await forward(a, b) }
        Task { await forward(b, a) }
    }

    static func response(_ code: Int, _ reason: String) -> Data {
        Data("HTTP/1.1 \(code) \(reason)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
    }

    enum BridgeError: Error {
        case closed
        case headerTooLarge
        case timeout
        case upstreamRejected
        case socks(String)
    }
}

// MARK: - 辅助类型

final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        body()
    }
}

struct HostPort: Equatable {
    let host: String
    let port: Int

    init(host: String, port: Int) {
        self.host = host
        self.port = port
    }

    /// `host:port` 或 `[v6]:port`。
    init?(_ authority: String, defaultPort: Int) {
        if authority.hasPrefix("["), let end = authority.firstIndex(of: "]") {
            host = String(authority[authority.index(after: authority.startIndex)..<end])
            let after = authority[authority.index(after: end)...]
            port = after.hasPrefix(":") ? Int(after.dropFirst()) ?? -1 : defaultPort
        } else if let colon = authority.lastIndex(of: ":") {
            host = String(authority[..<colon])
            port = Int(authority[authority.index(after: colon)...]) ?? -1
        } else {
            host = authority
            port = defaultPort
        }
        guard !host.isEmpty, (1...65535).contains(port) else { return nil }
    }

    var authority: String { host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)" }
}

/// 请求头的最小解析：请求行 + 头部行，转发时按需改写。
struct HTTPRequestHead {
    let method: String
    let target: String
    let version: String
    let headers: [(String, String)]

    init?(_ data: Data) {
        guard let text = String(data: data, encoding: .isoLatin1) else { return nil }
        var lines = text.components(separatedBy: "\r\n")
        let parts = lines.removeFirst().split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.count == 3, parts[2].hasPrefix("HTTP/") else { return nil }
        method = parts[0].uppercased()
        target = parts[1]
        version = parts[2]
        headers = lines.compactMap { line in
            guard let colon = line.firstIndex(of: ":") else { return nil }
            return (String(line[..<colon]), String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces))
        }
    }

    /// 转发给上游：去掉 Proxy-* 与连接相关头，强制 `Connection: close`；SOCKS 上游改成 origin-form。
    func rewritten(absoluteForm: Bool, proxyAuthorization: String?) -> Data {
        var requestTarget = target
        if !absoluteForm, let url = URLComponents(string: target) {
            var path = url.percentEncodedPath.isEmpty ? "/" : url.percentEncodedPath
            if let query = url.percentEncodedQuery { path += "?\(query)" }
            requestTarget = path
        }
        var lines = ["\(method) \(requestTarget) \(version)"]
        let dropped: Set<String> = ["proxy-authorization", "proxy-connection", "connection", "keep-alive"]
        for (name, value) in headers where !dropped.contains(name.lowercased()) {
            lines.append("\(name): \(value)")
        }
        if let proxyAuthorization { lines.append("Proxy-Authorization: \(proxyAuthorization)") }
        lines.append("Connection: close")
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").data(using: .isoLatin1) ?? Data())
    }

    /// 响应头的状态码。
    static func statusCode(_ data: Data) -> Int? {
        guard let text = String(data: data, encoding: .isoLatin1),
              let first = text.components(separatedBy: "\r\n").first else { return nil }
        let parts = first.split(separator: " ")
        return parts.count >= 2 && parts[0].hasPrefix("HTTP/") ? Int(parts[1]) : nil
    }
}

/// NWConnection 的 async 封装，带回填缓冲（读请求头时多读到的字节）。
final class Link: @unchecked Sendable {
    let connection: NWConnection
    private let queue: DispatchQueue
    private var buffer = Data()
    private var closed = false
    var onClose: (() -> Void)?

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.markClosed()
            default: break
            }
        }
        connection.start(queue: queue)
    }

    func connect(timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = Once()
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: once.run { continuation.resume() }
                case .failed(let error):
                    self?.markClosed()
                    once.run { continuation.resume(throwing: error) }
                case .cancelled:
                    self?.markClosed()
                    once.run { continuation.resume(throwing: ProxyBridge.BridgeError.closed) }
                case .waiting(let error):
                    // 目标不可达时 NWConnection 会一直等待重试，这里直接按失败处理
                    self?.connection.cancel()
                    once.run { continuation.resume(throwing: error) }
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                once.run {
                    self?.connection.cancel()
                    continuation.resume(throwing: ProxyBridge.BridgeError.timeout)
                }
            }
        }
    }

    private func markClosed() {
        guard !closed else { return }
        closed = true
        onClose?()
    }

    func cancel() { connection.cancel() }

    func pushBack(_ data: Data) { buffer = data + buffer }

    /// 读一块数据；对端关闭返回 nil。
    func receiveChunk() async throws -> Data? {
        if !buffer.isEmpty {
            defer { buffer.removeAll() }
            return buffer
        }
        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if let error {
                    continuation.resume(throwing: error)
                } else if isComplete {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    func read(exactly count: Int) async throws -> Data {
        while buffer.count < count {
            guard let chunk = try await receiveChunkRaw() else { throw ProxyBridge.BridgeError.closed }
            buffer.append(chunk)
        }
        let result = buffer.prefix(count)
        buffer.removeFirst(count)
        return Data(result)
    }

    /// 读到 `\r\n\r\n` 为止，返回（头部，多读到的部分）。
    func readHeader(limit: Int) async throws -> (Data, Data) {
        let separator = Data("\r\n\r\n".utf8)
        while true {
            if let range = buffer.range(of: separator) {
                let head = buffer[..<range.lowerBound]
                let rest = buffer[range.upperBound...]
                defer { buffer.removeAll() }
                return (Data(head), Data(rest))
            }
            guard buffer.count <= limit else { throw ProxyBridge.BridgeError.headerTooLarge }
            guard let chunk = try await receiveChunkRaw() else { throw ProxyBridge.BridgeError.closed }
            buffer.append(chunk)
        }
    }

    private func receiveChunkRaw() async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let data, !data.isEmpty { continuation.resume(returning: data) } else if let error { continuation.resume(throwing: error) } else if isComplete { continuation.resume(returning: nil) } else { continuation.resume(returning: Data()) }
            }
        }
    }

    func send(_ data: Data) async throws {
        guard !data.isEmpty else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }
}
