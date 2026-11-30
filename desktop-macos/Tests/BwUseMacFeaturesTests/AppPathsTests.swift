import Foundation
import Testing
@testable import BwUseMacFeatures

@Suite struct AppPathsTests {
    private let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

    @Test func 缺省位置按BundleID分开() {
        let paths = AppPaths.resolve(bundleIdentifier: "org.nsngc.bw-use", environment: [:], homeDirectory: home)
        #expect(paths.dataDirectory.path == "/Users/tester/Library/Application Support/org.nsngc.bw-use")
        #expect(paths.cachesDirectory.path == "/Users/tester/Library/Caches/org.nsngc.bw-use")
        #expect(paths.logsDirectory.path == "/Users/tester/Library/Logs/bw-use")
        #expect(paths.profilesDirectory.path == "/Users/tester/Library/Application Support/org.nsngc.bw-use/profiles")
        #expect(!paths.isOverridden)
    }

    @Test func Debug版日志目录带后缀() {
        let paths = AppPaths.resolve(bundleIdentifier: "org.nsngc.bw-use.dev", environment: [:], homeDirectory: home)
        #expect(paths.dataDirectory.lastPathComponent == "org.nsngc.bw-use.dev")
        #expect(paths.logsDirectory.lastPathComponent == "bw-use-dev")
    }

    @Test func 环境变量覆盖全部目录() {
        let paths = AppPaths.resolve(
            bundleIdentifier: "org.nsngc.bw-use",
            environment: ["BW_USE_DATA_DIR": "/tmp/bw-use-test/"],
            homeDirectory: home
        )
        #expect(paths.isOverridden)
        #expect(paths.dataDirectory.path == "/tmp/bw-use-test")
        #expect(paths.cachesDirectory.path == "/tmp/bw-use-test/Caches")
        #expect(paths.logsDirectory.path == "/tmp/bw-use-test/Logs")
    }

    @Test func 空环境变量视为未设置() {
        let paths = AppPaths.resolve(bundleIdentifier: "org.nsngc.bw-use", environment: ["BW_USE_DATA_DIR": "  "], homeDirectory: home)
        #expect(!paths.isOverridden)
    }

    @Test func 创建目录() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bw-use-paths-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths.resolve(bundleIdentifier: "org.nsngc.bw-use", environment: ["BW_USE_DATA_DIR": root.path])
        try paths.ensureDirectories()
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: paths.profilesDirectory.path, isDirectory: &isDir) && isDir.boolValue)
        #expect(FileManager.default.fileExists(atPath: paths.logsDirectory.path))
    }
}
