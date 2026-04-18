//
//  ReelTimelapseEditorView.swift
//  Nokori
//

import AVFoundation
import SwiftUI
import UIKit

struct ReelTimelapseEditorView: View {
    private static let reelAspectRatio: CGFloat = MediaLayoutSpec.standardPortraitAspectRatio
    private static let formatPickerHorizontalPadding: CGFloat = 10
    private static let formatPickerVerticalPadding: CGFloat = 6
    private static let formatPickerStrokeOpacity: CGFloat = 0.18

    private enum ExportFormat: String, CaseIterable, Identifiable {
        case mp4 = "MP4"
        case gif = "GIF"

        var id: String { rawValue }
        var fileExtension: String {
            switch self {
            case .mp4: return "mp4"
            case .gif: return "gif"
            }
        }
    }

    let frames: [ReelSelectedFrame]
    let onBack: () -> Void

    @State private var exportedVideoURL: URL?
    @State private var exportError: String?
    @State private var downloadError: String?
    @State private var isExporting = false
    @State private var isPreparingDownload = false
    @State private var selectedDownloadFormat: ExportFormat = .mp4
    @State private var preparedMP4URL: URL?
    @State private var preparedGIFURL: URL?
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
        .onChange(of: selectedDownloadFormat) { _, newFormat in
            Task {
                if newFormat == .gif {
                    await MainActor.run {
                        replayVideo()
                    }
                }
                await prepareDownloadAsset(for: newFormat)
            }
        }
        .onReceive(
            NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)
        ) { notification in
            guard selectedDownloadFormat == .gif else { return }
            guard let endedItem = notification.object as? AVPlayerItem else { return }
            guard endedItem == player.currentItem else { return }
            replayVideo()
        }
    }

    private var controlsOverlay: some View {
        VStack {
            HStack(spacing: 12) {
                Button {
                    player.pause()
                    onBack()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .padding(12)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                if exportedVideoURL != nil {
                    Picker("Format", selection: $selectedDownloadFormat) {
                        ForEach(ExportFormat.allCases) { format in
                            Text(format.rawValue).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                    .padding(.horizontal, Self.formatPickerHorizontalPadding)
                    .padding(.vertical, Self.formatPickerVerticalPadding)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay {
                        Capsule()
                            .stroke(.white.opacity(Self.formatPickerStrokeOpacity), lineWidth: 1)
                    }
                    .clipShape(Capsule())
                    .disabled(isExporting || isPreparingDownload)

                    Spacer()

                    rightControls
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if let downloadError {
                Text(downloadError)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .padding(.top, 4)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var rightControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                if selectedDownloadFormat == .mp4 {
                    replayButton
                }
                downloadControl(compact: false)
            }

            HStack(spacing: 8) {
                if selectedDownloadFormat == .mp4 {
                    replayButton
                }
                downloadControl(compact: true)
            }

            VStack(alignment: .trailing, spacing: 8) {
                if selectedDownloadFormat == .mp4 {
                    replayButton
                }
                downloadControl(compact: false)
            }
        }
    }

    private var replayButton: some View {
        Button {
            replayVideo()
        } label: {
            Image(systemName: "gobackward")
                .font(.subheadline.weight(.semibold))
                .padding(12)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func downloadControl(compact: Bool) -> some View {
        if let downloadURL = currentDownloadURL, !isPreparingDownload {
            ShareLink(item: downloadURL) {
                if compact {
                    Image(systemName: "arrow.down.circle")
                        .font(.subheadline.weight(.semibold))
                        .padding(12)
                        .background(.ultraThinMaterial, in: Capsule())
                } else {
                    Label("Download", systemImage: "arrow.down.circle")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
        } else {
            Button {
                Task {
                    await prepareDownloadAsset(for: selectedDownloadFormat, force: true)
                }
            } label: {
                if compact {
                    Image(systemName: "arrow.down.circle")
                        .font(.subheadline.weight(.semibold))
                        .padding(12)
                        .background(.ultraThinMaterial, in: Capsule())
                } else {
                    Label(isPreparingDownload ? "Preparing..." : "Retry", systemImage: "arrow.down.circle")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
            .buttonStyle(.plain)
            .disabled(isPreparingDownload || isExporting)
        }
    }

    private var currentDownloadURL: URL? {
        switch selectedDownloadFormat {
        case .mp4:
            return preparedMP4URL
        case .gif:
            return preparedGIFURL
        }
    }

    private func prepareDownloadAsset(for format: ExportFormat, force: Bool = false) async {
        guard !frames.isEmpty else { return }
        guard !isExporting else { return }
        guard !isPreparingDownload else { return }

        switch format {
        case .mp4:
            if !force, let preparedMP4URL, FileManager.default.fileExists(atPath: preparedMP4URL.path) {
                return
            }
            if let exportedVideoURL {
                await MainActor.run {
                    preparedMP4URL = exportedVideoURL
                    downloadError = nil
                }
                return
            }
        case .gif:
            if !force, let preparedGIFURL, FileManager.default.fileExists(atPath: preparedGIFURL.path) {
                return
            }
        }

        await MainActor.run {
            isPreparingDownload = true
            downloadError = nil
        }

        do {
            let exporter = TimelapseVideoExporter()
            let temporaryURL: URL
            switch format {
            case .mp4:
                temporaryURL = try await exporter.exportVideo(
                    frames: frames,
                    frameDuration: 1.0,
                    targetAspectRatio: Self.reelAspectRatio,
                    targetLongEdge: MediaLayoutSpec.reelExportLongEdge
                )
            case .gif:
                temporaryURL = try await exporter.exportGIF(
                    frames: frames,
                    frameDuration: 1.0,
                    targetAspectRatio: Self.reelAspectRatio,
                    targetLongEdge: MediaLayoutSpec.reelExportLongEdge
                )
            }
            let persistedURL = persistExportedAsset(from: temporaryURL, fileExtension: format.fileExtension) ?? temporaryURL

            await MainActor.run {
                switch format {
                case .mp4:
                    preparedMP4URL = persistedURL
                case .gif:
                    preparedGIFURL = persistedURL
                }
            }
        } catch {
            await MainActor.run {
                let formatName = format.rawValue
                downloadError = "Could not prepare \(formatName) download: \(detailedExportErrorMessage(for: error))"
                switch format {
                case .mp4:
                    preparedMP4URL = nil
                case .gif:
                    preparedGIFURL = nil
                }
            }
        }

        await MainActor.run {
            isPreparingDownload = false
        }
    }

    private func exportAndLoadPreview() async {
        guard !isExporting else { return }
        guard !frames.isEmpty else {
            exportError = "Could not build preview video: No frames selected."
            return
        }

        isExporting = true
        exportError = nil
        downloadError = nil
        preparedMP4URL = nil
        preparedGIFURL = nil

        var didBuildPreview = false
        do {
            let exporter = TimelapseVideoExporter()
            let url = try await exporter.exportVideo(
                frames: frames,
                frameDuration: 1.0,
                targetAspectRatio: Self.reelAspectRatio,
                targetLongEdge: MediaLayoutSpec.reelExportLongEdge
            )
            let persistentURL = persistExportedAsset(from: url, fileExtension: "mp4") ?? url
            await MainActor.run {
                exportedVideoURL = persistentURL
                preparedMP4URL = persistentURL
                player.replaceCurrentItem(with: AVPlayerItem(url: persistentURL))
                player.play()
            }
            didBuildPreview = true
        } catch {
            await MainActor.run {
                exportError = "Could not build preview video: \(detailedExportErrorMessage(for: error))"
            }
        }

        await MainActor.run {
            isExporting = false
        }

        if didBuildPreview {
            await prepareDownloadAsset(for: selectedDownloadFormat)
        }
    }

    private func persistExportedAsset(from temporaryURL: URL, fileExtension: String) -> URL? {
        let documentsDirectory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard let documentsDirectory else { return nil }

        let destinationURL = documentsDirectory.appendingPathComponent("nokori-reel-\(UUID().uuidString).\(fileExtension)")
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
