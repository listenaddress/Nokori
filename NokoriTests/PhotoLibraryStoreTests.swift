//
//  PhotoLibraryStoreTests.swift
//  NokoriTests
//

import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Nokori

@MainActor
struct PhotoLibraryStoreTests {
    @Test
    func fullResolutionCameraJPEGSurvivesValidationAndReload() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 4032, height: 3024)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let jpeg = renderer.jpegData(withCompressionQuality: 0.9) { context in
            UIColor.systemMint.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }

        let store = environment.makeStore()
        let frame = try await store.saveImageDataAsync(jpeg, sourceType: .captured)
        let reopened = environment.makeStore()
        #expect(reopened.latestCapturedPhoto == frame)
        #expect(try Data(contentsOf: reopened.fileURL(for: frame)) == jpeg)
        #expect(reopened.image(for: frame, maxPixelSize: 512) != nil)
    }

    @Test
    func savePersistsAnImageThatCanBeLoadedAgain() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore()
        let savedPhoto = try await store.saveImageDataAsync(
            Self.testImageData(),
            sourceType: .captured
        )

        #expect(store.photos == [savedPhoto])
        #expect(environment.fileManager.fileExists(atPath: store.fileURL(for: savedPhoto).path))

        let reloadedStore = environment.makeStore()
        #expect(reloadedStore.photos == [savedPhoto])
        #expect(reloadedStore.image(for: savedPhoto) != nil)
    }

    @Test
    func asynchronousBootstrapPublishesTheSeededLibraryAfterReturningImmediately() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let seededStore = environment.makeStore()
        let seededPhoto = try seededStore.saveImageData(
            Self.testImageData(),
            sourceType: .captured
        )
        let gate = AsyncBootstrapGate()
        let loadingStore = environment.makeStore(
            bootstrapMode: .asynchronous,
            beforeBootstrapPublish: { await gate.pause() }
        )
        let viewModel = AppViewModel(
            store: loadingStore,
            cameraController: CameraSessionController()
        )

        await gate.waitUntilEntered()

        #expect(loadingStore.isLoading)
        #expect(loadingStore.photos.isEmpty)
        #expect(loadingStore.image(for: seededPhoto) == nil)
        do {
            _ = try loadingStore.saveImageData(
                Self.testImageData(color: .orange),
                sourceType: .imported
            )
            Issue.record("A synchronous save must not race the startup snapshot")
        } catch PhotoLibraryError.libraryLoading {
            // Expected.
        } catch {
            Issue.record("Unexpected save error: \(error)")
        }
        do {
            try loadingStore.delete(photo: seededPhoto)
            Issue.record("A synchronous delete must not race the startup snapshot")
        } catch PhotoLibraryError.libraryLoading {
            // Expected.
        } catch {
            Issue.record("Unexpected delete error: \(error)")
        }

        await gate.open()
        await loadingStore.waitUntilLoaded()

        #expect(!loadingStore.isLoading)
        #expect(loadingStore.photos == [seededPhoto])
        #expect(loadingStore.image(for: seededPhoto) != nil)
        #expect(!viewModel.isLoadingPhotos)
        #expect(viewModel.selectedOverlayPhotoID == seededPhoto.id)
    }

    @Test
    func saveStartedDuringBootstrapPreservesRecoveredAndNewPhotos() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let seededStore = environment.makeStore()
        let seededPhoto = try seededStore.saveImageData(
            Self.testImageData(color: .blue),
            sourceType: .captured
        )
        let gate = AsyncBootstrapGate()
        let loadingStore = environment.makeStore(
            bootstrapMode: .asynchronous,
            beforeBootstrapPublish: { await gate.pause() }
        )
        await gate.waitUntilEntered()

        var didStartSave = false
        let saveTask = Task { @MainActor in
            didStartSave = true
            return try await loadingStore.saveImageDataAsync(
                Self.testImageData(color: .green),
                sourceType: .imported
            )
        }
        while !didStartSave {
            await Task.yield()
        }

        #expect(loadingStore.photos.isEmpty)
        await gate.open()
        let newPhoto = try await saveTask.value

        #expect(Set(loadingStore.photos.map(\.id)) == Set([seededPhoto.id, newPhoto.id]))
        #expect(environment.fileManager.fileExists(atPath: loadingStore.fileURL(for: seededPhoto).path))
        #expect(environment.fileManager.fileExists(atPath: loadingStore.fileURL(for: newPhoto).path))
        #expect(
            Set(environment.makeStore().photos.map(\.id))
                == Set([seededPhoto.id, newPhoto.id])
        )
    }

    @Test
    func deleteStartedDuringBootstrapCommitsAfterTheSnapshotPublishes() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let seededStore = environment.makeStore()
        let deletedPhoto = try seededStore.saveImageData(
            Self.testImageData(color: .red),
            sourceType: .captured
        )
        let retainedPhoto = try seededStore.saveImageData(
            Self.testImageData(color: .yellow),
            sourceType: .imported
        )
        let deletedURL = seededStore.fileURL(for: deletedPhoto)
        let gate = AsyncBootstrapGate()
        let loadingStore = environment.makeStore(
            bootstrapMode: .asynchronous,
            beforeBootstrapPublish: { await gate.pause() }
        )
        await gate.waitUntilEntered()

        var didStartDelete = false
        let deleteTask = Task { @MainActor in
            didStartDelete = true
            try await loadingStore.deleteAsync(photo: deletedPhoto)
        }
        while !didStartDelete {
            await Task.yield()
        }

        #expect(loadingStore.photos.isEmpty)
        await gate.open()
        try await deleteTask.value

        #expect(loadingStore.photos == [retainedPhoto])
        #expect(!environment.fileManager.fileExists(atPath: deletedURL.path))
        #expect(environment.makeStore().photos == [retainedPhoto])
    }

    @Test
    func viewModelPreservesAnExplicitNoOverlayChoiceDuringBootstrap() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let seededStore = environment.makeStore()
        let seededPhoto = try seededStore.saveImageData(
            Self.testImageData(),
            sourceType: .captured
        )
        let gate = AsyncBootstrapGate()
        let loadingStore = environment.makeStore(
            bootstrapMode: .asynchronous,
            beforeBootstrapPublish: { await gate.pause() }
        )
        let viewModel = AppViewModel(
            store: loadingStore,
            cameraController: CameraSessionController()
        )
        viewModel.setOverlay(photoID: nil)

        await gate.waitUntilEntered()
        #expect(viewModel.isLoadingPhotos)
        await gate.open()
        await loadingStore.waitUntilLoaded()

        #expect(!viewModel.isLoadingPhotos)
        #expect(viewModel.photos == [seededPhoto])
        #expect(viewModel.selectedOverlayPhotoID == nil)
    }

    @Test
    func directoryReadFailurePreservesAReadableIndexAndBlocksMutations() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let seededStore = environment.makeStore()
        let savedPhoto = try seededStore.saveImageData(
            Self.testImageData(color: .blue),
            sourceType: .captured
        )
        let savedURL = seededStore.fileURL(for: savedPhoto)
        let originalMetadata = try #require(
            environment.userDefaults.data(forKey: "nokori.photo.metadata.v1")
        )
        let orphanURL = environment.photoDirectoryURL.appendingPathComponent("orphan.png")
        try Self.testImageData(color: .orange).write(to: orphanURL)

        let unavailableStore = environment.makeStore(
            bootstrapMode: .asynchronous,
            directoryReader: { _, _ in throw ExpectedFailure.directoryRead }
        )
        await unavailableStore.waitUntilLoaded()

        #expect(!unavailableStore.isLoading)
        #expect(unavailableStore.loadError == .libraryUnavailable)
        #expect(unavailableStore.photos.isEmpty)
        #expect(
            environment.userDefaults.data(forKey: "nokori.photo.metadata.v1")
                == originalMetadata
        )
        #expect(environment.fileManager.fileExists(atPath: savedURL.path))
        #expect(environment.fileManager.fileExists(atPath: orphanURL.path))

        do {
            _ = try unavailableStore.saveImageData(
                Self.testImageData(color: .green),
                sourceType: .imported
            )
            Issue.record("Saving must stay blocked while the directory is unavailable")
        } catch PhotoLibraryError.libraryUnavailable {
            // Expected.
        } catch {
            Issue.record("Unexpected save error: \(error)")
        }
        do {
            try unavailableStore.delete(photo: savedPhoto)
            Issue.record("Deleting must stay blocked while the directory is unavailable")
        } catch PhotoLibraryError.libraryUnavailable {
            // Expected.
        } catch {
            Issue.record("Unexpected delete error: \(error)")
        }

        #expect(environment.fileManager.fileExists(atPath: savedURL.path))
        #expect(environment.fileManager.fileExists(atPath: orphanURL.path))
    }

    @Test
    func directoryReadFailurePreservesCorruptPrimaryMetadataAndFrames() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let seededStore = environment.makeStore()
        let savedPhoto = try seededStore.saveImageData(
            Self.testImageData(color: .purple),
            sourceType: .captured
        )
        let savedURL = seededStore.fileURL(for: savedPhoto)
        let corruptMetadata = Data("corrupt index".utf8)
        environment.userDefaults.set(corruptMetadata, forKey: "nokori.photo.metadata.v1")

        let unavailableStore = environment.makeStore(
            bootstrapMode: .asynchronous,
            directoryReader: { _, _ in throw ExpectedFailure.directoryRead }
        )
        await unavailableStore.waitUntilLoaded()

        #expect(unavailableStore.loadError == .libraryUnavailable)
        #expect(unavailableStore.photos.isEmpty)
        #expect(
            environment.userDefaults.data(forKey: "nokori.photo.metadata.v1")
                == corruptMetadata
        )
        #expect(
            environment.userDefaults.data(
                forKey: "nokori.photo.metadata.corrupt-backup.v1"
            ) == nil
        )
        #expect(environment.fileManager.fileExists(atPath: savedURL.path))
    }

    @Test
    func invalidImageDataIsRejectedWithoutCreatingAFile() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore()

        do {
            _ = try store.saveImageData(Data("not an image".utf8), sourceType: .imported)
            Issue.record("Invalid image data should not be saved")
        } catch PhotoLibraryError.invalidImageData {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        #expect(store.photos.isEmpty)
        #expect(!environment.fileManager.fileExists(atPath: environment.photoDirectoryURL.path))
    }

    @Test
    func deleteRemovesTheFileMetadataAndCachedImage() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore()
        let savedPhoto = try store.saveImageData(
            Self.testImageData(),
            sourceType: .captured
        )
        let savedURL = store.fileURL(for: savedPhoto)

        #expect(store.image(for: savedPhoto) != nil)
        try store.delete(photo: savedPhoto)

        #expect(store.photos.isEmpty)
        #expect(!environment.fileManager.fileExists(atPath: savedURL.path))
        #expect(store.image(for: savedPhoto) == nil)
        #expect(environment.makeStore().photos.isEmpty)
    }

    @Test
    func loadPrunesMetadataWhoseFileHasGoneMissing() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore()
        let retainedPhoto = try store.saveImageData(
            Self.testImageData(color: .blue),
            sourceType: .imported
        )
        let missingPhoto = try store.saveImageData(
            Self.testImageData(color: .red),
            sourceType: .captured
        )
        try environment.fileManager.removeItem(at: store.fileURL(for: missingPhoto))

        let reloadedStore = environment.makeStore()
        #expect(reloadedStore.photos == [retainedPhoto])

        let metadataData = try #require(
            environment.userDefaults.data(forKey: "nokori.photo.metadata.v1")
        )
        let persistedPhotos = try JSONDecoder().decode([AppPhoto].self, from: metadataData)
        #expect(persistedPhotos == [retainedPhoto])
    }

    @Test
    func invalidAndExtremeRequestedImageSizesAreSanitized() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore()
        let savedPhoto = try store.saveImageData(Self.testImageData(), sourceType: .captured)

        #expect(store.image(for: savedPhoto, maxPixelSize: .nan) != nil)
        #expect(store.image(for: savedPhoto, maxPixelSize: -.infinity) != nil)
        #expect(store.image(for: savedPhoto, maxPixelSize: 0) != nil)
        #expect(store.image(for: savedPhoto, maxPixelSize: .greatestFiniteMagnitude) != nil)
    }

    @Test
    func failedMetadataSaveRollsBackTheNewFileAndInMemoryPhoto() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore { _ in
            throw ExpectedFailure.metadataWrite
        }

        do {
            _ = try store.saveImageData(Self.testImageData(), sourceType: .captured)
            Issue.record("The injected metadata failure should be surfaced")
        } catch ExpectedFailure.metadataWrite {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        #expect(store.photos.isEmpty)
        let storedFiles = try environment.fileManager.contentsOfDirectory(
            at: environment.photoDirectoryURL,
            includingPropertiesForKeys: nil
        )
        #expect(storedFiles.isEmpty)
    }

    @Test
    func failedMetadataDeleteRestoresThePhotoAndItsFile() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        var shouldFailMetadataWrites = false
        let store = environment.makeStore { data in
            if shouldFailMetadataWrites {
                throw ExpectedFailure.metadataWrite
            }
            environment.userDefaults.set(data, forKey: "nokori.photo.metadata.v1")
        }
        let savedPhoto = try store.saveImageData(Self.testImageData(), sourceType: .captured)
        let savedURL = store.fileURL(for: savedPhoto)
        shouldFailMetadataWrites = true

        do {
            try store.delete(photo: savedPhoto)
            Issue.record("The injected metadata failure should be surfaced")
        } catch ExpectedFailure.metadataWrite {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }

        #expect(store.photos == [savedPhoto])
        #expect(environment.fileManager.fileExists(atPath: savedURL.path))
        #expect(store.image(for: savedPhoto) != nil)
    }

    @Test
    func importedCaptureDatesHaveTheSameOrderBeforeAndAfterReload() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore()
        let newerPhoto = try store.saveImageData(
            Self.testJPEGData(captureDate: "2026:08:19 10:00:00"),
            sourceType: .imported
        )
        let olderPhoto = try store.saveImageData(
            Self.testJPEGData(captureDate: "2020:01:02 03:04:05"),
            sourceType: .imported
        )

        #expect(store.photos == [newerPhoto, olderPhoto])
        #expect(environment.makeStore().photos == [newerPhoto, olderPhoto])
    }

    @Test
    func equalImportedCaptureDatesPreservePickerOrderAcrossReload() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore()
        let firstPhoto = try store.saveImageData(
            Self.testJPEGData(captureDate: "2026:08:19 10:00:00"),
            sourceType: .imported
        )
        let secondPhoto = try store.saveImageData(
            Self.testJPEGData(captureDate: "2026:08:19 10:00:00"),
            sourceType: .imported
        )

        #expect(store.photos == [firstPhoto, secondPhoto])
        #expect(environment.makeStore().photos == [firstPhoto, secondPhoto])
    }

    @Test
    func reloadRecoversAnInterruptedDeleteAndPreservesUnindexedFrames() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore()
        let savedPhoto = try store.saveImageData(Self.testImageData(), sourceType: .captured)
        let originalURL = store.fileURL(for: savedPhoto)
        let stagedURL = environment.photoDirectoryURL
            .appendingPathComponent(".\(savedPhoto.filename).deleting")
        try environment.fileManager.moveItem(at: originalURL, to: stagedURL)

        let orphanURL = environment.photoDirectoryURL.appendingPathComponent("orphan.png")
        try Self.testImageData(color: .orange).write(to: orphanURL)

        let unrelated = environment.photoDirectoryURL.appendingPathComponent("notes.txt")
        try Data("keep".utf8).write(to: unrelated)
        let reloadedStore = environment.makeStore()
        #expect(reloadedStore.photos.count == 2)
        #expect(reloadedStore.photos.contains(savedPhoto))
        #expect(reloadedStore.photos.contains { $0.filename == "orphan.png" && $0.sourceType == .imported })
        #expect(environment.fileManager.fileExists(atPath: originalURL.path))
        #expect(!environment.fileManager.fileExists(atPath: stagedURL.path))
        #expect(environment.fileManager.fileExists(atPath: orphanURL.path))
        #expect(environment.fileManager.fileExists(atPath: unrelated.path))
        #expect(environment.makeStore().photos == reloadedStore.photos)
    }

    @Test
    func committedDeleteIsNotRestoredAlongsideUnindexedFrames() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }
        let store = environment.makeStore()
        let photo = try store.saveImageData(Self.testImageData(), sourceType: .captured)
        try store.delete(photo: photo)
        let staged = environment.photoDirectoryURL.appendingPathComponent(".\(photo.filename).deleting")
        try Self.testImageData().write(to: staged)
        #expect(environment.makeStore().photos.isEmpty)
        #expect(!environment.fileManager.fileExists(atPath: staged.path))
    }

    @Test
    func reloadRecoversAnUnindexedPendingFirstSave() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        try environment.fileManager.createDirectory(
            at: environment.photoDirectoryURL,
            withIntermediateDirectories: true
        )
        let pendingURL = environment.photoDirectoryURL
            .appendingPathComponent(".first-frame.png.saving")
        try Self.testImageData().write(to: pendingURL)

        let store = environment.makeStore()

        #expect(store.photos.count == 1)
        #expect(store.photos.first?.filename == "first-frame.png")
        #expect(!environment.fileManager.fileExists(atPath: pendingURL.path))
        #expect(
            environment.fileManager.fileExists(
                atPath: environment.photoDirectoryURL.appendingPathComponent("first-frame.png").path
            )
        )
    }

    @Test
    func corruptMetadataRecoversExistingFramesBeforeTheNextSave() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let originalStore = environment.makeStore()
        let firstPhoto = try originalStore.saveImageData(
            Self.testImageData(color: .blue),
            sourceType: .captured
        )
        let secondPhoto = try originalStore.saveImageData(
            Self.testImageData(color: .green),
            sourceType: .imported
        )
        environment.userDefaults.set(
            Data("corrupt index".utf8),
            forKey: "nokori.photo.metadata.v1"
        )

        let recoveredStore = environment.makeStore()
        #expect(Set(recoveredStore.photos.map(\.id)) == Set([firstPhoto.id, secondPhoto.id]))
        let thirdPhoto = try recoveredStore.saveImageData(
            Self.testImageData(color: .purple),
            sourceType: .captured
        )

        let reloadedStore = environment.makeStore()
        #expect(
            Set(reloadedStore.photos.map(\.id))
                == Set([firstPhoto.id, secondPhoto.id, thirdPhoto.id])
        )
    }

    @Test
    func viewModelPreservesExplicitNoOverlayWhenTheStoreChanges() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        let store = environment.makeStore()
        _ = try store.saveImageData(Self.testImageData(), sourceType: .captured)
        let viewModel = AppViewModel(
            store: store,
            cameraController: CameraSessionController()
        )
        viewModel.setOverlay(photoID: nil)

        _ = try store.saveImageData(Self.testImageData(color: .yellow), sourceType: .imported)

        #expect(viewModel.selectedOverlayPhotoID == nil)
    }

    @Test
    func viewModelReportsDeleteFailureWithoutLosingThePhoto() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }

        var shouldFailMetadataWrites = false
        let store = environment.makeStore { data in
            if shouldFailMetadataWrites {
                throw ExpectedFailure.metadataWrite
            }
            environment.userDefaults.set(data, forKey: "nokori.photo.metadata.v1")
        }
        let savedPhoto = try store.saveImageData(Self.testImageData(), sourceType: .captured)
        let viewModel = AppViewModel(
            store: store,
            cameraController: CameraSessionController()
        )
        let originalOverlayID = viewModel.selectedOverlayPhotoID
        shouldFailMetadataWrites = true

        #expect(!viewModel.delete(photo: savedPhoto))
        #expect(store.photos == [savedPhoto])
        #expect(viewModel.photos == [savedPhoto])
        #expect(viewModel.selectedOverlayPhotoID == originalOverlayID)
    }

    @Test
    func pinnedGuideSurvivesCapturesAndReloadAndFallsBackWhenDeleted() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }
        let store = environment.makeStore()
        let model = AppViewModel(store: store, cameraController: CameraSessionController())
        let reference = try store.saveImageData(Self.testImageData(), sourceType: .imported)
        model.setOverlay(photoID: reference.id)
        model.overlayOpacity = 0.63
        let latest = try store.saveImageData(Self.testImageData(color: .orange), sourceType: .captured)
        #expect(model.selectedOverlayPhotoID == reference.id)

        let reopened = environment.makeStore(bootstrapMode: .asynchronous)
        let restored = AppViewModel(store: reopened, cameraController: CameraSessionController())
        await reopened.waitUntilLoaded()
        #expect(restored.selectedOverlayPhotoID == reference.id)
        #expect(restored.overlayOpacity == 0.63)
        #expect(restored.delete(photo: reference))
        #expect(restored.guide == .latest)
        #expect(restored.selectedOverlayPhotoID == latest.id)
    }

    @Test
    func guideOffPersistsUntilAutomaticTrackingIsChosen() throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }
        let store = environment.makeStore()
        let model = AppViewModel(store: store, cameraController: CameraSessionController())
        model.setGuide(.off)
        let shot = try store.saveImageData(Self.testImageData(), sourceType: .captured)
        #expect(model.selectedOverlayPhoto == nil)
        let restored = AppViewModel(store: environment.makeStore(), cameraController: CameraSessionController())
        #expect(restored.guide == .off)
        restored.setGuide(.latest)
        #expect(restored.selectedOverlayPhotoID == shot.id)
    }

    private static func testImageData(color: UIColor = .systemGreen) -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 8))
        let image = renderer.image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
        }
        return image.pngData()!
    }

    private static func testJPEGData(captureDate: String) -> Data {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 8))
        let image = renderer.image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 8))
        }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        )!
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: captureDate
            ]
        ]
        CGImageDestinationAddImage(destination, image.cgImage!, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

private enum ExpectedFailure: Error {
    case directoryRead
    case metadataWrite
}

private struct TestEnvironment {
    let fileManager = FileManager.default
    let userDefaults: UserDefaults
    let suiteName: String
    let rootDirectoryURL: URL

    var photoDirectoryURL: URL {
        rootDirectoryURL.appendingPathComponent("NokoriPhotos", isDirectory: true)
    }

    init() throws {
        suiteName = "PhotoLibraryStoreTests.\(UUID().uuidString)"
        userDefaults = try #require(UserDefaults(suiteName: suiteName))
        userDefaults.removePersistentDomain(forName: suiteName)
        rootDirectoryURL = fileManager.temporaryDirectory
            .appendingPathComponent("PhotoLibraryStoreTests-\(UUID().uuidString)", isDirectory: true)
    }

    @MainActor
    func makeStore(
        metadataWriter: ((Data) throws -> Void)? = nil,
        bootstrapMode: PhotoLibraryStore.BootstrapMode = .synchronous,
        beforeBootstrapPublish: (@Sendable () async -> Void)? = nil,
        directoryReader: PhotoLibraryStore.DirectoryReader? = nil
    ) -> PhotoLibraryStore {
        PhotoLibraryStore(
            userDefaults: userDefaults,
            fileManager: fileManager,
            baseDirectoryURL: rootDirectoryURL,
            metadataWriter: metadataWriter,
            bootstrapMode: bootstrapMode,
            beforeBootstrapPublish: beforeBootstrapPublish,
            directoryReader: directoryReader
        )
    }

    func cleanUp() {
        try? fileManager.removeItem(at: rootDirectoryURL)
        userDefaults.removePersistentDomain(forName: suiteName)
    }
}

private actor AsyncBootstrapGate {
    private var hasEntered = false
    private var isOpen = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var openWaiters: [CheckedContinuation<Void, Never>] = []

    func pause() async {
        hasEntered = true
        entryWaiters.forEach { $0.resume() }
        entryWaiters.removeAll()

        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            openWaiters.append(continuation)
        }
    }

    func waitUntilEntered() async {
        guard !hasEntered else { return }
        await withCheckedContinuation { continuation in
            entryWaiters.append(continuation)
        }
    }

    func open() {
        isOpen = true
        openWaiters.forEach { $0.resume() }
        openWaiters.removeAll()
    }
}
