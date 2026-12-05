import Foundation

/// 指纹生成规则。行为依据旧版 `generateFingerprint()`，并改为按系统挑选显卡、字体与像素比，
/// 避免出现「Windows + Apple GPU」这类自相矛盾的组合；时区偏移按日期实时计算（含夏令时）。
public enum FingerprintGenerator {
    /// 检测不到本机 Chrome 时使用的版本号。
    public static let fallbackChromeVersion = "142.0.0.0"

    struct WebGLPreset: Equatable, Sendable {
        let vendor: String
        let renderer: String
    }

    static let webglPresets: [BrowserOS: [WebGLPreset]] = [
        .windows: [
            .init(vendor: "Google Inc. (NVIDIA)", renderer: "ANGLE (NVIDIA, NVIDIA GeForce GTX 1060 6GB Direct3D11 vs_5_0 ps_5_0, D3D11)"),
            .init(vendor: "Google Inc. (NVIDIA)", renderer: "ANGLE (NVIDIA, NVIDIA GeForce RTX 3060 Direct3D11 vs_5_0 ps_5_0, D3D11)"),
            .init(vendor: "Google Inc. (NVIDIA)", renderer: "ANGLE (NVIDIA, NVIDIA GeForce GTX 1650 Direct3D11 vs_5_0 ps_5_0, D3D11)"),
            .init(vendor: "Google Inc. (AMD)", renderer: "ANGLE (AMD, AMD Radeon RX 580 Direct3D11 vs_5_0 ps_5_0, D3D11)"),
            .init(vendor: "Google Inc. (AMD)", renderer: "ANGLE (AMD, AMD Radeon RX 6600 XT Direct3D11 vs_5_0 ps_5_0, D3D11)"),
            .init(vendor: "Google Inc. (Intel)", renderer: "ANGLE (Intel, Intel(R) UHD Graphics 630 Direct3D11 vs_5_0 ps_5_0, D3D11)"),
            .init(vendor: "Google Inc. (Intel)", renderer: "ANGLE (Intel, Intel(R) Iris(R) Xe Graphics Direct3D11 vs_5_0 ps_5_0, D3D11)"),
        ],
        .macOS: [
            .init(vendor: "Google Inc. (Apple)", renderer: "ANGLE (Apple, ANGLE Metal Renderer: Apple M1, Unspecified Version)"),
            .init(vendor: "Google Inc. (Apple)", renderer: "ANGLE (Apple, ANGLE Metal Renderer: Apple M2, Unspecified Version)"),
            .init(vendor: "Google Inc. (Apple)", renderer: "ANGLE (Apple, ANGLE Metal Renderer: Apple M3, Unspecified Version)"),
        ],
        .linux: [
            .init(vendor: "Google Inc. (Intel)", renderer: "ANGLE (Intel, Mesa Intel(R) UHD Graphics 630 (CFL GT2), OpenGL 4.6)"),
            .init(vendor: "Google Inc. (AMD)", renderer: "ANGLE (AMD, AMD Radeon RX 6600 XT (radeonsi, navi23, LLVM 15.0.7), OpenGL 4.6)"),
        ],
    ]

    static let fontPools: [BrowserOS: [String]] = [
        .windows: [
            "Arial", "Verdana", "Times New Roman", "Courier New", "Georgia",
            "Trebuchet MS", "Impact", "Comic Sans MS", "Tahoma", "Segoe UI",
            "Calibri", "Cambria", "Consolas", "Lucida Console", "Microsoft Sans Serif",
        ],
        .macOS: [
            "Arial", "Verdana", "Times New Roman", "Courier New", "Georgia",
            "Helvetica", "Helvetica Neue", "Lucida Grande", "Monaco", "Menlo",
            "San Francisco", "Avenir", "Futura", "Optima", "Palatino",
        ],
        .linux: [
            "Arial", "Verdana", "Times New Roman", "Courier New", "Georgia",
            "DejaVu Sans", "DejaVu Serif", "Liberation Sans", "Liberation Serif",
            "Ubuntu", "Noto Sans", "Noto Serif", "Droid Sans", "Cantarell", "FreeSans",
        ],
    ]

    public static let resolutions: [String] = [
        "1366×768", "1440×900", "1536×864", "1600×900", "1920×1080",
        "2560×1440", "1680×1050", "1280×800", "1280×720",
    ]
    static let pixelRatios: [BrowserOS: [Double]] = [.macOS: [2], .windows: [1, 1.25, 1.5], .linux: [1]]
    public static let pixelRatioOptions: [Double] = [1, 1.25, 1.5, 2, 3]
    public static let hardwareConcurrencyOptions = [2, 4, 6, 8, 10, 12, 16]
    public static let deviceMemoryOptions = [2, 4, 8, 16]
    public static let touchPointOptions = [0, 1, 5, 10]
    public static let timezones = [
        "Asia/Shanghai", "Asia/Tokyo", "Asia/Seoul", "America/New_York", "America/Chicago",
        "America/Los_Angeles", "Europe/London", "Europe/Berlin", "Europe/Paris", "Australia/Sydney",
    ]
    public static let languages = ["zh-CN", "ja-JP", "ko-KR", "en-US", "en-GB", "de-DE", "fr-FR", "en-AU"]

    struct ConnectionPreset: Equatable, Sendable {
        let type: String
        let downlink: Double
        let rtt: Int
    }

    static let connections: [ConnectionPreset] = [
        .init(type: "4g", downlink: 10, rtt: 50),
        .init(type: "4g", downlink: 5.6, rtt: 100),
        .init(type: "4g", downlink: 2.3, rtt: 150),
        .init(type: "wifi", downlink: 30, rtt: 25),
        .init(type: "wifi", downlink: 15, rtt: 50),
        .init(type: "ethernet", downlink: 100, rtt: 10),
    ]
    public static let connectionTypes = ["wifi", "ethernet", "4g"]

    // MARK: 规则

    public static func platform(for os: BrowserOS) -> String {
        switch os {
        case .macOS: "MacIntel"
        case .windows: "Win32"
        case .linux: "Linux x86_64"
        }
    }

    /// Chrome 冻结了 UA 里的系统版本号，同一系统 + Chrome 版本只有一种 UA。
    public static func userAgent(for os: BrowserOS, chromeVersion: String) -> String {
        let system = switch os {
        case .macOS: "Macintosh; Intel Mac OS X 10_15_7"
        case .windows: "Windows NT 10.0; Win64; x64"
        case .linux: "X11; Linux x86_64"
        }
        return "Mozilla/5.0 (\(system)) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/\(chromeVersion) Safari/537.36"
    }

    /// 与时区相符的默认语言。
    public static func language(forTimezone timezone: String) -> String {
        switch timezone {
        case "Asia/Shanghai": "zh-CN"
        case "Asia/Tokyo": "ja-JP"
        case "Asia/Seoul": "ko-KR"
        case "Europe/London": "en-GB"
        case "Europe/Berlin": "de-DE"
        case "Europe/Paris": "fr-FR"
        case "Australia/Sydney": "en-AU"
        default: "en-US"
        }
    }

    /// 与 JavaScript `getTimezoneOffset()` 同号的分钟偏移；无法识别的时区返回 nil。
    public static func timezoneOffset(for identifier: String, at date: Date) -> Int? {
        TimeZone(identifier: identifier).map { -$0.secondsFromGMT(for: date) / 60 }
    }

    public static func connection(forType type: String) -> (downlink: Double, rtt: Int) {
        let preset = connections.first { $0.type == type } ?? connections[3]
        return (preset.downlink, preset.rtt)
    }

    public static func randomWebGL(for os: BrowserOS, using rng: inout some RandomNumberGenerator) -> (vendor: String, renderer: String) {
        let preset = webglPresets[os]!.randomElement(using: &rng)!
        return (preset.vendor, preset.renderer)
    }

    /// 从对应系统的字体池里随机取 8–12 个。
    public static func randomFonts(for os: BrowserOS, using rng: inout some RandomNumberGenerator) -> [String] {
        let pool = fontPools[os]!
        return Array(pool.shuffled(using: &rng).prefix(Int.random(in: 8...12, using: &rng)))
    }

    public static func randomSeed(using rng: inout some RandomNumberGenerator) -> Int {
        Int.random(in: 1...999_999, using: &rng)
    }

    public static func generate(
        os: BrowserOS,
        chromeVersion: String,
        date: Date = .now,
        using rng: inout some RandomNumberGenerator
    ) -> Fingerprint {
        let screen = resolutions.randomElement(using: &rng)!.split(separator: "×").map { Int($0)! }
        let webgl = randomWebGL(for: os, using: &rng)
        let timezone = timezones.randomElement(using: &rng)!
        let connection = connections.randomElement(using: &rng)!
        return Fingerprint(
            userAgent: userAgent(for: os, chromeVersion: chromeVersion),
            platform: platform(for: os),
            screenWidth: screen[0],
            screenHeight: screen[1],
            hardwareConcurrency: hardwareConcurrencyOptions.randomElement(using: &rng)!,
            deviceMemory: deviceMemoryOptions.randomElement(using: &rng)!,
            webglVendor: webgl.vendor,
            webglRenderer: webgl.renderer,
            timezone: timezone,
            timezoneOffset: timezoneOffset(for: timezone, at: date) ?? 0,
            devicePixelRatio: pixelRatios[os]!.randomElement(using: &rng)!,
            maxTouchPoints: 0,
            doNotTrack: ["1", nil, "unspecified"].randomElement(using: &rng)!,
            canvasNoiseSeed: randomSeed(using: &rng),
            audioNoiseSeed: randomSeed(using: &rng),
            webrtcPolicy: .publicOnly,
            connectionType: connection.type,
            connectionDownlink: connection.downlink,
            connectionRtt: connection.rtt,
            mediaDevices: .init(
                audioinput: [1, 1, 2].randomElement(using: &rng)!,
                videoinput: [0, 1, 1].randomElement(using: &rng)!,
                audiooutput: [1, 1, 2, 3].randomElement(using: &rng)!
            ),
            fonts: randomFonts(for: os, using: &rng)
        )
    }

    /// 切换系统时只替换与系统相关的部分（UA、platform、显卡、字体、像素比），其余设置保留。
    public static func adapt(
        _ fingerprint: Fingerprint,
        to os: BrowserOS,
        chromeVersion: String,
        using rng: inout some RandomNumberGenerator
    ) -> Fingerprint {
        var result = fingerprint
        result.userAgent = userAgent(for: os, chromeVersion: chromeVersion)
        result.platform = platform(for: os)
        let webgl = randomWebGL(for: os, using: &rng)
        result.webglVendor = webgl.vendor
        result.webglRenderer = webgl.renderer
        if !result.fonts.isEmpty { result.fonts = randomFonts(for: os, using: &rng) }
        if !pixelRatios[os]!.contains(result.devicePixelRatio) {
            result.devicePixelRatio = pixelRatios[os]!.randomElement(using: &rng)!
        }
        return result
    }

    // MARK: 校验

    public static func issues(in fingerprint: Fingerprint, language: String) -> [FingerprintIssue] {
        var issues: [FingerprintIssue] = []
        if fingerprint.userAgent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.emptyUserAgent) }
        if !(320...7680).contains(fingerprint.screenWidth) || !(240...4320).contains(fingerprint.screenHeight) { issues.append(.invalidScreen) }
        if !(0.5...4).contains(fingerprint.devicePixelRatio) { issues.append(.invalidPixelRatio) }
        if TimeZone(identifier: fingerprint.timezone) == nil { issues.append(.invalidTimezone(fingerprint.timezone)) }
        if !isValidLanguageTag(language) { issues.append(.invalidLanguage(language)) }
        if !(1...128).contains(fingerprint.hardwareConcurrency) || !(1...64).contains(fingerprint.deviceMemory) { issues.append(.invalidHardware) }
        if fingerprint.webglVendor.trimmingCharacters(in: .whitespaces).isEmpty || fingerprint.webglRenderer.trimmingCharacters(in: .whitespaces).isEmpty {
            issues.append(.emptyWebGL)
        }
        let devices = fingerprint.mediaDevices
        if ![devices.audioinput, devices.videoinput, devices.audiooutput].allSatisfy({ (0...8).contains($0) }) { issues.append(.invalidMediaDevices) }
        return issues
    }

    /// 简化的 BCP 47 校验：主语言 2–3 个字母，后续子标签 2–8 个字母或数字。
    static func isValidLanguageTag(_ tag: String) -> Bool {
        let parts = tag.split(separator: "-", omittingEmptySubsequences: false)
        guard let primary = parts.first, (2...3).contains(primary.count), primary.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
        return parts.dropFirst().allSatisfy { (2...8).contains($0.count) && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }
    }
}

/// 指纹在预览与列表里的简短展示文案。
public enum FingerprintSummary {
    /// 从 ANGLE Renderer 串里取出显卡型号，例如 `ANGLE (NVIDIA, NVIDIA GeForce RTX 3060 Direct3D11 vs_5_0 ps_5_0, D3D11)` → `NVIDIA GeForce RTX 3060`。
    public static func gpuName(fromRenderer renderer: String) -> String {
        guard renderer.hasPrefix("ANGLE ("), renderer.hasSuffix(")") else { return renderer }
        let inner = renderer.dropFirst("ANGLE (".count).dropLast()
        let parts = inner.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else { return renderer }
        var model = parts[1]
        if let range = model.range(of: "ANGLE Metal Renderer: ") { model.removeSubrange(model.startIndex..<range.upperBound) }
        for marker in [" Direct3D", " (", " OpenGL"] {
            if let range = model.range(of: marker) { model = String(model[..<range.lowerBound]) }
        }
        return model.isEmpty ? renderer : model
    }

    /// `getTimezoneOffset()` 分钟数 → `UTC+9`、`UTC-4`、`UTC+5:30`。
    public static func utcLabel(offsetMinutes: Int) -> String {
        let total = -offsetMinutes
        let sign = total >= 0 ? "+" : "-"
        let hours = abs(total) / 60
        let minutes = abs(total) % 60
        return minutes == 0 ? "UTC\(sign)\(hours)" : "UTC\(sign)\(hours):\(String(format: "%02d", minutes))"
    }

    public static func pixelRatioLabel(_ ratio: Double) -> String {
        ratio == ratio.rounded() ? "\(Int(ratio))x" : "\(ratio)x"
    }

    public static func connectionLabel(_ type: String) -> String {
        switch type {
        case "wifi": "WiFi"
        case "ethernet": "以太网"
        case "4g": "4G"
        default: type
        }
    }
}
