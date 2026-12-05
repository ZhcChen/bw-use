import Foundation
import Testing
@testable import BwUseMacFeatures

@Suite struct ProxyParserTests {
    @Test func 旧版四段格式() throws {
        let p = try #require(ProxyParser.parse(" 203.0.113.24:1080:user01:p@ss:word "))
        #expect(p == ProxyConfig(scheme: .http, host: "203.0.113.24", port: 1080, username: "user01", password: "p@ss:word"))
    }

    @Test func 只有地址和端口() throws {
        let p = try #require(ProxyParser.parse("proxy.example.net:8080", defaultScheme: .socks5))
        #expect(p.scheme == .socks5)
        #expect(p.hasAuth == false)
    }

    @Test func URL格式() throws {
        let p = try #require(ProxyParser.parse("socks5://u%40x:pw@198.51.100.7:1080"))
        #expect(p == ProxyConfig(scheme: .socks5, host: "198.51.100.7", port: 1080, username: "u@x", password: "pw"))
        #expect(ProxyParser.parse("https://198.51.100.7:443")?.scheme == .https)
    }

    @Test func 无法识别时返回nil() {
        for text in ["", "abc", "1.2.3.4", "1.2.3.4:0", "1.2.3.4:70000", "1.2.3.4:80:user", "ftp://1.2.3.4:21", "http://1.2.3.4"] {
            #expect(ProxyParser.parse(text) == nil, "\(text)")
        }
    }
}

@Suite struct BrowserProxyStorageTests {
    private func draft(proxy: ProxyConfig?, cors: Bool = false) -> BrowserDraft {
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .windows, chromeVersion: "142.0.0.0", using: &rng)
        return BrowserDraft(name: "测试", os: .windows, language: "en-US", fingerprint: fp, proxy: proxy, disableCors: cors)
    }

    @Test func 代理与禁用跨域读写() throws {
        let repo = try BrowserRepository(database: .inMemory())
        let proxy = ProxyConfig(scheme: .socks5, host: " 192.0.2.88 ", port: 1080, username: "u", password: "secret")
        let created = try repo.createBrowser(draft(proxy: proxy, cors: true))
        #expect(created.proxy?.host == "192.0.2.88")

        let loaded = try #require(try repo.browsers().first)
        #expect(loaded.proxy == ProxyConfig(scheme: .socks5, host: "192.0.2.88", port: 1080, username: "u", password: "secret"))
        #expect(loaded.disableCors)
        #expect(BrowserDraft(loaded).proxy?.password == "secret")

        try repo.updateBrowser(id: created.id, with: draft(proxy: nil))
        let cleared = try #require(try repo.browsers().first)
        #expect(cleared.proxy == nil)
        #expect(cleared.disableCors == false)
    }

    @Test func 代理库读写() throws {
        let repo = try BrowserRepository(database: .inMemory())
        try repo.createSavedProxy(name: "美西住宅", config: ProxyConfig(host: "203.0.113.24", port: 1080, username: "a", password: "b"))
        #expect(try repo.savedProxies().first?.config == ProxyConfig(host: "203.0.113.24", port: 1080, username: "a", password: "b"))
    }

    @Test func 代理格式错误时拒绝保存() throws {
        let repo = try BrowserRepository(database: .inMemory())
        #expect(throws: BrowserLibraryError.invalidProxy("代理地址不能为空")) {
            try repo.createBrowser(draft(proxy: ProxyConfig(host: " ", port: 80)))
        }
        #expect(throws: BrowserLibraryError.invalidProxy("代理端口需在 1–65535 之间")) {
            try repo.createBrowser(draft(proxy: ProxyConfig(host: "a.b", port: 0)))
        }
    }

    @Test func 从v2升级到v3保留已有数据() throws {
        let db = try SQLiteDatabase.inMemory()
        for (index, sql) in BrowserSchema.migrations.prefix(2).enumerated() {
            try db.execute(sql)
            try db.setUserVersion(index + 1)
        }
        try db.run("INSERT INTO browsers (id, serial, name, note, os, created_at) VALUES ('old', 1001, '老浏览器', '', 'mac', 0)")
        let repo = try BrowserRepository(database: db)
        let old = try #require(try repo.browsers().first)
        #expect(old.name == "老浏览器")
        #expect(old.proxy == nil)
        #expect(old.disableCors == false)
        #expect(try db.userVersion() == BrowserSchema.migrations.count)
    }
}
