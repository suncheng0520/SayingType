// swift-tools-version: 6.0
import PackageDescription

// The enclosing directory name contains spaces, so the package name is set explicitly
// rather than being derived from the path.
let package = Package(
    name: "SayingType",
    // iOS is for the phone app in `iOS/`, which is an Xcode project of its own and links
    // only the libraries that have no AppKit in them.
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "SayingTypeCore", targets: ["SayingTypeCore"]),
        .library(name: "AppleSpeechEngine", targets: ["AppleSpeechEngine"]),
        .library(name: "SayingTypePhone", targets: ["SayingTypePhone"]),
        .library(name: "SayingTypeAudio", targets: ["SayingTypeAudio"]),
        .library(name: "WhisperKitEngine", targets: ["WhisperKitEngine"]),
        .library(name: "Qwen3ASREngine", targets: ["Qwen3ASREngine"]),
        .executable(name: "sayingtype", targets: ["SayingTypeCLI"]),
        .executable(name: "SayingTypeApp", targets: ["SayingTypeApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        // Pinned exactly. This is the largest dependency and the one whose API the engine
        // target sits directly on top of, so upgrades are a deliberate act with a test run,
        // not something a resolve can do quietly.
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift.git", exact: "1.1.0"),
        // Apple's array framework, for the Qwen3-ASR engine. Pinned exactly for the same
        // reason: the engine is written directly against its operations. It brings
        // swift-numerics with it and nothing else. Building it needs Xcode's Metal
        // Toolchain component, because its GPU kernels are Metal shaders.
        .package(url: "https://github.com/ml-explore/mlx-swift.git", exact: "0.33.1"),
    ],
    targets: [
        // Pure text pipeline. No AppKit, no AVFoundation, no WhisperKit.
        // Everything here must run under `swift test` with no audio, no GUI and no permissions.
        // The one resource is data, not code: OpenCC's table of Simplified phrases and the
        // Traditional each is written as, unmodified, with its licence beside it. Copied as
        // a folder, so the files keep their names and nothing is processed.
        .target(
            name: "SayingTypeCore",
            dependencies: [.product(name: "Yams", package: "Yams")],
            resources: [.copy("Resources/opencc")]
        ),
        // The system's own recogniser, through the Speech framework. No model to download.
        .target(
            name: "AppleSpeechEngine",
            dependencies: ["SayingTypeCore"]
        ),
        // What the phone app and its keyboard decide, as values: what a tap on the one
        // button means, and the one sentence handed from the app to the keyboard. Foundation
        // only and no dependency, because the keyboard links it and a keyboard is given
        // very little memory. The app itself is the Xcode project in `iOS/`.
        .target(name: "SayingTypePhone"),
        // The only target allowed to import WhisperKit.
        .target(
            name: "WhisperKitEngine",
            dependencies: [
                "SayingTypeCore",
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
            ]
        ),
        // The only target allowed to import MLX, with its own tests. Qwen3-ASR written
        // against MLX's array operations: the model, its tokenizer and its audio features
        // are all in here.
        .target(
            name: "Qwen3ASREngine",
            dependencies: [
                "SayingTypeCore",
                .product(name: "MLX", package: "mlx-swift"),
            ]
        ),
        // Every command, as a library, so that two programs can run them: `sayingtype`,
        // and the app when it is started with `--command`. The second exists because of
        // the system's recogniser, which macOS lets an app ask for and a bare executable
        // not; the app runs only the commands that read a file.
        .target(
            name: "SayingTypeCommands",
            dependencies: [
                "SayingTypeCore",
                "SayingTypePlatform",
                "WhisperKitEngine",
                "Qwen3ASREngine",
                "AppleSpeechEngine",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .executableTarget(
            name: "SayingTypeCLI",
            dependencies: ["SayingTypeCommands"]
        ),
        // Turning what a microphone gives into the 16 kHz mono an engine takes. On its own
        // because it is the one piece of audio code with nothing of the Mac in it, so the
        // phone app records through the same converter, and the same tests hold it.
        .target(
            name: "SayingTypeAudio",
            linkerSettings: [.linkedFramework("AVFoundation")]
        ),
        // Microphone, hotkey, permissions and cursor insertion. Separate from the app so
        // that the platform pieces can be exercised from the CLI, where they are far easier
        // to test than through a menu bar.
        .target(
            name: "SayingTypePlatform",
            dependencies: ["SayingTypeCore", "SayingTypeAudio"],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
            ]
        ),
        // What the app shows and what a person can set: the indicator, the result, the
        // settings window, and the settings themselves. SwiftUI, with the two floating
        // panels in AppKit windows that cannot take focus. No recognition engine is
        // imported here, so all of it builds, renders and is tested without a model.
        .target(
            name: "SayingTypeInterface",
            dependencies: ["SayingTypeCore", "SayingTypePlatform"],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("SwiftUI")]
        ),
        // The menu-bar app: the menu, and the controller that joins the trigger, the
        // recorder, an engine, the pipeline and the interface. The menu is AppKit; what it
        // opens is in SayingTypeInterface.
        .executableTarget(
            name: "SayingTypeApp",
            dependencies: [
                "SayingTypeCore", "SayingTypePlatform", "SayingTypeInterface",
                "WhisperKitEngine", "AppleSpeechEngine", "Qwen3ASREngine",
                "SayingTypeCommands",
            ],
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .testTarget(
            name: "SayingTypeInterfaceTests",
            dependencies: ["SayingTypeInterface", "SayingTypeCore", "SayingTypePlatform"]
        ),
        .testTarget(
            name: "SayingTypePlatformTests",
            dependencies: ["SayingTypePlatform", "SayingTypeAudio"]
        ),
        // What is done with the pieces the system's recogniser reports. The recogniser
        // itself is never asked anything here: it answers an application and nobody else.
        .testTarget(
            name: "AppleSpeechEngineTests",
            dependencies: ["AppleSpeechEngine", "SayingTypeCore"]
        ),
        // Everything in the Qwen3-ASR engine that can be checked without the model: the
        // tokenizer, the prompt, the audio features and the download.
        .testTarget(
            name: "Qwen3ASREngineTests",
            dependencies: [
                "Qwen3ASREngine", "SayingTypeCore",
                // To rehearse a failure of MLX's with a real one; see `InstalledModelTests`.
                .product(name: "MLX", package: "mlx-swift"),
            ]
        ),
        .testTarget(
            name: "SayingTypePhoneTests",
            // The core is here to try the rules the phone asks for on a sentence. The
            // target itself has none of it: the keyboard links that.
            dependencies: ["SayingTypePhone", "SayingTypeCore"]
        ),
        .testTarget(
            name: "SayingTypeCoreTests",
            dependencies: [
                "SayingTypeCore",
                .product(name: "Yams", package: "Yams"),
            ]
        ),
    ]
)
