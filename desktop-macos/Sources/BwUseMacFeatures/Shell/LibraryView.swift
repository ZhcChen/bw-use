import SwiftUI

/// 分组名称弹窗的用途。
enum GroupSheetMode: Identifiable {
    case create
    case rename(BrowserGroup)

    var id: String {
        switch self {
        case .create: "create"
        case .rename(let group): "rename-\(group.id)"
        }
    }
}

/// 侧边栏 + 浏览器列表，统一管理弹窗与确认框。
struct LibraryView: View {
    @ObservedObject var model: BrowserLibraryModel
    /// 启动参数 `--import-from <目录>`：启动后直接打开导入向导并扫描该目录（无需经系统选择面板）。
    var importFrom: URL?
    @State private var handledImportFrom = false
    @State private var editorRoute: BrowserEditorRoute?
    @State private var groupSheet: GroupSheetMode?
    /// 从编辑页新建分组时，创建后把分组回填到编辑页。
    @State private var onGroupCreated: ((BrowserGroup) -> Void)?
    @State private var pendingGroupDeletion: BrowserGroup?
    @State private var showsLegacyImport = false

    var body: some View {
        NavigationSplitView {
            SidebarView(
                model: model,
                onNewBrowser: { editorRoute = .create },
                onNewGroup: newGroup,
                onRenameGroup: { groupSheet = .rename($0) },
                onDeleteGroup: { pendingGroupDeletion = $0 }
            )
            // 编辑页有未保存内容时不能切走，先锁住侧边栏，从编辑页的返回 / 取消离开
            .disabled(editorRoute != nil)
            .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 320)
            // 侧边栏开关属于侧边栏这一栏的工具栏，要加在这一栏上才能去掉
            .hidingSidebarToggle()
        } detail: {
            if model.sidebarSelection == .proxies {
                ProxyLibraryView(model: model)
            } else if model.sidebarSelection == .settings {
                SettingsView(model: model, onImportLegacy: { showsLegacyImport = true })
            } else if let route = editorRoute {
                BrowserEditorView(
                    model: model,
                    route: route,
                    onClose: { editorRoute = nil },
                    onNewGroup: { handler in
                        onGroupCreated = handler
                        groupSheet = .create
                    },
                    onRenameGroup: { groupSheet = .rename($0) },
                    onDeleteGroup: { pendingGroupDeletion = $0 }
                )
                .id(route)
            } else {
                BrowserListView(
                    model: model,
                    onNewBrowser: { editorRoute = .create },
                    onEdit: { editorRoute = .edit($0) },
                    onDuplicate: { editorRoute = .duplicate($0) },
                    onImportLegacy: { showsLegacyImport = true }
                )
            }
        }
        .background(WindowTitleHider())
        .sheet(isPresented: $showsLegacyImport) {
            LegacyImportSheet(model: model, initialDirectory: handledImportFrom ? importFrom : nil)
        }
        .onAppear {
            if importFrom != nil, !handledImportFrom {
                handledImportFrom = true
                showsLegacyImport = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bwUseShowLegacyImport)) { _ in
            // 编辑页有未保存内容时不打断
            if editorRoute == nil { showsLegacyImport = true }
        }
        .sheet(item: $groupSheet, onDismiss: { onGroupCreated = nil }) { mode in
            GroupNameSheet(model: model, mode: mode, onCreated: onGroupCreated)
        }
        .confirmationDialog(
            pendingGroupDeletion.map { "删除分组「\($0.name)」？" } ?? "",
            isPresented: Binding(get: { pendingGroupDeletion != nil }, set: { if !$0 { pendingGroupDeletion = nil } }),
            titleVisibility: .visible,
            presenting: pendingGroupDeletion
        ) { group in
            Button("删除分组", role: .destructive) {
                model.attempt { try model.deleteGroup(id: group.id) }
            }
        } message: { group in
            let count = model.counts.count(for: group.id)
            Text(count > 0 ? "分组里的 \(count) 个浏览器不会被删除，会变为未分组。" : "这个分组里没有浏览器。")
        }
        .alert(
            "操作失败",
            isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
        ) {
            Button("好") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private func newGroup() {
        onGroupCreated = nil
        groupSheet = .create
    }
}
