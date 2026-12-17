import AppKit
import ApplicationServices

/// The one permission Edgewise can need: Accessibility, for event taps (volume and brightness keys, taking back a tap's
/// click) and for posting keyboard shortcuts. Touch input and haptics need none.
enum Permissions {
    static var isAccessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Shows the system's prompt once if the permission is missing; returns whether it is granted right now.
    @discardableResult
    static func promptForAccessibility() -> Bool {
        // The documented key's value; the constant itself is a mutable global Swift 6 will not let us read.
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        let address = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        if let url = URL(string: address) { NSWorkspace.shared.open(url) }
    }
}
