import AppKit
import Carbon.HIToolbox
import EdgewiseCore
import SwiftUI
import UniformTypeIdentifiers

/// Every action a trigger can do, as large tiles grouped by kind. Choosing one sets it and closes the grid.
struct ActionGrid: View {
    let state: AppState
    let trigger: Trigger
    let title: String
    let close: () -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: Theme.Space.one), count: 3)

    var body: some View {
        let current = state.settings.bindings[trigger]
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Space.one) {
                Button(action: close) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text("Back")
                    }
                    .font(Theme.Typeface.label)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Back")
                Spacer()
                Text("Action for \(title.lowercased(with: nil))")
                    .font(Theme.Typeface.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, Theme.Space.two)
            .padding(.bottom, Theme.Space.oneAndHalf)
            Divider().opacity(0.6).padding(.horizontal, Theme.Space.two)
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.two) {
                    ForEach(ActionGroup.allCases) { group in
                        VStack(alignment: .leading, spacing: Theme.Space.one) {
                            GroupLabel(group.title)
                            LazyVGrid(columns: columns, spacing: Theme.Space.one) {
                                ForEach(group.entries, id: \.self) { entry in
                                    EntryTile(state: state, entry: entry, current: current) { choose($0) }
                                }
                            }
                        }
                    }
                    nothing(current: current)
                }
                .padding(.horizontal, Theme.Space.two)
                .padding(.top, Theme.Space.two)
                .padding(.bottom, Theme.Space.two)
            }
        }
    }

    private func nothing(current: Action) -> some View {
        let selected = current == .none
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
        return Button {
            choose(.none)
        } label: {
            HStack(spacing: Theme.Space.one) {
                Image(systemName: "circle.slash").foregroundStyle(.secondary)
                Text("Do nothing").font(Theme.Typeface.label)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, Theme.Space.oneAndHalf)
            .frame(height: 36)
            .well(in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choose(_ action: Action) {
        state.settings.bindings[trigger] = action
        close()
    }
}

/// One tile of the grid. Tiles for an app, a shortcut or keys ask for their value first.
private struct EntryTile: View {
    let state: AppState
    let entry: ActionGroup.Entry
    let current: Action
    let choose: (Action) -> Void
    @State private var choosingShortcut = false
    @State private var recordingKeys = false

    var body: some View {
        let skip = state.settings.media.skipSeconds
        switch entry {
        case .action(let action):
            ChoiceTile(
                symbol: ActionStyle.symbol(action, skipSeconds: skip),
                title: ActionStyle.shortTitle(action, skipSeconds: skip), tint: ActionStyle.category(action).tint,
                selected: current == action
            ) { choose(action) }
        case .chooseApp:
            let chosen = Self.app(in: current)
            ChoiceTile(
                symbol: "app.dashed", title: chosen.map { ActionStyle.shortTitle($0, skipSeconds: skip) } ?? "Open app…",
                tint: ActionCategory.system.tint, selected: chosen != nil, appIcon: chosen.flatMap(ActionStyle.appIcon)
            ) { chooseApp() }
        case .chooseShortcut:
            let name = Self.shortcut(in: current)
            ChoiceTile(
                symbol: "square.2.layers.3d", title: name ?? "Shortcut…", tint: ActionCategory.system.tint,
                selected: name != nil
            ) { choosingShortcut = true }
            .popover(isPresented: $choosingShortcut, arrowEdge: .leading) {
                ShortcutChooser(current: name ?? "") { chosen in
                    choosingShortcut = false
                    choose(.runShortcut(name: chosen))
                }
            }
        case .recordKeys:
            let combo = Self.keys(in: current)
            ChoiceTile(
                symbol: "command", title: combo.map { "Press \($0.display)" } ?? "Press keys…",
                tint: ActionCategory.system.tint, selected: combo != nil
            ) { recordingKeys = true }
            .popover(isPresented: $recordingKeys, arrowEdge: .leading) {
                KeyRecorder { combo in
                    recordingKeys = false
                    if let combo { choose(.keyboardShortcut(combo)) }
                }
            }
        }
    }

    private static func app(in action: Action) -> Action? {
        if case .openApp = action { return action }
        return nil
    }

    private static func shortcut(in action: Action) -> String? {
        if case .runShortcut(let name) = action { return name }
        return nil
    }

    private static func keys(in action: Action) -> KeyCombo? {
        if case .keyboardShortcut(let combo) = action { return combo }
        return nil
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
            MainActor.assumeIsolated { choose(.openApp(bundleID: bundleID)) }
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
        VStack(alignment: .leading, spacing: Theme.Space.oneAndHalf) {
            Text("Run a shortcut").font(Theme.Typeface.bodyStrong)
            TextField("Shortcut name", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
            List(matches, id: \.self) { shortcut in
                Button(shortcut) { name = shortcut }
                    .buttonStyle(.plain)
            }
            .listStyle(.bordered)
            .frame(height: 160)
            .overlay {
                if loading {
                    ProgressView().controlSize(.small)
                } else if available.isEmpty {
                    Text("No shortcuts found").font(Theme.Typeface.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Use Shortcut", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Theme.Space.two)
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
        VStack(spacing: Theme.Space.oneAndHalf) {
            Text("Press the keys").font(Theme.Typeface.bodyStrong)
            Text(preview.isEmpty ? "⌃ ⌥ ⇧ ⌘ + key" : preview)
                .font(.system(size: 22, weight: .medium, design: .rounded))
                .foregroundStyle(preview.isEmpty ? .tertiary : .primary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .well(in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            Text("Escape cancels.").font(Theme.Typeface.caption).foregroundStyle(.secondary)
        }
        .padding(Theme.Space.two)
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
