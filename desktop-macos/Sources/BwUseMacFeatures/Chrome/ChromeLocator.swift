import Foundation

/// 本机 Chrome 的位置与版本。读取应用包的 Info.plist，不启动 Chrome 进程。
public enum ChromeLocator {
    public static let defaultAppURL = URL(fileURLWithPath: "/Applications/Google Chrome.app", isDirectory: true)

    /// 读取 `CFBundleShortVersionString`，形如 `142.0.7444.60`；读不到或格式不对返回 nil。
    public static func version(ofApp appURL: URL = defaultAppURL) -> String? {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard
            let data = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let version = plist["CFBundleShortVersionString"] as? String,
            isChromeVersion(version)
        else { return nil }
        return version
    }

    static func isChromeVersion(_ version: String) -> Bool {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }
}
