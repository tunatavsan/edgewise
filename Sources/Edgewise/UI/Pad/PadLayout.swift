import CoreGraphics
import EdgewiseCore

/// A region of the trackpad that does something.
enum PadZone: Hashable, Sendable, Identifiable {
    case edge(Edge)
    case bottom(BottomZone)
    case flick
    case top
    case corner(Corner)

    static let all: [PadZone] = [
        .edge(.left), .edge(.right), .bottom(.left), .bottom(.middle), .bottom(.right), .flick, .top,
        .corner(.topLeft), .corner(.topRight),
    ]

    var id: String {
        switch self {
        case .edge(let edge): "edge.\(edge.rawValue)"
        case .bottom(let zone): "bottom.\(zone.rawValue)"
        case .flick: "flick"
        case .top: "top"
        case .corner(let corner): "corner.\(corner.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .edge(let edge): edge.title
        case .bottom(let zone): zone.title
        case .flick: "Bottom flick"
        case .top: "Top edge"
        case .corner(let corner): corner.title
        }
    }

    /// The gesture the zone answers, in a few words.
    var gesture: String {
        switch self {
        case .edge: "Slide up or down along the edge"
        case .bottom: "Tap once in the bottom strip"
        case .flick: "Flick sideways in the bottom strip"
        case .top: "Rest a finger until it ticks, then slide"
        case .corner: "Double-tap the corner"
        }
    }

    /// The boundaries a user can drag for this zone, outermost first.
    var handles: [PadHandle] {
        switch self {
        case .edge(let edge): [edge == .left ? .edgeLeft : .edgeRight]
        case .bottom(.left): [.stripHeight, .middleLeft]
        case .bottom(.right): [.stripHeight, .middleRight]
        case .bottom(.middle): [.stripHeight, .middleLeft, .middleRight]
        case .flick: [.stripHeight]
        case .top: [.topBand]
        case .corner(let corner): [corner == .topLeft ? .cornerLeft : .cornerRight]
        }
    }
}

/// A boundary the user can drag on the trackpad.
enum PadHandle: Hashable, Sendable, CaseIterable {
    case stripHeight, topBand, middleLeft, middleRight, cornerLeft, cornerRight, edgeLeft, edgeRight

    /// Drags up and down (false: sideways). Corners move along their diagonal and report as vertical.
    var isVertical: Bool {
        switch self {
        case .middleLeft, .middleRight, .edgeLeft, .edgeRight: false
        default: true
        }
    }
}

/// Where every zone lies, worked out from the settings. Normalised like the touch data: 0...1 across, 0 at the bottom
/// edge and 1 at the top.
///
/// The bottom strip is one place with two gestures: a tap acts by the third it lands in, a sideways flick anywhere in
/// it acts by its direction (a tap moves at most 2 mm, a flick 9 mm or more). So the glass has no zone of the flick's
/// own: `rects` holds the places a touch can land, and the flick reaches over the whole strip. The side edge bands run
/// from the strip's top to the top strip, the part of the edge only a slide uses.
struct PadLayout: Equatable {
    let surface: Surface
    /// The places a touch can land; never overlapping. The flick has none of its own.
    let rects: [PadZone: CGRect]
    let handles: [PadHandle: CGPoint]
    /// Where the flick is drawn and pointed at: the strip's two ends, `flickEndMillimetres` wide.
    let flickEnds: [SwipeDirection: CGRect]

    init(settings: EdgewiseSettings, surface: Surface) {
        self.surface = surface
        let bottom = settings.bottom
        let strip = bottom.stripHeight
        let side = (1 - bottom.middleWidth) / 2
        let cornerWidth = settings.corners.sizeMillimetres / surface.widthMillimetres
        let cornerHeight = settings.corners.sizeMillimetres / surface.heightMillimetres
        let topBand = settings.top.band
        let band = settings.thresholds.band
        let edgeTop = 1 - max(topBand, cornerHeight)

        var rects: [PadZone: CGRect] = [:]
        rects[.bottom(.left)] = CGRect(x: 0, y: 0, width: side, height: strip)
        rects[.bottom(.middle)] = CGRect(x: side, y: 0, width: 1 - 2 * side, height: strip)
        rects[.bottom(.right)] = CGRect(x: 1 - side, y: 0, width: side, height: strip)
        rects[.top] = CGRect(x: cornerWidth, y: 1 - topBand, width: 1 - 2 * cornerWidth, height: topBand)
        rects[.corner(.topLeft)] = CGRect(x: 0, y: 1 - cornerHeight, width: cornerWidth, height: cornerHeight)
        rects[.corner(.topRight)] = CGRect(
            x: 1 - cornerWidth, y: 1 - cornerHeight, width: cornerWidth, height: cornerHeight)
        rects[.edge(.left)] = CGRect(x: 0, y: strip, width: band, height: max(0, edgeTop - strip))
        rects[.edge(.right)] = CGRect(x: 1 - band, y: strip, width: band, height: max(0, edgeTop - strip))
        self.rects = rects
        let end = min(side, Self.flickEndMillimetres / surface.widthMillimetres)
        flickEnds = [
            .left: CGRect(x: 0, y: 0, width: end, height: strip),
            .right: CGRect(x: 1 - end, y: 0, width: end, height: strip),
        ]
        let edgeMiddle = (strip + edgeTop) / 2
        handles = [
            .stripHeight: CGPoint(x: 0.5, y: strip),
            .topBand: CGPoint(x: 0.5, y: 1 - topBand),
            .middleLeft: CGPoint(x: side, y: strip / 2),
            .middleRight: CGPoint(x: 1 - side, y: strip / 2),
            .cornerLeft: CGPoint(x: cornerWidth, y: 1 - cornerHeight),
            .cornerRight: CGPoint(x: 1 - cornerWidth, y: 1 - cornerHeight),
            .edgeLeft: CGPoint(x: band, y: edgeMiddle),
            .edgeRight: CGPoint(x: 1 - band, y: edgeMiddle),
        ]
    }

    /// The whole bottom strip, where taps land and flicks start.
    var strip: CGRect {
        let height = rects[.bottom(.middle)]?.height ?? 0
        return CGRect(x: 0, y: 0, width: 1, height: height)
    }

    /// Where a zone answers: its own place, or for the flick the whole strip it shares with the taps.
    func reach(of zone: PadZone) -> CGRect? {
        zone == .flick ? strip : rects[zone]
    }

    /// The place a touch at a normalised point lands in, if any. Never the flick: a touch in the strip lands in a
    /// tap's third, and only its movement makes it a flick.
    func zone(at point: CGPoint) -> PadZone? {
        PadZone.all.first { rects[$0]?.contains(point) == true }
    }

    /// The zone the pointer is over in the window: as `zone(at:)`, except that the flick's marks at the strip's ends
    /// stand for the flick.
    func pointerZone(at point: CGPoint) -> PadZone? {
        if flickEnds.values.contains(where: { $0.contains(point) }) { return .flick }
        return zone(at: point)
    }

    /// The boundary lines between zones, normalised, without the pad's own outline: what is engraved on the glass.
    var engraving: [(CGPoint, CGPoint)] {
        var lines: [(CGPoint, CGPoint)] = []
        let epsilon = 0.0001
        for rect in rects.values where rect.width > 0 && rect.height > 0 {
            let corners = [
                (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY)),
                (CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)),
                (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY)),
                (CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)),
            ]
            for line in corners {
                let horizontal = abs(line.0.y - line.1.y) < epsilon
                let onOutline =
                    horizontal
                    ? (line.0.y < epsilon || line.0.y > 1 - epsilon)
                    : (line.0.x < epsilon || line.0.x > 1 - epsilon)
                if !onOutline { lines.append(line) }
            }
        }
        return lines
    }

    /// A normalised rectangle in a view of `size` whose y grows downwards.
    static func viewRect(_ rect: CGRect, in size: CGSize) -> CGRect {
        CGRect(
            x: rect.minX * size.width, y: (1 - rect.maxY) * size.height, width: rect.width * size.width,
            height: rect.height * size.height)
    }

    static func viewPoint(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x * size.width, y: (1 - point.y) * size.height)
    }

    /// The normalised point under a view point (y down).
    static func normalised(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: point.x / max(size.width, 1), y: 1 - point.y / max(size.height, 1))
    }

    // MARK: - Dragging boundaries

    /// Room the side edges keep between the bottom strip and the top strip.
    static let minimumEdgeRun = 0.15
    /// Boundaries land on half millimetres, so the readouts stay clean.
    static let snapMillimetres = 0.5
    /// The edge band's range, as the settings clamp it.
    static let edgeBandRange = 0.03...0.2
    /// How much of each end of the strip carries the flick's mark, millimetres: about a fingertip.
    static let flickEndMillimetres = 11.0

    /// `settings` with `handle` moved to `point` (normalised), clamped to the setting's range and to its neighbours.
    static func moving(_ handle: PadHandle, to point: CGPoint, in settings: EdgewiseSettings, surface: Surface)
        -> EdgewiseSettings
    {
        var settings = settings
        let height = surface.heightMillimetres, width = surface.widthMillimetres
        func snap(_ share: Double, _ length: Double) -> Double {
            (share * length / snapMillimetres).rounded() * snapMillimetres / length
        }
        func clamp(_ value: Double, _ range: ClosedRange<Double>, upper: Double = .infinity, lower: Double = -.infinity)
            -> Double
        {
            let high = min(range.upperBound, upper), low = max(range.lowerBound, min(lower, high))
            return min(max(value, low), high)
        }
        switch handle {
        case .stripHeight:
            settings.bottom.stripHeight = clamp(
                snap(Double(point.y), height), BottomSettings.stripHeightRange,
                upper: 1 - settings.top.band - minimumEdgeRun)
        case .topBand:
            settings.top.band = clamp(
                snap(1 - Double(point.y), height), TopSettings.bandRange,
                upper: 1 - settings.bottom.stripHeight - minimumEdgeRun)
        case .middleLeft, .middleRight:
            let x = Double(point.x)
            let side = handle == .middleLeft ? x : 1 - x
            settings.bottom.middleWidth = clamp(snap(1 - 2 * side, width), BottomSettings.middleWidthRange)
        case .cornerLeft, .cornerRight:
            let across = handle == .cornerLeft ? Double(point.x) : 1 - Double(point.x)
            let millimetres = (across * width + (1 - Double(point.y)) * height) / 2
            let snapped = (millimetres / snapMillimetres).rounded() * snapMillimetres
            settings.corners.sizeMillimetres = clamp(snapped, CornerSettings.sizeRange)
        case .edgeLeft, .edgeRight:
            let across = handle == .edgeLeft ? Double(point.x) : 1 - Double(point.x)
            settings.thresholds.band = clamp(snap(across, width), edgeBandRange)
        }
        return settings
    }

    /// What a handle measures, in millimetres.
    static func millimetres(of handle: PadHandle, in settings: EdgewiseSettings, surface: Surface) -> Double {
        switch handle {
        case .stripHeight: settings.bottom.stripHeight * surface.heightMillimetres
        case .topBand: settings.top.band * surface.heightMillimetres
        case .middleLeft, .middleRight: settings.bottom.middleWidth * surface.widthMillimetres
        case .cornerLeft, .cornerRight: settings.corners.sizeMillimetres
        case .edgeLeft, .edgeRight: settings.thresholds.band * surface.widthMillimetres
        }
    }

    /// The handle's measure in millimetres, set to `millimetres` (clamped as a drag would be).
    static func setting(_ handle: PadHandle, to millimetres: Double, in settings: EdgewiseSettings, surface: Surface)
        -> EdgewiseSettings
    {
        let height = surface.heightMillimetres, width = surface.widthMillimetres
        let point: CGPoint
        switch handle {
        case .stripHeight: point = CGPoint(x: 0.5, y: millimetres / height)
        case .topBand: point = CGPoint(x: 0.5, y: 1 - millimetres / height)
        case .middleLeft: point = CGPoint(x: (1 - millimetres / width) / 2, y: 0)
        case .middleRight: point = CGPoint(x: 1 - (1 - millimetres / width) / 2, y: 0)
        case .cornerLeft: point = CGPoint(x: millimetres / width, y: 1 - millimetres / height)
        case .cornerRight: point = CGPoint(x: 1 - millimetres / width, y: 1 - millimetres / height)
        case .edgeLeft: point = CGPoint(x: millimetres / width, y: 0.5)
        case .edgeRight: point = CGPoint(x: 1 - millimetres / width, y: 0.5)
        }
        return moving(handle, to: point, in: settings, surface: surface)
    }

    /// The range a handle's millimetres can take, for its slider.
    static func range(of handle: PadHandle, surface: Surface) -> ClosedRange<Double> {
        let height = surface.heightMillimetres, width = surface.widthMillimetres
        switch handle {
        case .stripHeight:
            return BottomSettings.stripHeightRange.lowerBound * height...BottomSettings.stripHeightRange.upperBound * height
        case .topBand: return TopSettings.bandRange.lowerBound * height...TopSettings.bandRange.upperBound * height
        case .middleLeft, .middleRight:
            return BottomSettings.middleWidthRange.lowerBound * width...BottomSettings.middleWidthRange.upperBound * width
        case .cornerLeft, .cornerRight: return CornerSettings.sizeRange
        case .edgeLeft, .edgeRight: return edgeBandRange.lowerBound * width...edgeBandRange.upperBound * width
        }
    }

    static func label(of handle: PadHandle) -> String {
        switch handle {
        case .stripHeight: "Strip height"
        case .topBand: "Strip height"
        case .middleLeft, .middleRight: "Middle width"
        case .cornerLeft, .cornerRight: "Corner size"
        case .edgeLeft, .edgeRight: "Edge width"
        }
    }
}
