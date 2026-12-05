import AppKit
import SwiftUI

/// 设置：浏览器内核、数据位置、从旧版导入、关于。
struct SettingsView: View {
    @ObservedObject var model: BrowserLibraryModel
    let onImportLegacy: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                group("浏览器内核") {
                    let chrome = model.chrome
                    let version = chrome.flatMap { ChromeLocator.version(ofApp: $0.appURL) }
                    line("Chrome 位置", detail: "启动所有浏览器使用的 Google Chrome") {
                        PathText(chrome?.appURL.path ?? "—")
                        Button("更改…", action: chooseChrome).controlSize(.small)
                        if UserDefaults.standard.string(forKey: ChromeInstallation.appPathDefaultsKey) != nil {
                            Button("恢复默认") { model.setChromeApp(nil) }.controlSize(.small)
                        }
                    }
                    line("版本", detail: chrome?.isInstalled == true ? nil : "找不到 Chrome，请先安装或更改位置") {
                        Text(version ?? "未检测到").foregroundStyle(version == nil ? Theme.red : .secondary).monospacedDigit()
                    }
                }
                group("数据") {
                    line("数据目录", detail: "数据库与全部浏览器数据") {
                        PathText(model.paths.dataDirectory.path)
                        Button("在访达中显示") { NSWorkspace.shared.open(model.paths.dataDirectory) }.controlSize(.small)
                    }
                    line("日志", detail: "启动、停止、代理检测与指纹注入的记录") {
                        PathText(model.paths.logsDirectory.path)
                        Button("在访达中显示") { NSWorkspace.shared.open(model.paths.logsDirectory) }.controlSize(.small)
                    }
                    line("从旧版导入", detail: "把旧版 bw-use（网页版）的浏览器、分组、代理库导入进来，旧数据保持不变") {
                        Button("开始导入…", action: onImportLegacy).controlSize(.small)
                    }
                }
                group("运行") {
                    line("退出应用时", detail: "代理转发与指纹注入依赖 bw-use，退出前会先关闭全部浏览器") {
                        Text("关闭全部浏览器").foregroundStyle(.secondary)
                    }
                    line("启动前检测代理", detail: "配了代理的浏览器启动前检测出口，代理不通则不启动") {
                        Text("始终开启").foregroundStyle(.secondary)
                    }
                }
                group("关于") {
                    line("bw-use", detail: "\(model.paths.identity.bundleIdentifier) · 版本 \(Self.version)") {
                        if model.paths.identity.isDevelopment { Text("开发版").foregroundStyle(.orange) }
                    }
                }
            }
            .frame(maxWidth: 660)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("设置")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Text("设置").font(.system(size: 15, weight: .semibold)).padding(.leading, 4)
            }
            .hidingSharedBackground()
        }
        .background(WindowTitleHider())
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        }
    }

    private func line<Trailing: View>(_ title: String, detail: String?, @ViewBuilder trailing: () -> Trailing) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13))
                    if let detail { Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 12)
                trailing()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            Divider().padding(.leading, 14)
        }
    }

    private func chooseChrome() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "选择 Google Chrome（或其他 Chromium 内核浏览器）"
        panel.prompt = "选择"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard ChromeInstallation(app: url).isInstalled else {
            model.errorMessage = "所选应用里找不到可执行文件：\(url.lastPathComponent)"
            return
        }
        model.setChromeApp(url)
    }
}

private struct PathText: View {
    let path: String
    init(_ path: String) { self.path = path }

    var body: some View {
        Text((path as NSString).abbreviatingWithTildeInPath)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: 300, alignment: .trailing)
            .textSelection(.enabled)
            .help(path)
    }
}
