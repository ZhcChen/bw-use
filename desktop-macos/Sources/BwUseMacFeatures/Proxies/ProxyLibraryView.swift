import SwiftUI

/// 代理库：保存常用代理，新建 / 编辑浏览器时直接选用。
struct ProxyLibraryView: View {
    @ObservedObject var model: BrowserLibraryModel
    @State private var selection: Set<SavedProxy.ID> = []
    @State private var editing: ProxyEditTarget?
    @State private var pendingDeletion: Set<SavedProxy.ID> = []

    var body: some View {
        VStack(spacing: 0) {
            if model.savedProxies.isEmpty {
                empty
            } else {
                table
                statusBar
            }
        }
        .navigationTitle("代理库")
        .toolbar { toolbar }
        .background(WindowTitleHider())
        .sheet(item: $editing) { target in
            ProxyEditSheet(model: model, target: target)
        }
        .confirmationDialog(
            pendingDeletion.count > 1 ? "删除 \(pendingDeletion.count) 个代理？" : "删除这个代理？",
            isPresented: Binding(get: { !pendingDeletion.isEmpty }, set: { if !$0 { pendingDeletion = [] } }),
            titleVisibility: .visible
        ) {
            Button("删除", role: .destructive) {
                let ids = pendingDeletion
                model.attempt { try model.deleteSavedProxies(ids: ids) }
                selection.subtract(ids)
            }
        } message: {
            Text("只从代理库移除，已经使用这条代理的浏览器保留各自的代理配置。")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 10) {
                Text("代理库").font(.system(size: 15, weight: .semibold))
                Text("保存常用代理，创建浏览器时直接选用").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(.leading, 4)
        }
        .hidingSharedBackground()
        FlexibleToolbarSpacer()
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 8) {
                Button {
                    Task { await model.checkSavedProxies(Set(model.savedProxies.map(\.id))) }
                } label: {
                    Label("全部测试", systemImage: "bolt")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.05)))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .disabled(model.savedProxies.isEmpty || !model.checkingProxyIDs.isEmpty)
                Button { editing = .create } label: {
                    Label("添加代理", systemImage: "plus").labelStyle(.titleAndIcon)
                }
                .buttonStyle(PrimaryToolbarButtonStyle())
            }
            .padding(.trailing, 4)
        }
        .hidingSharedBackground()
    }

    private var table: some View {
        Table(model.savedProxies, selection: $selection) {
            TableColumn("名称") { proxy in
                Text(proxy.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .width(min: 120, ideal: 180)
            TableColumn("类型") { proxy in
                Text(proxy.config.scheme.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5)
                    .frame(height: 17)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.14)))
            }
            .width(min: 60, ideal: 70)
            TableColumn("地址") { proxy in
                Text(verbatim: proxy.config.endpoint).font(.system(size: 12, design: .monospaced)).lineLimit(1).textSelection(.enabled)
            }
            .width(min: 140, ideal: 190)
            TableColumn("认证") { proxy in
                if proxy.config.hasAuth {
                    Label(proxy.config.username.isEmpty ? "仅密码" : proxy.config.username, systemImage: "lock")
                        .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text("无").foregroundStyle(.secondary)
                }
            }
            .width(min: 80, ideal: 110)
            TableColumn("出口 IP / 地区") { proxy in
                ProxyCheckCell(status: model.savedProxyChecks[proxy.id], checking: model.checkingProxyIDs.contains(proxy.id))
            }
            .width(min: 140, ideal: 190)
            TableColumn("使用中") { proxy in
                let count = model.usageCount(of: proxy)
                Text(count == 0 ? "—" : "\(count) 个").foregroundStyle(.secondary).monospacedDigit()
            }
            .width(min: 50, ideal: 60)
            TableColumn("操作") { proxy in
                HStack(spacing: 4) {
                    Button("测试") { Task { await model.checkSavedProxies([proxy.id]) } }
                        .controlSize(.small)
                        .disabled(model.checkingProxyIDs.contains(proxy.id))
                    Button { editing = .edit(proxy) } label: { Image(systemName: "square.and.pencil") }
                        .buttonStyle(.borderless)
                        .help("编辑")
                    Button { pendingDeletion = [proxy.id] } label: { Image(systemName: "trash").foregroundStyle(Theme.red) }
                        .buttonStyle(.borderless)
                        .help("删除")
                }
            }
            .width(min: 120, ideal: 130)
        }
        .contextMenu(forSelectionType: SavedProxy.ID.self) { ids in
            if ids.count == 1, let id = ids.first, let proxy = model.savedProxies.first(where: { $0.id == id }) {
                Button("编辑…") { editing = .edit(proxy) }
            }
            if !ids.isEmpty {
                Button(ids.count > 1 ? "测试 \(ids.count) 个" : "测试") { Task { await model.checkSavedProxies(ids) } }
                Divider()
                Button(ids.count > 1 ? "删除 \(ids.count) 个…" : "删除…", role: .destructive) { pendingDeletion = ids }
            }
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first, let proxy = model.savedProxies.first(where: { $0.id == id }) { editing = .edit(proxy) }
        }
        .onDeleteCommand { if !selection.isEmpty { pendingDeletion = selection } }
    }

    private var statusBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 14) {
                Text("共 \(model.savedProxies.count) 个代理")
                Spacer()
                Text("密码保存在本机数据目录的数据库中")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .frame(height: 30)
        }
    }

    private var empty: some View {
        VStack(spacing: 0) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Color.accentColor)
                .frame(width: 64, height: 64)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.accentColor.opacity(0.12)))
                .padding(.bottom, 14)
            Text("代理库是空的").font(.title3.weight(.semibold)).padding(.bottom, 6)
            Text("把常用代理存进来，新建或编辑浏览器时可以直接选用。从旧版导入时代理库也会一起导入。")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380).padding(.bottom, 16)
            Button { editing = .create } label: { Label("添加代理", systemImage: "plus") }
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ProxyCheckCell: View {
    let status: ExitStatus?
    let checking: Bool

    var body: some View {
        if checking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("测试中").font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
        } else {
            switch status {
            case .ok(let check):
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: check.ip).font(.system(size: 12, design: .monospaced)).lineLimit(1).textSelection(.enabled)
                    Text("\(check.placeLabel.isEmpty ? "未知地区" : check.placeLabel) · \(check.latencyMs) ms")
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            case .failed(let message, _):
                VStack(alignment: .leading, spacing: 2) {
                    Text("不可用").font(.system(size: 12.5)).foregroundStyle(Theme.red)
                    Text(message).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                .help(message)
            case nil:
                Text("未测试").foregroundStyle(.tertiary)
            }
        }
    }
}

enum ProxyEditTarget: Identifiable {
    case create
    case edit(SavedProxy)

    var id: String {
        switch self {
        case .create: "create"
        case .edit(let proxy): proxy.id
        }
    }
}

/// 添加 / 编辑代理库条目。
struct ProxyEditSheet: View {
    @ObservedObject var model: BrowserLibraryModel
    let target: ProxyEditTarget
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var config = ProxyConfig(scheme: .http, host: "", port: ProxyScheme.http.defaultPort)
    @State private var paste = ""
    @State private var message: String?
    @State private var test: ExitStatus?
    @State private var testing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isEditing ? "编辑代理" : "添加代理").font(.system(size: 15, weight: .semibold))
                Text("可以直接粘贴代理串，自动拆分到下面各项。").font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 10)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                row("代理串") {
                    HStack(spacing: 6) {
                        TextField("代理串", text: $paste, prompt: Text("IP:端口:用户名:密码 或 socks5://用户:密码@主机:端口"))
                            .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                            .onSubmit(applyPaste)
                        Button("识别", action: applyPaste).controlSize(.small)
                            .disabled(paste.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                row("名称") { TextField("名称", text: $name, prompt: Text("例如：美西住宅 01")).textFieldStyle(.roundedBorder) }
                row("类型") {
                    SegmentedChoice(selection: $config.scheme, options: ProxyScheme.allCases.map { SegmentOption(value: $0, title: $0.label) })
                }
                row("地址") {
                    HStack(spacing: 8) {
                        TextField("主机", text: $config.host, prompt: Text("IP 或域名")).textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        Text("端口").font(.system(size: 12)).foregroundStyle(.secondary)
                        TextField("端口", value: $config.port, format: .number.grouping(.never)).textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced)).frame(width: 72)
                    }
                }
                row("用户名") { TextField("用户名", text: $config.username, prompt: Text("可选")).textFieldStyle(.roundedBorder) }
                row("密码") { SecureField("密码", text: $config.password, prompt: Text("可选")).textFieldStyle(.roundedBorder) }
            }
            .padding(.horizontal, 20)

            Group {
                if testing {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("测试中…").foregroundStyle(.secondary) }
                } else if case .ok(let check) = test {
                    Label("测试通过 · \(check.ip) · \(check.placeLabel) · \(check.latencyMs) ms", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.green)
                } else if case .failed(let text, _) = test {
                    Label(text, systemImage: "xmark.circle.fill").foregroundStyle(Theme.red)
                } else if let message {
                    Label(message, systemImage: "exclamationmark.circle.fill").foregroundStyle(Theme.red)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 20).padding(.top, 12)

            HStack(spacing: 8) {
                Button(action: runTest) { Label("测试", systemImage: "bolt") }
                    .disabled(testing || config.host.trimmingCharacters(in: .whitespaces).isEmpty)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存", action: save).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || config.host.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 16)
        }
        .frame(width: 540)
        .onAppear {
            if case .edit(let proxy) = target {
                name = proxy.name
                config = proxy.config
            }
        }
        .onChange(of: config) { _ in test = nil; message = nil }
    }

    private var isEditing: Bool {
        if case .edit = target { return true }
        return false
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        GridRow {
            Text(label).font(.system(size: 12.5)).foregroundStyle(.secondary).frame(width: 64, alignment: .trailing)
            content()
        }
    }

    private func applyPaste() {
        guard let parsed = ProxyParser.parse(paste, defaultScheme: config.scheme) else {
            message = "无法识别，支持 IP:端口、IP:端口:用户名:密码 或 协议://用户名:密码@主机:端口"
            return
        }
        config = parsed
        if name.trimmingCharacters(in: .whitespaces).isEmpty { name = parsed.endpoint }
        paste = ""
        message = nil
    }

    private func runTest() {
        testing = true
        let current = config
        Task {
            do { test = .ok(try await model.testProxy(current)) } catch { test = .failed(message: error.localizedDescription, at: Date()) }
            testing = false
        }
    }

    private func save() {
        do {
            switch target {
            case .create: try model.createSavedProxy(name: name, config: config)
            case .edit(let proxy): try model.updateSavedProxy(id: proxy.id, name: name, config: config)
            }
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}
