import AppKit
import KenarCore
import ObjectiveC
import os

/// What the island's glass is made of for each look the settings offer, and how dark it is.
struct GlassRecipe: Equatable {
    /// The private variant by its number; nil for the public clear style.
    var variant: Int?
    /// The desktop under the glass under one light, even blur of `blurRadius` instead of the system's milky layers,
    /// so what the rim bends reads as the desktop while what lies under the middle stays in the background.
    var evenBlur: Bool
    /// The black inside the glass, and the extra dark behind the content so white type reads over a white page.
    var tint: Double
    var scrim: Double

    /// Radius of that even blur. 12 turns what is behind into soft colour while the rim still bends it (the author
    /// found 2.5 nearly sharp and 6 still too busy, 2026-12-14).
    static let blurRadius = 12.0

    static func of(_ look: GlassLook) -> GlassRecipe {
        switch look {
        // The Dock's variant over an evenly blurred desktop: the rim bends the most.
        case .dock: GlassRecipe(variant: 2, evenBlur: true, tint: 0.5, scrim: 0.62)
        // The loupe: almost no blur, a narrow bend at the edge.
        case .lens: GlassRecipe(variant: 20, evenBlur: false, tint: 0.5, scrim: 0.6)
        case .clear: GlassRecipe(variant: nil, evenBlur: false, tint: 0.55, scrim: 0.55)
        }
    }
}

/// The system's Liquid Glass in the island's outline. The public `NSGlassEffectView` only blurs what lies behind a
/// separate window; the Dock's and the lens's bend come from a private variant, set through the view's own setter
/// only when it exists and takes an integer. Anything missing leaves the public clear glass, logged once. Nothing
/// here can do more than change how the glass looks.
@MainActor final class HUDGlass {
    let view = NSGlassEffectView()
    private(set) var recipe = GlassRecipe.of(.clear)
    /// The variant the public clear style sets, read before anything private is touched.
    private let publicVariant: Int?
    /// The backdrop blur as the system set it, per variant, kept the first time it is changed.
    private var originalBlur: [Int: [String: Double]] = [:]
    /// Checks in a row on which AppKit had put the glass back into its dull, inactive state.
    private var subduedStreak = 0
    private var lastMaintenance = 0.0
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "kenar", category: "hud")
    private var noted: Set<String> = []

    init(look: GlassLook) {
        // Made whole before it joins a window: a glass changed while it lays itself out has crashed AppKit before.
        view.style = .clear
        view.appearance = NSAppearance(named: .darkAqua)
        view.contentView = NSView()
        publicVariant = Self.integer("_variant", of: view)
        use(look)
    }

    /// Makes the glass the look asked for, at once and without animation.
    func use(_ look: GlassLook) {
        var made = GlassRecipe.of(look)
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let variant = made.variant, !Self.set(variant, "_variant", on: view) {
            note("no private glass variant on this macOS: the public clear glass")
            made = .of(.clear)
        }
        if made.variant == nil, let publicVariant { Self.set(publicVariant, "_variant", on: view) }
        view.tintColor = NSColor.black.withAlphaComponent(made.tint)
        CATransaction.commit()
        NSAnimationContext.endGrouping()
        recipe = made
        note("look \(look.rawValue): variant \(Self.integer("_variant", of: view).map(String.init) ?? "none")")
        maintain(force: true, at: 0)
    }

    /// Fits the glass to the island's outline. Touched only when it changed: a resize can make AppKit rebuild the
    /// glass's insides, so the private settings are checked again right after.
    func fit(_ rect: CGRect, radius: CGFloat, opacity: Double, at time: Double) {
        var reshaped = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if view.frame != rect {
            view.frame = rect
            reshaped = true
        }
        if abs(view.cornerRadius - radius) > 0.01 { view.cornerRadius = radius }
        if abs(view.alphaValue - opacity) > 0.0005 { view.alphaValue = opacity }
        CATransaction.commit()
        maintain(force: reshaped, at: time)
    }

    /// Keeps the glass as made. AppKit rebuilds its insides now and then (a new size, a change of key state), which
    /// puts the system's blur back and can drop the variant; this walks a handful of layers a few times a second
    /// and changes only what is not already right.
    func maintain(force: Bool, at time: Double) {
        guard force || time - lastMaintenance >= HUDTiming.glassMaintenance, !view.isHidden else { return }
        lastMaintenance = time
        let current = Self.integer("_variant", of: view)
        if let wanted = recipe.variant ?? publicVariant, let current, current != wanted {
            Self.set(wanted, "_variant", on: view)
        }
        // A window that is not key gets the glass's subdued look: flat and grey. Should AppKit put it back every
        // time, it is left as AppKit has it rather than fought over on every frame.
        if subduedStreak <= 10, let subdued = Self.integer("_subduedState", of: view) {
            if subdued == 0 {
                subduedStreak = 0
            } else {
                subduedStreak += 1
                Self.set(0, "_subduedState", on: view)
                if subduedStreak > 10 { note("AppKit keeps the glass subdued; left as it is") }
            }
        }
        guard view.window?.isVisible == true, let variant = current else { return }
        if !evenBlur(recipe.evenBlur, variant: variant), recipe.evenBlur {
            note("no backdrop blur filter found: the backdrop stays as the variant draws it")
        }
    }

    /// Reduce Transparency: the drawing paints an opaque plate and the glass steps aside.
    func setHidden(_ hidden: Bool) {
        if view.isHidden != hidden { view.isHidden = hidden }
    }

    /// The desktop under the glass under one even blur (`on`), or as the system had it for this variant (`off`,
    /// only where this changed it before). False when no blurring backdrop filter was found.
    private func evenBlur(_ on: Bool, variant: Int) -> Bool {
        guard on || originalBlur[variant] != nil, let root = view.layer else { return false }
        // The system blurs in five extra layers of different strength (milk); with them off the radius alone blurs.
        var wanted: [String: Double] = ["inputBlurRadius": GlassRecipe.blurRadius]
        for layer in 0...4 { wanted["inputBlurOpacity\(layer)"] = 0 }
        var found = false
        var pending = [root]
        while let layer = pending.popLast() {
            pending.append(contentsOf: layer.sublayers ?? [])
            guard NSStringFromClass(type(of: layer)) == "CABackdropLayer", let filters = layer.filters else { continue }
            var changed = false
            for case let filter as NSObject in filters {
                let selector = NSSelectorFromString("inputKeys")
                guard filter.responds(to: selector),
                    let keys = filter.perform(selector)?.takeUnretainedValue() as? [String],
                    keys.contains("inputBlurOpacity0")
                else { continue }
                found = true
                for (key, value) in wanted where keys.contains(key) {
                    let now = (filter.value(forKey: key) as? NSNumber)?.doubleValue
                    if on, let now, originalBlur[variant]?[key] == nil { originalBlur[variant, default: [:]][key] = now }
                    guard let aim = on ? value : originalBlur[variant]?[key], now != aim else { continue }
                    filter.setValue(aim, forKey: key)
                    changed = true
                }
            }
            if changed {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.filters = filters
                CATransaction.commit()
            }
        }
        if found, on { note("backdrop blur filter found and kept at one even blur") }
        return found
    }

    private func note(_ finding: String) {
        guard noted.insert(finding).inserted else { return }
        log.notice("glass: \(finding, privacy: .public)")
    }

    // MARK: Private keys, checked

    private static let integerTypes: Set<String> = ["q", "Q", "l", "L", "i", "I"]

    /// The integer a private key of the glass holds; nil when the view has no integer getter for it.
    static func integer(_ key: String, of view: NSView) -> Int? {
        guard let method = class_getInstanceMethod(type(of: view), NSSelectorFromString(key)) else { return nil }
        let type = method_copyReturnType(method)
        defer { free(type) }
        guard integerTypes.contains(String(cString: type)) else { return nil }
        return (view.value(forKey: key) as? NSNumber)?.intValue
    }

    /// Sets a private integer key of the glass. False when the view has no setter for it that takes an integer.
    @discardableResult
    static func set(_ value: Int, _ key: String, on view: NSView) -> Bool {
        guard let method = class_getInstanceMethod(type(of: view), NSSelectorFromString("set\(key):")),
            method_getNumberOfArguments(method) == 3, let type = method_copyArgumentType(method, 2)
        else { return false }
        defer { free(type) }
        guard integerTypes.contains(String(cString: type)) else { return false }
        view.setValue(value, forKey: key)
        return true
    }
}

/// The island's window: borderless, never key or main, so it never takes the keys being typed or the focus. Glass
/// in a window that is not key draws dull and grey, so the panel tells whatever draws in it that it has the key and
/// active look; the last three are private AppKit methods, simply never called on a macOS that lacks them.
final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override var isKeyWindow: Bool { true }
    @objc func _hasKeyAppearance() -> Bool { true }
    @objc func _hasActiveAppearance() -> Bool { true }
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
}
