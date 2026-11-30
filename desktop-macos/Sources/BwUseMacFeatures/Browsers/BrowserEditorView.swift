import SwiftUI

/// 编辑页的用途。
enum BrowserEditorRoute: Hashable, Identifiable {
    case create
    /// 以已有浏览器为模板新建。
    case duplicate(BrowserProfile.ID)
    case edit(BrowserProfile.ID)

    var id: String {
        switch self {
        case .create: "create"
        case .duplicate(let id): "duplicate-\(id)"
        case .edit(let id): "edit-\(id)"
        }
    }
}

/// 新建 / 编辑浏览器：左侧分区表单（标签右对齐），右侧指纹概览，底部操作栏。
struct BrowserEditorView: View {
    @ObservedObject var model: BrowserLibraryModel
    let route: BrowserEditorRoute
    let onClose: () -> Void
    /// 打开新建分组弹窗，创建成功后回调新分组。
    let onNewGroup: (@escaping (BrowserGroup) -> Void) -> Void
    let onRenameGroup: (BrowserGroup) -> Void
    let onDeleteGroup: (BrowserGroup) -> Void

    @State private var draft: BrowserDraft
    @State private var fingerprint: Fingerprint
    private let originalDraft: BrowserDraft
    private let originalFingerprint: Fingerprint
    private let serialLabel: String?

    @State private var showsAdvanced = false
    /// 切回「不使用代理」时暂存已填写的代理，再切回「自定义」时恢复。
    @State private var stashedProxy: ProxyConfig?
    @State private var proxyPaste = ""
    @State private var proxyPasteError: String?
    @State private var proxyTest: ProxyTestState = .idle

    private enum ProxyTestState: Equatable {
        case idle, testing
        case ok(ExitCheck)
        case failed(String)
    }
    @State private var errorMessage: String?
    @State private var confirmingDiscard = false
    @FocusState private var nameFocused: Bool

    /// 窗口窄到放不下时收起右侧概览。
    private static let previewWidth: CGFloat = 340
    private static let minFormWidth: CGFloat = 520

    init(
        model: BrowserLibraryModel,
        route: BrowserEditorRoute,
        onClose: @escaping () -> Void,
        onNewGroup: @escaping (@escaping (BrowserGroup) -> Void) -> Void,
        onRenameGroup: @escaping (BrowserGroup) -> Void,
        onDeleteGroup: @escaping (BrowserGroup) -> Void
    ) {
        self.model = model
        self.route = route
        self.onClose = onClose
        self.onNewGroup = onNewGroup
        self.onRenameGroup = onRenameGroup
        self.onDeleteGroup = onDeleteGroup
        var initial: BrowserDraft
        var label: String?
        switch route {
        case .create:
            initial = model.draftForNewBrowser()
        case .duplicate(let id):
            initial = model.browser(id: id).map(model.draftForDuplicating) ?? model.draftForNewBrowser()
        case .edit(let id):
            if let browser = model.browser(id: id) {
                initial = model.draftForEditing(browser)
                label = "#\(browser.serial) · \(browser.name)"
            } else {
                initial = model.draftForNewBrowser()
            }
        }
        serialLabel = label
        let fp = initial.fingerprint!
        initial.fingerprint = nil
        originalDraft = initial
        originalFingerprint = fp
        _draft = State(initialValue: initial)
        _fingerprint = State(initialValue: fp)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ScrollView {
                        form
                            .padding(.horizontal, 28)
                            .padding(.bottom, 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if proxy.size.width >= Self.minFormWidth + Self.previewWidth {
                        Divider()
                        BrowserEditorPreview(
                            os: draft.os,
                            language: draft.language,
                            fingerprint: fingerprint,
                            proxy: draft.proxy,
                            followLanguage: draft.followProxyLanguage,
                            followTimezone: draft.followProxyTimezone,
                            onRandomize: randomizeAll
                        )
                        .frame(width: Self.previewWidth)
                    }
                }
            }
            footer
        }
        .navigationTitle(title)
        .toolbar { toolbar }
        .background(WindowTitleHider())
        .onAppear { if !isEditing { nameFocused = true } }
        .onChange(of: draft.proxy) { _ in if proxyTest != .testing { proxyTest = .idle } }
        .onChange(of: model.groups) { groups in
            if let id = draft.groupID, !groups.contains(where: { $0.id == id }) { draft.groupID = nil }
        }
        .confirmationDialog("放弃未保存的更改？", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("放弃更改", role: .destructive, action: onClose)
            Button("继续编辑", role: .cancel) {}
        }
    }

    private var isEditing: Bool {
        if case .edit = route { return true }
        return false
    }

    private var title: String { isEditing ? "编辑浏览器" : "新建浏览器" }

    private var hasChanges: Bool {
        draft != originalDraft || fingerprint != originalFingerprint
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: 顶栏与底栏

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 8) {
                Button(action: requestClose) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("返回列表（Esc）")
                .accessibilityLabel("返回")
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                if let serialLabel {
                    Text(verbatim: serialLabel)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        if !isEditing {
            ToolbarItem(placement: .automatic) {
                SegmentedChoice(selection: .constant(0), options: [
                    SegmentOption(value: 0, title: "单个创建"),
                    SegmentOption(value: 1, title: "批量创建", isEnabled: false, help: Theme.comingSoon),
                ])
            }
            }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                copyConfigMenu
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
                Spacer()
                Button("取消", action: requestClose)
                    .keyboardShortcut(.cancelAction)
                if !isEditing {
                    Button("创建并启动") { save(launch: true) }
                        .disabled(!canSave)
                }
                Button(isEditing ? "保存" : "创建") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(.horizontal, 20)
            .frame(height: 52)
        }
        .background(.bar)
    }

    private var copyConfigMenu: some View {
        let others = model.browsers.filter { route != .edit($0.id) }
        return Menu {
            ForEach(others) { browser in
                Button {
                    copyConfig(from: browser)
                } label: {
                    Text(verbatim: "#\(browser.serial) · \(browser.name)")
                }
            }
        } label: {
            Label("从已有浏览器复制配置", systemImage: "doc.on.doc")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(others.isEmpty)
        .help("复制系统、语言、指纹、代理与选项，名称、分组、备注保持不变")
    }

    // MARK: 表单

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            EditorSection(title: "基本信息") {
                FieldRow("名称") {
                    TextField("名称", text: $draft.name, prompt: Text("例如：店铺主号"))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .focused($nameFocused)
                }
                FieldRow("分组") {
                    HStack(spacing: 10) {
                        Picker("分组", selection: $draft.groupID) {
                            Text("未分组").tag(String?.none)
                            if !model.groups.isEmpty { Divider() }
                            ForEach(model.groups) { group in
                                Text(group.name).tag(Optional(group.id))
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Menu {
                            GroupManageMenuItems(
                                groups: model.groups,
                                onNewGroup: { onNewGroup { group in draft.groupID = group.id } },
                                onRenameGroup: onRenameGroup,
                                onDeleteGroup: onDeleteGroup
                            )
                        } label: {
                            Text("管理分组")
                        }
                        .menuStyle(.button)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                }
                FieldRow("备注", alignment: .top) {
                    TextField("备注", text: $draft.note, prompt: Text("可选，显示在列表名称下方"), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .lineLimit(3...5)
                }
            }

            Divider()
            EditorSection(title: "代理") {
                proxyRows
            }

            Divider()
            EditorSection(title: "指纹") {
                fingerprintRows
            } accessory: {
                Button(action: randomizeAll) {
                    Label("随机生成整套", systemImage: "shuffle")
                }
                .controlSize(.small)
                .help("按当前系统重新随机整套指纹")
            }

            Divider()
            EditorSection(title: "高级指纹", hint: "一般保持默认即可", isExpanded: $showsAdvanced) {
                advancedRows
            }

            Divider()
            EditorSection(title: "选项") {
                FieldRow("禁用跨域限制") {
                    HStack(spacing: 10) {
                        Toggle("禁用跨域限制", isOn: $draft.disableCors)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                        HelpText("仅调试用，启动参数加 --disable-web-security")
                    }
                }
                FieldRow("Dock 独立图标") {
                    HStack(spacing: 10) {
                        Toggle("Dock 独立图标", isOn: .constant(false))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                            .comingSoon()
                        HelpText("每个浏览器在 Dock 中显示独立图标与名称，便于区分")
                    }
                }
                FieldRow("启动时打开") {
                    TextField("启动时打开", text: .constant(""), prompt: Text("可选，多个网址用换行分隔"))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .comingSoon()
                }
            }
        }
    }

    // MARK: 代理

    private enum ProxyMode: Hashable { case direct, custom }

    private var proxyMode: Binding<ProxyMode> {
        Binding(
            get: { draft.proxy == nil ? .direct : .custom },
            set: { mode in
                switch mode {
                case .direct:
                    if draft.proxy != nil { stashedProxy = draft.proxy }
                    draft.proxy = nil
                case .custom:
                    if draft.proxy == nil { draft.proxy = stashedProxy ?? ProxyConfig(scheme: .http, host: "", port: ProxyScheme.http.defaultPort) }
                }
            }
        )
    }

    private func proxyField<T>(_ keyPath: WritableKeyPath<ProxyConfig, T>, default value: T) -> Binding<T> {
        Binding(
            get: { draft.proxy?[keyPath: keyPath] ?? value },
            set: { draft.proxy?[keyPath: keyPath] = $0 }
        )
    }

    @ViewBuilder
    private var proxyRows: some View {
        FieldRow("连接方式") {
            HStack(spacing: 10) {
                SegmentedChoice(selection: proxyMode, options: [
                    SegmentOption(value: ProxyMode.direct, title: "不使用代理"),
                    SegmentOption(value: ProxyMode.custom, title: "使用代理"),
                ])
                Menu {
                    ForEach(model.savedProxies) { saved in
                        Button {
                            draft.proxy = saved.config
                            proxyPasteError = nil
                        } label: {
                            Text(verbatim: "\(saved.name)  ·  \(saved.config.scheme.label) \(saved.config.endpoint)")
                        }
                    }
                } label: {
                    Text("从代理库选择")
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(model.savedProxies.isEmpty)
                .help(model.savedProxies.isEmpty ? "代理库还没有代理（从旧版导入后会出现）" : "用代理库里的代理填写下面各项")
            }
        }
        if draft.proxy != nil {
            FieldRow("快速填写") {
                HStack(spacing: 6) {
                    TextField("代理串", text: $proxyPaste, prompt: Text("粘贴 IP:端口:用户名:密码 或 socks5://用户:密码@主机:端口"))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit(applyProxyPaste)
                        .onChange(of: proxyPaste) { _ in proxyPasteError = nil }
                    Button("识别", action: applyProxyPaste)
                        .controlSize(.small)
                        .disabled(proxyPaste.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let proxyPasteError {
                FieldRow("") { Label(proxyPasteError, systemImage: "exclamationmark.circle").font(.system(size: 11.5)).foregroundStyle(.red) }
            }
            FieldRow("类型") {
                SegmentedChoice(selection: proxyField(\.scheme, default: .http), options: ProxyScheme.allCases.map {
                    SegmentOption(value: $0, title: $0.label)
                })
            }
            FieldRow("地址") {
                HStack(spacing: 8) {
                    TextField("主机", text: proxyField(\.host, default: ""), prompt: Text("IP 或域名"))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .font(.system(size: 12, design: .monospaced))
                    Text("端口").font(.system(size: 12)).foregroundStyle(.secondary)
                    TextField("端口", value: proxyField(\.port, default: 0), format: .number.grouping(.never))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .font(.system(size: 12, design: .monospaced))
                        .frame(width: 72)
                }
            }
            FieldRow("用户名") {
                TextField("用户名", text: proxyField(\.username, default: ""), prompt: Text("可选"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .font(.system(size: 12, design: .monospaced))
            }
            FieldRow("密码") {
                SecureField("密码", text: proxyField(\.password, default: ""), prompt: Text("可选"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
            }
            FieldRow("连通性") {
                HStack(spacing: 10) {
                    Button(action: testProxy) {
                        Label("测试", systemImage: "bolt")
                    }
                    .controlSize(.small)
                    .disabled(proxyTest == .testing || (draft.proxy?.host.trimmingCharacters(in: .whitespaces).isEmpty ?? true))
                    proxyTestResult
                }
            }
        } else {
            FieldRow("") {
                HelpText("直连本机网络。也可以粘贴代理串、或从代理库选择。")
            }
        }
    }

    @ViewBuilder
    private var proxyTestResult: some View {
        switch proxyTest {
        case .idle:
            HelpText("经这条代理访问 IP 查询服务，显示出口 IP、地区与延迟")
        case .testing:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("测试中…").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        case .ok(let check):
            Label("\(check.ip) · \(check.placeLabel) · \(check.latencyMs) ms", systemImage: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.green)
                .textSelection(.enabled)
        case .failed(let message):
            Label(message, systemImage: "xmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.red)
                .lineLimit(2)
        }
    }

    private func testProxy() {
        proxyTest = .testing
        let proxy = draft.proxy
        Task {
            do { proxyTest = .ok(try await model.testProxy(proxy)) } catch { proxyTest = .failed(error.localizedDescription) }
        }
    }

    private func applyProxyPaste() {
        let scheme = draft.proxy?.scheme ?? .http
        guard let parsed = ProxyParser.parse(proxyPaste, defaultScheme: scheme) else {
            proxyPasteError = "无法识别，支持 IP:端口、IP:端口:用户名:密码 或 协议://用户名:密码@主机:端口"
            return
        }
        draft.proxy = parsed
        proxyPaste = ""
        proxyPasteError = nil
    }

    @ViewBuilder
    private var fingerprintRows: some View {
        FieldRow("操作系统") {
            SegmentedChoice(selection: osBinding, options: [BrowserOS.windows, .macOS, .linux].map {
                SegmentOption(value: $0, title: $0.label, os: $0)
            })
        }
        FieldRow("User-Agent", alignment: .top) {
            HStack(alignment: .top, spacing: 6) {
                TextField("User-Agent", text: $fingerprint.userAgent, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(2...4)
                IconButton(systemImage: "arrow.counterclockwise", help: "恢复为与系统、Chrome 版本匹配的 User-Agent") {
                    fingerprint.userAgent = FingerprintGenerator.userAgent(for: draft.os, chromeVersion: model.chromeVersion)
                }
            }
        }
        FieldRow("语言") {
            HStack(spacing: 10) {
                followProxySegment($draft.followProxyLanguage)
                Picker("语言", selection: $draft.language) {
                    ForEach(including(draft.language, in: FingerprintGenerator.languages), id: \.self) { code in
                        Text(languageLabel(code)).tag(code)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(draft.followProxyLanguage)
                if draft.followProxyLanguage { HelpText("启动前按出口 IP 所在国家设置") }
            }
        }
        FieldRow("时区") {
            HStack(spacing: 10) {
                followProxySegment($draft.followProxyTimezone)
                Picker("时区", selection: timezoneBinding) {
                    ForEach(including(fingerprint.timezone, in: FingerprintGenerator.timezones), id: \.self) { zone in
                        Text(timezoneLabel(zone)).tag(zone)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(draft.followProxyTimezone)
                if draft.followProxyTimezone { HelpText("启动前按出口 IP 设置") }
            }
        }
        FieldRow("分辨率") {
            HStack(spacing: 10) {
                SegmentedChoice(selection: .constant(1), options: [
                    SegmentOption(value: 0, title: "跟随系统", isEnabled: false, help: Theme.comingSoon),
                    SegmentOption(value: 1, title: "自定义"),
                ])
                Picker("分辨率", selection: resolutionBinding) {
                    ForEach(including(fingerprint.resolution, in: FingerprintGenerator.resolutions), id: \.self) { value in
                        Text(value).monospacedDigit().tag(value)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Text("像素比").font(.system(size: 12)).foregroundStyle(.secondary)
                Picker("像素比", selection: $fingerprint.devicePixelRatio) {
                    ForEach(including(fingerprint.devicePixelRatio, in: FingerprintGenerator.pixelRatioOptions), id: \.self) { ratio in
                        Text(FingerprintSummary.pixelRatioLabel(ratio)).tag(ratio)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
        FieldRow("WebRTC") {
            SegmentedChoice(selection: $fingerprint.webrtcPolicy, options: Fingerprint.WebRTCPolicy.allCases.map {
                SegmentOption(value: $0, title: $0.label)
            })
        }
        FieldRow("Canvas") {
            SegmentedChoice(selection: noiseBinding(\.canvasNoiseSeed), options: noiseOptions)
        }
        FieldRow("AudioContext") {
            SegmentedChoice(selection: noiseBinding(\.audioNoiseSeed), options: noiseOptions)
        }
    }

    @ViewBuilder
    private var advancedRows: some View {
        FieldRow("WebGL Vendor") {
            HStack(spacing: 6) {
                TextField("WebGL Vendor", text: $fingerprint.webglVendor)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .font(.system(size: 12, design: .monospaced))
                IconButton(systemImage: "shuffle", help: "随机换一款与系统匹配的显卡", action: randomizeWebGL)
            }
        }
        FieldRow("WebGL Renderer", alignment: .top) {
            HStack(alignment: .top, spacing: 6) {
                TextField("WebGL Renderer", text: $fingerprint.webglRenderer, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .font(.system(size: 12, design: .monospaced))
                    .lineLimit(1...3)
                IconButton(systemImage: "shuffle", help: "随机换一款与系统匹配的显卡", action: randomizeWebGL)
            }
        }
        FieldRow("CPU 核心") {
            HStack(spacing: 10) {
                Picker("CPU 核心", selection: $fingerprint.hardwareConcurrency) {
                    ForEach(including(fingerprint.hardwareConcurrency, in: FingerprintGenerator.hardwareConcurrencyOptions), id: \.self) { cores in
                        Text("\(cores) 核").tag(cores)
                    }
                }
                .labelsHidden()
                .fixedSize()
                Text("内存").font(.system(size: 12)).foregroundStyle(.secondary)
                Picker("内存", selection: $fingerprint.deviceMemory) {
                    ForEach(including(fingerprint.deviceMemory, in: FingerprintGenerator.deviceMemoryOptions), id: \.self) { memory in
                        Text("\(memory) GB").tag(memory)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
        FieldRow("字体") {
            HStack(spacing: 10) {
                SegmentedChoice(selection: fontsBinding, options: [
                    SegmentOption(value: true, title: "随机"),
                    SegmentOption(value: false, title: "跟随系统"),
                ])
                HelpText(fingerprint.fonts.isEmpty ? "使用本机已安装的字体" : "随机 \(fingerprint.fonts.count) 种常见字体")
            }
        }
        FieldRow("媒体设备") {
            HStack(spacing: 14) {
                DeviceStepper(title: "麦克风", value: $fingerprint.mediaDevices.audioinput)
                DeviceStepper(title: "扬声器", value: $fingerprint.mediaDevices.audiooutput)
                DeviceStepper(title: "摄像头", value: $fingerprint.mediaDevices.videoinput)
            }
        }
        FieldRow("网络类型") {
            SegmentedChoice(selection: connectionBinding, options: including(fingerprint.connectionType, in: FingerprintGenerator.connectionTypes).map {
                SegmentOption(value: $0, title: FingerprintSummary.connectionLabel($0))
            })
        }
        FieldRow("Do Not Track") {
            SegmentedChoice(selection: $fingerprint.doNotTrack, options: [
                SegmentOption(value: Optional("1"), title: "开启"),
                SegmentOption(value: Optional("unspecified"), title: "未指定"),
                SegmentOption(value: String?.none, title: "不设置"),
            ])
        }
        FieldRow("触控点") {
            SegmentedChoice(selection: $fingerprint.maxTouchPoints, options: including(fingerprint.maxTouchPoints, in: FingerprintGenerator.touchPointOptions).map {
                SegmentOption(value: $0, title: $0 == 0 ? "0（桌面）" : "\($0)")
            })
        }
    }

    /// 语言、时区的「跟随代理 IP」：启动前检测出口 IP，按结果改写。没有代理时跟随本机出口。
    private func followProxySegment(_ binding: Binding<Bool>) -> some View {
        SegmentedChoice(selection: binding, options: [
            SegmentOption(value: true, title: "跟随代理 IP", help: "启动前检测出口 IP，按所在地设置"),
            SegmentOption(value: false, title: "自定义"),
        ])
    }

    private var noiseOptions: [SegmentOption<Bool>] {
        [SegmentOption(value: true, title: "随机噪声"), SegmentOption(value: false, title: "真实")]
    }

    // MARK: 绑定

    private var osBinding: Binding<BrowserOS> {
        Binding(
            get: { draft.os },
            set: { os in
                guard os != draft.os else { return }
                draft.os = os
                var rng = SystemRandomNumberGenerator()
                fingerprint = FingerprintGenerator.adapt(fingerprint, to: os, chromeVersion: model.chromeVersion, using: &rng)
            }
        )
    }

    private var timezoneBinding: Binding<String> {
        Binding(
            get: { fingerprint.timezone },
            set: { zone in
                fingerprint.timezone = zone
                fingerprint.timezoneOffset = FingerprintGenerator.timezoneOffset(for: zone, at: .now) ?? fingerprint.timezoneOffset
            }
        )
    }

    private var resolutionBinding: Binding<String> {
        Binding(
            get: { fingerprint.resolution },
            set: { value in
                let parts = value.split(separator: "×").compactMap { Int($0) }
                guard parts.count == 2 else { return }
                fingerprint.screenWidth = parts[0]
                fingerprint.screenHeight = parts[1]
            }
        )
    }

    private func noiseBinding(_ keyPath: WritableKeyPath<Fingerprint, Int?>) -> Binding<Bool> {
        Binding(
            get: { fingerprint[keyPath: keyPath] != nil },
            set: { enabled in
                guard enabled != (fingerprint[keyPath: keyPath] != nil) else { return }
                var rng = SystemRandomNumberGenerator()
                fingerprint[keyPath: keyPath] = enabled ? FingerprintGenerator.randomSeed(using: &rng) : nil
            }
        )
    }

    private var fontsBinding: Binding<Bool> {
        Binding(
            get: { !fingerprint.fonts.isEmpty },
            set: { random in
                guard random == fingerprint.fonts.isEmpty else { return }
                var rng = SystemRandomNumberGenerator()
                fingerprint.fonts = random ? FingerprintGenerator.randomFonts(for: draft.os, using: &rng) : []
            }
        )
    }

    private var connectionBinding: Binding<String> {
        Binding(
            get: { fingerprint.connectionType },
            set: { type in
                guard type != fingerprint.connectionType else { return }
                let preset = FingerprintGenerator.connection(forType: type)
                fingerprint.connectionType = type
                fingerprint.connectionDownlink = preset.downlink
                fingerprint.connectionRtt = preset.rtt
            }
        )
    }

    // MARK: 操作

    private func randomizeAll() {
        var rng = SystemRandomNumberGenerator()
        fingerprint = FingerprintGenerator.generate(os: draft.os, chromeVersion: model.chromeVersion, using: &rng)
        draft.language = FingerprintGenerator.language(forTimezone: fingerprint.timezone)
    }

    private func randomizeWebGL() {
        var rng = SystemRandomNumberGenerator()
        let webgl = FingerprintGenerator.randomWebGL(for: draft.os, using: &rng)
        fingerprint.webglVendor = webgl.vendor
        fingerprint.webglRenderer = webgl.renderer
    }

    private func copyConfig(from browser: BrowserProfile) {
        let source = model.draftForDuplicating(browser)
        draft.proxy = source.proxy
        draft.disableCors = source.disableCors
        draft.followProxyLanguage = source.followProxyLanguage
        draft.followProxyTimezone = source.followProxyTimezone
        draft.os = source.os
        draft.language = source.language
        if let copied = source.fingerprint { fingerprint = copied }
    }

    private func requestClose() {
        if hasChanges { confirmingDiscard = true } else { onClose() }
    }

    private func save(launch: Bool = false) {
        guard canSave else { return }
        var result = draft
        result.fingerprint = fingerprint
        do {
            switch route {
            case .create, .duplicate:
                try model.createBrowser(result)
                if launch, let id = model.tableSelection.first {
                    Task { await model.launch([id]) }
                }
            case .edit(let id): try model.updateBrowser(id: id, with: result)
            }
            onClose()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: 文案

    /// 导入或手动改过的值不在预设里时，也要出现在选项中，否则选择器显示为空。
    private func including<T: Equatable>(_ current: T, in options: [T]) -> [T] {
        options.contains(current) ? options : options + [current]
    }

    private func languageLabel(_ code: String) -> String {
        let name = Locale(identifier: "zh-Hans").localizedString(forIdentifier: code)
        return name.map { "\($0)（\(code)）" } ?? code
    }

    private func timezoneLabel(_ zone: String) -> String {
        guard let offset = FingerprintGenerator.timezoneOffset(for: zone, at: .now) else { return zone }
        return "\(zone)（\(FingerprintSummary.utcLabel(offsetMinutes: offset))）"
    }
}

// MARK: - 表单组件

/// 表单分区：标题（可带提示与右侧操作），可折叠。
private struct EditorSection<Content: View, Accessory: View>: View {
    let title: String
    var hint: String?
    var isExpanded: Binding<Bool>?
    @ViewBuilder let content: Content
    @ViewBuilder let accessory: Accessory

    init(
        title: String,
        hint: String? = nil,
        isExpanded: Binding<Bool>? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder accessory: () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self.hint = hint
        self.isExpanded = isExpanded
        self.content = content()
        self.accessory = accessory()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let isExpanded {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { isExpanded.wrappedValue.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                            heading
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(title)
                    .accessibilityValue(isExpanded.wrappedValue ? "已展开" : "已折叠")
                } else {
                    heading
                }
                Spacer()
                accessory
            }
            .frame(minHeight: 24)
            if isExpanded?.wrappedValue ?? true {
                VStack(alignment: .leading, spacing: 6) {
                    content
                }
            }
        }
        .padding(.vertical, 18)
    }

    private var heading: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
            if let hint {
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 一行字段：128pt 宽的右对齐标签 + 控件（对应设计稿 `.field`）。
private struct FieldRow<Content: View>: View {
    let label: String
    let alignment: VerticalAlignment
    @ViewBuilder let content: Content

    init(_ label: String, alignment: VerticalAlignment = .center, @ViewBuilder content: () -> Content) {
        self.label = label
        self.alignment = alignment
        self.content = content()
    }

    var body: some View {
        HStack(alignment: alignment, spacing: 12) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .frame(width: 128, alignment: .trailing)
                .padding(.top, alignment == .top ? 4 : 0)
                .accessibilityHidden(label.isEmpty)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 34)
    }
}

private struct HelpText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 输入框旁的小图标按钮。
private struct IconButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct DeviceStepper: View {
    let title: String
    @Binding var value: Int

    var body: some View {
        Stepper(value: $value, in: 0...8) {
            Text("\(title) \(value)")
                .font(.system(size: 12.5))
                .monospacedDigit()
        }
        .fixedSize()
    }
}
