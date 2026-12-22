// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClaudeDeck",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ClaudeDeck", targets: ["ClaudeDeck"])],
    targets: [
        .target(name: "DeckCore"),
        .executableTarget(name: "ClaudeDeck", dependencies: ["DeckCore"]),
        .executableTarget(name: "DeckChecks", dependencies: ["DeckCore"], path: "Tests/DeckCoreTests")
    ]
)
