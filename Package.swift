// swift-tools-version: 6.0
import PackageDescription

// The enclosing directory name contains spaces, so the package name is set explicitly
// rather than being derived from the path.
let package = Package(
    name: "SayingType",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SayingTypeCore", targets: ["SayingTypeCore"]),
        .library(name: "WhisperKitEngine", targets: ["WhisperKitEngine"]),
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
    ],
    targets: [
        // Pure text pipeline. No AppKit, no AVFoundation, no WhisperKit.
        // Everything here must run under `swift test` with no audio, no GUI and no permissions.
        .target(
            name: "SayingTypeCore",
            dependencies: [.product(name: "Yams", package: "Yams")]
        ),
        // The only target allowed to import WhisperKit.
        .target(
            name: "AppleSpeechEngine",
            dependencies: ["SayingTypeCore"]
        ),
        .target(
            name: "WhisperKitEngine",
            dependencies: [
                "SayingTypeCore",
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
            ]
        ),
        .executableTarget(
            name: "SayingTypeCLI",
            dependencies: [
                "SayingTypeCore",
                "SayingTypePlatform",
                "WhisperKitEngine",
                .product(name: "ArgumentParser", package: "swift-argument-parser"), "AppleSpeechEngine",
        ]
        ),
        // Microphone, hotkey, permissions and cursor insertion. Separate from the app so
        // that the platform pieces can be exercised from the CLI, where they are far easier
        // to test than through a menu bar.
        .target(
            name: "SayingTypePlatform",
            dependencies: ["SayingTypeCore"],
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
            ]
        ),
        // The menu-bar app. Still AppKit. It was written when the only toolchain here was the
        // Command Line Tools, which ship no SwiftUIMacros plugin, so @State was a compile
        // error. Xcode lifted that on 2026-12-16 and the interface is due to move to SwiftUI.
        // The recording HUD must not take focus either way, so it stays in an AppKit panel.
        .executableTarget(
            name: "SayingTypeApp",
            dependencies: ["SayingTypeCore", "SayingTypePlatform", "WhisperKitEngine", "AppleSpeechEngine",
        ],
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .testTarget(
            name: "SayingTypePlatformTests",
            dependencies: ["SayingTypePlatform"]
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
