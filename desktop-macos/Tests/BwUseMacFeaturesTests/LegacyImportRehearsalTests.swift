import Foundation
import Testing
@testable import BwUseMacFeatures

/// 用真实的旧版 data 目录做一次导入演练：旧目录只读、浏览器数据用 APFS 克隆，导入到临时目录，结束后全部删除。
/// 默认跳过；手动执行：`BW_USE_IMPORT_REHEARSAL=<旧版 data 目录> swift test --filter LegacyImportRehearsal`
@Suite struct LegacyImportRehearsal {
    static let source = ProcessInfo.processInfo.environment["BW_USE_IMPORT_REHEARSAL"]

    @Test(.enabled(if: source != nil)) func 真实数据导入演练() throws {
        let legacy = URL(fileURLWithPath: Self.source!, isDirectory: true)
        let root = URL(fileURLWithPath: "/tmp/bw-use-rehearsal-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": root.path])
        try paths.validate()
        try paths.ensureDirectories()
        let repo = try BrowserRepository.open(at: paths.databaseURL)

        let start = Date()
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: [])
        print("扫描：浏览器 \(scan.browsers.count)，分组 \(scan.groups.count)，代理库 \(scan.savedProxies.count)，日志 \(scan.logCount)，孤立目录 \(scan.orphanProfileIDs.count)，无数据目录 \(scan.browsersWithoutProfile.count)，数据 \(ByteCountFormatter.string(fromByteCount: scan.profilesBytes, countStyle: .file))，旧版在写入 \(scan.legacyLooksActive)，用时 \(Int(Date().timeIntervalSince(start)))s")
        scan.warnings.forEach { print("提示：\($0)") }

        let cloneStart = Date()
        let staged = try LegacyImporter.stageProfiles(scan: scan, options: .init(), profilesDirectory: paths.profilesDirectory) { _ in }
        var report = try repo.importLegacy(scan, options: .init(), chromeVersion: "142.0.0.0")
        report.clonedProfiles = LegacyImporter.commitStagedProfiles(staging: staged.staging, ids: staged.ids, inserted: report.insertedIDs, profilesDirectory: paths.profilesDirectory).moved
        print("导入：浏览器 \(report.importedBrowsers)，分组 \(report.importedGroups)，代理 \(report.importedProxies)，克隆数据目录 \(report.clonedProfiles)，跳过孤立目录 \(report.skippedOrphans)，用时 \(Int(Date().timeIntervalSince(cloneStart)))s")
        report.warnings.forEach { print("提示：\($0)") }

        let browsers = try repo.browsers()
        #expect(browsers.count == scan.browsers.count)
        #expect(browsers.allSatisfy { $0.fingerprint != nil })
        #expect(browsers.filter { $0.proxy != nil }.count == scan.browsers.filter { $0.proxy != nil }.count)
        for browser in browsers where browser.proxy != nil {
            let expected = scan.browsers.first { $0.id == browser.id }?.proxy?.password ?? ""
            #expect(browser.proxy?.password == expected)
        }
        #expect(report.clonedProfiles == scan.browsers.count - scan.browsersWithoutProfile.count)
        let fpExt = try FileManager.default.contentsOfDirectory(atPath: paths.profilesDirectory.path)
            .filter { FileManager.default.fileExists(atPath: paths.profilesDirectory.appendingPathComponent("\($0)/fingerprint-ext").path) }
        #expect(fpExt.isEmpty)
        // 按分组统计，人工对照
        let groups = Dictionary(uniqueKeysWithValues: try repo.groups().map { ($0.id, $0.name) })
        let byGroup = Dictionary(grouping: browsers) { $0.groupID.flatMap { groups[$0] } ?? "未分组" }.mapValues(\.count)
        print("分组分布：\(byGroup.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: "，"))")
        print("系统分布：\(Dictionary(grouping: browsers, by: \.os.label).mapValues(\.count))")
    }
}
