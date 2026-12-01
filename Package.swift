// swift-tools-version:5.10
// Soul Evolution Lab — Native macOS control plane for SoulCore evolution (SwiftPM only, zero external dependencies).
//   swift test                → SoulLabKit unit tests
//   sh scripts/build-app.sh   → dist/Soul Evolution Lab.app
import PackageDescription

let package = Package(
    name: "SoulEvolutionLab",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "SoulLabKit", targets: ["SoulLabKit"]),
        .executable(name: "SoulEvolutionLab", targets: ["SoulEvolutionLab"]),
    ],
    targets: [
        .target(
            name: "SoulLabKit",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "SoulEvolutionLab",
            dependencies: ["SoulLabKit"]
        ),
        .testTarget(
            name: "SoulLabKitTests",
            dependencies: ["SoulLabKit"],
            exclude: ["Fixtures"]
        ),
    ]
)
