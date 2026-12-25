// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "K1Deck",
    platforms: [.macOS(.v27)],
    targets: [
        .target(name: "K1DeckCore"),
        .executableTarget(name: "K1Deck", dependencies: ["K1DeckCore"]),
        .executableTarget(name: "K1Probe", dependencies: ["K1DeckCore"]),
        .testTarget(name: "K1DeckCoreTests", dependencies: ["K1DeckCore"]),
        .testTarget(name: "K1DeckTests", dependencies: ["K1Deck", "K1DeckCore"]),
    ],
    swiftLanguageModes: [.v6]
)
