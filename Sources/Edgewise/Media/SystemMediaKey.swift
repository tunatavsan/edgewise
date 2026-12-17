import AppKit
import CoreAudio
import EdgewiseCore

/// The last resort for play, pause, next and previous: the keyboard's own media keys, which macOS routes to whatever
/// app plays. Only sent when something would take them; with nothing to take a key, macOS may open Music instead.
enum SystemMediaKey {
    // NX_KEYTYPE_PLAY, NX_KEYTYPE_NEXT and NX_KEYTYPE_PREVIOUS from IOKit/hidsystem/ev_keymap.h.
    private static let play: Int32 = 16
    private static let next: Int32 = 17
    private static let previous: Int32 = 18

    /// Players that take the media keys while paused, when no audio is running.
    private static let players: Set<String> = [
        "com.spotify.client", "com.apple.Music", "com.apple.podcasts", "com.apple.TV", "com.apple.QuickTimePlayerX",
        "org.videolan.vlc", "com.colliderli.iina",
    ]

    /// Browsers, and the helper processes their audio plays from, matched by prefix.
    private static let browsers = [
        "com.apple.Safari", "com.apple.WebKit", "com.google.Chrome", "company.thebrowser", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        "app.zen-browser", "com.kagi.kagimacOS",
    ]

    /// The key for a track command, nil for commands that have no media key (seeks).
    private static func key(for command: MediaCommand) -> Int32? {
        switch command {
        case .togglePlayPause, .play, .pause: play
        case .next: next
        case .previous: previous
        case .skip, .seek: nil
        }
    }

    /// Posting a key event needs Accessibility; without it the post is dropped without an error.
    static var canPost: Bool { CGPreflightPostEventAccess() }

    /// Sends the key for `command`; false when it has none, nothing would take it, or posting is not allowed.
    @MainActor static func press(_ command: MediaCommand) -> Bool {
        guard canPost, let key = key(for: command), hasListener() else { return false }
        post(key, down: true)
        post(key, down: false)
        return true
    }

    /// Something would take the key: a player is open, or a browser makes sound. Other sound (a call, a game) does
    /// not count.
    @MainActor static func hasListener() -> Bool {
        if NSWorkspace.shared.runningApplications.contains(where: { players.contains($0.bundleIdentifier ?? "") }) {
            return true
        }
        return soundingBundles().contains { bundle in browsers.contains { bundle.hasPrefix($0) } }
    }

    /// Bundle identifiers of the processes sending sound to an output right now.
    private static func soundingBundles() -> [String] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return [] }
        return processes.compactMap { process in
            var runningAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(process, &runningAddress, 0, nil, &runningSize, &running) == noErr,
                running != 0
            else { return nil }
            var bundleAddress = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID, mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain)
            var bundle: Unmanaged<CFString>?
            var bundleSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            let status = withUnsafeMutablePointer(to: &bundle) {
                AudioObjectGetPropertyData(process, &bundleAddress, 0, nil, &bundleSize, $0)
            }
            guard status == noErr else { return nil }
            return bundle?.takeRetainedValue() as String?
        }
    }

    private static func post(_ key: Int32, down: Bool) {
        let state = down ? 0xA : 0xB
        guard
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: 0xA00),
                timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int(key) << 16 | state << 8,
                data2: -1)
        else { return }
        event.cgEvent?.post(tap: .cghidEventTap)
    }
}

/// MediaRemote's send call from the app's own process. Sending is allowed for any process (only reading what plays is
/// not), so this works when the helper is down. Looked up at run time: the framework is private.
enum LocalMediaRemote {
    private typealias SendCommand = @convention(c) (UInt32, CFDictionary?) -> Bool
    private static let sendCommand: SendCommand? = {
        guard
            let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
            let pointer = dlsym(handle, "MRMediaRemoteSendCommand")
        else { return nil }
        return unsafeBitCast(pointer, to: SendCommand.self)
    }()

    /// MediaRemote command numbers (WebKit's MediaRemoteSPI.h order).
    static func code(for command: MediaCommand) -> UInt32 {
        switch command {
        case .play: 0
        case .pause: 1
        case .togglePlayPause: 2
        case .next: 4
        case .previous: 5
        case .skip(let seconds): seconds >= 0 ? 17 : 18
        case .seek: 24
        }
    }

    /// False when MediaRemote is missing or refused the command at once.
    static func send(_ command: MediaCommand) -> Bool {
        guard let sendCommand else { return false }
        var options: [String: Double] = [:]
        switch command {
        case .skip(let seconds): options["kMRMediaRemoteOptionSkipInterval"] = abs(seconds)
        case .seek(let position): options["kMRMediaRemoteOptionPlaybackPosition"] = max(0, position)
        default: break
        }
        return sendCommand(code(for: command), options.isEmpty ? nil : options as CFDictionary)
    }
}
