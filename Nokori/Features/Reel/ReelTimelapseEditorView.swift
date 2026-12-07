//
//  ReelTimelapseEditorView.swift
//  Nokori
//

import SwiftUI
import UIKit

struct ReelTimelapseEditorView: View {
    private static let reelAspectRatio: CGFloat = MediaLayoutSpec.standardPortraitAspectRatio
    private static let previewImageMaxPixelSize = 1_600

    private enum ExportFormat: String, CaseIterable, Identifiable {
        case mp4 = "MP4"
        case gif = "GIF"

        var id: String { rawValue }
    }

    private enum FramePace: Int, CaseIterable, Identifiable {
        case fast = 100
        case quick = 250
        case steady = 500
        case relaxed = 1000

        var id: Int { rawValue }
        var seconds: TimeInterval { Double(rawValue) / 1000 }
        var title: String { seconds.formatted() + "s" }
    }

    private struct PlaybackStep: Equatable {
        let revision: Int
        let playing: Bool
        let pace: FramePace
    }

    private struct ExportRequest: Equatable {
        let format: ExportFormat
        let pace: FramePace
        let attempt: Int
    }

    let frames: [ReelSelectedFrame]
    let onBack: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("reel.format") private var selectedFormat: ExportFormat = .mp4
    @AppStorage("reel.pace") private var selectedPace: FramePace = .steady
    @State private var isPlaying = false
    @State private var currentFrame = 0
    @State private var playbackRevision = 0
    @State private var previewImage: CGImage?
    @State private var missingFrame = false
    @State private var attempt = 0
    @State private var prepared: (request: ExportRequest, url: URL)?
    @State private var failure: (request: ExportRequest, message: String)?

    private var request: ExportRequest {
        ExportRequest(format: selectedFormat, pace: selectedPace, attempt: attempt)
    }

    private var assetError: String? {
        failure?.request == request ? failure?.message : nil
    }

    var body: some View {
        ZStack {
            editorBackground
                .ignoresSafeArea()

            GeometryReader { proxy in
                editorLayout(in: proxy.size)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { isPlaying = !reduceMotion }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced { isPlaying = false }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { isPlaying = false }
        }
        .task(id: PlaybackStep(revision: playbackRevision, playing: isPlaying, pace: selectedPace)) {
            await playFrames()
        }
        .task(id: request) { await prepare(request) }
        .onDisappear {
            isPlaying = false
            discardExport()
        }
    }

    private var editorBackground: some View {
        LinearGradient(
            colors: [
                NokoriTheme.ink,
                Color(red: 0.035, green: 0.04, blue: 0.045)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    @ViewBuilder
    private func editorLayout(in size: CGSize) -> some View {
        if size.width > size.height * 1.12 {
            landscapeLayout(in: size)
        } else {
            portraitLayout(in: size)
        }
    }

    private func portraitLayout(in size: CGSize) -> some View {
        let regularPreviewHeight = max(180, min(680, size.height - 375))
        let compactPreviewHeight = max(180, min(360, size.height * 0.40))

        return ViewThatFits(in: .vertical) {
            portraitStack(previewHeight: regularPreviewHeight)

            ScrollView {
                portraitStack(previewHeight: compactPreviewHeight)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, NokoriTheme.pageInset)
        .padding(.vertical, 8)
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
    }

    private func portraitStack(previewHeight: CGFloat) -> some View {
        VStack(spacing: 12) {
            topBar

            GeometryReader { proxy in
                fittedPreviewStage(in: proxy.size)
            }
            .frame(height: previewHeight)

            editorPanel
        }
    }

    private func landscapeLayout(in size: CGSize) -> some View {
        HStack(spacing: 12) {
            VStack(spacing: 10) {
                topBar

                GeometryReader { proxy in
                    fittedPreviewStage(in: proxy.size)
                }
            }
            .frame(maxWidth: .infinity)

            ScrollView {
                editorPanel
            }
            .scrollIndicators(.hidden)
            .frame(width: min(380, max(300, size.width * 0.42)))
        }
        .padding(.horizontal, NokoriTheme.pageInset)
        .padding(.vertical, 8)
        .frame(maxWidth: 1_120)
        .frame(maxWidth: .infinity)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            NokoriIconButton(
                systemName: "chevron.left",
                accessibilityLabel: "Back",
                accessibilityHint: "Returns to your frame selection",
                action: onBack
            )

            Spacer(minLength: 0)

            Text("Reel editor")
                .font(.system(.headline, design: .rounded, weight: .bold))
                .foregroundStyle(NokoriTheme.canvasHighlight)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            Color.clear
                .frame(
                    width: NokoriTheme.minimumTapTarget,
                    height: NokoriTheme.minimumTapTarget
                )
                .accessibilityHidden(true)
        }
        .frame(minHeight: NokoriTheme.minimumTapTarget)
    }

    private func fittedPreviewStage(in containerSize: CGSize) -> some View {
        let stageSize = makeStageSize(for: containerSize)

        return previewStage
            .frame(width: stageSize.width, height: stageSize.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var previewStage: some View {
        ZStack {
            Color.black
            if let previewImage {
                Color.clear.overlay {
                    Image(decorative: previewImage, scale: 1)
                        .resizable()
                        .scaledToFill()
                }
                .accessibilityHidden(true)
            } else if missingFrame {
                Text("Frame \(currentFrame + 1) unavailable")
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
            } else {
                ProgressView().tint(.white)
            }
        }
        .clipShape(
            RoundedRectangle(
                cornerRadius: MediaLayoutSpec.stageCornerRadius,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: MediaLayoutSpec.stageCornerRadius,
                style: .continuous
            )
            .stroke(NokoriTheme.canvasHighlight.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.42), radius: 18, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reel preview")
    }

    private var editorPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                playbackControls
                Spacer()
                reelSummary
            }
            timeline
            paceControl
            Divider()
            primaryControls

            if let assetError {
                Label(assetError, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(NokoriTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Export error. \(assetError)")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .nokoriControlSurface(
            cornerRadius: NokoriTheme.cardCornerRadius,
            shadow: true
        )
        .environment(\.colorScheme, .light)
    }

    private var reelSummary: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Frame \(currentFrame + 1) of \(frames.count)")
                .monospacedDigit()
                .font(.subheadline.weight(.bold))
                .foregroundStyle(NokoriTheme.ink)

            Text("\(reelDurationText) total")
                .font(.caption)
                .foregroundStyle(NokoriTheme.secondaryInk)
        }
        .accessibilityElement(children: .combine)
    }

    private var paceControl: some View {
        HStack(spacing: 8) {
            Text("Per frame")
                .font(.caption.weight(.semibold))
                .foregroundStyle(NokoriTheme.secondaryInk)

            Picker("Seconds per frame", selection: $selectedPace) {
                ForEach(FramePace.allCases) { pace in
                    Text(pace.title).tag(pace)
                }
            }
            .pickerStyle(.segmented)
            .frame(minWidth: 150, minHeight: NokoriTheme.minimumTapTarget)
            .accessibilityLabel("Seconds per frame")
            .accessibilityValue(selectedPace.title)
        }
    }

    private var timeline: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(frames.indices, id: \.self) { index in
                        Button { inspectFrame(index) } label: {
                            NokoriPhotoThumbnail(fileURL: frames[index].photoURL, maxPixelSize: 180)
                                .frame(width: 40, height: 60)
                                .overlay(alignment: .bottomTrailing) {
                                    Text("\(index + 1)")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.white)
                                        .padding(4)
                                        .background(.black.opacity(0.7), in: Capsule())
                                        .padding(3)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                                .padding(3)
                                .overlay {
                                    if currentFrame == index {
                                        RoundedRectangle(cornerRadius: 12)
                                            .strokeBorder(NokoriTheme.ink, lineWidth: 2)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Frame \(index + 1) of \(frames.count)")
                        .accessibilityHint("Pauses the preview at this frame")
                        .accessibilityAddTraits(currentFrame == index ? .isSelected : [])
                        .accessibilityIdentifier("reel.frame.\(index)")
                        .id(index)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .frame(height: 68)
            .onChange(of: currentFrame) { _, index in
                scroll.scrollTo(index)
            }
        }
    }

    private func inspectFrame(_ index: Int) {
        isPlaying = false
        currentFrame = index
        playbackRevision += 1
    }

    private var primaryControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                formatControl
                Spacer()
                shareControl
            }
            VStack {
                formatControl
                shareControl
            }
        }
    }

    private var formatControl: some View {
        Picker("Export format", selection: $selectedFormat) {
            ForEach(ExportFormat.allCases) { format in
                Text(format.rawValue).tag(format)
            }
        }
        .pickerStyle(.segmented)
        .frame(width: 126, height: NokoriTheme.minimumTapTarget)
        .accessibilityValue(selectedFormat.rawValue)
    }

    private var playbackControls: some View {
        HStack(spacing: 8) {
            NokoriIconButton(
                systemName: isPlaying ? "pause.fill" : "play.fill",
                accessibilityLabel: isPlaying ? "Pause preview" : "Play preview",
                accessibilityHint: "Controls reel playback",
                isSelected: isPlaying,
                action: togglePlayback
            )

            NokoriIconButton(
                systemName: "backward.end.fill",
                accessibilityLabel: "Replay preview",
                accessibilityHint: "Starts the reel from the first frame",
                action: replayPreview
            )
        }
    }

    @ViewBuilder
    private var shareControl: some View {
        if let shareURL = currentShareURL {
            ShareLink(item: shareURL) {
                primaryActionLabel(title: "Share", systemName: "square.and.arrow.up")
            }
            .buttonStyle(NokoriPressableButtonStyle())
            .accessibilityLabel("Share \(selectedFormat.rawValue) reel")
        } else {
            Button { attempt += 1 } label: {
                if assetError == nil {
                    primaryActionLabel(title: "Preparing", showsProgress: true)
                } else {
                    primaryActionLabel(title: "Retry", systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(NokoriPressableButtonStyle())
            .disabled(assetError == nil)
        }
    }

    private func primaryActionLabel(
        title: String,
        systemName: String? = nil,
        showsProgress: Bool = false
    ) -> some View {
        HStack(spacing: 7) {
            if showsProgress {
                ProgressView()
                    .controlSize(.small)
                    .tint(NokoriTheme.ink)
            } else if let systemName {
                Image(systemName: systemName)
            }

            Text(title)
                .lineLimit(1)
        }
        .font(.subheadline.weight(.bold))
        .foregroundStyle(NokoriTheme.ink)
        .padding(.horizontal, 13)
        .frame(minHeight: NokoriTheme.minimumTapTarget)
        .background(NokoriTheme.mint, in: Capsule())
    }

    private var reelDurationText: String {
        let duration = Double(frames.count) * selectedPace.seconds
        return duration.formatted(.number.precision(.fractionLength(0...2))) + "s"
    }

    private var currentShareURL: URL? {
        guard let prepared, prepared.request == request else { return nil }
        return prepared.url
    }

    // Playback never waits for a video encoder. Keep the previous image visible
    // until the next decode completes and warm just one frame ahead.
    private func playFrames() async {
        let clock = ContinuousClock()
        let interval = Duration.milliseconds(selectedPace.rawValue)
        var deadline: ContinuousClock.Instant?
        var index = currentFrame
        while frames.indices.contains(index), !Task.isCancelled {
            let image = await NokoriThumbnailLoader.shared.thumbnail(
                at: frames[index].photoURL, maxPixelSize: Self.previewImageMaxPixelSize
            )
            guard !Task.isCancelled else { return }
            currentFrame = index
            previewImage = image
            missingFrame = image == nil
            guard image != nil else {
                isPlaying = false
                return
            }
            guard isPlaying else { return }

            // Anchor timing to the clock so per-frame scheduling overhead does
            // not accumulate. After a slow decode give the frame time to show.
            var end = (deadline ?? clock.now).advanced(by: interval)
            if end <= clock.now { end = clock.now.advanced(by: interval) }
            deadline = end
            let next = (index + 1) % frames.count
            if next != 0 || selectedFormat == .gif {
                _ = await NokoriThumbnailLoader.shared.thumbnail(
                    at: frames[next].photoURL, maxPixelSize: Self.previewImageMaxPixelSize
                )
            }
            do { try await clock.sleep(until: end) } catch { return }
            guard !Task.isCancelled, isPlaying else { return }
            if next == 0 && (selectedFormat == .mp4 || reduceMotion) {
                isPlaying = false
                return
            }
            index = next
        }
    }

    private func togglePlayback() {
        if !isPlaying && currentFrame == frames.count - 1 { currentFrame = 0 }
        isPlaying.toggle()
    }

    private func replayPreview() {
        currentFrame = 0
        playbackRevision += 1
        isPlaying = true
    }

    private func prepare(_ target: ExportRequest) async {
        guard !Task.isCancelled, target == request else { return }
        discardExport()
        failure = nil
        do {
            try await Task.sleep(for: .milliseconds(180))
            let exporter = TimelapseVideoExporter()
            let url: URL
            switch target.format {
            case .mp4:
                url = try await exporter.exportVideo(
                    frames: frames, frameDuration: target.pace.seconds,
                    targetAspectRatio: Self.reelAspectRatio, targetLongEdge: MediaLayoutSpec.reelExportLongEdge
                )
            case .gif:
                url = try await exporter.exportGIF(
                    frames: frames, frameDuration: target.pace.seconds,
                    targetAspectRatio: Self.reelAspectRatio, targetLongEdge: MediaLayoutSpec.gifExportLongEdge
                )
            }
            guard !Task.isCancelled, target == request else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            prepared = (target, url)
            UIAccessibility.post(notification: .announcement, argument: "\(target.format.rawValue) ready to share.")
        } catch {
            guard !Task.isCancelled, target == request else { return }
            failure = (target, error.localizedDescription)
            UIAccessibility.post(notification: .announcement, argument: error.localizedDescription)
        }
    }

    private func discardExport() {
        if let prepared { try? FileManager.default.removeItem(at: prepared.url) }
        prepared = nil
    }

    private func makeStageSize(for containerSize: CGSize) -> CGSize {
        let maxWidth = max(containerSize.width, 1)
        let maxHeight = max(containerSize.height, 1)
        let heightFromWidth = maxWidth / Self.reelAspectRatio

        if heightFromWidth <= maxHeight {
            return CGSize(width: maxWidth, height: heightFromWidth)
        }

        return CGSize(width: maxHeight * Self.reelAspectRatio, height: maxHeight)
    }
}
