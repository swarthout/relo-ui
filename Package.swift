// swift-tools-version: 6.0
import PackageDescription

let release = "https://github.com/swarthout/relo-ui/releases/download/0.1.0-rc.1"

let package = Package(
    name: "ReloUI",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "ReloCore", targets: ["ReloCore"]),
        .library(name: "ReloUIKit", targets: ["ReloUIKit"]),
        .library(name: "ReloUI", targets: ["ReloUI"]),
        .library(name: "ReloSwiftUI", targets: ["ReloSwiftUI"]),
        .library(name: "ReloUIComponents", targets: ["ReloUIComponents"]),
        .executable(name: "relo-chat-validate", targets: ["ReloChatValidator"]),
    ],
    targets: [
        .binaryTarget(
            name: "ReloRustInternal",
            url: "\(release)/ReloRustInternal.xcframework.zip",
            checksum: "262e265b15df980299750a955f342bc30ec56d7f31e711946022d007ae5445b2"
        ),
        .binaryTarget(
            name: "ReloRustInternalFFI",
            url: "\(release)/ReloRustInternalFFI.xcframework.zip",
            checksum: "5ab07bd06051c06c9bfab37a6d04bd0b59f13658d76eb8eb8805ede3590c8a43"
        ),
        .target(
            name: "ReloCore",
            dependencies: ["ReloRustInternal", "ReloRustInternalFFI"],
            path: "ios/Sources/ReloCore"
        ),
        .target(
            name: "ReloUIKit",
            dependencies: ["ReloCore", "ReloRustInternal", "ReloRustInternalFFI"],
            path: "ios/Sources/ReloUIKit"
        ),
        .target(name: "ReloUI", dependencies: ["ReloCore", "ReloUIKit"], path: "ios/Sources/ReloUI"),
        .target(name: "ReloSwiftUI", dependencies: ["ReloCore", "ReloUIKit"], path: "ios/Sources/ReloSwiftUI"),
        .target(
            name: "ReloUIComponents",
            dependencies: ["ReloCore", "ReloUIKit"],
            path: "components/ios/Sources/ReloUIComponents"
        ),
        .executableTarget(
            name: "ReloChatValidator", dependencies: ["ReloCore"], path: "ios/Tools/ChatValidator"
        ),
        .testTarget(
            name: "ReloCoreTests",
            dependencies: ["ReloCore", "ReloRustInternal", "ReloRustInternalFFI"],
            path: "ios/Tests/ReloCoreTests"
        ),
        .testTarget(
            name: "ReloUIKitTests",
            dependencies: ["ReloUIKit", "ReloSwiftUI", "ReloUIComponents"],
            path: "ios/Tests/ReloUIKitTests"
        ),
        .testTarget(
            name: "ReloUIComponentsTests",
            dependencies: ["ReloUIComponents"],
            path: "components/ios/Tests/ReloUIComponentsTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
