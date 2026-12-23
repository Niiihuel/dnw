// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "DesignKit",
    defaultLocalization: "es",
    platforms: [.iOS(.v26)],
    products: [.library(name: "DesignKit", targets: ["DesignKit"])],
    dependencies: [.package(path: "../CoreKit"), .package(path: "../DrawingKit")],
    targets: [
        .target(name: "DesignKit", dependencies: ["CoreKit", "DrawingKit"], resources: [.process("Resources")])
    ]
)
