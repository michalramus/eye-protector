// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EyeProtector",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "EyeProtectorCore"),
        .target(name: "CurfewCore"),
        .target(name: "AnkiCore"),
        .target(name: "MediaGuardCore"),
        .target(
            name: "ShieldUI",
            dependencies: ["EyeProtectorCore", "MediaGuardCore"]
        ),
        .executableTarget(
            name: "EyeProtectorApp",
            dependencies: ["EyeProtectorCore", "ShieldUI", "AnkiCore"]
        ),
        .executableTarget(
            name: "CurfewApp",
            dependencies: ["CurfewCore", "EyeProtectorCore", "ShieldUI"]
        ),
        .testTarget(
            name: "EyeProtectorCoreTests",
            dependencies: ["EyeProtectorCore"]
        ),
        .testTarget(
            name: "AnkiCoreTests",
            dependencies: ["AnkiCore"]
        ),
        .testTarget(
            name: "MediaGuardCoreTests",
            dependencies: ["MediaGuardCore"]
        ),
        .testTarget(
            name: "CurfewCoreTests",
            dependencies: ["CurfewCore"]
        ),
    ]
)
