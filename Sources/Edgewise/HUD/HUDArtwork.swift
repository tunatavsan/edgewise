import AppKit
import EdgewiseCore
import ImageIO

/// Song covers, decoded off the main thread the moment a card's update arrives and kept by artwork, so the card can
/// come up with its cover in the same frame and a song seen again needs no decoding.
@MainActor final class HUDArtwork {
    /// Pixels on the cover's long side: 80 pt on a 2× screen, with room for 3×.
    nonisolated static let pixels = 240
    private static let kept = 12

    private var pictures: [String: HUDPicture] = [:]
    /// Most recently used last.
    private var order: [String] = []
    private var decoding: [String: Task<HUDPicture?, Never>] = [:]

    /// The decoded cover of `item`, when it is ready.
    func picture(for item: NowPlaying?) -> HUDPicture? {
        guard let item, let key = HUDPicture.key(for: item), let picture = pictures[key] else { return nil }
        touch(key)
        return picture
    }

    /// Decodes `item`'s cover off the main thread, once however often it is asked for; nil when it has none or it
    /// cannot be read.
    func decode(_ item: NowPlaying) async -> HUDPicture? {
        guard let key = HUDPicture.key(for: item), let data = item.artwork else { return nil }
        if let picture = pictures[key] { return picture }
        let task =
            decoding[key]
            ?? Task.detached(priority: .userInitiated) { @Sendable () -> HUDPicture? in
                Self.decode(data, key: key)
            }
        decoding[key] = task
        let picture = await task.value
        decoding[key] = nil
        if let picture {
            pictures[key] = picture
            touch(key)
        }
        return picture
    }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > Self.kept { pictures[order.removeFirst()] = nil }
    }

    /// A thumbnail of the image in `data`, at most `pixels` on its long side, decoded now rather than when first
    /// drawn.
    nonisolated static func decode(_ data: Data, key: String) -> HUDPicture? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return HUDPicture(image: image, key: key)
    }
}
