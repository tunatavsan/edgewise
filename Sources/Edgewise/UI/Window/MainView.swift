import EdgewiseCore
import Observation
import SwiftUI

/// The main window's pages, in sidebar order.
enum MainPage: String, CaseIterable, Identifiable, Sendable {
    case overview, gestures, edges, media, feedback, calibration, general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .gestures: "Gestures"
        case .edges: "Edges"
        case .media: "Media"
        case .feedback: "Feedback & HUD"
        case .calibration: "Calibration"
        case .general: "General"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "rectangle.and.hand.point.up.left.filled"
        case .gestures: "hand.tap.fill"
        case .edges: "slider.vertical.3"
        case .media: "play.fill"
        case .feedback: "waveform"
        case .calibration: "scope"
        case .general: "gearshape.fill"
        }
    }

    var tint: Color {
        switch self {
        case .overview: Color(light: NSColor(hex: 0x3F4654), dark: NSColor(hex: 0x5C6474))
        case .gestures: Palette.system
        case .edges: Palette.volume
        case .media: Palette.media
        case .feedback: Color(light: NSColor(hex: 0xE8590C), dark: NSColor(hex: 0xF76B1C))
        case .calibration: Palette.navigation
        case .general: Color(light: NSColor(hex: 0x8A8A90), dark: NSColor(hex: 0x76767C))
        }
    }

    /// Sidebar groups: what Edgewise does, how it feels, and Edgewise itself.
    static let groups: [[MainPage]] = [[.overview, .gestures], [.edges, .media, .feedback], [.calibration, .general]]
}

/// Which page is showing and which trackpad zone is selected, shared by every page so the Overview can open a zone
/// in Gestures.
@MainActor @Observable final class Navigator {
    var page: MainPage = .overview
    var zone: PadZone = .bottom(.middle)

    func show(_ zone: PadZone) {
        self.zone = zone
        page = .gestures
    }
}

/// The main window's content: a sidebar of pages and the page itself.
struct MainView: View {
    let state: AppState
    @Bindable var navigator: Navigator
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if isSnapshot {
            SnapshotChrome(navigator: navigator) { detail }
        } else {
            NavigationSplitView {
                List(selection: pageSelection) {
                    ForEach(Array(MainPage.groups.enumerated()), id: \.offset) { _, group in
                        Section {
                            ForEach(group) { page in
                                Label {
                                    Text(page.title)
                                } icon: {
                                    IconTile(symbol: page.symbol, tint: page.tint, size: 20)
                                }
                                .tag(page)
                            }
                        }
                    }
                }
                .navigationSplitViewColumnWidth(min: 190, ideal: Design.Metrics.sidebarWidth, max: 260)
            } detail: {
                detail
            }
            .toolbar(removing: .sidebarToggle)
            .navigationTitle(navigator.page.title)
        }
    }

    private var pageSelection: Binding<MainPage?> {
        Binding(get: { navigator.page }, set: { if let page = $0 { navigator.page = page } })
    }

    @ViewBuilder private var detail: some View {
        Group {
            switch navigator.page {
            case .overview: OverviewPage(state: state, navigator: navigator)
            case .gestures: GesturesPage(state: state, navigator: navigator)
            case .edges: EdgesPage(state: state)
            case .media: MediaPage(state: state, navigator: navigator)
            case .feedback: FeedbackPage(state: state)
            case .calibration: CalibrationPage(state: state)
            case .general: GeneralPage(state: state)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.window)
    }
}

/// The window's frame drawn by hand for an offscreen snapshot, where the floating glass sidebar cannot be captured.
/// It mirrors the live sidebar: the same pages, groups, icons and selection.
private struct SnapshotChrome<Detail: View>: View {
    let navigator: Navigator
    @ViewBuilder var detail: Detail

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: Design.Space.xxs) {
                HStack(spacing: 8) {
                    ForEach([NSColor(hex: 0xFF5F57), NSColor(hex: 0xFEBC2E), NSColor(hex: 0x28C840)], id: \.self) {
                        Circle().fill(Color(nsColor: $0)).frame(width: 12, height: 12)
                    }
                }
                .padding(.leading, Design.Space.s)
                .padding(.top, Design.Space.s)
                .padding(.bottom, Design.Space.l + 6)
                ForEach(Array(MainPage.groups.enumerated()), id: \.offset) { index, group in
                    if index > 0 { Spacer().frame(height: Design.Space.m) }
                    ForEach(group) { page in
                        HStack(spacing: Design.Space.s) {
                            IconTile(symbol: page.symbol, tint: page.tint, size: 20)
                            Text(page.title).font(.system(size: 13))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Design.Space.s)
                        .frame(height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: Design.Radius.control, style: .continuous)
                                .fill(page == navigator.page ? sidebarSelection : .clear))
                    }
                }
                Spacer()
            }
            .padding(Design.Space.s + 2)
            .frame(width: Design.Metrics.sidebarWidth)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(sidebarFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Palette.groupStroke, lineWidth: 1))
                    .shadow(color: .black.opacity(0.08), radius: 10, y: 2)
            )
            .padding(Design.Space.s)
            detail
        }
        .background(Palette.window)
    }

    private var sidebarFill: Color {
        Color(light: NSColor(hex: 0xF0F0F2), dark: NSColor(hex: 0x2A2A2D))
    }

    private var sidebarSelection: Color {
        Color(light: NSColor(white: 0, alpha: 0.08), dark: NSColor(white: 1, alpha: 0.1))
    }
}
