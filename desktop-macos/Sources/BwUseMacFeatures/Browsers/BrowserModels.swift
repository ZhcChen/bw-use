import Foundation

/// 浏览器指纹所模拟的操作系统。原始值与旧版数据保持一致，便于导入。
public enum BrowserOS: String, CaseIterable, Identifiable, Sendable {
    case macOS = "mac"
    case windows = "win"
    case linux

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .macOS: "macOS"
        case .windows: "Windows"
        case .linux: "Linux"
        }
    }
}

public struct BrowserGroup: Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    /// `#rrggbb`
    public var colorHex: String
    public var sortOrder: Int

    public init(id: String, name: String, colorHex: String, sortOrder: Int) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.sortOrder = sortOrder
    }

    /// 新建分组按顺序轮流取色。
    public static let palette = ["#ff9f0a", "#bf5af2", "#30d158", "#64d2ff", "#ff375f", "#5e5ce6", "#00c7be", "#ff6b35"]
}

public struct BrowserProfile: Identifiable, Hashable, Sendable {
    public let id: String
    /// 面向用户的编号，从 1001 起递增，删除后不复用。
    public let serial: Int
    public var name: String
    public var groupID: String?
    public var note: String
    public var os: BrowserOS
    /// 浏览器界面语言与 `navigator.language`，BCP 47 格式。
    public var language: String
    /// 早期版本创建的浏览器没有指纹，打开编辑页时补生成。
    public var fingerprint: Fingerprint?
    /// 代理（含密码，存本库）。
    public var proxy: ProxyConfig?
    /// 启动时加 `--disable-web-security`，仅调试用。
    public var disableCors: Bool
    /// 语言、时区跟随出口 IP（启动前检测后改写）。
    public var followProxyLanguage: Bool
    public var followProxyTimezone: Bool
    /// 最近一次出口检测。
    public var exit: ExitStatus?
    public let createdAt: Date
    public var lastOpenedAt: Date?

    public init(
        id: String, serial: Int, name: String, groupID: String?, note: String, os: BrowserOS,
        language: String = BrowserDraft.defaultLanguage, fingerprint: Fingerprint? = nil,
        proxy: ProxyConfig? = nil, disableCors: Bool = false,
        followProxyLanguage: Bool = false, followProxyTimezone: Bool = false, exit: ExitStatus? = nil,
        createdAt: Date, lastOpenedAt: Date?
    ) {
        self.id = id
        self.serial = serial
        self.name = name
        self.groupID = groupID
        self.note = note
        self.os = os
        self.language = language
        self.fingerprint = fingerprint
        self.proxy = proxy
        self.disableCors = disableCors
        self.followProxyLanguage = followProxyLanguage
        self.followProxyTimezone = followProxyTimezone
        self.exit = exit
        self.createdAt = createdAt
        self.lastOpenedAt = lastOpenedAt
    }
}

/// 新建或编辑浏览器时填写的内容。
public struct BrowserDraft: Equatable, Sendable {
    public static let defaultLanguage = "zh-CN"

    public var name: String
    public var groupID: String?
    public var note: String
    public var os: BrowserOS
    public var language: String
    public var fingerprint: Fingerprint?
    /// 含密码的完整代理配置；nil 表示直连。
    public var proxy: ProxyConfig?
    public var disableCors: Bool
    public var followProxyLanguage: Bool
    public var followProxyTimezone: Bool

    public init(
        name: String = "", groupID: String? = nil, note: String = "", os: BrowserOS = .macOS,
        language: String = BrowserDraft.defaultLanguage, fingerprint: Fingerprint? = nil,
        proxy: ProxyConfig? = nil, disableCors: Bool = false,
        followProxyLanguage: Bool = false, followProxyTimezone: Bool = false
    ) {
        self.name = name
        self.groupID = groupID
        self.note = note
        self.os = os
        self.language = language
        self.fingerprint = fingerprint
        self.proxy = proxy
        self.disableCors = disableCors
        self.followProxyLanguage = followProxyLanguage
        self.followProxyTimezone = followProxyTimezone
    }

    public init(_ profile: BrowserProfile) {
        self.init(
            name: profile.name, groupID: profile.groupID, note: profile.note, os: profile.os,
            language: profile.language, fingerprint: profile.fingerprint,
            proxy: profile.proxy, disableCors: profile.disableCors,
            followProxyLanguage: profile.followProxyLanguage, followProxyTimezone: profile.followProxyTimezone
        )
    }

    /// 启动前是否需要检测出口：配了代理，或者语言 / 时区要跟随出口 IP。
    public var needsExitCheck: Bool { proxy != nil || followProxyLanguage || followProxyTimezone }
}

public enum BrowserLibraryError: Error, LocalizedError, Equatable {
    case emptyName
    case nameTooLong(limit: Int)
    case duplicateGroupName(String)
    case groupNotFound
    case browserNotFound
    case invalidFingerprint(String)
    case invalidProxy(String)
    case unsupportedSchemaVersion(found: Int, supported: Int)

    public var errorDescription: String? {
        switch self {
        case .emptyName: "名称不能为空"
        case .nameTooLong(let limit): "名称不能超过 \(limit) 个字符"
        case .duplicateGroupName(let name): "已经有名为「\(name)」的分组"
        case .groupNotFound: "分组不存在，可能已被删除"
        case .browserNotFound: "浏览器不存在，可能已被删除"
        case .invalidFingerprint(let message): message
        case .invalidProxy(let message): message
        case .unsupportedSchemaVersion(let found, let supported):
            "数据库版本为 \(found)，当前客户端最高支持 \(supported)，请升级客户端"
        }
    }
}

extension BrowserProfile {
    /// 启动前是否需要检测出口：配了代理，或者语言 / 时区要跟随出口 IP。
    public var needsExitCheck: Bool { proxy != nil || followProxyLanguage || followProxyTimezone }
}
