import AppKit
import KenarCore
import SwiftUI

// MARK: - Surfaces

/// A bare AppKit glass view: the same material as the system's floating sidebar. It is used for the sidebar and
/// the content pane because a large SwiftUI `.glassEffect` reads far too transparent.
struct GlassSurface: View {
    var radius: CGFloat = Theme.Radius.pane
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color(nsColor: .windowBackgroundColor))
        } else {
            GlassSurfaceRepresentable(radius: radius)
        }
    }
}

private struct GlassSurfaceRepresentable: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .regular
        view.cornerRadius = radius
        view.adoptSidebarGlass()
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        view.cornerRadius = radius
    }
}

/// A group of settings rows on a translucent plate. Not glass: glass on the glass pane only adds haze.
struct Plate<Content: View>: View {
    var radius: CGFloat = Theme.Radius.plate
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.primary.opacity(0.10), lineWidth: 0.5))
    }

    private var fill: AnyShapeStyle {
        reduceTransparency ? AnyShapeStyle(Color(nsColor: .controlBackgroundColor)) : AnyShapeStyle(.primary.opacity(0.06))
    }
}

/// A hairline between plate rows, inset like the row content.
struct PlateDivider: View {
    var body: some View {
        Rectangle().fill(.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 16)
    }
}

/// One plate row: a title (and optional caption) on the left, a control or value on the right.
struct PlateRow<Trailing: View>: View {
    let title: String
    var caption: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typo.row)
                if let caption {
                    Text(caption).font(Typo.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }
}

/// A section label above a plate.
struct SectionHeader: View {
    let text: String
    var body: some View {
        Text(text).font(Typo.section).foregroundStyle(.secondary).padding(.leading, 4).padding(.top, 4)
    }
}

/// A caption under a plate.
struct SectionFooter: View {
    let text: String
    var body: some View {
        Text(text).font(Typo.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Page container

/// Every page: the same header row (title and an optional trailing control) pinned at the top, an optional pinned
/// area under it, and a scrolling body. The page owns its own entrance transition.
struct PageContainer<Trailing: View, Pinned: View, Content: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var pinned: Pinned
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(title).font(Typo.title).tracking(-0.3)
                Spacer(minLength: 12)
                trailing
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .frame(height: 64, alignment: .top)

            pinned
                .padding(.horizontal, 24)
                .padding(.bottom, 8)

            ScrollView {
                content
                    .frame(maxWidth: 608, alignment: .topLeading)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(
            reduceMotion
                ? .opacity
                : .asymmetric(insertion: .opacity.combined(with: .offset(y: 6)), removal: .identity))
    }
}

extension PageContainer where Trailing == EmptyView, Pinned == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, pinned: { EmptyView() }, content: content)
    }
}

extension PageContainer where Pinned == EmptyView {
    init(title: String, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: trailing, pinned: { EmptyView() }, content: content)
    }
}

extension PageContainer where Trailing == EmptyView {
    init(title: String, @ViewBuilder pinned: () -> Pinned, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, pinned: pinned, content: content)
    }
}

// MARK: - Banner and chips

struct Banner: View {
    let symbol: String
    let tint: Color
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(tint)
            Text(text).font(Typo.row).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.glass)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kenarGlass(.regular.tint(tint.opacity(0.22)), in: RoundedRectangle(cornerRadius: Theme.Radius.plate, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct StatusChip: View {
    enum State { case ok, neutral, warning }

    let symbol: String
    let text: String
    var state: State = .neutral

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(text).font(Typo.caption).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .kenarGlass(.regular, in: Capsule())
        .accessibilityElement(children: .combine)
    }

    private var dot: Color {
        switch state {
        case .ok: .green
        case .neutral: .secondary.opacity(0.6)
        case .warning: .orange
        }
    }
}

// MARK: - Sliders

/// A labelled slider on a plate: the title and value on one line, a native slider with a few meaningful ticks under
/// it, and a soft haptic when a step boundary is crossed.
struct SteppedSliderRow: View {
    let title: String
    var caption: String?
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// Distance between the visible ticks; keep the total at 20 or fewer.
    let tickEvery: Double
    let format: (Double) -> String
    @State private var lastStop = Int.min

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(Typo.row)
                Spacer()
                Text(format(value))
                    .font(Typo.value)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: value))
                    .animation(Motion.live, value: value)
            }
            Slider(value: $value, in: range, step: step) {
                Text(title)
            } tick: { stop in
                let offset = (stop - range.lowerBound) / tickEvery
                return abs(offset - offset.rounded()) < 0.01 ? SliderTick(stop) : nil
            }
            .labelsHidden()
            if let caption {
                Text(caption).font(Typo.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .onChange(of: value) { _, latest in
            let stop = Int(((latest - range.lowerBound) / tickEvery).rounded())
            guard stop != lastStop else { return }
            if lastStop != Int.min {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            lastStop = stop
        }
        .onAppear { lastStop = Int(((value - range.lowerBound) / tickEvery).rounded()) }
        .accessibilityElement(children: .combine)
        .accessibilityValue(format(value))
    }
}

extension NSGlassEffectView {
    /// Gives the glass the system sidebar's look. These are private keys: used only when the view answers the
    /// setters, and silently skipped on a macOS that no longer has them.
    func adoptSidebarGlass() {
        guard responds(to: NSSelectorFromString("set_variant:")) else { return }
        setValue(16, forKey: "_variant")
        if responds(to: NSSelectorFromString("set_adaptiveAppearance:")) {
            setValue(1, forKey: "_adaptiveAppearance")
        }
    }
}

/// Snapshots render off screen, where the system glass draws as a flat white sheet; they switch to a flat fill so
/// the layout can be judged. Never set in the app.
enum SnapshotMode {
    nonisolated(unsafe) static var flatGlass = false
    /// 1 starts the calibration on its first step, 2 shows a result computed from no touches.
    nonisolated(unsafe) static var calibrationPreview = 0
}

extension View {
    /// `glassEffect` with the snapshot fallback.
    @ViewBuilder func kenarGlass<S: Shape>(_ glass: Glass = .regular, in shape: S) -> some View {
        if SnapshotMode.flatGlass {
            background(.primary.opacity(0.10), in: shape)
        } else {
            glassEffect(glass, in: shape)
        }
    }
}
