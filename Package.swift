// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PimTap",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PimTap", targets: ["PimTap"])],
    targets: [
        .target(name: "PimTapLocalization", resources: [.process("Resources")]),
        .target(name: "PimTapKit", dependencies: ["PimTapLocalization"]),
        .executableTarget(name: "PimTap", dependencies: ["PimTapKit"]),
        // Reference plugin logic is a test dependency only. App builds never link it.
        .target(name: "PluginLogic", dependencies: ["PimTapLocalization"], path: "Plugins/Logic"),
        .testTarget(name: "PimTapTests", dependencies: ["PimTapKit", "PluginLogic"]),
        .executableTarget(name: "NativeSmoke", dependencies: ["PimTapKit"], path: "Tests/NativeSmoke"),
    ]
)
