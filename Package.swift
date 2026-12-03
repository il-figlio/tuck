// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tuck",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TuckCore", targets: ["TuckCore"]),
        .executable(name: "Tuck", targets: ["Tuck"]),
        .executable(name: "tuckctl", targets: ["TuckCLI"]),
    ],
    targets: [
        .target(
            name: "TuckCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Tuck",
            dependencies: ["TuckCore"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
            ]
        ),
        .executableTarget(
            name: "TuckCLI",
            dependencies: ["TuckCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "TuckTests",
            dependencies: ["TuckCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
