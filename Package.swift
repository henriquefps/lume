// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Lume",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [.library(name: "LumeCore", targets: ["LumeCore"])],
    targets: [
        // All app code. A library so `swift build` and the Xcode app target (project.yml) share it.
        .target(
            name: "LumeCore",
            path: "Sources/LumeCore",
            resources: [.copy("Resources/Fonts"), .copy("Resources/MenuBar"), .process("Resources/Localization")],
            // Linked explicitly: autolinking from the static library missed it in the Xcode app.
            linkerSettings: [.linkedFramework("AVKit")]
        ),
        .executableTarget(name: "Lume", dependencies: ["LumeCore"], path: "Sources/Lume"),
        .testTarget(name: "LumeCoreTests", dependencies: ["LumeCore"], path: "Tests/LumeCoreTests"),
    ]
)
