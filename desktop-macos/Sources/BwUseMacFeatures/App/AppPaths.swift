import Foundation

/// 客户端各类数据的存放位置（规则见仓库根 AGENTS.md「数据存放与旧数据导入」）。
///
/// - 缺省：主数据 `~/Library/Application Support/<Bundle ID>/`，缓存 `~/Library/Caches/<Bundle ID>/`，
///   日志 `~/Library/Logs/<日志目录名>/`。正式版与开发版的 Bundle ID 不同，数据天然分开。
/// - 设置了环境变量 `BW_USE_DATA_DIR` 时，三类数据全部放到该目录下（测试与联调隔离用），不碰缺省位置。
/// - `validate` 拒绝落在另一个版本缺省目录里的位置，防止开发版通过 `BW_USE_DATA_DIR` 读写正式版数据（反之亦然）。
public struct AppPaths: Equatable, Sendable {
    public static let dataDirEnvironmentKey = "BW_USE_DATA_DIR"

    /// 主数据根目录：数据库、浏览器 profile。
    public let dataDirectory: URL
    /// 可重建的缓存。
    public let cachesDirectory: URL
    /// 日志。
    public let logsDirectory: URL
    /// 是否由 `BW_USE_DATA_DIR` 覆盖。
    public let isOverridden: Bool
    /// 解析时使用的应用身份。
    public let identity: AppIdentity

    public var databaseURL: URL { dataDirectory.appendingPathComponent("bw-use.sqlite") }
    public var profilesDirectory: URL { dataDirectory.appendingPathComponent("profiles", isDirectory: true) }

    public init(dataDirectory: URL, cachesDirectory: URL, logsDirectory: URL, isOverridden: Bool, identity: AppIdentity) {
        self.dataDirectory = dataDirectory
        self.cachesDirectory = cachesDirectory
        self.logsDirectory = logsDirectory
        self.isOverridden = isOverridden
        self.identity = identity
    }

    /// 按 Bundle ID 解析（见 `resolve(identity:environment:homeDirectory:)`）。
    public static func resolve(
        bundleIdentifier: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AppPaths {
        resolve(identity: AppIdentity(bundleIdentifier: bundleIdentifier), environment: environment, homeDirectory: homeDirectory)
    }

    /// 按应用身份与环境变量解析数据位置。
    /// - Parameters:
    ///   - identity: 正式版（`org.nsngc.bw-use`）或开发版（`org.nsngc.bw-use.dev`）。
    ///   - environment: 进程环境变量，测试时传入假值。
    ///   - homeDirectory: 用户目录，测试时传入临时目录。
    public static func resolve(
        identity: AppIdentity,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AppPaths {
        if let override = environment[dataDirEnvironmentKey]?.trimmingCharacters(in: .whitespaces), !override.isEmpty {
            let root = URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
            return AppPaths(
                dataDirectory: root,
                cachesDirectory: root.appendingPathComponent("Caches", isDirectory: true),
                logsDirectory: root.appendingPathComponent("Logs", isDirectory: true),
                isOverridden: true,
                identity: identity
            )
        }
        return defaultLocation(for: identity, homeDirectory: homeDirectory)
    }

    /// 某个身份的缺省位置（不看环境变量）。
    public static func defaultLocation(for identity: AppIdentity, homeDirectory: URL) -> AppPaths {
        let library = homeDirectory.appendingPathComponent("Library", isDirectory: true)
        return AppPaths(
            dataDirectory: library
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent(identity.bundleIdentifier, isDirectory: true),
            cachesDirectory: library
                .appendingPathComponent("Caches", isDirectory: true)
                .appendingPathComponent(identity.bundleIdentifier, isDirectory: true),
            logsDirectory: library
                .appendingPathComponent("Logs", isDirectory: true)
                .appendingPathComponent(identity.logsFolderName, isDirectory: true),
            isOverridden: false,
            identity: identity
        )
    }

    /// 检查数据位置没有落在另一个版本的缺省目录里（相同或在其内部都算），也没有把另一个版本的目录包进来。
    /// 按路径分段比较，避免 `org.nsngc.bw-use` 被误判为 `org.nsngc.bw-use.dev` 的前缀。
    public func validate(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let other = Self.defaultLocation(for: identity.counterpart, homeDirectory: homeDirectory)
        let otherDirs = [other.dataDirectory, other.cachesDirectory, other.logsDirectory]
        for mine in [dataDirectory, cachesDirectory, logsDirectory] {
            for theirs in otherDirs where Self.overlaps(mine, theirs) {
                throw AppPathsError.belongsToOtherVariant(path: mine.path, otherIsRelease: identity.counterpart.isRelease)
            }
        }
    }

    static func overlaps(_ a: URL, _ b: URL) -> Bool {
        let x = a.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let y = b.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let n = min(x.count, y.count)
        return Array(x.prefix(n)) == Array(y.prefix(n))
    }

    /// 创建所需目录（已存在则跳过）。
    public func ensureDirectories(fileManager: FileManager = .default) throws {
        for url in [dataDirectory, profilesDirectory, cachesDirectory, logsDirectory] {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

public enum AppPathsError: LocalizedError, Equatable {
    case belongsToOtherVariant(path: String, otherIsRelease: Bool)

    public var errorDescription: String? {
        switch self {
        case let .belongsToOtherVariant(path, otherIsRelease):
            let other = otherIsRelease ? "正式版" : "开发版"
            return "数据目录 \(path) 属于\(other)，为避免互相改写数据已拒绝使用。请检查 BW_USE_DATA_DIR。"
        }
    }
}
