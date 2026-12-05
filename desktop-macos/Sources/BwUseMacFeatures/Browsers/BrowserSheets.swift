import SwiftUI

/// 新建或重命名分组。
struct GroupNameSheet: View {
    @ObservedObject var model: BrowserLibraryModel
    let mode: GroupSheetMode
    /// 不为空时，新建的分组交给调用方处理，不切换侧边栏。
    var onCreated: ((BrowserGroup) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var errorMessage: String?
    @FocusState private var nameFocused: Bool

    init(model: BrowserLibraryModel, mode: GroupSheetMode, onCreated: ((BrowserGroup) -> Void)? = nil) {
        self.model = model
        self.mode = mode
        self.onCreated = onCreated
        if case .rename(let group) = mode {
            _name = State(initialValue: group.name)
        } else {
            _name = State(initialValue: "")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeader(title: isRename ? "重命名分组" : "新建分组", message: "分组只用于归类，删除分组不会删除其中的浏览器。")
            Form {
                TextField("名称", text: $name, prompt: Text("例如：电商店铺"))
                    .focused($nameFocused)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            SheetFooter(
                errorMessage: errorMessage,
                confirmTitle: isRename ? "保存" : "创建",
                canConfirm: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                onCancel: { dismiss() },
                onConfirm: save
            )
        }
        .frame(width: 400)
        .onAppear { nameFocused = true }
    }

    private var isRename: Bool {
        if case .rename = mode { return true }
        return false
    }

    private func save() {
        do {
            switch mode {
            case .create:
                let group = try model.createGroup(name: name)
                if let onCreated { onCreated(group) } else { model.sidebarSelection = .group(group.id) }
            case .rename(let group):
                try model.renameGroup(id: group.id, to: name)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct SheetHeader: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(message).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
    }
}

struct SheetFooter: View {
    let errorMessage: String?
    let confirmTitle: String
    let canConfirm: Bool
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
            Spacer()
            Button("取消", role: .cancel, action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button(confirmTitle, action: onConfirm)
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
    }
}
