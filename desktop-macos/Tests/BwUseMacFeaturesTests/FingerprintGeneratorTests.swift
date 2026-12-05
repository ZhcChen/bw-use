import Foundation
import Testing
@testable import BwUseMacFeatures

/// 可复现的随机数（SplitMix64），让生成结果在测试里固定。
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct FingerprintGeneratorTests {
    private let chrome = "142.0.7444.60"
    private let winter = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 UTC
    private let summer = Date(timeIntervalSince1970: 1_782_864_000) // 2026-07-01 UTC

    private func generate(_ os: BrowserOS, seed: UInt64) -> Fingerprint {
        var rng = SeededRandom(seed: seed)
        return FingerprintGenerator.generate(os: os, chromeVersion: chrome, date: winter, using: &rng)
    }

    @Test func 复制为新浏览器时沿用配置并重新生成噪声种子() {
        var source = BrowserDraft(name: "店铺主号", groupID: "shop", note: "备注", os: .windows, language: "en-US", fingerprint: generate(.windows, seed: 7))
        source.fingerprint?.audioNoiseSeed = nil
        var rng = SeededRandom(seed: 1)
        let copy = BrowserLibraryModel.duplicateDraft(of: source, using: &rng)
        #expect(copy.name == "店铺主号 副本")
        #expect(copy.groupID == "shop" && copy.note == "备注" && copy.os == .windows && copy.language == "en-US")
        #expect(copy.fingerprint?.userAgent == source.fingerprint?.userAgent)
        #expect(copy.fingerprint?.canvasNoiseSeed != nil)
        #expect(copy.fingerprint?.canvasNoiseSeed != source.fingerprint?.canvasNoiseSeed)
        #expect(copy.fingerprint?.audioNoiseSeed == nil)

        let long = BrowserDraft(name: String(repeating: "长", count: 64))
        #expect(BrowserLibraryModel.duplicateDraft(of: long, using: &rng).name.count == 64)
    }

    @Test func 同一种子生成结果相同() {
        #expect(generate(.windows, seed: 42) == generate(.windows, seed: 42))
        #expect(generate(.windows, seed: 42) != generate(.windows, seed: 43))
    }

    @Test(arguments: BrowserOS.allCases)
    func 生成的指纹与系统一致且通过校验(os: BrowserOS) {
        for seed in 0..<200 as Range<UInt64> {
            let fp = generate(os, seed: seed)
            #expect(fp.platform == FingerprintGenerator.platform(for: os))
            #expect(fp.userAgent == FingerprintGenerator.userAgent(for: os, chromeVersion: chrome))
            #expect(FingerprintGenerator.webglPresets[os]!.contains(.init(vendor: fp.webglVendor, renderer: fp.webglRenderer)))
            #expect((8...12).contains(fp.fonts.count))
            #expect(Set(fp.fonts).isSubset(of: FingerprintGenerator.fontPools[os]!))
            #expect(Set(fp.fonts).count == fp.fonts.count)
            #expect(FingerprintGenerator.pixelRatios[os]!.contains(fp.devicePixelRatio))
            #expect(FingerprintGenerator.resolutions.contains(fp.resolution))
            #expect(fp.timezoneOffset == FingerprintGenerator.timezoneOffset(for: fp.timezone, at: winter))
            #expect(fp.webrtcPolicy == .publicOnly)
            #expect(fp.canvasNoiseSeed != nil && fp.audioNoiseSeed != nil)
            #expect(FingerprintGenerator.issues(in: fp, language: FingerprintGenerator.language(forTimezone: fp.timezone)).isEmpty)
        }
    }

    @Test func UA使用冻结的系统版本() {
        #expect(FingerprintGenerator.userAgent(for: .macOS, chromeVersion: chrome)
            == "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.7444.60 Safari/537.36")
        #expect(FingerprintGenerator.userAgent(for: .windows, chromeVersion: chrome).contains("(Windows NT 10.0; Win64; x64)"))
        #expect(FingerprintGenerator.userAgent(for: .linux, chromeVersion: chrome).contains("(X11; Linux x86_64)"))
    }

    @Test func 切换系统只替换系统相关字段() {
        var original = generate(.windows, seed: 7)
        original.devicePixelRatio = 1.25
        var rng = SeededRandom(seed: 99)
        let adapted = FingerprintGenerator.adapt(original, to: .macOS, chromeVersion: chrome, using: &rng)
        #expect(adapted.platform == "MacIntel")
        #expect(adapted.userAgent.contains("Macintosh"))
        #expect(adapted.webglVendor == "Google Inc. (Apple)")
        #expect(Set(adapted.fonts).isSubset(of: FingerprintGenerator.fontPools[.macOS]!))
        #expect(adapted.devicePixelRatio == 2)
        #expect(adapted.timezone == original.timezone)
        #expect(adapted.resolution == original.resolution)
        #expect(adapted.canvasNoiseSeed == original.canvasNoiseSeed)
        #expect(adapted.webrtcPolicy == original.webrtcPolicy)
        #expect(adapted.mediaDevices == original.mediaDevices)

        var systemFonts = original
        systemFonts.fonts = []
        #expect(FingerprintGenerator.adapt(systemFonts, to: .linux, chromeVersion: chrome, using: &rng).fonts.isEmpty)
    }

    @Test func 时区偏移按日期计算并与JavaScript同号() {
        #expect(FingerprintGenerator.timezoneOffset(for: "Asia/Shanghai", at: winter) == -480)
        #expect(FingerprintGenerator.timezoneOffset(for: "America/New_York", at: winter) == 300)
        #expect(FingerprintGenerator.timezoneOffset(for: "America/New_York", at: summer) == 240)
        #expect(FingerprintGenerator.timezoneOffset(for: "Mars/Olympus", at: winter) == nil)
    }

    @Test func 时区对应默认语言() {
        #expect(FingerprintGenerator.language(forTimezone: "Asia/Tokyo") == "ja-JP")
        #expect(FingerprintGenerator.language(forTimezone: "America/Chicago") == "en-US")
        #expect(FingerprintGenerator.timezones.allSatisfy { FingerprintGenerator.languages.contains(FingerprintGenerator.language(forTimezone: $0)) })
    }

    @Test func 网络类型对应默认速率() {
        #expect(FingerprintGenerator.connection(forType: "ethernet") == (100, 10))
        #expect(FingerprintGenerator.connection(forType: "wifi") == (30, 25))
        #expect(FingerprintGenerator.connection(forType: "4g") == (10, 50))
    }

    @Test func 语言代码校验() {
        for tag in ["zh-CN", "en", "zh-Hant-TW", "es-419", "yue"] {
            #expect(FingerprintGenerator.isValidLanguageTag(tag), "\(tag)")
        }
        for tag in ["", "z", "zh_CN", "zh-", "-CN", "中文", "toolongprimary", "en-US-"] {
            #expect(!FingerprintGenerator.isValidLanguageTag(tag), "\(tag)")
        }
    }

    @Test func 校验发现各类问题() {
        var fp = generate(.windows, seed: 1)
        fp.userAgent = "  "
        fp.screenWidth = 100
        fp.devicePixelRatio = 5
        fp.timezone = "Mars/Olympus"
        fp.hardwareConcurrency = 0
        fp.webglRenderer = ""
        fp.mediaDevices.videoinput = 9
        #expect(FingerprintGenerator.issues(in: fp, language: "zh_CN") == [
            .emptyUserAgent, .invalidScreen, .invalidPixelRatio, .invalidTimezone("Mars/Olympus"),
            .invalidLanguage("zh_CN"), .invalidHardware, .emptyWebGL, .invalidMediaDevices,
        ])
    }

    @Test func 解码旧版指纹JSON() throws {
        let json = """
        {"userAgent":"Mozilla/5.0","platform":"Win32","screenWidth":1920,"screenHeight":1080,
         "hardwareConcurrency":8,"deviceMemory":8,"webglVendor":"Google Inc. (NVIDIA)",
         "webglRenderer":"ANGLE (NVIDIA, NVIDIA GeForce RTX 3060 Direct3D11 vs_5_0 ps_5_0, D3D11)",
         "timezone":"America/New_York","timezoneOffset":300,"devicePixelRatio":1.25,"maxTouchPoints":0,
         "doNotTrack":null,"canvasNoiseSeed":123,"audioNoiseSeed":456,"webrtcPolicy":"public_only",
         "connectionType":"4g","connectionDownlink":5.6,"connectionRtt":100,
         "mediaDevices":{"audioinput":1,"videoinput":0,"audiooutput":2},"fonts":["Arial","Tahoma"]}
        """
        let fp = try JSONDecoder().decode(Fingerprint.self, from: Data(json.utf8))
        #expect(fp.doNotTrack == nil)
        #expect(fp.webrtcPolicy == .publicOnly)
        #expect(fp.devicePixelRatio == 1.25)
        #expect(fp.mediaDevices.audiooutput == 2)
        let encoded = try BrowserRepository.encodeFingerprint(fp)
        #expect(BrowserRepository.decodeFingerprint(encoded) == fp)
        #expect(encoded.contains(#""webrtcPolicy":"public_only""#))
    }

    @Test func 概要文案() {
        #expect(FingerprintSummary.gpuName(fromRenderer: "ANGLE (NVIDIA, NVIDIA GeForce RTX 3060 Direct3D11 vs_5_0 ps_5_0, D3D11)") == "NVIDIA GeForce RTX 3060")
        #expect(FingerprintSummary.gpuName(fromRenderer: "ANGLE (Apple, ANGLE Metal Renderer: Apple M2, Unspecified Version)") == "Apple M2")
        #expect(FingerprintSummary.gpuName(fromRenderer: "ANGLE (Intel, Mesa Intel(R) UHD Graphics 630 (CFL GT2), OpenGL 4.6)") == "Mesa Intel(R) UHD Graphics 630")
        #expect(FingerprintSummary.gpuName(fromRenderer: "Custom GPU") == "Custom GPU")
        #expect(FingerprintSummary.utcLabel(offsetMinutes: -480) == "UTC+8")
        #expect(FingerprintSummary.utcLabel(offsetMinutes: 240) == "UTC-4")
        #expect(FingerprintSummary.utcLabel(offsetMinutes: -330) == "UTC+5:30")
        #expect(FingerprintSummary.utcLabel(offsetMinutes: 0) == "UTC+0")
        #expect(FingerprintSummary.pixelRatioLabel(2) == "2x")
        #expect(FingerprintSummary.pixelRatioLabel(1.25) == "1.25x")
    }
}

@Suite struct ChromeLocatorTests {
    @Test func 版本号格式() {
        #expect(ChromeLocator.isChromeVersion("142.0.7444.60"))
        #expect(!ChromeLocator.isChromeVersion("142.0"))
        #expect(!ChromeLocator.isChromeVersion("142.0.x.1"))
        #expect(!ChromeLocator.isChromeVersion("142..1.1"))
    }

    @Test func 从应用包读取版本() throws {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("bw-use-chrome-\(UUID().uuidString).app")
        defer { try? FileManager.default.removeItem(at: app) }
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "143.0.1.2"], format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        #expect(ChromeLocator.version(ofApp: app) == "143.0.1.2")
        #expect(ChromeLocator.version(ofApp: app.appendingPathComponent("missing")) == nil)
    }
}
