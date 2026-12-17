// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kenar",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Kenar", targets: ["Kenar"]),
        .executable(name: "kenar-lab", targets: ["kenar-lab"]),
        .library(name: "KenarCore", targets: ["KenarCore"]),
        // Loaded by /usr/bin/perl, not by the app: macOS lets only Apple-signed processes read what is playing.
        .library(name: "KenarNowPlaying", type: .dynamic, targets: ["KenarNowPlaying"]),
    ],
    targets: [
        // Gesture recognition, level mapping, settings, bindings and calibration analysis. Foundation only, tested.
        .target(name: "KenarCore"),
        // The menu bar app: trackpad input, outputs, media, haptics, the HUD and the windows.
        .executableTarget(name: "Kenar", dependencies: ["KenarCore"]),
        // The now-playing reader that runs inside /usr/bin/perl and reports to the app over a pipe.
        .target(name: "KenarNowPlaying", linkerSettings: [.linkedFramework("CoreFoundation")]),
        // Developer tool: replays recorded sessions through the gesture pipeline and scores them.
        .executableTarget(name: "kenar-lab", dependencies: ["KenarCore"]),
        .testTarget(name: "KenarCoreTests", dependencies: ["KenarCore"]),
    ]
)
