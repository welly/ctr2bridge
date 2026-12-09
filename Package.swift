// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CTR2Bridge",
    platforms: [.macOS(.v13)],
    targets: [
        // The bridge itself: MIDI input, the engine, and the radio links. No command-line code,
        // so it can be tested and later reused by a menu-bar app.
        .target(
            name: "CTR2Core",
            path: "Sources/CTR2Core",
            linkerSettings: [.linkedFramework("CoreMIDI")]
        ),
        .executableTarget(
            name: "ctr2bridge",
            dependencies: ["CTR2Core"],
            path: "Sources/CTR2Bridge"
        ),
        .testTarget(
            name: "CTR2CoreTests",
            dependencies: ["CTR2Core"],
            path: "Tests/CTR2CoreTests"
        ),
    ]
)
