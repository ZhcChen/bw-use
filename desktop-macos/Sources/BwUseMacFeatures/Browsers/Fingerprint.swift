import Foundation

/// 浏览器指纹。字段名与旧版 `Fingerprint`（archive/bs-legacy/src/store.ts）保持一致，旧数据可以直接解码。
public struct Fingerprint: Codable, Hashable, Sendable {
    public enum WebRTCPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
        /// 只走公网接口，不暴露本地 IP（Chrome `default_public_interface_only`）。
        case publicOnly = "public_only"
        case `default`
        case disable

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .publicOnly: "隐藏本地 IP"
            case .default: "真实"
            case .disable: "禁用"
            }
        }
    }

    public struct MediaDevices: Codable, Hashable, Sendable {
        public var audioinput: Int
        public var videoinput: Int
        public var audiooutput: Int
    }

    public var userAgent: String
    public var platform: String
    public var screenWidth: Int
    public var screenHeight: Int
    public var hardwareConcurrency: Int
    public var deviceMemory: Int
    public var webglVendor: String
    public var webglRenderer: String
    public var timezone: String
    /// 与 JavaScript `Date#getTimezoneOffset()` 同号：UTC+8 为 -480。
    public var timezoneOffset: Int
    public var devicePixelRatio: Double
    public var maxTouchPoints: Int
    /// `"1"`、`"unspecified"` 或不设置（nil）。
    public var doNotTrack: String?
    /// nil 表示不加噪声（真实值）。
    public var canvasNoiseSeed: Int?
    /// nil 表示不加噪声（真实值）。
    public var audioNoiseSeed: Int?
    public var webrtcPolicy: WebRTCPolicy
    public var connectionType: String
    public var connectionDownlink: Double
    public var connectionRtt: Int
    public var mediaDevices: MediaDevices
    /// 为空表示跟随系统字体。
    public var fonts: [String]

    public var resolution: String { "\(screenWidth)×\(screenHeight)" }
}

/// 指纹校验问题。
public enum FingerprintIssue: Equatable, Sendable {
    case emptyUserAgent
    case invalidScreen
    case invalidPixelRatio
    case invalidTimezone(String)
    case invalidLanguage(String)
    case invalidHardware
    case emptyWebGL
    case invalidMediaDevices

    public var message: String {
        switch self {
        case .emptyUserAgent: "User-Agent 不能为空"
        case .invalidScreen: "分辨率超出范围（宽 320–7680，高 240–4320）"
        case .invalidPixelRatio: "像素比需在 0.5–4 之间"
        case .invalidTimezone(let id): "无法识别的时区：\(id)"
        case .invalidLanguage(let code): "语言代码格式不正确：\(code)"
        case .invalidHardware: "CPU 核心需在 1–128，内存需在 1–64 GB"
        case .emptyWebGL: "WebGL Vendor 与 Renderer 不能为空"
        case .invalidMediaDevices: "媒体设备数量需在 0–8 之间"
        }
    }
}
