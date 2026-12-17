import Foundation

/// A system shortcut an action presses for the user, as set in System Settings > Keyboard > Keyboard Shortcuts.
///
/// The keys are looked up in that list (`AppleSymbolicHotKeys` in the `com.apple.symbolichotkeys` domain) each time,
/// so a shortcut the user moved is pressed where it now is, and one turned off is reported instead of pressed. Pressing
/// the system's own shortcut lets the system do the work the way it always does: a screenshot needs no screen
/// recording permission, a Space changes with its usual slide.
public struct SystemHotKey: Sendable, Equatable {
    /// The entry's number in `AppleSymbolicHotKeys`; nil for a shortcut that is not in that list (Emoji & Symbols is
    /// answered by the Edit menu of the app in front).
    public var id: Int?
    /// A virtual key code (`kVK_…`).
    public var keyCode: UInt16
    /// `CGEventFlags` raw value of the modifiers. The list stores the same bits, including the function-key bit that
    /// the arrow keys carry.
    public var modifiers: UInt64
    /// The character the list records for the key, when it is a printable one (65535 when not).
    public var character: Int?
    public var enabled: Bool

    public init(id: Int?, keyCode: UInt16, modifiers: UInt64, character: Int? = nil, enabled: Bool = true) {
        self.id = id
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.character = character
        self.enabled = enabled
    }

    // `CGEventFlags` bits, spelled out so the core needs no CoreGraphics.
    public static let shift: UInt64 = 0x2_0000
    public static let control: UInt64 = 0x4_0000
    public static let option: UInt64 = 0x8_0000
    public static let command: UInt64 = 0x10_0000
    /// Set on the arrow keys, and part of how the list records Control-Left and Control-Right.
    public static let function: UInt64 = 0x80_0000

    /// The list's value for "no key": an entry with it has no shortcut to press.
    static let noKey = 65535

    /// The shortcut `action` presses, as macOS sets it out of the box; nil for an action that presses none.
    public static func standard(for action: Action) -> SystemHotKey? {
        switch action {
        case .screenshotArea: SystemHotKey(id: 30, keyCode: 21, modifiers: shift | command, character: 52)
        case .screenshotAreaToClipboard:
            SystemHotKey(id: 31, keyCode: 21, modifiers: control | shift | command, character: 52)
        case .spotlight: SystemHotKey(id: 64, keyCode: 49, modifiers: command)
        case .previousSpace: SystemHotKey(id: 79, keyCode: 123, modifiers: control | function)
        case .nextSpace: SystemHotKey(id: 81, keyCode: 124, modifiers: control | function)
        case .emojiAndSymbols: SystemHotKey(id: nil, keyCode: 49, modifiers: control | command)
        default: nil
        }
    }

    /// The shortcut `action` presses on this Mac: the standard one as changed, or turned off, in `hotKeys` (the
    /// `AppleSymbolicHotKeys` dictionary). A missing or unreadable entry leaves the standard one: the list holds only
    /// the shortcuts that were ever touched.
    public static func current(for action: Action, in hotKeys: [String: Any]?) -> SystemHotKey? {
        guard var key = standard(for: action) else { return nil }
        guard let id = key.id, let entry = hotKeys?[String(id)] as? [String: Any] else { return key }
        if let enabled = integer(entry["enabled"]) { key.enabled = enabled != 0 }
        guard let value = entry["value"] as? [String: Any], let parameters = value["parameters"] as? [Any],
            parameters.count >= 3, let code = integer(parameters[1]), let modifiers = integer(parameters[2])
        else { return key }
        guard code != noKey, (0...0xFFFF).contains(code), modifiers >= 0 else {
            key.enabled = false
            return key
        }
        key.keyCode = UInt16(code)
        key.modifiers = UInt64(modifiers)
        key.character = integer(parameters[0]).flatMap { $0 == noKey ? nil : $0 }
        return key
    }

    /// How the shortcut is written, for the log and `--devices`: "⌃⌘Space", "⇧⌘4", "⌃→".
    public var display: String {
        var text = ""
        if modifiers & Self.control != 0 { text += "⌃" }
        if modifiers & Self.option != 0 { text += "⌥" }
        if modifiers & Self.shift != 0 { text += "⇧" }
        if modifiers & Self.command != 0 { text += "⌘" }
        return text + keyName
    }

    private var keyName: String {
        switch keyCode {
        case 49: return "Space"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            if let character, (33...126).contains(character), let scalar = Unicode.Scalar(character) {
                return String(Character(scalar)).uppercased()
            }
            return "key \(keyCode)"
        }
    }

    /// A number from the preferences, which store them as integers or booleans.
    private static func integer(_ value: Any?) -> Int? {
        switch value {
        case let number as Int: number
        case let flag as Bool: flag ? 1 : 0
        case let number as NSNumber: number.intValue
        default: nil
        }
    }
}
