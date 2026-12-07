//
//  NokoriPhotoThumbnail.swift
//  Nokori
//

import ImageIO
import SwiftUI

struct NokoriPhotoThumbnail: View {
    let fileURL: URL
    let maxPixelSize: CGFloat
    var showsPlaceholder = true

    var contentMode: ContentMode = .fill
    @State private var loaded: (key: String, image: CGImage?)?

    var body: some View {
        Color.clear
            .overlay {
                if loaded?.key == cacheKey, let image = loaded?.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                } else if showsPlaceholder {
                    NokoriTheme.ink.opacity(0.07)
                        .overlay {
                            if loaded?.key == cacheKey {
                                Image(systemName: "exclamationmark.triangle")
                                    .accessibilityLabel("Frame unavailable")
                            } else {
                                Image(systemName: "photo")
                                    .foregroundStyle(.secondary)
                            }
                        }
                }
            }
            .clipped()
            .task(id: cacheKey) {
                let image = await NokoriThumbnailLoader.shared.thumbnail(
                    at: fileURL, maxPixelSize: sanitizedPixelSize
                )
                guard !Task.isCancelled else { return }
                loaded = (cacheKey, image)
            }
    }

    private var sanitizedPixelSize: Int {
        guard maxPixelSize.isFinite, maxPixelSize > 0 else { return 512 }
        return Int(min(max(maxPixelSize.rounded(.up), 64), 4_096))
    }

    private var cacheKey: String {
        "\(fileURL.path)#\(sanitizedPixelSize)"
    }
}

actor NokoriThumbnailLoader {
    static let shared = NokoriThumbnailLoader()

    private let cache = NSCache<NSString, CGImageBox>()

    init() {
        cache.countLimit = 96
        cache.totalCostLimit = 72 * 1_024 * 1_024
    }

    func thumbnail(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = NSString(string: "\(url.path)#\(maxPixelSize)")
        if let cached = cache.object(forKey: key) {
            return cached.image
        }

        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL,
            sourceOptions as CFDictionary
        ) else {
            return nil
        }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(
            source,
            0,
            options as CFDictionary
        ) else {
            return nil
        }

        cache.setObject(
            CGImageBox(image),
            forKey: key,
            cost: image.bytesPerRow * image.height
        )
        return image
    }
}

nonisolated private final class CGImageBox: @unchecked Sendable {
    let image: CGImage

    init(_ image: CGImage) {
        self.image = image
    }
}
