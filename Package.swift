// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Vigil",
    platforms: [.macOS(.v14)],
    targets: [
        // Objective-C declarations for the private CoreGraphics virtual display API
        // (the same API used by BetterDisplay, DeskPad and friends).
        .target(
            name: "CGVirtualDisplayPrivate",
            path: "Sources/CGVirtualDisplayPrivate"
        ),
        // The macOS charge limit (PowerUI) and SMC access for battery management.
        .target(
            name: "BatteryPrivate",
            path: "Sources/BatteryPrivate",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        // Runs as root for charge limits below 80% and discharging.
        .executableTarget(
            name: "VigilBatteryHelper",
            dependencies: ["BatteryPrivate"],
            path: "Sources/VigilBatteryHelper",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "Vigil",
            dependencies: ["BatteryPrivate", "CGVirtualDisplayPrivate"],
            path: "Sources/Vigil",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
