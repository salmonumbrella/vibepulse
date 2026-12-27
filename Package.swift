// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VibePulse",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "VibePulse", targets: ["VibePulse"]),
        .executable(name: "vibepulse-export", targets: ["vibepulse-export"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/sparkle-project/Sparkle",
            exact: "2.10.1"
        ),
    ],
    targets: [
        .target(name: "UsageExport"),
        .executableTarget(name: "vibepulse-export", dependencies: ["UsageExport"]),
        .executableTarget(
            name: "VibePulse",
            dependencies: [
                "UsageExport",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "Sources/VibePulse",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        .testTarget(
            name: "VibePulseTests",
            dependencies: ["VibePulse", "UsageExport"],
            path: "Tests/VibePulseTests"
        ),
    ]
)
