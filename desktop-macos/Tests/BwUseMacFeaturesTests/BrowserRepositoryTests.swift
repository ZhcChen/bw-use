import Foundation
import Testing
@testable import BwUseMacFeatures

@Suite struct BrowserRepositoryTests {
    private func makeRepository(now: Date = Date(timeIntervalSince1970: 1_800_000_000)) throws -> BrowserRepository {
        var counter = 0
        return try BrowserRepository(database: .inMemory(), now: { now }, makeID: {
            counter += 1
            return "id-\(counter)"
        })
    }

    @Test func 迁移后版本号正确且可重复执行() throws {
        let db = try SQLiteDatabase.inMemory()
        _ = try BrowserRepository(database: db)
        #expect(try db.userVersion() == BrowserSchema.migrations.count)
        _ = try BrowserRepository(database: db)
        #expect(try db.userVersion() == BrowserSchema.migrations.count)
    }

    @Test func 拒绝高于当前支持的数据库版本() throws {
        let db = try SQLiteDatabase.inMemory()
        try db.setUserVersion(BrowserSchema.migrations.count + 1)
        #expect(throws: BrowserLibraryError.unsupportedSchemaVersion(found: BrowserSchema.migrations.count + 1, supported: BrowserSchema.migrations.count)) {
            try BrowserRepository(database: db)
        }
    }

    @Test func 新建分组按顺序取色并排序() throws {
        let repo = try makeRepository()
        let a = try repo.createGroup(name: "  电商店铺 ")
        let b = try repo.createGroup(name: "社媒运营")
        #expect(a.name == "电商店铺")
        #expect(a.colorHex == BrowserGroup.palette[0])
        #expect(b.colorHex == BrowserGroup.palette[1])
        #expect(try repo.groups().map(\.name) == ["电商店铺", "社媒运营"])
    }

    @Test func 分组名不能为空也不能重复() throws {
        let repo = try makeRepository()
        try repo.createGroup(name: "Ads")
        #expect(throws: BrowserLibraryError.emptyName) { try repo.createGroup(name: "   ") }
        #expect(throws: BrowserLibraryError.duplicateGroupName("ads")) { try repo.createGroup(name: "ads") }
        #expect(throws: BrowserLibraryError.nameTooLong(limit: 64)) { try repo.createGroup(name: String(repeating: "长", count: 65)) }
    }

    @Test func 重命名分组() throws {
        let repo = try makeRepository()
        let a = try repo.createGroup(name: "A")
        try repo.createGroup(name: "B")
        try repo.renameGroup(id: a.id, to: "a")
        #expect(try repo.groups().first?.name == "a")
        #expect(throws: BrowserLibraryError.duplicateGroupName("B")) { try repo.renameGroup(id: a.id, to: "B") }
        #expect(throws: BrowserLibraryError.groupNotFound) { try repo.renameGroup(id: "missing", to: "C") }
    }

    @Test func 删除分组后浏览器变为未分组() throws {
        let repo = try makeRepository()
        let group = try repo.createGroup(name: "测试环境")
        let browser = try repo.createBrowser(BrowserDraft(name: "回归测试", groupID: group.id))
        try repo.deleteGroup(id: group.id)
        #expect(try repo.groups().isEmpty)
        #expect(try repo.browsers().first { $0.id == browser.id }?.groupID == nil)
        #expect(throws: BrowserLibraryError.groupNotFound) { try repo.deleteGroup(id: group.id) }
    }

    @Test func 新建浏览器分配编号且删除后不复用() throws {
        let repo = try makeRepository()
        let first = try repo.createBrowser(BrowserDraft(name: " 店铺主号 ", note: "  主店铺后台 ", os: .windows))
        let second = try repo.createBrowser(BrowserDraft(name: "店铺备用"))
        #expect(first.serial == 1001)
        #expect(second.serial == 1002)
        #expect(first.name == "店铺主号")
        #expect(first.note == "主店铺后台")
        try repo.deleteBrowsers(ids: [second.id])
        let third = try repo.createBrowser(BrowserDraft(name: "第三个"))
        #expect(third.serial == 1003)
        let stored = try repo.browsers().first { $0.id == first.id }
        #expect(stored?.os == .windows)
        #expect(stored?.lastOpenedAt == nil)
    }

    @Test func 新建浏览器校验名称与分组() throws {
        let repo = try makeRepository()
        #expect(throws: BrowserLibraryError.emptyName) { try repo.createBrowser(BrowserDraft(name: "\n ")) }
        #expect(throws: BrowserLibraryError.groupNotFound) { try repo.createBrowser(BrowserDraft(name: "x", groupID: "missing")) }
        #expect(try repo.browsers().isEmpty)
    }

    @Test func 批量移动与删除() throws {
        let repo = try makeRepository()
        let group = try repo.createGroup(name: "邮箱账号")
        let a = try repo.createBrowser(BrowserDraft(name: "A"))
        let b = try repo.createBrowser(BrowserDraft(name: "B"))
        let c = try repo.createBrowser(BrowserDraft(name: "C"))
        try repo.moveBrowsers(ids: [a.id, b.id], toGroup: group.id)
        var byID = Dictionary(uniqueKeysWithValues: try repo.browsers().map { ($0.id, $0) })
        #expect(byID[a.id]?.groupID == group.id)
        #expect(byID[b.id]?.groupID == group.id)
        #expect(byID[c.id]?.groupID == nil)
        try repo.moveBrowsers(ids: [a.id], toGroup: nil)
        byID = Dictionary(uniqueKeysWithValues: try repo.browsers().map { ($0.id, $0) })
        #expect(byID[a.id]?.groupID == nil)
        #expect(throws: BrowserLibraryError.groupNotFound) { try repo.moveBrowsers(ids: [c.id], toGroup: "missing") }
        try repo.deleteBrowsers(ids: [a.id, c.id])
        #expect(try repo.browsers().map(\.id) == [b.id])
    }

    @Test func 数据写入文件并在重新打开后保留() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bw-use-repo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("bw-use.sqlite")
        do {
            let repo = try BrowserRepository.open(at: url)
            let group = try repo.createGroup(name: "广告投放")
            try repo.createBrowser(BrowserDraft(name: "FB 广告 01", groupID: group.id))
        }
        let reopened = try BrowserRepository.open(at: url)
        #expect(try reopened.groups().map(\.name) == ["广告投放"])
        #expect(try reopened.browsers().map(\.name) == ["FB 广告 01"])
        #expect(try reopened.createBrowser(BrowserDraft(name: "FB 广告 02")).serial == 1002)
    }

    @Test func 从v1升级后已有浏览器语言为默认值且没有指纹() throws {
        let db = try SQLiteDatabase.inMemory()
        try db.transaction {
            try db.execute(BrowserSchema.migrations[0])
            try db.setUserVersion(1)
        }
        try db.run("INSERT INTO browsers (id, serial, name, note, os, created_at) VALUES ('old', 1001, '旧浏览器', '', 'win', 0)")
        let repo = try BrowserRepository(database: db)
        let browser = try #require(try repo.browsers().first)
        #expect(browser.language == "zh-CN")
        #expect(browser.fingerprint == nil)
        #expect(browser.os == .windows)
    }

    @Test func 保存并读回指纹() throws {
        let repo = try makeRepository()
        var rng = SeededRandom(seed: 5)
        let fp = FingerprintGenerator.generate(os: .linux, chromeVersion: "142.0.0.0", using: &rng)
        let created = try repo.createBrowser(BrowserDraft(name: "Linux 测试", os: .linux, language: " en-US ", fingerprint: fp))
        let stored = try #require(try repo.browsers().first { $0.id == created.id })
        #expect(stored.fingerprint == fp)
        #expect(stored.language == "en-US")
    }

    @Test func 编辑浏览器保留编号与创建时间() throws {
        let repo = try makeRepository()
        let group = try repo.createGroup(name: "社媒")
        let created = try repo.createBrowser(BrowserDraft(name: "原名"))
        var rng = SeededRandom(seed: 9)
        var draft = BrowserDraft(created)
        draft.name = " 新名 "
        draft.groupID = group.id
        draft.note = "已改"
        draft.os = .windows
        draft.language = "ja-JP"
        draft.fingerprint = FingerprintGenerator.generate(os: .windows, chromeVersion: "142.0.0.0", using: &rng)
        try repo.updateBrowser(id: created.id, with: draft)
        let stored = try #require(try repo.browsers().first)
        #expect(stored.serial == created.serial)
        #expect(stored.createdAt == created.createdAt)
        #expect(BrowserDraft(stored) == BrowserDraft(name: "新名", groupID: group.id, note: "已改", os: .windows, language: "ja-JP", fingerprint: draft.fingerprint))
        #expect(throws: BrowserLibraryError.browserNotFound) { try repo.updateBrowser(id: "missing", with: draft) }
        draft.groupID = "missing"
        #expect(throws: BrowserLibraryError.groupNotFound) { try repo.updateBrowser(id: created.id, with: draft) }
    }

    @Test func 拒绝不合法的指纹与语言() throws {
        let repo = try makeRepository()
        var rng = SeededRandom(seed: 3)
        var fp = FingerprintGenerator.generate(os: .macOS, chromeVersion: "142.0.0.0", using: &rng)
        fp.screenWidth = 10
        #expect(throws: BrowserLibraryError.invalidFingerprint(FingerprintIssue.invalidScreen.message)) {
            try repo.createBrowser(BrowserDraft(name: "x", fingerprint: fp))
        }
        #expect(throws: BrowserLibraryError.invalidFingerprint(FingerprintIssue.invalidLanguage("中文").message)) {
            try repo.createBrowser(BrowserDraft(name: "x", language: "中文"))
        }
        #expect(try repo.browsers().isEmpty)
    }

    @Test func 指纹JSON损坏时当作没有指纹() throws {
        let db = try SQLiteDatabase.inMemory()
        let repo = try BrowserRepository(database: db)
        let created = try repo.createBrowser(BrowserDraft(name: "坏数据"))
        try db.run("UPDATE browsers SET fingerprint = '{broken' WHERE id = ?", [.text(created.id)])
        #expect(try repo.browsers().first?.fingerprint == nil)
    }
}
