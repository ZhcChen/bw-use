import Foundation
import Testing
@testable import BwUseMacFeatures

@Suite struct ExitCheckParsingTests {
    @Test func 解析ipinfo响应() throws {
        let json = #"{"ip":"203.0.113.24","city":"Los Angeles","region":"California","country":"us","loc":"34.0,-118.2","timezone":"America/Los_Angeles"}"#
        let check = try ProxyChecker.parse(Data(json.utf8), latencyMs: 182, checkedAt: Date(timeIntervalSince1970: 0))
        #expect(check.ip == "203.0.113.24")
        #expect(check.countryCode == "US")
        #expect(check.placeLabel == "US · Los Angeles")
        #expect(check.timezone == "America/Los_Angeles")
        #expect(check.suggestedLanguage == "en-US")
    }

    @Test func 无效时区丢弃_缺少IP报错() throws {
        let check = try ProxyChecker.parse(Data(#"{"ip":"192.0.2.1","country":"JP","timezone":"Mars/Base"}"#.utf8), latencyMs: 1, checkedAt: Date())
        #expect(check.timezone == "")
        #expect(check.suggestedLanguage == "ja-JP")
        #expect(throws: ProxyCheckError.self) { try ProxyChecker.parse(Data("{}".utf8), latencyMs: 1, checkedAt: Date()) }
        #expect(throws: ProxyCheckError.self) { try ProxyChecker.parse(Data("<html>".utf8), latencyMs: 1, checkedAt: Date()) }
    }

    @Test func 按国家推断语言() {
        #expect(LocaleGuess.language(forCountry: "cn") == "zh-CN")
        #expect(LocaleGuess.language(forCountry: "BR") == "pt-BR")
        #expect(LocaleGuess.language(forCountry: "ZZ") == "en-US")
        #expect(LocaleGuess.table.values.allSatisfy { FingerprintGenerator.isValidLanguageTag($0) })
    }

    @Test func 跟随时区时更新偏移() {
        var rng = SystemRandomNumberGenerator()
        var fp = FingerprintGenerator.generate(os: .windows, chromeVersion: "155.0.0.0", using: &rng)
        let january = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01，东京无夏令时
        fp.follow(timezone: "Asia/Tokyo", at: january)
        #expect(fp.timezone == "Asia/Tokyo")
        #expect(fp.timezoneOffset == -540)
        fp.follow(timezone: "Not/AZone")
        #expect(fp.timezone == "Asia/Tokyo")
    }
}

@Suite(.serialized) struct ProxyCheckerTests {
    static let body = #"{"ip":"198.51.100.7","city":"Tokyo","region":"Tokyo","country":"JP","timezone":"Asia/Tokyo"}"#

    @Test func 经认证代理检测出口() async throws {
        let upstream = try FakeUpstream(kind: .http)
        upstream.plainBody = Self.body
        let port = try await upstream.start()
        defer { upstream.stop() }
        let proxy = ProxyConfig(host: "127.0.0.1", port: Int(port), username: "user", password: "pa:ss")
        let check = try await ProxyChecker.check(proxy: proxy, endpoint: URL(string: "http://bw-use-exit.test/json")!)
        #expect(check.ip == "198.51.100.7")
        #expect(check.timezone == "Asia/Tokyo")
        #expect(upstream.plains.contains { $0.hasPrefix("GET http://bw-use-exit.test/json") })
    }

    @Test func 密码错误时提示认证失败() async throws {
        let upstream = try FakeUpstream(kind: .http)
        upstream.plainBody = Self.body
        let port = try await upstream.start()
        defer { upstream.stop() }
        let proxy = ProxyConfig(host: "127.0.0.1", port: Int(port), username: "user", password: "wrong")
        await #expect(throws: ProxyCheckError(message: "代理认证失败（407），请检查用户名和密码")) {
            try await ProxyChecker.check(proxy: proxy, endpoint: URL(string: "http://bw-use-exit.test/json")!)
        }
    }

    @Test func 代理连不上时报错() async throws {
        // 拿一个刚释放的端口当作无人监听的代理
        let upstream = try FakeUpstream(kind: .http)
        let port = try await upstream.start()
        upstream.stop()
        try await Task.sleep(for: .milliseconds(100))
        let proxy = ProxyConfig(host: "127.0.0.1", port: Int(port), username: "u", password: "p")
        await #expect(throws: ProxyCheckError.self) {
            try await ProxyChecker.check(proxy: proxy, endpoint: URL(string: "http://bw-use-exit.test/json")!)
        }
    }
}

@Suite struct ExitStorageTests {
    private func draft(proxy: ProxyConfig?) -> BrowserDraft {
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .windows, chromeVersion: "155.0.0.0", using: &rng)
        return BrowserDraft(name: "x", os: .windows, language: "en-US", fingerprint: fp, proxy: proxy, followProxyLanguage: true, followProxyTimezone: true)
    }

    @Test func 记录检测结果_改代理后清空() throws {
        let repo = try BrowserRepository(database: .inMemory())
        let proxy = ProxyConfig(host: "192.0.2.1", port: 8080)
        let b = try repo.createBrowser(draft(proxy: proxy))
        #expect(try repo.browsers().first?.followProxyLanguage == true)
        let check = ExitCheck(ip: "192.0.2.9", countryCode: "DE", region: "Berlin", city: "Berlin", timezone: "Europe/Berlin", latencyMs: 120, checkedAt: Date(timeIntervalSince1970: 1000))
        try repo.recordExit(id: b.id, .ok(check))
        #expect(try repo.browsers().first?.exit == .ok(check))
        try repo.recordExit(id: b.id, .failed(message: "代理不可用：连接超时", at: Date(timeIntervalSince1970: 2000)))
        #expect(try repo.browsers().first?.exit == .failed(message: "代理不可用：连接超时", at: Date(timeIntervalSince1970: 2000)))

        // 只改名称：检测结果保留
        var same = draft(proxy: proxy)
        same.name = "y"
        try repo.updateBrowser(id: b.id, with: same)
        #expect(try repo.browsers().first?.exit != nil)
        // 改代理：检测结果清空
        try repo.updateBrowser(id: b.id, with: draft(proxy: ProxyConfig(host: "192.0.2.2", port: 8080)))
        #expect(try repo.browsers().first?.exit == nil)
    }

    @Test func 从v3升级到v4() throws {
        let db = try SQLiteDatabase.inMemory()
        for (index, sql) in BrowserSchema.migrations.prefix(3).enumerated() {
            try db.execute(sql)
            try db.setUserVersion(index + 1)
        }
        try db.run("INSERT INTO browsers (id, serial, name, note, os, created_at, proxy_scheme, proxy_host, proxy_port) VALUES ('old', 1001, '老', '', 'win', 0, 'http', '1.2.3.4', 80)")
        let repo = try BrowserRepository(database: db)
        let old = try #require(try repo.browsers().first)
        #expect(old.proxy?.host == "1.2.3.4")
        #expect(old.followProxyTimezone == false)
        #expect(old.exit == nil)
    }
}

/// 启动前检测（假 Chrome、替换检测服务）。
@MainActor
@Suite(.serialized) struct LaunchExitCheckTests {
    let root: URL
    let paths: AppPaths
    let chrome: ChromeInstallation

    init() throws {
        root = URL(fileURLWithPath: "/tmp/bw-use-exit-\(UUID().uuidString)", isDirectory: true)
        paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": root.appendingPathComponent("data").path])
        try paths.ensureDirectories()
        let script = root.appendingPathComponent("fake-chrome")
        try "#!/bin/sh\ntrap 'exit 0' TERM\nwhile :; do sleep 0.1; done\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        chrome = ChromeInstallation(executableURL: script)
    }

    private func makeModel() -> BrowserLibraryModel {
        let model = BrowserLibraryModel(paths: paths, chrome: chrome)
        model.runtime?.stopMonitoring()
        return model
    }

    @Test func 跟随出口改写语言与时区后启动() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = makeModel()
        model.exitChecker = { _ in ExitCheck(ip: "192.0.2.50", countryCode: "JP", region: "Tokyo", city: "Tokyo", timezone: "Asia/Tokyo", latencyMs: 80, checkedAt: Date()) }
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .windows, chromeVersion: "155.0.0.0", using: &rng)
        try model.createBrowser(BrowserDraft(name: "跟随", os: .windows, language: "en-US", fingerprint: fp,
                                             proxy: ProxyConfig(host: "192.0.2.1", port: 8080), followProxyLanguage: true, followProxyTimezone: true))
        let id = try #require(model.browsers.first?.id)
        await model.launch([id])
        let browser = try #require(model.browser(id: id))
        #expect(model.errorMessage == nil)
        #expect(browser.language == "ja-JP")
        #expect(browser.fingerprint?.timezone == "Asia/Tokyo")
        #expect(browser.exit.map { if case .ok(let c) = $0 { c.ip } else { "" } } == "192.0.2.50")
        #expect(model.runStates[id] != nil)
        await model.stop([id])
    }

    @Test func 代理不通时不启动并记下原因() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = makeModel()
        model.exitChecker = { _ in throw ProxyCheckError(message: "代理不可用：连接超时") }
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .macOS, chromeVersion: "155.0.0.0", using: &rng)
        try model.createBrowser(BrowserDraft(name: "不通", fingerprint: fp, proxy: ProxyConfig(host: "192.0.2.1", port: 8080)))
        let id = try #require(model.browsers.first?.id)
        await model.launch([id])
        #expect(model.errorMessage == "代理不可用：连接超时")
        #expect(model.runStates[id] == nil)
        if case .failed(let message, _) = model.browser(id: id)?.exit { #expect(message == "代理不可用：连接超时") } else { Issue.record("没有记录失败原因") }
    }

    @Test func 直连且未跟随时不检测() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = makeModel()
        model.exitChecker = { _ in Issue.record("不应检测"); throw ProxyCheckError(message: "x") }
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .macOS, chromeVersion: "155.0.0.0", using: &rng)
        try model.createBrowser(BrowserDraft(name: "直连", fingerprint: fp))
        let id = try #require(model.browsers.first?.id)
        await model.launch([id])
        #expect(model.runStates[id] != nil)
        await model.stop([id])
    }
}
