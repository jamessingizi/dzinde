// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dzinde",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "DzindeCore", targets: ["DzindeCore"]),
        .executable(name: "DzindeMac", targets: ["DzindeMac"])
    ],
    targets: [
        .target(
            name: "DzindeCore",
            path: "Sources/DzindeCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedLibrary("z")
            ]
        ),
        .executableTarget(
            name: "DzindeMac",
            dependencies: ["DzindeCore"],
            path: "Sources/DzindeMac",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "DzindeCoreTests",
            dependencies: ["DzindeCore"],
            path: "tests/DzindeCoreTests"
        )
    ]
)
