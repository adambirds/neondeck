// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NeonDeck",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "NeonDeck", targets: ["NeonDeck"]),
        .library(name: "DeckUI", targets: ["DeckUI"]),
    ],
    dependencies: [
        // Mac app updates from GitHub releases.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.7.0"),
    ],
    targets: [
        // Shared by every platform: the obs-websocket v5 client.
        .target(name: "OBSKit"),
        // Shared: Twitch sign-in and the Helix calls the deck uses.
        .target(name: "TwitchKit", dependencies: ["OBSKit"]),
        // Shared: deck state, settings, commands and persistence.
        .target(name: "DeckCore", dependencies: ["OBSKit", "TwitchKit"]),
        // Shared: SwiftUI views (deck grid, overlay editor, components).
        .target(name: "DeckUI", dependencies: ["DeckCore", "TwitchKit"]),
        // macOS only: window lookup, focus following, global hotkeys,
        // the overlay push server and reading OBS's local config.
        .target(name: "MacSupport", dependencies: ["DeckCore", "TwitchKit"]),
        .executableTarget(
            name: "NeonDeck",
            dependencies: [
                "DeckUI", "MacSupport",
                .product(name: "Sparkle", package: "Sparkle", condition: .when(platforms: [.macOS])),
            ],
            // build-app.sh puts Sparkle.framework in Contents/Frameworks.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "OBSKitTests", dependencies: ["OBSKit"]),
        .testTarget(name: "DeckCoreTests", dependencies: ["DeckCore", "TwitchKit"]),
        .testTarget(name: "TwitchKitTests", dependencies: ["TwitchKit"]),
    ]
)
