// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "Halcyon",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SereinFan", targets: ["SereinFan"]),
        .executable(name: "SereinFanHelper", targets: ["SereinFanHelper"]),
        .executable(name: "IconRenderer", targets: ["IconRenderer"]),
        .executable(name: "LicenseTool", targets: ["LicenseTool"]),
    ],
    dependencies: [
        // Website updates. Pinned exactly; source and licence: docs/RELEASING.md.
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
        .target(name: "MistCore", dependencies: ["CSMC"]),
        .target(name: "Brand"),
        // Offline Pro licence format, shared by the app (verify) and LicenseTool (sign).
        .target(name: "LicenseCore"),
        // App logic without SwiftUI or AppKit: control state, curves, rules, settings, history and
        // formatting. HalcyonUI and the app use it; it imports neither.
        .target(name: "HalcyonCore", dependencies: ["MistCore", "LicenseCore"]),
        // Shared SwiftUI and AppKit components and styles; depends on HalcyonCore, never on the app.
        .target(name: "HalcyonUI", dependencies: ["HalcyonCore", "MistCore", "Brand"]),
        .executableTarget(
            name: "SereinFan",
            dependencies: [
                "HalcyonCore", "HalcyonUI", "MistCore", "Brand",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            // Sparkle.framework is embedded in Halcyon.app/Contents/Frameworks.
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .executableTarget(name: "SereinFanHelper", dependencies: ["MistCore"]),
        .executableTarget(name: "IconRenderer", dependencies: ["Brand"]),
        .executableTarget(name: "LicenseTool", dependencies: ["LicenseCore"]),
        .testTarget(name: "MistCoreTests", dependencies: ["MistCore"]),
        .testTarget(
            name: "HalcyonCoreTests", dependencies: ["HalcyonCore", "MistCore", "LicenseCore"]),
        .testTarget(name: "HalcyonUITests", dependencies: ["HalcyonUI", "MistCore"]),
        .testTarget(
            name: "SereinFanTests",
            dependencies: ["SereinFan", "HalcyonCore", "MistCore", "LicenseCore"]),
    ],
    cxxLanguageStandard: .cxx14
)
