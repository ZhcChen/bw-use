import AppKit

/// 退出应用时的处理：有浏览器在运行时先询问，确认后关闭全部浏览器再退出。
///
/// 代理转发与指纹注入都在应用进程里，应用退出后浏览器会失去代理、直连本机网络，所以不提供「保持运行并退出」。
@MainActor
public enum AppTermination {
    private static weak var runtime: BrowserRuntime?

    static func register(_ runtime: BrowserRuntime) {
        self.runtime = runtime
    }

    /// 由 App 的 `applicationShouldTerminate` 调用。
    public static func shouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard let runtime, !runtime.states.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "关闭全部浏览器并退出？"
        alert.informativeText = "还有 \(runtime.states.count) 个浏览器在运行。代理转发与指纹注入依赖 bw-use，退出后浏览器会失去代理，所以会先关闭它们。"
        alert.addButton(withTitle: "关闭并退出")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task { @MainActor in
            await runtime.stopAll()
            app.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
