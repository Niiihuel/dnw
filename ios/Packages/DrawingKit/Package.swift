// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DrawingKit",
    defaultLocalization: "es",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "DrawingKit", targets: ["DrawingKit"])],
    targets: [
        .target(name: "DrawingKit", resources: [.process("Resources")]),
        .testTarget(name: "DrawingKitTests", dependencies: ["DrawingKit"]),
    ]
)
