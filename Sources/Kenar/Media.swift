import AppKit
import CoreAudio
import KenarCore
import Synchronization
import os

private let mediaLog = Logger(subsystem: "com.tavsan.kenar", category: "music")

/// Play, pause, next and previous. While Spotify is open they go straight to it as Apple events (so a paused video
/// in a browser cannot take them); otherwise they are sent the way the keyboard's own media keys are, as
/// system-defined key events that macOS routes to whatever app is playing.
enum Media {
    private static let spotify = "com.spotify.client"
    /// Apple events wait for Spotify's reply (and, the first time, for the user to answer macOS's permission
    /// prompt): never on the main thread, one at a time.
    private static let spotifyQueue = DispatchQueue(label: "Kenar Spotify", qos: .userInitiated)

    /// Whether macOS lets Kenar control Spotify, as far as Kenar has learnt this launch. `unanswered`: the first ask
    /// got no answer in a minute; later commands try again with the short wait, never the long one.
    private enum SpotifyAccess { case unknown, allowed, unanswered, denied }
    /// The access, and whether a command is on its way: one at a time, the rest dropped rather than queued behind a
    /// Spotify that is slow to answer.
    private struct SpotifyLink {
        var access = SpotifyAccess.unknown
        var busy = false
    }
    private static let link = Mutex(SpotifyLink())

    // NX_KEYTYPE_PLAY, NX_KEYTYPE_NEXT and NX_KEYTYPE_PREVIOUS from IOKit/hidsystem/ev_keymap.h.
    private static let play: Int32 = 16
    private static let next: Int32 = 17
    private static let previous: Int32 = 18

    /// Players that take the media keys while paused, when no audio is running.
    private static let players: Set<String> = [
        "com.spotify.client", "com.apple.Music", "com.apple.podcasts", "com.apple.TV", "com.apple.QuickTimePlayerX",
        "org.videolan.vlc", "com.colliderli.iina",
    ]

    /// Browsers, and the helper processes their audio plays from, matched by prefix: a video or a web player
    /// playing in one takes the media keys.
    private static let browsers = [
        "com.apple.Safari", "com.apple.WebKit", "com.google.Chrome", "company.thebrowser", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        "app.zen-browser", "com.kagi.kagimacOS",
    ]

    /// False when the command was dropped (one is still on its way to Spotify, or the permission answer is pending).
    ///
    /// Spotify first gets the command through MediaRemote, addressed to it by bundle id: no permission, and the
    /// way the media keys reach a player. Apple events (which need the Automation permission, and on macOS 27.2
    /// never showed its prompt on one test Mac) are used once Kenar knows they work. When MediaRemote fails, that
    /// command and the next minute's go out as the system media key instead, so none is lost.
    @MainActor @discardableResult static func send(
        _ command: TrackCommand, spotifyDirect: Bool, side: Double? = nil
    ) -> Bool {
        if spotifyDirect, spotifyOpen() {
            let allowed = link.withLock { $0.access == .allowed }
            if allowed {
                guard tellSpotify(command) else { return false }
            } else if Remote.failedRecently() || !Remote.send(command, to: spotify) {
                press(command)
            }
        } else {
            press(command)
        }
        NowPlaying.shared.noteGesture(command, side: side)
        return true
    }

    /// Moves Spotify's song to `seconds`. MediaRemote's seek command, addressed to Spotify; there is no media key to
    /// fall back on, so a failure is only logged. False when Spotify is not open or MediaRemote is missing.
    /// `failed` runs on the main thread when Spotify turns the seek away twice.
    @MainActor @discardableResult static func seek(to seconds: Double, failed: @escaping @MainActor () -> Void = {})
        -> Bool
    {
        guard spotifyOpen() else { return false }
        return Remote.seek(to: seconds, in: spotify) {
            DispatchQueue.main.async { MainActor.assumeIsolated { failed() } }
        }
    }

    @MainActor static func spotifyOpen() -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: spotify).contains { !$0.isTerminated }
    }

    fileprivate static func press(_ command: TrackCommand) {
        let key =
            switch command {
            case .next: next
            case .previous: previous
            case .playPause: play
            }
        post(key, down: true)
        post(key, down: false)
    }

    /// Spotify's own scripting commands: playpause, next track, previous track.
    ///
    /// The first command of a launch waits up to a minute: the first time ever, macOS asks the user whether Kenar
    /// may control Spotify, and the command goes through once they allow it. Unanswered, later commands wait the
    /// usual 3 seconds. One command is on its way at a time; the rest are dropped (false). Refused (now or before),
    /// the media key goes instead.
    private static func tellSpotify(_ command: TrackCommand) -> Bool {
        let id =
            switch command {
            case .playPause: "PlPs"
            case .next: "Next"
            case .previous: "Prev"
            }
        let (access, taken) = link.withLock { link -> (SpotifyAccess, Bool) in
            guard link.access != .denied, !link.busy else { return (link.access, false) }
            link.busy = true
            return (link.access, true)
        }
        if access == .denied {
            press(command)
            return true
        }
        guard taken else {
            let why = access == .unknown ? "still waiting for permission to control Spotify" : "Spotify is still busy"
            mediaLog.info("\(id, privacy: .public) dropped: \(why, privacy: .public)")
            return false
        }
        let first = access == .unknown
        spotifyQueue.async {
            let event = NSAppleEventDescriptor(
                eventClass: fourCharCode("spfy"), eventID: fourCharCode(id),
                targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: spotify),
                returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            var code = 0
            do {
                _ = try event.sendEvent(options: [.waitForReply], timeout: first ? 60 : 3)
            } catch {
                code = (error as NSError).code
            }
            link.withLock { link in
                link.busy = false
                switch code {
                case 0: link.access = .allowed
                case -1743: link.access = .denied
                default: if first { link.access = .unanswered }
                }
            }
            switch code {
            case 0:
                if access != .allowed { mediaLog.info("allowed to control Spotify") }
            case -1743:
                mediaLog.info("not allowed to control Spotify; sent the media key instead")
                DispatchQueue.main.async { press(command) }
            case -1712 where first:
                mediaLog.error(
                    "no answer in a minute to the request to control Spotify: check Privacy & Security > Automation")
            default:
                mediaLog.error("Spotify did not take \(id, privacy: .public): \(code)")
            }
        }
        return true
    }

    /// What MediaRemote's answers said: whether it has delivered to Spotify, and when it last failed.
    private struct RemoteRecord {
        var worked = false
        var failedAt = -Double.infinity
    }
    private static let remote = Mutex(RemoteRecord())

    /// MediaRemote, the system's own media control. `MRMediaRemoteSendCommandToApp` sends one command to one app by
    /// bundle id; its declaration is Apple's own, in WebKit's MediaRemoteSPI.h (BSD licence). Looked up at run time:
    /// on a macOS without it, nothing is sent and Apple events take over.
    private enum Remote {
        private typealias SendToApp =
            @convention(c) (
                UInt32, CFDictionary?, OpaquePointer?, CFString, UInt32, DispatchQueue,
                @escaping @convention(block) (UInt32, CFArray?) -> Void
            ) -> UInt8
        private typealias LocalOrigin = @convention(c) () -> OpaquePointer?

        private static let sendToApp: SendToApp? = symbol("MRMediaRemoteSendCommandToApp")
        private static let localOrigin: LocalOrigin? = symbol("MRMediaRemoteGetLocalOrigin")
        private static let queue = DispatchQueue(label: "Kenar MediaRemote", qos: .userInitiated)

        private static func symbol<T>(_ name: String) -> T? {
            guard
                let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
                let pointer = dlsym(handle, name)
            else { return nil }
            return unsafeBitCast(pointer, to: T.self)
        }

        /// False when MediaRemote is not there or refused the command at once. The answer from Spotify comes later:
        /// an error there makes the next commands go as Apple events.
        static func send(_ command: TrackCommand, to bundle: String) -> Bool {
            guard let sendToApp else { return false }
            // MRMediaRemoteCommandTogglePlayPause, NextTrack, PreviousTrack.
            let code: UInt32 =
                switch command {
                case .playPause: 2
                case .next: 4
                case .previous: 5
                }
            let name = command.rawValue
            let accepted = sendToApp(code, nil, localOrigin?(), bundle as CFString, 0, queue) { error, _ in
                let first = Media.remote.withLock { known -> Bool in
                    let first = known.worked == false
                    if error != 0 {
                        known.failedAt = ProcessInfo.processInfo.systemUptime
                    } else {
                        known.worked = true
                    }
                    return first
                }
                if error != 0 {
                    // The answer is the only sign of failure (the call itself always reports success): send this
                    // command again as the media key, and the next minute's too.
                    mediaLog.error(
                        "MediaRemote could not deliver \(name, privacy: .public) to Spotify (\(error)); media key instead for a minute")
                    DispatchQueue.main.async { Media.press(command) }
                } else if first {
                    mediaLog.info("Spotify takes commands through MediaRemote")
                }
            }
            return accepted != 0
        }

        /// MRMediaRemoteCommandSeekToPlaybackPosition, with the position under kMRMediaRemoteOptionPlaybackPosition.
        static func seek(to seconds: Double, in bundle: String, failed: @escaping @Sendable () -> Void) -> Bool {
            guard let sendToApp, let key = positionKey else { return false }
            let position = max(seconds, 0)
            let accepted = sendToApp(
                24, [key: NSNumber(value: position)] as CFDictionary, localOrigin?(), bundle as CFString, 0, queue
            ) { error, _ in
                guard error != 0 else { return }
                // Spotify turned two of the author's seeks away with 18 (2026-12-14): once more, then say so.
                queue.asyncAfter(deadline: .now() + 0.25) {
                    let options = [key: NSNumber(value: position)] as CFDictionary
                    _ = sendToApp(24, options, localOrigin?(), bundle as CFString, 0, queue) { again, _ in
                        if again == 0 {
                            mediaLog.info("MediaRemote delivered the seek on the second try (first \(error))")
                        } else {
                            mediaLog.error("MediaRemote could not deliver the seek to Spotify (\(error), then \(again))")
                            failed()
                        }
                    }
                }
            }
            return accepted != 0
        }

        /// The option key's own string, read from the framework so a change of spelling cannot break it.
        private static let positionKey: String? = {
            guard
                let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
                let pointer = dlsym(handle, "kMRMediaRemoteOptionPlaybackPosition")
            else { return nil }
            return pointer.assumingMemoryBound(to: CFString?.self).pointee as String?
        }()

        /// MediaRemote failed within the last minute.
        static func failedRecently() -> Bool {
            Media.remote.withLock { ProcessInfo.processInfo.systemUptime - $0.failedAt < 60 }
        }
    }

    private static func fourCharCode(_ text: String) -> FourCharCode {
        text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) }
    }

    /// Something would take the key: a player is open, or a browser is playing. With nothing to take it, macOS may
    /// open Music instead, which a stray tap must never do. Other sound (a call, a game) does not count.
    @MainActor static func hasListener(spotifyDirect: Bool) -> Bool {
        if spotifyDirect, spotifyOpen() { return true }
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
