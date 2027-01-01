// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Plasma",
    platforms: [.macOS(.v15)],
    targets: [
        // Everything that isn't AppKit: the history, search, kinds, storage, encryption, transforms.
        // Pure and fast to test.
        .target(name: "PlasmaCore"),
        // The menu-bar app: popup, clipboard watching, pasting, settings.
        .executableTarget(name: "Plasma", dependencies: ["PlasmaCore"]),
        // Measures search and load speed on large generated histories.
        .executableTarget(name: "PlasmaBench", dependencies: ["PlasmaCore"]),
        .testTarget(name: "PlasmaCoreTests", dependencies: ["PlasmaCore"]),
        .testTarget(name: "PlasmaTests", dependencies: ["Plasma", "PlasmaCore"]),
    ]
)
