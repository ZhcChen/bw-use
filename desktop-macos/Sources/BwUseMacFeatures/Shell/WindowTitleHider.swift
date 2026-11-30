import AppKit
import SwiftUI

/// 隐藏窗口标题文字：各页面在工具栏里自己画标题（与设计稿一致），窗口标题仍保留给「窗口」菜单使用。
/// SwiftUI 每次更新 navigationTitle 都会把标题重新设为可见，所以监听标题变化后再隐藏。
struct WindowTitleHider: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { TitleHidingView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class TitleHidingView: NSView {
        private var observations: [NSKeyValueObservation] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observations = []
            guard let window else { return }
            window.titleVisibility = .hidden
            observations = [
                window.observe(\.title) { window, _ in Self.rehide(window) },
                window.observe(\.titleVisibility) { window, _ in Self.rehide(window) },
            ]
        }

        /// KVO 回调在修改属性的线程（主线程）上触发；推迟到下一轮再改，避免和 SwiftUI 的本次更新互相覆盖。
        nonisolated private static func rehide(_ window: NSWindow) {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
                }
            }
        }
    }
}
