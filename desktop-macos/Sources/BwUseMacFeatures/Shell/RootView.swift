import SwiftUI

/// 主窗口根视图。
public struct RootView: View {
    @StateObject private var model: BrowserLibraryModel

    private let importFrom: URL?

    public init(paths: AppPaths, importFrom: URL? = nil) {
        self.importFrom = importFrom
        // 同一数据目录在整个进程里只有一个模型：重新打开窗口时复用，不会出现两套运行时、两次启动接续
        _model = StateObject(wrappedValue: BrowserLibraryModel.shared(for: paths))
    }

    public var body: some View {
        if let message = model.startupError {
            StartupErrorView(message: message, databasePath: model.paths.databaseURL.path)
        } else {
            LibraryView(model: model, importFrom: importFrom)
        }
    }
}

/// 数据库打不开时的错误页。
struct StartupErrorView: View {
    let message: String
    let databasePath: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 36))
                .foregroundStyle(.orange)
            Text("无法打开数据")
                .font(.title3.weight(.semibold))
            Text(message)
                .foregroundStyle(.secondary)
            Text(databasePath)
                .font(.caption.monospaced())
                .foregroundStyle(.tertiary)
                .textSelection(.enabled)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
