import Darwin
import Foundation
import Network
import Testing
@testable import BwUseMacFeatures

@Suite struct ProcessInspectorTests {
    @Test func 解析KERN_PROCARGS2() throws {
        var bytes: [UInt8] = []
        withUnsafeBytes(of: Int32(3)) { bytes += $0 }
        bytes += Array("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome".utf8) + [0, 0, 0]
        for arg in ["Google Chrome", "--user-data-dir=/tmp/p/abc", "--lang=zh-CN"] { bytes += Array(arg.utf8) + [0] }
        bytes += Array("PATH=/usr/bin".utf8) + [0]
        #expect(ProcessInspector.parseProcArgs(bytes) == ["Google Chrome", "--user-data-dir=/tmp/p/abc", "--lang=zh-CN"])
        #expect(ProcessInspector.parseProcArgs([1, 0]) == nil)
    }

    @Test func 读取自身进程参数() throws {
        let args = try #require(ProcessInspector.arguments(of: getpid()))
        #expect(!args.isEmpty)
        #expect(ProcessInspector.isAlive(getpid()))
    }

    @Test func 只认本应用数据目录下的主进程() {
        let root = URL(fileURLWithPath: "/tmp/bw/profiles")
        let processes = [
            ProcessSnapshot(pid: 100, arguments: ["Google Chrome", "--user-data-dir=/tmp/bw/profiles/a"]),
            ProcessSnapshot(pid: 101, arguments: ["Google Chrome Helper", "--type=renderer", "--user-data-dir=/tmp/bw/profiles/a"]),
            ProcessSnapshot(pid: 90, arguments: ["Google Chrome", "--user-data-dir=/tmp/bw/profiles/b/"]),
            ProcessSnapshot(pid: 200, arguments: ["Google Chrome", "--user-data-dir=/Users/x/Library/Application Support/Google/Chrome"]),
            ProcessSnapshot(pid: 201, arguments: ["Google Chrome", "--user-data-dir=/tmp/bw/profiles/.import-1/c"]),
            ProcessSnapshot(pid: 202, arguments: ["Google Chrome"]),
            ProcessSnapshot(pid: 203, arguments: ["Google Chrome", "--user-data-dir=/tmp/bw/profiles2/d"]),
        ]
        #expect(ChromeProcessMatcher.mainProcesses(in: processes, profilesDirectory: root) == ["a": 100, "b": 90])
        #expect(Set(ChromeProcessMatcher.allProcesses(of: "a", in: processes, profilesDirectory: root)) == [100, 101])
    }
}

@Suite struct ChromeArgumentsTests {
    private func profile(proxy: ProxyConfig? = nil, cors: Bool = false, webrtc: Fingerprint.WebRTCPolicy = .publicOnly) -> BrowserProfile {
        var rng = SystemRandomNumberGenerator()
        var fp = FingerprintGenerator.generate(os: .windows, chromeVersion: "142.0.0.0", using: &rng)
        fp.webrtcPolicy = webrtc
        return BrowserProfile(id: "abc", serial: 1001, name: "x", groupID: nil, note: "", os: .windows, language: "zh-CN",
                              fingerprint: fp, proxy: proxy, disableCors: cors, createdAt: Date(), lastOpenedAt: nil)
    }

    @Test func 基本参数() {
        let p = profile()
        let args = ChromeArguments.make(profile: p, userDataDirectory: URL(fileURLWithPath: "/tmp/bw/profiles/abc/"), proxyServer: nil)
        #expect(args.first == "--user-data-dir=/tmp/bw/profiles/abc")
        #expect(args.contains("--use-mock-keychain"))
        #expect(args.contains("--lang=zh-CN"))
        #expect(args.contains("--accept-lang=zh-CN,zh"))
        #expect(args.contains("--user-agent=\(p.fingerprint!.userAgent)"))
        #expect(args.contains("--force-webrtc-ip-handling-policy=default_public_interface_only"))
        #expect(!args.contains { $0.hasPrefix("--proxy-server") })
        #expect(!args.contains("--disable-web-security"))
    }

    @Test func 代理与禁用跨域() {
        let args = ChromeArguments.make(profile: profile(cors: true, webrtc: .disable), userDataDirectory: URL(fileURLWithPath: "/p/a"), proxyServer: "socks5://1.2.3.4:1080")
        #expect(args.contains("--proxy-server=socks5://1.2.3.4:1080"))
        #expect(args.contains("--disable-web-security"))
        #expect(args.contains("--force-webrtc-ip-handling-policy=disable_non_proxied_udp"))
        #expect(ChromeArguments.directProxyServer(ProxyConfig(scheme: .socks5, host: "1.2.3.4", port: 1080)) == "socks5://1.2.3.4:1080")
        #expect(ChromeArguments.directProxyServer(ProxyConfig(host: "1.2.3.4", port: 80, username: "u", password: "p")) == nil)
        #expect(ChromeArguments.acceptLanguage("en") == "en")
    }
}

// MARK: - 代理转发

/// 伪造的上游代理：HTTP 代理（要求 Basic 认证）或 SOCKS5（要求用户名密码）。建立隧道后把收到的数据加上前缀回显。
final class FakeUpstream: @unchecked Sendable {
    enum Kind { case http, socks5 }
    let kind: Kind
    let listener: NWListener
    /// 普通 HTTP 请求的响应体（出口检测测试返回 JSON）。
    var plainBody = "ok"
    let queue = DispatchQueue(label: "fake-upstream")
    private(set) var connectTargets: [String] = []
    private(set) var plainRequests: [String] = []
    private let lock = NSLock()

    init(kind: Kind) throws {
        self.kind = kind
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
    }

    func start() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] c in self?.serve(c) }
        return try await withCheckedThrowingContinuation { cont in
            let once = Once()
            listener.stateUpdateHandler = { [weak self] state in
                if case .ready = state, let port = self?.listener.port?.rawValue { once.run { cont.resume(returning: port) } }
                if case .failed(let e) = state { once.run { cont.resume(throwing: e) } }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func record(_ target: String, plain: Bool) {
        lock.lock(); defer { lock.unlock() }
        if plain { plainRequests.append(target) } else { connectTargets.append(target) }
    }

    var targets: [String] { lock.lock(); defer { lock.unlock() }; return connectTargets }
    var plains: [String] { lock.lock(); defer { lock.unlock() }; return plainRequests }

    private func serve(_ connection: NWConnection) {
        let link = Link(connection, queue: queue)
        link.start()
        Task {
            do {
                switch kind {
                case .http:
                    let (head, _) = try await link.readHeader(limit: 65536)
                    let text = String(decoding: head, as: UTF8.self)
                    let expected = "Proxy-Authorization: Basic " + Data("user:pa:ss".utf8).base64EncodedString()
                    guard text.contains(expected) else {
                        try await link.send(Data("HTTP/1.1 407 Proxy Authentication Required\r\n\r\n".utf8)); link.cancel(); return
                    }
                    let line = text.components(separatedBy: "\r\n")[0]
                    if line.hasPrefix("CONNECT ") {
                        record(line.components(separatedBy: " ")[1], plain: false)
                        try await link.send(Data("HTTP/1.1 200 OK\r\n\r\n".utf8))
                    } else {
                        record(line, plain: true)
                        let body = Data(plainBody.utf8)
                        try await link.send(Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n".utf8) + body)
                        link.cancel(); return
                    }
                case .socks5:
                    let greet = try await link.read(exactly: 2)
                    _ = try await link.read(exactly: Int(greet[1]))
                    try await link.send(Data([5, 2]))
                    let ver = try await link.read(exactly: 2)
                    let user = String(decoding: try await link.read(exactly: Int(ver[1])), as: UTF8.self)
                    let plen = try await link.read(exactly: 1)
                    let pass = String(decoding: try await link.read(exactly: Int(plen[0])), as: UTF8.self)
                    guard user == "user", pass == "pa:ss" else { try await link.send(Data([1, 1])); link.cancel(); return }
                    try await link.send(Data([1, 0]))
                    let req = try await link.read(exactly: 5)
                    let host = String(decoding: try await link.read(exactly: Int(req[4])), as: UTF8.self)
                    let port = try await link.read(exactly: 2)
                    record("\(host):\(Int(port[0]) << 8 | Int(port[1]))", plain: false)
                    try await link.send(Data([5, 0, 0, 1, 127, 0, 0, 1, 0, 80]))
                }
                while let chunk = try await link.receiveChunk() {
                    try await link.send(Data("echo:".utf8) + chunk)
                }
            } catch {}
            link.cancel()
        }
    }
}

@Suite(.serialized) struct ProxyBridgeTests {
    private func connectClient(port: UInt16) async throws -> Link {
        let link = Link(NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp), queue: DispatchQueue(label: "client"))
        try await link.connect(timeout: 5)
        return link
    }

    private func tunnelRoundTrip(kind: FakeUpstream.Kind, scheme: ProxyScheme) async throws -> FakeUpstream {
        let upstream = try FakeUpstream(kind: kind)
        let upstreamPort = try await upstream.start()
        defer { upstream.stop() }
        let bridge = try ProxyBridge(upstream: ProxyConfig(scheme: scheme, host: "127.0.0.1", port: Int(upstreamPort), username: "user", password: "pa:ss"))
        let port = try await bridge.start()
        defer { bridge.stop() }

        let client = try await connectClient(port: port)
        try await client.send(Data("CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\n\r\n".utf8))
        let (head, _) = try await client.readHeader(limit: 4096)
        #expect(String(decoding: head, as: UTF8.self).hasPrefix("HTTP/1.1 200"))
        try await client.send(Data("hello".utf8))
        let reply = try await client.read(exactly: "echo:hello".utf8.count)
        #expect(String(decoding: reply, as: UTF8.self) == "echo:hello")
        client.cancel()
        return upstream
    }

    @Test func HTTP上游隧道带认证() async throws {
        let upstream = try await tunnelRoundTrip(kind: .http, scheme: .http)
        #expect(upstream.targets == ["example.com:443"])
    }

    @Test func SOCKS5上游隧道带认证_域名交给上游解析() async throws {
        let upstream = try await tunnelRoundTrip(kind: .socks5, scheme: .socks5)
        #expect(upstream.targets == ["example.com:443"])
    }

    @Test func 普通HTTP请求转发并带认证() async throws {
        let upstream = try FakeUpstream(kind: .http)
        let upstreamPort = try await upstream.start()
        defer { upstream.stop() }
        let bridge = try ProxyBridge(upstream: ProxyConfig(host: "127.0.0.1", port: Int(upstreamPort), username: "user", password: "pa:ss"))
        let port = try await bridge.start()
        defer { bridge.stop() }
        let client = try await connectClient(port: port)
        try await client.send(Data("GET http://example.com/a?b=1 HTTP/1.1\r\nHost: example.com\r\nProxy-Connection: keep-alive\r\n\r\n".utf8))
        let (head, _) = try await client.readHeader(limit: 4096)
        #expect(String(decoding: head, as: UTF8.self).hasPrefix("HTTP/1.1 200"))
        #expect(upstream.plains == ["GET http://example.com/a?b=1 HTTP/1.1"])
        client.cancel()
    }

    @Test func 上游拒绝认证时返回502() async throws {
        let upstream = try FakeUpstream(kind: .http)
        let upstreamPort = try await upstream.start()
        defer { upstream.stop() }
        let bridge = try ProxyBridge(upstream: ProxyConfig(host: "127.0.0.1", port: Int(upstreamPort), username: "user", password: "wrong"))
        let port = try await bridge.start()
        defer { bridge.stop() }
        let client = try await connectClient(port: port)
        try await client.send(Data("CONNECT example.com:443 HTTP/1.1\r\n\r\n".utf8))
        let (head, _) = try await client.readHeader(limit: 4096)
        #expect(String(decoding: head, as: UTF8.self).hasPrefix("HTTP/1.1 502"))
        client.cancel()
    }
}

// MARK: - 运行时（假 Chrome）

@MainActor
@Suite(.serialized) struct BrowserRuntimeTests {
    let root: URL
    let paths: AppPaths
    let chrome: ChromeInstallation

    init() throws {
        root = URL(fileURLWithPath: "/tmp/bw-use-runtime-\(UUID().uuidString)", isDirectory: true)
        paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": root.appendingPathComponent("data").path])
        try paths.ensureDirectories()
        // 假 Chrome：保留自己的参数（不 exec），收到 SIGTERM 正常退出
        let script = root.appendingPathComponent("fake-chrome")
        try "#!/bin/sh\ntrap 'exit 0' TERM\nwhile :; do sleep 0.1; done\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        chrome = ChromeInstallation(executableURL: script)
    }

    private func profile(_ id: String) -> BrowserProfile {
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .macOS, chromeVersion: "142.0.0.0", using: &rng)
        return BrowserProfile(id: id, serial: 1001, name: id, groupID: nil, note: "", os: .macOS, fingerprint: fp, createdAt: Date(), lastOpenedAt: nil)
    }

    private func waitUntil(_ runtime: BrowserRuntime, timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            await runtime.refresh()
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    @Test func 启动_识别运行中_停止() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = BrowserRuntime(paths: paths, chrome: chrome, log: AppLog(directory: paths.logsDirectory))
        try await runtime.launch(profile("a1"))
        await waitUntil(runtime) { runtime.runningIDs.contains("a1") }
        #expect(runtime.runningIDs == ["a1"])
        guard case .running(let pid) = runtime.state(of: "a1") else { Issue.record("未识别为运行中"); return }
        #expect(ProcessInspector.isAlive(pid))
        await #expect(throws: BrowserRuntimeError.alreadyRunning) { try await runtime.launch(profile("a1")) }

        await runtime.stop(["a1"])
        #expect(runtime.states.isEmpty)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!ProcessInspector.isAlive(pid))
        #expect(FileManager.default.fileExists(atPath: paths.logsDirectory.appendingPathComponent("bw-use.log").path))
    }

    @Test func 外部结束后状态自动清除_新实例能认回() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = BrowserRuntime(paths: paths, chrome: chrome, log: AppLog(directory: paths.logsDirectory))
        try await runtime.launch(profile("b1"))
        await waitUntil(runtime) { runtime.runningIDs.contains("b1") }
        guard case .running(let pid) = runtime.state(of: "b1") else { Issue.record("未识别为运行中"); return }

        // 模拟应用重启：新的运行时实例扫描进程即可认回
        let another = BrowserRuntime(paths: paths, chrome: chrome, log: AppLog(directory: paths.logsDirectory))
        await another.refresh()
        #expect(another.runningIDs == ["b1"])

        kill(pid, SIGTERM)
        await waitUntil(runtime) { runtime.states.isEmpty }
        #expect(runtime.states.isEmpty)
    }

    @Test func 找不到Chrome时报错() async {
        defer { try? FileManager.default.removeItem(at: root) }
        let runtime = BrowserRuntime(paths: paths, chrome: ChromeInstallation(executableURL: root.appendingPathComponent("none")), log: AppLog(directory: paths.logsDirectory))
        await #expect(throws: BrowserRuntimeError.chromeNotFound(root.appendingPathComponent("none").path)) {
            try await runtime.launch(profile("c1"))
        }
        #expect(runtime.states.isEmpty)
    }
}
