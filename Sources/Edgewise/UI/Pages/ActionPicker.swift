import AppKit
import Carbon.HIToolbox
import EdgewiseCore
import SwiftUI
import UniformTypeIdentifiers

/// Chooses what a trigger does: one of `Action.library`, or an app, a shortcut or a key combination.
struct ActionPicker: View {
    let state: AppState
    let trigger: Trigger
    @State private var choosingShortcut = false
    @State private var recordingKeys = false

    var body: some View {
        let current = state.settings.bindings[trigger]
        let skip = state.settings.media.skipSeconds
        Menu {
            Section("Media") {
                ForEach([Action.playPause, .previousTrack, .nextTrack, .skipBackward, .skipForward], id: \.self) {
                    item($0, current: current, skip: skip)
                }
            }
            Section("Sound") { item(.muteToggle, current: current, skip: skip) }
            Section("System") {
                ForEach(
                    [Action.missionControl, .appExpose, .showDesktop, .launchpad, .lockScreen, .screenshot], id: \.self
                ) {
                    item($0, current: current, skip: skip)
                }
            }
            Section {
                Button("Open App…", systemImage: "app") { chooseApp() }
                Button("Run Shortcut…", systemImage: "square.2.layers.3d") { choosingShortcut = true }
                Button("Press Keys…", systemImage: "command") { recordingKeys = true }
            }
            Section { item(.none, current: current, skip: skip) }
        } label: {
            HStack(spacing: Design.Space.s) {
                if let icon = ActionStyle.appIcon(current) {
                    Image(nsImage: icon).resizable().frame(width: 16, height: 16)
                } else {
                    Image(systemName: ActionStyle.symbol(current, skipSeconds: skip))
                        .foregroundStyle(ActionStyle.category(current).tint)
                }
                Text(ActionStyle.title(current, skipSeconds: skip)).lineLimit(1)
            }
        }
        .menuIndicator(.visible)
        .fixedSize()
        .popover(isPresented: $choosingShortcut, arrowEdge: .bottom) {
            ShortcutChooser(current: currentShortcut(current)) { name in
                set(.runShortcut(name: name))
                choosingShortcut = false
            }
        }
        .popover(isPresented: $recordingKeys, arrowEdge: .bottom) {
            KeyRecorder { combo in
                if let combo { set(.keyboardShortcut(combo)) }
                recordingKeys = false
            }
        }
        .accessibilityLabel("\(trigger.title) action")
    }

    private func item(_ action: Action, current: Action, skip: Double) -> some View {
        Toggle(
            isOn: Binding(get: { current == action }, set: { if $0 { set(action) } })
        ) {
            Label(ActionStyle.title(action, skipSeconds: skip), systemImage: ActionStyle.symbol(action, skipSeconds: skip))
        }
    }

    private func set(_ action: Action) {
        state.settings.bindings[trigger] = action
    }

    private func currentShortcut(_ action: Action) -> String {
        if case .runShortcut(let name) = action { return name }
        return ""
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the app this gesture opens."
        panel.begin { response in
            guard response == .OK, let url = panel.url, let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
            MainActor.assumeIsolated { set(.openApp(bundleID: bundleID)) }
        }
    }
}

/// Picks a shortcut from the Shortcuts app by name.
private struct ShortcutChooser: View {
    @State var name: String
    @State private var available: [String] = []
    @State private var loading = true
    let choose: (String) -> Void

    init(current: String, choose: @escaping (String) -> Void) {
        _name = State(initialValue: current)
        self.choose = choose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.m) {
            Text("Run a shortcut").font(Design.Typeface.groupTitle)
            TextField("Shortcut name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
            List(matches, id: \.self) { shortcut in
                Button(shortcut) { name = shortcut }
                    .buttonStyle(.plain)
            }
            .listStyle(.bordered)
            .frame(height: 150)
            .overlay {
                if loading {
                    ProgressView().controlSize(.small)
                } else if available.isEmpty {
                    Text("No shortcuts found").font(Design.Typeface.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Use Shortcut", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Design.Space.l)
        .frame(width: 300)
        .task {
            available = await ShortcutsList.load()
            loading = false
        }
    }

    private var matches: [String] {
        let query = name.trimmingCharacters(in: .whitespaces)
        return query.isEmpty || available.contains(query)
            ? available : available.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    private func submit() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        choose(trimmed)
    }
}

/// The user's shortcuts, read with the `shortcuts` command off the main thread.
enum ShortcutsList {
    static func load() async -> [String] {
        await Task.detached(priority: .userInitiated) { () -> [String] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
                .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }.value
    }
}

/// Records one key combination: the next key pressed, with its modifiers. Escape cancels.
private struct KeyRecorder: View {
    let done: (KeyCombo?) -> Void
    @State private var monitor: Any?
    @State private var preview = ""

    var body: some View {
        VStack(spacing: Design.Space.m) {
            Text("Press the keys").font(Design.Typeface.groupTitle)
            Text(preview.isEmpty ? "⌃ ⌥ ⇧ ⌘ + key" : preview)
                .font(.system(size: 22, weight: .medium, design: .rounded))
                .foregroundStyle(preview.isEmpty ? .tertiary : .primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .groupSurface(radius: Design.Radius.control)
            Text("Escape cancels.").font(Design.Typeface.caption).foregroundStyle(.secondary)
        }
        .padding(Design.Space.l)
        .frame(width: 240)
        .onAppear(perform: start)
        .onDisappear(perform: stop)
    }

    private func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
            let isFlags = event.type == .flagsChanged
            let keyCode = event.keyCode
            let key = isFlags ? "" : KeyNames.key(keyCode: keyCode, characters: event.charactersIgnoringModifiers)
            MainActor.assumeIsolated {
                if isFlags {
                    preview = KeyNames.modifiers(modifiers)
                } else if keyCode == UInt16(kVK_Escape), modifiers.isEmpty {
                    done(nil)
                } else {
                    let display = KeyNames.modifiers(modifiers) + key
                    done(KeyCombo(keyCode: keyCode, modifiers: UInt64(modifiers.rawValue), display: display))
                }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

/// How keys are written in a shortcut: "⌃⌥⇧⌘", then the key.
enum KeyNames {
    static func modifiers(_ flags: NSEvent.ModifierFlags) -> String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text
    }

    static func key(keyCode: UInt16, characters: String?) -> String {
        if let name = special[Int(keyCode)] { return name }
        return (characters ?? "").uppercased()
    }

    private static let special: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓", kVK_UpArrow: "↑",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3",
        kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12",
    ]
}
