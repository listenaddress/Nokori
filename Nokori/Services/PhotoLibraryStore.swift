//
//  PhotoLibraryStore.swift
//  Nokori
//

import Combine
import Foundation
import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

nonisolated private struct ValidatedImageInfo: Sendable {
    let filenameExtension: String
    let captureDate: Date?
}

nonisolated private struct PhotoLibraryBootstrapResult: Sendable {
    let photos: [AppPhoto]
    let metadataToPersist: Data?
    let corruptMetadataBackup: Data?
}

nonisolated private enum PhotoLibraryBootstrapOutcome: Sendable {
    case success(PhotoLibraryBootstrapResult)
    case failure
}

nonisolated private enum PhotoDirectoryAvailability: Sendable {
    case missing
    case available
    case unavailable
}

nonisolated private struct PhotoDirectoryReconciliationResult: Sendable {
    let completedRecovery: Bool
    let availableFilenames: Set<String>
}

@MainActor
final class PhotoLibraryStore: ObservableObject {
    @Published private(set) var photos: [AppPhoto] = []
    @Published private(set) var isLoading = true
    @Published private(set) var loadError: PhotoLibraryError?

    enum BootstrapMode: Sendable {
        case synchronous
        case asynchronous
    }

    typealias DirectoryReader = @Sendable (
        _ directoryURL: URL,
        _ skipsHiddenFiles: Bool
    ) throws -> [URL]

    private static let metadataKey = "nokori.photo.metadata.v1"
    private static let corruptMetadataBackupKey = "nokori.photo.metadata.corrupt-backup.v1"
    private static let folderName = "NokoriPhotos"
    private static let defaultMaxPixelSize: CGFloat = 2_048
    private static let largestAllowedMaxPixelSize: CGFloat = 8_192
    let userDefaults: UserDefaults
    private let fileManager: FileManager
    private let baseDirectoryURL: URL
    private let metadataWriter: (Data) throws -> Void
    private let directoryReader: DirectoryReader
    private let displayImageCache = NSCache<NSString, UIImage>()
    private var bootstrapTask: Task<Void, Never>?

    convenience init(
        userDefaults: UserDefaults = .standard,
        fileManager: FileManager = .default
    ) {
        let defaultBaseDirectoryURL = fileManager
            .urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory

        self.init(
            userDefaults: userDefaults,
            fileManager: fileManager,
            baseDirectoryURL: defaultBaseDirectoryURL,
            bootstrapMode: .asynchronous
        )
    }

    init(
        userDefaults: UserDefaults,
        fileManager: FileManager,
        baseDirectoryURL: URL,
        metadataWriter: ((Data) throws -> Void)? = nil,
        bootstrapMode: BootstrapMode = .synchronous,
        beforeBootstrapPublish: (@Sendable () async -> Void)? = nil,
        directoryReader: DirectoryReader? = nil
    ) {
        self.userDefaults = userDefaults
        self.fileManager = fileManager
        self.baseDirectoryURL = baseDirectoryURL
        self.metadataWriter = metadataWriter ?? { data in
            userDefaults.set(data, forKey: Self.metadataKey)

            guard userDefaults.data(forKey: Self.metadataKey) == data else {
                throw PhotoLibraryError.metadataPersistenceFailed
            }
        }
        self.directoryReader = directoryReader ?? { directoryURL, skipsHiddenFiles in
            var options: FileManager.DirectoryEnumerationOptions = [
                .skipsSubdirectoryDescendants
            ]
            if skipsHiddenFiles {
                options.insert(.skipsHiddenFiles)
            }
            return try FileManager().contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: nil,
                options: options
            )
        }
        self.displayImageCache.countLimit = 48
        self.displayImageCache.totalCostLimit = 64 * 1_024 * 1_024
        startBootstrap(
            mode: bootstrapMode,
            beforePublish: beforeBootstrapPublish
        )
    }

    var latestCapturedPhoto: AppPhoto? {
        photos.first(where: { $0.sourceType == .captured })
    }

    func image(for photo: AppPhoto) -> UIImage? {
        image(for: photo, maxPixelSize: Self.defaultMaxPixelSize)
    }

    func image(for photo: AppPhoto, maxPixelSize: CGFloat) -> UIImage? {
        guard !isLoading,
              loadError == nil,
              let fileURL = storedFileURL(for: photo.filename) else {
            return nil
        }

        let safeMaxPixelSize = sanitizedMaxPixelSize(maxPixelSize)
        let cacheKey = NSString(string: "\(photo.filename)#\(Int(safeMaxPixelSize.rounded(.up)))")
        if let cached = displayImageCache.object(forKey: cacheKey) {
            return cached
        }

        guard let image = makeDownsampledImage(
            at: fileURL,
            maxPixelSize: safeMaxPixelSize
        ) else {
            return nil
        }

        displayImageCache.setObject(image, forKey: cacheKey, cost: estimatedCacheCost(for: image))
        return image
    }

    func fileURL(for photo: AppPhoto) -> URL {
        storedFileURL(for: photo.filename)
            ?? photosDirectoryURL.appendingPathComponent(".invalid-photo")
    }

    @discardableResult
    func saveImageData(_ data: Data, sourceType: AppPhoto.SourceType) throws -> AppPhoto {
        try requireLoaded()
        let imageInfo = try Self.validatedImageInfo(for: data)
        try ensurePhotoDirectoryExists()

        let id = UUID()
        let filename = "\(id.uuidString).\(imageInfo.filenameExtension)"
        let destinationURL = photosDirectoryURL.appendingPathComponent(filename)
        let pendingURL = photosDirectoryURL.appendingPathComponent(".\(filename).saving")

        try data.write(to: pendingURL, options: .atomic)

        return try commitPendingImage(
            id: id,
            filename: filename,
            pendingURL: pendingURL,
            destinationURL: destinationURL,
            captureDate: imageInfo.captureDate,
            sourceType: sourceType
        )
    }

    /// Validates and writes large image payloads away from the UI actor, then
    /// publishes the small metadata update atomically on the main actor.
    @discardableResult
    func saveImageDataAsync(
        _ data: Data,
        sourceType: AppPhoto.SourceType
    ) async throws -> AppPhoto {
        await waitUntilLoaded()
        try requireLoaded()

        let imageInfo = try await Task.detached(priority: .userInitiated) {
            try Self.validatedImageInfo(for: data)
        }.value

        try ensurePhotoDirectoryExists()
        let id = UUID()
        let filename = "\(id.uuidString).\(imageInfo.filenameExtension)"
        let destinationURL = photosDirectoryURL.appendingPathComponent(filename)
        let pendingURL = photosDirectoryURL.appendingPathComponent(".\(filename).saving")

        try await Task.detached(priority: .utility) {
            try data.write(to: pendingURL, options: .atomic)
        }.value

        return try commitPendingImage(
            id: id,
            filename: filename,
            pendingURL: pendingURL,
            destinationURL: destinationURL,
            captureDate: imageInfo.captureDate,
            sourceType: sourceType
        )
    }

    private func commitPendingImage(
        id: UUID,
        filename: String,
        pendingURL: URL,
        destinationURL: URL,
        captureDate: Date?,
        sourceType: AppPhoto.SourceType
    ) throws -> AppPhoto {

        let photo = AppPhoto(
            id: id,
            createdAt: sourceType == .imported ? captureDate ?? Date() : Date(),
            sourceType: sourceType,
            filename: filename
        )

        let previousPhotos = photos
        let updatedPhotos = Self.photosSortedForDisplay(previousPhotos + [photo])

        do {
            try persistMetadata(updatedPhotos)
        } catch {
            try? fileManager.removeItem(at: pendingURL)
            throw error
        }

        do {
            try fileManager.moveItem(at: pendingURL, to: destinationURL)
        } catch {
            do {
                try persistMetadata(previousPhotos)
                try? fileManager.removeItem(at: pendingURL)
            } catch {
                // Keep the pending file. On the next launch, readable metadata
                // lets reconciliation finish the interrupted commit safely.
            }
            throw error
        }

        photos = updatedPhotos
        return photo
    }

    func delete(photo: AppPhoto) throws {
        try requireLoaded()
        guard let photoIndex = photos.firstIndex(where: { $0.id == photo.id }) else {
            return
        }

        let storedPhoto = photos[photoIndex]
        let originalPhotos = photos
        var updatedPhotos = originalPhotos
        updatedPhotos.remove(at: photoIndex)
        let originalURL = storedFileURL(for: storedPhoto.filename)
        var stagedURL: URL?

        if let originalURL, fileManager.fileExists(atPath: originalURL.path) {
            try ensurePhotoDirectoryExists()
            let candidateStagedURL = photosDirectoryURL
                .appendingPathComponent(".\(storedPhoto.filename).deleting")
            try fileManager.moveItem(at: originalURL, to: candidateStagedURL)
            stagedURL = candidateStagedURL
        }

        do {
            try persistMetadata(updatedPhotos)
        } catch {
            if let stagedURL, let originalURL {
                try? fileManager.moveItem(at: stagedURL, to: originalURL)
            }

            throw error
        }

        photos = updatedPhotos

        if let stagedURL {
            do {
                try fileManager.removeItem(at: stagedURL)
            } catch {
                // The visible file and metadata are already gone. A hidden staging
                // file is safer than restoring metadata that may fail a second time.
            }
        }

        displayImageCache.removeAllObjects()
    }

    func deleteAsync(photo: AppPhoto) async throws {
        await waitUntilLoaded()
        try delete(photo: photo)
    }

    func waitUntilLoaded() async {
        await bootstrapTask?.value
    }

    func retryLoading() {
        guard !isLoading, loadError != nil, bootstrapTask == nil else { return }

        isLoading = true
        loadError = nil
        startBootstrap(mode: .asynchronous, beforePublish: nil)
    }

    /// The same bytes have already been validated and committed to the local roll.
    func copySavedCaptureToPhotos(_ data: Data) async throws {
        let authorizationStatus = await requestAddOnlyAuthorizationIfNeeded()
        guard authorizationStatus == .authorized || authorizationStatus == .limited else {
            throw PhotoLibraryError.photoLibraryAccessDenied
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                let creationRequest = PHAssetCreationRequest.forAsset()
                creationRequest.addResource(with: .photo, data: data, options: nil)
            }) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: PhotoLibraryError.systemSaveFailed)
                }
            }
        }
    }

    private func startBootstrap(
        mode: BootstrapMode,
        beforePublish: (@Sendable () async -> Void)?
    ) {
        let metadataData = userDefaults.data(forKey: Self.metadataKey)
        let directoryURL = photosDirectoryURL
        let directoryReader = directoryReader

        switch mode {
        case .synchronous:
            let outcome = Self.makeBootstrapOutcome(
                metadataData: metadataData,
                fileManager: fileManager,
                photosDirectoryURL: directoryURL,
                directoryReader: directoryReader
            )
            finishBootstrap(with: outcome)

        case .asynchronous:
            bootstrapTask = Task {
                [weak self, metadataData, directoryURL, directoryReader, beforePublish] in
                let outcome = await Task.detached(priority: .utility) {
                    Self.makeBootstrapOutcome(
                        metadataData: metadataData,
                        fileManager: FileManager(),
                        photosDirectoryURL: directoryURL,
                        directoryReader: directoryReader
                    )
                }.value

                if let beforePublish {
                    await beforePublish()
                }

                self?.finishBootstrap(with: outcome)
            }
        }
    }

    private func finishBootstrap(with outcome: PhotoLibraryBootstrapOutcome) {
        guard isLoading else { return }

        bootstrapTask = nil
        switch outcome {
        case .failure:
            loadError = .libraryUnavailable
            isLoading = false
            return

        case let .success(result):
            loadError = nil

            if let corruptMetadataBackup = result.corruptMetadataBackup {
                userDefaults.set(corruptMetadataBackup, forKey: Self.corruptMetadataBackupKey)
            }
            if let metadataToPersist = result.metadataToPersist {
                try? metadataWriter(metadataToPersist)
            }

            photos = result.photos
            isLoading = false
        }
    }

    private func requireLoaded() throws {
        if isLoading {
            throw PhotoLibraryError.libraryLoading
        }
        if loadError != nil {
            throw PhotoLibraryError.libraryUnavailable
        }
    }

    private func persistMetadata(_ photos: [AppPhoto]) throws {
        let data = try JSONEncoder().encode(photos)
        try metadataWriter(data)
    }

    nonisolated private static func makeBootstrapOutcome(
        metadataData: Data?,
        fileManager: FileManager,
        photosDirectoryURL: URL,
        directoryReader: DirectoryReader
    ) -> PhotoLibraryBootstrapOutcome {
        switch directoryAvailability(
            at: photosDirectoryURL,
            fileManager: fileManager
        ) {
        case .missing:
            return .success(resultForMissingDirectory(metadataData: metadataData))
        case .unavailable:
            return .failure
        case .available:
            do {
                return .success(
                    try makeBootstrapResult(
                        metadataData: metadataData,
                        fileManager: fileManager,
                        photosDirectoryURL: photosDirectoryURL,
                        directoryReader: directoryReader
                    )
                )
            } catch {
                return .failure
            }
        }
    }

    nonisolated private static func makeBootstrapResult(
        metadataData: Data?,
        fileManager: FileManager,
        photosDirectoryURL: URL,
        directoryReader: DirectoryReader
    ) throws -> PhotoLibraryBootstrapResult {
        guard let metadataData else {
            return try recoverPhotosFromDisk(
                corruptMetadata: nil,
                fileManager: fileManager,
                photosDirectoryURL: photosDirectoryURL,
                directoryReader: directoryReader
            )
        }

        let decoded: [AppPhoto]
        do {
            decoded = try JSONDecoder().decode([AppPhoto].self, from: metadataData)
        } catch {
            return try recoverPhotosFromDisk(
                corruptMetadata: metadataData,
                fileManager: fileManager,
                photosDirectoryURL: photosDirectoryURL,
                directoryReader: directoryReader
            )
        }

        let reconciliation = try reconcileStoredFiles(
            referencedBy: decoded,
            fileManager: fileManager,
            photosDirectoryURL: photosDirectoryURL,
            directoryReader: directoryReader
        )
        guard reconciliation.completedRecovery else {
            throw PhotoLibraryError.libraryUnavailable
        }
        // The defaults index can lag behind completed file moves. Only hidden
        // staging files carry delete intent. Never unlink a visible original.
        var filenames = Set<String>()
        var ids = Set<UUID>()
        var availablePhotos: [AppPhoto] = []
        for photo in decoded where reconciliation.availableFilenames.contains(photo.filename) {
            guard filenames.insert(photo.filename).inserted else { continue }
            let id = uniqueID(photo.id, used: &ids)
            availablePhotos.append(AppPhoto(
                id: id, createdAt: photo.createdAt, sourceType: photo.sourceType, filename: photo.filename
            ))
        }
        for filename in reconciliation.availableFilenames.subtracting(filenames).sorted() {
            let url = photosDirectoryURL.appendingPathComponent(filename)
            if let photo = try recoverFrame(at: url, used: &ids) {
                availablePhotos.append(photo)
            }
        }
        let sortedPhotos = photosSortedForDisplay(availablePhotos)
        let repairedMetadata = sortedPhotos != decoded
            ? try? JSONEncoder().encode(sortedPhotos)
            : nil

        return PhotoLibraryBootstrapResult(
            photos: sortedPhotos,
            metadataToPersist: repairedMetadata,
            corruptMetadataBackup: nil
        )
    }

    nonisolated private static func resultForMissingDirectory(
        metadataData: Data?
    ) -> PhotoLibraryBootstrapResult {
        guard let metadataData else {
            return PhotoLibraryBootstrapResult(
                photos: [],
                metadataToPersist: nil,
                corruptMetadataBackup: nil
            )
        }

        let emptyMetadata = try? JSONEncoder().encode([AppPhoto]())
        do {
            let decoded = try JSONDecoder().decode([AppPhoto].self, from: metadataData)
            return PhotoLibraryBootstrapResult(
                photos: [],
                metadataToPersist: decoded.isEmpty ? nil : emptyMetadata,
                corruptMetadataBackup: nil
            )
        } catch {
            return PhotoLibraryBootstrapResult(
                photos: [],
                metadataToPersist: emptyMetadata,
                corruptMetadataBackup: metadataData
            )
        }
    }

    nonisolated private static func directoryAvailability(
        at directoryURL: URL,
        fileManager: FileManager
    ) -> PhotoDirectoryAvailability {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: directoryURL.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                return .unavailable
            }
            return .available
        } catch {
            return isMissingDirectoryError(error) ? .missing : .unavailable
        }
    }

    nonisolated private static func isMissingDirectoryError(_ error: Error) -> Bool {
        let fileError = error as NSError
        if fileError.domain == NSCocoaErrorDomain,
           fileError.code == NSFileNoSuchFileError
            || fileError.code == NSFileReadNoSuchFileError {
            return true
        }
        if fileError.domain == NSPOSIXErrorDomain,
           fileError.code == Int(POSIXErrorCode.ENOENT.rawValue) {
            return true
        }
        if let underlyingError = fileError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isMissingDirectoryError(underlyingError)
        }
        return false
    }

    /// Preserves user frames if the index is missing or unreadable. Source type
    /// cannot be reconstructed from a file alone, so recovered entries are
    /// conservatively treated as imported frames.
    nonisolated private static func recoverPhotosFromDisk(
        corruptMetadata: Data?,
        fileManager: FileManager,
        photosDirectoryURL: URL,
        directoryReader: DirectoryReader
    ) throws -> PhotoLibraryBootstrapResult {
        try restoreStagedFilesConservatively(
            fileManager: fileManager,
            photosDirectoryURL: photosDirectoryURL,
            directoryReader: directoryReader
        )
        let storedURLs = try directoryReader(photosDirectoryURL, true)

        var recoveredPhotos: [AppPhoto] = []
        var ids = Set<UUID>()
        for url in storedURLs {
            guard storedFileURL(for: url.lastPathComponent, photosDirectoryURL: photosDirectoryURL) != nil,
                  let photo = try recoverFrame(at: url, used: &ids) else { continue }
            recoveredPhotos.append(photo)
        }

        let sortedPhotos = photosSortedForDisplay(recoveredPhotos)
        let metadataToPersist = corruptMetadata != nil || !sortedPhotos.isEmpty
            ? try? JSONEncoder().encode(sortedPhotos)
            : nil
        return PhotoLibraryBootstrapResult(
            photos: sortedPhotos,
            metadataToPersist: metadataToPersist,
            corruptMetadataBackup: corruptMetadata
        )
    }

    nonisolated private static func uniqueID(_ candidate: UUID, used: inout Set<UUID>) -> UUID {
        var id = candidate
        while !used.insert(id).inserted { id = UUID() }
        return id
    }

    nonisolated private static func recoverFrame(at url: URL, used: inout Set<UUID>) throws -> AppPhoto? {
        let values = try url.resourceValues(forKeys: [
            .isRegularFileKey, .isSymbolicLinkKey, .creationDateKey, .contentModificationDateKey
        ])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return nil }

        let candidate = UUID(uuidString: url.deletingPathExtension().lastPathComponent) ?? UUID()
        return AppPhoto(
            id: uniqueID(candidate, used: &used),
            createdAt: imageCaptureDate(in: properties) ?? values.creationDate ?? values.contentModificationDate ?? .distantPast,
            sourceType: .imported,
            filename: url.lastPathComponent
        )
    }

    nonisolated private static func restoreStagedFilesConservatively(
        fileManager: FileManager,
        photosDirectoryURL: URL,
        directoryReader: DirectoryReader
    ) throws {
        let storedURLs = try directoryReader(photosDirectoryURL, false)
        let existingFilenames = Set(
            storedURLs.compactMap { storedURL in
                let filename = storedURL.lastPathComponent
                return filename.hasPrefix(".") ? nil : filename
            }
        )

        for storedURL in storedURLs {
            let filename = storedURL.lastPathComponent
            guard filename.hasPrefix("."),
                  let stagingSuffix = [".deleting", ".saving"]
                    .first(where: filename.hasSuffix) else {
                continue
            }
            let originalFilename = String(
                filename.dropFirst().dropLast(stagingSuffix.count)
            )
            guard !originalFilename.isEmpty,
                  let originalURL = storedFileURL(
                    for: originalFilename,
                    photosDirectoryURL: photosDirectoryURL
                  ) else {
                continue
            }

            if existingFilenames.contains(originalFilename) {
                try? fileManager.removeItem(at: storedURL)
            } else {
                try fileManager.moveItem(at: storedURL, to: originalURL)
            }
        }
    }

    /// Recovers interrupted saves/deletes when metadata still references the
    /// file, and removes obsolete staging artifacts when it does not.
    nonisolated private static func reconcileStoredFiles(
        referencedBy photos: [AppPhoto],
        fileManager: FileManager,
        photosDirectoryURL: URL,
        directoryReader: DirectoryReader
    ) throws -> PhotoDirectoryReconciliationResult {
        var completedRecovery = true
        let referencedFilenames = Set(
            photos.compactMap { photo in
                storedFileURL(
                    for: photo.filename,
                    photosDirectoryURL: photosDirectoryURL
                ) == nil ? nil : photo.filename
            }
        )
        let storedURLs = try directoryReader(photosDirectoryURL, false)
        var availableFilenames = Set<String>()

        for storedURL in storedURLs where !storedURL.lastPathComponent.hasPrefix(".") {
            let filename = storedURL.lastPathComponent
            guard storedFileURL(
                for: filename,
                photosDirectoryURL: photosDirectoryURL
            ) != nil else {
                continue
            }

            let values = try storedURL.resourceValues(forKeys: [.isRegularFileKey])
            guard let isRegularFile = values.isRegularFile else {
                throw PhotoLibraryError.libraryUnavailable
            }
            if isRegularFile {
                availableFilenames.insert(filename)
            }
        }

        for storedURL in storedURLs {
            let filename = storedURL.lastPathComponent
            guard filename.hasPrefix("."),
                  let stagingSuffix = [".deleting", ".saving"]
                    .first(where: filename.hasSuffix) else {
                continue
            }
            let originalFilename = String(
                filename.dropFirst().dropLast(stagingSuffix.count)
            )
            guard !originalFilename.isEmpty,
                  let originalURL = storedFileURL(
                    for: originalFilename,
                    photosDirectoryURL: photosDirectoryURL
                  ) else {
                try? fileManager.removeItem(at: storedURL)
                continue
            }

            if referencedFilenames.contains(originalFilename),
               !availableFilenames.contains(originalFilename) {
                do {
                    try fileManager.moveItem(at: storedURL, to: originalURL)
                    availableFilenames.insert(originalFilename)
                } catch {
                    completedRecovery = false
                }
            } else {
                try? fileManager.removeItem(at: storedURL)
            }
        }

        return PhotoDirectoryReconciliationResult(
            completedRecovery: completedRecovery,
            availableFilenames: availableFilenames
        )
    }

    /// Keeps the roll newest-first while preserving the persisted/import order
    /// for frames whose source metadata only has second-level precision.
    nonisolated private static func photosSortedForDisplay(_ photos: [AppPhoto]) -> [AppPhoto] {
        photos.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.createdAt != rhs.element.createdAt {
                    return lhs.element.createdAt > rhs.element.createdAt
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private var photosDirectoryURL: URL {
        baseDirectoryURL.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    private func ensurePhotoDirectoryExists() throws {
        var isDirectory = ObjCBool(false)
        let exists = fileManager.fileExists(
            atPath: photosDirectoryURL.path,
            isDirectory: &isDirectory
        )

        if exists, !isDirectory.boolValue {
            throw CocoaError(.fileWriteFileExists)
        }

        if !exists {
            try fileManager.createDirectory(
                at: photosDirectoryURL,
                withIntermediateDirectories: true
            )
        }
    }

    private func storedFileURL(for filename: String) -> URL? {
        Self.storedFileURL(
            for: filename,
            photosDirectoryURL: photosDirectoryURL
        )
    }

    nonisolated private static func storedFileURL(
        for filename: String,
        photosDirectoryURL: URL
    ) -> URL? {
        guard !filename.isEmpty,
              filename != ".",
              filename != "..",
              URL(fileURLWithPath: filename).lastPathComponent == filename else {
            return nil
        }

        let directoryURL = photosDirectoryURL.standardizedFileURL
        let candidateURL = directoryURL.appendingPathComponent(filename).standardizedFileURL
        guard candidateURL.deletingLastPathComponent() == directoryURL else {
            return nil
        }

        return candidateURL
    }

    nonisolated private static func validatedImageInfo(
        for data: Data
    ) throws -> ValidatedImageInfo {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let typeIdentifier = CGImageSourceGetType(source),
              let imageType = UTType(typeIdentifier as String),
              // ImageIO identifies these formats directly even when the system
              // type registry is unavailable during launch or in a test host.
              ([UTType.jpeg, .png, .heic, .gif, .tiff].contains(imageType) || imageType.conforms(to: .image)),
              let filenameExtension = imageType.preferredFilenameExtension else {
            throw PhotoLibraryError.invalidImageData
        }

        let validationOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            // The hardware JPEG decoder can reject a one-pixel thumbnail
            // for a valid full-size camera image.
            kCGImageSourceThumbnailMaxPixelSize: 512,
            kCGImageSourceShouldCacheImmediately: false
        ]

        if CGImageSourceCreateThumbnailAtIndex(source, 0, validationOptions as CFDictionary) == nil {
            // A thumbnail failure alone must not discard a readable original.
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
                  CGImageSourceCreateImageAtIndex(source, 0, options) != nil else {
                throw PhotoLibraryError.invalidImageData
            }
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
            as? [CFString: Any]
        return ValidatedImageInfo(
            filenameExtension: filenameExtension,
            captureDate: imageCaptureDate(in: properties)
        )
    }

    private func sanitizedMaxPixelSize(_ requestedSize: CGFloat) -> CGFloat {
        guard requestedSize.isFinite, requestedSize > 0 else {
            return Self.defaultMaxPixelSize
        }

        return min(requestedSize, Self.largestAllowedMaxPixelSize)
    }

    nonisolated private static func imageCaptureDate(
        in properties: [CFString: Any]?
    ) -> Date? {
        guard let properties else {
            return nil
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"

        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let rawDate = exif[kCGImagePropertyExifDateTimeOriginal] as? String,
           let date = formatter.date(from: rawDate) {
            return date
        }

        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
           let rawDate = tiff[kCGImagePropertyTIFFDateTime] as? String {
            return formatter.date(from: rawDate)
        }

        return nil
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

    private func requestAddOnlyAuthorizationIfNeeded() async -> PHAuthorizationStatus {
        let currentStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        guard currentStatus == .notDetermined else {
            return currentStatus
        }

        return await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
                continuation.resume(returning: status)
            }
        }
    }
}

enum PhotoLibraryError: LocalizedError, Equatable {
    case invalidImageData
    case libraryLoading
    case libraryUnavailable
    case metadataPersistenceFailed
    case photoLibraryAccessDenied
    case systemSaveFailed

    var errorDescription: String? {
        switch self {
        case .invalidImageData:
            return "The selected file is not a valid image."
        case .libraryLoading:
            return "The photo library is still loading."
        case .libraryUnavailable:
            return "The photo library could not be read."
        case .metadataPersistenceFailed:
            return "The photo library index could not be saved."
        case .photoLibraryAccessDenied:
            return "Photo library access is required to save captured photos."
        case .systemSaveFailed:
            return "The photo could not be saved to your library."
        }
    }
}
