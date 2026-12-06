// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "touchbridge",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "TouchBridgeCore",
            targets: ["TouchBridgeCore"]
        ),
        .library(
            name: "TouchBridgeRuntime",
            targets: ["TouchBridgeRuntime"]
        ),
        .executable(
            name: "touchbridge",
            targets: ["touchbridge"]
        ),
        .executable(
            name: "TouchBridgeApp",
            targets: ["TouchBridgeApp"]
        )
    ],
    targets: [
        .target(
            name: "CMultitouchBridge",
            publicHeadersPath: "include"
        ),
        .target(
            name: "TouchBridgeCore"
        ),
        .target(
            name: "TouchBridgeRuntime",
            dependencies: [
                "CMultitouchBridge",
                "TouchBridgeCore"
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "touchbridge",
            dependencies: [
                "TouchBridgeCore",
                "TouchBridgeRuntime"
            ]
        ),
        .executableTarget(
            name: "TouchBridgeApp",
            dependencies: [
                "TouchBridgeCore",
                "TouchBridgeRuntime"
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "TouchBridgeCoreTests",
            dependencies: ["TouchBridgeCore"]
        )
    ]
)
