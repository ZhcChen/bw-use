import Foundation

/// 浏览器与分组的本地存储（SQLite）。
public final class BrowserRepository {
    static let firstSerial = 1001
    static let nameLimit = 64

    let db: SQLiteDatabase
    let now: () -> Date
    let makeID: () -> String

    /// 打开（必要时创建）数据库文件并升级表结构。
    public static func open(at url: URL) throws -> BrowserRepository {
        let db = try SQLiteDatabase(path: url.path)
        try db.execute("PRAGMA journal_mode = WAL;")
        return try BrowserRepository(database: db)
    }

    init(
        database: SQLiteDatabase,
        now: @escaping () -> Date = Date.init,
        makeID: @escaping () -> String = { UUID().uuidString.lowercased() }
    ) throws {
        db = database
        self.now = now
        self.makeID = makeID
        try BrowserSchema.migrate(db)
    }

    // MARK: 分组

    public func groups() throws -> [BrowserGroup] {
        try db.query("SELECT id, name, color, sort_order FROM browser_groups ORDER BY sort_order, created_at") {
            BrowserGroup(id: $0.text(0), name: $0.text(1), colorHex: $0.text(2), sortOrder: Int($0.integer(3)))
        }
    }

    @discardableResult
    public func createGroup(name rawName: String) throws -> BrowserGroup {
        let name = try Self.validatedName(rawName)
        return try db.transaction {
            try ensureGroupNameAvailable(name, excluding: nil)
            let (count, maxOrder) = try db.query("SELECT COUNT(*), COALESCE(MAX(sort_order), -1) FROM browser_groups") {
                (Int($0.integer(0)), Int($0.integer(1)))
            }[0]
            let group = BrowserGroup(
                id: makeID(),
                name: name,
                colorHex: BrowserGroup.palette[count % BrowserGroup.palette.count],
                sortOrder: maxOrder + 1
            )
            try db.run(
                "INSERT INTO browser_groups (id, name, color, sort_order, created_at) VALUES (?, ?, ?, ?, ?)",
                [.text(group.id), .text(group.name), .text(group.colorHex), .integer(Int64(group.sortOrder)), .real(now().timeIntervalSince1970)]
            )
            return group
        }
    }

    public func renameGroup(id: String, to rawName: String) throws {
        let name = try Self.validatedName(rawName)
        try db.transaction {
            try ensureGroupNameAvailable(name, excluding: id)
            let changed = try db.run("UPDATE browser_groups SET name = ? WHERE id = ?", [.text(name), .text(id)])
            guard changed == 1 else { throw BrowserLibraryError.groupNotFound }
        }
    }

    /// 删除分组；其中的浏览器变为未分组（外键 ON DELETE SET NULL）。
    public func deleteGroup(id: String) throws {
        let changed = try db.run("DELETE FROM browser_groups WHERE id = ?", [.text(id)])
        guard changed == 1 else { throw BrowserLibraryError.groupNotFound }
    }

    // MARK: 浏览器

    public func browsers() throws -> [BrowserProfile] {
        try db.query(
            """
            SELECT id, serial, name, group_id, note, os, language, fingerprint, created_at, last_opened_at,
                   disable_cors, proxy_scheme, proxy_host, proxy_port, proxy_username, proxy_password,
                   follow_proxy_language, follow_proxy_timezone,
                   exit_ip, exit_country, exit_region, exit_city, exit_timezone, exit_latency_ms, exit_checked_at, exit_error
            FROM browsers ORDER BY created_at DESC, serial DESC
            """
        ) {
            BrowserProfile(
                id: $0.text(0),
                serial: Int($0.integer(1)),
                name: $0.text(2),
                groupID: $0.optionalText(3),
                note: $0.text(4),
                os: BrowserOS(rawValue: $0.text(5)) ?? .macOS,
                language: $0.text(6),
                fingerprint: $0.optionalText(7).flatMap(Self.decodeFingerprint),
                proxy: Self.proxy(scheme: $0.optionalText(11), host: $0.optionalText(12), port: $0.isNull(13) ? nil : Int($0.integer(13)), username: $0.text(14), password: $0.text(15)),
                disableCors: $0.integer(10) != 0,
                followProxyLanguage: $0.integer(16) != 0,
                followProxyTimezone: $0.integer(17) != 0,
                exit: Self.exitStatus($0),
                createdAt: Date(timeIntervalSince1970: $0.real(8)),
                lastOpenedAt: $0.optionalReal(9).map(Date.init(timeIntervalSince1970:))
            )
        }
    }

    /// 列 18–25：exit_ip … exit_error。
    static func exitStatus(_ row: SQLiteRow) -> ExitStatus? {
        guard let checked = row.optionalReal(24).map(Date.init(timeIntervalSince1970:)) else { return nil }
        if let error = row.optionalText(25) { return .failed(message: error, at: checked) }
        guard let ip = row.optionalText(18) else { return nil }
        return .ok(ExitCheck(
            ip: ip, countryCode: row.optionalText(19) ?? "", region: row.optionalText(20) ?? "", city: row.optionalText(21) ?? "",
            timezone: row.optionalText(22) ?? "", latencyMs: row.isNull(23) ? 0 : Int(row.integer(23)), checkedAt: checked
        ))
    }

    /// 保存出口检测结果（成功或失败）。
    public func recordExit(id: String, _ status: ExitStatus) throws {
        let values: [SQLValue]
        switch status {
        case .ok(let check):
            values = [.text(check.ip), .text(check.countryCode), .text(check.region), .text(check.city), .text(check.timezone),
                      .integer(Int64(check.latencyMs)), .real(check.checkedAt.timeIntervalSince1970), .null]
        case .failed(let message, let at):
            values = [.null, .null, .null, .null, .null, .null, .real(at.timeIntervalSince1970), .text(message)]
        }
        try db.run(
            """
            UPDATE browsers SET exit_ip = ?, exit_country = ?, exit_region = ?, exit_city = ?, exit_timezone = ?,
                                exit_latency_ms = ?, exit_checked_at = ?, exit_error = ? WHERE id = ?
            """,
            values + [.text(id)]
        )
    }

    /// 跟随出口 IP：只改语言、时区（及时区偏移），不动其他配置。
    public func applyFollow(id: String, language: String?, fingerprint: Fingerprint?) throws {
        if let language { try db.run("UPDATE browsers SET language = ? WHERE id = ?", [.text(language), .text(id)]) }
        if let fingerprint {
            try db.run("UPDATE browsers SET fingerprint = ? WHERE id = ?", [.text(try Self.encodeFingerprint(fingerprint)), .text(id)])
        }
    }

    static func proxy(scheme: String?, host: String?, port: Int?, username: String, password: String) -> ProxyConfig? {
        guard let scheme = scheme.flatMap(ProxyScheme.init(rawValue:)), let host, let port else { return nil }
        return ProxyConfig(scheme: scheme, host: host, port: port, username: username, password: password)
    }

    /// 代理的 5 列：proxy_scheme, proxy_host, proxy_port, proxy_username, proxy_password。
    static func proxyColumns(_ proxy: ProxyConfig?) -> [SQLValue] {
        guard let proxy else { return [.null, .null, .null, .text(""), .text("")] }
        return [.text(proxy.scheme.rawValue), .text(proxy.host), .integer(Int64(proxy.port)), .text(proxy.username), .text(proxy.password)]
    }

    @discardableResult
    public func createBrowser(_ draft: BrowserDraft) throws -> BrowserProfile {
        let fields = try Self.validatedFields(draft)
        return try db.transaction {
            if let groupID = draft.groupID { try ensureGroupExists(groupID) }
            let serial = try db.query("SELECT value FROM app_meta WHERE key = 'next_serial'") { Int($0.integer(0)) }.first ?? Self.firstSerial
            try db.run(
                "INSERT INTO app_meta (key, value) VALUES ('next_serial', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                [.integer(Int64(serial + 1))]
            )
            let browser = BrowserProfile(
                id: makeID(), serial: serial, name: fields.name, groupID: draft.groupID, note: fields.note,
                os: draft.os, language: fields.language, fingerprint: draft.fingerprint,
                proxy: fields.proxy, disableCors: draft.disableCors,
                followProxyLanguage: draft.followProxyLanguage, followProxyTimezone: draft.followProxyTimezone,
                createdAt: now(), lastOpenedAt: nil
            )
            try db.run(
                """
                INSERT INTO browsers (id, serial, name, group_id, note, os, language, fingerprint, created_at,
                                      disable_cors, proxy_scheme, proxy_host, proxy_port, proxy_username, proxy_password,
                                      follow_proxy_language, follow_proxy_timezone)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                [
                    .text(browser.id), .integer(Int64(serial)), .text(browser.name),
                    browser.groupID.map(SQLValue.text) ?? .null, .text(browser.note), .text(browser.os.rawValue),
                    .text(browser.language), fields.fingerprintJSON.map(SQLValue.text) ?? .null,
                    .real(browser.createdAt.timeIntervalSince1970), .integer(draft.disableCors ? 1 : 0),
                ] + Self.proxyColumns(fields.proxy)
                  + [.integer(draft.followProxyLanguage ? 1 : 0), .integer(draft.followProxyTimezone ? 1 : 0)]
            )
            return browser
        }
    }

    /// 保存编辑页的修改；编号、创建时间、最近打开时间不变。
    public func updateBrowser(id: String, with draft: BrowserDraft) throws {
        let fields = try Self.validatedFields(draft)
        try db.transaction {
            if let groupID = draft.groupID { try ensureGroupExists(groupID) }
            // 代理变了，上次的出口检测就不再有效
            let oldProxy = try db.query("SELECT proxy_scheme, proxy_host, proxy_port, proxy_username, proxy_password FROM browsers WHERE id = ?", [.text(id)]) {
                Self.proxy(scheme: $0.optionalText(0), host: $0.optionalText(1), port: $0.isNull(2) ? nil : Int($0.integer(2)), username: $0.text(3), password: $0.text(4))
            }.first
            let changed = try db.run(
                """
                UPDATE browsers SET name = ?, group_id = ?, note = ?, os = ?, language = ?, fingerprint = ?, disable_cors = ?,
                                    proxy_scheme = ?, proxy_host = ?, proxy_port = ?, proxy_username = ?, proxy_password = ?,
                                    follow_proxy_language = ?, follow_proxy_timezone = ?
                WHERE id = ?
                """,
                [
                    .text(fields.name), draft.groupID.map(SQLValue.text) ?? .null, .text(fields.note),
                    .text(draft.os.rawValue), .text(fields.language), fields.fingerprintJSON.map(SQLValue.text) ?? .null,
                    .integer(draft.disableCors ? 1 : 0),
                ] + Self.proxyColumns(fields.proxy)
                  + [.integer(draft.followProxyLanguage ? 1 : 0), .integer(draft.followProxyTimezone ? 1 : 0), .text(id)]
            )
            guard changed == 1 else { throw BrowserLibraryError.browserNotFound }
            if let oldProxy, oldProxy != fields.proxy {
                try db.run("UPDATE browsers SET exit_ip = NULL, exit_checked_at = NULL, exit_error = NULL WHERE id = ?", [.text(id)])
            }
        }
    }
    /// 记录最近打开时间。
    public func markOpened(id: String, at date: Date? = nil) throws {
        try db.run("UPDATE browsers SET last_opened_at = ? WHERE id = ?", [.real((date ?? now()).timeIntervalSince1970), .text(id)])
    }

    /// 把浏览器移到指定分组；`groupID` 为 nil 表示移出分组。
    public func moveBrowsers(ids: Set<String>, toGroup groupID: String?) throws {
        guard !ids.isEmpty else { return }
        try db.transaction {
            if let groupID { try ensureGroupExists(groupID) }
            for id in ids {
                try db.run("UPDATE browsers SET group_id = ? WHERE id = ?", [groupID.map(SQLValue.text) ?? .null, .text(id)])
            }
        }
    }

    public func deleteBrowsers(ids: Set<String>) throws {
        guard !ids.isEmpty else { return }
        try db.transaction {
            for id in ids {
                try db.run("DELETE FROM browsers WHERE id = ?", [.text(id)])
            }
        }
    }

    // MARK: 代理库

    public func savedProxies() throws -> [SavedProxy] {
        try db.query("SELECT id, name, scheme, host, port, username, password FROM saved_proxies ORDER BY created_at, name") {
            SavedProxy(
                id: $0.text(0), name: $0.text(1),
                config: ProxyConfig(
                    scheme: ProxyScheme(rawValue: $0.text(2)) ?? .http, host: $0.text(3), port: Int($0.integer(4)),
                    username: $0.text(5), password: $0.text(6)
                )
            )
        }
    }

    @discardableResult
    public func createSavedProxy(name rawName: String, config raw: ProxyConfig) throws -> SavedProxy {
        let name = try Self.validatedName(rawName)
        let config = raw.trimmed()
        if let issue = config.validationIssue() { throw BrowserLibraryError.invalidProxy(issue) }
        let proxy = SavedProxy(id: makeID(), name: name, config: config)
        try db.run(
            "INSERT INTO saved_proxies (id, name, scheme, host, port, username, password, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            [.text(proxy.id), .text(name), .text(config.scheme.rawValue), .text(config.host), .integer(Int64(config.port)),
             .text(config.username), .text(config.password), .real(now().timeIntervalSince1970)]
        )
        return proxy
    }

    public func updateSavedProxy(id: String, name rawName: String, config raw: ProxyConfig) throws {
        let name = try Self.validatedName(rawName)
        let config = raw.trimmed()
        if let issue = config.validationIssue() { throw BrowserLibraryError.invalidProxy(issue) }
        let changed = try db.run(
            "UPDATE saved_proxies SET name = ?, scheme = ?, host = ?, port = ?, username = ?, password = ? WHERE id = ?",
            [.text(name), .text(config.scheme.rawValue), .text(config.host), .integer(Int64(config.port)),
             .text(config.username), .text(config.password), .text(id)]
        )
        guard changed == 1 else { throw BrowserLibraryError.invalidProxy("代理不存在，可能已被删除") }
    }

    /// 删除代理库条目；已经用了这条代理的浏览器保留各自的代理配置，不受影响。
    public func deleteSavedProxies(ids: Set<String>) throws {
        try db.transaction {
            for id in ids { try db.run("DELETE FROM saved_proxies WHERE id = ?", [.text(id)]) }
        }
    }

    // MARK: 校验

    struct ValidatedFields {
        let name: String
        let note: String
        let language: String
        let fingerprintJSON: String?
        let proxy: ProxyConfig?
    }

    static func validatedFields(_ draft: BrowserDraft) throws -> ValidatedFields {
        let name = try validatedName(draft.name)
        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let language = draft.language.trimmingCharacters(in: .whitespaces)
        var json: String?
        if let fingerprint = draft.fingerprint {
            if let issue = FingerprintGenerator.issues(in: fingerprint, language: language).first {
                throw BrowserLibraryError.invalidFingerprint(issue.message)
            }
            json = try encodeFingerprint(fingerprint)
        } else if !FingerprintGenerator.isValidLanguageTag(language) {
            throw BrowserLibraryError.invalidFingerprint(FingerprintIssue.invalidLanguage(language).message)
        }
        let proxy = draft.proxy?.trimmed()
        if let issue = proxy?.validationIssue() { throw BrowserLibraryError.invalidProxy(issue) }
        return ValidatedFields(name: name, note: note, language: language, fingerprintJSON: json, proxy: proxy)
    }

    static func encodeFingerprint(_ fingerprint: Fingerprint) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(fingerprint), as: UTF8.self)
    }

    /// 解码失败（例如手工改坏）时当作没有指纹，编辑页会重新生成，而不是让整个列表打不开。
    static func decodeFingerprint(_ json: String) -> Fingerprint? {
        try? JSONDecoder().decode(Fingerprint.self, from: Data(json.utf8))
    }
    static func validatedName(_ raw: String) throws -> String {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw BrowserLibraryError.emptyName }
        guard name.count <= nameLimit else { throw BrowserLibraryError.nameTooLong(limit: nameLimit) }
        return name
    }

    private func ensureGroupNameAvailable(_ name: String, excluding id: String?) throws {
        let taken = try db.query(
            "SELECT COUNT(*) FROM browser_groups WHERE name = ? COLLATE NOCASE AND id <> ?",
            [.text(name), .text(id ?? "")]
        ) { $0.integer(0) }[0]
        guard taken == 0 else { throw BrowserLibraryError.duplicateGroupName(name) }
    }

    private func ensureGroupExists(_ id: String) throws {
        let found = try db.query("SELECT COUNT(*) FROM browser_groups WHERE id = ?", [.text(id)]) { $0.integer(0) }[0]
        guard found == 1 else { throw BrowserLibraryError.groupNotFound }
    }
}

/// 表结构迁移：按 `PRAGMA user_version` 逐个执行，只追加不修改已发布的迁移。
enum BrowserSchema {
    static let migrations: [String] = [
        """
        CREATE TABLE app_meta (
            key TEXT PRIMARY KEY,
            value INTEGER NOT NULL
        );
        CREATE TABLE browser_groups (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            color TEXT NOT NULL,
            sort_order INTEGER NOT NULL,
            created_at REAL NOT NULL
        );
        CREATE TABLE browsers (
            id TEXT PRIMARY KEY,
            serial INTEGER NOT NULL UNIQUE,
            name TEXT NOT NULL,
            group_id TEXT REFERENCES browser_groups(id) ON DELETE SET NULL,
            note TEXT NOT NULL DEFAULT '',
            os TEXT NOT NULL,
            created_at REAL NOT NULL,
            last_opened_at REAL
        );
        CREATE INDEX browsers_group_id ON browsers(group_id);
        """,
        // v2：语言与指纹（JSON，字段与旧版一致）
        """
        ALTER TABLE browsers ADD COLUMN language TEXT NOT NULL DEFAULT 'zh-CN';
        ALTER TABLE browsers ADD COLUMN fingerprint TEXT;
        """,
        // v3：代理、禁用跨域、代理库（代理密码随其他字段存本库，不用钥匙串）
        """
        ALTER TABLE browsers ADD COLUMN disable_cors INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE browsers ADD COLUMN proxy_scheme TEXT;
        ALTER TABLE browsers ADD COLUMN proxy_host TEXT;
        ALTER TABLE browsers ADD COLUMN proxy_port INTEGER;
        ALTER TABLE browsers ADD COLUMN proxy_username TEXT NOT NULL DEFAULT '';
        ALTER TABLE browsers ADD COLUMN proxy_password TEXT NOT NULL DEFAULT '';
        CREATE TABLE saved_proxies (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            scheme TEXT NOT NULL,
            host TEXT NOT NULL,
            port INTEGER NOT NULL,
            username TEXT NOT NULL DEFAULT '',
            password TEXT NOT NULL DEFAULT '',
            created_at REAL NOT NULL
        );
        """,
        // v4：语言 / 时区跟随出口 IP、最近一次出口检测
        """
        ALTER TABLE browsers ADD COLUMN follow_proxy_language INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE browsers ADD COLUMN follow_proxy_timezone INTEGER NOT NULL DEFAULT 0;
        ALTER TABLE browsers ADD COLUMN exit_ip TEXT;
        ALTER TABLE browsers ADD COLUMN exit_country TEXT;
        ALTER TABLE browsers ADD COLUMN exit_region TEXT;
        ALTER TABLE browsers ADD COLUMN exit_city TEXT;
        ALTER TABLE browsers ADD COLUMN exit_timezone TEXT;
        ALTER TABLE browsers ADD COLUMN exit_latency_ms INTEGER;
        ALTER TABLE browsers ADD COLUMN exit_checked_at REAL;
        ALTER TABLE browsers ADD COLUMN exit_error TEXT;
        """,
    ]

    static func migrate(_ db: SQLiteDatabase) throws {
        let current = try db.userVersion()
        guard current <= migrations.count else {
            throw BrowserLibraryError.unsupportedSchemaVersion(found: current, supported: migrations.count)
        }
        for (index, sql) in migrations.enumerated() where index >= current {
            try db.transaction {
                try db.execute(sql)
                try db.setUserVersion(index + 1)
            }
        }
    }
}
