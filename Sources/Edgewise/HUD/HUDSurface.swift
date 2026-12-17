import AppKit
import EdgewiseCore
import SwiftUI

// The HUD's material: dark, frosted Liquid Glass. What lies behind reads only as colour, never as shapes; the rim keeps
// the glass's fine bright edge and its top specular line. Three ways to draw it:
// - live: the system's Liquid Glass (SwiftUI `glassEffect`, the same renderer as `NSGlassEffectView`, measured equal),
//   darkened by its own tint; the frosted look adds an even blur of the desktop under the glass, so the glass bends
//   colour, not shapes;
// - stand-in: snapshots only. Glass is composited by the window server and cannot be drawn off screen, so a snapshot
//   draws the mockup's recipe by hand over its fixture backdrop (blur, darken, saturate, smoke);
// - solid: Reduce Transparency. An opaque graphite plate with the same rim and shadow.

/// How the HUD's surfaces are drawn right now.
struct HUDLook: Equatable {
    enum Mode: Equatable { case live, standIn, solid }

    var mode: Mode = .live
    var glass: GlassLook = .dock
    /// Increase Contrast: a firmer rim.
    var contrast = false
    /// Stand-in only: the whole screen's backdrop as frosted glass would see it.
    var backdrop: HUDPicture?
    var screenSize = HUDScreen.sample.size
}

/// Written by hand rather than with `@Entry`: Xcode 27's macro expands an inferred-type entry into a check the
/// macOS 26 SDK's SwiftUI does not have.
private struct HUDLookKey: EnvironmentKey {
    static let defaultValue = HUDLook()
}

extension EnvironmentValues {
    var hudLook: HUDLook {
        get { self[HUDLookKey.self] }
        set { self[HUDLookKey.self] = newValue }
    }
}

/// The three looks the settings offer, reinterpreted for the frosted HUD. Raw values stay as they were stored.
extension GlassLook {
    /// The black the glass is tinted with.
    var tint: Double {
        switch self {
        case .dock, .lens: 0.6
        case .clear: 0.32
        }
    }

    /// An even blur of the desktop under the glass, points: only the frosted look has one.
    var frost: Double? { self == .dock ? 24 : nil }

    /// Stand-in recipe: the backdrop blur (points, as a standard deviation), how much of its light is kept, the smoke
    /// over it.
    var standIn: (blur: Double, light: Double, smoke: Double) {
        switch self {
        case .dock: (34, 0.62, 0.56)
        case .lens: (10, 0.62, 0.56)
        case .clear: (10, 0.85, 0.3)
        }
    }
}

/// The outline every HUD part is cut to: a capsule, or a rounded rectangle with continuous corners.
struct HUDShape: InsettableShape {
    /// nil: a capsule.
    var radius: CGFloat?
    var inset: CGFloat = 0

    static let capsule = HUDShape(radius: nil)

    func path(in rect: CGRect) -> Path {
        let box = rect.insetBy(dx: inset, dy: inset)
        let corner = min(max((radius ?? .infinity) - inset, 0), min(box.width, box.height) / 2)
        return RoundedRectangle(cornerRadius: corner, style: .continuous).path(in: box)
    }

    func inset(by amount: CGFloat) -> HUDShape { HUDShape(radius: radius, inset: inset + amount) }
}

/// Where a surface is on screen this frame, so the stand-in shows the right part of the backdrop through it: its
/// rectangle on screen and how much it is scaled from its own size.
struct GlassSample: Equatable {
    var rect: CGRect
    var scale: CGSize = CGSize(width: 1, height: 1)

    /// A surface of `size` whose centre is at `centre`, scaled by `scale` about `anchor` (a unit point of its own box).
    static func at(centre: CGPoint, size: CGSize, scale: CGSize = CGSize(width: 1, height: 1),
        anchor: UnitPoint = .center) -> GlassSample
    {
        let origin = CGPoint(x: centre.x - size.width / 2, y: centre.y - size.height / 2)
        let pivot = CGPoint(x: origin.x + size.width * anchor.x, y: origin.y + size.height * anchor.y)
        let rect = CGRect(
            x: pivot.x - size.width * anchor.x * scale.width, y: pivot.y - size.height * anchor.y * scale.height,
            width: size.width * scale.width, height: size.height * scale.height)
        return GlassSample(rect: rect, scale: scale)
    }
}

extension View {
    /// Puts the HUD's glass behind this view, cut to `shape`, with its rim on top and its shadow around it.
    func hudGlass(_ shape: HUDShape, sample: GlassSample, shadow: Bool = true) -> some View {
        modifier(HUDGlassModifier(shape: shape, sample: sample, shadow: shadow))
    }
}

private struct HUDGlassModifier: ViewModifier {
    let shape: HUDShape
    let sample: GlassSample
    let shadow: Bool
    @Environment(\.hudLook) private var look

    func body(content: Content) -> some View {
        surface(content)
            .overlay { GlassRim(shape: shape, contrast: look.contrast).allowsHitTesting(false) }
            .background {
                if shadow { HUDShadow(shape: shape) }
            }
    }

    @ViewBuilder private func surface(_ content: Content) -> some View {
        switch look.mode {
        case .live:
            content
                .glassEffect(.regular.tint(.black.opacity(look.glass.tint)), in: shape)
                .background {
                    if let radius = look.glass.frost { FrostLayer(radius: radius, corner: shape.radius) }
                }
        case .standIn:
            content.background { StandInGlass(shape: shape, sample: sample, look: look) }
        case .solid:
            content.background {
                shape.fill(
                    LinearGradient(
                        colors: [Color(white: 0.155), Color(white: 0.095)], startPoint: .top, endPoint: .bottom))
            }
        }
    }
}

/// The mockup's glass drawn by hand, for snapshots: the frosted backdrop seen through the surface, a smoky black over
/// it, and a faint light falling from the top.
private struct StandInGlass: View {
    let shape: HUDShape
    let sample: GlassSample
    let look: HUDLook

    var body: some View {
        let recipe = look.glass.standIn
        ZStack(alignment: .topLeading) {
            // The screen-sized backdrop hangs in an overlay, so it never sets the surface's size.
            Color.clear.overlay(alignment: .topLeading) {
                if let backdrop = look.backdrop {
                    let scaleX = max(sample.scale.width, 0.01)
                    let scaleY = max(sample.scale.height, 0.01)
                    Image(decorative: backdrop.image, scale: 1)
                        .resizable()
                        .frame(width: look.screenSize.width / scaleX, height: look.screenSize.height / scaleY)
                        .offset(x: -sample.rect.minX / scaleX, y: -sample.rect.minY / scaleY)
                }
            }
            Rectangle().fill(Color(red: 12 / 255, green: 12 / 255, blue: 16 / 255).opacity(recipe.smoke))
            Rectangle().fill(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.10), location: 0), .init(color: .white.opacity(0.015), location: 0.42),
                        .init(color: .white.opacity(0.03), location: 1),
                    ], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(shape)
    }
}

/// The glass's edge: a fine bright hairline all round, a specular line along the top inner edge, a fainter one along
/// the bottom, and a soft sheen falling from above.
private struct GlassRim: View {
    let shape: HUDShape
    let contrast: Bool

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                // The sheen: an ellipse 110 % wide and 55 % high centred just above the top edge, fading by 58 %.
                RadialGradient(
                    stops: [.init(color: .white.opacity(0.13), location: 0), .init(color: .white.opacity(0), location: 0.58)],
                    center: .center, startRadius: 0, endRadius: size.width * 1.1
                )
                .frame(width: size.width * 2.2, height: size.width * 2.2)
                .scaleEffect(x: 1, y: max(size.height * 0.55, 1) / max(size.width * 1.1, 1))
                .position(x: size.width / 2, y: -size.height * 0.12)
                Crescent(shape: shape, offset: 1).fill(.white.opacity(0.26))
                Crescent(shape: shape, offset: -0.5).fill(.white.opacity(0.08))
                shape.inset(by: contrast ? 0.5 : 0.3)
                    .stroke(.white.opacity(contrast ? 0.42 : 0.17), lineWidth: contrast ? 1 : 0.6)
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
        }
    }
}

/// What an inset shadow offset by `offset` points shows: the shape less itself moved down (or up), a thin crescent
/// along the top (or bottom) inner edge.
private struct Crescent: Shape {
    let shape: HUDShape
    let offset: CGFloat

    func path(in rect: CGRect) -> Path {
        let outline = shape.path(in: rect)
        return outline.subtracting(outline.offsetBy(dx: 0, dy: offset))
    }
}

/// The surface's shadow, only outside its outline, so the glass still sees the desktop and not a dark slab.
struct HUDShadow: View {
    let shape: HUDShape
    var strength = 1.0

    var body: some View {
        shape.fill(Color.black)
            .shadow(color: .black.opacity(0.42 * strength), radius: 20, x: 0, y: 18)
            .shadow(color: .black.opacity(0.28 * strength), radius: 5, x: 0, y: 3)
            .mask { Outside(shape: shape).fill(style: FillStyle(eoFill: true)) }
            .allowsHitTesting(false)
    }

    private struct Outside: Shape {
        let shape: HUDShape

        func path(in rect: CGRect) -> Path {
            var path = Path(rect.insetBy(dx: -120, dy: -120))
            path.addPath(shape.path(in: rect))
            return path
        }
    }
}

// MARK: - Frost under the live glass

/// An even blur of the desktop behind the panel, under the glass, so what the glass bends reads as colour only. Not
/// public API: a `CABackdropLayer` with a Gaussian blur, built only when its classes and setters are there; without
/// them the glass shows the system's own, lighter frost. `docs/PRIVATE-APIS.md` lists it.
private struct FrostLayer: NSViewRepresentable {
    let radius: Double
    /// The outline's corner radius; nil for a capsule.
    let corner: CGFloat?

    func makeNSView(context: Context) -> FrostView { FrostView(radius: radius, corner: corner) }

    func updateNSView(_ view: FrostView, context: Context) {
        view.corner = corner
        view.needsLayout = true
    }
}

private final class FrostView: NSView {
    var corner: CGFloat?
    private let backdrop: CALayer?

    init(radius: Double, corner: CGFloat?) {
        self.corner = corner
        backdrop = Self.makeBackdrop(radius: radius)
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityHidden(true)
        if let backdrop { layer?.addSublayer(backdrop) }
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop?.frame = bounds
        layer?.cornerRadius = min(corner ?? .infinity, bounds.height / 2, bounds.width / 2)
        CATransaction.commit()
    }

    private static func makeBackdrop(radius: Double) -> CALayer? {
        guard let layerClass = NSClassFromString("CABackdropLayer") as? CALayer.Type,
            let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
            filterClass.responds(to: NSSelectorFromString("filterWithType:"))
        else { return nil }
        func filter(_ type: String) -> NSObject? {
            filterClass.perform(NSSelectorFromString("filterWithType:"), with: type)?.takeUnretainedValue() as? NSObject
        }
        guard let blur = filter("gaussianBlur") else { return nil }
        blur.setValue(radius, forKey: "inputRadius")
        blur.setValue(true, forKey: "inputNormalizeEdges")
        var filters: [NSObject] = [blur]
        if let saturate = filter("colorSaturate") {
            saturate.setValue(1.35, forKey: "inputAmount")
            filters.append(saturate)
        }
        let layer = layerClass.init()
        guard layer.responds(to: NSSelectorFromString("setWindowServerAware:")) else { return nil }
        layer.filters = filters
        layer.setValue(true, forKey: "windowServerAware")
        return layer
    }
}
