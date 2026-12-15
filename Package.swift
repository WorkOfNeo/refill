// swift-tools-version: 6.0
import PackageDescription

// REFILL_TESTING=1 adds scripted test commands. Never ship that build: an app with Accessibility
// access must not take orders from other programs.
let testing = Context.environment["REFILL_TESTING"] == "1"

let package = Package(
    name: "Refill",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "RefillCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "Refill",
            dependencies: ["RefillCore"],
            swiftSettings: [.swiftLanguageMode(.v5)] + (testing ? [.define("REFILL_TESTING")] : []),
            linkerSettings: [.linkedFramework("Carbon"), .linkedFramework("ServiceManagement")]
        ),
        .testTarget(name: "RefillCoreTests", dependencies: ["RefillCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
