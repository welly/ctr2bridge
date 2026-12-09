// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CTR2Bridge",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ctr2bridge",
            path: "Sources/CTR2Bridge",
            linkerSettings: [.linkedFramework("CoreMIDI")]
        )
    ]
)
