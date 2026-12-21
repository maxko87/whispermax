// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "WhisperMax",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "WhisperMax", targets: ["WhisperMax"]),
        // The Xcode project (project.yml) builds the signed app and links this library.
        .library(name: "WhisperMaxCore", targets: ["WhisperMaxCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.2.0"),
    ],
    targets: [
        // Pure logic with no system dependencies, so it can be unit tested.
        .target(name: "WhisperMaxCore", path: "Sources/WhisperMaxCore"),
        .executableTarget(
            name: "WhisperMax",
            dependencies: [
                "WhisperMaxCore",
                .product(name: "WhisperKit", package: "WhisperKit"),
            ],
            path: "Sources/WhisperMax"
        ),
        .testTarget(
            name: "WhisperMaxCoreTests",
            dependencies: ["WhisperMaxCore"],
            path: "Tests/WhisperMaxCoreTests"
        ),
    ]
)
