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
        // Recognizes the permission prompts of macOS and says who asks. It needs no
        // permission, and nothing in it answers a prompt.
        .target(
            name: "PromptKit",
            dependencies: ["WindowKit"]
        ),
        // Tells when a prompt appears and when it is gone. The logic is in PromptKit.
        .executableTarget(
            name: "promptwatch",
            dependencies: [
                "PromptKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        // The detector that scripts/verify.sh tests. install.sh leaves it out.
        .executableTarget(
            name: "PromptProbe",
            dependencies: ["PromptKit"]
        ),
        // Research for issue 0027: compares what Accessibility, text recognition and the
        // log say about one prompt. Nothing that is released uses it.
        .target(
            name: "PromptReading"
        ),
        // Reads the prompts of a test VM in all three ways. It refuses to run elsewhere,
        // and install.sh leaves it out.
        .executableTarget(
            name: "PromptReader",
            dependencies: ["PromptKit", "PromptLabKit", "PromptReading", "WindowKit"]
        ),
        .testTarget(
            name: "PromptReadingTests",
            dependencies: ["PromptReading"]
        ),
        .testTarget(
            name: "WindowKitTests",
            dependencies: ["WindowKit", "PromptSamples"],
            exclude: ["PromptSamples"]
        ),
        .testTarget(
            name: "PromptKitTests",
            dependencies: ["PromptKit", "PromptSamples"]
        ),
        // Real windows and log lines for the tests, recorded in a VM by
        // scripts/record-samples.sh. A new macOS version needs a line here.
        .target(
            name: "PromptSamples",
            dependencies: ["WindowKit"],
            path: "Tests/WindowKitTests/PromptSamples",
            exclude: ["README.md"],
            resources: [.copy("macOS-26.6.2")]
        ),
        .testTarget(
            name: "PromptLabKitTests",
            dependencies: ["PromptLabKit"]
        ),
    ]
)
