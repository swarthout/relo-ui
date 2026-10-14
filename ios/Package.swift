// swift-tools-version: 6.0
import PackageDescription
import Foundation

let legacySettings:[SwiftSetting] = ProcessInfo.processInfo.environment["RELO_LEGACY_CORE"] == "1" ? [.define("RELO_LEGACY_CORE")] : []

let package = Package(
    name: "ReloUI",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "ReloCore", targets: ["ReloCore"]),
        .library(name: "ReloUIKit", targets: ["ReloUIKit"]),
        .library(name: "ReloUI", targets: ["ReloUI"]),
        .library(name: "ReloSwiftUI", targets: ["ReloSwiftUI"]),
        .executable(name: "relo-chat-validate", targets: ["ReloChatValidator"]),
    ],
    targets: [
        .binaryTarget(name: "ReloMotion", path: ".rust/ReloMotion.xcframework"),
        .binaryTarget(name:"ReloRustInternalFFI",path:"artifacts/rust/ReloRustInternalFFI.xcframework"),
        .target(name:"ReloRustInternal",dependencies:["ReloRustInternalFFI"],path:"artifacts/rust/Sources/ReloRustInternal"),
        .target(name: "ReloCore",dependencies:["ReloRustInternal", "ReloMotion"],swiftSettings:legacySettings),
        .target(name: "ReloUIKit", dependencies: ["ReloCore"]),
        .target(name: "ReloUI", dependencies: ["ReloCore", "ReloUIKit"]),
        .target(name: "ReloSwiftUI", dependencies: ["ReloCore", "ReloUIKit"]),
        .executableTarget(name: "ReloChatValidator", dependencies: ["ReloCore"], path: "Tools/ChatValidator"),
        .testTarget(name: "ReloCoreTests", dependencies: ["ReloCore"],swiftSettings:legacySettings),
        .testTarget(name: "ReloUIKitTests", dependencies: ["ReloUIKit", "ReloSwiftUI"]),
    ],
    swiftLanguageModes: [.v6]
)
