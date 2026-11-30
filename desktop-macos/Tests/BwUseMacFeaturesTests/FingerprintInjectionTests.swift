import Foundation
import Network
import Testing
@testable import BwUseMacFeatures

@Suite struct FingerprintInjectorUnitTests {
    @Test func ClientHints与系统一致() throws {
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .windows, chromeVersion: "155.0.8059.85", using: &rng)
        let o = FingerprintInjector.userAgentOverride(fingerprint: fp, language: "en-US")
        #expect(o["userAgent"] as? String == fp.userAgent)
        #expect(o["platform"] as? String == "Win32")
        #expect(o["acceptLanguage"] as? String == "en-US,en")
        let meta = try #require(o["userAgentMetadata"] as? [String: Any])
        #expect(meta["platform"] as? String == "Windows")
        #expect(meta["fullVersion"] as? String == "155.0.8059.85")
        #expect((meta["brands"] as? [[String: String]])?.contains { $0["brand"] == "Google Chrome" && $0["version"] == "155" } == true)
    }

    @Test func 脚本包含配置且可解析() throws {
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .macOS, chromeVersion: "155.0.0.0", using: &rng)
        let script = FingerprintScript.make(fp)
        #expect(script.contains("\"webglRenderer\""))
        #expect(script.hasPrefix("(() => {"))
    }
}

/// 本地检测页服务：GET / 返回检测页，POST /report 收集结果。只监听 127.0.0.1。
final class CheckPageServer: @unchecked Sendable {
    let listener: NWListener
    let queue = DispatchQueue(label: "check-page")
    private let lock = NSLock()
    private var _report: [String: Any]?
    private var _popupReport: [String: Any]?
    var popupReport: [String: Any]? { lock.lock(); defer { lock.unlock() }; return _popupReport }
    private var _pageHeaders: [String: String] = [:]

    var report: [String: Any]? { lock.lock(); defer { lock.unlock() }; return _report }
    var pageHeaders: [String: String] { lock.lock(); defer { lock.unlock() }; return _pageHeaders }

    init() throws {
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

    func reset() { lock.withLock { _report = nil; _popupReport = nil } }

    private func serve(_ connection: NWConnection) {
        let link = Link(connection, queue: queue)
        link.start()
        Task {
            defer { link.cancel() }
            guard let (head, rest) = try? await link.readHeader(limit: 65536),
                  let request = HTTPRequestHead(head) else { return }
            var headers: [String: String] = [:]
            for (name, value) in request.headers { headers[name.lowercased()] = value }
            if request.method == "POST" {
                let length = Int(headers["content-length"] ?? "0") ?? 0
                var body = rest
                if body.count < length, let more = try? await link.read(exactly: length - body.count) { body += more }
                if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                    let popup = request.target.contains("popup")
                    lock.withLock { if popup { _popupReport = json } else { _report = json } }
                }
                try? await link.send(Data("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".utf8))
            } else if request.target == "/" || request.target.hasPrefix("/?") {
                if request.target == "/" { lock.withLock { _pageHeaders = headers } }
                let page = Data(Self.page.utf8)
                try? await link.send(Data("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.count)\r\nAccept-CH: Sec-CH-UA-Platform-Version, Sec-CH-UA-Full-Version-List\r\nConnection: close\r\n\r\n".utf8) + page)
            } else {
                try? await link.send(Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            }
        }
    }

    static let page = """
    <!doctype html><html><body><script>
    (async () => {
      const r = {};
      try {
        r.ua = navigator.userAgent; r.platform = navigator.platform; r.hc = navigator.hardwareConcurrency; r.mem = navigator.deviceMemory;
        r.langs = navigator.languages; r.tz = Intl.DateTimeFormat().resolvedOptions().timeZone; r.offset = new Date().getTimezoneOffset();
        r.sw = screen.width; r.sh = screen.height; r.dpr = devicePixelRatio; r.webdriver = navigator.webdriver; r.bw = typeof globalThis.__bwFp;
        if (navigator.userAgentData) {
          r.uadPlatform = navigator.userAgentData.platform;
          r.uadBrands = navigator.userAgentData.brands.map(b => b.brand + '/' + b.version);
          const he = await navigator.userAgentData.getHighEntropyValues(['platformVersion', 'architecture', 'uaFullVersion']);
          r.uadFull = he.uaFullVersion; r.uadArch = he.architecture;
        }
        const c = document.createElement('canvas'); c.width = 80; c.height = 24; const x = c.getContext('2d');
        x.fillStyle = '#f60'; x.fillRect(0, 0, 80, 24); x.fillStyle = '#069'; x.font = '15px Arial'; x.fillText('bw-use 指纹', 2, 17);
        r.canvas1 = c.toDataURL(); r.canvas2 = c.toDataURL();
        const gl = document.createElement('canvas').getContext('webgl');
        if (gl) { r.glVendor = gl.getParameter(0x9245); r.glRenderer = gl.getParameter(0x9246); }
        r.getterSource = Function.prototype.toString.call(Object.getOwnPropertyDescriptor(Navigator.prototype, 'platform').get);
        r.toStringSource = Function.prototype.toString.call(Function.prototype.toString);
        const f = document.createElement('iframe'); f.srcdoc = '<p>x</p>'; document.body.appendChild(f);
        await new Promise(res => f.onload = res);
        r.iframePlatform = f.contentWindow.navigator.platform; r.iframeSW = f.contentWindow.screen.width;
        const w = new Worker(URL.createObjectURL(new Blob(['postMessage({p: navigator.platform, hc: navigator.hardwareConcurrency, ua: navigator.userAgent, tz: Intl.DateTimeFormat().resolvedOptions().timeZone})'])));
        r.worker = await new Promise(res => { w.onmessage = e => res(e.data); setTimeout(() => res('timeout'), 4000); });
        if (!location.search.includes('popup')) {
          const pop = window.open('/?popup=1', '_blank');
          r.popupOpened = !!pop;
        }
      } catch (e) { r.error = String(e); }
      await fetch('/report' + location.search, { method: 'POST', body: JSON.stringify(r) });
    })();
    </script></body></html>
    """
}

/// 用真实 Chrome（无头、临时数据目录）打开本地检测页，逐项核对指纹是否生效。
/// 默认跳过；手动执行：`BW_USE_REAL_CHROME_TEST=1 swift test --filter FingerprintInjection`
@MainActor
@Suite(.serialized) struct FingerprintInjectionRealChromeTests {
    nonisolated static let enabled = ProcessInfo.processInfo.environment["BW_USE_REAL_CHROME_TEST"] == "1"

    private func run(_ fp: Fingerprint, language: String, inject: Bool = true, waitPopup: Bool = false) async throws -> ([String: Any], [String: String], [String: Any]?) {
        let root = URL(fileURLWithPath: "/tmp/bw-use-fp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": root.path])
        try paths.ensureDirectories()
        let server = try CheckPageServer()
        let port = try await server.start()
        defer { server.stop() }

        let runtime = BrowserRuntime(paths: paths, chrome: .resolve(environment: [:]), log: AppLog(directory: paths.logsDirectory))
        runtime.injectsFingerprint = inject
        runtime.extraArguments = ["--headless=new", "--enable-unsafe-swiftshader", "--use-angle=swiftshader", "--disable-popup-blocking"]
        runtime.startURLs = ["http://localhost:\(port)/"]
        let profile = BrowserProfile(id: "fp1", serial: 1001, name: "指纹测试", groupID: nil, note: "", os: BrowserOS(platform: fp.platform),
                                     language: language, fingerprint: fp, createdAt: Date(), lastOpenedAt: nil)
        try await runtime.launch(profile)
        defer { Task { await runtime.stop(["fp1"]) } }
        let deadline = Date().addingTimeInterval(25)
        while (server.report == nil || (waitPopup && server.popupReport == nil)), Date() < deadline { try await Task.sleep(for: .milliseconds(200)) }
        await runtime.stop(["fp1"])
        return (try #require(server.report, "检测页没有回传结果"), server.pageHeaders, server.popupReport)
    }

    @Test(.enabled(if: enabled)) func Windows指纹在页面_iframe_Worker与请求头中生效() async throws {
        var rng = SystemRandomNumberGenerator()
        var fp = FingerprintGenerator.generate(os: .windows, chromeVersion: ChromeLocator.version() ?? "155.0.0.0", using: &rng)
        fp.timezone = "America/New_York"
        fp.timezoneOffset = 300
        fp.screenWidth = 1536
        fp.screenHeight = 864
        fp.devicePixelRatio = 1.25
        fp.hardwareConcurrency = 6
        fp.deviceMemory = 4
        let (r, headers, popup) = try await run(fp, language: "en-US", waitPopup: true)
        #expect(r["error"] == nil, "\(r["error"] ?? "")")

        #expect(r["ua"] as? String == fp.userAgent)
        #expect(r["platform"] as? String == "Win32")
        #expect(r["hc"] as? Int == 6)
        #expect(r["mem"] as? Int == 4)
        #expect((r["langs"] as? [String])?.first == "en-US")
        #expect(r["tz"] as? String == "America/New_York")
        #expect(r["sw"] as? Int == 1536)
        #expect(r["sh"] as? Int == 864)
        #expect(r["dpr"] as? Double == 1.25)
        #expect(r["uadPlatform"] as? String == "Windows")
        #expect(r["uadArch"] as? String == "x86")
        #expect((r["uadBrands"] as? [String])?.contains { $0.hasPrefix("Google Chrome/") } == true)
        if r["glVendor"] != nil {
            #expect(r["glVendor"] as? String == fp.webglVendor)
            #expect(r["glRenderer"] as? String == fp.webglRenderer)
        }
        #expect(r["canvas1"] as? String == r["canvas2"] as? String, "同一画布两次读取应一致")
        #expect((r["getterSource"] as? String)?.contains("[native code]") == true)
        #expect((r["toStringSource"] as? String)?.contains("[native code]") == true)
        #expect(r["iframePlatform"] as? String == "Win32")
        #expect(r["iframeSW"] as? Int == 1536)
        let worker = r["worker"] as? [String: Any]
        #expect(worker?["p"] as? String == "Win32")
        #expect(worker?["ua"] as? String == fp.userAgent)
        #expect(worker?["tz"] as? String == "America/New_York")
        // 页面自己打开的新窗口
        #expect(popup?["platform"] as? String == "Win32")
        #expect(popup?["sw"] as? Int == 1536)
        #expect(popup?["tz"] as? String == "America/New_York")
        // 请求头
        #expect(headers["user-agent"] == fp.userAgent)
        #expect(headers["sec-ch-ua-platform"] == "\"Windows\"")
        #expect(headers["accept-language"]?.hasPrefix("en-US") == true)
    }

    @Test(.enabled(if: enabled)) func 不同种子的Canvas结果不同_与未注入时也不同() async throws {
        var rng = SystemRandomNumberGenerator()
        var a = FingerprintGenerator.generate(os: .macOS, chromeVersion: ChromeLocator.version() ?? "155.0.0.0", using: &rng)
        a.canvasNoiseSeed = 11111
        var b = a
        b.canvasNoiseSeed = 22222
        let ra = try await run(a, language: "zh-CN").0
        let rb = try await run(b, language: "zh-CN").0
        let raw = try await run(a, language: "zh-CN", inject: false).0
        let ca = try #require(ra["canvas1"] as? String)
        #expect(ca != rb["canvas1"] as? String)
        #expect(ca != raw["canvas1"] as? String)
        #expect(raw["platform"] as? String == "MacIntel")
    }

    @Test(.enabled(if: enabled)) func 下次启动恢复上次的标签页_且指纹生效() async throws {
        let root = URL(fileURLWithPath: "/tmp/bw-use-fp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": root.path])
        try paths.ensureDirectories()
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .linux, chromeVersion: ChromeLocator.version() ?? "155.0.0.0", using: &rng)
        let profile = BrowserProfile(id: "tabs1", serial: 1001, name: "恢复测试", groupID: nil, note: "", os: .linux, fingerprint: fp, createdAt: Date(), lastOpenedAt: nil)

        let first = try CheckPageServer()
        let port = try await first.start()
        defer { first.stop() }
        let runtime = BrowserRuntime(paths: paths, chrome: .resolve(environment: [:]), log: AppLog(directory: paths.logsDirectory))
        runtime.extraArguments = ["--headless=new"]
        runtime.startURLs = ["http://localhost:\(port)/"]
        try await runtime.launch(profile)
        var deadline = Date().addingTimeInterval(20)
        while first.report == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(200)) }
        try await Task.sleep(for: .milliseconds(500))
        await runtime.stop(["tabs1"])
        let saved = paths.profilesDirectory.appendingPathComponent("tabs1/bw-use-tabs.json")
        let urls = try JSONDecoder().decode([String].self, from: Data(contentsOf: saved))
        #expect(urls == ["http://localhost:\(port)/"])

        // 第二次启动不指定网址：恢复上次的标签页（同一端口的检测页再次收到访问）
        first.reset()
        runtime.startURLs = []
        try await runtime.launch(profile)
        deadline = Date().addingTimeInterval(20)
        while first.report == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(200)) }
        await runtime.stop(["tabs1"])
        #expect(first.report?["platform"] as? String == "Linux x86_64")
    }
}
