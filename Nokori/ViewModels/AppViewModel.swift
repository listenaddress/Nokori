//
//  AppViewModel.swift
//  Nokori
//

import Combine
import Foundation
import PhotosUI
import SwiftUI
import UIKit

@MainActor
final class AppViewModel: ObservableObject {
    enum Tab {
        case capture
        case roll
    }

    enum Guide: Equatable {
        case latest
        case pinned(UUID)
        case off
    }

    @Published private(set) var photos: [AppPhoto] = []
    @Published private(set) var guide: Guide
    @Published var overlayOpacity: Double {
        didSet { store.userDefaults.set(overlayOpacity, forKey: "guide.opacity") }
    }
    @Published var isSavingCapture = false
    @Published var selectedTab: Tab = .capture
    @Published var toastMessage: String?
    @Published private(set) var isLoadingPhotos = true
    @Published private(set) var photoLibraryLoadFailed = false
    @Published private(set) var isImportingPhotos = false
    @Published private(set) var completedImportCount = 0
    @Published private(set) var totalImportCount = 0

    let store: PhotoLibraryStore
    let cameraController: CameraSessionController

    convenience init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui-testing") {
            self.init(store: Self.testRoll(), cameraController: CameraSessionController())
            return
        }
        #endif
        self.init(store: PhotoLibraryStore(), cameraController: CameraSessionController())
    }

    init(store: PhotoLibraryStore, cameraController: CameraSessionController) {
        self.store = store
        self.cameraController = cameraController
        let defaults = store.userDefaults
        let saved = defaults.string(forKey: "guide.selection") ?? "latest"
        if let id = UUID(uuidString: saved) {
            guide = .pinned(id)
        } else {
            guide = saved == "off" ? .off : .latest
        }
        let opacity = defaults.double(forKey: "guide.opacity")
        overlayOpacity = (0.05...1).contains(opacity) ? opacity : 0.28
        bindStore()
    }

    var selectedOverlayPhoto: AppPhoto? {
        switch guide {
        case .latest: photos.first { $0.sourceType == .captured }
        case .pinned(let id): photos.first { $0.id == id }
        case .off: nil
        }
    }

    var selectedOverlayPhotoID: UUID? { selectedOverlayPhoto?.id }

    func fileURL(for photo: AppPhoto) -> URL {
        store.fileURL(for: photo)
    }

    @discardableResult
    func delete(photo: AppPhoto) -> Bool {
        do {
            try store.delete(photo: photo)
            toastMessage = "Frame deleted."
            return true
        } catch {
            toastMessage = "Could not delete that frame."
            return false
        }
    }

    func setOverlay(photoID: UUID?) {
        setGuide(photoID.map(Guide.pinned) ?? .off)
    }

    func setGuide(_ choice: Guide) {
        guide = choice
        let value: String
        switch choice {
        case .latest: value = "latest"
        case .off: value = "off"
        case .pinned(let id): value = id.uuidString
        }
        store.userDefaults.set(value, forKey: "guide.selection")
    }

    func retryPhotoLibraryLoad() {
        store.retryLoading()
    }

    @discardableResult
    func saveCapturedPhotoData(_ data: Data) async -> Bool {
        do {
            _ = try await store.saveImageDataAsync(data, sourceType: .captured)
            Task { [weak self, store] in
                do {
                    try await store.copySavedCaptureToPhotos(data)
                } catch {
                    self?.toastMessage = "Frame saved in Nokori, but not to Photos."
                }
            }
            return true
        } catch {
            toastMessage = "Photo wasn’t saved. \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func saveImportedPhotoData(_ data: Data) async -> Bool {
        do {
            _ = try await store.saveImageDataAsync(data, sourceType: .imported)
            return true
        } catch {
            return false
        }
    }

    func enqueueImports(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        pendingImportItems.append(contentsOf: items)

        if isImportingPhotos {
            totalImportCount += items.count
            return
        }

        completedImportCount = 0
        totalImportCount = items.count
        isImportingPhotos = true
        importTask = Task { [weak self] in
            await self?.processPendingImports()
        }
    }

    func consumeToastMessage() -> String? {
        defer { toastMessage = nil }
        return toastMessage
    }

    private func bindStore() {
        store.$photos
            .sink { [weak self] updatedPhotos in
                guard let self else { return }
                self.photos = updatedPhotos
                if !self.store.isLoading { self.reconcileGuide() }
            }
            .store(in: &cancellables)

        store.$isLoading
            .removeDuplicates()
            .sink { [weak self] loading in
                self?.isLoadingPhotos = loading
                if !loading { self?.reconcileGuide() }
            }
            .store(in: &cancellables)

        store.$loadError
            .map { $0 != nil }
            .removeDuplicates()
            .sink { [weak self] didFail in
                self?.photoLibraryLoadFailed = didFail
            }
            .store(in: &cancellables)
    }

    private func reconcileGuide() {
        // A failed load cannot tell us whether a pinned frame still exists.
        guard store.loadError == nil, case .pinned = guide, selectedOverlayPhoto == nil else { return }
        setGuide(.latest)
    }

    private func processPendingImports() async {
        var failures = 0

        while !pendingImportItems.isEmpty {
            let batch = pendingImportItems
            pendingImportItems.removeAll()
            failures += await importBatch(batch)
        }

        isImportingPhotos = false
        importTask = nil
        if failures > 0 {
            toastMessage = "Imported \(completedImportCount - failures) of \(completedImportCount) frames. Try adding the missing photos again."
        } else if completedImportCount > 0 {
            toastMessage = completedImportCount == 1
                ? "1 frame added to your roll."
                : "\(completedImportCount) frames added to your roll."
        }
    }

    private func importBatch(_ items: [PhotosPickerItem]) async -> Int {
        let maxConcurrentLoads = min(3, max(items.count, 1))
        var failures = 0

        for chunkStart in stride(from: 0, to: items.count, by: maxConcurrentLoads) {
            let chunkEnd = min(chunkStart + maxConcurrentLoads, items.count)
            let chunk = items[chunkStart..<chunkEnd]
            var loadedItems: [(index: Int, data: Data?)] = []

            await withTaskGroup(of: (Int, Data?).self) { group in
                for (offset, item) in chunk.enumerated() {
                    let index = chunkStart + offset
                    group.addTask {
                        do {
                            return (index, try await item.loadTransferable(type: Data.self))
                        } catch {
                            return (index, nil)
                        }
                    }
                }

                for await result in group {
                    loadedItems.append((index: result.0, data: result.1))
                }
            }

            for loadedItem in loadedItems.sorted(by: { $0.index < $1.index }) {
                if let data = loadedItem.data {
                    let didSave = await saveImportedPhotoData(data)
                    if !didSave { failures += 1 }
                } else {
                    failures += 1
                }
                completedImportCount += 1
            }
        }

        return failures
    }

    private var cancellables = Set<AnyCancellable>()
    private var pendingImportItems: [PhotosPickerItem] = []
    private var importTask: Task<Void, Never>?
}


#if DEBUG
// UI tests must never modify the real roll or its guide preferences.
private extension AppViewModel {
    static func testRoll() -> PhotoLibraryStore {
        let name = "NokoriUITests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        let store = PhotoLibraryStore(
            userDefaults: defaults, fileManager: .default,
            baseDirectoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(name)
        )
        if ProcessInfo.processInfo.arguments.contains("-seed-frames") {
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 120))
            for color in [UIColor.systemMint, UIColor.systemPurple, UIColor.systemOrange] {
                let data = renderer.pngData { context in
                    color.setFill()
                    context.fill(CGRect(x: 0, y: 0, width: 80, height: 120))
                }
                _ = try? store.saveImageData(data, sourceType: .captured)
            }
        }
        return store
    }
}
#endif
