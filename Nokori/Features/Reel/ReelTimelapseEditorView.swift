//
//  ReelTimelapseEditorView.swift
//  Nokori
//

import AVFoundation
import SwiftUI
import UIKit

struct ReelTimelapseEditorView: View {
    private static let reelAspectRatio: CGFloat = MediaLayoutSpec.standardPortraitAspectRatio

    let frames: [ReelSelectedFrame]
    let onBack: () -> Void

    @State private var exportedVideoURL: URL?
    @State private var exportError: String?
    @State private var isExporting = false
    @State private var player = AVPlayer()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if exportedVideoURL != nil, !isExporting {
                GeometryReader { proxy in
                    let stageSize = makeStageSize(for: proxy.size)
                    ReelAspectFillPlayerView(player: player)
                        .frame(width: stageSize.width, height: stageSize.height)
                        .clipShape(
                            RoundedRectangle(
                                cornerRadius: Self.stageCornerRadius,
                                style: .continuous
                            )
                        )
                        .overlay {
                            RoundedRectangle(
                                cornerRadius: Self.stageCornerRadius,
                                style: .continuous
                            )
                            .stroke(.white.opacity(0.12), lineWidth: 1)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                VStack(spacing: 16) {
                    if isExporting {
                        ProgressView("Building preview...")
                            .font(.subheadline.weight(.semibold))
                            .tint(.white)
                            .foregroundStyle(.white)
                    } else if let exportError {
                        Text(exportError)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.9))
                            .multilineTextAlignment(.center)
                    }

                    Spacer()
                }
                .padding(16)
            }

            controlsOverlay
        }
        .task {
            await exportAndLoadPreview()
        }
    }

    private var controlsOverlay: some View {
        VStack {
            HStack(spacing: 12) {
                Button {
                    player.pause()
                    onBack()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                if let exportedVideoURL {
                    Button {
                        replayVideo()
                    } label: {
                        Label("Replay", systemImage: "gobackward")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    ShareLink(item: exportedVideoURL) {
                        Label("Download", systemImage: "arrow.down.circle")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func exportAndLoadPreview() async {
        guard !isExporting else { return }
        guard !frames.isEmpty else {
            exportError = "Could not build preview video: No frames selected."
            return
        }

        isExporting = true
        exportError = nil

        do {
            let exporter = TimelapseVideoExporter()
            let url = try await exporter.exportVideo(
                frames: frames,
                frameDuration: 1.0,
                targetAspectRatio: Self.reelAspectRatio,
                targetLongEdge: MediaLayoutSpec.reelExportLongEdge
            )
            let persistentURL = persistExportedVideo(from: url) ?? url
            await MainActor.run {
                exportedVideoURL = persistentURL
                player.replaceCurrentItem(with: AVPlayerItem(url: persistentURL))
                player.play()
            }
        } catch {
            await MainActor.run {
                exportError = "Could not build preview video: \(detailedExportErrorMessage(for: error))"
            }
        }

        await MainActor.run {
            isExporting = false
        }
    }

    private func persistExportedVideo(from temporaryURL: URL) -> URL? {
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard let documentsDirectory else { return nil }

        let destinationURL = documentsDirectory.appendingPathComponent("nokori-reel-\(UUID().uuidString).mp4")
        do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.copyItem(at: temporaryURL, to: destinationURL)
            return destinationURL
        } catch {
            return nil
        }
    }

    private func detailedExportErrorMessage(for error: Error) -> String {
        let nsError = error as NSError
        let reason = nsError.localizedFailureReason ?? nsError.localizedRecoverySuggestion ?? ""
        let technicalDetails = "(\(nsError.domain) \(nsError.code))"
        if reason.isEmpty {
            return "\(error.localizedDescription) \(technicalDetails)"
        }
        return "\(error.localizedDescription): \(reason) \(technicalDetails)"
    }

    private func replayVideo() {
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        player.play()
    }

    private func makeStageSize(for containerSize: CGSize) -> CGSize {
        let maxWidth = max(containerSize.width - (MediaLayoutSpec.stageHorizontalPadding * 2), 1)
        let maxHeight = max(containerSize.height - MediaLayoutSpec.stageVerticalReserve, 1)
        let stageHeightFromWidth = maxWidth / Self.reelAspectRatio

        if stageHeightFromWidth <= maxHeight {
            return CGSize(width: maxWidth, height: stageHeightFromWidth)
        }

        let height = maxHeight
        return CGSize(width: height * Self.reelAspectRatio, height: height)
    }

    private static var stageCornerRadius: CGFloat {
        MediaLayoutSpec.stageCornerRadius
    }
}

private struct ReelAspectFillPlayerView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> ReelAspectFillPlayerUIView {
        let view = ReelAspectFillPlayerUIView()
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: ReelAspectFillPlayerUIView, context: Context) {
        uiView.playerLayer.player = player
    }
}

private final class ReelAspectFillPlayerUIView: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        guard let layer = layer as? AVPlayerLayer else {
            fatalError("Expected AVPlayerLayer")
        }
        return layer
    }
}
