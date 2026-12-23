// swift-tools-version: 6.2
import PackageDescription

// El cifrado viene con iOS. En Linux, donde solo corren las pruebas, la misma API la da swift-crypto.
#if os(Linux)
let packages: [Package.Dependency] = [.package(url: "https://github.com/apple/swift-crypto.git", exact: "5.4.0")]
let crypto: [Target.Dependency] = [
    .product(name: "Crypto", package: "swift-crypto"),
    .product(name: "CryptoExtras", package: "swift-crypto"),
]
#else
let packages: [Package.Dependency] = []
let crypto: [Target.Dependency] = []
#endif

let package = Package(
    name: "CoreKit",
    defaultLocalization: "es",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "CoreKit", targets: ["CoreKit"])],
    dependencies: packages,
    targets: [
        .target(name: "CoreKit", dependencies: crypto),
        .testTarget(name: "CoreKitTests", dependencies: ["CoreKit"]),
    ]
)
