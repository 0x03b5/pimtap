// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PimTap",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PimTap", targets: ["PimTap"])],
    targets: [
        .target(name: "PimTapLocalization", resources: [.process("Resources")]),
        .target(name: "PowerSupport"),
        .executableTarget(name: "PimTapLidService", dependencies: ["PowerSupport"]),
        .target(name: "PimTapKit", dependencies: ["PimTapLocalization", "PowerSupport"],
                resources: [.copy("Plugins/Market")]),
        .executableTarget(name: "PimTap", dependencies: ["PimTapKit"]),
        // Reference plugin logic is a test dependency only. App builds never link it.
        .target(name: "PluginLogic", dependencies: ["PimTapLocalization"], path: "Plugins/Logic"),
        .testTarget(name: "PimTapTests", dependencies: ["PowerSupport", "PimTapKit", "PluginLogic"]),
        .executableTarget(name: "NativeSmoke", dependencies: ["PimTapKit"], path: "Tests/NativeSmoke"),
    ]
)
