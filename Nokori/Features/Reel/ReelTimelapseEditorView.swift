//
//  ReelTimelapseEditorView.swift
//  Nokori
//

import AVKit
import SwiftUI

struct ReelTimelapseEditorView: View {
    let frames: [ReelSelectedFrame]
    let onBack: () -> Void

    @State private var exportedVideoURL: URL?
    @State private var exportError: String?
    @State private var isExporting = false
    @State private var player = AVPlayer()

    var body: some View {
        NavigationStack {
            ZStack {
                Color(red: 0.97, green: 0.96, blue: 0.94)
                    .ignoresSafeArea()

                VStack(spacing: 16) {
                    if isExporting {
                        ProgressView("Building preview...")
                            .font(.subheadline.weight(.semibold))
                    } else if let exportError {
                        Text(exportError)
                            .font(.subheadline)
                            .foregroundStyle(.red.opacity(0.8))
                    } else if exportedVideoURL != nil {
                        VideoPlayer(player: player)
                            .frame(maxWidth: .infinity, maxHeight: 380)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }

                    Spacer()
                }
                .padding(16)
            }
            .navigationTitle("Reel preview")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back") {
                        player.pause()
                        onBack()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let exportedVideoURL {
                        ShareLink(item: exportedVideoURL) {
                            Label("Download", systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
        }
        .task {
            await exportAndLoadPreview()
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

        do {
            let exporter = TimelapseVideoExporter()
            let url = try await exporter.exportVideo(frames: frames, frameDuration: 1.0)
            let persistentURL = persistExportedVideo(from: url) ?? url
            await MainActor.run {
                exportedVideoURL = persistentURL
                player.replaceCurrentItem(with: AVPlayerItem(url: persistentURL))
                player.play()
            }
        } catch {
            await MainActor.run {
                exportError = "Could not build preview video: \(error.localizedDescription)"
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
}
