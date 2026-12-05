import AppKit
import SwiftUI

struct SidebarView: View {
    @ObservedObject var model: BrowserLibraryModel
    let onNewBrowser: () -> Void
    let onNewGroup: () -> Void
    let onRenameGroup: (BrowserGroup) -> Void
    let onDeleteGroup: (BrowserGroup) -> Void

    var body: some View {
        let counts = model.counts
        List(selection: $model.sidebarSelection) {
            Label("全部浏览器", systemImage: "globe")
                .badge(counts.total)
                .tag(SidebarItem.allBrowsers)

            Section {
                ForEach(model.groups) { group in
                    Label {
                        Text(group.name)
                    } icon: {
                        GroupDot(color: Color(hex: group.colorHex))
                    }
                    .badge(counts.count(for: group.id))
                    .tag(SidebarItem.group(group.id))
                    .contextMenu {
                        Button("重命名…") { onRenameGroup(group) }
                        Button("新建分组…", action: onNewGroup)
                        Divider()
                        Button("删除分组…", role: .destructive) { onDeleteGroup(group) }
                    }
                }
                Label {
                    Text("未分组")
                } icon: {
                    GroupDot(color: .secondary)
                }
                .badge(counts.ungrouped)
                .tag(SidebarItem.ungrouped)
                .contextMenu {
                    Button("新建分组…", action: onNewGroup)
                }
            } header: {
                HStack {
                    Text("分组")
                    Spacer()
                    Menu {
                        GroupManageMenuItems(
                            groups: model.groups,
                            onNewGroup: onNewGroup,
                            onRenameGroup: onRenameGroup,
                            onDeleteGroup: onDeleteGroup
                        )
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    // borderlessButton 样式会忽略标签自身的颜色，按钮整体染成次要色，与「分组」标题一致
                    .tint(.secondary)
                    .foregroundColor(.secondary)
                    .fixedSize()
                    // 与下方分组行右侧的数量对齐（数量离侧边栏右边缘还有一段内边距）
                    .frame(width: 16, height: 16)
                    .padding(.trailing, 13)
                    .help("管理分组")
                    .accessibilityLabel("管理分组")
                }
                .accessibilityElement(children: .contain)
            }

            // 以下入口按设计稿先摆出来，功能上线前不可选
            Section("工具") {
                Label("代理库", systemImage: "point.3.connected.trianglepath.dotted")
                    .badge(model.savedProxies.count)
                    .tag(SidebarItem.proxies)
                ComingSoonRow(title: "临时浏览器", systemImage: "bolt")
                ComingSoonRow(title: "日志", systemImage: "doc.text")
            }
            Section("应用") {
                Label("设置", systemImage: "gearshape")
                    .tag(SidebarItem.settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                SidebarBrand()
                Button(action: onNewBrowser) {
                    Label("新建浏览器", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help("新建浏览器（⌘N）")
            }
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 8)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarFooter(running: model.runningIDs.count)
        }
    }
}

/// 管理分组菜单（侧边栏齿轮、编辑页「管理分组」共用）。
struct GroupManageMenuItems: View {
    let groups: [BrowserGroup]
    let onNewGroup: () -> Void
    let onRenameGroup: (BrowserGroup) -> Void
    let onDeleteGroup: (BrowserGroup) -> Void

    var body: some View {
        Button("新建分组…", action: onNewGroup)
        if !groups.isEmpty {
            Divider()
            ForEach(groups) { group in
                Menu(group.name) {
                    Button("重命名…") { onRenameGroup(group) }
                    Button("删除分组…", role: .destructive) { onDeleteGroup(group) }
                }
            }
        }
    }
}

/// 应用图标 + 名称。
private struct SidebarBrand: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
            Text("bw-use")
                .font(.system(size: 14, weight: .semibold))
        }
        .padding(.leading, 6)
        .accessibilityElement(children: .combine)
    }
}

/// 暂不可用的导航项：没有 tag，所以不能被选中。
private struct ComingSoonRow: View {
    let title: String
    let systemImage: String

    var body: some View {
        // 侧边栏的图标默认染强调色，这里图标与文字一起置灰，看起来才是「不可用」
        Label {
            Text(title).foregroundStyle(.secondary)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.secondary)
        }
        .opacity(0.7)
            .help(Theme.comingSoon)
            .accessibilityHint(Theme.comingSoon)
    }
}

/// 分组圆点：占满一个图标宽度，让分组名与上方导航项文字对齐。
struct GroupDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .frame(width: 16, height: 16)
    }
}

private struct SidebarFooter: View {
    let running: Int

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 6) {
                Circle()
                    .fill(running > 0 ? Theme.green : Color.secondary.opacity(0.5))
                    .frame(width: 6, height: 6)
                Text("\(running) 个运行中")
                    .lineLimit(1)
                    .fixedSize()
                Spacer()
                Text(verbatim: Self.version)
                    .foregroundStyle(.tertiary)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 18)
            .frame(height: 30)
        }
    }

    private static let version: String = {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return short.map { "v\($0)" } ?? ""
    }()
}
