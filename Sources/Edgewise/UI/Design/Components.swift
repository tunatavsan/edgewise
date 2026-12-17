import AppKit
import EdgewiseCore
import SwiftUI

// The building blocks every page uses. Controls stay native (switches, sliders, pop-up buttons); these only arrange
// them and draw the few things AppKit has no control for (level bars, option cards, status labels).

// MARK: - Page

/// A scrolling page in the main window: a title, a line under it, then its groups.
struct SettingsPage<Trailing: View, Content: View>: View {
    let title: String
    let subtitle: String
    var maxWidth: CGFloat = Design.Metrics.pageMaxWidth
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.Space.xl) {
                PageHeader(title: title, subtitle: subtitle) { trailing }
                content
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .padding(.horizontal, Design.Space.xxl)
            .padding(.top, Design.Space.xxl + Design.Space.s)
            .padding(.bottom, Design.Space.xxl)
            // Leading, not centred: the title stays put when switching between narrow and wide pages.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
    }
}

extension SettingsPage where Trailing == EmptyView {
    init(title: String, subtitle: String, maxWidth: CGFloat = Design.Metrics.pageMaxWidth,
         @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, maxWidth: maxWidth, trailing: { EmptyView() }, content: content)
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.Space.l) {
            VStack(alignment: .leading, spacing: Design.Space.xs + 1) {
                Text(title).font(Design.Typeface.pageTitle)
                Text(subtitle)
                    .font(Design.Typeface.pageSubtitle)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}

// MARK: - Groups and rows

/// A titled group of rows with hairlines between them, like a grouped form.
struct SettingsGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Design.Space.s) {
            if let title {
                Text(title)
                    .font(Design.Typeface.groupTitle)
                    .padding(.leading, Design.Space.xs)
            }
            Group(subviews: content) { rows in
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Rectangle().fill(Palette.separator).frame(height: 1)
                                .padding(.horizontal, Design.Space.m)
                        }
                        row
                    }
                }
            }
            .groupSurface()
            if let footer {
                Text(footer)
                    .font(Design.Typeface.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Design.Space.xs)
            }
        }
    }
}

/// One setting: its name (and a line of explanation) on the left, its control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: Design.Space.l) {
            VStack(alignment: .leading, spacing: Design.Space.xxs) {
                Text(title).font(Design.Typeface.rowTitle)
                if let detail {
                    Text(detail)
                        .font(Design.Typeface.rowDetail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, Design.Space.m)
        .padding(.vertical, detail == nil ? 9 : Design.Space.m - 2)
        .frame(minHeight: 40)
    }
}

/// A row that only holds free content (an illustration, a list of cards), padded like the others.
struct GroupContent<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(Design.Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A slider with its value written beside it, so the setting reads without dragging.
struct ValueSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var width: CGFloat = 200
    let format: (Double) -> String

    var body: some View {
        HStack(spacing: Design.Space.s) {
            Group {
                if let step {
                    Slider(value: $value, in: range, step: step)
                } else {
                    Slider(value: $value, in: range)
                }
            }
            .controlSize(.small)
            .frame(width: width)
            Text(format(value))
                .font(Design.Typeface.readout)
                .foregroundStyle(.secondary)
                .frame(minWidth: 58, alignment: .trailing)
        }
    }
}

// MARK: - Status

enum StatusKind {
    case good, caution, problem, idle

    var tint: Color {
        switch self {
        case .good: Palette.positive
        case .caution: Palette.caution
        case .problem: Palette.critical
        case .idle: Palette.neutral
        }
    }

    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .caution: "exclamationmark.triangle.fill"
        case .problem: "xmark.octagon.fill"
        case .idle: "pause.circle.fill"
        }
    }
}

/// A coloured symbol and a word: "Working", "Not granted".
struct StatusLabel: View {
    let kind: StatusKind
    let text: String

    var body: some View {
        Label {
            Text(text).foregroundStyle(.secondary)
        } icon: {
            Image(systemName: kind.symbol).foregroundStyle(kind.tint)
        }
        .font(Design.Typeface.rowTitle)
        .labelStyle(TightLabelStyle())
    }
}

struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Design.Space.xs + 1) {
            configuration.icon
            configuration.title
        }
    }
}

/// A small pill: "ON", "XDR", "2×".
struct Badge: View {
    let text: String
    var tint: Color = Palette.neutral

    var body: some View {
        Text(text)
            .font(Design.Typeface.badge)
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(tint.opacity(0.14)))
    }
}

/// A problem worth acting on, with the actions that fix it.
struct Banner<Actions: View>: View {
    var kind: StatusKind = .caution
    let title: String
    let message: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: Design.Space.m) {
            Image(systemName: kind.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(kind.tint)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: Design.Space.xxs) {
                Text(title).font(Design.Typeface.groupTitle)
                if let message {
                    Text(message)
                        .font(Design.Typeface.rowDetail)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(Design.Space.m)
        .background(
            RoundedRectangle(cornerRadius: Design.Radius.group, style: .continuous).fill(kind.tint.opacity(0.1)))
        .overlay(
            RoundedRectangle(cornerRadius: Design.Radius.group, style: .continuous)
                .strokeBorder(kind.tint.opacity(0.28), lineWidth: 1))
    }
}

// MARK: - Levels

/// A level as a capsule: filled to `value`, with the headphone cap marked and the XDR boost glowing past the end.
struct LevelBar: View {
    let value: Double?
    let tint: Color
    var cap: Double?
    var boosted = false
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fill = min(max(value ?? 0, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.track)
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(height, width * fill))
                    .opacity(value == nil ? 0 : 1)
                    .shadow(color: boosted ? tint.opacity(0.7) : .clear, radius: boosted ? 5 : 0)
                if let cap, cap > 0, cap < 1 {
                    Capsule()
                        .fill(Color.primary.opacity(0.35))
                        .frame(width: 2, height: height + 4)
                        .offset(x: width * cap - 1)
                }
            }
            .animation(Motion.level, value: fill)
        }
        .frame(height: height)
    }
}

// MARK: - Icons

/// A white glyph on a coloured rounded square, the way macOS sidebars mark their pages.
struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.88), tint], startPoint: .top, endPoint: .bottom))
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            )
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(.white)
            )
            .frame(width: size, height: size)
    }
}

/// A round glyph in a soft tint: the log's and the menu's markers.
struct SymbolDisc: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 26
    var dimmed = false

    var body: some View {
        Circle()
            .fill(tint.opacity(dimmed ? 0.08 : 0.15))
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(dimmed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(tint))
            )
            .frame(width: size, height: size)
    }
}

// MARK: - Option cards

/// A choice shown as a picture: the HUD position, the glass look.
struct OptionCard<Art: View>: View {
    let title: String
    var subtitle: String?
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var art: Art
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Design.Space.s) {
                art
                    .frame(maxWidth: .infinity)
                    .frame(height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: Design.Space.xs) {
                        Text(title).font(Design.Typeface.captionStrong)
                        Spacer(minLength: 0)
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 13))
                            .foregroundStyle(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
                    }
                    if let subtitle {
                        Text(subtitle)
                            .font(Design.Typeface.rowDetail)
                            .foregroundStyle(.secondary)
                            .lineLimit(2, reservesSpace: true)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, Design.Space.xxs)
            }
            .padding(Design.Space.s)
            .background(
                RoundedRectangle(cornerRadius: Design.Radius.group, style: .continuous)
                    .fill(hovering && !isSelected ? Palette.hover : .clear))
            .overlay(
                RoundedRectangle(cornerRadius: Design.Radius.group, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Palette.groupStroke, lineWidth: isSelected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: Design.Radius.group, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Buttons

/// A full-width menu-like row (the panel's "Open Edgewise…", "Quit"): highlights under the pointer like a menu item.
struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MenuRow(configuration: configuration)
    }

    private struct MenuRow: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, Design.Space.s + 2)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                        .fill(hovering || configuration.isPressed ? Palette.hover : .clear))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Glass for a floating button, with a bordered stand-in offscreen.
struct AdaptiveGlassButton: ViewModifier {
    var prominent = false
    @Environment(\.isSnapshot) private var isSnapshot

    func body(content: Content) -> some View {
        if isSnapshot {
            if prominent { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
        } else {
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        }
    }
}

extension View {
    func glassButton(prominent: Bool = false) -> some View { modifier(AdaptiveGlassButton(prominent: prominent)) }
}

// MARK: - Formatting

enum Format {
    static func millimetres(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " mm"
    }

    static func percent(_ value: Double) -> String {
        Int((value * 100).rounded()).formatted() + " %"
    }

    static func milliseconds(_ value: Double) -> String {
        Int(value.rounded()).formatted() + " ms"
    }

    static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1))) + " s"
    }

    static func nits(_ value: Double) -> String {
        Int(value.rounded()).formatted() + " nits"
    }

    /// "now", "12 s ago", "4 min ago", then the time of day.
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 5 { return "now" }
        if seconds < 60 { return "\(Int(seconds)) s ago" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// 3:07, 1:02:45.
    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600, minutes = (total % 3600) / 60, rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
