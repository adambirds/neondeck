// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NeonDeck",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "NeonDeck", targets: ["NeonDeck"]),
        .library(name: "DeckUI", targets: ["DeckUI"]),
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
        .target(name: "MacSupport", dependencies: ["DeckCore"]),
        .executableTarget(name: "NeonDeck", dependencies: ["DeckUI", "MacSupport"]),
        .testTarget(name: "OBSKitTests", dependencies: ["OBSKit"]),
        .testTarget(name: "DeckCoreTests", dependencies: ["DeckCore", "TwitchKit"]),
        .testTarget(name: "TwitchKitTests", dependencies: ["TwitchKit"]),
    ]
)
