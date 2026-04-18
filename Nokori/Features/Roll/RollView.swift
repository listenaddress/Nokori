//
//  RollView.swift
//  Nokori
//

import PhotosUI
import SwiftUI
import UIKit

struct RollView: View {
    private static let previewAspectRatio: CGFloat = MediaLayoutSpec.standardPortraitAspectRatio
    private static let gridSpacing: CGFloat = 12
    private static let gridSideInset: CGFloat = 0
    private static let bottomBarClearance: CGFloat = 110
    private static let gridColumnCount = 2
    private static let thumbnailMaxPixelSize: CGFloat = 512
    private static let tileCornerRadius: CGFloat = 16

    private struct ReelDraft: Identifiable {
        let id = UUID()
        let frames: [ReelSelectedFrame]
    }

    @ObservedObject var viewModel: AppViewModel
    @Environment(\.displayScale) private var displayScale
    @State private var selectedPickerItems: [PhotosPickerItem] = []
    @State private var pendingImportItems: [PhotosPickerItem] = []
    @State private var isImportingPhotos = false
    @State private var isSelectingForReel = false
    @State private var selectedReelPhotoIDs = Set<UUID>()
    @State private var reelDraft: ReelDraft?

    var body: some View {
        GeometryReader { proxy in
            let contentWidth = max(proxy.size.width - 32, 0)

            ZStack {
                Color(red: 0.97, green: 0.96, blue: 0.94)
                    .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        if viewModel.photos.isEmpty {
                            emptyState
                        } else {
                            grid(availableWidth: contentWidth)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 24)
                    .padding(.bottom, Self.bottomBarClearance)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            createReelBar
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .background(.ultraThinMaterial)
        }
        .onChange(of: selectedPickerItems) { _, newItems in
            enqueueImports(newItems)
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
                        if isSelectingForReel {
                            clearReelSelection()
                        } else {
                            isSelectingForReel = true
                        }
                    }
                } label: {
                    Text(isSelectingForReel ? "Clear" : "Select for reel")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black.opacity(0.75))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            isSelectingForReel
                            ? Color.gray.opacity(0.18)
                            : Color(red: 0.86, green: 0.82, blue: 0.97),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)

                PhotosPicker(selection: $selectedPickerItems, maxSelectionCount: nil, matching: .images) {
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

    private func grid(availableWidth: CGFloat) -> some View {
        let tileWidth = gridTileWidth(for: max(availableWidth - (Self.gridSideInset * 2), 0))
        let tileHeight = tileWidth / Self.previewAspectRatio

        return VStack(spacing: Self.gridSpacing) {
            ForEach(photoRows.indices, id: \.self) { rowIndex in
                HStack(alignment: .top, spacing: Self.gridSpacing) {
                    ForEach(photoRows[rowIndex]) { photo in
                        photoTileButton(
                            photo,
                            tileWidth: tileWidth,
                            tileHeight: tileHeight
                        )
                    }

                    if photoRows[rowIndex].count < Self.gridColumnCount {
                        ForEach(photoRows[rowIndex].count..<Self.gridColumnCount, id: \.self) { _ in
                            Color.clear
                                .frame(width: tileWidth, height: tileHeight)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, Self.gridSideInset)
    }

    private var photoRows: [[AppPhoto]] {
        stride(from: 0, to: viewModel.photos.count, by: Self.gridColumnCount).map { startIndex in
            let endIndex = min(startIndex + Self.gridColumnCount, viewModel.photos.count)
            return Array(viewModel.photos[startIndex..<endIndex])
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
    private func tile(for photo: AppPhoto, maxPixelSize: CGFloat) -> some View {
        if let image = viewModel.image(for: photo, maxPixelSize: maxPixelSize) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.gray.opacity(0.2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay {
                    Image(systemName: "photo")
                }
        }
    }

    private func photoTileButton(_ photo: AppPhoto, tileWidth: CGFloat, tileHeight: CGFloat) -> some View {
        Button {
            if isSelectingForReel {
                toggleReelSelection(photoID: photo.id)
            } else {
                viewModel.setOverlay(photoID: photo.id)
                viewModel.selectedTab = .capture
            }
        } label: {
            ZStack {
                tile(for: photo, maxPixelSize: Self.thumbnailMaxPixelSize * displayScale)
            }
            .frame(width: tileWidth, height: tileHeight)
            .clipShape(RoundedRectangle(cornerRadius: Self.tileCornerRadius, style: .continuous))
            .overlay(alignment: .topLeading) {
                if isSelectingForReel {
                    reelSelectionBadge(isSelected: selectedReelPhotoIDs.contains(photo.id))
                        .padding(10)
                } else if viewModel.selectedOverlayPhotoID == photo.id {
                    Text("Overlay")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.65), in: Capsule())
                        .padding(10)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Self.tileCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func gridTileWidth(for availableWidth: CGFloat) -> CGFloat {
        let totalSpacing = Self.gridSpacing * CGFloat(Self.gridColumnCount - 1)
        return max((availableWidth - totalSpacing) / CGFloat(Self.gridColumnCount), 0)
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
        if isSelectingForReel, !selectedReelPhotoIDs.isEmpty {
            return "Create reel (\(selectedReelPhotoIDs.count))"
        }
        return "Create reel"
    }

    @ViewBuilder
    private func reelSelectionBadge(isSelected: Bool) -> some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.title3.weight(.bold))
            .foregroundStyle(isSelected ? .white : .white.opacity(0.95))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }

    @MainActor
    private func enqueueImports(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        pendingImportItems.append(contentsOf: items)
        selectedPickerItems = []
        guard !isImportingPhotos else { return }

        isImportingPhotos = true
        Task {
            await processPendingImports()
        }
    }

    private func processPendingImports() async {
        var hadFailure = false

        while true {
            let batch = await MainActor.run { () -> [PhotosPickerItem] in
                guard !pendingImportItems.isEmpty else { return [] }
                let currentBatch = pendingImportItems
                pendingImportItems.removeAll()
                return currentBatch
            }

            guard !batch.isEmpty else { break }

            let failedInBatch = await importBatch(batch)
            hadFailure = hadFailure || failedInBatch
        }

        await MainActor.run {
            isImportingPhotos = false
            if hadFailure {
                viewModel.toastMessage = "Some photos could not be imported."
            }
        }
    }

    private func importBatch(_ items: [PhotosPickerItem]) async -> Bool {
        let maxConcurrentLoads = min(3, max(items.count, 1))
        var iterator = items.makeIterator()
        var didFail = false

        await withTaskGroup(of: Data?.self) { group in
            for _ in 0..<maxConcurrentLoads {
                guard let next = iterator.next() else { break }
                group.addTask {
                    do {
                        return try await next.loadTransferable(type: Data.self)
                    } catch {
                        return nil
                    }
                }
            }

            while let data = await group.next() {
                if let data {
                    await MainActor.run {
                        viewModel.saveImportedPhotoData(data)
                    }
                } else {
                    didFail = true
                }

                if let next = iterator.next() {
                    group.addTask {
                        do {
                            return try await next.loadTransferable(type: Data.self)
                        } catch {
                            return nil
                        }
                    }
                }
            }
        }

        return didFail
    }

    private func toggleReelSelection(photoID: UUID) {
        if selectedReelPhotoIDs.contains(photoID) {
            selectedReelPhotoIDs.remove(photoID)
        } else {
            selectedReelPhotoIDs.insert(photoID)
        }
    }

    private func clearReelSelection() {
        selectedReelPhotoIDs.removeAll()
        isSelectingForReel = false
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
