// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "WhisperMax",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "WhisperMax", targets: ["WhisperMax"]),
        // The Xcode project (project.yml) builds the signed app and links these libraries.
        .library(name: "WhisperMaxCore", targets: ["WhisperMaxCore"]),
        .library(name: "WhisperMaxParakeet", targets: ["WhisperMaxParakeet"]),
        .library(name: "WhisperMaxPolish", targets: ["WhisperMaxPolish"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", exact: "1.2.0"),
        // Parakeet speech models on Core ML. No traits: only speech recognition is compiled in, not
        // its text-to-speech, speaker diarization or bundled text-normalization engine.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8", traits: []),
        // Smarter clean-up: Apple's MLX runs the language model on the GPU; swift-transformers reads its
        // tokenizer. No traits: the FoundationModels adapter is not needed.
        .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", exact: "3.33.0", traits: []),
        .package(url: "https://github.com/huggingface/swift-transformers.git", exact: "1.4.0"),
    ],
    targets: [
        // Pure logic with no system dependencies, so it can be unit tested.
        .target(name: "WhisperMaxCore", path: "Sources/WhisperMaxCore"),
        // The only code that touches FluidAudio, behind a small API.
        .target(
            name: "WhisperMaxParakeet",
            dependencies: ["WhisperMaxCore", .product(name: "FluidAudio", package: "FluidAudio")],
            path: "Sources/WhisperMaxParakeet"
        ),
        // The only code that touches MLX, behind a small API (see Polisher in the app).
        .target(
            name: "WhisperMaxPolish",
            dependencies: [
                "WhisperMaxCore",
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ],
            path: "Sources/WhisperMaxPolish"
        ),
        .executableTarget(
            name: "WhisperMax",
            dependencies: [
                "WhisperMaxCore",
                "WhisperMaxParakeet",
                "WhisperMaxPolish",
                .product(name: "WhisperKit", package: "WhisperKit"),
            ],
            path: "Sources/WhisperMax"
        ),
        .testTarget(
            name: "WhisperMaxCoreTests",
            dependencies: ["WhisperMaxCore"],
            path: "Tests/WhisperMaxCoreTests"
        ),
        .testTarget(
            name: "WhisperMaxParakeetTests",
            dependencies: ["WhisperMaxParakeet"],
            path: "Tests/WhisperMaxParakeetTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
