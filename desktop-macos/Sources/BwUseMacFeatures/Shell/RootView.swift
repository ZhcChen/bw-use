import SwiftUI

/// 主窗口根视图。
public struct RootView: View {
    @StateObject private var model: BrowserLibraryModel

    public init(paths: AppPaths) {
        _model = StateObject(wrappedValue: BrowserLibraryModel(paths: paths))
    }

    public var body: some View {
        if let message = model.startupError {
            StartupErrorView(message: message, databasePath: model.paths.databaseURL.path)
        } else {
            LibraryView(model: model)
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
            Text("无法打开数据库")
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
