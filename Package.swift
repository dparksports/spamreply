// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SpamReply",
    platforms: [.macOS(.v13)],
    targets: [
        // Defensible core: parsing, classification, templates, sending bridges, queue.
        .target(name: "SpamReplyCore"),
        // SwiftUI app shell.
        .executableTarget(
            name: "SpamReply",
            dependencies: ["SpamReplyCore"]
        ),
        // Self-contained test harness (bare Command Line Tools ship neither
        // XCTest nor swift-testing). Run with: swift run SpamReplyTests
        .executableTarget(
            name: "SpamReplyTests",
            dependencies: ["SpamReplyCore"]
        ),
        // Renders the app icon (.icns) and the HIG-styled infographic into
        // Assets/ using CoreGraphics. Run with: swift run IconGen
        .executableTarget(name: "IconGen"),
    ]
)
