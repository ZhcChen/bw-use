import Foundation
import Testing
@testable import BwUseMacFeatures

@Suite struct ProxyLibraryRepositoryTests {
    @Test func 修改与删除代理库条目() throws {
        let repo = try BrowserRepository(database: .inMemory())
        let p = try repo.createSavedProxy(name: "美西", config: ProxyConfig(host: "203.0.113.1", port: 1080))
        try repo.updateSavedProxy(id: p.id, name: " 美西 2 ", config: ProxyConfig(scheme: .socks5, host: " 203.0.113.2 ", port: 1081, username: "u", password: "p"))
        let updated = try #require(try repo.savedProxies().first)
        #expect(updated.name == "美西 2")
        #expect(updated.config == ProxyConfig(scheme: .socks5, host: "203.0.113.2", port: 1081, username: "u", password: "p"))
        #expect(throws: BrowserLibraryError.invalidProxy("代理端口需在 1–65535 之间")) {
            try repo.updateSavedProxy(id: p.id, name: "x", config: ProxyConfig(host: "a", port: 0))
        }
        try repo.deleteSavedProxies(ids: [p.id])
        #expect(try repo.savedProxies().isEmpty)
    }
}

@Suite struct ChromeInstallationTests {
    @Test func 从应用包读取可执行文件名() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("bw-use-chrome-\(UUID().uuidString)/Fake Browser.app")
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "Fake", "CFBundleShortVersionString": "150.0.1.2"], format: .xml, options: 0)
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
        let chrome = ChromeInstallation(app: app)
        #expect(chrome.executableURL.lastPathComponent == "Fake")
        #expect(chrome.appURL.standardizedFileURL == app.standardizedFileURL)
        #expect(ChromeLocator.version(ofApp: app) == "150.0.1.2")
    }

    @Test func 设置的位置与环境变量优先级() throws {
        #expect(ChromeInstallation.resolve(environment: [:], configuredAppPath: nil).appURL.path == "/Applications/Google Chrome.app")
        #expect(ChromeInstallation.resolve(environment: [:], configuredAppPath: "/Applications/Chromium.app").appURL.path == "/Applications/Chromium.app")
        #expect(ChromeInstallation.resolve(environment: [ChromeInstallation.executableEnvironmentKey: "/tmp/fake"], configuredAppPath: "/x.app").executableURL.path == "/tmp/fake")
    }
}
