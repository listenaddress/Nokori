//
//  PhotoLibraryStore.swift
//  Nokori
//

import Foundation
import UIKit
import Combine

@MainActor
final class PhotoLibraryStore: ObservableObject {
    @Published private(set) var photos: [AppPhoto] = []

    private let metadataKey = "nokori.photo.metadata.v1"
    private let folderName = "NokoriPhotos"
    private let userDefaults: UserDefaults
    private let fileManager: FileManager

    init(
        userDefaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) {
        self.userDefaults = userDefaults
        self.fileManager = fileManager
        loadMetadata()
    }

    var latestCapturedPhoto: AppPhoto? {
        photos.first(where: { $0.sourceType == .captured })
    }

    func image(for photo: AppPhoto) -> UIImage? {
        let fileURL = photosDirectoryURL.appendingPathComponent(photo.filename)
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return UIImage(data: data)
    }

    func fileURL(for photo: AppPhoto) -> URL {
        photosDirectoryURL.appendingPathComponent(photo.filename)
    }

    @discardableResult
    func saveImageData(_ data: Data, sourceType: AppPhoto.SourceType) throws -> AppPhoto {
        try ensurePhotoDirectoryExists()

        let id = UUID()
        let filename = "\(id.uuidString).jpg"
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
}
