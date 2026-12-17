import AppKit
import EdgewiseCore
import SwiftUI

// The HUD's material: dark Liquid Glass that the desktop clearly shows through, as colour and soft shapes, with the
// glass's fine bright rim and its top specular line. Three ways to draw it:
// - live: the system's Liquid Glass (SwiftUI `glassEffect`, the same renderer as `NSGlassEffectView`, measured equal),
//   tinted a little dark by its own tint; the system's glass does the frosting, nothing is added under it;
// - stand-in: snapshots only. Glass is composited by the window server and cannot be drawn off screen, so a snapshot
//   draws a likeness by hand over its fixture backdrop (blur, a little more colour, the tint);
// - solid: Reduce Transparency. An opaque graphite plate with the same rim and shadow.
// Over a light window behind, a soft dark scrim inside the outline, faint at the rim, keeps the white type legible.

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

/// The three looks the settings offer. Raw values stay as they were stored.
extension GlassLook {
    /// The black the glass is tinted with: light by default, so the desktop shows through.
    var tint: Double {
        switch self {
        case .dock: 0.25
        case .lens: 0.42
        case .clear: 0.12
        }
    }

    /// The dark behind the content, strongest in the middle and faint at the rim, for legibility over a light window:
    /// the lighter the glass, the more it needs.
    var scrim: Double {
        switch self {
        case .dock: 0.2
        case .lens: 0.14
        case .clear: 0.26
        }
    }

    /// Stand-in recipe: the backdrop blur (points, as a standard deviation), how much of its light is kept, how much
    /// its colour is raised.
    var standIn: (blur: Double, light: Double, saturation: Double) {
        switch self {
        case .dock: (14, 0.9, 1.35)
        case .lens: (14, 0.86, 1.3)
        case .clear: (14, 0.95, 1.4)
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
    func hudGlass(_ shape: HUDShape, sample: GlassSample) -> some View {
        modifier(HUDGlassModifier(shape: shape, sample: sample))
    }
}

private struct HUDGlassModifier: ViewModifier {
    let shape: HUDShape
    let sample: GlassSample
    @Environment(\.hudLook) private var look

    func body(content: Content) -> some View {
        surface(content)
            .overlay { GlassRim(shape: shape, contrast: look.contrast).allowsHitTesting(false) }
            .background { HUDShadow(shape: shape) }
    }

    @ViewBuilder private func surface(_ content: Content) -> some View {
        switch look.mode {
        case .live:
            content
                .background { Scrim(shape: shape, strength: look.glass.scrim) }
                .glassEffect(.regular.tint(.black.opacity(look.glass.tint)), in: shape)
        case .standIn:
            content.background {
                ZStack {
                    StandInGlass(shape: shape, sample: sample, look: look)
                    Scrim(shape: shape, strength: look.glass.scrim)
                }
            }
        case .solid:
            content.background {
                shape.fill(
                    LinearGradient(
                        colors: [Color(white: 0.155), Color(white: 0.095)], startPoint: .top, endPoint: .bottom))
            }
        }
    }
}

/// A soft dark behind the content: even over the middle, fading toward the rim so the rim still shows the desktop
/// bending. It keeps white type legible where a light window lies behind the glass.
private struct Scrim: View {
    let shape: HUDShape
    let strength: Double

    var body: some View {
        shape.fill(
            EllipticalGradient(
                stops: [
                    .init(color: .black.opacity(strength), location: 0),
                    .init(color: .black.opacity(strength), location: 0.62),
                    .init(color: .black.opacity(strength * 0.35), location: 1),
                ], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
    }
}

/// The glass drawn by hand, for snapshots: the frosted backdrop seen through the surface, the look's dark tint over
/// it, and a faint light falling from the top.
private struct StandInGlass: View {
    let shape: HUDShape
    let sample: GlassSample
    let look: HUDLook

    var body: some View {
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
            Rectangle().fill(Color(red: 10 / 255, green: 10 / 255, blue: 14 / 255).opacity(look.glass.tint))
            Rectangle().fill(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.08), location: 0), .init(color: .white.opacity(0.01), location: 0.45),
                        .init(color: .white.opacity(0.025), location: 1),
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
                    stops: [.init(color: .white.opacity(0.1), location: 0), .init(color: .white.opacity(0), location: 0.58)],
                    center: .center, startRadius: 0, endRadius: size.width * 1.1
                )
                .frame(width: size.width * 2.2, height: size.width * 2.2)
                .scaleEffect(x: 1, y: max(size.height * 0.55, 1) / max(size.width * 1.1, 1))
                .position(x: size.width / 2, y: -size.height * 0.12)
                Crescent(shape: shape, offset: 1).fill(.white.opacity(0.26))
                Crescent(shape: shape, offset: -0.5).fill(.white.opacity(0.08))
                shape.inset(by: contrast ? 0.5 : 0.3)
                    .stroke(.white.opacity(contrast ? 0.42 : 0.18), lineWidth: contrast ? 1 : 0.6)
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

/// The island's shadow, only outside its outline, so the glass still sees the desktop and not a dark slab. Soft and
/// short: the island sits just above the Dock.
private struct HUDShadow: View {
    let shape: HUDShape

    var body: some View {
        shape.fill(Color.black)
            .shadow(color: .black.opacity(0.3), radius: 14, x: 0, y: 10)
            .shadow(color: .black.opacity(0.2), radius: 3, x: 0, y: 2)
            .mask { Outside(shape: shape).fill(style: FillStyle(eoFill: true)) }
            .allowsHitTesting(false)
    }

    private struct Outside: Shape {
        let shape: HUDShape

        func path(in rect: CGRect) -> Path {
            var path = Path(rect.insetBy(dx: -80, dy: -80))
            path.addPath(shape.path(in: rect))
            return path
        }
    }
}
