import Foundation
import Testing
@testable import BwUseMacFeatures

@Suite struct AppIdentityTests {
    private let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

    @Test func 只有正式版BundleID才算正式版() {
        #expect(AppIdentity.release.isRelease)
        #expect(AppIdentity.development.isDevelopment)
        #expect(AppIdentity(bundleIdentifier: "com.apple.dt.xctest.tool").isDevelopment)
        #expect(AppIdentity(bundleIdentifier: "org.nsngc.bw-use.beta").isDevelopment)
        #expect(AppIdentity.release.counterpart == .development)
        #expect(AppIdentity.development.counterpart == .release)
        #expect(AppIdentity(bundleIdentifier: "x.y").counterpart == .release)
    }

    @Test func 系统级标识按身份派生() {
        #expect(AppIdentity.release.scoped("browser.42") == "org.nsngc.bw-use.browser.42")
        #expect(AppIdentity.development.scoped("browser.42") == "org.nsngc.bw-use.dev.browser.42")
        #expect(AppIdentity.release.logsFolderName == "bw-use")
        #expect(AppIdentity.development.logsFolderName == "bw-use-dev")
    }

    @Test func 正式版与开发版缺省目录互不重叠() throws {
        let release = AppPaths.defaultLocation(for: .release, homeDirectory: home)
        let dev = AppPaths.defaultLocation(for: .development, homeDirectory: home)
        #expect(Set([release.dataDirectory, release.cachesDirectory, release.logsDirectory])
            .isDisjoint(with: [dev.dataDirectory, dev.cachesDirectory, dev.logsDirectory]))
        try release.validate(homeDirectory: home)
        try dev.validate(homeDirectory: home)
    }

    @Test func 开发版不能指向正式版数据() {
        let releaseData = "/Users/tester/Library/Application Support/org.nsngc.bw-use"
        for dir in [releaseData, releaseData + "/profiles", "/Users/tester/Library/Logs/bw-use"] {
            let paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": dir], homeDirectory: home)
            #expect(throws: AppPathsError.self) { try paths.validate(homeDirectory: home) }
        }
    }

    @Test func 正式版不能指向开发版数据() {
        let paths = AppPaths.resolve(
            identity: .release,
            environment: ["BW_USE_DATA_DIR": "/Users/tester/Library/Application Support/org.nsngc.bw-use.dev"],
            homeDirectory: home
        )
        #expect(throws: AppPathsError.self) { try paths.validate(homeDirectory: home) }
    }

    @Test func 包住对方目录的上级目录也拒绝() {
        let paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": "/Users/tester/Library"], homeDirectory: home)
        #expect(throws: AppPathsError.self) { try paths.validate(homeDirectory: home) }
    }

    @Test func 临时目录允许() throws {
        let paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": "/tmp/bw-use-test"], homeDirectory: home)
        try paths.validate(homeDirectory: home)
        #expect(paths.identity == .development)
    }
}
