// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MagpieTouchBar",
    platforms: [.macOS(.v12)],
    products: [
        .executable(name: "MagpieTouchBar", targets: ["MagpieTouchBar"])
    ],
    targets: [
        .target(name: "MagpieStatus"),
        .target(
            name: "TouchBarBridge",
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .executableTarget(
            name: "MagpieTouchBar",
            dependencies: ["MagpieStatus", "TouchBarBridge"],
            resources: [.copy("Resources/MagpieTray.png")],
            linkerSettings: [.linkedFramework("AppKit")]
        ),
        .testTarget(name: "MagpieStatusTests", dependencies: ["MagpieStatus"]),
        .testTarget(name: "MagpieTouchBarGatewayTests", dependencies: ["MagpieTouchBar"]),
        .testTarget(name: "MagpieTouchBarLayoutTests", dependencies: ["MagpieTouchBar", "MagpieStatus"])
    ]
)
