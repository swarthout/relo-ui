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
    ],
    targets: [
        .target(name: "ReloCore"),
        .target(name: "ReloUIKit", dependencies: ["ReloCore"]),
        .target(name: "ReloUI", dependencies: ["ReloCore", "ReloUIKit"]),
        .target(name: "ReloSwiftUI", dependencies: ["ReloCore", "ReloUIKit"]),
        .testTarget(name: "ReloCoreTests", dependencies: ["ReloCore"]),
        .testTarget(name: "ReloUIKitTests", dependencies: ["ReloUIKit", "ReloSwiftUI"]),
    ],
    swiftLanguageModes: [.v6]
)
