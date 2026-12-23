// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CoreKit",
    defaultLocalization: "es",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "CoreKit", targets: ["CoreKit"])],
    targets: [
        .target(name: "CoreKit"),
        .testTarget(name: "CoreKitTests", dependencies: ["CoreKit"]),
    ]
)
