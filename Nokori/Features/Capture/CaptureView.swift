//
//  CaptureView.swift
//  Nokori
//

import SwiftUI
import UIKit

struct CaptureView: View {
    private static let previewAspectRatio = MediaLayoutSpec.standardPortraitAspectRatio
    private static let sideControlSize: CGFloat = 50
    private static let captureButtonOuterSize: CGFloat = 84
    private static let captureButtonInnerSize: CGFloat = 68

    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var camera: CameraSessionController
    @State private var guideHidden = false
    @AppStorage("showFramingGrid") private var showGrid = false

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self.camera = viewModel.cameraController
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var showOverlayPicker = false
    @State private var zoomGestureStartFactor: CGFloat?
    @State private var focusPoint: CGPoint?
    @State private var focusDismissTask: Task<Void, Never>?
    @State private var showsCaptureFlash = false
    @State private var captureFeedbackTrigger = 0

    private var isUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains("-ui-testing")
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                NokoriTheme.canvasGradient
                    .ignoresSafeArea()

                if proxy.size.width > proxy.size.height {
                    landscapeLayout(in: proxy)
                } else {
                    portraitLayout
                }
            }
        }
        .sheet(isPresented: $showOverlayPicker) {
            OverlayPickerView(viewModel: viewModel)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .onChange(of: viewModel.guide) { guideHidden = false }
        .onChange(of: viewModel.selectedOverlayPhotoID) { guideHidden = false }
        .onAppear {
            guard !isUITesting else { return }
            camera.startSession()
        }
        .onDisappear {
            focusDismissTask?.cancel()
            camera.stopSession()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                guard !isUITesting else { return }
                camera.startSession()
            case .background:
                camera.stopSession()
            case .inactive:
                break
            @unknown default:
                break
            }
        }
        .onChange(of: camera.noticeMessage) { _, _ in
            guard let message = camera.consumeNoticeMessage() else { return }
            viewModel.toastMessage = message
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: captureFeedbackTrigger)
    }

    private var portraitLayout: some View {
        VStack(spacing: 12) {
            header

            stageArea

            guideStrip
            captureControls
        }
        .frame(maxWidth: 680)
        .padding(.horizontal, NokoriTheme.pageInset)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func landscapeLayout(in proxy: GeometryProxy) -> some View {
        HStack(spacing: 18) {
            stageArea

            VStack(spacing: 14) {
                header

                Spacer(minLength: 8)

                guideStrip
                captureControls
            }
            .frame(width: min(340, max(270, proxy.size.width * 0.36)))
        }
        .padding(.horizontal, NokoriTheme.pageInset)
        .padding(.vertical, 8)
    }

    private var header: some View {
        HStack(spacing: 12) {
            NokoriWordmark()

            Spacer(minLength: 4)

            Button {
                showGrid.toggle()
            } label: {
                Image(systemName: "grid")
                    .frame(width: 44, height: 44)
                    .foregroundStyle(NokoriTheme.ink)
                    .background(showGrid ? NokoriTheme.mint : .clear, in: Circle())
            }
            .accessibilityLabel("Framing grid")
            .accessibilityValue(showGrid ? "On" : "Off")
            .accessibilityIdentifier("capture.grid")

            Button {
                viewModel.selectedTab = .roll
            } label: {
                Label(
                    "Roll",
                    systemImage: viewModel.photoLibraryLoadFailed
                        ? "exclamationmark.triangle.fill"
                        : "photo.stack"
                )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(NokoriTheme.ink.opacity(0.78))
                    .padding(.horizontal, 16)
                    .frame(minHeight: NokoriTheme.minimumTapTarget)
                    .nokoriCapsuleSurface()
            }
            .buttonStyle(NokoriPressableButtonStyle())
            .accessibilityHint(
                viewModel.photoLibraryLoadFailed
                    ? "Opens your roll to retry loading saved frames"
                    : "Opens your saved frames"
            )
            .disabled(viewModel.isSavingCapture)
            .accessibilityIdentifier("capture.openRoll")
        }
    }

    private var stageArea: some View {
        GeometryReader { proxy in
            let stageSize = fittedStageSize(in: proxy.size)
            captureStage
                .frame(width: stageSize.width, height: stageSize.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var captureStage: some View {
        ZStack {
            cameraLayer
            if camera.isAuthorized && camera.isConfigured {
                overlayLayer
                if showGrid {
                    Canvas { context, size in
                        var lines = Path()
                        for fraction: CGFloat in [1.0 / 3, 2.0 / 3] {
                            let x = size.width * fraction
                            let y = size.height * fraction
                            lines.move(to: CGPoint(x: x, y: 0))
                            lines.addLine(to: CGPoint(x: x, y: size.height))
                            lines.move(to: CGPoint(x: 0, y: y))
                            lines.addLine(to: CGPoint(x: size.width, y: y))
                        }
                        context.stroke(lines, with: .color(.black.opacity(0.22)), lineWidth: 1.5)
                        context.stroke(lines, with: .color(.white.opacity(0.72)), lineWidth: 0.7)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }

            if let focusPoint {
                focusRing
                    .position(focusPoint)
                    .allowsHitTesting(false)
            }

            Color.white
                .opacity(showsCaptureFlash ? 0.72 : 0)
                .allowsHitTesting(false)
        }
        .clipShape(
            RoundedRectangle(cornerRadius: MediaLayoutSpec.stageCornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: MediaLayoutSpec.stageCornerRadius, style: .continuous)
                .stroke(NokoriTheme.hairline, lineWidth: 1)
        }
        .shadow(color: NokoriTheme.ink.opacity(0.13), radius: 18, y: 9)
        .contentShape(
            RoundedRectangle(cornerRadius: MediaLayoutSpec.stageCornerRadius, style: .continuous)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Camera preview")
    }

    @ViewBuilder
    private var cameraLayer: some View {
        if camera.isAuthorized && camera.isConfigured {
            CameraPreviewView(
                session: camera.session,
                onFocus: { devicePoint, viewPoint in
                    camera.focus(at: devicePoint)
                    showFocusRing(at: viewPoint)
                },
                onRotationChange: { angle in
                    camera.setPhotoRotationAngle(angle)
                }
            )
            .simultaneousGesture(zoomGesture)
        } else {
            cameraUnavailableState
        }
    }

    private var cameraUnavailableState: some View {
        NokoriTheme.canvasHighlight
            .overlay {
                ScrollView {
                    VStack(spacing: 10) {
                        Image(systemName: camera.errorMessage == nil ? "camera.aperture" : "camera.fill")
                            .font(.system(size: 30, weight: .semibold))

                        Text(camera.errorMessage ?? "Getting the camera ready…")
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 260)

                        if camera.errorMessage != nil {
                            Button(camera.isAuthorized ? "Try Again" : "Open Settings") {
                                if camera.isAuthorized {
                                    camera.startSession()
                                } else {
                                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                                    openURL(url)
                                }
                            }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(NokoriTheme.ink)
                            .padding(.horizontal, 16)
                            .frame(minHeight: NokoriTheme.minimumTapTarget)
                            .nokoriCapsuleSurface(isSelected: true, shadow: false)
                            .buttonStyle(NokoriPressableButtonStyle())

                            Button("Browse or import frames") { viewModel.selectedTab = .roll }
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(NokoriTheme.ink)
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("capture.browseWithoutCamera")
                        } else {
                            ProgressView()
                                .tint(NokoriTheme.ink)
                        }
                    }
                    .foregroundStyle(NokoriTheme.secondaryInk)
                    .padding(14)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .defaultScrollAnchor(.center, for: .alignment)
            }
    }

    @ViewBuilder
    private var overlayLayer: some View {
        if let overlayPhoto = viewModel.selectedOverlayPhoto {
            NokoriPhotoThumbnail(
                fileURL: viewModel.fileURL(for: overlayPhoto),
                maxPixelSize: 2_048,
                showsPlaceholder: false
            )
                .opacity(guideHidden ? 0 : viewModel.overlayOpacity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var focusRing: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(Color.white, lineWidth: 1.5)
            .frame(width: 64, height: 64)
            .shadow(color: .black.opacity(0.32), radius: 2, y: 1)
            .transition(.opacity)
    }

    @ViewBuilder
    private var guideStrip: some View {
        if viewModel.photoLibraryLoadFailed {
            Button("Open roll to retry loading frames") { viewModel.selectedTab = .roll }
                .frame(minHeight: 44)
        } else if viewModel.selectedOverlayPhoto != nil {
            HStack(spacing: 8) {
                Button { guideHidden.toggle() } label: {
                    Image(systemName: guideHidden ? "eye.slash" : "eye")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(guideHidden ? "Show guide" : "Hide guide temporarily")
                .accessibilityIdentifier("capture.toggleGuide")

                Slider(value: $viewModel.overlayOpacity, in: 0.05...1, step: 0.01)
                    .tint(NokoriTheme.ink)
                    .disabled(guideHidden)
                    .accessibilityLabel("Guide opacity")

                Text(guideHidden ? "Hidden" : "\(Int((viewModel.overlayOpacity * 100).rounded()))%")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 42, alignment: .trailing)
                    .padding(.trailing, 14)
            }
            .foregroundStyle(NokoriTheme.ink)
            .nokoriControlSurface(cornerRadius: 16, shadow: false)
        } else {
            Button { showOverlayPicker = true } label: {
                Text(viewModel.guide == .off ? "Guide off · Choose a guide" : "Your first shot will guide the next.")
                    .font(.footnote.weight(.medium))
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)
            }
            .foregroundStyle(NokoriTheme.secondaryInk)
        }
    }

    private var guideLabel: String {
        switch viewModel.guide {
        case .latest: "Auto guide"
        case .off: "Guide off"
        case .pinned: "Pinned guide"
        }
    }

    private var captureControls: some View {
        HStack(spacing: 8) {
            VStack(spacing: 4) {
                overlayButton
                Text(guideLabel).accessibilityHidden(true).allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity)
            captureButton
            VStack(spacing: 4) {
                zoomButton
                Text("Zoom").accessibilityHidden(true).allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(NokoriTheme.ink)
        .frame(maxWidth: 420)
    }

    private var overlayButton: some View {
        Button {
            guideHidden = false
            showOverlayPicker = true
        } label: {
            Group {
                if let photo = viewModel.selectedOverlayPhoto {
                    NokoriPhotoThumbnail(
                        fileURL: viewModel.fileURL(for: photo),
                        maxPixelSize: 160
                    )
                } else {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(NokoriTheme.secondaryInk)
                }
            }
            .frame(width: Self.sideControlSize, height: Self.sideControlSize)
            .background(NokoriTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(NokoriTheme.hairline, lineWidth: 1)
            }
            .shadow(color: NokoriTheme.ink.opacity(0.11), radius: 8, y: 4)
        }
        .buttonStyle(NokoriPressableButtonStyle())
        .accessibilityLabel(viewModel.selectedOverlayPhoto == nil ? "Choose alignment guide" : "Change alignment guide")
        .accessibilityValue(guideLabel)
        .accessibilityHint("Shows your saved frames and guide options")
        .accessibilityIdentifier("capture.overlay")
    }

    private var captureButton: some View {
        Button(action: takePhoto) {
            ZStack {
                Circle()
                    .strokeBorder(NokoriTheme.ink, lineWidth: 3)
                    .frame(width: Self.captureButtonOuterSize, height: Self.captureButtonOuterSize)

                Circle()
                    .fill(viewModel.isSavingCapture ? NokoriTheme.mint : NokoriTheme.ink)
                    .overlay {
                        Circle()
                            .stroke(NokoriTheme.ink.opacity(0.09), lineWidth: 1)
                    }
                    .frame(width: Self.captureButtonInnerSize, height: Self.captureButtonInnerSize)

                if viewModel.isSavingCapture {
                    ProgressView()
                        .tint(NokoriTheme.ink)
                }
            }
            .shadow(color: NokoriTheme.ink.opacity(0.18), radius: 12, y: 7)
        }
        .buttonStyle(NokoriPressableButtonStyle(pressedScale: 0.95))
        .disabled(
            !camera.canCapture
                || viewModel.isSavingCapture
                || viewModel.isLoadingPhotos
                || viewModel.photoLibraryLoadFailed
        )
        .accessibilityLabel("Take photo")
        .accessibilityHint(
            viewModel.photoLibraryLoadFailed
                ? "Retry loading your roll before taking a photo"
                : viewModel.isLoadingPhotos
                    ? "Wait for photo storage to finish loading"
                    : "Saves a frame in Nokori and Photos"
        )
        .accessibilityValue(captureAccessibilityValue)
        .accessibilityIdentifier("capture.shutter")
    }

    private var zoomButton: some View {
        Button {
            camera.cycleZoom()
        } label: {
            Text(zoomLabel)
                .font(.subheadline.monospacedDigit().weight(.bold))
                .foregroundStyle(NokoriTheme.ink.opacity(0.76))
                .frame(width: Self.sideControlSize, height: Self.sideControlSize)
                .nokoriControlSurface(cornerRadius: 16)
        }
        .buttonStyle(NokoriPressableButtonStyle())
        .disabled(!camera.canCapture || camera.maximumZoomFactor <= 1)
        .accessibilityLabel("Zoom")
        .accessibilityValue(zoomLabel)
        .accessibilityHint("Cycles through available zoom levels. You can also pinch the preview.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                camera.zoomIn()
            case .decrement:
                camera.zoomOut()
            @unknown default:
                break
            }
        }
        .accessibilityIdentifier("capture.zoom")
    }

    private var zoomLabel: String {
        let zoom = camera.zoomFactor
        if abs(zoom.rounded() - zoom) < 0.05 {
            return "\(Int(zoom.rounded()))×"
        }
        return String(format: "%.1f×", zoom)
    }

    private var captureAccessibilityValue: String {
        if viewModel.photoLibraryLoadFailed {
            return "Photo storage unavailable"
        }
        if viewModel.isLoadingPhotos {
            return "Photo storage loading"
        }
        if viewModel.isSavingCapture {
            return "Saving"
        }
        return camera.canCapture ? "Ready" : "Camera not ready"
    }

    private var zoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                if zoomGestureStartFactor == nil {
                    zoomGestureStartFactor = camera.zoomFactor
                }
                guard let startFactor = zoomGestureStartFactor else { return }
                camera.setZoomFactor(startFactor * scale)
            }
            .onEnded { _ in
                zoomGestureStartFactor = nil
            }
    }

    private func takePhoto() {
        guard !viewModel.isSavingCapture,
              !viewModel.isLoadingPhotos,
              !viewModel.photoLibraryLoadFailed,
              camera.canCapture else {
            return
        }
        viewModel.isSavingCapture = true
        playCaptureFlash()

        camera.capturePhoto { result in
            switch result {
            case .success(let data):
                Task { @MainActor in
                    let didSave = await viewModel.saveCapturedPhotoData(data)
                    viewModel.isSavingCapture = false
                    if didSave {
                        captureFeedbackTrigger += 1
                    }
                }
            case .failure(let error):
                viewModel.toastMessage = error.localizedDescription
                viewModel.isSavingCapture = false
            }
        }
    }

    private func playCaptureFlash() {
        guard !reduceMotion else {
            showsCaptureFlash = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(70))
                showsCaptureFlash = false
            }
            return
        }

        withAnimation(.linear(duration: 0.06)) {
            showsCaptureFlash = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(70))
            withAnimation(.easeOut(duration: 0.14)) {
                showsCaptureFlash = false
            }
        }
    }

    private func showFocusRing(at point: CGPoint) {
        focusDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.12)) {
            focusPoint = point
        }

        focusDismissTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(850))
            } catch {
                return
            }
            withAnimation(.easeOut(duration: 0.14)) {
                focusPoint = nil
            }
        }
    }

    private func fittedStageSize(in containerSize: CGSize) -> CGSize {
        let maxWidth = min(containerSize.width, 680)
        let maxHeight = containerSize.height
        let heightFromWidth = maxWidth / Self.previewAspectRatio

        if heightFromWidth <= maxHeight {
            return CGSize(width: maxWidth, height: heightFromWidth)
        }

        let height = max(maxHeight, 1)
        return CGSize(width: height * Self.previewAspectRatio, height: height)
    }
}
