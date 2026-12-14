import AppKit
import KenarCore
import ServiceManagement

/// App-wide state: the settings, the engine's status and the safety fuse.
@MainActor @Observable final class AppModel {
    var settings: Settings {
        didSet {
            guard settings != oldValue else { return }
            save()
            engine.apply(settings)
            Boost.shared.minimumBattery = settings.feel.boostMinimumBattery
            hud.enabled = settings.appearance.showHUD
            hud.hideDelay = settings.appearance.hideDelay
            hud.position = settings.appearance.position
            hud.glass = settings.appearance.glass
            if settings.appearance.showSongCard || settings.swipe.seek {
                NowPlaying.shared.start()
            } else {
                NowPlaying.shared.stop()
            }
            mediaKeys?.apply(
                settings.keys, minimumBrightness: settings.minimumBrightness,
                headphoneLimit: settings.feel.headphoneLimit)
        }
    }

    /// The keyboard's volume and brightness keys, once launched.
    @ObservationIgnored private(set) var mediaKeys: MediaKeys?

    private(set) var status = EngineStatus()
    /// Set when Kenar stopped unexpectedly several launches in a row and started with slides turned off.
    var safeModeNotice = false

    let engine = Engine.shared
    let hud = HUDController()
    let live = LiveLevels()
    private let defaults = UserDefaults.standard

    private enum Key {
        static let running = "fuse.running"
        static let crashes = "fuse.crashes"
    }

    init() {
        settings = Settings.decode(UserDefaults.standard.data(forKey: Settings.storageKey))
    }

    func launch() {
        // A crash leaves the running flag set; three in a row start Kenar with slides off.
        let crashes = defaults.bool(forKey: Key.running) ? defaults.integer(forKey: Key.crashes) + 1 : 0
        defaults.set(crashes, forKey: Key.crashes)
        defaults.set(true, forKey: Key.running)
        if crashes >= 3, settings.enabled {
            settings.enabled = false
            safeModeNotice = true
            log.error("safe mode after \(crashes) unexpected exits")
        }
        Task {
            try? await Task.sleep(for: .seconds(60))
            defaults.set(0, forKey: Key.crashes)
        }

        hud.enabled = settings.appearance.showHUD
        hud.hideDelay = settings.appearance.hideDelay
        hud.position = settings.appearance.position
        hud.glass = settings.appearance.glass
        let keys = MediaKeys(engine: engine) { [weak self] update in
            self?.hud.handle(update)
            self?.live.push(update)
        }
        mediaKeys = keys
        TapClickGuard.shared.start()
        // Whether a bottom tap would play or pause: only then is its click taken back.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.engine.setListening(Media.hasListener(spotifyDirect: self.settings.swipe.spotifyDirect))
                self.engine.setSpotifyRunning(Media.spotifyOpen())
            }
        }
        engine.setSpotifyRunning(Media.spotifyOpen())
        NowPlaying.shared.onCard = { [weak self] card in
            guard let self, settings.appearance.showSongCard else { return }
            hud.showCard(card)
        }
        if settings.appearance.showSongCard || settings.swipe.seek { NowPlaying.shared.start() }
        engine.onSeek = { [weak self] display in
            guard let self else { return }
            let position: Double
            switch display {
            case .scrubbing(let target):
                position = target
            case .seek(let target):
                let before = NowPlaying.snapshot.withLock { $0 }?.position(at: ProcessInfo.processInfo.systemUptime)
                Media.seek(to: target) { [weak self] in
                    // Spotify did not take it: the card goes back to where the song still is.
                    guard let self, let before else { return }
                    NowPlaying.shared.noteSeek(to: before)
                    if let card = NowPlaying.shared.card(at: before) { self.hud.showScrub(card) }
                }
                NowPlaying.shared.noteSeek(to: target)
                position = target
            case .cancelled(let start):
                position =
                    NowPlaying.snapshot.withLock { $0 }?.position(at: ProcessInfo.processInfo.systemUptime) ?? start
            }
            if let card = NowPlaying.shared.card(at: position) { hud.showScrub(card) }
        }
        keys.apply(
            settings.keys, minimumBrightness: settings.minimumBrightness, headphoneLimit: settings.feel.headphoneLimit)
        engine.onHUD = { [weak self] update in
            self?.hud.handle(update)
            self?.live.push(update)
        }
        // The engine's boost as it stands when this runs, not the value queued: a boost dropped in between (lock,
        // heat, another app) must not come back.
        engine.onBoost = { [engine] _ in Boost.shared.set(engine.currentBoost) }
        engine.setBoostAvailable(Boost.shared.isAvailable)
        Brightness.learnTop()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [engine] _ in
            MainActor.assumeIsolated { engine.setBoostAvailable(Boost.shared.isAvailable) }
        }
        engine.apply(settings)
        Boost.shared.minimumBattery = settings.feel.boostMinimumBattery
        restart()

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                self?.restart()
            }
        }
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            Engine.shared.stop()
        }
    }

    func terminate() {
        Boost.shared.set(nil)
        mediaKeys?.stop()
        engine.stop()
        defaults.set(false, forKey: Key.running)
        defaults.set(0, forKey: Key.crashes)
    }

    func restart() {
        status = engine.start()
    }

    func refreshStatus() {
        // Observation notifies on every assignment, equal or not; skipping equal values keeps the views still.
        let latest = engine.currentStatus
        if latest != status { status = latest }
    }

    private func save() {
        defaults.set(settings.encoded(), forKey: Settings.storageKey)
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                log.error("launch at login: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: Readouts for the home page

    var volumeReadout: (name: String, level: Double?) {
        guard let device = Volume.defaultOutput() else { return ("No output", nil) }
        let settable = Volume.isSettable(device)
        return (Volume.name(device), settable ? (Volume.isMuted(device) ? 0 : Volume.get(device)) : nil)
    }

    var brightnessReadout: Double? {
        guard let display = Brightness.builtInDisplay(), Brightness.isSettable(display) else { return nil }
        return Brightness.get(display)
    }
}

/// The current volume and brightness for the gauges. Slides push their level the moment it changes; a slow poll
/// catches changes made elsewhere. Values are only assigned when they differ, so the views stay still while idle.
@MainActor @Observable final class LiveLevels {
    /// nil when the output has a fixed volume or none is available.
    private(set) var volume: Double?
    private(set) var volumeMuted = false
    private(set) var volumeName = ""
    private(set) var brightness: Double?
    /// The action a slide is changing right now.
    private(set) var engaged: EdgeAction?

    func poll() {
        guard let device = Volume.defaultOutput() else {
            set(\.volume, nil)
            set(\.volumeName, "No output")
            return
        }
        set(\.volumeName, Volume.name(device))
        let muted = Volume.isMuted(device)
        set(\.volumeMuted, muted)
        set(\.volume, Volume.isSettable(device) ? (muted ? 0 : Volume.get(device)) : nil)
        if let display = Brightness.builtInDisplay(), Brightness.isSettable(display) {
            set(\.brightness, Brightness.get(display))
        } else {
            set(\.brightness, nil)
        }
    }

    func push(_ update: HUDUpdate) {
        switch update {
        case .show(let state):
            set(\.engaged, state.action)
            guard state.available else { return }
            switch state.action {
            case .volume:
                set(\.volumeMuted, state.muted)
                set(\.volume, state.muted ? 0 : state.level)
            case .brightness: set(\.brightness, state.level)
            case .off: break
            }
        case .hide:
            set(\.engaged, nil)
        }
    }

    private func set<T: Equatable>(_ key: ReferenceWritableKeyPath<LiveLevels, T>, _ value: T) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }
}
