import Foundation

/// 应用身份：区分正式版（Release）与开发版（Debug），所有需要隔离的系统级资源都从这里派生。
///
/// 正式版与开发版可以同时安装、同时运行，二者的数据必须完全隔离（规则见仓库根 AGENTS.md「正式版与开发版隔离」）：
/// - 文件：数据、缓存、日志目录由 `AppPaths` 按本身份解析；
/// - 偏好设置、窗口状态：系统按 Bundle ID 自动分开；
/// - 给浏览器生成的辅助 App 的 Bundle ID、临时目录名、通知等系统级标识：一律用 `scoped(_:)` 派生，
///   不得在代码里写死 `org.nsngc.bw-use`。不使用钥匙串。
public struct AppIdentity: Equatable, Hashable, Sendable {
    public static let releaseBundleIdentifier = "org.nsngc.bw-use"
    public static let developmentBundleIdentifier = "org.nsngc.bw-use.dev"

    public let bundleIdentifier: String

    public init(bundleIdentifier: String) {
        self.bundleIdentifier = bundleIdentifier
    }

    public static let release = AppIdentity(bundleIdentifier: releaseBundleIdentifier)
    public static let development = AppIdentity(bundleIdentifier: developmentBundleIdentifier)

    /// 当前进程的身份。读不到 Bundle ID（如 `swift test`）时按开发版处理，保证永远不会落到正式版数据上。
    public static var current: AppIdentity {
        AppIdentity(bundleIdentifier: Bundle.main.bundleIdentifier ?? developmentBundleIdentifier)
    }

    /// 只有 Bundle ID 恰好是正式版时才算正式版，其余一律视为开发版。
    public var isRelease: Bool { bundleIdentifier == Self.releaseBundleIdentifier }
    public var isDevelopment: Bool { !isRelease }

    /// 另一个版本：正式版 ↔ 开发版。用于检查数据目录没有越界到对方。
    public var counterpart: AppIdentity { isRelease ? .development : .release }

    /// 日志目录名：正式版 `bw-use`，开发版 `bw-use-dev`。
    public var logsFolderName: String { isRelease ? "bw-use" : "bw-use-dev" }

    /// 派生系统级标识，例如给浏览器生成的辅助 App 的 Bundle ID：`scoped("browser.<id>")`。
    public func scoped(_ name: String) -> String { "\(bundleIdentifier).\(name)" }
}
