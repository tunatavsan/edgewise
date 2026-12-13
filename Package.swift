// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kenar",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Kenar", targets: ["Kenar"]),
        .library(name: "KenarCore", targets: ["KenarCore"]),
    ],
    targets: [
        // Gesture recognition, level mapping, settings and calibration analysis. Foundation only and fully tested.
        .target(name: "KenarCore"),
        // The menu bar app: multitouch input, volume and brightness, haptics, the level display and the windows.
        .executableTarget(name: "Kenar", dependencies: ["KenarCore"]),
        .testTarget(name: "KenarCoreTests", dependencies: ["KenarCore"]),
    ]
)
