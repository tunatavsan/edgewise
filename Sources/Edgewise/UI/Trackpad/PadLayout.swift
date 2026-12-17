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
        case .bottom(let zone): zone.trigger.title
        case .flick: "Flick along the bottom"
        case .top: "Top edge"
        case .corner(let corner): corner.trigger.title
        }
    }
}

/// A boundary the user can drag on the drawing.
enum PadHandle: Hashable, Sendable, CaseIterable {
    case stripHeight, flickZone, topBand, middleLeft, middleRight, cornerLeft, cornerRight
}

/// Where every zone lies, worked out from the settings. Normalised like the touch data: 0...1 across, 0 at the bottom
/// edge and 1 at the top. Zones never overlap: the side edge bands run between the flick zone and the top strip,
/// which is the part of the edge only a slide uses.
struct PadLayout: Equatable {
    let surface: Surface
    let rects: [PadZone: CGRect]
    /// The plain middle of the pad: pointer and clicks as usual.
    let pointerArea: CGRect
    let handles: [PadHandle: CGPoint]

    init(settings: Settings, surface: Surface) {
        self.surface = surface
        let bottom = settings.bottom
        let strip = bottom.stripHeight
        let flick = max(bottom.flickZone, strip)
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
        rects[.flick] = CGRect(x: 0, y: strip, width: 1, height: flick - strip)
        rects[.top] = CGRect(x: cornerWidth, y: 1 - topBand, width: 1 - 2 * cornerWidth, height: topBand)
        rects[.corner(.topLeft)] = CGRect(x: 0, y: 1 - cornerHeight, width: cornerWidth, height: cornerHeight)
        rects[.corner(.topRight)] = CGRect(
            x: 1 - cornerWidth, y: 1 - cornerHeight, width: cornerWidth, height: cornerHeight)
        rects[.edge(.left)] = CGRect(x: 0, y: flick, width: band, height: max(0, edgeTop - flick))
        rects[.edge(.right)] = CGRect(x: 1 - band, y: flick, width: band, height: max(0, edgeTop - flick))
        self.rects = rects
        pointerArea = CGRect(x: band, y: flick, width: 1 - 2 * band, height: max(0, 1 - topBand - flick))
        handles = [
            .stripHeight: CGPoint(x: 0.5, y: strip),
            .flickZone: CGPoint(x: 0.5, y: flick),
            .topBand: CGPoint(x: 0.5, y: 1 - topBand),
            .middleLeft: CGPoint(x: side, y: strip / 2),
            .middleRight: CGPoint(x: 1 - side, y: strip / 2),
            .cornerLeft: CGPoint(x: cornerWidth, y: 1 - cornerHeight),
            .cornerRight: CGPoint(x: 1 - cornerWidth, y: 1 - cornerHeight),
        ]
    }

    /// The zone under a normalised point, if any.
    func zone(at point: CGPoint) -> PadZone? {
        PadZone.all.first { rects[$0]?.contains(point) == true }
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

    // MARK: - Dragging boundaries

    /// The smallest gap kept between two boundaries, as a share of the pad height, so no zone collapses.
    static let minimumGap = 0.05
    /// Room the side edges keep between the flick zone and the top strip.
    static let minimumEdgeRun = 0.15
    /// Boundaries land on half millimetres, so the labels read cleanly.
    static let snapMillimetres = 0.5

    /// `settings` with `handle` moved to `point` (normalised), clamped to the setting's range and to its neighbours.
    static func moving(_ handle: PadHandle, to point: CGPoint, in settings: Settings, surface: Surface) -> Settings {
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
            let value = snap(Double(point.y), height)
            settings.bottom.stripHeight = clamp(
                value, BottomSettings.stripHeightRange, upper: settings.bottom.flickZone - minimumGap)
        case .flickZone:
            let value = snap(Double(point.y), height)
            settings.bottom.flickZone = clamp(
                value, BottomSettings.flickZoneRange, upper: 1 - settings.top.band - minimumEdgeRun,
                lower: settings.bottom.stripHeight + minimumGap)
        case .topBand:
            let value = snap(1 - Double(point.y), height)
            settings.top.band = clamp(
                value, TopSettings.bandRange, upper: 1 - settings.bottom.flickZone - minimumEdgeRun)
        case .middleLeft, .middleRight:
            let x = Double(point.x)
            let side = handle == .middleLeft ? x : 1 - x
            let middle = snap(1 - 2 * side, width)
            settings.bottom.middleWidth = clamp(middle, BottomSettings.middleWidthRange)
        case .cornerLeft, .cornerRight:
            let across = handle == .cornerLeft ? Double(point.x) : 1 - Double(point.x)
            let millimetres = (across * width + (1 - Double(point.y)) * height) / 2
            let snapped = (millimetres / snapMillimetres).rounded() * snapMillimetres
            settings.corners.sizeMillimetres = clamp(snapped, CornerSettings.sizeRange)
        }
        return settings
    }

    /// What a handle measures, in millimetres, for its label.
    static func millimetres(of handle: PadHandle, in settings: Settings, surface: Surface) -> Double {
        switch handle {
        case .stripHeight: settings.bottom.stripHeight * surface.heightMillimetres
        case .flickZone: settings.bottom.flickZone * surface.heightMillimetres
        case .topBand: settings.top.band * surface.heightMillimetres
        case .middleLeft, .middleRight: settings.bottom.middleWidth * surface.widthMillimetres
        case .cornerLeft, .cornerRight: settings.corners.sizeMillimetres
        }
    }

    static func label(of handle: PadHandle) -> String {
        switch handle {
        case .stripHeight: "Tap strip"
        case .flickZone: "Flick zone"
        case .topBand: "Top strip"
        case .middleLeft, .middleRight: "Middle"
        case .cornerLeft, .cornerRight: "Corner"
        }
    }
}
