import AppKit
import EdgewiseCore
import SwiftUI

/// The graphite ground every mode stands on: a lit sweep behind the object, falling off to the edges, like a product
/// on a studio backdrop.
struct StudioBackground: View, Animatable {
    /// Where the light falls, in unit coordinates of the view. It follows the trackpad when the inspector moves it.
    var focus = UnitPoint(x: 0.5, y: 0.45)

    nonisolated var animatableData: UnitPoint.AnimatableData {
        get { focus.animatableData }
        set { focus.animatableData = newValue }
    }

    var body: some View {
        GeometryReader { proxy in
            Ground.canvas
                .overlay(
                    RadialGradient(
                        colors: [Ground.spotlight, Ground.spotlight.opacity(0)], center: focus, startRadius: 0,
                        endRadius: max(proxy.size.width, proxy.size.height) * 0.62))
        }
        .ignoresSafeArea()
    }
}

/// A square badge with a zone's or an action's glyph in its hue.
struct GlyphBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 36
    var appIcon: NSImage?

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(tint.opacity(0.16))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(tint.opacity(0.28), lineWidth: 0.5)
            )
            .overlay {
                if let appIcon {
                    Image(nsImage: appIcon).resizable().interpolation(.high).padding(size * 0.1)
                } else {
                    // A new glyph replaces the old one in place rather than cutting to it.
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.44, weight: .semibold))
                        .foregroundStyle(tint)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A large choice: a glyph over a word or two. Used for actions and for an edge's or the top's function.
struct ChoiceTile: View {
    let symbol: String
    let title: String
    let tint: Color
    let selected: Bool
    var appIcon: NSImage?
    var height: CGFloat = 70
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if let appIcon {
                        Image(nsImage: appIcon).resizable().interpolation(.high).frame(width: 24, height: 24)
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(tint)
                            .frame(height: 22)
                    }
                }
                Text(title)
                    .font(Theme.Typeface.tile)
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .fill(selected ? tint.opacity(0.16) : (hovering ? Ground.raisedHover : Ground.raised))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .strokeBorder(selected ? tint : Ground.hairline, lineWidth: selected ? 1.5 : 0.5)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white, tint)
                        .padding(5)
                        .transition(.pop(reduceMotion: reduceMotion))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.select.animation(reduceMotion: reduceMotion), value: selected)
        .animation(Motion.hover.animation(reduceMotion: reduceMotion), value: hovering)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A label and a value over a slider, the value in tabular digits.
struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    let format: (Double) -> String
    var onEditingChanged: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Theme.Typeface.body)
                Spacer(minLength: Theme.Space.one)
                Text(format(value))
                    .font(Theme.Typeface.readout)
                    .foregroundStyle(.secondary)
                    .contentTransition(.digits(reduceMotion: reduceMotion))
            }
            // Stepped by rounding rather than with `step:`, which would draw a tick mark for every step.
            Slider(value: Binding(get: { value }, set: { value = Self.snap($0, to: step, in: range) }), in: range,
                onEditingChanged: onEditingChanged)
            .labelsHidden()
            .controlSize(.small)
            .accessibilityLabel(title)
            .accessibilityValue(format(value))
        }
    }

    static func snap(_ value: Double, to step: Double?, in range: ClosedRange<Double>) -> Double {
        guard let step, step > 0 else { return value }
        let snapped = range.lowerBound + ((value - range.lowerBound) / step).rounded() * step
        return min(max(snapped, range.lowerBound), range.upperBound)
    }
}

/// A title, an optional line under it, and a switch.
struct SwitchRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: Theme.Space.two) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.Typeface.body)
                if let detail {
                    Text(detail).font(Theme.Typeface.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A group's name inside a panel: small, plain, sentence case.
struct GroupLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.Typeface.captionStrong)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A dot and a word for a status.
struct StatusText: View {
    enum Kind { case good, caution, problem }
    let kind: Kind
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(colour)
            Text(text).foregroundStyle(.secondary)
        }
        .font(Theme.Typeface.body)
    }

    private var symbol: String {
        switch kind {
        case .good: "checkmark.circle.fill"
        case .caution: "exclamationmark.circle.fill"
        case .problem: "xmark.circle.fill"
        }
    }

    private var colour: Color {
        switch kind {
        case .good: Signal.positive
        case .caution: Signal.caution
        case .problem: Signal.critical
        }
    }
}

/// The app's icon. Inside the app bundle it is the system's rendering of `Resources/Edgewise.icon`; a bare build
/// (snapshots, `swift run`) has no bundle and reads the 512-pixel render in `docs/icon/`. Nil when neither exists.
@MainActor enum AppIcon {
    static var image: NSImage? {
        if Bundle.main.bundleURL.pathExtension == "app" { return NSApp.applicationIconImage }
        return render
    }

    private static let render: NSImage? = NSImage(
        contentsOf: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("docs/icon/edgewise.png"))
}

/// The icon at a size, or a quiet stand-in of the same footprint when there is none.
struct AppIconView: View {
    var size: CGFloat = 64

    var body: some View {
        Group {
            if let image = AppIcon.image {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .fill(Ground.raised)
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                            .strokeBorder(Ground.hairline, lineWidth: 0.5))
                    .padding(size * 0.1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

enum AboutInfo {
    /// "Version 2.0 (200)", or what a build without an app bundle is.
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        switch (short, build) {
        case (let short?, let build?): return "Version \(short) (\(build))"
        case (let short?, nil): return "Version \(short)"
        default: return "Development build"
        }
    }

    static let repository = URL(string: "https://github.com/tunatavsan/edgewise")!
    static let licence = URL(string: "https://opensource.org/license/mit")!
}
