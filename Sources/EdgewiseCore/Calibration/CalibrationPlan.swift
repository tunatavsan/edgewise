import Foundation

/// Which steps a calibration runs and what each asks for.
enum CalibrationPlan {
    static func steps(for settings: Settings) -> [CalibrationStep] {
        var steps: [CalibrationStep] = []
        if settings.edges.right != .off { steps.append(.rightEdge) }
        if settings.edges.left != .off { steps.append(.leftEdge) }
        if settings.bottom.taps { steps.append(.bottomTaps) }
        if settings.bottom.flicks { steps.append(.bottomFlicks) }
        if settings.top.mode != .off { steps.append(.topScrub) }
        if settings.corners.enabled { steps.append(.cornerTaps) }
        steps.append(.pointer)
        steps.append(.typing)
        return steps
    }

    static func targets(for step: CalibrationStep, settings: Settings) -> [CalibrationTarget] {
        func repeated(_ target: CalibrationTarget, _ count: Int) -> [CalibrationTarget] {
            Array(repeating: target, count: count)
        }
        switch step {
        case .rightEdge: return repeated(.edgeSlide(.right), 6)
        case .leftEdge: return repeated(.edgeSlide(.left), 6)
        case .bottomTaps:
            return repeated(.bottomTap(.left), 3) + repeated(.bottomTap(.middle), 3) + repeated(.bottomTap(.right), 3)
        case .bottomFlicks: return repeated(.bottomFlick(.right), 3) + repeated(.bottomFlick(.left), 3)
        case .topScrub: return repeated(.topScrub, 4)
        case .cornerTaps: return repeated(.cornerDoubleTap(.topLeft), 2) + repeated(.cornerDoubleTap(.topRight), 2)
        case .pointer, .typing: return []
        }
    }
}
