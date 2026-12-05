import AppKit
import SwiftUI

extension Color {
    /// `#rrggbb`；解析失败时用次要色兜底。
    init(hex: String) {
        if let rgb = RGBColor(hex: hex) {
            self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
        } else {
            self = .secondary
        }
    }

    /// 浅色 / 深色外观各用一种颜色。
    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

extension BrowserOS {
    var tint: Color {
        switch self {
        case .macOS: .primary
        case .windows: .adaptive(light: NSColor(srgbRed: 0.04, green: 0.49, blue: 1, alpha: 1), dark: NSColor(srgbRed: 0.29, green: 0.64, blue: 1, alpha: 1))
        case .linux: .adaptive(light: NSColor(srgbRed: 0.85, green: 0.55, blue: 0, alpha: 1), dark: NSColor(srgbRed: 1, green: 0.70, blue: 0.25, alpha: 1))
        }
    }
}

/// 列表首列的系统标识：圆角方块 + 系统图标，颜色区分系统。
struct OSMark: View {
    let os: BrowserOS

    var body: some View {
        OSGlyph(os: os)
            .frame(width: 16, height: 16)
            .foregroundStyle(os.tint)
            .frame(width: 34, height: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(os.tint.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(os.tint.opacity(0.18), lineWidth: 1)
            )
            .help(os.label)
    }
}

/// 系统图标：macOS 用 SF Symbols，Windows、Linux 没有系统符号，用简单图形绘制。
struct OSGlyph: View {
    let os: BrowserOS

    var body: some View {
        switch os {
        case .macOS:
            Image(systemName: "apple.logo").resizable().scaledToFit()
        case .windows:
            WindowsLogo()
        case .linux:
            PenguinGlyph()
        }
    }
}

private struct WindowsLogo: Shape {
    func path(in rect: CGRect) -> Path {
        // 坐标取自设计稿 24×24 视图框
        let quads: [[CGPoint]] = [
            [.init(x: 3, y: 5.5), .init(x: 10.5, y: 4.5), .init(x: 10.5, y: 11.5), .init(x: 3, y: 11.5)],
            [.init(x: 12, y: 4.3), .init(x: 21, y: 3), .init(x: 21, y: 11.5), .init(x: 12, y: 11.5)],
            [.init(x: 3, y: 12.5), .init(x: 10.5, y: 12.5), .init(x: 10.5, y: 19.5), .init(x: 3, y: 18.5)],
            [.init(x: 12, y: 12.5), .init(x: 21, y: 12.5), .init(x: 21, y: 21), .init(x: 12, y: 19.7)],
        ]
        let scale = min(rect.width, rect.height) / 24
        var path = Path()
        for quad in quads {
            path.addLines(quad.map { CGPoint(x: rect.minX + $0.x * scale, y: rect.minY + $0.y * scale) })
            path.closeSubpath()
        }
        return path
    }
}

private struct PenguinGlyph: View {
    var body: some View {
        GeometryReader { proxy in
            let size = min(proxy.size.width, proxy.size.height)
            ZStack {
                Capsule()
                    .frame(width: size * 0.6, height: size * 0.86)
                Ellipse()
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .frame(width: size * 0.32, height: size * 0.42)
                    .offset(y: size * 0.14)
                HStack(spacing: size * 0.1) {
                    Circle().frame(width: size * 0.09, height: size * 0.09)
                    Circle().frame(width: size * 0.09, height: size * 0.09)
                }
                .foregroundStyle(Color(nsColor: .controlBackgroundColor))
                .offset(y: -size * 0.2)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}
