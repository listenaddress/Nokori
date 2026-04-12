//
//  AppViewModel.swift
//  Nokori
//

import Foundation
import SwiftUI
import UIKit
import Combine

@MainActor
final class AppViewModel: ObservableObject {
    enum Tab {
        case capture
        case roll
    }

    @Published private(set) var photos: [AppPhoto] = []
    @Published var selectedOverlayPhotoID: UUID?
    @Published var selectedTab: Tab = .capture
    @Published var toastMessage: String?

    let store: PhotoLibraryStore
    let cameraController: CameraSessionController

    init() {
        let store = PhotoLibraryStore()
        let cameraController = CameraSessionController()
        self.store = store
        self.cameraController = cameraController
        self.photos = store.photos
        self.selectedOverlayPhotoID = store.latestCapturedPhoto?.id
        bindStore()
    }

    init(store: PhotoLibraryStore, cameraController: CameraSessionController) {
        self.store = store
        self.cameraController = cameraController
        self.photos = store.photos
        self.selectedOverlayPhotoID = store.latestCapturedPhoto?.id
        bindStore()
    }

    var selectedOverlayPhoto: AppPhoto? {
        guard let selectedOverlayPhotoID else { return nil }
        return photos.first(where: { $0.id == selectedOverlayPhotoID })
    }

    func image(for photo: AppPhoto) -> UIImage? {
        store.image(for: photo)
    }

    func fileURL(for photo: AppPhoto) -> URL {
        store.fileURL(for: photo)
    }

    func setOverlay(photoID: UUID?) {
        selectedOverlayPhotoID = photoID
    }

    func saveCapturedPhotoData(_ data: Data) {
        do {
            let photo = try store.saveImageData(data, sourceType: .captured)
            selectedOverlayPhotoID = photo.id
        } catch {
            toastMessage = "Could not save captured photo."
        }
    }

    func saveImportedUIImage(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.9) else {
            toastMessage = "Could not prepare imported image."
            return
        }

        do {
            _ = try store.saveImageData(data, sourceType: .imported)
        } catch {
            toastMessage = "Could not import image."
        }
    }

    func consumeToastMessage() -> String? {
        defer { toastMessage = nil }
        return toastMessage
    }

    private func bindStore() {
        store.$photos
            .receive(on: RunLoop.main)
            .sink { [weak self] updatedPhotos in
                guard let self else { return }
                self.photos = updatedPhotos
                if self.selectedOverlayPhotoID == nil {
                    self.selectedOverlayPhotoID = self.store.latestCapturedPhoto?.id
                }
            }
            .store(in: &cancellables)
    }

    private var cancellables = Set<AnyCancellable>()
}
