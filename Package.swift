// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Jarvis",
    platforms: [.macOS(.v26)],
    targets: [
        // Pure logic: no windows, no mouse, no microphone.
        .target(name: "JarvisCore"),
        // Everything that touches the Mac: screen, mouse, keyboard, windows, microphone, keychain.
        .target(name: "JarvisMac", dependencies: ["JarvisCore"]),
        // What the user sees.
        .executableTarget(
            name: "Jarvis",
            dependencies: ["JarvisCore", "JarvisMac"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "JarvisCoreTests", dependencies: ["JarvisCore"]),
        // A window with a few buttons and fields that the tests click and type into.
        .executableTarget(name: "Fixture", path: "Tests/Fixture", swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "JarvisMacTests", dependencies: ["JarvisMac", "Fixture"]),
    ]
)
