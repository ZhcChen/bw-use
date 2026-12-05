import AppKit
import SwiftUI

struct BrowserListView: View {
    @ObservedObject var model: BrowserLibraryModel
    let onNewBrowser: () -> Void
    let onEdit: (BrowserProfile.ID) -> Void
    let onDuplicate: (BrowserProfile.ID) -> Void
    let onImportLegacy: () -> Void
    @State private var pendingDeletion: Set<BrowserProfile.ID> = []
    @FocusState private var searchFocused: Bool

    var body: some View {
        let rows = model.visibleBrowsers
        VStack(spacing: 0) {
            if model.browsers.isEmpty {
                emptyState(.noBrowsers)
            } else {
                filterBar
                Divider()
                Group {
                    if let state = model.emptyState {
                        emptyState(state)
                    } else {
                        table(rows)
                    }
                }
                .overlay(alignment: .bottom) {
                    if !model.tableSelection.isEmpty {
                        bulkBar
                            .padding(.bottom, 18)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(response: 0.32, dampingFraction: 0.86), value: model.tableSelection.isEmpty)
                statusBar(visible: rows.count)
            }
        }
        .navigationTitle(model.scopeTitle)
        .toolbar { toolbar }
        .background { shortcuts }
        .background(WindowTitleHider())
        .confirmationDialog(
            pendingDeletion.count > 1 ? "删除 \(pendingDeletion.count) 个浏览器？" : "删除这个浏览器？",
            isPresented: Binding(get: { !pendingDeletion.isEmpty }, set: { if !$0 { pendingDeletion = [] } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                let ids = pendingDeletion
                model.attempt { try model.deleteBrowsers(ids: ids) }
            }
        } message: {
            Text("浏览器的配置会被删除，无法恢复。")
        }
    }

    // MARK: 顶栏

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            let counts = model.scopeCounts
            HStack(spacing: 12) {
                Text(model.scopeTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                SegmentedChoice(selection: $model.listTab, options: [
                    SegmentOption(value: .all, title: "全部", count: counts.all),
                    SegmentOption(value: .running, title: "运行中", count: counts.running),
                ])
            }
            .padding(.leading, 4)
        }
        .hidingSharedBackground()
        FlexibleToolbarSpacer()
        // 搜索、刷新、新建放在同一项里自己排版：macOS 26 起相邻的工具栏项会被合进同一块玻璃底，
        // 主按钮的蓝底叠在玻璃上很突兀，所以整组去掉共享背景，按设计稿各自绘制。
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 8) {
                ToolbarSearchField(text: $model.searchText, focus: $searchFocused)
                Button {
                    model.reload()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(ToolbarIconButtonStyle())
                .help("刷新列表")
                .accessibilityLabel("刷新列表")
                Button(action: onNewBrowser) {
                    Label("新建", systemImage: "plus")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(PrimaryToolbarButtonStyle())
                .help("新建浏览器（⌘N）")
            }
            .padding(.trailing, 4)
        }
        .hidingSharedBackground()
    }

    /// 不可见按钮承接快捷键：表格本身不会把这些按键转成命令。
    private var shortcuts: some View {
        ZStack {
            Button("新建浏览器", action: onNewBrowser)
                .keyboardShortcut("n", modifiers: .command)
            Button("搜索", action: focusSearch)
                .keyboardShortcut("f", modifiers: .command)
            Button("编辑所选浏览器") { if let id = singleSelection { onEdit(id) } }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(singleSelection == nil)
            Button("复制为新浏览器") { if let id = singleSelection { onDuplicate(id) } }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(singleSelection == nil)
            Button("删除所选浏览器", action: requestDeleteSelection)
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.tableSelection.isEmpty)
        }
        .hidden()
    }

    /// 工具栏里的输入框不响应 FocusState（工具栏单独托管），直接让 AppKit 输入框成为第一响应者。
    private func focusSearch() {
        searchFocused = true
        guard let window = NSApp.keyWindow, let root = window.contentView?.superview,
              let field = Self.textField(placeholder: ToolbarSearchField.prompt, in: root) else { return }
        window.makeFirstResponder(field)
    }

    private static func textField(placeholder: String, in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable,
           field.placeholderString == placeholder || field.placeholderAttributedString?.string == placeholder {
            return field
        }
        for subview in view.subviews {
            if let field = textField(placeholder: placeholder, in: subview) { return field }
        }
        return nil
    }

    private var singleSelection: BrowserProfile.ID? {
        model.tableSelection.count == 1 ? model.tableSelection.first : nil
    }

    // MARK: 筛选条与批量条

    private var filterBar: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("系统", selection: $model.osFilter) {
                    Text("全部系统").tag(BrowserOS?.none)
                    Divider()
                    ForEach(BrowserOS.allCases) { os in
                        Text(os.label).tag(Optional(os))
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                ChipLabel(title: "系统", value: model.osFilter?.label)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(model.osFilter.map { "系统：\($0.label)" } ?? "系统")

            Button {} label: { ChipLabel(title: "代理") }
                .buttonStyle(.plain)
                .comingSoon()
            Button {} label: { ChipLabel(title: "状态") }
                .buttonStyle(.plain)
                .comingSoon()

            if model.hasActiveFilters {
                Button("清除筛选") { model.osFilter = nil }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
            }

            Spacer()

            Menu {
                Picker("排序", selection: $model.sortOrder) {
                    ForEach(BrowserSortOrder.allCases) { order in
                        Text(order.label).tag(order)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Label(model.sortOrder.label, systemImage: "arrow.up.arrow.down")
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("排序方式")
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
    }

    /// 选中浏览器后浮在列表底部的批量操作条。
    private var bulkBar: some View {
        HStack(spacing: 2) {
            Text("已选 \(model.tableSelection.count) 个")
                .font(.system(size: 12.5, weight: .medium))
                .monospacedDigit()
                .padding(.horizontal, 10)
            BarDivider()
            Button {
                let ids = model.tableSelection
                Task { await model.launch(ids) }
            } label: { Label("启动", systemImage: "play.fill") }
                .disabled(model.tableSelection.allSatisfy { model.runState(of: $0) != nil })
            Button {
                let ids = model.tableSelection
                Task { await model.stop(ids) }
            } label: { Label("停止", systemImage: "stop.fill") }
                .disabled(model.tableSelection.allSatisfy { model.runState(of: $0) == nil })
            Menu {
                MoveToGroupItems(model: model, ids: model.tableSelection)
            } label: {
                Label("移动到分组", systemImage: "folder")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            Button(action: requestDeleteSelection) {
                Label("删除", systemImage: "trash")
                    .foregroundStyle(Theme.red)
            }
            BarDivider()
            Button {
                model.tableSelection = []
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .help("取消选择（Esc）")
            .accessibilityLabel("取消选择")
        }
        .buttonStyle(FloatingBarButtonStyle())
        .padding(.horizontal, 6)
        .frame(height: 40)
        .background(Capsule().fill(Theme.floatingBackground))
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }

    // MARK: 表格

    /// 低于此宽度时，表格只保留主要列，避免操作列被挤出可视区域
    private static let compactTableWidth: CGFloat = 1080

    private func table(_ rows: [BrowserProfile]) -> some View {
        GeometryReader { proxy in
            if proxy.size.width < Self.compactTableWidth {
                configuredTable(Table(rows, selection: $model.tableSelection) {
                    nameColumn
                    statusColumn
                    groupColumn
                    localeColumn
                    actionColumn
                })
            } else {
                configuredTable(Table(rows, selection: $model.tableSelection) {
                    nameColumn
                    statusColumn
                    groupColumn
                    proxyColumn
                    exitIPColumn
                    kernelColumn
                    localeColumn
                    resolutionColumn
                    lastOpenedColumn
                    actionColumn
                })
            }
        }
    }

    private func configuredTable(_ table: some View) -> some View {
        table
            .tableStyle(.inset(alternatesRowBackgrounds: false))
            .contextMenu(forSelectionType: BrowserProfile.ID.self) { ids in
                if ids.isEmpty {
                    Button("新建浏览器…", action: onNewBrowser)
                } else {
                    rowMenu(ids)
                }
            } primaryAction: { ids in
                if ids.count == 1, let id = ids.first { onEdit(id) }
            }
            .onDeleteCommand(perform: requestDeleteSelection)
            .onExitCommand { model.tableSelection = [] }
            .modifier(BulkBarClearance(isActive: !model.tableSelection.isEmpty))
    }

    private var nameColumn: some TableColumnContent<BrowserProfile, Never> {
        TableColumn("浏览器") { browser in
            HStack(spacing: 10) {
                Toggle("选择", isOn: selectionBinding(browser.id))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                BrowserNameCell(browser: browser)
            }
        }
        .width(min: 190, ideal: 220)
    }

    private var statusColumn: some TableColumnContent<BrowserProfile, Never> {
        TableColumn("状态") { browser in
            if model.checkingIDs.contains(browser.id), model.runState(of: browser.id) == nil {
                StatusPill(title: "检测中", color: .orange)
            } else {
                switch model.runState(of: browser.id) {
                case .running: StatusPill(title: "运行中", color: Theme.green)
                case .launching: StatusPill(title: "启动中", color: .orange)
                case .stopping: StatusPill(title: "停止中", color: .orange)
                case nil: StatusPill(title: "已停止", color: .secondary)
                }
            }
        }
        .width(min: 72, ideal: 78)
    }

    private var groupColumn: some TableColumnContent<BrowserProfile, Never> {
        TableColumn("分组") { browser in
            GroupTag(group: model.group(id: browser.groupID))
        }
        .width(min: 80, ideal: 86)
    }

    private var proxyColumn: some TableColumnContent<BrowserProfile, Never> {
        TableColumn("代理") { browser in
            if let proxy = browser.proxy {
                VStack(alignment: .leading, spacing: 2) {
                    Text(proxy.scheme.label)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 4)
                        .frame(height: 15)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.14)))
                    Text(verbatim: proxy.endpoint)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(proxy.username.isEmpty ? proxy.endpoint : "\(proxy.endpoint) · 用户名 \(proxy.username)")
            } else {
                Text("直连").foregroundStyle(.secondary)
            }
        }
        .width(min: 64, ideal: 150)
    }

    private var exitIPColumn: some TableColumnContent<BrowserProfile, Never> {
        TableColumn("出口 IP / 地区") { browser in
            ExitCell(browser: browser, checking: model.checkingIDs.contains(browser.id))
        }
        .width(min: 120, ideal: 170)
    }

    private var kernelColumn: some TableColumnContent<BrowserProfile, Never> {
        let chrome = "Chrome \(model.chromeVersion.split(separator: ".").first ?? "")"
        return TableColumn("内核") { browser in
            TwoLineCell(title: chrome, detail: browser.fingerprint?.platform ?? FingerprintGenerator.platform(for: browser.os))
        }
        .width(min: 80, ideal: 96)
    }

    private var localeColumn: some TableColumnContent<BrowserProfile, Never> {
        TableColumn("语言 / 时区") { browser in
            TwoLineCell(title: browser.language, detail: browser.fingerprint?.timezone ?? "—")
        }
        .width(min: 96, ideal: 110)
    }

    private var resolutionColumn: some TableColumnContent<BrowserProfile, Never> {
        TableColumn("分辨率") { browser in
            Text(browser.fingerprint?.resolution ?? "—")
                .font(.system(size: 12).monospacedDigit())
        }
        .width(min: 72, ideal: 78)
    }

    private var lastOpenedColumn: some TableColumnContent<BrowserProfile, Never> {
        TableColumn("最近打开") { browser in
            LastOpenedCell(browser: browser)
        }
        .width(min: 72, ideal: 80)
    }

    private var actionColumn: some TableColumnContent<BrowserProfile, Never> {
        TableColumn("操作") { browser in
            actionCell(browser)
        }
        .width(min: 130, ideal: 132)
    }
    private func actionCell(_ browser: BrowserProfile) -> some View {
        HStack(spacing: 2) {
            RunButton(state: model.runState(of: browser.id), checking: model.checkingIDs.contains(browser.id)) {
                let id = browser.id
                if model.runState(of: id) == nil {
                    Task { await model.launch([id]) }
                } else {
                    Task { await model.stop([id]) }
                }
            }
            .padding(.trailing, 4)

            Button {
                onEdit(browser.id)
            } label: {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 12.5))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("编辑")
            .accessibilityLabel("编辑")

            Menu {
                rowMenu([browser.id])
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 24, height: 24)
            .help("更多")
            .accessibilityLabel("更多")
        }
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func rowMenu(_ ids: Set<BrowserProfile.ID>) -> some View {
        let stopped = ids.filter { model.runState(of: $0) == nil }
        let active = ids.subtracting(stopped)
        if !stopped.isEmpty {
            Button(ids.count > 1 ? "启动 \(stopped.count) 个" : "启动") { Task { await model.launch(stopped) } }
        }
        if !active.isEmpty {
            Button(ids.count > 1 ? "停止 \(active.count) 个" : "停止") { Task { await model.stop(active) } }
        }
        Button(ids.count > 1 ? "检测 \(ids.count) 个的出口 IP" : "检测出口 IP") { Task { await model.checkExit(ids) } }
            .disabled(ids.allSatisfy { model.checkingIDs.contains($0) })
        Divider()
        if ids.count == 1, let id = ids.first {
            Button("编辑…") { onEdit(id) }
                .keyboardShortcut("e", modifiers: .command)
            Button("复制为新浏览器") { onDuplicate(id) }
                .keyboardShortcut("d", modifiers: .command)
            Divider()
        }
        Menu("移动到分组") {
            MoveToGroupItems(model: model, ids: ids)
        }
        if ids.count == 1, let id = ids.first {
            let profile = model.paths.profilesDirectory.appendingPathComponent(id, isDirectory: true)
            Button("在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([profile])
            }
            .disabled(!FileManager.default.fileExists(atPath: profile.path))
        }
        Button("清除缓存") {}
            .disabled(true)
        Divider()
        Button(ids.count > 1 ? "删除 \(ids.count) 个浏览器…" : "删除…", role: .destructive) {
            pendingDeletion = ids
        }
        .keyboardShortcut(.delete, modifiers: .command)
    }

    private func selectionBinding(_ id: BrowserProfile.ID) -> Binding<Bool> {
        Binding(
            get: { model.tableSelection.contains(id) },
            set: { isOn in
                if isOn { model.tableSelection.insert(id) } else { model.tableSelection.remove(id) }
            }
        )
    }

    // MARK: 空状态与状态栏

    private func emptyState(_ state: BrowserListEmptyState) -> some View {
        BrowserEmptyStateView(
            state: state,
            onNewBrowser: onNewBrowser,
            onImportLegacy: onImportLegacy,
            onClearSearch: { model.searchText = "" },
            onShowAll: { model.listTab = .all },
            onClearFilters: { model.osFilter = nil }
        )
    }

    private func statusBar(visible: Int) -> some View {
        let filtered = !model.query.trimmedSearch.isEmpty || model.hasActiveFilters || model.listTab == .running
        let path = (model.paths.dataDirectory.path as NSString).abbreviatingWithTildeInPath
        return VStack(spacing: 0) {
            Divider()
            HStack(spacing: 14) {
                Text(filtered ? "找到 \(visible) 个" : "共 \(visible) 个浏览器")
                Text("\(model.runningIDs.count) 个运行中")
                Spacer()
                if model.paths.identity.isDevelopment {
                    Text("开发版")
                        .foregroundStyle(.orange)
                        .help("开发版（\(model.paths.identity.bundleIdentifier)）的数据与正式版完全分开")
                }
                if model.paths.isOverridden {
                    Text("测试数据目录")
                        .foregroundStyle(.orange)
                        .help("数据目录由 BW_USE_DATA_DIR 指定")
                }
                Button {
                    NSWorkspace.shared.open(model.paths.dataDirectory)
                } label: {
                    Text("数据目录 \(path)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help("在访达中打开数据目录")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 30)
        }
    }

    private func requestDeleteSelection() {
        if !model.tableSelection.isEmpty { pendingDeletion = model.tableSelection }
    }
}

private struct BarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(width: 1, height: 18)
            .padding(.horizontal, 4)
    }
}

/// 浮动操作条里的按钮：无边框，悬停时出现浅色胶囊底。
private struct FloatingBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FloatingBarButton(configuration: configuration)
    }

    private struct FloatingBarButton: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 12.5))
                .imageScale(.small)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    Capsule().fill(Color.primary.opacity(configuration.isPressed ? 0.14 : isHovered && isEnabled ? 0.08 : 0))
                )
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { isHovered = $0 }
                .animation(.easeOut(duration: 0.12), value: isHovered)
        }
    }
}

/// 顶栏搜索框：⌘F 聚焦，Esc 清空。
private struct ToolbarSearchField: View {
    static let prompt = "搜索名称、备注、编号"

    @Binding var text: String
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(Self.prompt, text: $text, prompt: Text(Self.prompt).foregroundColor(.secondary))
                .textFieldStyle(.plain)
                .focused(focus)
                .onExitCommand { text = "" }
            if text.isEmpty {
                Text("⌘F")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            } else {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 8)
        .frame(width: 230, height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.segmentTrack))
    }
}

struct MoveToGroupItems: View {
    @ObservedObject var model: BrowserLibraryModel
    let ids: Set<BrowserProfile.ID>

    var body: some View {
        ForEach(model.groups) { group in
            Button(group.name) {
                model.attempt { try model.moveBrowsers(ids: ids, toGroup: group.id) }
            }
        }
        if !model.groups.isEmpty { Divider() }
        Button("未分组") {
            model.attempt { try model.moveBrowsers(ids: ids, toGroup: nil) }
        }
    }
}

struct BrowserNameCell: View {
    let browser: BrowserProfile

    var body: some View {
        HStack(spacing: 10) {
            OSMark(os: browser.os)
            VStack(alignment: .leading, spacing: 2) {
                Text(browser.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(verbatim: browser.note.isEmpty ? "#\(browser.serial)" : "#\(browser.serial) · \(browser.note)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 8)
    }
}

private struct TwoLineCell: View {
    let title: String
    let detail: String
    var titleIsSecondary = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(titleIsSecondary ? Color.secondary : Color.primary)
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

private struct LastOpenedCell: View {
    let browser: BrowserProfile

    private static let createdFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if let opened = browser.lastOpenedAt {
                    Text(opened, format: .relative(presentation: .named))
                } else {
                    Text("从未打开").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12.5))
            .lineLimit(1)
            Text("创建 \(Self.createdFormat.string(from: browser.createdAt))")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

struct GroupTag: View {
    let group: BrowserGroup?

    var body: some View {
        if let group {
            let color = Color(hex: group.colorHex)
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(group.name).lineLimit(1)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(Capsule().fill(color.opacity(0.14)))
        } else {
            Text("未分组")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

/// 列表为空时的提示：首次启动、空分组、没有运行中、无搜索或筛选结果各不相同。
struct BrowserEmptyStateView: View {
    let state: BrowserListEmptyState
    let onNewBrowser: () -> Void
    var onImportLegacy: (() -> Void)?
    let onClearSearch: () -> Void
    let onShowAll: () -> Void
    let onClearFilters: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(isMuted ? Color.secondary : Color.accentColor)
                .frame(width: 64, height: 64)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(isMuted ? Color.secondary.opacity(0.12) : Color.accentColor.opacity(0.12))
                )
                .padding(.bottom, 14)
            Text(title)
                .font(.title3.weight(.semibold))
                .padding(.bottom, 6)
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
                .padding(.bottom, 16)
            action
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var action: some View {
        switch state {
        case .noBrowsers:
            HStack(spacing: 8) {
                if let onImportLegacy {
                    Button(action: onImportLegacy) {
                        Label("从旧版导入", systemImage: "square.and.arrow.down")
                    }
                }
                Button(action: onNewBrowser) {
                    Label("新建浏览器", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
            }
        case .emptyScope:
            Button(action: onNewBrowser) {
                Label("新建浏览器", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        case .noRunning:
            Button("查看全部", action: onShowAll)
        case .noSearchResults(let query):
            if query.isEmpty {
                Button("清除筛选", action: onClearFilters)
            } else {
                Button("清除搜索", action: onClearSearch)
            }
        }
    }

    private var isMuted: Bool {
        switch state {
        case .noSearchResults, .noRunning: true
        case .noBrowsers, .emptyScope: false
        }
    }

    private var symbol: String {
        switch state {
        case .noSearchResults: "magnifyingglass"
        case .noRunning: "play.circle"
        case .noBrowsers, .emptyScope: "globe"
        }
    }

    private var title: String {
        switch state {
        case .noBrowsers: "还没有浏览器"
        case .emptyScope: "这个分组里还没有浏览器"
        case .noRunning: "没有运行中的浏览器"
        case .noSearchResults: "没有匹配的浏览器"
        }
    }

    private var message: String {
        switch state {
        case .noBrowsers: "每个浏览器都有独立的指纹、代理和数据目录，互不影响。可以新建一个，或者把旧版 bw-use 的数据导入进来。"
        case .emptyScope: "新建一个浏览器，或者在列表里右键把已有浏览器移动到这个分组。"
        case .noRunning: "当前范围内没有正在运行的浏览器。"
        case .noSearchResults(let query):
            query.isEmpty ? "没有符合筛选条件的浏览器。" : "没有名称、备注或编号包含“\(query)”的浏览器。"
        }
    }
}

/// 浮动批量条出现时给表格底部留白，避免最后几行被遮住；macOS 13 没有 contentMargins，只能保持原样。
private struct BulkBarClearance: ViewModifier {
    let isActive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.contentMargins(.bottom, isActive ? 64 : 0, for: .scrollContent)
        } else {
            content
        }
    }
}

/// 列表行的启动 / 停止按钮（对应设计稿 `.run-btn`）。
struct RunButton: View {
    let state: BrowserRunState?
    var checking = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if checking && state == nil {
                    ProgressView().controlSize(.mini)
                    Text("检测中")
                } else {
                switch state {
                case .launching, .stopping:
                    ProgressView().controlSize(.mini)
                    Text(state == .launching ? "启动中" : "停止中")
                case .running:
                    Image(systemName: "stop.fill").imageScale(.small)
                    Text("停止")
                case nil:
                    Image(systemName: "play.fill").imageScale(.small)
                    Text("启动")
                }
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(foreground)
            .frame(width: 78, height: 24)
            .background(Capsule().fill(background))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(state == .launching || state == .stopping || (checking && state == nil))
        .help(state == nil ? "启动浏览器" : "停止浏览器")
    }

    private var foreground: Color {
        if checking && state == nil { return .orange }
        return switch state {
        case .running: Theme.red
        case .launching, .stopping: .orange
        case nil: .white
        }
    }

    private var background: Color {
        if checking && state == nil { return Color.orange.opacity(0.14) }
        return switch state {
        case .running: Theme.red.opacity(0.12)
        case .launching, .stopping: Color.orange.opacity(0.14)
        case nil: Color.accentColor
        }
    }
}

/// 列表的「出口 IP / 地区」单元格。
struct ExitCell: View {
    let browser: BrowserProfile
    let checking: Bool

    var body: some View {
        if checking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("检测中").font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
        } else {
            switch browser.exit {
            case .ok(let check):
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: check.ip)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .textSelection(.enabled)
                    HStack(spacing: 4) {
                        Text(check.placeLabel.isEmpty ? "未知地区" : check.placeLabel)
                        Text("·")
                        Text("\(check.latencyMs) ms").foregroundStyle(latencyColor(check.latencyMs))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                .help("\(check.ip) · \([check.city, check.region, check.countryCode].filter { !$0.isEmpty }.joined(separator: ", ")) · \(check.timezone) · 检测于 \(check.checkedAt.formatted(date: .abbreviated, time: .shortened))")
            case .failed(let message, _):
                VStack(alignment: .leading, spacing: 2) {
                    Text("检测失败").font(.system(size: 12.5)).foregroundStyle(Theme.red)
                    Text(message).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .help(message)
            case nil:
                VStack(alignment: .leading, spacing: 2) {
                    Text(browser.proxy == nil ? "本机网络" : "未检测").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    Text(browser.proxy == nil ? "未使用代理" : "启动时检测").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func latencyColor(_ ms: Int) -> Color {
        ms < 300 ? Theme.green : ms < 800 ? .orange : Theme.red
    }
}
