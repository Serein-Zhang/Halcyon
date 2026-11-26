// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "SereinFan",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SereinFan", targets: ["SereinFan"]),
        .executable(name: "SereinFanHelper", targets: ["SereinFanHelper"]),
        .executable(name: "IconRenderer", targets: ["IconRenderer"]),
        .executable(name: "LicenseTool", targets: ["LicenseTool"]),
    ],
    dependencies: [
        // Direct (website) edition updates. Pinned exactly; source and licence: docs/RELEASING.md.
        // App Store builds compile no Sparkle code and drop the unused framework at link time
        // (Scripts/build-app.sh … appstore).
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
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
        .executableTarget(
            name: "SereinFan",
            dependencies: [
                "MistCore", "Brand", "LicenseCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            // Sparkle.framework is embedded in Fanfold.app/Contents/Frameworks.
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ]
        ),
        .executableTarget(name: "SereinFanHelper", dependencies: ["MistCore"]),
        .executableTarget(name: "IconRenderer", dependencies: ["Brand"]),
        .executableTarget(name: "LicenseTool", dependencies: ["LicenseCore"]),
        .testTarget(name: "MistCoreTests", dependencies: ["MistCore"]),
        .testTarget(name: "SereinFanTests", dependencies: ["SereinFan", "MistCore", "LicenseCore"]),
    ]
)
