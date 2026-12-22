// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PimTap",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PimTap", targets: ["PimTap"])],
    targets: [
        .target(name: "PimTapKit"),
        .executableTarget(name: "PimTap", dependencies: ["PimTapKit"]),
        .testTarget(name: "PimTapTests", dependencies: ["PimTapKit"]),
        .executableTarget(name: "NativeSmoke", dependencies: ["PimTapKit"], path: "Tests/NativeSmoke"),
    ]
)
