//
//  OverlayPickerView.swift
//  Nokori
//

import SwiftUI

struct OverlayPickerView: View {
    private static let thumbnailAspectRatio = MediaLayoutSpec.standardPortraitAspectRatio

    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    private let columns = [
        GridItem(.adaptive(minimum: 118, maximum: 180), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    guideOption(.latest, title: "Latest capture", detail: "Update the guide after every shot.", icon: "arrow.triangle.2.circlepath")
                    guideOption(.off, title: "No guide", detail: "Keep the camera clear between shots.", icon: "eye.slash")

                    if viewModel.photoLibraryLoadFailed {
                        loadFailureState
                    } else if viewModel.isLoadingPhotos {
                        loadingState
                    } else if viewModel.photos.isEmpty {
                        emptyState
                    } else {
                        intro
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(viewModel.photos) { photo in
                                photoButton(photo)
                            }
                        }
                    }
                }
                .padding(NokoriTheme.pageInset)
            }
            .background(NokoriTheme.canvas.ignoresSafeArea())
            .navigationTitle("Alignment guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationBackground(NokoriTheme.canvas)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Pin a frame")
                .font(.headline)
                .foregroundStyle(NokoriTheme.ink)
            Text("Keep the same guide across shots. It only appears in the preview.")
                .font(.subheadline)
                .foregroundStyle(NokoriTheme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func guideOption(_ choice: AppViewModel.Guide, title: String, detail: String, icon: String) -> some View {
        let isSelected = viewModel.guide == choice

        return Button {
            viewModel.setGuide(choice)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(NokoriTheme.secondaryInk)
                }

                Spacer()

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(NokoriTheme.ink)
                }
            }
            .foregroundStyle(NokoriTheme.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
            .nokoriControlSurface(isSelected: isSelected, shadow: false)
        }
        .buttonStyle(NokoriPressableButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(choice == .off ? "guide.off" : "guide.latest")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.stack")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(NokoriTheme.secondaryInk)
            Text("Take a photo or import one from Photos to use as a guide.")
                .font(.subheadline)
                .foregroundStyle(NokoriTheme.secondaryInk)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
            Button("Open roll") {
                dismiss()
                viewModel.selectedTab = .roll
            }
            .buttonStyle(.borderedProminent)
            .tint(NokoriTheme.ink)
            .accessibilityIdentifier("guide.openRoll")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(NokoriTheme.ink)
            Text("Loading saved frames…")
                .font(.subheadline)
                .foregroundStyle(NokoriTheme.secondaryInk)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .accessibilityElement(children: .combine)
    }

    private var loadFailureState: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(NokoriTheme.secondaryInk)
                .accessibilityHidden(true)
            Text("Saved frames couldn’t be loaded")
                .font(.headline)
                .foregroundStyle(NokoriTheme.ink)
            Text("Try loading your roll again.")
                .font(.subheadline)
                .foregroundStyle(NokoriTheme.secondaryInk)
                .multilineTextAlignment(.center)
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
        .padding(.vertical, 28)
    }

    private func photoButton(_ photo: AppPhoto) -> some View {
        let isSelected = viewModel.guide == .pinned(photo.id)

        return Button {
            viewModel.setOverlay(photoID: photo.id)
            dismiss()
        } label: {
            thumbnail(photo)
                .overlay(alignment: .bottomLeading) {
                    Text(photo.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                }
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(alignment: .topTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, NokoriTheme.ink)
                            .font(.title3)
                            .padding(8)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(
                            isSelected ? NokoriTheme.ink.opacity(0.76) : NokoriTheme.hairline,
                            lineWidth: isSelected ? 2 : 1
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(NokoriPressableButtonStyle())
        .accessibilityLabel("Frame from \(photo.createdAt.formatted(date: .abbreviated, time: .shortened))")
        .accessibilityHint("Uses this frame as the camera alignment guide")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func thumbnail(_ photo: AppPhoto) -> some View {
        NokoriPhotoThumbnail(
            fileURL: viewModel.fileURL(for: photo),
            maxPixelSize: 360 * displayScale
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .aspectRatio(Self.thumbnailAspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
