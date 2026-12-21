// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenMonitorCare",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "DDC", targets: ["DDC"]),
        .library(name: "OpenMonitorCareKit", targets: ["OpenMonitorCareKit"]),
        .executable(name: "openmonitorcare", targets: ["openmonitorcare"]),
        .executable(name: "OpenMonitorCareApp", targets: ["OpenMonitorCareApp"]),
    ],
    dependencies: [
        // In-app updates: the standard macOS update prompt, EdDSA-verified downloads.
        .package(url: "https://github.com/sparkle-project/Sparkle", .upToNextMinor(from: "2.10.1")),
    ],
    targets: [
        // Low-level DDC/CI over Apple Silicon's IOAVService: packets, parsers, display discovery, I/O channel.
        .target(
            name: "DDC",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreGraphics")]
        ),
        // BenQ model profiles, feature map, verified read/write on top of DDC.
        .target(name: "OpenMonitorCareKit", dependencies: ["DDC"]),
        // Command-line front end.
        .executableTarget(name: "openmonitorcare", dependencies: ["OpenMonitorCareKit", "DDC"]),
        // Menu-bar app (SwiftUI). Bundle it with scripts/build-app.sh.
        .executableTarget(
            name: "OpenMonitorCareApp",
            dependencies: ["OpenMonitorCareKit", "DDC", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [
                .linkedFramework("Carbon"), .linkedFramework("ServiceManagement"),
                // Sparkle.framework is embedded in Contents/Frameworks by scripts/build-app.sh.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .testTarget(name: "DDCTests", dependencies: ["DDC"]),
        .testTarget(name: "OpenMonitorCareKitTests", dependencies: ["OpenMonitorCareKit", "DDC"]),
    ]
)
