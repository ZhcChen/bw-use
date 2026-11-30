import AppKit
import SwiftUI

/// 设计令牌（对应 ui/styles.css 的 :root 变量）。
enum Theme {
    static let comingSoon = "即将推出"

    static let segmentTrack = Color.adaptive(light: NSColor(white: 0, alpha: 0.06), dark: NSColor(white: 1, alpha: 0.08))
    static let segmentOn = Color.adaptive(light: .white, dark: NSColor(white: 1, alpha: 0.16))
    static let hairline = Color.adaptive(light: NSColor(white: 0, alpha: 0.1), dark: NSColor(white: 1, alpha: 0.12))
    static let panelBackground = Color.adaptive(
        light: NSColor(srgbRed: 0.965, green: 0.965, blue: 0.973, alpha: 1),
        dark: NSColor(srgbRed: 0.13, green: 0.13, blue: 0.14, alpha: 1)
    )
    static let cardBackground = Color.adaptive(light: .white, dark: NSColor(white: 1, alpha: 0.05))
    /// 浮层（批量操作条）用不透明底，叠在表格上不透出内容。
    static let floatingBackground = Color.adaptive(
        light: .white,
        dark: NSColor(srgbRed: 0.17, green: 0.17, blue: 0.18, alpha: 1)
    )

    static let green = Color.adaptive(
        light: NSColor(srgbRed: 0.157, green: 0.655, blue: 0.271, alpha: 1),
        dark: NSColor(srgbRed: 0.188, green: 0.82, blue: 0.345, alpha: 1)
    )
    static let orange = Color.adaptive(
        light: NSColor(srgbRed: 0.78, green: 0.467, blue: 0, alpha: 1),
        dark: NSColor(srgbRed: 1, green: 0.624, blue: 0.039, alpha: 1)
    )
    static let red = Color.adaptive(
        light: NSColor(srgbRed: 0.898, green: 0.208, blue: 0.169, alpha: 1),
        dark: NSColor(srgbRed: 1, green: 0.271, blue: 0.227, alpha: 1)
    )

    /// 预览屏幕示意的渐变（#5b8cff → #a46bff）。
    static let screenGradient = LinearGradient(
        colors: [Color(hex: "#5b8cff"), Color(hex: "#a46bff")],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// 分段选项。
struct SegmentOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var os: BrowserOS?
    var count: Int?
    var isEnabled = true
    var help: String?

    var id: Value { value }
}

/// 设计稿的 `.seg` 分段控件：灰色底槽、选中项白底浮起，可带系统图标、数量，单项可禁用。
struct SegmentedChoice<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [SegmentOption<Value>]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                segment(option)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.segmentTrack))
        .fixedSize()
    }

    private func segment(_ option: SegmentOption<Value>) -> some View {
        let isOn = option.value == selection
        return Button {
            selection = option.value
        } label: {
            HStack(spacing: 5) {
                if let os = option.os {
                    OSGlyph(os: os).frame(width: 12, height: 12)
                }
                Text(option.title)
                if let count = option.count {
                    Text(verbatim: "\(count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12, weight: isOn ? .medium : .regular))
            .foregroundStyle(isOn ? Color.primary : Color.primary.opacity(0.78))
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background {
                if isOn {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Theme.segmentOn)
                        .shadow(color: .black.opacity(0.14), radius: 0.5, y: 0.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!option.isEnabled)
        .opacity(option.isEnabled ? 1 : 0.4)
        .help(option.help ?? "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 筛选条上的胶囊按钮外观；`value` 不为空时高亮并显示当前值。
struct ChipLabel: View {
    let title: String
    var value: String?

    var body: some View {
        HStack(spacing: 4) {
            Text(value.map { "\(title)：\($0)" } ?? title)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .foregroundStyle(value == nil ? Color.primary : Color.accentColor)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Capsule().fill(value == nil ? Color.clear : Color.accentColor.opacity(0.1)))
        .overlay(Capsule().strokeBorder(value == nil ? Theme.hairline : Color.accentColor.opacity(0.35), lineWidth: 1))
        .contentShape(Capsule())
    }
}

/// 运行状态胶囊（运行中 / 已停止 等）。
struct StatusPill: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(color.opacity(0.12)))
    }
}

/// 设计稿里「先摆出来、暂不可用」的功能：置灰并提示即将推出。
extension View {
    func comingSoon() -> some View {
        disabled(true).help(Theme.comingSoon)
    }
}

extension ToolbarContent {
    /// 标题、分段、搜索框这类自带外观的工具栏项，去掉 macOS 26 起默认加的玻璃底，避免底上再叠一层底。
    @ToolbarContentBuilder
    func hidingSharedBackground() -> some ToolbarContent {
        if #available(macOS 26, *) {
            sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

/// 弹性占位：把后面的工具栏项推到窗口右侧（macOS 26 起工具栏项默认紧跟在前一项后面）。
struct FlexibleToolbarSpacer: ToolbarContent {
    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible)
        }
    }
}

/// 工具栏里的图标按钮（细边框方块，对应设计稿 `.btn.icon`），与主按钮同高。
struct ToolbarIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 26, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
    }
}

/// 去掉 NavigationSplitView 自动加的侧边栏开关（设计稿没有这个按钮；仍可用「显示」菜单或 ⌃⌘S 收起 / 展开）。
extension View {
    @ViewBuilder
    func hidingSidebarToggle() -> some View {
        if #available(macOS 14, *) {
            toolbar(removing: .sidebarToggle)
        } else {
            self
        }
    }
}

/// 工具栏里的主按钮（蓝底白字，对应设计稿 `.btn.primary`）。自己绘制，不依赖各系统版本的工具栏按钮样式。
struct PrimaryToolbarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.accentColor.opacity(configuration.isPressed ? 0.8 : 1))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
