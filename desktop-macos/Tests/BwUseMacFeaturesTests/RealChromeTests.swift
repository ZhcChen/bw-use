import Darwin
import Foundation
import Testing
@testable import BwUseMacFeatures

/// 用本机真实的 Google Chrome（无头模式、临时数据目录）验证启动、代理转发与停止。
/// 默认跳过；手动执行：`BW_USE_REAL_CHROME_TEST=1 swift test --filter RealChrome`
@MainActor
@Suite(.serialized) struct RealChromeTests {
    nonisolated static let enabled = ProcessInfo.processInfo.environment["BW_USE_REAL_CHROME_TEST"] == "1"

    @Test(.enabled(if: enabled)) func 真实Chrome经认证代理访问并能停止() async throws {
        let root = URL(fileURLWithPath: "/tmp/bw-use-real-chrome-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": root.path])
        try paths.ensureDirectories()

        let upstream = try FakeUpstream(kind: .http)
        let upstreamPort = try await upstream.start()
        defer { upstream.stop() }

        let runtime = BrowserRuntime(paths: paths, chrome: .resolve(environment: [:]), log: AppLog(directory: paths.logsDirectory))
        runtime.extraArguments = ["--headless=new", "--disable-gpu", "http://bw-use-proxy-check.test/hello"]
        var rng = SystemRandomNumberGenerator()
        let fp = FingerprintGenerator.generate(os: .macOS, chromeVersion: "142.0.0.0", using: &rng)
        let profile = BrowserProfile(
            id: "real1", serial: 1001, name: "真实测试", groupID: nil, note: "", os: .macOS, language: "zh-CN", fingerprint: fp,
            proxy: ProxyConfig(host: "127.0.0.1", port: Int(upstreamPort), username: "user", password: "pa:ss"),
            createdAt: Date(), lastOpenedAt: nil
        )
        try await runtime.launch(profile)

        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !(runtime.runningIDs.contains("real1") && upstream.plains.contains { $0.contains("bw-use-proxy-check") }) {
            await runtime.refresh()
            try await Task.sleep(for: .milliseconds(200))
        }
        #expect(runtime.runningIDs.contains("real1"))
        #expect(upstream.plains.contains { $0.hasPrefix("GET http://bw-use-proxy-check.test/hello") })

        await runtime.stop(["real1"])
        #expect(runtime.states.isEmpty)
        let left = ChromeProcessMatcher.allProcesses(of: "real1", in: ProcessInspector.snapshot(), profilesDirectory: paths.profilesDirectory)
        #expect(left.isEmpty)
    }
}
