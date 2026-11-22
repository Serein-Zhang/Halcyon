// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "SereinFan",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "SereinFan", targets: ["SereinFan"]),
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
        .executableTarget(name: "SereinFan", dependencies: ["MistCore"]),
        .testTarget(name: "MistCoreTests", dependencies: ["MistCore"]),
        .testTarget(name: "SereinFanTests", dependencies: ["SereinFan", "MistCore"]),
    ]
)
