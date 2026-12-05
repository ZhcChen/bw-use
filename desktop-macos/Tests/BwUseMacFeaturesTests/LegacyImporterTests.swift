import Darwin
import Foundation
import Testing
@testable import BwUseMacFeatures

/// 用临时目录伪造一份旧版 data 目录（表结构与旧版一致，数据全部虚构），完整跑一遍导入。
@Suite(.serialized) struct LegacyImporterTests {
    let root: URL
    let legacy: URL
    let paths: AppPaths

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("bw-use-import-\(UUID().uuidString)", isDirectory: true)
        legacy = root.appendingPathComponent("legacy-data", isDirectory: true)
        paths = AppPaths.resolve(identity: .development, environment: ["BW_USE_DATA_DIR": root.appendingPathComponent("new").path])
        try paths.ensureDirectories()
        try makeLegacy()
    }

    private static let legacyFingerprint = """
    {"userAgent":"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
     "platform":"Win32","screenWidth":1920,"screenHeight":1080,"hardwareConcurrency":8,"deviceMemory":8,
     "webglVendor":"Google Inc. (NVIDIA)","webglRenderer":"ANGLE (NVIDIA, NVIDIA GeForce GTX 1060 Direct3D11 vs_5_0 ps_5_0, D3D11)",
     "timezone":"America/New_York","timezoneOffset":300,"devicePixelRatio":1,"maxTouchPoints":0,"doNotTrack":"unspecified",
     "canvasNoiseSeed":12345,"audioNoiseSeed":67890,"webrtcPolicy":"public_only","connectionType":"wifi","connectionDownlink":10,
     "connectionRtt":50,"mediaDevices":{"audioinput":1,"videoinput":1,"audiooutput":1},"fonts":["Arial","Calibri"]}
    """

    private func makeLegacy() throws {
        try FileManager.default.createDirectory(at: legacy.appendingPathComponent("profiles"), withIntermediateDirectories: true)
        let db = try SQLiteDatabase(path: legacy.appendingPathComponent("browsers.db").path)
        try db.execute("""
        CREATE TABLE browsers (id TEXT PRIMARY KEY, name TEXT NOT NULL, fingerprint TEXT NOT NULL, disable_cors INTEGER DEFAULT 0,
          language TEXT DEFAULT 'zh-CN', status TEXT DEFAULT 'stopped', pid INTEGER, created_at TEXT NOT NULL,
          group_id TEXT, proxy TEXT, enable_custom_icon INTEGER DEFAULT 0);
        CREATE TABLE logs (id INTEGER PRIMARY KEY AUTOINCREMENT, level TEXT NOT NULL, source TEXT NOT NULL, message TEXT NOT NULL, detail TEXT, created_at TEXT NOT NULL);
        CREATE TABLE groups (id TEXT PRIMARY KEY, name TEXT NOT NULL, created_at TEXT NOT NULL);
        CREATE TABLE temp_browsers (id TEXT PRIMARY KEY, launcher_pid INTEGER NOT NULL, instance_dir TEXT NOT NULL, profile_dir TEXT NOT NULL, created_at TEXT NOT NULL);
        CREATE TABLE saved_proxies (id TEXT PRIMARY KEY, name TEXT NOT NULL, proxy TEXT NOT NULL, created_at TEXT NOT NULL);
        INSERT INTO groups VALUES ('g1', '电商店铺', '2026-04-01T10:00:00.000Z'), ('g2', '社媒运营', '2026-04-02T10:00:00.000Z');
        INSERT INTO saved_proxies VALUES ('sp1', '美西住宅', '{"host":"203.0.113.24","port":1080,"username":"user01","password":"pw-lib"}', '2026-04-03T10:00:00.000Z');
        INSERT INTO logs (level, source, message, created_at) VALUES ('INFO', 'launch', 'x', '2026-04-03T10:00:00.000Z');
        """)
        let fp = Self.legacyFingerprint.replacingOccurrences(of: "\n", with: "")
        let rows: [[SQLValue]] = [
            [.text("b-new"), .text("后建的"), .text(fp), .integer(0), .text("en-US"), .text("2026-04-10T10:00:00.000Z"), .text("g2"), .null],
            [.text("b-old"), .text("先建的"), .text(fp), .integer(1), .text("en-US"), .text("2026-04-05T10:00:00.000Z"), .text("g1"),
             .text(#"{"host":"198.51.100.7","port":"8080","username":"u2","password":"pw-browser"}"#)],
            [.text("b-bad"), .text("坏指纹"), .text("{not json"), .integer(0), .text("zh-CN"), .text("2026-04-06T10:00:00.000Z"), .null, .null],
        ]
        for row in rows {
            try db.run("INSERT INTO browsers (id, name, fingerprint, disable_cors, language, created_at, group_id, proxy) VALUES (?, ?, ?, ?, ?, ?, ?, ?)", row)
        }
        // 数据目录：两个有记录的（含指纹扩展与 Chrome 锁），一个孤立目录；b-bad 没有数据目录
        for id in ["b-new", "b-old", "orphan-1"] {
            let dir = legacy.appendingPathComponent("profiles/\(id)/Default", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("cookie-\(id)".utf8).write(to: dir.appendingPathComponent("Cookies"))
            let ext = legacy.appendingPathComponent("profiles/\(id)/fingerprint-ext", isDirectory: true)
            try FileManager.default.createDirectory(at: ext, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: ext.appendingPathComponent("manifest.json"))
            try FileManager.default.createSymbolicLink(atPath: legacy.appendingPathComponent("profiles/\(id)/SingletonLock").path, withDestinationPath: "host-123")
        }
    }

    /// 旧目录的全部文件路径与内容摘要，用来证明导入前后一个字节都没变。
    private func snapshot(_ dir: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil, options: [])!
        for case let url as URL in enumerator {
            let rel = String(url.path.dropFirst(dir.path.count))
            if let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
                result[rel] = Data(("link:" + dest).utf8)
            } else if LegacyImporter.isDirectory(url) {
                result[rel] = Data("dir".utf8)
            } else {
                result[rel] = try Data(contentsOf: url)
            }
        }
        return result
    }

    private func runImport(_ repo: BrowserRepository, existing: Set<String> = [], orphans: Bool = false) throws -> LegacyImportReport {
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: existing)
        let options = LegacyImportOptions(importOrphans: orphans)
        let staged = try LegacyImporter.stageProfiles(scan: scan, options: options, profilesDirectory: paths.profilesDirectory) { _ in }
        var report = try repo.importLegacy(scan, options: options, chromeVersion: "142.0.0.0")
        report.clonedProfiles = LegacyImporter.commitStagedProfiles(staging: staged.staging, ids: staged.ids, inserted: report.insertedIDs, profilesDirectory: paths.profilesDirectory).moved
        return report
    }

    @Test func 扫描结果() throws {
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: ["b-new"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(scan.browsers.map(\.id) == ["b-old", "b-bad", "b-new"])
        #expect(scan.groups.count == 2)
        #expect(scan.savedProxies.first?.proxy == ProxyConfig(scheme: .http, host: "203.0.113.24", port: 1080, username: "user01", password: "pw-lib"))
        #expect(scan.browsers.first?.proxy?.port == 8080)
        #expect(scan.browsers.first?.disableCors == true)
        #expect(scan.browsers.first?.fingerprint?.webrtcPolicy == .publicOnly)
        #expect(scan.browsers.first?.fingerprint?.doNotTrack == "unspecified")
        #expect(scan.logCount == 1)
        #expect(scan.orphanProfileIDs == ["orphan-1"])
        #expect(scan.browsersWithoutProfile == ["b-bad"])
        #expect(scan.alreadyImportedIDs == ["b-new"])
        #expect(scan.warnings.contains { $0.contains("坏指纹") })
    }

    @Test func 完整导入_旧目录不变_重复导入不重复() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let before = try snapshot(legacy)
        let repo = try BrowserRepository.open(at: paths.databaseURL)
        try repo.createGroup(name: "社媒运营") // 同名分组应合并

        let report = try runImport(repo)
        #expect(report.importedBrowsers == 3)
        #expect(report.importedGroups == 1)
        #expect(report.mergedGroups == 1)
        #expect(report.importedProxies == 1)
        #expect(report.clonedProfiles == 2)
        #expect(report.skippedOrphans == 1)

        let browsers = try repo.browsers()
        let old = try #require(browsers.first { $0.id == "b-old" })
        let new = try #require(browsers.first { $0.id == "b-new" })
        let bad = try #require(browsers.first { $0.id == "b-bad" })
        // 编号按旧版创建时间补发
        #expect([old.serial, bad.serial, new.serial] == [Int]([1001, 1002, 1003]))
        #expect(old.os == .windows)
        #expect(old.disableCors)
        #expect(old.proxy == ProxyConfig(scheme: .http, host: "198.51.100.7", port: 8080, username: "u2", password: "pw-browser"))
        #expect(try repo.savedProxies().first { $0.id == "sp1" }?.config.password == "pw-lib")
        #expect(old.groupID == "g1")
        let merged = try repo.groups().first { $0.name == "社媒运营" }
        #expect(new.groupID == merged?.id)
        #expect(bad.fingerprint != nil)
        #expect(old.fingerprint?.canvasNoiseSeed == 12345)

        // 数据目录：内容带过来，指纹扩展与锁文件不带
        let cloned = paths.profilesDirectory.appendingPathComponent("b-old")
        #expect(try String(contentsOf: cloned.appendingPathComponent("Default/Cookies"), encoding: .utf8) == "cookie-b-old")
        #expect(!FileManager.default.fileExists(atPath: cloned.appendingPathComponent("fingerprint-ext").path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: cloned.appendingPathComponent("SingletonLock").path)) == nil)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: paths.profilesDirectory.path).filter { $0.hasPrefix(".import-") }
        #expect(leftovers.isEmpty)

        // 旧目录完全没变
        #expect(try snapshot(legacy) == before)

        // 再导入一次：全部跳过
        let again = try runImport(repo, existing: Set(browsers.map(\.id)))
        #expect(again.importedBrowsers == 0)
        #expect(again.skippedBrowsers == 3)
        #expect(again.skippedProxies == 1)
        #expect(try repo.browsers().count == 3)
    }

    @Test func 导入孤立目录() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try BrowserRepository.open(at: paths.databaseURL)
        let report = try runImport(repo, orphans: true)
        #expect(report.importedOrphans == 1)
        #expect(report.clonedProfiles == 3)
        #expect(try repo.browsers().contains { $0.id == "orphan-1" && $0.name.hasPrefix("未命名浏览器") })
    }

    @Test func 写库失败时不留下数据目录() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: [])
        let staged = try LegacyImporter.stageProfiles(scan: scan, options: .init(), profilesDirectory: paths.profilesDirectory) { _ in }
        #expect(FileManager.default.fileExists(atPath: staged.staging.path))
        // 模拟写库失败后的清理路径（runLegacyImport 中的处理）
        try FileManager.default.removeItem(at: staged.staging)
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.profilesDirectory.path).isEmpty)
    }

    @Test func 拒绝错误的目录() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(throws: LegacyImportError.notLegacyDirectory(empty.standardizedFileURL.path)) {
            try LegacyImporter.scan(legacyDirectory: empty, currentPaths: paths, existingBrowserIDs: [])
        }
        // 包含当前数据目录的上级目录也拒绝
        #expect(throws: LegacyImportError.insideCurrentData) {
            try LegacyImporter.scan(legacyDirectory: root, currentPaths: paths, existingBrowserIDs: [])
        }
        #expect(throws: LegacyImportError.insideCurrentData) {
            try LegacyImporter.scan(legacyDirectory: paths.dataDirectory, currentPaths: paths, existingBrowserIDs: [])
        }
    }

    @Test func 分组在新库改名后重新导入不失败() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try BrowserRepository.open(at: paths.databaseURL)
        _ = try runImport(repo)
        try repo.renameGroup(id: "g1", to: "电商（改名）")
        let again = try runImport(repo, existing: Set(try repo.browsers().map(\.id)))
        #expect(again.importedGroups == 0)
        #expect(try repo.groups().filter { $0.id == "g1" }.map(\.name) == ["电商（改名）"])
    }

    @Test func 挪目录失败时保留暂存_下次启动接续() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try BrowserRepository.open(at: paths.databaseURL)
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: [])
        let staged = try LegacyImporter.stageProfiles(scan: scan, options: .init(), profilesDirectory: paths.profilesDirectory) { _ in }
        _ = try repo.importLegacy(scan, options: .init(), chromeVersion: "142.0.0.0")
        // 模拟写库后、挪目录前中断：什么都不挪
        #expect(!FileManager.default.fileExists(atPath: paths.profilesDirectory.appendingPathComponent("b-old").path))
        let messages = LegacyImporter.recoverInterruptedImports(profilesDirectory: paths.profilesDirectory, knownIDs: Set(try repo.browsers().map(\.id)))
        #expect(messages.count == 2)
        #expect(FileManager.default.fileExists(atPath: paths.profilesDirectory.appendingPathComponent("b-old/Default/Cookies").path))
        #expect(!FileManager.default.fileExists(atPath: staged.staging.path))
    }

    @Test func 写库前中断的暂存数据在启动时清理() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: [])
        let staged = try LegacyImporter.stageProfiles(scan: scan, options: .init(), profilesDirectory: paths.profilesDirectory) { _ in }
        _ = LegacyImporter.recoverInterruptedImports(profilesDirectory: paths.profilesDirectory, knownIDs: [])
        #expect(!FileManager.default.fileExists(atPath: staged.staging.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.profilesDirectory.path).isEmpty)
    }

    @Test func 已有同名目录时不替换_导入副本另存() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let stale = paths.profilesDirectory.appendingPathComponent("b-old")
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try Data("in-use".utf8).write(to: stale.appendingPathComponent("marker"))
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: [])
        let staged = try LegacyImporter.stageProfiles(scan: scan, options: .init(), profilesDirectory: paths.profilesDirectory) { _ in }
        let result = LegacyImporter.commitStagedProfiles(staging: staged.staging, ids: staged.ids, inserted: staged.ids.union(["b-bad"]), profilesDirectory: paths.profilesDirectory, now: Date(timeIntervalSince1970: 100))
        #expect(result.unmerged == [".unmerged-b-old-100"])
        #expect(result.withoutData == ["b-bad"])
        #expect(try String(contentsOf: stale.appendingPathComponent("marker"), encoding: .utf8) == "in-use")
        #expect(FileManager.default.fileExists(atPath: paths.profilesDirectory.appendingPathComponent(".unmerged-b-old-100/Default/Cookies").path))
        #expect(FileManager.default.fileExists(atPath: paths.profilesDirectory.appendingPathComponent("b-new/Default/Cookies").path))
    }

    @Test func 旧版浏览器还开着时扫描能发现() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("fake-chrome")
        try "#!/bin/sh\ntrap 'exit 0' TERM\nwhile :; do sleep 0.1; done\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let spawned = try ChildProcess.spawn(
            executable: script, arguments: ["--user-data-dir=\(legacy.appendingPathComponent("profiles/b-new").path)"],
            environment: [:], logURL: root.appendingPathComponent("fake.log")
        ) { _ in }
        defer { kill(spawned.pid, SIGKILL) }
        Thread.sleep(forTimeInterval: 0.3)
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: [])
        #expect(scan.runningLegacyProfiles == ["b-new"])
    }

    @Test func 重复导入孤立目录不覆盖正在用的数据() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try BrowserRepository.open(at: paths.databaseURL)
        _ = try runImport(repo, orphans: true)
        // 新版里继续使用后数据变了
        let used = paths.profilesDirectory.appendingPathComponent("orphan-1/Default/Cookies")
        try Data("newer".utf8).write(to: used)
        let again = try runImport(repo, existing: Set(try repo.browsers().map(\.id)), orphans: true)
        #expect(again.importedOrphans == 0)
        #expect(try String(contentsOf: used, encoding: .utf8) == "newer")
        let backups = try FileManager.default.contentsOfDirectory(atPath: paths.profilesDirectory.path).filter { $0.hasPrefix(".replaced-") }
        #expect(backups.isEmpty)
    }

    @Test func 正式目录已存在时导入副本改名保留不覆盖() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = try BrowserRepository.open(at: paths.databaseURL)
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: [])
        _ = try LegacyImporter.stageProfiles(scan: scan, options: .init(), profilesDirectory: paths.profilesDirectory) { _ in }
        _ = try repo.importLegacy(scan, options: .init(), chromeVersion: "142.0.0.0")
        // 中断后、重启前用户已经启动过 b-old（建了空目录）
        let live = paths.profilesDirectory.appendingPathComponent("b-old")
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        let messages = LegacyImporter.recoverInterruptedImports(profilesDirectory: paths.profilesDirectory, knownIDs: Set(try repo.browsers().map(\.id)), now: Date(timeIntervalSince1970: 7))
        #expect(messages.contains { $0.contains("未合并") })
        #expect(FileManager.default.fileExists(atPath: paths.profilesDirectory.appendingPathComponent(".unmerged-b-old-7/Default/Cookies").path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: live.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.profilesDirectory.path).filter { $0.hasPrefix(".import-") }.isEmpty)
    }

    @Test func 写库时被跳过的暂存不挪到正式位置() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let scan = try LegacyImporter.scan(legacyDirectory: legacy, currentPaths: paths, existingBrowserIDs: [])
        let staged = try LegacyImporter.stageProfiles(scan: scan, options: .init(), profilesDirectory: paths.profilesDirectory) { _ in }
        let result = LegacyImporter.commitStagedProfiles(staging: staged.staging, ids: staged.ids, inserted: ["b-old"], profilesDirectory: paths.profilesDirectory)
        #expect(result.moved == 1)
        #expect(!FileManager.default.fileExists(atPath: paths.profilesDirectory.appendingPathComponent("b-new").path))
        #expect(!FileManager.default.fileExists(atPath: staged.staging.path))
    }

    @Test func 同一数据目录只能被一个实例使用() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        // 同一进程内复用（重新打开窗口不被自己挡住）
        let first = try DataDirectoryLock.acquire(paths.dataDirectory)
        #expect(try DataDirectoryLock.acquire(paths.dataDirectory) === first)
        // 另一个进程拿不到：用子进程尝试加锁
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        probe.arguments = ["-I", "-c", "import fcntl,sys; f=open(sys.argv[1],'a'); fcntl.flock(f, fcntl.LOCK_EX|fcntl.LOCK_NB)", paths.dataDirectory.appendingPathComponent(".bw-use.lock").path]
        probe.standardError = FileHandle.nullDevice
        try probe.run()
        probe.waitUntilExit()
        #expect(probe.terminationStatus != 0)
    }
}

@Suite struct LegacyFieldParsingTests {
    @Test func 指纹缺字段时只补这几项() throws {
        let json = #"{"userAgent":"UA-1","platform":"Win32","screenWidth":null,"screenHeight":1080,"hardwareConcurrency":8,"deviceMemory":8,"webglVendor":"V","webglRenderer":"R","timezone":"Asia/Tokyo","timezoneOffset":-540,"devicePixelRatio":1,"maxTouchPoints":null,"doNotTrack":null,"canvasNoiseSeed":42,"audioNoiseSeed":7,"webrtcPolicy":"public_only","connectionType":"wifi","connectionDownlink":10,"connectionRtt":50,"mediaDevices":{"audioinput":1,"videoinput":null,"audiooutput":1},"fonts":["Arial"]}"#
        let (fp, replaced) = LegacyImporter.decodeLegacyFingerprint(json)
        let f = try #require(fp)
        #expect(f.userAgent == "UA-1")
        #expect(f.platform == "Win32")
        #expect(f.canvasNoiseSeed == 42)
        #expect(f.timezone == "Asia/Tokyo")
        #expect(f.screenHeight == 1080)
        #expect(f.mediaDevices.audioinput == 1)
        #expect(replaced.contains("screenWidth"))
        #expect(replaced.contains("maxTouchPoints"))
        #expect(!replaced.contains("userAgent"))
        #expect(LegacyImporter.decodeLegacyFingerprint("{bad").fingerprint == nil)
        // 可空字段：旧版为 null 时保留为空，不当作缺失
        #expect(f.doNotTrack == nil)
        #expect(!replaced.contains("doNotTrack"))
        // 可空字段缺失按空值处理
        let missing = json.replacingOccurrences(of: #""audioNoiseSeed":7,"#, with: "")
        #expect(LegacyImporter.decodeLegacyFingerprint(missing).fingerprint?.audioNoiseSeed == nil)
        let withDNT = json.replacingOccurrences(of: #""doNotTrack":null"#, with: #""doNotTrack":"1""#).replacingOccurrences(of: #""canvasNoiseSeed":42"#, with: #""canvasNoiseSeed":null"#)
        let g = try #require(LegacyImporter.decodeLegacyFingerprint(withDNT).fingerprint)
        #expect(g.doNotTrack == "1")
        #expect(g.canvasNoiseSeed == nil)
    }

    @Test func 语言规整() {
        #expect(LegacyImporter.normalizedLanguage(" zh_CN ") == "zh-CN")
        #expect(LegacyImporter.normalizedLanguage("") == nil)
        #expect(BrowserRepository.normalizedLanguageForImport("bad lang!") == BrowserDraft.defaultLanguage)
    }

    @Test func 不规范代理按原值保留() {
        #expect(LegacyImporter.parseLegacyProxy(#"{"host":"1.2.3.4","port":" 8080 "}"#)?.port == 8080)
        let odd = #"{"host":"bad host","port":8080,"username":"u","password":"p"}"#
        #expect(LegacyImporter.parseLegacyProxy(odd) == nil)
        #expect(LegacyImporter.parseLegacyProxy(odd, strict: false)?.host == "bad host")
        #expect(LegacyImporter.parseLegacyProxy(#"{"port":8080}"#, strict: false) == nil)
    }
}
