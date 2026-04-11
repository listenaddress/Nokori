//
//  OverlayPickerView.swift
//  Afterframe
//

import SwiftUI

struct OverlayPickerView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.adaptive(minimum: 90), spacing: 10)]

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

                    LazyVGrid(columns: columns, spacing: 10) {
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
        if let image = viewModel.image(for: photo) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 100, height: 120)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.gray.opacity(0.2))
                .frame(width: 100, height: 120)
                .overlay {
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                }
        }
    }
}
