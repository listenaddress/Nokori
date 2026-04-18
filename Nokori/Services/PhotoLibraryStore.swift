//
//  PhotoLibraryStore.swift
//  Nokori
//

import Combine
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

@MainActor
final class PhotoLibraryStore: ObservableObject {
    @Published private(set) var photos: [AppPhoto] = []

    private let metadataKey = "nokori.photo.metadata.v1"
    private let folderName = "NokoriPhotos"
    private let userDefaults: UserDefaults
    private let fileManager: FileManager
    private let displayImageCache = NSCache<NSString, UIImage>()

    init(
        userDefaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) {
        self.userDefaults = userDefaults
        self.fileManager = fileManager
        self.displayImageCache.countLimit = 48
        self.displayImageCache.totalCostLimit = 64 * 1_024 * 1_024
        loadMetadata()
    }

    var latestCapturedPhoto: AppPhoto? {
        photos.first(where: { $0.sourceType == .captured })
    }

    func image(for photo: AppPhoto) -> UIImage? {
        image(for: photo, maxPixelSize: 2_048)
    }

    func image(for photo: AppPhoto, maxPixelSize: CGFloat) -> UIImage? {
        let fileURL = photosDirectoryURL.appendingPathComponent(photo.filename)
        let cacheKey = NSString(string: "\(photo.filename)#\(Int(maxPixelSize.rounded(.up)))")
        if let cached = displayImageCache.object(forKey: cacheKey) {
            return cached
        }

        guard let image = makeDownsampledImage(
            at: fileURL,
            maxPixelSize: maxPixelSize
        ) else {
            return nil
        }

        displayImageCache.setObject(image, forKey: cacheKey, cost: estimatedCacheCost(for: image))
        return image
    }

    func fileURL(for photo: AppPhoto) -> URL {
        photosDirectoryURL.appendingPathComponent(photo.filename)
    }

    @discardableResult
    func saveImageData(_ data: Data, sourceType: AppPhoto.SourceType) throws -> AppPhoto {
        try ensurePhotoDirectoryExists()

        let id = UUID()
        let filenameExtension = preferredExtension(for: data) ?? "jpg"
        let filename = "\(id.uuidString).\(filenameExtension)"
        let destinationURL = photosDirectoryURL.appendingPathComponent(filename)

        try data.write(to: destinationURL, options: .atomic)

        let photo = AppPhoto(
            id: id,
            createdAt: Date(),
            sourceType: sourceType,
            filename: filename
        )
        photos.insert(photo, at: 0)
        try persistMetadata()
        return photo
    }

    private func loadMetadata() {
        guard let data = userDefaults.data(forKey: metadataKey) else {
            photos = []
            return
        }

        do {
            let decoded = try JSONDecoder().decode([AppPhoto].self, from: data)
            photos = decoded.sorted(by: { $0.createdAt > $1.createdAt })
        } catch {
            photos = []
        }
    }

    private func persistMetadata() throws {
        let data = try JSONEncoder().encode(photos)
        userDefaults.set(data, forKey: metadataKey)
    }

    private var photosDirectoryURL: URL {
        let base = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    private func ensurePhotoDirectoryExists() throws {
        if !fileManager.fileExists(atPath: photosDirectoryURL.path) {
            try fileManager.createDirectory(
                at: photosDirectoryURL,
                withIntermediateDirectories: true
            )
        }
    }

    private func preferredExtension(for data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) else {
            return nil
        }
        return UTType(type as String)?.preferredFilenameExtension
    }

    private func makeDownsampledImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]

        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }

        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixelSize),
            kCGImageSourceShouldCacheImmediately: true
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary) else {
            return nil
        }

        return UIImage(cgImage: cgImage)
    }

    private func estimatedCacheCost(for image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return cgImage.bytesPerRow * cgImage.height
        }

        let pixelWidth = Int(image.size.width * image.scale)
        let pixelHeight = Int(image.size.height * image.scale)
        return pixelWidth * pixelHeight * 4
    }
}
