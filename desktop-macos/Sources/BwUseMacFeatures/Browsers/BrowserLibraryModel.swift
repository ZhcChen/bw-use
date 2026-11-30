import Foundation

/// 浏览器库的界面状态：持有仓储，把增删改的结果同步给侧边栏与列表。
@MainActor
public final class BrowserLibraryModel: ObservableObject {
    @Published public private(set) var groups: [BrowserGroup] = []
    @Published public private(set) var browsers: [BrowserProfile] = []
    @Published public var sidebarSelection: SidebarItem? = .allBrowsers {
        didSet { if oldValue != sidebarSelection { tableSelection = [] } }
    }
    @Published public var searchText = ""
    @Published public var listTab: BrowserListTab = .all
    @Published public var osFilter: BrowserOS?
    @Published public var sortOrder: BrowserSortOrder = .newestFirst
    /// 正在运行的浏览器（由 `runtime` 扫描进程得出）。
    @Published public private(set) var runningIDs: Set<String> = []
    /// 启动中、运行中、停止中的浏览器状态。
    @Published public private(set) var runStates: [String: BrowserRunState] = [:]
    /// 正在检测出口 IP 的浏览器（启动前检测或手动检测）。
    @Published public private(set) var checkingIDs: Set<String> = []
    /// 出口检测服务（测试时替换）。
    var exitChecker: @Sendable (ProxyConfig?) async throws -> ExitCheck = { try await ProxyChecker.check(proxy: $0) }
    @Published public var tableSelection: Set<BrowserProfile.ID> = []
    @Published public var errorMessage: String?

    @Published public private(set) var savedProxies: [SavedProxy] = []

    public let paths: AppPaths
    /// 数据库打不开时的原因；不为 nil 时界面只显示错误页。
    public let startupError: String?
    private let repository: BrowserRepository?
    public let log: AppLog
    public private(set) var runtime: BrowserRuntime?

    public init(paths: AppPaths, chrome: ChromeInstallation = .resolve()) {
        self.paths = paths
        log = AppLog(directory: paths.logsDirectory)
        do {
            // 先确认没有越界到另一个版本（正式版 / 开发版）的数据，再创建目录
            try paths.validate()
            try paths.ensureDirectories()
            repository = try BrowserRepository.open(at: paths.databaseURL)
            startupError = nil
        } catch {
            repository = nil
            startupError = error.localizedDescription
        }
        reload()
        if repository != nil {
            let runtime = BrowserRuntime(paths: paths, chrome: chrome, log: log)
            runtime.onChange = { [weak self] in self?.syncRunStates() }
            runtime.onError = { [weak self] in self?.errorMessage = $0 }
            self.runtime = runtime
            AppTermination.register(runtime)
            runtime.startMonitoring()
        }
    }

    private func syncRunStates() {
        guard let runtime else { return }
        runStates = runtime.states
        runningIDs = runtime.runningIDs
    }

    // MARK: 启动与停止

    public func runState(of id: String) -> BrowserRunState? { runStates[id] }

    /// 启动浏览器；多个时依次启动，单个失败不影响其余，最后汇总提示。
    public func launch(_ ids: Set<BrowserProfile.ID>) async {
        guard let runtime else { return }
        var failures: [String] = []
        for original in browsers where ids.contains(original.id) && runStates[original.id] == nil && !checkingIDs.contains(original.id) {
            var browser = original
            do {
                // 启动前检测出口：代理不通就不启动（避免直连暴露真实 IP）；开了跟随的按出口 IP 改写语言、时区
                if browser.needsExitCheck {
                    browser = try await prepareExit(browser)
                }
                // 早期创建、还没有指纹的浏览器：按其系统补生成一套并保存，再启动
                if browser.fingerprint == nil {
                    let draft = draftForEditing(browser)
                    try requireRepository().updateBrowser(id: browser.id, with: draft)
                    browser.fingerprint = draft.fingerprint
                    browser.language = draft.language
                }
                try await runtime.launch(browser)
                try? repository?.markOpened(id: browser.id)
            } catch {
                failures.append(ids.count > 1 ? "「\(browser.name)」：\(error.localizedDescription)" : error.localizedDescription)
            }
        }
        reload()
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
    }

    public func stop(_ ids: Set<BrowserProfile.ID>) async {
        await runtime?.stop(ids)
    }

    // MARK: 出口检测

    /// 启动前检测，返回按跟随设置改写后的浏览器；代理不可用时抛错。
    private func prepareExit(_ browser: BrowserProfile) async throws -> BrowserProfile {
        var result = browser
        checkingIDs.insert(browser.id)
        defer { checkingIDs.remove(browser.id) }
        do {
            let check = try await exitChecker(browser.proxy)
            try? repository?.recordExit(id: browser.id, .ok(check))
            var language: String?
            var fingerprint: Fingerprint?
            if browser.followProxyLanguage, !check.countryCode.isEmpty {
                language = check.suggestedLanguage
                result.language = check.suggestedLanguage
            }
            if browser.followProxyTimezone, !check.timezone.isEmpty, var fp = result.fingerprint {
                fp.follow(timezone: check.timezone)
                fingerprint = fp
                result.fingerprint = fp
            }
            if language != nil || fingerprint != nil {
                try repository?.applyFollow(id: browser.id, language: language, fingerprint: fingerprint)
                log.write(.info, "proxy", "已按出口 IP 设置语言 / 时区", "id=\(browser.id) ip=\(check.ip) lang=\(result.language) tz=\(result.fingerprint?.timezone ?? "")")
            }
            result.exit = .ok(check)
            return result
        } catch {
            try? repository?.recordExit(id: browser.id, .failed(message: error.localizedDescription, at: Date()))
            log.write(.warn, "proxy", "出口检测失败：\(error.localizedDescription)", "id=\(browser.id)")
            // 没有代理（只是跟随本机出口）时检测失败不阻止启动，沿用现有语言与时区
            guard browser.proxy == nil else { throw error }
            return result
        }
    }

    /// 手动检测出口 IP（可多选，并行执行）。
    public func checkExit(_ ids: Set<BrowserProfile.ID>) async {
        let targets = browsers.filter { ids.contains($0.id) && !checkingIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        checkingIDs.formUnion(targets.map(\.id))
        let checker = exitChecker
        let results = await withTaskGroup(of: (String, ExitStatus).self) { group in
            for browser in targets {
                let proxy = browser.proxy
                let id = browser.id
                group.addTask {
                    do { return (id, .ok(try await checker(proxy))) } catch {
                        return (id, .failed(message: error.localizedDescription, at: Date()))
                    }
                }
            }
            var collected: [(String, ExitStatus)] = []
            for await item in group { collected.append(item) }
            return collected
        }
        for (id, status) in results { try? repository?.recordExit(id: id, status) }
        checkingIDs.subtract(targets.map(\.id))
        reload()
    }

    /// 编辑页「测试」：检测尚未保存的代理配置。
    public func testProxy(_ proxy: ProxyConfig?) async throws -> ExitCheck {
        if let issue = proxy?.trimmed().validationIssue() { throw ProxyCheckError(message: issue) }
        return try await exitChecker(proxy?.trimmed())
    }

    // MARK: 派生数据

    public var query: BrowserListQuery {
        BrowserListQuery(
            scope: sidebarSelection ?? .allBrowsers, searchText: searchText, tab: listTab,
            os: osFilter, sort: sortOrder, runningIDs: runningIDs
        )
    }

    /// 当前范围内的浏览器数量与其中运行中的数量（顶栏「全部 / 运行中」）。
    public var scopeCounts: (all: Int, running: Int) {
        let inScope = query.inScope(browsers)
        return (inScope.count, inScope.filter { runningIDs.contains($0.id) }.count)
    }

    public var hasActiveFilters: Bool { osFilter != nil }

    public func clearFilters() {
        osFilter = nil
        listTab = .all
    }

    public var visibleBrowsers: [BrowserProfile] { query.apply(to: browsers) }

    public var emptyState: BrowserListEmptyState? {
        query.emptyState(all: browsers, results: visibleBrowsers)
    }

    public var counts: BrowserGroupCounts { BrowserGroupCounts(browsers) }

    public func group(id: String?) -> BrowserGroup? {
        guard let id else { return nil }
        return groups.first { $0.id == id }
    }

    public var scopeTitle: String {
        switch sidebarSelection ?? .allBrowsers {
        case .allBrowsers: "全部浏览器"
        case .ungrouped: "未分组"
        case .group(let id): group(id: id)?.name ?? "分组"
        }
    }

    /// 新建浏览器时默认放进当前选中的分组。
    public var defaultGroupIDForNewBrowser: String? {
        if case .group(let id) = sidebarSelection { return id }
        return nil
    }

    // MARK: 操作

    public func reload() {
        guard let repository else { return }
        do {
            groups = try repository.groups()
            browsers = try repository.browsers()
            savedProxies = try repository.savedProxies()
            let existing = Set(browsers.map(\.id))
            tableSelection.formIntersection(existing)
            if case .group(let id) = sidebarSelection, !groups.contains(where: { $0.id == id }) {
                sidebarSelection = .allBrowsers
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 执行操作，出错时弹出提示（用于菜单、按钮这类没有表单可以显示错误的入口）。
    public func attempt(_ body: () throws -> Void) {
        do { try body() } catch { errorMessage = error.localizedDescription }
    }

    /// 新建后选中新浏览器；如果当前范围或搜索看不到它，先切换到能看到的位置。
    public func createBrowser(_ draft: BrowserDraft) throws {
        let browser = try requireRepository().createBrowser(draft)
        reload()
        if !query.contains(browser) { sidebarSelection = .allBrowsers }
        if !query.matchesSearch(browser) { searchText = "" }
        if !query.matchesFilters(browser) { clearFilters() }
        tableSelection = [browser.id]
    }

    // MARK: 新建与编辑

    /// 本机 Chrome 版本，用于生成 UA；没装 Chrome 时用内置版本号。
    public private(set) lazy var chromeVersion: String = ChromeLocator.version() ?? FingerprintGenerator.fallbackChromeVersion

    public func browser(id: String) -> BrowserProfile? {
        browsers.first { $0.id == id }
    }

    /// 新建页的初始内容：随机一套指纹，语言与时区相符，放进当前分组。
    public func draftForNewBrowser() -> BrowserDraft {
        var rng = SystemRandomNumberGenerator()
        let os = BrowserOS.macOS
        let fingerprint = FingerprintGenerator.generate(os: os, chromeVersion: chromeVersion, using: &rng)
        return BrowserDraft(
            groupID: defaultGroupIDForNewBrowser,
            os: os,
            language: FingerprintGenerator.language(forTimezone: fingerprint.timezone),
            fingerprint: fingerprint
        )
    }

    /// 编辑页的初始内容；早期创建、没有指纹的浏览器按其系统补生成一套。
    public func draftForEditing(_ browser: BrowserProfile) -> BrowserDraft {
        var draft = BrowserDraft(browser)
        if draft.fingerprint == nil {
            var rng = SystemRandomNumberGenerator()
            draft.fingerprint = FingerprintGenerator.generate(os: browser.os, chromeVersion: chromeVersion, using: &rng)
        }
        return draft
    }

    /// 「复制为新浏览器」：沿用配置，名称加「副本」，噪声种子重新生成，避免两个浏览器的 Canvas / Audio 指纹相同。
    public func draftForDuplicating(_ browser: BrowserProfile) -> BrowserDraft {
        var rng = SystemRandomNumberGenerator()
        return BrowserLibraryModel.duplicateDraft(of: draftForEditing(browser), using: &rng)
    }

    nonisolated static func duplicateDraft(of source: BrowserDraft, using rng: inout some RandomNumberGenerator) -> BrowserDraft {
        var draft = source
        draft.name = String("\(source.name) 副本".prefix(BrowserRepository.nameLimit))
        if var fingerprint = draft.fingerprint {
            if fingerprint.canvasNoiseSeed != nil { fingerprint.canvasNoiseSeed = FingerprintGenerator.randomSeed(using: &rng) }
            if fingerprint.audioNoiseSeed != nil { fingerprint.audioNoiseSeed = FingerprintGenerator.randomSeed(using: &rng) }
            draft.fingerprint = fingerprint
        }
        return draft
    }

    public func updateBrowser(id: String, with draft: BrowserDraft) throws {
        try requireRepository().updateBrowser(id: id, with: draft)
        reload()
        if let browser = browser(id: id), !query.contains(browser) { sidebarSelection = .allBrowsers }
        if let browser = browser(id: id), !query.matchesSearch(browser) { searchText = "" }
        if let browser = browser(id: id), !query.matchesFilters(browser) { clearFilters() }
        tableSelection = [id]
    }

    @discardableResult
    public func createGroup(name: String) throws -> BrowserGroup {
        let group = try requireRepository().createGroup(name: name)
        reload()
        return group
    }

    public func renameGroup(id: String, to name: String) throws {
        try requireRepository().renameGroup(id: id, to: name)
        reload()
    }

    public func deleteGroup(id: String) throws {
        try requireRepository().deleteGroup(id: id)
        reload()
    }

    public func moveBrowsers(ids: Set<BrowserProfile.ID>, toGroup groupID: String?) throws {
        try requireRepository().moveBrowsers(ids: ids, toGroup: groupID)
        reload()
    }

    public func deleteBrowsers(ids: Set<BrowserProfile.ID>) throws {
        if !ids.isDisjoint(with: runStates.keys) { throw BrowserRuntimeError.alreadyRunning }
        try requireRepository().deleteBrowsers(ids: ids)
        reload()
    }

    // MARK: 从旧版导入

    /// 只读扫描旧版数据目录（后台执行）。
    public func scanLegacy(at directory: URL) async throws -> LegacyScan {
        let paths = paths
        let existing = Set(browsers.map(\.id))
        return try await Task.detached(priority: .userInitiated) {
            try LegacyImporter.scan(legacyDirectory: directory, currentPaths: paths, existingBrowserIDs: existing)
        }.value
    }

    /// 执行导入：后台克隆数据目录到暂存目录 → 主线程一个事务写库 → 挪到正式位置。任何一步失败都不留下半成品。
    public func runLegacyImport(
        _ scan: LegacyScan,
        options: LegacyImportOptions,
        progress: @escaping @MainActor (LegacyImportProgress) -> Void
    ) async throws -> LegacyImportReport {
        let repository = try requireRepository()
        let profiles = paths.profilesDirectory
        let staged = try await Task.detached(priority: .userInitiated) {
            try LegacyImporter.stageProfiles(scan: scan, options: options, profilesDirectory: profiles) { value in
                Task { @MainActor in progress(value) }
            }
        }.value
        progress(LegacyImportProgress(step: .writing, done: 0, total: 1, current: ""))
        let report: LegacyImportReport
        do {
            report = try repository.importLegacy(scan, options: options, chromeVersion: chromeVersion)
        } catch {
            try? FileManager.default.removeItem(at: staged.staging)
            throw error
        }
        progress(LegacyImportProgress(step: .finishing, done: 0, total: 1, current: ""))
        var result = report
        result.clonedProfiles = await Task.detached {
            LegacyImporter.commitStagedProfiles(staging: staged.staging, ids: staged.ids, profilesDirectory: profiles)
        }.value
        reload()
        sidebarSelection = .allBrowsers
        clearFilters()
        searchText = ""
        return result
    }

    func requireRepository() throws -> BrowserRepository {
        guard let repository else { throw SQLiteError(code: -1, message: startupError ?? "数据库未打开") }
        return repository
    }
}
