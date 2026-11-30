import AppKit
import SwiftUI

extension Notification.Name {
    /// 菜单「文件 › 从旧版导入…」。
    public static let bwUseShowLegacyImport = Notification.Name("org.nsngc.bw-use.show-legacy-import")
}

/// 从旧版导入的四步向导：选择目录 → 扫描结果 → 导入中 → 完成。
struct LegacyImportSheet: View {
    @ObservedObject var model: BrowserLibraryModel
    @Environment(\.dismiss) private var dismiss

    private enum Phase {
        case choose
        case scanning
        case review(LegacyScan)
        case running(LegacyImportProgress)
        case done(LegacyImportReport)
    }

    @State private var phase: Phase = .choose
    @State private var directory: URL?
    /// 启动参数 `--import-from` 传入的目录：打开时自动填好并开始扫描。
    let initialDirectory: URL?

    init(model: BrowserLibraryModel, initialDirectory: URL? = nil) {
        self.model = model
        self.initialDirectory = initialDirectory
        _directory = State(initialValue: initialDirectory)
    }
    @State private var errorMessage: String?
    @State private var options = LegacyImportOptions()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("从旧版导入").font(.system(size: 15, weight: .semibold))
                steps
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)

            content
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 20)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) { footer }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)
        }
        .frame(width: 600)
        .task {
            // 由启动参数传入目录时，打开即开始扫描
            if initialDirectory != nil, case .choose = phase, directory != nil { startScan() }
        }
        .interactiveDismissDisabled(isBusy)
    }

    private var isBusy: Bool {
        switch phase {
        case .scanning, .running: true
        default: false
        }
    }

    private var stepIndex: Int {
        switch phase {
        case .choose, .scanning: 1
        case .review: 2
        case .running: 3
        case .done: 4
        }
    }

    private var steps: some View {
        HStack(spacing: 6) {
            ForEach(1...4, id: \.self) { index in
                Capsule()
                    .fill(index <= stepIndex ? Color.accentColor : Color.primary.opacity(0.08))
                    .frame(height: 3)
            }
        }
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .choose, .scanning:
            chooseView
        case .review(let scan):
            reviewView(scan)
        case .running(let progress):
            runningView(progress)
        case .done(let report):
            doneView(report)
        }
    }

    private var chooseView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("旧版数据目录").foregroundStyle(.secondary).frame(width: 96, alignment: .trailing)
                Text(directory.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "未选择")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(directory == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.15)))
                Button("选择…", action: chooseDirectory)
            }
            Note {
                Text("请选择旧版的 **data** 目录（里面有 `browsers.db` 和 `profiles`）。导入只读取旧目录，**不会修改或删除**旧数据。")
                Text("导入前请先停止旧版服务并关闭它打开的浏览器，否则可能导入到半途的数据。")
            }
            if case .scanning = phase {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在扫描…").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func reviewView(_ scan: LegacyScan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Stat(value: "\(scan.browsersToImport.count)", label: scan.alreadyImportedIDs.isEmpty ? "浏览器" : "浏览器（另有 \(scan.alreadyImportedIDs.count) 个已存在，跳过）")
                    Stat(value: "\(scan.groups.count)", label: "分组")
                    Stat(value: "\(scan.savedProxies.count)", label: "代理库")
                }
                GridRow {
                    Stat(value: ByteCountFormatter.string(fromByteCount: scan.profilesBytes, countStyle: .file), label: "浏览器数据")
                    Stat(value: "\(scan.browsers.filter { $0.proxy != nil }.count)", label: "配置了代理的浏览器")
                    Stat(value: "\(scan.logCount)", label: "日志（不导入）")
                }
            }
            if !scan.importableOrphans.isEmpty {
                HStack(spacing: 10) {
                    Text("孤立数据目录").foregroundStyle(.secondary)
                    SegmentedChoice(selection: $options.importOrphans, options: [
                        SegmentOption(value: false, title: "跳过"),
                        SegmentOption(value: true, title: "导入为未命名浏览器"),
                    ])
                    Text("发现 \(scan.importableOrphans.count) 个没有记录的数据目录")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            if !scan.runningLegacyProfiles.isEmpty {
                Note(warning: true) {
                    Text("旧版有 \(scan.runningLegacyProfiles.count) 个浏览器还开着。请先在旧版里关闭它们（或停止旧版服务），再点「上一步」重新扫描。浏览器开着时复制的登录数据可能不完整。")
                }
            }
            if scan.legacyLooksActive {
                Note(warning: true) {
                    Text("旧版数据库在一分钟内有写入，旧版可能还在运行。建议先停止旧版服务再导入。")
                }
            }
            Note(warning: true) {
                Text("浏览器数据目录用 APFS 克隆复制，同一磁盘上几乎不占额外空间；指纹扩展在新位置重新生成，扩展自身保存的少量数据会重置，登录状态不受影响。")
                if !scan.browsersWithoutProfile.isEmpty {
                    Text("有 \(scan.browsersWithoutProfile.count) 个浏览器在旧版里没有数据目录，导入后首次启动是全新的浏览器数据。")
                }
            }
            if !scan.warnings.isEmpty {
                DisclosureGroup("\(scan.warnings.count) 条提示") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(scan.warnings, id: \.self) { Text($0).font(.system(size: 11.5)) }
                    }
                }
                .font(.system(size: 12))
            }
        }
    }

    private func runningView(_ progress: LegacyImportProgress) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            switch progress.step {
            case .cloning:
                Text("正在克隆浏览器数据… \(progress.done) / \(progress.total)").font(.system(size: 13, weight: .medium))
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                if !progress.current.isEmpty {
                    Text(progress.current).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            case .writing:
                Text("正在写入浏览器、分组与代理…").font(.system(size: 13, weight: .medium))
                ProgressView()
            case .finishing:
                Text("正在完成…").font(.system(size: 13, weight: .medium))
                ProgressView()
            }
        }
    }

    private func doneView(_ report: LegacyImportReport) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Theme.green)
                .frame(width: 60, height: 60)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Theme.green.opacity(0.14)))
            Text("导入完成").font(.title3.weight(.semibold))
            Text(summary(report))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            if !report.warnings.isEmpty {
                DisclosureGroup("\(report.warnings.count) 条提示") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(report.warnings, id: \.self) { Text($0).font(.system(size: 11.5)) }
                    }
                }
                .font(.system(size: 12))
                .frame(maxWidth: 460)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func summary(_ r: LegacyImportReport) -> String {
        var parts = ["导入 \(r.importedBrowsers) 个浏览器", "\(r.importedGroups) 个分组", "\(r.importedProxies) 个代理", "复制 \(r.clonedProfiles) 个浏览器数据目录"]
        if r.importedOrphans > 0 { parts.append("孤立目录导入 \(r.importedOrphans) 个") }
        var text = parts.joined(separator: "、") + "。"
        var skipped: [String] = []
        if r.skippedBrowsers > 0 { skipped.append("\(r.skippedBrowsers) 个已存在的浏览器") }
        if r.mergedGroups > 0 { skipped.append("\(r.mergedGroups) 个同名分组已合并") }
        if r.skippedOrphans > 0 { skipped.append("\(r.skippedOrphans) 个孤立目录") }
        if !skipped.isEmpty { text += "跳过 " + skipped.joined(separator: "、") + "。" }
        return text + "旧版数据保持原样，确认无误后可以自行删除。"
    }

    // MARK: 底栏

    @ViewBuilder
    private var footer: some View {
        switch phase {
        case .choose, .scanning:
            Spacer()
            Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(isBusy)
            Button("下一步", action: startScan)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(directory == nil || isBusy)
        case .review(let scan):
            Button("上一步") { phase = .choose; errorMessage = nil }
            Spacer()
            Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("开始导入") { startImport(scan) }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!scan.runningLegacyProfiles.isEmpty
                    || (scan.browsersToImport.isEmpty && !(options.importOrphans && !scan.importableOrphans.isEmpty) && scan.savedProxies.isEmpty))
        case .running:
            Spacer()
            Text("导入过程中请不要退出应用").font(.system(size: 11.5)).foregroundStyle(.secondary)
        case .done:
            Button("在访达中显示数据目录") { NSWorkspace.shared.open(model.paths.dataDirectory) }
            Spacer()
            Button("完成") { dismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: 操作

    private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "选择"
        panel.message = "选择旧版 bw-use 的 data 目录（包含 browsers.db）"
        if panel.runModal() == .OK, let url = panel.url {
            directory = url
            errorMessage = nil
        }
    }

    private func startScan() {
        guard let directory else { return }
        errorMessage = nil
        phase = .scanning
        Task {
            do {
                let scan = try await model.scanLegacy(at: directory)
                options = LegacyImportOptions()
                phase = .review(scan)
            } catch {
                phase = .choose
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startImport(_ scan: LegacyScan) {
        errorMessage = nil
        phase = .running(LegacyImportProgress(step: .cloning, done: 0, total: 0, current: ""))
        let options = options
        Task {
            do {
                let report = try await model.runLegacyImport(scan, options: options) { progress in
                    if case .running = phase { phase = .running(progress) }
                }
                phase = .done(report)
            } catch {
                phase = .review(scan)
                errorMessage = "导入失败，新数据没有任何改动：\(error.localizedDescription)"
            }
        }
    }
}

private struct Stat: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 18, weight: .semibold)).monospacedDigit()
            Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)))
    }
}

private struct Note<Content: View>: View {
    var warning = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .font(.system(size: 12))
            .foregroundStyle(warning ? .primary : .secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(warning ? Color.orange.opacity(0.12) : Color.primary.opacity(0.04)))
    }
}
