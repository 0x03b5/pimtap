// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PimTap",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "PimTap", targets: ["PimTap"])],
    targets: [
        .target(name: "PimTapLocalization", resources: [.process("Resources")]),
        .target(name: "FinderSupport", dependencies: ["PimTapLocalization"],
                resources: [.copy("Templates")], swiftSettings: [.unsafeFlags(["-application-extension"])]),
        .executableTarget(name: "PimTapFinder", dependencies: ["FinderSupport"],
                          swiftSettings: [.unsafeFlags(["-application-extension"])],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]),
        .executableTarget(name: "PimTapFinderActions", dependencies: ["FinderSupport"]),
        .target(name: "PowerSupport"),
        .executableTarget(name: "PimTapLidService", dependencies: ["PowerSupport"]),
        .target(name: "PimTapKit", dependencies: ["PimTapLocalization", "PowerSupport", "FinderSupport"],
                resources: [.copy("Plugins/Market")]),
        .executableTarget(name: "PimTap", dependencies: ["PimTapKit"]),
        // Reference plugin logic is a test dependency only. App builds never link it.
        .target(name: "PluginLogic", dependencies: ["PimTapLocalization"], path: "Plugins/Logic"),
        .testTarget(name: "PimTapTests", dependencies: ["PowerSupport", "PimTapKit", "PluginLogic", "FinderSupport", "PimTapFinder"]),
        .executableTarget(name: "NativeSmoke", dependencies: ["PimTapKit", "FinderSupport"], path: "Tests/NativeSmoke"),
    ]
)
