// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WeChatSDK",
    platforms: [.iOS(.v12)],
    products: [.library(name: "WeChatSDK", targets: ["WeChatSDK"])],
    targets: [
        .binaryTarget(
            name: "WechatOpenSDK",
            url: "https://dldir1.qq.com/WechatWebDev/opensdk/XCFramework/OpenSDK2.0.9.zip",
            checksum: "ebbdd935f840bedabe1c39ad6149356b37764645ff939ce0160a438520545697"
        ),
        .target(name: "WeChatSDK", dependencies: ["WechatOpenSDK"],
                resources: [.copy("PrivacyInfo.xcprivacy")], linkerSettings: [
            .linkedFramework("Security"), .linkedFramework("UIKit"),
            .linkedFramework("CoreGraphics"), .linkedFramework("WebKit"),
            .linkedLibrary("z"), .linkedLibrary("sqlite3"), .linkedLibrary("c++")
        ])
    ]
)
