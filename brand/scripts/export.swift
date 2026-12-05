// 把 brand/logo 下的 SVG 导出为各平台需要的图标文件。只依赖系统 AppKit，在 macOS 上运行：
//   swift brand/scripts/export.swift macos <AppIcon.appiconset 目录>
// SVG 由系统的 NSSVGImageRep 渲染，源文件只能用它支持的特性（形状、路径、描边、线性渐变），不要用滤镜、蒙版和文字。
import AppKit
import Foundation

let logoDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("logo", isDirectory: true)

enum ExportError: Error, CustomStringConvertible {
    case usage
    case unreadableSVG(String)
    case renderFailed(String)

    var description: String {
        switch self {
        case .usage: "用法：swift brand/scripts/export.swift macos <AppIcon.appiconset 目录>"
        case .unreadableSVG(let path): "无法读取 SVG：\(path)"
        case .renderFailed(let name): "渲染失败：\(name)"
        }
    }
}

func loadSVG(_ name: String) throws -> NSImage {
    let url = logoDirectory.appendingPathComponent(name)
    guard let image = NSImage(contentsOf: url), image.isValid else { throw ExportError.unreadableSVG(url.path) }
    return image
}

/// 按像素尺寸渲染成 PNG（1 像素 = 1 点，避免受屏幕缩放影响）。
func renderPNG(_ image: NSImage, pixels: Int) throws -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else { throw ExportError.renderFailed("\(pixels)px") }
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let context = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current = context
    context?.imageInterpolation = .high
    image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    context?.flushGraphics()
    guard let data = rep.representation(using: .png, properties: [:]) else { throw ExportError.renderFailed("\(pixels)px") }
    return data
}

/// macOS 应用图标：10 个规格（16–512pt，各 1x/2x），同时重写 Contents.json。
func exportMacOSAppIcon(to directory: URL) throws {
    let image = try loadSVG("app-icon.svg")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var entries: [[String: String]] = []
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let suffix = scale == 1 ? "" : "@2x"
            let filename = "icon_\(points)x\(points)\(suffix).png"
            try renderPNG(image, pixels: points * scale).write(to: directory.appendingPathComponent(filename))
            entries.append(["filename": filename, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
        }
    }
    let contents: [String: Any] = ["images": entries, "info": ["author": "xcode", "version": 1]]
    var json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    json.append(0x0A)
    try json.write(to: directory.appendingPathComponent("Contents.json"))
    print("已导出 macOS 应用图标：\(directory.path)")
}

do {
    let arguments = CommandLine.arguments.dropFirst()
    guard arguments.count == 2, arguments.first == "macos", let target = arguments.last else { throw ExportError.usage }
    try exportMacOSAppIcon(to: URL(fileURLWithPath: target, isDirectory: true))
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
