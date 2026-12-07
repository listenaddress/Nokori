//
//  RollView.swift
//  Nokori
//

import PhotosUI
import SwiftUI

struct RollView: View {
    private static let previewAspectRatio = MediaLayoutSpec.standardPortraitAspectRatio
    private static let gridSpacing: CGFloat = 8
    private static let thumbnailMaxPixelSize: CGFloat = 420

    private struct ReelDraft: Identifiable {
        let id = UUID()
        let frames: [ReelSelectedFrame]
    }

    @ObservedObject var viewModel: AppViewModel
    @State private var inspectedPhoto: AppPhoto?
    @Environment(\.displayScale) private var displayScale

    @State private var selectedPickerItems: [PhotosPickerItem] = []
    @State private var isSelectingForReel = false
    @State private var selectedReelPhotoIDs: [UUID] = []
    @State private var playbackOrder = ReelFrameOrder.chronological
    @State private var reelDraft: ReelDraft?
    @State private var photoPendingDeletion: AppPhoto?

    private let columns = [
        GridItem(.adaptive(minimum: 104, maximum: 180), spacing: Self.gridSpacing)
    ]

    var body: some View {
        ZStack {
            NokoriTheme.canvas
                .ignoresSafeArea()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if viewModel.photoLibraryLoadFailed {
                        loadFailureState
                    } else if viewModel.isLoadingPhotos {
                        loadingState
                    } else if viewModel.photos.isEmpty {
                        emptyState
                    } else {
                        if isSelectingForReel { helperText }
                        photoGrid
                    }
                }
                .frame(maxWidth: 860)
                .padding(.horizontal, NokoriTheme.pageInset)
                .padding(.top, 8)
                .padding(.bottom, isSelectingForReel ? 12 : 28)
                .frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            navigationHeader
                .frame(maxWidth: 860)
                .padding(.horizontal, NokoriTheme.pageInset)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .background(NokoriTheme.canvas)
        }
        .sheet(item: $inspectedPhoto) { photo in
            FrameBrowser(viewModel: viewModel, initialPhoto: photo)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isSelectingForReel {
                createReelBar
                    .transition(.opacity)
            } else if !viewModel.photos.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack { importControl; Spacer(); selectionControls }
                    VStack { importControl; selectionControls }
                }
                .frame(maxWidth: 860)
                .padding(.horizontal, NokoriTheme.pageInset)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
            }
        }
        .onChange(of: selectedPickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            viewModel.enqueueImports(newItems)
            selectedPickerItems = []
        }
        .fullScreenCover(item: $reelDraft) { draft in
            ReelTimelapseEditorView(frames: draft.frames) {
                reelDraft = nil
            }
        }
        .confirmationDialog(
            "Delete this frame?",
            isPresented: Binding(
                get: { photoPendingDeletion != nil },
                set: { if !$0 { photoPendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: photoPendingDeletion
        ) { photo in
            Button("Delete frame", role: .destructive) {
                delete(photo)
            }
            Button("Cancel", role: .cancel) {
                photoPendingDeletion = nil
            }
        } message: { _ in
            Text("This removes the frame from Nokori. A copy already saved in Photos is not affected.")
        }
    }

    private var navigationHeader: some View {
        HStack(spacing: 12) {
            if isSelectingForReel {
                selectionControls
            } else {
                Text("Roll")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                if !viewModel.photos.isEmpty {
                    Text(viewModel.photos.count, format: .number)
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(NokoriTheme.secondaryInk)
                }
                Spacer(minLength: 4)
                Button {
                    viewModel.selectedTab = .capture
                } label: {
                    Label("Camera", systemImage: "camera")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .nokoriCapsuleSurface(shadow: false)
                }
                .buttonStyle(NokoriPressableButtonStyle())
                .accessibilityIdentifier("roll.openCapture")
            }
        }
        .foregroundStyle(NokoriTheme.ink)
    }

    @ViewBuilder
    private var selectionControls: some View {
        if !viewModel.photos.isEmpty {
            Button {
                if isSelectingForReel {
                    clearReelSelection()
                } else {
                    isSelectingForReel = true
                }
            } label: {
                Text(isSelectingForReel ? "Cancel" : "Make a reel")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NokoriTheme.ink.opacity(0.78))
                    .padding(.horizontal, 14)
                    .frame(minHeight: NokoriTheme.minimumTapTarget)
                    .background(isSelectingForReel ? NokoriTheme.surface : NokoriTheme.lavender, in: Capsule())
            }
            .buttonStyle(NokoriPressableButtonStyle())
            .accessibilityIdentifier("roll.select")
            .accessibilityHint(isSelectingForReel ? "Clears the current selection" : "Lets you choose frames for a reel")

            if isSelectingForReel {
                Spacer()
                Button(selectedReelPhotoIDs.count == viewModel.photos.count ? "Clear all" : "Select all") {
                    if selectedReelPhotoIDs.count == viewModel.photos.count {
                        selectedReelPhotoIDs.removeAll()
                    } else {
                        let existing = Set(selectedReelPhotoIDs)
                        selectedReelPhotoIDs += viewModel.photos.map(\.id).filter { !existing.contains($0) }
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(NokoriTheme.secondaryInk)
                .frame(minHeight: NokoriTheme.minimumTapTarget)
                .buttonStyle(NokoriPressableButtonStyle())
            }
        }
    }

    private var importControl: some View {
        let isImporting = viewModel.isImportingPhotos
        let completedCount = viewModel.completedImportCount
        let totalCount = viewModel.totalImportCount
        let ink = NokoriTheme.ink
        let mint = NokoriTheme.mint
        let hairline = NokoriTheme.hairline
        let minimumTapTarget = NokoriTheme.minimumTapTarget

        return PhotosPicker(
            selection: $selectedPickerItems,
            maxSelectionCount: nil,
            selectionBehavior: .ordered,
            matching: .images
        ) {
            HStack(spacing: 7) {
                if isImporting {
                    ProgressView()
                        .controlSize(.small)
                        .tint(ink)
                    Text("Importing \(completedCount)/\(totalCount)")
                        .monospacedDigit()
                } else {
                    Image(systemName: "plus")
                    Text("Add frames")
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ink.opacity(0.78))
            .padding(.horizontal, 14)
            .frame(minHeight: minimumTapTarget)
            .background(mint, in: Capsule())
            .overlay {
                Capsule().stroke(hairline, lineWidth: 1)
            }
        }
        .buttonStyle(NokoriPressableButtonStyle())
        .disabled(viewModel.isLoadingPhotos || viewModel.photoLibraryLoadFailed)
        .accessibilityHint(
            viewModel.photoLibraryLoadFailed
                ? "Retry loading your roll before importing frames"
                : viewModel.isLoadingPhotos
                    ? "Wait for your roll to finish loading"
                    : "Imports one or more images from Photos"
        )
        .accessibilityIdentifier("roll.addFrames")
    }

    private var helperText: some View {
        Text("Choose at least two frames. The numbers show playback order.")
        .font(.footnote)
        .foregroundStyle(NokoriTheme.secondaryInk)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var photoGrid: some View {
        let orderByPhotoID = reelOrderByPhotoID

        let calendar = Calendar.current
        let days = Dictionary(grouping: viewModel.photos) { calendar.startOfDay(for: $0.createdAt) }
        return LazyVGrid(columns: columns, spacing: Self.gridSpacing) {
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                Section {
                    ForEach(days[day] ?? []) { photo in
                        photoTileButton(photo, reelOrder: orderByPhotoID[photo.id])
                    }
                } header: {
                    Text(day, format: .dateTime.weekday(.wide).month(.abbreviated).day().year())
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(NokoriTheme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(NokoriTheme.lavender.opacity(0.72))
                    .frame(width: 92, height: 112)
                    .rotationEffect(.degrees(6))
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(NokoriTheme.mint.opacity(0.92))
                    .frame(width: 92, height: 112)
                    .rotationEffect(.degrees(-5))
                Image(systemName: "photo")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(NokoriTheme.ink.opacity(0.68))
            }
            .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Start your roll")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(NokoriTheme.ink)
                Text("Take a photo with the camera or add one from Photos. Choose two or more frames to make a time-lapse.")
                    .font(.subheadline)
                    .foregroundStyle(NokoriTheme.secondaryInk)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }

            importControl
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 48)
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
                .tint(NokoriTheme.ink)
            Text("Loading your roll…")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(NokoriTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 54)
        .accessibilityElement(children: .combine)
    }

    private var loadFailureState: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(NokoriTheme.secondaryInk)
                .accessibilityHidden(true)
            Text("Your roll couldn’t be loaded")
                .font(.headline)
                .foregroundStyle(NokoriTheme.ink)
            Text("Try again when storage is available.")
                .font(.subheadline)
                .foregroundStyle(NokoriTheme.secondaryInk)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
            Button("Try again") {
                viewModel.retryPhotoLibraryLoad()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(NokoriTheme.ink)
            .padding(.horizontal, 16)
            .frame(minHeight: NokoriTheme.minimumTapTarget)
            .nokoriCapsuleSurface(shadow: false)
            .buttonStyle(NokoriPressableButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 42)
    }

    private func photoTileButton(_ photo: AppPhoto, reelOrder: Int?) -> some View {
        let isSelectedForReel = reelOrder != nil
        let isOverlay = viewModel.selectedOverlayPhotoID == photo.id

        return Button {
            if isSelectingForReel {
                toggleReelSelection(photoID: photo.id)
            } else {
                inspectedPhoto = photo
            }
        } label: {
            tile(for: photo)
                .aspectRatio(Self.previewAspectRatio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if isSelectingForReel {
                        reelSelectionBadge(order: reelOrder)
                            .padding(9)
                    } else if isOverlay {
                        Label("Guide", systemImage: "square.stack.3d.up.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(NokoriTheme.ink.opacity(0.78), in: Capsule())
                            .padding(9)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            isSelectedForReel ? NokoriTheme.ink.opacity(0.82) : NokoriTheme.hairline,
                            lineWidth: isSelectedForReel ? 2 : 1
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(NokoriPressableButtonStyle())
        .accessibilityLabel("Frame from \(photo.createdAt.formatted(date: .abbreviated, time: .shortened))")
        .accessibilityIdentifier("roll.frame")
        .accessibilityValue(tileAccessibilityValue(reelOrder: reelOrder, isOverlay: isOverlay))
        .accessibilityHint(isSelectingForReel ? "Toggles this frame in the reel" : "Opens a larger preview with guide, share and delete actions")
        .accessibilityAddTraits(isSelectedForReel ? .isSelected : [])
        .contextMenu {
            Button {
                viewModel.setOverlay(photoID: photo.id)
                viewModel.selectedTab = .capture
            } label: {
                Label("Pin as guide", systemImage: "square.stack.3d.up")
            }

            ShareLink(item: viewModel.fileURL(for: photo)) {
                Label("Share frame", systemImage: "square.and.arrow.up")
            }

            Button(role: .destructive) {
                photoPendingDeletion = photo
            } label: {
                Label("Delete frame", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func tile(for photo: AppPhoto) -> some View {
        NokoriPhotoThumbnail(
            fileURL: viewModel.fileURL(for: photo),
            maxPixelSize: Self.thumbnailMaxPixelSize * min(displayScale, 2)
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func reelSelectionBadge(order: Int?) -> some View {
        if let order {
            Text("\(order)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(NokoriTheme.ink.opacity(0.88), in: Circle())
                .overlay { Circle().stroke(.white.opacity(0.85), lineWidth: 1) }
        } else {
            Circle()
                .fill(.black.opacity(0.18))
                .frame(width: 28, height: 28)
                .overlay { Circle().stroke(.white.opacity(0.92), lineWidth: 1.5) }
        }
    }

    private var createReelBar: some View {
        VStack(spacing: 8) {
            HStack {
                Text("\(selectedReelPhotoIDs.count) selected")
                    .font(.subheadline.monospacedDigit())
                Spacer()
                Picker("Playback order", selection: $playbackOrder) {
                    ForEach(ReelFrameOrder.allCases, id: \.self) { order in
                        Text(order.rawValue).tag(order)
                    }
                }
                .pickerStyle(.menu)
                .tint(NokoriTheme.ink)
                .accessibilityIdentifier("roll.order")
            }
            Button(action: createReelFromSelectedPhotos) {
                HStack(spacing: 8) {
                    Image(systemName: "film.stack")
                    Text(createReelButtonTitle)
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(NokoriTheme.ink.opacity(0.82))
                .frame(maxWidth: .infinity)
                .frame(minHeight: 50)
                .background(
                    isCreateReelEnabled ? NokoriTheme.lavender : NokoriTheme.ink.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(NokoriTheme.hairline, lineWidth: 1)
                }
            }
            .buttonStyle(NokoriPressableButtonStyle())
            .disabled(!isCreateReelEnabled)
            .accessibilityHint(isCreateReelEnabled ? "Opens the reel editor" : "Select at least two frames")
            .accessibilityIdentifier("roll.createReel")
        }
        .padding(.horizontal, NokoriTheme.pageInset)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(NokoriTheme.hairline)
                .frame(height: 1)
        }
    }

    private var orderedSelectedPhotos: [AppPhoto] {
        guard !selectedReelPhotoIDs.isEmpty else { return [] }
        let byID = Dictionary(uniqueKeysWithValues: viewModel.photos.map { ($0.id, $0) })
        let selectedPhotos = selectedReelPhotoIDs.compactMap { byID[$0] }
        let photosByID = Dictionary(uniqueKeysWithValues: selectedPhotos.map { ($0.id.uuidString, $0) })
        let orderItems = selectedPhotos.enumerated().map { index, photo in
            ReelFrameOrderItem(
                id: photo.id.uuidString,
                captureDate: photo.createdAt,
                selectionIndex: index
            )
        }

        return playbackOrder.ordered(orderItems).compactMap { photosByID[$0.id] }
    }

    private var reelOrderByPhotoID: [UUID: Int] {
        Dictionary(
            uniqueKeysWithValues: orderedSelectedPhotos.enumerated().map { index, photo in
                (photo.id, index + 1)
            }
        )
    }

    private var isCreateReelEnabled: Bool {
        selectedReelPhotoIDs.count >= 2
    }

    private var createReelButtonTitle: String {
        switch selectedReelPhotoIDs.count {
        case 0:
            return "Choose at least 2 frames"
        case 1:
            return "Choose 1 more frame"
        default:
            return "Preview reel"
        }
    }

    private func tileAccessibilityValue(reelOrder: Int?, isOverlay: Bool) -> String {
        if isSelectingForReel {
            if let reelOrder {
                return "Selected, frame \(reelOrder) of \(selectedReelPhotoIDs.count)"
            }
            return "Not selected"
        }
        if isOverlay {
            return "Current alignment guide"
        }
        return ""
    }

    private func toggleReelSelection(photoID: UUID) {
        if selectedReelPhotoIDs.contains(photoID) {
            selectedReelPhotoIDs.removeAll { $0 == photoID }
        } else {
            selectedReelPhotoIDs.append(photoID)
        }
    }

    private func clearReelSelection() {
        selectedReelPhotoIDs.removeAll()
        isSelectingForReel = false
    }

    private func createReelFromSelectedPhotos() {
        guard isCreateReelEnabled else { return }

        let frames = orderedSelectedPhotos.compactMap { photo -> ReelSelectedFrame? in
            let fileURL = viewModel.fileURL(for: photo)
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                return nil
            }
            return ReelSelectedFrame(id: photo.id.uuidString, photoURL: fileURL)
        }

        guard frames.count == selectedReelPhotoIDs.count else {
            viewModel.toastMessage = "A selected frame is missing. Check your selection and try again."
            return
        }

        reelDraft = ReelDraft(frames: frames)
    }

    private func delete(_ photo: AppPhoto) {
        photoPendingDeletion = nil
        if viewModel.delete(photo: photo) {
            selectedReelPhotoIDs.removeAll { $0 == photo.id }
            if viewModel.photos.isEmpty { clearReelSelection() }
        }
    }
}

// Keep browsing separate from guide selection so inspecting a shot never changes the camera.
private struct FrameBrowser: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selection: UUID
    @State private var confirmingDelete = false
    @State private var deleteFailed = false

    init(viewModel: AppViewModel, initialPhoto: AppPhoto) {
        self.viewModel = viewModel
        _selection = State(initialValue: initialPhoto.id)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(viewModel.photos) { photo in
                    NokoriPhotoThumbnail(fileURL: viewModel.fileURL(for: photo), maxPixelSize: 2048, contentMode: .fit)
                        .tag(photo.id)
                        .accessibilityLabel("Frame from \(photo.createdAt.formatted())")
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color.black)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if let photo = currentPhoto {
                    ToolbarItem(placement: .principal) {
                        VStack {
                            Text(photo.createdAt, style: .date).font(.headline)
                            Text(photo.createdAt, style: .time).font(.caption)
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: viewModel.fileURL(for: photo))
                            .accessibilityLabel("Share frame")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let photo = currentPhoto {
                    HStack {
                        Button {
                            viewModel.setOverlay(photoID: photo.id)
                            dismiss()
                            viewModel.selectedTab = .capture
                        } label: {
                            Label("Pin as guide", systemImage: "square.stack.3d.up")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(NokoriTheme.mint, in: Capsule())
                                .foregroundStyle(NokoriTheme.ink)
                        }
                        .accessibilityIdentifier("frame.useGuide")
                        Button(role: .destructive) { confirmingDelete = true } label: {
                            Image(systemName: "trash").frame(width: 48, height: 48)
                        }
                        .accessibilityLabel("Delete frame")
                        .confirmationDialog("Delete this frame?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                            Button("Delete frame", role: .destructive) { remove(photo) }
                        } message: {
                            Text("This removes the frame from Nokori. Copies in Photos are unaffected.")
                        }
                    }
                    .padding()
                    .background(.regularMaterial)
                }
            }
            .alert("Couldn’t delete this frame", isPresented: $deleteFailed) {
                Button("OK", role: .cancel) {}
            }
        }
        .preferredColorScheme(.dark)
    }

    private var currentPhoto: AppPhoto? {
        viewModel.photos.first { $0.id == selection }
    }

    private func remove(_ photo: AppPhoto) {
        let index = viewModel.photos.firstIndex(of: photo) ?? 0
        guard viewModel.delete(photo: photo) else {
            deleteFailed = true
            return
        }
        if viewModel.photos.isEmpty {
            dismiss()
        } else {
            selection = viewModel.photos[min(index, viewModel.photos.count - 1)].id
        }
    }
}
