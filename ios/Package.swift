// swift-tools-version: 6.0
import PackageDescription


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
        .binaryTarget(name:"ReloRustInternalFFI",path:"artifacts/rust/ReloRustInternalFFI.xcframework"),
        .target(name:"ReloRustInternal",dependencies:["ReloRustInternalFFI"],path:"artifacts/rust/Sources/ReloRustInternal"),
        .target(name: "ReloCore",dependencies:["ReloRustInternal", "ReloRustInternalFFI"]),
        .target(name: "ReloUIKit", dependencies: ["ReloCore", "ReloRustInternal"]),
        .target(name: "ReloUI", dependencies: ["ReloCore", "ReloUIKit"]),
        .target(name: "ReloSwiftUI", dependencies: ["ReloCore", "ReloUIKit"]),
        .executableTarget(name: "ReloChatValidator", dependencies: ["ReloCore"], path: "Tools/ChatValidator"),
        .testTarget(name: "ReloCoreTests", dependencies: ["ReloCore"]),
        .testTarget(name: "ReloUIKitTests", dependencies: ["ReloUIKit", "ReloSwiftUI"]),
    ],
    swiftLanguageModes: [.v6]
)
