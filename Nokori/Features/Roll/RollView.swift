//
//  RollView.swift
//  Nokori
//

import PhotosUI
import SwiftUI
import UIKit

struct RollView: View {
    private struct ReelDraft: Identifiable {
        let id = UUID()
        let frames: [ReelSelectedFrame]
    }

    @ObservedObject var viewModel: AppViewModel
    @State private var selectedPickerItem: PhotosPickerItem?
    @State private var isSelectingForReel = false
    @State private var selectedReelPhotoIDs = Set<UUID>()
    @State private var reelDraft: ReelDraft?

    private let columns = [GridItem(.adaptive(minimum: 116), spacing: 10)]

    var body: some View {
        ZStack {
            Color(red: 0.97, green: 0.96, blue: 0.94)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if viewModel.photos.isEmpty {
                        emptyState
                    } else {
                        grid
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 24)
                .padding(.bottom, 16)
            }
        }
        .safeAreaInset(edge: .bottom) {
            createReelBar
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .background(.ultraThinMaterial)
        }
        .onChange(of: selectedPickerItem) { _, newValue in
            guard let newValue else { return }
            Task {
                await importPhoto(from: newValue)
            }
        }
        .fullScreenCover(item: $reelDraft) { draft in
            ReelTimelapseEditorView(frames: draft.frames) {
                reelDraft = nil
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Text("Your frames")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.black.opacity(0.82))

                Spacer()

                Button {
                    withAnimation(.snappy(duration: 0.18)) {
                        isSelectingForReel.toggle()
                        if !isSelectingForReel {
                            selectedReelPhotoIDs.removeAll()
                        }
                    }
                } label: {
                    Text(isSelectingForReel ? "Done" : "Select")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black.opacity(0.75))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(red: 0.86, green: 0.82, blue: 0.97), in: Capsule())
                }
                .buttonStyle(.plain)

                PhotosPicker(selection: $selectedPickerItem, matching: .images) {
                    Label("Add", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black.opacity(0.75))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(red: 0.70, green: 0.93, blue: 0.77), in: Capsule())
                }
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(viewModel.photos) { photo in
                Button {
                    if isSelectingForReel {
                        toggleReelSelection(photoID: photo.id)
                    } else {
                        viewModel.setOverlay(photoID: photo.id)
                        viewModel.selectedTab = .capture
                    }
                } label: {
                    ZStack(alignment: .topLeading) {
                        tile(for: photo)
                        if isSelectingForReel {
                            reelSelectionBadge(isSelected: selectedReelPhotoIDs.contains(photo.id))
                                .padding(8)
                        } else if viewModel.selectedOverlayPhotoID == photo.id {
                            Text("Overlay")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.65), in: Capsule())
                                .padding(8)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("No frames yet.")
                .font(.headline)
            Text("Take your first photo in Capture, or import one from your library.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.86, green: 0.89, blue: 1.0), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func tile(for photo: AppPhoto) -> some View {
        let tint = tileTint(for: photo.sourceType)

        VStack(spacing: 0) {
            if let image = viewModel.image(for: photo) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 138)
                    .clipped()
            } else {
                Color.gray.opacity(0.2)
                    .frame(height: 138)
                    .overlay {
                        Image(systemName: "photo")
                    }
            }

            HStack {
                Text(photo.sourceType == .captured ? "Captured" : "Imported")
                    .font(.caption.weight(.semibold))
                Spacer()
            }
            .foregroundStyle(.black.opacity(0.72))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(tint)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.black.opacity(0.10), lineWidth: 1)
        )
    }

    private func tileTint(for sourceType: AppPhoto.SourceType) -> Color {
        switch sourceType {
        case .captured:
            return Color(red: 0.97, green: 0.83, blue: 0.56)
        case .imported:
            return Color(red: 0.82, green: 0.88, blue: 0.96)
        }
    }

    private var createReelBar: some View {
        VStack(spacing: 8) {
            Button {
                createReelFromSelectedPhotos()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "film.stack")
                    Text(createReelButtonTitle)
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.black.opacity(0.78))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    isCreateReelEnabled
                    ? Color(red: 0.86, green: 0.82, blue: 0.97)
                    : Color.gray.opacity(0.22),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(!isCreateReelEnabled)

            if isSelectingForReel {
                Text("Selected \(selectedReelPhotoIDs.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var isCreateReelEnabled: Bool {
        isSelectingForReel && !selectedReelPhotoIDs.isEmpty
    }

    private var createReelButtonTitle: String {
        if !isSelectingForReel {
            return "Select photos to create reel"
        }
        if selectedReelPhotoIDs.isEmpty {
            return "Create reel"
        }
        return "Create reel (\(selectedReelPhotoIDs.count))"
    }

    @ViewBuilder
    private func reelSelectionBadge(isSelected: Bool) -> some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3.weight(.bold))
            .foregroundStyle(isSelected ? .white : .white.opacity(0.95))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }

    private func importPhoto(from item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data) else {
                viewModel.toastMessage = "Unable to import that image."
                return
            }

            await MainActor.run {
                viewModel.saveImportedUIImage(image)
            }
        } catch {
            await MainActor.run {
                viewModel.toastMessage = "Import failed. Try another image."
            }
        }
    }

    private func toggleReelSelection(photoID: UUID) {
        if selectedReelPhotoIDs.contains(photoID) {
            selectedReelPhotoIDs.remove(photoID)
        } else {
            selectedReelPhotoIDs.insert(photoID)
        }
    }

    private func createReelFromSelectedPhotos() {
        let selectedPhotos = viewModel.photos
            .filter { selectedReelPhotoIDs.contains($0.id) }
            .sorted { $0.createdAt < $1.createdAt }

        let frames = selectedPhotos.compactMap { photo -> ReelSelectedFrame? in
            let fileURL = viewModel.fileURL(for: photo)
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                return nil
            }
            return ReelSelectedFrame(id: photo.id.uuidString, photoURL: fileURL)
        }

        guard !frames.isEmpty else {
            viewModel.toastMessage = "Could not load selected photos."
            return
        }

        reelDraft = ReelDraft(frames: frames)
    }
}
