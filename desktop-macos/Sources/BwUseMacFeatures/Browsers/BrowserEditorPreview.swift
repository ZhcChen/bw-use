import SwiftUI

/// 编辑页右侧：屏幕示意、指纹概览、快捷操作与提示。
struct BrowserEditorPreview: View {
    let os: BrowserOS
    let language: String
    let fingerprint: Fingerprint
    let proxy: ProxyConfig?
    var followLanguage = false
    var followTimezone = false
    let onRandomize: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    Divider()
                    overview
                }
                .background(Theme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))

                Button(action: onRandomize) {
                    Label("随机生成整套指纹", systemImage: "shuffle")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)

                Button {} label: {
                    Label("用当前配置预览检测页", systemImage: "globe")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .comingSoon()

                (Text("提示").fontWeight(.semibold) + Text("：切换操作系统时，User-Agent、平台与 WebGL 显卡会一起调整；随机生成时语言会与时区保持一致。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            }
            .padding(18)
        }
        .background(Theme.panelBackground)
    }

    /// 屏幕示意：渐变屏幕 + 系统图标，右下角标分辨率。
    private var hero: some View {
        ZStack(alignment: .bottomTrailing) {
            LinearGradient(
                colors: [Color.accentColor.opacity(0.08), Color.accentColor.opacity(0.02)],
                startPoint: .top,
                endPoint: .bottom
            )
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Theme.screenGradient)
                .overlay(
                    OSGlyph(os: os)
                        .frame(width: 22, height: 22)
                        .foregroundStyle(.white)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.75), lineWidth: 3)
                )
                .frame(width: 150, height: 92)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(verbatim: fingerprint.resolution)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(8)
        }
        .frame(height: 124)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(os.label)，\(fingerprint.resolution)")
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("指纹概览", systemImage: "sparkles")
                .font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 7) {
                row("系统", "\(os.label) · \(fingerprint.platform)")
                row("User-Agent", fingerprint.userAgent, monospaced: true)
                row("语言", followLanguage ? "跟随代理 IP" : language)
                row("时区", followTimezone ? "跟随代理 IP" : "\(fingerprint.timezone) · \(FingerprintSummary.utcLabel(offsetMinutes: fingerprint.timezoneOffset))")
                row("分辨率", "\(fingerprint.resolution) · \(FingerprintSummary.pixelRatioLabel(fingerprint.devicePixelRatio))")
                row("WebRTC", fingerprint.webrtcPolicy.label)
                row("Canvas", fingerprint.canvasNoiseSeed == nil ? "真实" : "随机噪声")
                row("WebGL", FingerprintSummary.gpuName(fromRenderer: fingerprint.webglRenderer))
                row("硬件", "\(fingerprint.hardwareConcurrency) 核 · \(fingerprint.deviceMemory) GB")
                row("代理", proxy.map { "\($0.scheme.label) \($0.host.isEmpty ? "未填写" : $0.endpoint)" } ?? "直连")
            }
            .font(.system(size: 12))
        }
        .padding(14)
    }

    private func row(_ title: String, _ value: String, monospaced: Bool = false) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(width: 72, alignment: .leading)
            Text(value)
                .font(monospaced ? .system(size: 11, design: .monospaced) : nil)
                .lineLimit(monospaced ? 5 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }
}
