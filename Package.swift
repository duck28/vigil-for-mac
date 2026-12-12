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
        .executableTarget(
            name: "Vigil",
            dependencies: ["CGVirtualDisplayPrivate"],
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
