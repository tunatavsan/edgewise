import AppKit
import EdgewiseCore
import SwiftUI

/// What is playing: the cover, the title and artist, the app that plays it and how far along it is.
struct NowPlayingCard: View {
    enum Style { case panel, page }

    let item: NowPlaying?
    let style: Style

    var body: some View {
        if let item {
            HStack(alignment: .center, spacing: Design.Space.m) {
                Artwork(item: item, size: artworkSize)
                VStack(alignment: .leading, spacing: style == .page ? 3 : 2) {
                    Text(item.title.isEmpty ? "Untitled" : item.title)
                        .font(style == .page ? .system(size: 15, weight: .semibold) : .system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if !subtitle(item).isEmpty {
                        Text(subtitle(item))
                            .font(style == .page ? Design.Typeface.rowTitle : Design.Typeface.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    PlayerLabel(item: item)
                        .padding(.top, style == .page ? 2 : 0)
                    if style == .page { Progress(item: item).padding(.top, Design.Space.xs) }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: Design.Space.m) {
                RoundedRectangle(cornerRadius: artworkSize * 0.18, style: .continuous)
                    .fill(Palette.track)
                    .overlay(Image(systemName: "music.note").font(.system(size: artworkSize * 0.36)).foregroundStyle(.tertiary))
                    .frame(width: artworkSize, height: artworkSize)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nothing is playing").font(.system(size: 13, weight: .semibold))
                    Text("Start something in any app; Edgewise follows whatever plays.")
                        .font(Design.Typeface.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var artworkSize: CGFloat { style == .page ? 76 : 52 }

    private func subtitle(_ item: NowPlaying) -> String {
        [item.artist, style == .page ? item.album : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// The app that plays, with its icon.
private struct PlayerLabel: View {
    let item: NowPlaying

    var body: some View {
        if let bundleID = item.bundleID {
            HStack(spacing: 5) {
                if let icon = AppLookup.icon(for: bundleID) {
                    Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                }
                Text(AppLookup.name(for: bundleID) ?? "Unknown app")
                    .font(Design.Typeface.caption)
                    .foregroundStyle(.secondary)
                if item.isAdvertisement { Badge(text: "AD") }
                if !item.isPlaying { Badge(text: "PAUSED") }
            }
        }
    }
}

/// Elapsed and remaining time on a thin line, ticking once a second while it plays.
private struct Progress: View {
    let item: NowPlaying

    var body: some View {
        if let duration = item.duration, duration > 0 {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let position = item.position(at: context.date) ?? 0
                VStack(spacing: 3) {
                    LevelBar(value: position / duration, tint: .primary.opacity(0.55), height: 4)
                    HStack {
                        Text(Format.clock(position))
                        Spacer()
                        Text("-" + Format.clock(duration - position))
                    }
                    .font(Design.Typeface.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: 360)
        }
    }
}

/// The cover, decoded once per picture.
struct Artwork: View {
    let item: NowPlaying
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
        Group {
            if let image = ArtworkCache.image(for: item) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(
                    colors: [Palette.media.opacity(0.7), Palette.system.opacity(0.7)], startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay(Image(systemName: "music.note").font(.system(size: size * 0.36)).foregroundStyle(.white))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }
}

@MainActor enum ArtworkCache {
    private static var images: [String: NSImage] = [:]
    private static var order: [String] = []

    static func image(for item: NowPlaying) -> NSImage? {
        guard let data = item.artwork else { return nil }
        let key = item.artworkID ?? "\(data.count)-\(data.hashValue)"
        if let image = images[key] { return image }
        guard let image = NSImage(data: data) else { return nil }
        images[key] = image
        order.append(key)
        if order.count > 8 { images[order.removeFirst()] = nil }
        return image
    }
}
