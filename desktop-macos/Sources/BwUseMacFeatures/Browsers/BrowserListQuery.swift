import Foundation

/// 侧边栏里浏览器列表的范围。
public enum SidebarItem: Hashable, Sendable {
    case allBrowsers
    case ungrouped
    case group(String)
    /// 工具与应用页面（不是浏览器范围）。
    case proxies
    case settings

    public var isBrowserScope: Bool {
        switch self {
        case .allBrowsers, .ungrouped, .group: true
        case .proxies, .settings: false
        }
    }
}

/// 列表顶栏的「全部 / 运行中」切换。
public enum BrowserListTab: Hashable, Sendable {
    case all
    case running
}

/// 列表排序方式。
public enum BrowserSortOrder: String, CaseIterable, Identifiable, Sendable {
    case newestFirst
    case oldestFirst
    case name
    case recentlyOpened

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .newestFirst: "创建时间：新到旧"
        case .oldestFirst: "创建时间：旧到新"
        case .name: "名称"
        case .recentlyOpened: "最近打开"
        }
    }
}

/// 列表为空时该显示哪种提示。
public enum BrowserListEmptyState: Equatable, Sendable {
    /// 库里一个浏览器都没有（首次启动）。
    case noBrowsers
    /// 当前分组里没有浏览器。
    case emptyScope
    /// 当前范围内没有运行中的浏览器。
    case noRunning
    /// 搜索或筛选没有结果。
    case noSearchResults(query: String)
}

/// 浏览器列表的范围、搜索、筛选与排序（纯逻辑，界面只负责展示）。
public struct BrowserListQuery: Equatable, Sendable {
    public var scope: SidebarItem
    public var searchText: String
    public var tab: BrowserListTab
    /// nil 表示不按系统筛选。
    public var os: BrowserOS?
    public var sort: BrowserSortOrder
    /// 正在运行的浏览器；启动功能上线前始终为空。
    public var runningIDs: Set<String>

    public init(
        scope: SidebarItem = .allBrowsers, searchText: String = "", tab: BrowserListTab = .all,
        os: BrowserOS? = nil, sort: BrowserSortOrder = .newestFirst, runningIDs: Set<String> = []
    ) {
        self.scope = scope
        self.searchText = searchText
        self.tab = tab
        self.os = os
        self.sort = sort
        self.runningIDs = runningIDs
    }

    public var trimmedSearch: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    public func contains(_ browser: BrowserProfile) -> Bool {
        switch scope {
        case .allBrowsers, .proxies, .settings: true
        case .ungrouped: browser.groupID == nil
        case .group(let id): browser.groupID == id
        }
    }

    /// 匹配名称、备注与编号（`1001` 或 `#1001`），忽略大小写与变音符号。
    public func matchesSearch(_ browser: BrowserProfile) -> Bool {
        let needle = trimmedSearch
        guard !needle.isEmpty else { return true }
        return [browser.name, browser.note, "#\(browser.serial)"].contains {
            $0.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    public func matchesFilters(_ browser: BrowserProfile) -> Bool {
        if tab == .running, !runningIDs.contains(browser.id) { return false }
        if let os, browser.os != os { return false }
        return true
    }

    /// 当前范围内的浏览器（不含搜索、筛选），用于「全部 / 运行中」的数量。
    public func inScope(_ browsers: [BrowserProfile]) -> [BrowserProfile] {
        browsers.filter(contains)
    }

    public func apply(to browsers: [BrowserProfile]) -> [BrowserProfile] {
        sorted(browsers.filter { contains($0) && matchesFilters($0) && matchesSearch($0) })
    }

    public func sorted(_ browsers: [BrowserProfile]) -> [BrowserProfile] {
        browsers.sorted { a, b in
            switch sort {
            case .newestFirst:
                a.createdAt != b.createdAt ? a.createdAt > b.createdAt : a.serial > b.serial
            case .oldestFirst:
                a.createdAt != b.createdAt ? a.createdAt < b.createdAt : a.serial < b.serial
            case .name:
                switch a.name.localizedStandardCompare(b.name) {
                case .orderedAscending: true
                case .orderedDescending: false
                case .orderedSame: a.serial < b.serial
                }
            case .recentlyOpened:
                // 从未打开的排在最后
                switch (a.lastOpenedAt, b.lastOpenedAt) {
                case let (x?, y?) where x != y: x > y
                case (.some, nil): true
                case (nil, .some): false
                default: a.serial > b.serial
                }
            }
        }
    }

    /// `results` 为过滤后的结果；不为空时返回 nil。
    public func emptyState(all browsers: [BrowserProfile], results: [BrowserProfile]) -> BrowserListEmptyState? {
        guard results.isEmpty else { return nil }
        if browsers.isEmpty { return .noBrowsers }
        if !trimmedSearch.isEmpty { return .noSearchResults(query: trimmedSearch) }
        if tab == .running { return .noRunning }
        if os != nil { return .noSearchResults(query: "") }
        return .emptyScope
    }
}

/// 侧边栏各分组的浏览器数量。
public struct BrowserGroupCounts: Equatable, Sendable {
    public private(set) var total = 0
    public private(set) var ungrouped = 0
    private var byGroup: [String: Int] = [:]

    public init(_ browsers: [BrowserProfile]) {
        total = browsers.count
        for browser in browsers {
            if let id = browser.groupID { byGroup[id, default: 0] += 1 } else { ungrouped += 1 }
        }
    }

    public func count(for groupID: String) -> Int { byGroup[groupID] ?? 0 }
}
