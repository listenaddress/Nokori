//
//  CaptureView.swift
//  Afterframe
//

import SwiftUI

struct CaptureView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var showOverlayPicker = false
    @State private var isCapturing = false

    var body: some View {
        ZStack {
            cameraLayer
            overlayLayer
            gradientScrim
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            controlsLayer
        }
        .ignoresSafeArea()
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
                    .ignoresSafeArea()
                    .opacity(0.4)
                    .allowsHitTesting(false)
            }
        }
    }

    private var gradientScrim: some View {
        VStack {
            LinearGradient(
                colors: [.clear, .black.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 240)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var controlsLayer: some View {
        captureButton
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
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
                    .frame(width: 78, height: 78)
                Circle()
                    .fill(isCapturing ? Color.white.opacity(0.5) : .white)
                    .frame(width: 62, height: 62)
            }
            .shadow(color: .black.opacity(0.35), radius: 8, y: 6)
        }
        .buttonStyle(.plain)
    }
}
