//
//  CaptureView.swift
//  Nokori
//

import SwiftUI

struct CaptureView: View {
    private static let previewAspectRatio: CGFloat = MediaLayoutSpec.standardPortraitAspectRatio
    private static let stageHorizontalPadding: CGFloat = MediaLayoutSpec.stageHorizontalPadding
    private static let stageBottomSpacing: CGFloat = 16
    private static let controlsAreaHeight: CGFloat = 57
    private static let controlsBottomPadding: CGFloat = 4
    private static let captureButtonOuterSize: CGFloat = 57
    private static let captureButtonInnerSize: CGFloat = 46

    private struct CaptureLayout {
        let stageSize: CGSize
        let controlsBottomPadding: CGFloat
    }

    @ObservedObject var viewModel: AppViewModel
    @State private var showOverlayPicker = false
    @State private var isCapturing = false

    var body: some View {
        GeometryReader { proxy in
            let layout = makeLayout(for: proxy.size, safeAreaInsets: proxy.safeAreaInsets)

            ZStack {
                Color.black
                    .ignoresSafeArea()

                VStack(spacing: Self.stageBottomSpacing) {
                    captureStage(layout: layout)
                    controlsLayer(bottomPadding: layout.controlsBottomPadding)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .sheet(isPresented: $showOverlayPicker) {
            OverlayPickerView(viewModel: viewModel)
                .presentationDetents([.medium, .large])
        }
        .onAppear {
            viewModel.cameraController.requestAccessAndConfigureIfNeeded()
            viewModel.cameraController.startSession()
        }
        .onDisappear {
            viewModel.cameraController.stopSession()
        }
    }

    private func captureStage(layout: CaptureLayout) -> some View {
        ZStack {
            cameraLayer
            overlayLayer
        }
        .frame(width: layout.stageSize.width, height: layout.stageSize.height)
        .clipShape(RoundedRectangle(cornerRadius: MediaLayoutSpec.stageCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: MediaLayoutSpec.stageCornerRadius, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 1)
        }
    }

    private var cameraLayer: some View {
        Group {
            if viewModel.cameraController.isAuthorized {
                CameraPreviewView(session: viewModel.cameraController.session)
            } else {
                Color.black
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "camera.fill")
                            Text(viewModel.cameraController.errorMessage ?? "Allow camera access to start.")
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 20)
                        }
                        .foregroundStyle(.white.opacity(0.85))
                    }
            }
        }
    }

    private var overlayLayer: some View {
        Group {
            if let overlayPhoto = viewModel.selectedOverlayPhoto,
               let overlayImage = viewModel.image(for: overlayPhoto) {
                Image(uiImage: overlayImage)
                    .resizable()
                    .scaledToFill()
                    .opacity(0.4)
                    .allowsHitTesting(false)
            }
        }
    }

    private func controlsLayer(bottomPadding: CGFloat) -> some View {
        ZStack {
            captureButton
        }
        .frame(height: Self.controlsAreaHeight)
        .frame(maxWidth: .infinity)
        .padding(.bottom, bottomPadding)
    }

    private var captureButton: some View {
        Button {
            guard !isCapturing else { return }
            isCapturing = true
            viewModel.cameraController.capturePhoto { result in
                switch result {
                case .success(let data):
                    viewModel.saveCapturedPhotoData(data)
                case .failure:
                    viewModel.toastMessage = "Capture failed. Try again."
                }
                isCapturing = false
            }
        } label: {
            ZStack {
                Circle()
                    .stroke(.white, lineWidth: 4)
                    .frame(
                        width: Self.captureButtonOuterSize,
                        height: Self.captureButtonOuterSize
                    )
                Circle()
                    .fill(isCapturing ? Color.white.opacity(0.5) : .white)
                    .frame(
                        width: Self.captureButtonInnerSize,
                        height: Self.captureButtonInnerSize
                    )
            }
            .shadow(color: .black.opacity(0.35), radius: 8, y: 6)
        }
        .buttonStyle(.plain)
    }

    private func makeLayout(for containerSize: CGSize, safeAreaInsets: EdgeInsets) -> CaptureLayout {
        let maxWidth = max(containerSize.width - (Self.stageHorizontalPadding * 2), 1)
        let reservedHeight = Self.stageBottomSpacing
            + Self.controlsAreaHeight
            + safeAreaInsets.bottom
            + Self.controlsBottomPadding
        let maxHeight = max(containerSize.height - reservedHeight, 1)
        let heightFromWidth = maxWidth / Self.previewAspectRatio

        let stageSize: CGSize
        if heightFromWidth <= maxHeight {
            stageSize = CGSize(width: maxWidth, height: heightFromWidth)
        } else {
            stageSize = CGSize(width: maxHeight * Self.previewAspectRatio, height: maxHeight)
        }

        return CaptureLayout(
            stageSize: stageSize,
            controlsBottomPadding: safeAreaInsets.bottom + Self.controlsBottomPadding
        )
    }
}
