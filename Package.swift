// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Windows",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.2.0"),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .executableTarget(
            name: "windows",
            dependencies: [
                "WindowKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        // The screenshot agent. Same window-server APIs as `windows`, but it
        // runs as a LaunchAgent inside the Aqua session so it can hold the
        // Screen Recording grant that an SSH session can never have.
        .executableTarget(
            name: "shotd",
            dependencies: ["WindowKit"]
        ),
        // A test app that raises real privacy prompts. It runs only in a VM, as
        // the bundle that scripts/bundle-promptlab.sh makes, and install.sh
        // leaves it out.
        .executableTarget(
            name: "PromptLab",
            dependencies: [
                "PromptLabKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            exclude: ["Info.plist"]
        ),
        // The parts of PromptLab that can be tested without a request: the
        // check for a VM, the kinds, and the log. Nothing here asks for access.
        .target(
            name: "PromptLabKit"
        ),
        // Everything the two tools share, and every decision worth testing.
        // Parsing and matching take window data as input, so tests use fixtures
        // and never touch the live window server.
        .target(
            name: "WindowKit"
        ),
        .testTarget(
            name: "WindowKitTests",
            dependencies: ["WindowKit"],
            // Recorded in a VM by scripts/record-samples.sh.
            resources: [.copy("PromptSamples")]
        ),
        .testTarget(
            name: "PromptLabKitTests",
            dependencies: ["PromptLabKit"]
        ),
    ]
)
