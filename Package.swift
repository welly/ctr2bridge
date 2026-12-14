// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CTR2Bridge",
    platforms: [.macOS(.v14)],
    targets: [
        // The bridge itself: MIDI input, the engine, the radio links, the config store and Quad programming.
        // No user interface, so the app and the command-line tool share it and it can be tested.
        .target(
            name: "CTR2Core",
            path: "Sources/CTR2Core",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedFramework("CoreMIDI"), .linkedFramework("IOKit")]
        ),
        // The Mac app: menu bar + window, the configurator, Quad programming.
        .executableTarget(
            name: "CTR2App",
            dependencies: ["CTR2Core"],
            path: "Sources/CTR2App",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Developer tool: monitor, ports, run/check, quad export/write/import.
        .executableTarget(
            name: "ctr2bridge",
            dependencies: ["CTR2Core"],
            path: "Sources/CTR2Bridge",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "CTR2CoreTests",
            dependencies: ["CTR2Core"],
            path: "Tests/CTR2CoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
