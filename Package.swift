// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Edgewise",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Edgewise", targets: ["Edgewise"]),
        .executable(name: "edgewise-lab", targets: ["edgewise-lab"]),
        .library(name: "EdgewiseCore", targets: ["EdgewiseCore"]),
        // Loaded by /usr/bin/perl, not by the app: macOS lets only Apple-signed processes read what is playing.
        .library(name: "EdgewiseNowPlaying", type: .dynamic, targets: ["EdgewiseNowPlaying"]),
    ],
    targets: [
        // Gesture recognition, level mapping, settings, bindings and calibration analysis. Foundation only, tested.
        .target(name: "EdgewiseCore"),
        // The menu bar app: trackpad input, outputs, media, haptics, the HUD and the windows.
        .executableTarget(name: "Edgewise", dependencies: ["EdgewiseCore"]),
        // The now-playing reader that runs inside /usr/bin/perl and reports to the app over a pipe.
        .target(name: "EdgewiseNowPlaying", linkerSettings: [.linkedFramework("CoreFoundation")]),
        // Developer tool: replays recorded sessions through the gesture pipeline and scores them.
        .executableTarget(name: "edgewise-lab", dependencies: ["EdgewiseCore"]),
        .testTarget(name: "EdgewiseCoreTests", dependencies: ["EdgewiseCore"]),
    ]
)
