import Darwin
import Foundation

// 从旧版（B/S 网页版）导入浏览器、分组、代理库与浏览器数据目录。
//
// 安全约定（见仓库根 AGENTS.md「数据存放与旧数据导入」）：
// - 旧目录全程只读：数据库先复制到临时目录再读；浏览器数据目录用 APFS 克隆（clonefile）复制，不移动、不修改源文件；
// - 新库要么全部写入、要么不变：先把数据目录克隆到暂存目录，数据库在一个事务里写完后，才把暂存目录挪到正式位置；
// - 已经存在的浏览器（同 id）跳过，重复导入不会产生重复数据；
// - 代理密码与其他字段一起写入新库（与旧版相同，不使用钥匙串）；旧版日志不导入。

/// 旧版里的一个分组。
public struct LegacyGroup: Hashable, Sendable {
    public let id: String
    public let name: String
    public let createdAt: Date
}

/// 旧版里的一个浏览器。
public struct LegacyBrowser: Hashable, Sendable {
    public let id: String
    public let name: String
    public let groupID: String?
    public let language: String
    /// 旧版指纹 JSON，字段与新版 `Fingerprint` 一致；解析失败时为 nil。
    public let fingerprint: Fingerprint?
    public let proxy: ProxyConfig?
    public let disableCors: Bool
    public let createdAt: Date
}

/// 旧版代理库里的一条代理。
public struct LegacySavedProxy: Hashable, Sendable {
    public let id: String
    public let name: String
    public let proxy: ProxyConfig
    public let createdAt: Date
}

/// 扫描结果：导入前给用户确认的全部信息。
public struct LegacyScan: Sendable {
    public let sourceDirectory: URL
    public let groups: [LegacyGroup]
    public let browsers: [LegacyBrowser]
    public let savedProxies: [LegacySavedProxy]
    public let logCount: Int
    /// 数据目录在但数据库里没有记录的浏览器 id。
    public let orphanProfileIDs: [String]
    /// 有记录但没有数据目录的浏览器 id（导入后首次启动是全新的浏览器数据）。
    public let browsersWithoutProfile: [String]
    /// 新库里已经存在、会跳过的浏览器 id。
    public let alreadyImportedIDs: Set<String>
    /// 扫描时新库里已有的全部浏览器 id（孤立目录同样不能覆盖它们）。
    public let existingBrowserIDs: Set<String>
    /// 浏览器数据目录占用的空间（字节）。
    public let profilesBytes: Int64
    /// 旧版数据库最近一分钟内有写入，旧版可能还在运行。
    public let legacyLooksActive: Bool
    /// 正被 Chrome 使用的旧版数据目录（旧版浏览器还开着）。不为空时不能导入，否则克隆到的 Cookie 等可能不一致。
    public let runningLegacyProfiles: [String]
    public let warnings: [String]

    public var browsersToImport: [LegacyBrowser] { browsers.filter { !alreadyImportedIDs.contains($0.id) } }
    /// 可导入的孤立目录（新库里已有同 id 的不算）。
    public var importableOrphans: [String] { orphanProfileIDs.filter { !existingBrowserIDs.contains($0) } }
}

/// 用户在扫描结果页做的选择。
public struct LegacyImportOptions: Sendable {
    /// 没有记录的数据目录是否导入为「未命名浏览器」。
    public var importOrphans: Bool

    public init(importOrphans: Bool = false) {
        self.importOrphans = importOrphans
    }
}

/// 导入结果。
public struct LegacyImportReport: Sendable, Equatable {
    public var importedBrowsers = 0
    public var skippedBrowsers = 0
    public var importedGroups = 0
    public var mergedGroups = 0
    public var importedProxies = 0
    public var skippedProxies = 0
    public var clonedProfiles = 0
    public var importedOrphans = 0
    /// 这次实际写入的浏览器 id（只有它们的数据目录会从暂存挪到正式位置）。
    public var insertedIDs: Set<String> = []
    public var skippedOrphans = 0
    public var warnings: [String] = []
}

public enum LegacyImportError: LocalizedError, Equatable {
    case notLegacyDirectory(String)
    case insideCurrentData
    case unreadableDatabase(String)
    case legacyBrowsersRunning(Int)

    public var errorDescription: String? {
        switch self {
        case .notLegacyDirectory(let path): "\(path) 里没有旧版数据库 browsers.db，请选择旧版的 data 目录"
        case .insideCurrentData: "不能选择当前应用自己的数据目录"
        case .unreadableDatabase(let message): "无法读取旧版数据库：\(message)"
        case .legacyBrowsersRunning(let count): "旧版还有 \(count) 个浏览器开着，请先关闭（或停止旧版服务）再导入"
        }
    }
}

/// 导入进度。
public struct LegacyImportProgress: Sendable, Equatable {
    public enum Step: Sendable, Equatable { case cloning, writing, finishing }
    public var step: Step
    public var done: Int
    public var total: Int
    public var current: String
}

public enum LegacyImporter {
    /// 克隆时不带过去的内容：指纹扩展（和旧路径绑定，启动时重新生成）、自定义图标 App、Chrome 的单实例锁。
    static let excludedProfileItems: Set<String> = ["fingerprint-ext", "SingletonLock", "SingletonSocket", "SingletonCookie"]

    // MARK: 扫描（只读，可在后台线程执行）

    public static func scan(
        legacyDirectory: URL,
        currentPaths: AppPaths,
        existingBrowserIDs: Set<String>,
        now: Date = Date()
    ) throws -> LegacyScan {
        let source = legacyDirectory.standardizedFileURL
        if AppPaths.overlaps(source, currentPaths.dataDirectory) { throw LegacyImportError.insideCurrentData }
        let dbURL = source.appendingPathComponent("browsers.db")
        guard FileManager.default.fileExists(atPath: dbURL.path) else { throw LegacyImportError.notLegacyDirectory(source.path) }

        // 只读：把数据库连同 WAL 复制到临时目录再打开，旧文件一个字节都不碰
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("bw-use-legacy-scan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        var newestWrite = Date.distantPast
        for suffix in ["", "-wal", "-shm"] {
            let file = source.appendingPathComponent("browsers.db\(suffix)")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            try FileManager.default.copyItem(at: file, to: temp.appendingPathComponent("browsers.db\(suffix)"))
            if let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                newestWrite = max(newestWrite, modified)
            }
        }

        let db: SQLiteDatabase
        do { db = try SQLiteDatabase(path: temp.appendingPathComponent("browsers.db").path) } catch {
            throw LegacyImportError.unreadableDatabase(error.localizedDescription)
        }
        var warnings: [String] = []
        let tables = Set(try db.query("SELECT name FROM sqlite_master WHERE type = 'table'") { $0.text(0) })
        guard tables.contains("browsers") else { throw LegacyImportError.unreadableDatabase("缺少 browsers 表") }
        let columns = Set(try db.query("PRAGMA table_info(browsers)") { $0.text(1) })

        let groups: [LegacyGroup] = tables.contains("groups")
            ? try db.query("SELECT id, name, created_at FROM groups ORDER BY created_at") {
                LegacyGroup(id: $0.text(0), name: $0.text(1), createdAt: parseDate($0.text(2)) ?? now)
            }
            : []

        func column(_ name: String, _ fallback: String) -> String { columns.contains(name) ? name : fallback }
        let browsers: [LegacyBrowser] = try db.query(
            """
            SELECT id, name, \(column("group_id", "NULL")), \(column("language", "'zh-CN'")), fingerprint,
                   \(column("proxy", "NULL")), \(column("disable_cors", "0")), created_at
            FROM browsers ORDER BY created_at, id
            """
        ) { row in
            let id = row.text(0)
            let name = row.text(1)
            let decoded = row.optionalText(4).map(decodeLegacyFingerprint)
            let fingerprint = decoded?.fingerprint
            if let replaced = decoded?.replacedFields, !replaced.isEmpty, fingerprint != nil {
                warnings.append("浏览器「\(name)」的指纹缺少或无法识别 \(replaced.joined(separator: "、"))，这几项已重新生成，其余保留")
            }
            if fingerprint == nil {
                warnings.append("浏览器「\(name)」的指纹无法解析，导入时按系统重新生成")
            }
            let proxyText = row.optionalText(5) ?? ""
            var proxy = parseLegacyProxy(proxyText)
            if !proxyText.isEmpty, proxy == nil {
                // 不合规的代理也按原值保留：启动前检测会失败、浏览器不会直连，编辑页保存时会要求修正
                proxy = parseLegacyProxy(proxyText, strict: false)
                warnings.append(proxy == nil
                    ? "浏览器「\(name)」的代理缺少地址或端口，导入后没有代理，启动前请在编辑页补全"
                    : "浏览器「\(name)」的代理格式不规范，已原样保留；检测通过前不会启动，请在编辑页确认")
            }
            if name.trimmingCharacters(in: .whitespacesAndNewlines).count > BrowserRepository.nameLimit {
                warnings.append("浏览器「\(name.prefix(20))…」的名称超过 \(BrowserRepository.nameLimit) 个字符，导入时截断")
            }
            let created = parseDate(row.text(7))
            if created == nil { warnings.append("浏览器「\(name)」的创建时间无法识别，按导入时间记录") }
            return LegacyBrowser(
                id: id, name: name, groupID: row.optionalText(2), language: row.optionalText(3) ?? "",
                fingerprint: fingerprint, proxy: proxy, disableCors: row.integer(6) != 0,
                createdAt: created ?? now
            )
        }

        let savedProxies: [LegacySavedProxy] = tables.contains("saved_proxies")
            ? try db.query("SELECT id, name, proxy, created_at FROM saved_proxies ORDER BY created_at") { row in
                guard let proxy = parseLegacyProxy(row.text(2)) else {
                    warnings.append("代理库「\(row.text(1))」格式无法识别，已跳过")
                    return nil
                }
                return LegacySavedProxy(id: row.text(0), name: row.text(1), proxy: proxy, createdAt: parseDate(row.text(3)) ?? now)
            }.compactMap { $0 }
            : []

        let logCount = tables.contains("logs") ? Int(try db.query("SELECT COUNT(*) FROM logs") { $0.integer(0) }[0]) : 0

        // 数据目录
        let profilesDir = source.appendingPathComponent("profiles", isDirectory: true)
        let profileIDs = Set((try? FileManager.default.contentsOfDirectory(atPath: profilesDir.path)) ?? [])
            .filter { !$0.hasPrefix(".") && isDirectory(profilesDir.appendingPathComponent($0)) }
        let browserIDs = Set(browsers.map(\.id))
        let orphans = profileIDs.subtracting(browserIDs).sorted()
        let withoutProfile = browsers.map(\.id).filter { !profileIDs.contains($0) }
        let bytes = allocatedSize(of: profilesDir)
        // 旧版浏览器是否还开着：直接看进程，不看数据库修改时间（Chrome 只写 profile，不写 browsers.db）
        let running = ChromeProcessMatcher.mainProcesses(in: ProcessInspector.snapshot(), profilesDirectory: profilesDir).keys.sorted()

        return LegacyScan(
            sourceDirectory: source,
            groups: groups,
            browsers: browsers,
            savedProxies: savedProxies,
            logCount: logCount,
            orphanProfileIDs: orphans,
            browsersWithoutProfile: withoutProfile,
            alreadyImportedIDs: browserIDs.intersection(existingBrowserIDs),
            existingBrowserIDs: existingBrowserIDs,
            profilesBytes: bytes,
            legacyLooksActive: now.timeIntervalSince(newestWrite) < 60,
            runningLegacyProfiles: running,
            warnings: warnings
        )
    }

    /// 旧版代理 JSON：`{"host","port","username","password"}`，旧版统一走 HTTP。
    /// - Parameter strict: 为 false 时只要有地址和端口就保留原值（不做格式校验）。
    static func parseLegacyProxy(_ json: String, strict: Bool = true) -> ProxyConfig? {
        guard !json.isEmpty, let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        guard let host = (object["host"] as? String)?.trimmingCharacters(in: .whitespaces), !host.isEmpty else { return nil }
        let port: Int? = (object["port"] as? Int) ?? (object["port"] as? String).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard let port else { return nil }
        let scheme = (object["type"] as? String ?? object["protocol"] as? String).flatMap { ProxyScheme(rawValue: $0.lowercased()) } ?? .http
        let config = ProxyConfig(
            scheme: scheme, host: host, port: port,
            username: object["username"] as? String ?? "", password: object["password"] as? String ?? ""
        )
        return !strict || config.validationIssue() == nil ? config : nil
    }

    /// 旧版指纹逐字段解析：缺少或类型不对的字段用按系统生成的值补上，其余原样保留。
    static func decodeLegacyFingerprint(_ json: String) -> (fingerprint: Fingerprint?, replacedFields: [String]) {
        if let exact = try? JSONDecoder().decode(Fingerprint.self, from: Data(json.utf8)) { return (exact, []) }
        guard let legacy = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return (nil, []) }
        let os = (legacy["platform"] as? String).map(BrowserOS.init(platform:)) ?? .macOS
        var rng = SystemRandomNumberGenerator()
        let base = FingerprintGenerator.generate(os: os, chromeVersion: FingerprintGenerator.fallbackChromeVersion, using: &rng)
        guard let baseData = try? JSONEncoder().encode(base),
              var merged = try? JSONSerialization.jsonObject(with: baseData) as? [String: Any] else { return (nil, []) }
        let decodes: ([String: Any]) -> Fingerprint? = { object in
            (try? JSONSerialization.data(withJSONObject: object)).flatMap { try? JSONDecoder().decode(Fingerprint.self, from: $0) }
        }
        // 这几项本来就允许为空（旧版有意设为 null 时原样保留）
        let nullable: Set<String> = ["doNotTrack", "canvasNoiseSeed", "audioNoiseSeed"]
        var replaced: [String] = []
        for key in Set(merged.keys).union(nullable).sorted() {
            // 可空字段缺失按空值处理，与整体解码时一致
            guard let value = legacy[key] else {
                if nullable.contains(key) { merged[key] = NSNull() } else { replaced.append(key) }
                continue
            }
            if value is NSNull {
                if nullable.contains(key) { merged[key] = NSNull() } else { replaced.append(key) }
                continue
            }
            var candidate = merged
            if key == "mediaDevices", let base = merged[key] as? [String: Any], let given = value as? [String: Any] {
                candidate[key] = base.merging(given.filter { !($0.value is NSNull) }) { _, new in new }
            } else {
                candidate[key] = value
            }
            if decodes(candidate) != nil { merged = candidate } else { replaced.append(key) }
        }
        return (decodes(merged), replaced)
    }

    /// `zh_CN` → `zh-CN`；规整后仍不合法返回 nil。
    static func normalizedLanguage(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "-")
        return FingerprintGenerator.isValidLanguageTag(value) ? value : nil
    }

    static func parseDate(_ text: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: text) { return date }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: text)
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    static func allocatedSize(of directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey], options: [], errorHandler: { _, _ in true }
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true { total += Int64(values?.totalFileAllocatedSize ?? 0) }
        }
        return total
    }

    // MARK: 克隆数据目录（后台线程）

    /// 把要导入的浏览器数据目录克隆到暂存目录 `profiles/.import-<uuid>/<id>`。返回暂存目录与成功克隆的 id。
    public static func stageProfiles(
        scan: LegacyScan,
        options: LegacyImportOptions,
        profilesDirectory: URL,
        progress: (LegacyImportProgress) -> Void
    ) throws -> (staging: URL, ids: Set<String>) {
        let staging = profilesDirectory.appendingPathComponent(".import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let source = scan.sourceDirectory.appendingPathComponent("profiles", isDirectory: true)
        // 只暂存这次会新写入的浏览器；新库里已有的 id 一律不暂存、不碰它们的数据目录
        var ids = scan.browsersToImport.map(\.id).filter { !scan.browsersWithoutProfile.contains($0) }
        if options.importOrphans { ids += scan.importableOrphans }
        let names = Dictionary(uniqueKeysWithValues: scan.browsers.map { ($0.id, $0.name) })
        var staged = Set<String>()
        do {
            for (index, id) in ids.enumerated() {
                progress(LegacyImportProgress(step: .cloning, done: index, total: ids.count, current: names[id] ?? "未命名浏览器"))
                let target = staging.appendingPathComponent(id, isDirectory: true)
                try cloneDirectory(source.appendingPathComponent(id, isDirectory: true), to: target)
                try removeExcludedItems(in: target)
                staged.insert(id)
            }
            progress(LegacyImportProgress(step: .cloning, done: ids.count, total: ids.count, current: ""))
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        return (staging, staged)
    }

    /// APFS 上用 clonefile 整个目录写时复制（瞬间完成、不占额外空间）；跨卷或不支持时退回普通复制。
    static func cloneDirectory(_ source: URL, to target: URL) throws {
        if clonefile(source.path, target.path, 0) == 0 { return }
        let code = errno
        guard code == EXDEV || code == ENOTSUP || code == EOPNOTSUPP else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
                NSLocalizedDescriptionKey: "克隆 \(source.lastPathComponent) 失败：\(String(cString: strerror(code)))",
            ])
        }
        try FileManager.default.copyItem(at: source, to: target)
    }

    static func removeExcludedItems(in profile: URL) throws {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: profile.path)) ?? []
        for item in items where excludedProfileItems.contains(item) || item.hasSuffix(".app") {
            try FileManager.default.removeItem(at: profile.appendingPathComponent(item))
        }
    }

    struct CommitResult: Equatable {
        var moved = 0
        var failed: [String] = []
        /// 新目录里已有同 id 的目录：不替换，导入的副本改名保留在这里。
        var unmerged: [String] = []
        /// 写入了记录但没有暂存数据目录的浏览器（扫描后数据库有变化），首次启动是全新的数据。
        var withoutData: [String] = []
    }

    /// 数据库写入成功后，把暂存目录里的数据目录挪到正式位置（同一卷上的重命名）。
    /// 挪动失败的保留在暂存目录里（不删除），下次启动时 `recoverInterruptedImports` 会再试。
    /// - Parameter inserted: 这次实际写入数据库的 id；暂存里其余的（写库时被跳过）直接丢弃暂存副本，不碰正式目录。
    static func commitStagedProfiles(staging: URL, ids: Set<String>, inserted: Set<String>, profilesDirectory: URL, now: Date = Date()) -> CommitResult {
        let fm = FileManager.default
        var result = CommitResult()
        for id in ids.subtracting(inserted) {
            try? fm.removeItem(at: staging.appendingPathComponent(id, isDirectory: true))
        }
        result.withoutData = inserted.subtracting(ids).sorted()
        for id in ids.intersection(inserted).sorted() {
            let from = staging.appendingPathComponent(id, isDirectory: true)
            let to = profilesDirectory.appendingPathComponent(id, isDirectory: true)
            do {
                if fm.fileExists(atPath: to.path) {
                    // 已有目录一律不替换（可能是用户在新版里用过的数据）；导入的副本改名保留，由用户决定
                    let keep = profilesDirectory.appendingPathComponent(".unmerged-\(id)-\(Int(now.timeIntervalSince1970))", isDirectory: true)
                    try fm.moveItem(at: from, to: keep)
                    result.unmerged.append(keep.lastPathComponent)
                    continue
                }
                try fm.moveItem(at: from, to: to)
                result.moved += 1
            } catch {
                result.failed.append(id)
            }
        }
        if result.failed.isEmpty { try? fm.removeItem(at: staging) }
        return result
    }

    /// 应用启动时接续被中断的导入（写库后、挪目录前退出或崩溃）：
    /// 记录已入库而正式目录不存在的，挪到位；记录没入库的（写库前中断）删除暂存副本（旧目录里还有原件）。
    /// - Parameter knownIDs: 必须来自一次成功的数据库查询；查询失败时不要调用（否则会把已入库的暂存当成未入库删掉）。
    /// - Parameter now: 用于命名保留下来的副本。
    static func recoverInterruptedImports(profilesDirectory: URL, knownIDs: Set<String>, now: Date = Date()) -> [String] {
        let fm = FileManager.default
        var messages: [String] = []
        let stagings = ((try? fm.contentsOfDirectory(atPath: profilesDirectory.path)) ?? []).filter { $0.hasPrefix(".import-") }
        for name in stagings {
            let staging = profilesDirectory.appendingPathComponent(name, isDirectory: true)
            for id in (try? fm.contentsOfDirectory(atPath: staging.path)) ?? [] {
                let from = staging.appendingPathComponent(id, isDirectory: true)
                let to = profilesDirectory.appendingPathComponent(id, isDirectory: true)
                if knownIDs.contains(id), !fm.fileExists(atPath: to.path) {
                    do {
                        try fm.moveItem(at: from, to: to)
                        messages.append("已接续上次中断的导入：\(id)")
                    } catch {
                        messages.append("接续导入失败（\(id)）：\(error.localizedDescription)，数据仍在 \(from.path)")
                    }
                } else if knownIDs.contains(id) {
                    // 正式目录已存在（例如重启前已经启动过这个浏览器）：不覆盖，把导入的副本改名保留，提示用户手动处理
                    let keep = profilesDirectory.appendingPathComponent(".unmerged-\(id)-\(Int(now.timeIntervalSince1970))", isDirectory: true)
                    do {
                        try fm.moveItem(at: from, to: keep)
                        messages.append("浏览器 \(id) 的导入数据未合并（正式目录已存在），已保留在 \(keep.path)")
                    } catch {
                        messages.append("浏览器 \(id) 的导入数据未合并，改名失败：\(error.localizedDescription)，数据仍在 \(from.path)")
                    }
                } else {
                    try? fm.removeItem(at: from)
                    messages.append("已清理上次中断的导入留下的暂存数据：\(id)")
                }
            }
            if ((try? fm.contentsOfDirectory(atPath: staging.path)) ?? []).isEmpty { try? fm.removeItem(at: staging) }
        }
        return messages
    }
}

// MARK: - 写入新库

extension BrowserRepository {
    /// 在一个事务里写入分组、代理库与浏览器。
    func importLegacy(
        _ scan: LegacyScan,
        options: LegacyImportOptions,
        chromeVersion: String
    ) throws -> LegacyImportReport {
        var report = LegacyImportReport()
        report.warnings = scan.warnings

        try db.transaction {
            // 分组：同名（不区分大小写）的合并到已有分组，否则新建并按顺序取色
            var existing = try db.query("SELECT id, name FROM browser_groups") { ($0.text(0), $0.text(1)) }
            var (count, maxOrder) = try db.query("SELECT COUNT(*), COALESCE(MAX(sort_order), -1) FROM browser_groups") {
                (Int($0.integer(0)), Int($0.integer(1)))
            }[0]
            var groupMap: [String: String] = [:]
            for group in scan.groups {
                let name = String(group.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.nameLimit))
                guard !name.isEmpty else { continue }
                if let match = existing.first(where: { $0.0 == group.id })
                    ?? existing.first(where: { $0.1.caseInsensitiveCompare(name) == .orderedSame }) {
                    groupMap[group.id] = match.0
                    if match.0 != group.id { report.mergedGroups += 1 }
                    continue
                }
                maxOrder += 1
                try db.run(
                    "INSERT INTO browser_groups (id, name, color, sort_order, created_at) VALUES (?, ?, ?, ?, ?)",
                    [.text(group.id), .text(name), .text(BrowserGroup.palette[count % BrowserGroup.palette.count]),
                     .integer(Int64(maxOrder)), .real(group.createdAt.timeIntervalSince1970)]
                )
                count += 1
                existing.append((group.id, name))
                groupMap[group.id] = group.id
                report.importedGroups += 1
            }

            // 代理库
            let existingProxyIDs = Set(try db.query("SELECT id FROM saved_proxies") { $0.text(0) })
            for proxy in scan.savedProxies {
                if existingProxyIDs.contains(proxy.id) { report.skippedProxies += 1; continue }
                let name = String((proxy.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? proxy.proxy.endpoint : proxy.name).prefix(Self.nameLimit))
                try db.run(
                    "INSERT INTO saved_proxies (id, name, scheme, host, port, username, password, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                    [.text(proxy.id), .text(name), .text(proxy.proxy.scheme.rawValue), .text(proxy.proxy.host),
                     .integer(Int64(proxy.proxy.port)), .text(proxy.proxy.username), .text(proxy.proxy.password),
                     .real(proxy.createdAt.timeIntervalSince1970)]
                )
                report.importedProxies += 1
            }

            // 浏览器：按旧版创建时间顺序补发编号
            var serial = try db.query("SELECT value FROM app_meta WHERE key = 'next_serial'") { Int($0.integer(0)) }.first ?? Self.firstSerial
            let existingIDs = Set(try db.query("SELECT id FROM browsers") { $0.text(0) })
            var rng = SystemRandomNumberGenerator()

            func insert(id: String, name rawName: String, groupID: String?, language rawLanguage: String,
                        fingerprint: Fingerprint, os: BrowserOS, proxy: ProxyConfig?, disableCors: Bool, createdAt: Date) throws {
                let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
                let name = String((trimmed.isEmpty ? "未命名浏览器" : trimmed).prefix(Self.nameLimit))
                let language = FingerprintGenerator.isValidLanguageTag(rawLanguage) ? rawLanguage : BrowserDraft.defaultLanguage
                try db.run(
                    """
                    INSERT INTO browsers (id, serial, name, group_id, note, os, language, fingerprint, created_at,
                                          disable_cors, proxy_scheme, proxy_host, proxy_port, proxy_username, proxy_password)
                    VALUES (?, ?, ?, ?, '', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    [.text(id), .integer(Int64(serial)), .text(name), groupID.map(SQLValue.text) ?? .null,
                     .text(os.rawValue), .text(language), .text(try Self.encodeFingerprint(fingerprint)),
                     .real(createdAt.timeIntervalSince1970), .integer(disableCors ? 1 : 0)] + Self.proxyColumns(proxy)
                )
                serial += 1
            }

            for browser in scan.browsers {
                if existingIDs.contains(browser.id) { report.skippedBrowsers += 1; continue }
                var fingerprint = browser.fingerprint
                let language = Self.normalizedLanguageForImport(browser.language)
                if language != browser.language.trimmingCharacters(in: .whitespacesAndNewlines) {
                    report.warnings.append("浏览器「\(browser.name)」的语言「\(browser.language)」已规整为 \(language)")
                }
                if let fp = fingerprint, !FingerprintGenerator.issues(in: fp, language: language).isEmpty {
                    report.warnings.append("浏览器「\(browser.name)」的指纹超出允许范围，已按系统重新生成")
                    fingerprint = nil
                }
                let os = fingerprint.map { BrowserOS(platform: $0.platform) } ?? .macOS
                let finalFingerprint = fingerprint ?? FingerprintGenerator.generate(os: os, chromeVersion: chromeVersion, using: &rng)
                try insert(
                    id: browser.id, name: browser.name, groupID: browser.groupID.flatMap { groupMap[$0] },
                    language: language, fingerprint: finalFingerprint, os: os,
                    proxy: browser.proxy, disableCors: browser.disableCors, createdAt: browser.createdAt
                )
                report.importedBrowsers += 1
                report.insertedIDs.insert(browser.id)
            }

            for id in scan.orphanProfileIDs {
                guard options.importOrphans, !existingIDs.contains(id) else { report.skippedOrphans += 1; continue }
                let fingerprint = FingerprintGenerator.generate(os: .macOS, chromeVersion: chromeVersion, using: &rng)
                try insert(
                    id: id, name: "未命名浏览器 \(id.prefix(8))", groupID: nil,
                    language: FingerprintGenerator.language(forTimezone: fingerprint.timezone),
                    fingerprint: fingerprint, os: .macOS, proxy: nil, disableCors: false, createdAt: now()
                )
                report.importedOrphans += 1
                report.insertedIDs.insert(id)
            }

            try db.run(
                "INSERT INTO app_meta (key, value) VALUES ('next_serial', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                [.integer(Int64(serial))]
            )
        }

        return report
    }
}

extension BrowserRepository {
    /// 导入用的语言：规整后合法就用，否则用默认语言。
    static func normalizedLanguageForImport(_ raw: String) -> String {
        LegacyImporter.normalizedLanguage(raw) ?? BrowserDraft.defaultLanguage
    }
}

extension BrowserOS {
    /// 由 `navigator.platform` 推出系统。
    init(platform: String) {
        let lower = platform.lowercased()
        if lower.hasPrefix("win") { self = .windows } else if lower.hasPrefix("linux") { self = .linux } else { self = .macOS }
    }
}
