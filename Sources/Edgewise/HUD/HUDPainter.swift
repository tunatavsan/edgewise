import AppKit
import CoreText
import EdgewiseCore

/// What the plate is made of where it is drawn.
enum HUDSurface {
    /// The system glass lies under the drawing: only the scrim and the content are drawn.
    case glass
    /// Off screen, where glass cannot draw: a dark stand-in over a blurred copy of the backdrop (panel-sized).
    case standIn(backdrop: CGImage?)
    /// Reduce Transparency: an opaque plate.
    case solid
}

/// Draws one moment of the island into a context whose coordinates are the panel's, top left origin, in points.
/// The screen and the snapshot draw through this same code, so a snapshot shows what the screen draws over the glass.
/// Type is laid out once and kept; only positions, colours and opacities change from frame to frame.
///
/// Opacity nests: a part fading inside a face that fades is drawn in a group (`group`) whose opacity multiplies
/// everything in it. A context's own alpha is absolute, so it is set only around a single drawing.
@MainActor struct HUDPainter {
    let scene: HUDScene
    let surface: HUDSurface
    let recipe: GlassRecipe
    /// Device pixels per point.
    let scale: CGFloat
    /// Increase Contrast: the quiet lines are drawn nearly as bright as the main ones, the plate gets a rim.
    var contrast = false

    var assets: HUDAssets { .shared }

    func draw(in context: CGContext) {
        guard scene.isUp, let shape = scene.shape else { return }
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.interpolationQuality = .high
        drawPlate(in: context)
        let outline = scene.outline
        context.addPath(Self.rounded(outline.rect, outline.cornerRadius))
        context.clip()
        let plate = scene.plateOpacity
        if scene.levelShare.value > 0.004 { drawLevel(in: context, opacity: scene.levelShare.value * plate) }
        if scene.cardShare.value > 0.004 || shape == .card { drawCard(in: context, share: scene.cardShare.value) }
        if scene.scrubShare.value > 0.004 { drawScrub(in: context, opacity: scene.scrubShare.value * plate) }
        if scene.toastShare.value > 0.004 { drawToast(in: context, opacity: scene.toastShare.value * plate) }
        context.restoreGState()
    }

    /// The area this moment draws in, in the panel: the island and the shadow around it.
    var bounds: CGRect {
        guard scene.isUp else { return .null }
        return scene.outline.rect.insetBy(dx: -PanelLayout.margin, dy: -PanelLayout.margin)
    }

    // MARK: Plate

    private func drawPlate(in context: CGContext) {
        let opacity = scene.plateOpacity
        guard opacity > 0.001 else { return }
        let rect = scene.outline.rect
        let radius = scene.outline.cornerRadius
        let path = Self.rounded(rect, radius)
        switch surface {
        case .glass:
            break
        case .standIn(let backdrop):
            // The glass's own shadow, its blurred and darkened view of the desktop, and the light along its rim.
            glow(Self.rounded(rect.offsetBy(dx: 0, dy: 4), radius), blur: PlateLook.standInShadow,
                colour: CGColor(gray: 0, alpha: 0.34 * opacity), in: context)
            context.saveGState()
            context.addPath(path)
            context.clip()
            if let backdrop {
                image(backdrop, in: CGRect(origin: .zero, size: PanelLayout.size), alpha: opacity, in: context)
            }
            context.setFillColor(CGColor(gray: 0, alpha: recipe.tint * opacity))
            context.fill(rect)
            context.restoreGState()
            rim(rect, radius: radius, opacity: opacity, in: context)
        case .solid:
            context.addPath(path)
            context.setFillColor(CGColor(gray: PlateLook.solidWhite, alpha: opacity))
            context.fillPath()
            context.addPath(Self.rounded(rect.insetBy(dx: 0.5, dy: 0.5), max(radius - 0.5, 0)))
            context.setStrokeColor(CGColor(gray: 1, alpha: (contrast ? 0.45 : 0.14) * opacity))
            context.setLineWidth(1)
            context.strokePath()
            return
        }
        // The soft dark behind the content; it fades out well inside the rim, so the rim shows the desktop.
        let inner = rect.insetBy(dx: PlateLook.scrimInset.width, dy: PlateLook.scrimInset.height)
        if inner.width > 2, inner.height > 2 {
            glow(Self.rounded(inner, max(radius - PlateLook.scrimInset.height, 4)), blur: PlateLook.scrimSoftness,
                colour: CGColor(gray: 0, alpha: recipe.scrim * opacity), in: context)
        }
        if contrast {
            context.addPath(Self.rounded(rect.insetBy(dx: 0.5, dy: 0.5), max(radius - 0.5, 0)))
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.5 * opacity))
            context.setLineWidth(1)
            context.strokePath()
        }
    }

    /// The stand-in's rim: light caught along the top edge, fading down the sides.
    private func rim(_ rect: CGRect, radius: CGFloat, opacity: Double, in context: CGContext) {
        context.saveGState()
        context.addPath(Self.rounded(rect.insetBy(dx: 0.5, dy: 0.5), max(radius - 0.5, 0)))
        context.setLineWidth(1)
        context.replacePathWithStrokedPath()
        context.clip()
        let colours = [
            CGColor(gray: 1, alpha: 0.34 * opacity), CGColor(gray: 1, alpha: 0.08 * opacity),
            CGColor(gray: 1, alpha: 0.14 * opacity),
        ]
        if let gradient = CGGradient(colorsSpace: nil, colors: colours as CFArray, locations: [0, 0.55, 1]) {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY), options: [])
        }
        context.restoreGState()
    }

    // MARK: Level

    private func drawLevel(in context: CGContext, opacity: Double) {
        let box = scene.box(for: .level).rect
        group(opacity, in: box.insetBy(dx: -16, dy: -16), context) { drawLevelContent(in: context, box: box) }
    }

    private func drawLevelContent(in context: CGContext, box: CGRect) {
        let level = scene.level
        let hud = level.hud
        let caption = clamp01(level.caption.value)
        let row = snap(box.midY + (box.maxY - LevelLayout.rowFromBottom - box.midY) * caption)
        let lit = clamp01(level.lit.value)
        let boosted = clamp01(level.boosted.value)

        // The glyph: quiet, lighting with the slide; the speaker's waves fill with the level, the sun warms with the
        // boost.
        let glyph: (name: String, variable: Double?) =
            switch hud.action {
            case .brightness: ("sun.max.fill", nil)
            default:
                hud.muted || !hud.available
                    ? ("speaker.slash.fill", nil)
                    : hud.cap != nil
                        ? ("headphones", nil) : ("speaker.wave.3.fill", (clamp01(hud.level) * 3).rounded(.up) / 3)
            }
        if let symbol = assets.symbol(
            glyph.name, size: LevelLayout.glyphSize, weight: .semibold, variable: glyph.variable, scale: scale)
        {
            let x = box.minX + LevelLayout.leading + (LevelLayout.glyphBox - symbol.size.width) / 2
            let tone = HUDColor.white.mixed(with: .warm, boosted * 0.85)
            let alpha = hud.available ? 0.56 + 0.38 * lit : 0.45
            draw(symbol, at: CGPoint(x: x, y: row - symbol.size.height / 2), tone: tone, alpha: alpha, in: context)
        }
        let start = box.minX + LevelLayout.leading + LevelLayout.glyphBox + LevelLayout.glyphGap
        if caption > 0.01, let words = level.captionText {
            let line = assets.line(words.text, .levelCaption)
            let tone = words.caution ? HUDColor.caution : .white
            let alpha = (words.caution ? 0.95 : contrast ? 0.85 : 0.55) * ramp(caption, 0.3, 1)
            let baseline = box.minY + LevelLayout.captionBaseline - (1 - caption) * 6
            text(line, at: CGPoint(x: start, y: baseline), tone: tone, alpha: alpha,
                room: box.maxX - LevelLayout.trailing - start, in: context)
        }
        guard hud.available else {
            let line = assets.line(LevelText.unavailable(hud), .unavailable)
            text(line, at: CGPoint(x: start, y: row + capHeight(.unavailable) / 2), tone: .white,
                alpha: contrast ? 0.85 : 0.62, in: context)
            return
        }
        let value = LevelText.value(hud)
        let slot = valueSlot(unit: value.unit)
        let end = box.maxX - LevelLayout.trailing - slot - LevelLayout.valueGap
        drawBar(in: context, from: start, to: end, y: row, reach: level.reach)
        drawValue(value, in: context, right: box.maxX - LevelLayout.trailing, row: row, lit: lit, boosted: boosted)
    }

    /// Room for the value: fixed for each kind of number, so the bar never changes length as a number gains a digit.
    private func valueSlot(unit: String?) -> CGFloat {
        let digits = assets.width(unit == nil || unit == "%" ? "100" : "1600", .levelNumber)
        guard let unit else { return digits.rounded(.up) }
        return (digits + Self.unitGap(unit) + assets.width(unit, .levelUnit)).rounded(.up)
    }

    private static func unitGap(_ unit: String) -> CGFloat { unit == "%" ? 1 : 3 }

    /// The number, set against the right end of its slot in tabular digits: it changes the moment the level does,
    /// with no rolling digits (at 120 a second they would smear), and never shifts.
    private func drawValue(_ value: (number: String, unit: String?), in context: CGContext, right: CGFloat,
        row: CGFloat, lit: Double, boosted: Double)
    {
        let muted = clamp01(scene.level.muted.value)
        let baseline = row + capHeight(.levelNumber) / 2
        var edge = right
        if let unit = value.unit {
            let label = assets.line(unit, .levelUnit)
            edge -= label.width
            text(label, at: CGPoint(x: edge, y: baseline), tone: .white, alpha: contrast ? 0.8 : 0.5, in: context)
            edge -= Self.unitGap(unit)
        }
        let number = assets.line(value.number, .levelNumber)
        let tone = HUDColor.white.mixed(with: .warm, boosted * 0.35)
        text(number, at: CGPoint(x: edge - number.width, y: baseline), tone: tone,
            alpha: (0.84 + 0.16 * lit) * (1 - 0.6 * muted), in: context)
    }

    /// One continuous bar of light on a faint track. Past a wall the plate stretches, a mark stays where the range
    /// ends and the light runs on beyond it, warming in the boost.
    private func drawBar(in context: CGContext, from start: CGFloat, to end: CGFloat, y: CGFloat, reach: CGFloat) {
        let level = scene.level
        let action = level.hud.action
        let lit = min(max(level.lit.value, 0), 1.2)
        let muted = clamp01(level.muted.value)
        let pull = clamp01(level.stretch.value)
        let fillLevel = clamp01(level.level.value)
        let past = max(reach, 0)
        let width = max(end - start, 1)
        let fill = width * fillLevel
        let mark = (width - past) * clamp01(level.wall)
        let thickness =
            (LevelLayout.restingBar + (LevelLayout.litBar - LevelLayout.restingBar) * lit)
            * (1 - LevelLayout.pullThinning * pull)
        let middle = snap(y - thickness / 2) + thickness / 2
        func bar(_ length: CGFloat, _ height: CGFloat) -> CGPath {
            let rect = CGRect(x: start, y: middle - height / 2, width: max(length, height), height: height)
            return CGPath(roundedRect: rect, cornerWidth: height / 2, cornerHeight: height / 2, transform: nil)
        }
        context.addPath(bar(width, thickness))
        context.setFillColor(CGColor(gray: 1, alpha: contrast ? 0.3 : 0.14))
        context.fillPath()

        // Only brightness has somewhere warmer to go; volume past the top is the same white under strain.
        let warmth = action == .brightness ? Double(past / LevelLayout.warmSpan) : 0
        let tip = HUDColor.white.mixed(with: .warm, warmth)
        let boostShare = clamp01(level.boosted.value) * level.boost.value
        let rise = LevelLayout.bloomFloor + (1 - LevelLayout.bloomFloor) * fillLevel
        let bloom = min(lit, 1) * (1 - muted)
            * (rise + (action == .brightness ? 0.2 * boostShare + 0.5 * max(level.flash.value, 0) : 0))
        if bloom > 0.01, fill > 0.5 {
            for lobe in LevelLayout.bloom {
                glow(bar(fill, thickness), blur: lobe.blur,
                    colour: HUDColor.white.mixed(with: tip, 0.7).cg(min(lobe.strength * bloom, 1)), in: context)
            }
        }
        if fill > 0.25 {
            context.saveGState()
            context.addPath(bar(fill, thickness))
            context.clip()
            context.setAlpha((0.62 + 0.34 * min(lit, 1)) * (1 - 0.72 * muted))
            let stop = min(max(mark / width, 0), 1)
            if let gradient = CGGradient(
                colorsSpace: nil, colors: [HUDColor.white.cg(), HUDColor.white.cg(), tip.cg()] as CFArray,
                locations: [0, stop, 1])
            {
                context.drawLinearGradient(
                    gradient, start: CGPoint(x: start, y: middle), end: CGPoint(x: start + width, y: middle),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            context.restoreGState()
        }
        // The wall: where the normal range ends, or the headphone limit inside it. Quiet while the limit only
        // applies, bright once something pushes against it.
        let strain = min(1, Double(past) / 5)
        let markOpacity = max(strain, 0.5 * clamp01(level.capped.value))
        if markOpacity > 0.01 {
            let height = 7 + 3 * CGFloat(strain)
            let rect = CGRect(x: snap(start + mark) - 0.75, y: middle - height / 2, width: 1.5, height: height)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 0.75, cornerHeight: 0.75, transform: nil))
            context.setFillColor(CGColor(gray: 1, alpha: 0.62 * markOpacity))
            context.fillPath()
        }
        // The stop: the panel cannot show more than this right now. Only the second half of its slow rise shows.
        let stopOpacity = clamp01((level.limited.value - 0.5) * 2)
        if stopOpacity > 0.01 {
            let rect = CGRect(x: start + fill - 1.5, y: middle - 5, width: 1.5, height: 10)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 0.75, cornerHeight: 0.75, transform: nil))
            context.setFillColor(HUDColor.warm.cg(0.9 * stopOpacity))
            context.fillPath()
        }
    }

    // MARK: Toast

    private func drawToast(in context: CGContext, opacity: Double) {
        let box = scene.box(for: .toast).rect
        group(opacity, in: box, context) { drawToastContent(in: context, box: box) }
    }

    private func drawToastContent(in context: CGContext, box: CGRect) {
        let toast = scene.toast
        let failed = toast.toast.failure != nil
        let tone = toast.caution ? HUDColor.caution : .white
        let x = box.minX + ToastLayout.paddingX
        let textX = x + ToastLayout.symbolBox + ToastLayout.gap
        let room = box.maxX - ToastLayout.paddingX - textX
        let title = assets.line(toast.toast.title, .toastTitle)
        let titleBaseline: CGFloat
        if let failure = toast.toast.failure {
            titleBaseline = snap(box.midY - 3)
            let detail = assets.line(failure, .toastDetail)
            text(detail, at: CGPoint(x: textX, y: titleBaseline + 17), tone: .caution, alpha: 0.95, room: room,
                in: context)
        } else {
            titleBaseline = snap(box.midY + capHeight(.toastTitle) / 2)
        }
        text(title, at: CGPoint(x: textX, y: titleBaseline), tone: tone, alpha: failed ? 0.6 : 0.95, room: room,
            in: context)
        guard let symbol = assets.symbol(toast.toast.symbol, size: ToastLayout.symbolSize, weight: .semibold,
            scale: scale)
        else { return }
        let centre = CGPoint(
            x: x + ToastLayout.symbolBox / 2,
            y: failed ? box.midY : titleBaseline - capHeight(.toastTitle) / 2)
        let grow = 1 + CGFloat(toast.symbolPop.value)
        context.saveGState()
        context.translateBy(x: centre.x, y: centre.y)
        context.scaleBy(x: grow, y: grow)
        draw(symbol, at: CGPoint(x: -symbol.size.width / 2, y: -symbol.size.height / 2), tone: tone,
            alpha: failed ? 0.55 : 0.92, in: context)
        context.restoreGState()
    }

    // MARK: Drawing helpers

    func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }

    func capHeight(_ font: HUDFont) -> CGFloat { font.font.capHeight }

    static func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        let corner = max(min(radius, rect.width / 2, rect.height / 2), 0)
        return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }

    /// Draws `body` at `alpha` as one picture: overlapping parts do not show through each other, and every opacity
    /// inside multiplies with this one. At full opacity it draws straight, with no offscreen buffer.
    func group(_ alpha: Double, in rect: CGRect, _ context: CGContext, _ body: () -> Void) {
        guard alpha > 0.004 else { return }
        guard alpha < 0.999 else { return body() }
        context.saveGState()
        context.setAlpha(alpha)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        body()
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// A line of type with its baseline at `point`, out of focus by `blur` points. Longer than `room`, it fades
    /// out over its last points; it is never cut mid-letter.
    func text(_ line: HUDLine, at point: CGPoint, tone: HUDColor, alpha: Double, room: CGFloat = .infinity,
        blur: CGFloat = 0, in context: CGContext)
    {
        guard alpha > 0.004 else { return }
        let origin = CGPoint(x: snap(point.x), y: snap(point.y))
        let ink = {
            // Out of focus, the glyphs' outlines are drawn as soft light; the sharp type gives way to them.
            let soft = blur > 0.3 ? ramp(Double(blur), 0.3, 2.5) : 0
            if soft > 0 {
                var place = CGAffineTransform(translationX: origin.x, y: origin.y)
                if let outline = self.assets.outline(line).copy(using: &place) {
                    self.glow(outline, blur: blur, colour: tone.cg(alpha * (0.4 + 0.6 * soft)), in: context)
                }
            }
            guard soft < 1 else { return }
            context.setFillColor(tone.cg(alpha * (1 - soft)))
            context.textPosition = origin
            CTLineDraw(line.line, context)
        }
        guard line.width > room else { return ink() }
        let rect = CGRect(
            x: origin.x - 2 - blur * 2, y: origin.y - line.ascent - 3 - blur * 2, width: room + 2 + blur * 2,
            height: line.ascent + line.descent + 6 + blur * 4)
        context.saveGState()
        context.clip(to: rect)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        ink()
        context.setBlendMode(.destinationOut)
        let fade = CardLayout.fade
        if let gradient = CGGradient(
            colorsSpace: nil, colors: [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1)] as CFArray,
            locations: [0, 1])
        {
            context.drawLinearGradient(
                gradient, start: CGPoint(x: rect.maxX - fade, y: 0), end: CGPoint(x: rect.maxX, y: 0), options: [])
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// A white picture (a symbol) at `origin`, in `tone`.
    func draw(_ picture: HUDImage, at origin: CGPoint, tone: HUDColor, alpha: Double, in context: CGContext) {
        guard alpha > 0.004 else { return }
        let rect = CGRect(origin: CGPoint(x: snap(origin.x), y: snap(origin.y)), size: picture.size)
        guard tone != .white else { return image(picture.image, in: rect, alpha: alpha, in: context) }
        context.saveGState()
        context.setAlpha(alpha)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        image(picture.image, in: rect, alpha: 1, in: context)
        context.setBlendMode(.sourceIn)
        context.setFillColor(tone.cg())
        context.fill(rect)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    /// An image upright in the flipped context.
    func image(_ image: CGImage, in rect: CGRect, alpha: Double, in context: CGContext) {
        guard alpha > 0.004 else { return }
        context.saveGState()
        context.setAlpha(alpha)
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    /// A shape as soft light (or soft dark) only: the shape is drawn far outside the canvas and its blurred shadow
    /// cast back where it stands. Shadow offsets and blur are in device pixels, whatever the transform.
    func glow(_ path: CGPath, blur: CGFloat, colour: CGColor, in context: CGContext) {
        guard colour.alpha > 0.002 else { return }
        let shift: CGFloat = 4096
        context.saveGState()
        context.setShadow(offset: CGSize(width: shift * scale, height: 0), blur: blur * scale, color: colour)
        context.translateBy(x: -shift, y: 0)
        context.addPath(path)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fillPath()
        context.restoreGState()
    }
}
