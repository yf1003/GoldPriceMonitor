// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GoldPriceMonitor",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "GoldPriceMonitor", targets: ["GoldPriceMonitor"]),
        .library(name: "GoldMonitorCore", targets: ["GoldMonitorCore"]),
    ],
    targets: [
        .target(name: "GoldMonitorCore", path: "Sources/GoldMonitorCore"),
        .executableTarget(
            name: "GoldPriceMonitor",
            dependencies: ["GoldMonitorCore"],
            path: "Sources/GoldPriceMonitor"
        ),
        .testTarget(
            name: "GoldMonitorCoreTests",
            dependencies: ["GoldMonitorCore"],
            path: "Tests/GoldMonitorCoreTests"
        ),
    ]
)
