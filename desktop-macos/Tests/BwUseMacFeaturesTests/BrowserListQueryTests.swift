import Foundation
import Testing
@testable import BwUseMacFeatures

@Suite struct BrowserListQueryTests {
    private func browser(_ name: String, serial: Int, group: String? = nil, note: String = "") -> BrowserProfile {
        BrowserProfile(id: "b\(serial)", serial: serial, name: name, groupID: group, note: note, os: .macOS, createdAt: .distantPast, lastOpenedAt: nil)
    }

    private var sample: [BrowserProfile] {
        [
            browser("店铺主号", serial: 1001, group: "shop", note: "主店铺后台"),
            browser("Gmail 01", serial: 1002, group: "mail"),
            browser("Gmail 02", serial: 1003, group: "mail", note: "Café 备用"),
            browser("临时调研", serial: 1004),
        ]
    }

    @Test func 按范围过滤() {
        #expect(BrowserListQuery(scope: .allBrowsers).apply(to: sample).count == 4)
        #expect(BrowserListQuery(scope: .group("mail")).apply(to: sample).map(\.serial) == [1003, 1002])
        #expect(BrowserListQuery(scope: .ungrouped).apply(to: sample).map(\.serial) == [1004])
    }

    @Test func 搜索名称备注编号且忽略大小写与变音符号() {
        #expect(BrowserListQuery(searchText: "gmail").apply(to: sample).count == 2)
        #expect(BrowserListQuery(searchText: "后台").apply(to: sample).map(\.serial) == [1001])
        #expect(BrowserListQuery(searchText: "cafe").apply(to: sample).map(\.serial) == [1003])
        #expect(BrowserListQuery(searchText: "#1004").apply(to: sample).map(\.serial) == [1004])
        #expect(BrowserListQuery(searchText: " 1001 ").apply(to: sample).map(\.serial) == [1001])
        #expect(BrowserListQuery(searchText: "   ").apply(to: sample).count == 4)
    }

    @Test func 范围与搜索同时生效() {
        #expect(BrowserListQuery(scope: .group("mail"), searchText: "备用").apply(to: sample).map(\.serial) == [1003])
        #expect(BrowserListQuery(scope: .group("shop"), searchText: "gmail").apply(to: sample).isEmpty)
    }

    @Test func 空状态区分首次启动空分组与无搜索结果() {
        let all = sample
        #expect(BrowserListQuery().emptyState(all: [], results: []) == .noBrowsers)
        #expect(BrowserListQuery(scope: .group("ads")).emptyState(all: all, results: []) == .emptyScope)
        #expect(BrowserListQuery(searchText: " zzz ").emptyState(all: all, results: []) == .noSearchResults(query: "zzz"))
        #expect(BrowserListQuery().emptyState(all: all, results: all) == nil)
    }

    @Test func 运行中切换与系统筛选() {
        var list = sample
        list[1].os = .windows
        list[3].os = .linux
        #expect(BrowserListQuery(tab: .running).apply(to: list).isEmpty)
        #expect(BrowserListQuery(tab: .running, runningIDs: ["b1002"]).apply(to: list).map(\.serial) == [1002])
        #expect(BrowserListQuery(os: .windows).apply(to: list).map(\.serial) == [1002])
        #expect(BrowserListQuery(scope: .group("mail"), os: .linux).apply(to: list).isEmpty)
        #expect(BrowserListQuery(scope: .group("mail"), tab: .running).inScope(list).count == 2)
    }

    @Test func 排序() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var list = sample.enumerated().map { index, b in
            BrowserProfile(
                id: b.id, serial: b.serial, name: b.name, groupID: b.groupID, note: b.note, os: b.os,
                createdAt: base.addingTimeInterval(Double(index) * 60), lastOpenedAt: nil
            )
        }
        list[0].lastOpenedAt = base
        list[2].lastOpenedAt = base.addingTimeInterval(100)
        #expect(BrowserListQuery().apply(to: list).map(\.serial) == [1004, 1003, 1002, 1001])
        #expect(BrowserListQuery(sort: .oldestFirst).apply(to: list).map(\.serial) == [1001, 1002, 1003, 1004])
        // 中文名的先后取决于系统语言，这里只用拉丁字母验证自然排序（数字按大小、忽略大小写）
        let named = [browser("shop 10", serial: 1), browser("Shop 2", serial: 2), browser("ads", serial: 3)]
        #expect(BrowserListQuery(sort: .name).apply(to: named).map(\.name) == ["ads", "Shop 2", "shop 10"])
        #expect(BrowserListQuery(sort: .recentlyOpened).apply(to: list).map(\.serial) == [1003, 1001, 1004, 1002])
    }

    @Test func 运行中与筛选的空状态() {
        let all = sample
        #expect(BrowserListQuery(tab: .running).emptyState(all: all, results: []) == .noRunning)
        #expect(BrowserListQuery(os: .linux).emptyState(all: all, results: []) == .noSearchResults(query: ""))
        #expect(BrowserListQuery(searchText: "x", tab: .running).emptyState(all: all, results: []) == .noSearchResults(query: "x"))
    }

    @Test func 分组计数() {
        let counts = BrowserGroupCounts(sample)
        #expect(counts.total == 4)
        #expect(counts.ungrouped == 1)
        #expect(counts.count(for: "mail") == 2)
        #expect(counts.count(for: "none") == 0)
    }

    @Test func 解析十六进制颜色() {
        let color = RGBColor(hex: "#ff9f0a")
        #expect(color?.red == 1)
        #expect(color?.blue == Double(0x0a) / 255)
        #expect(RGBColor(hex: "30d158") != nil)
        #expect(RGBColor(hex: "#fff") == nil)
        #expect(RGBColor(hex: "#gggggg") == nil)
    }
}
