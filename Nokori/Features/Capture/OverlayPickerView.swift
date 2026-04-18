//
//  OverlayPickerView.swift
//  Nokori
//

import SwiftUI

struct OverlayPickerView: View {
    private static let columnCount = 2
    private static let thumbnailAspectRatio: CGFloat = 5.0 / 6.0

    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    private let columns = Array(
        repeating: GridItem(.flexible(minimum: 0), spacing: 12),
        count: Self.columnCount
    )

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Button {
                        viewModel.setOverlay(photoID: nil)
                        dismiss()
                    } label: {
                        Label("No overlay", systemImage: "eye.slash")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.black.opacity(0.06))
                            )
                    }

                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(viewModel.photos) { photo in
                            Button {
                                viewModel.setOverlay(photoID: photo.id)
                                dismiss()
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    thumbnail(photo)
                                    if viewModel.selectedOverlayPhotoID == photo.id {
                                        Image(systemName: "checkmark.circle.fill")
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, Color.blue)
                                            .font(.title3)
                                            .padding(6)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Choose frame")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private func thumbnail(_ photo: AppPhoto) -> some View {
        if let image = viewModel.image(for: photo, maxPixelSize: max(100, 120) * displayScale) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(Self.thumbnailAspectRatio, contentMode: .fit)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.gray.opacity(0.2))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(Self.thumbnailAspectRatio, contentMode: .fit)
                .overlay {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}
