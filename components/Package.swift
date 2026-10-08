// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReloUIComponents",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "ReloUIComponents", targets: ["ReloUIComponents"])],
    dependencies: [.package(name: "ReloUI", path: "../ios")],
    targets: [
        .target(name: "ReloUIComponents", dependencies: [
            .product(name: "ReloCore", package: "ReloUI"),
            .product(name: "ReloUIKit", package: "ReloUI"),
        ], path: "ios/Sources/ReloUIComponents"),
        .testTarget(name: "ReloUIComponentsTests", dependencies: ["ReloUIComponents"], path: "ios/Tests/ReloUIComponentsTests"),
    ],
    swiftLanguageModes: [.v6]
)
