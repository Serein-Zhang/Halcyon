// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Halcyon",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Halcyon", targets: ["HalcyonApp"]),
        .executable(name: "HalcyonHelper", targets: ["HalcyonHelper"]),
        .executable(name: "IconRenderer", targets: ["IconRenderer"]),
    ],
    dependencies: [
        // Website updates. Pinned exactly; source and licence: docs/release/RELEASING.md.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .target(
            name: "CSMC",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("Security"),
            ]
        ),
        .target(name: "HalcyonPlatform", dependencies: ["CSMC"]),
        .target(name: "Brand"),
        // App logic without SwiftUI or AppKit: control state, curves, rules, settings, history and
        // formatting. HalcyonUI and the app use it; it imports neither.
        .target(name: "HalcyonCore", dependencies: ["HalcyonPlatform"]),
        // Shared SwiftUI and AppKit components and styles; depends on HalcyonCore, never on the app.
        .target(name: "HalcyonUI", dependencies: ["HalcyonCore", "HalcyonPlatform", "Brand"]),
        .executableTarget(
            name: "HalcyonApp",
            dependencies: [
                "HalcyonCore", "HalcyonUI", "HalcyonPlatform", "Brand",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            // Sparkle.framework is embedded in Halcyon.app/Contents/Frameworks.
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .executableTarget(name: "HalcyonHelper", dependencies: ["HalcyonPlatform"]),
        .executableTarget(name: "IconRenderer", dependencies: ["Brand"]),
        .target(name: "HalcyonTestSupport", path: "Tests/HalcyonTestSupport"),
        .testTarget(name: "HalcyonPlatformTests", dependencies: ["HalcyonPlatform", "HalcyonTestSupport"]),
        .testTarget(
            name: "HalcyonCoreTests",
            dependencies: ["HalcyonCore", "HalcyonPlatform", "HalcyonTestSupport"]),
        .testTarget(name: "HalcyonUITests", dependencies: ["HalcyonUI", "HalcyonPlatform"]),
        .testTarget(
            name: "HalcyonAppTests",
            dependencies: ["HalcyonApp", "HalcyonCore", "HalcyonPlatform", "HalcyonTestSupport"]),
    ],
    cxxLanguageStandard: .cxx14
)
