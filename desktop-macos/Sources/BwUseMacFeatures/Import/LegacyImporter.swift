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
    /// 浏览器数据目录占用的空间（字节）。
    public let profilesBytes: Int64
    /// 旧版数据库最近一分钟内有写入，旧版可能还在运行。
    public let legacyLooksActive: Bool
    public let warnings: [String]

    public var browsersToImport: [LegacyBrowser] { browsers.filter { !alreadyImportedIDs.contains($0.id) } }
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
    public var skippedOrphans = 0
    public var warnings: [String] = []
}

public enum LegacyImportError: LocalizedError, Equatable {
    case notLegacyDirectory(String)
    case insideCurrentData
    case unreadableDatabase(String)

    public var errorDescription: String? {
        switch self {
        case .notLegacyDirectory(let path): "\(path) 里没有旧版数据库 browsers.db，请选择旧版的 data 目录"
        case .insideCurrentData: "不能选择当前应用自己的数据目录"
        case .unreadableDatabase(let message): "无法读取旧版数据库：\(message)"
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
            let fingerprint = row.optionalText(4).flatMap { try? JSONDecoder().decode(Fingerprint.self, from: Data($0.utf8)) }
            let proxyText = row.optionalText(5)
            let proxy = proxyText.flatMap(parseLegacyProxy)
            if proxyText.map({ !$0.isEmpty && proxy == nil }) ?? false {
                warnings.append("浏览器「\(row.text(1))」的代理格式无法识别，导入后为直连")
            }
            if fingerprint == nil {
                warnings.append("浏览器「\(row.text(1))」的指纹无法解析，导入时按系统重新生成")
            }
            return LegacyBrowser(
                id: id, name: row.text(1), groupID: row.optionalText(2), language: row.text(3),
                fingerprint: fingerprint, proxy: proxy, disableCors: row.integer(6) != 0,
                createdAt: parseDate(row.text(7)) ?? now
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

        return LegacyScan(
            sourceDirectory: source,
            groups: groups,
            browsers: browsers,
            savedProxies: savedProxies,
            logCount: logCount,
            orphanProfileIDs: orphans,
            browsersWithoutProfile: withoutProfile,
            alreadyImportedIDs: browserIDs.intersection(existingBrowserIDs),
            profilesBytes: bytes,
            legacyLooksActive: now.timeIntervalSince(newestWrite) < 60,
            warnings: warnings
        )
    }

    /// 旧版代理 JSON：`{"host","port","username","password"}`，旧版统一走 HTTP。
    static func parseLegacyProxy(_ json: String) -> ProxyConfig? {
        guard !json.isEmpty, let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { return nil }
        guard let host = (object["host"] as? String)?.trimmingCharacters(in: .whitespaces), !host.isEmpty else { return nil }
        let port: Int? = (object["port"] as? Int) ?? (object["port"] as? String).flatMap { Int($0) }
        guard let port else { return nil }
        let scheme = (object["type"] as? String ?? object["protocol"] as? String).flatMap { ProxyScheme(rawValue: $0.lowercased()) } ?? .http
        let config = ProxyConfig(
            scheme: scheme, host: host, port: port,
            username: object["username"] as? String ?? "", password: object["password"] as? String ?? ""
        )
        return config.validationIssue() == nil ? config : nil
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
        var ids = scan.browsersToImport.map(\.id).filter { !scan.browsersWithoutProfile.contains($0) }
        if options.importOrphans { ids += scan.orphanProfileIDs }
        let names = Dictionary(uniqueKeysWithValues: scan.browsers.map { ($0.id, $0.name) })
        var staged = Set<String>()
        do {
            for (index, id) in ids.enumerated() {
                progress(LegacyImportProgress(step: .cloning, done: index, total: ids.count, current: names[id] ?? "未命名浏览器"))
                // 已经在新数据目录里的不覆盖
                if FileManager.default.fileExists(atPath: profilesDirectory.appendingPathComponent(id).path) { continue }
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

    /// 数据库写入成功后，把暂存目录里的数据目录挪到正式位置（同一卷上的重命名），并删掉暂存目录。
    static func commitStagedProfiles(staging: URL, ids: Set<String>, profilesDirectory: URL) -> Int {
        var moved = 0
        for id in ids {
            let from = staging.appendingPathComponent(id, isDirectory: true)
            let to = profilesDirectory.appendingPathComponent(id, isDirectory: true)
            if (try? FileManager.default.moveItem(at: from, to: to)) != nil { moved += 1 }
        }
        try? FileManager.default.removeItem(at: staging)
        return moved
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
                if let match = existing.first(where: { $0.1.caseInsensitiveCompare(name) == .orderedSame }) {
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
                if let fp = fingerprint, !FingerprintGenerator.issues(in: fp, language: browser.language).isEmpty {
                    report.warnings.append("浏览器「\(browser.name)」的指纹超出允许范围，已按系统重新生成")
                    fingerprint = nil
                }
                let os = fingerprint.map { BrowserOS(platform: $0.platform) } ?? .macOS
                let finalFingerprint = fingerprint ?? FingerprintGenerator.generate(os: os, chromeVersion: chromeVersion, using: &rng)
                try insert(
                    id: browser.id, name: browser.name, groupID: browser.groupID.flatMap { groupMap[$0] },
                    language: browser.language, fingerprint: finalFingerprint, os: os,
                    proxy: browser.proxy, disableCors: browser.disableCors, createdAt: browser.createdAt
                )
                report.importedBrowsers += 1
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
            }

            try db.run(
                "INSERT INTO app_meta (key, value) VALUES ('next_serial', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                [.integer(Int64(serial))]
            )
        }

        return report
    }
}

extension BrowserOS {
    /// 由 `navigator.platform` 推出系统。
    init(platform: String) {
        let lower = platform.lowercased()
        if lower.hasPrefix("win") { self = .windows } else if lower.hasPrefix("linux") { self = .linux } else { self = .macOS }
    }
}
