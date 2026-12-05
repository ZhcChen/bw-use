import AppKit
import BwUseMacFeatures
import SwiftUI

/// bw-use macOS 原生客户端入口。App target 只保留入口与资源，界面与逻辑都在本地包 BwUseMacFeatures。
@main
struct BwUseApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // 身份由 Bundle ID 决定：Release 为正式版 org.nsngc.bw-use，Debug 为开发版 org.nsngc.bw-use.dev
    private let paths = AppPaths.resolve(identity: .current)

    /// 启动参数 `--import-from <旧版 data 目录>`：启动后直接打开导入向导（自动化与命令行使用，免去系统选择面板）。
    private static let importFromArgument: URL? = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--import-from"), index + 1 < args.count else { return nil }
        return URL(fileURLWithPath: (args[index + 1] as NSString).expandingTildeInPath, isDirectory: true)
    }()

    var body: some Scene {
        // 单窗口应用：用 Window 而不是 WindowGroup，避免窗口恢复或「新建窗口」出现多个主窗口（⌘N 留给新建浏览器）
        Window("bw-use", id: "main") {
            RootView(paths: paths, importFrom: Self.importFromArgument)
                .frame(minWidth: 960, minHeight: 600)
        }
        .defaultSize(width: 1440, height: 900)
        // 去掉了工具栏里的侧边栏开关，菜单栏「显示」里保留「隐藏 / 显示边栏」（⌃⌘S）
        .commands {
            SidebarCommands()
            CommandGroup(after: .newItem) {
                Button("从旧版导入…") {
                    NotificationCenter.default.post(name: .bwUseShowLegacyImport, object: nil)
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 有浏览器在运行时先确认，再关闭全部浏览器后退出（见 AppTermination）。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { AppTermination.shouldTerminate(sender) }
    }
}
