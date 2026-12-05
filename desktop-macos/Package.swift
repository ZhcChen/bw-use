// swift-tools-version: 6.0
import PackageDescription

// bw-use macOS 原生客户端的本地包：全部界面与平台服务放在 BwUseMacFeatures，可直接 `swift test`；
// BwUseMac.xcodeproj 的 App target「BwUse」只保留 @main 入口、Info.plist、entitlements 与资源。
let package = Package(
    name: "BwUseMac",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "BwUseMacFeatures", targets: ["BwUseMacFeatures"]),
    ],
    targets: [
        .target(name: "BwUseMacFeatures"),
        .testTarget(
            name: "BwUseMacFeaturesTests",
            dependencies: ["BwUseMacFeatures"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
