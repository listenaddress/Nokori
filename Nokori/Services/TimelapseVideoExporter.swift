//
//  TimelapseVideoExporter.swift
//  Nokori
//

import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated struct ReelSelectedFrame: Sendable {
    let id: String
    let photoURL: URL
}

nonisolated struct ReelFrameOrderItem: Equatable, Sendable {
    let id: String
    let captureDate: Date?
    let selectionIndex: Int
}

nonisolated enum ReelFrameOrder: String, CaseIterable {
    case chronological = "Oldest first"
    case reverse = "Newest first"
    case manual = "Selection order"

    func ordered(_ items: [ReelFrameOrderItem]) -> [ReelFrameOrderItem] {
        switch self {
        case .chronological: Self.sortChronological(items)
        case .reverse: Array(Self.sortChronological(items).reversed())
        case .manual: items.sorted { $0.selectionIndex < $1.selectionIndex }
        }
    }

    static func sortChronological(_ items: [ReelFrameOrderItem]) -> [ReelFrameOrderItem] {
        items.sorted { lhs, rhs in
            switch (lhs.captureDate, rhs.captureDate) {
            case let (.some(leftDate), .some(rightDate)):
                if leftDate != rightDate {
                    return leftDate < rightDate
                }
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                break
            }

            if lhs.selectionIndex != rhs.selectionIndex {
                return lhs.selectionIndex < rhs.selectionIndex
            }
            return lhs.id < rhs.id
        }
    }
}

nonisolated enum TimelapseVideoExporterError: Error, Sendable {
    case noFrames
    case unreadableFrame(Int)
    case invalidFrameDuration
    case couldNotCreateWriter
    case couldNotCreatePixelBuffer
    case couldNotAppendFrame
    case couldNotFinish
    case couldNotCreateGIFDestination
    case couldNotEncodeGIFFrame
    case couldNotFinalizeGIF
}

extension TimelapseVideoExporterError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .unreadableFrame(let number):
            return "Frame \(number) couldn’t be read. Go back and replace it or remove it from the selection."
        case .noFrames:
            return "No frames were available for export."
        case .invalidFrameDuration:
            return "The reel pace must be greater than zero."
        case .couldNotCreateWriter:
            return "Could not initialize video writer."
        case .couldNotCreatePixelBuffer:
            return "Could not create a frame buffer."
        case .couldNotAppendFrame:
            return "Could not append a frame to the video."
        case .couldNotFinish:
            return "Could not finalize video file."
        case .couldNotCreateGIFDestination:
            return "Could not initialize GIF destination."
        case .couldNotEncodeGIFFrame:
            return "Could not encode a frame into GIF."
        case .couldNotFinalizeGIF:
            return "Could not finalize GIF file."
        }
    }
}

nonisolated struct TimelapseVideoExporter: Sendable {
    private static let fallbackPortraitAspectRatio: CGFloat = 2.0 / 3.0
    private static let preferredTimescale: CMTimeScale = 600

    func exportVideo(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval = 1.0,
        targetAspectRatio: CGFloat? = nil,
        targetLongEdge: CGFloat? = nil
    ) async throws -> URL {
        guard !frames.isEmpty else {
            throw TimelapseVideoExporterError.noFrames
        }
        guard frameDuration.isFinite, frameDuration > 0 else {
            throw TimelapseVideoExporterError.invalidFrameDuration
        }

        return try await runDetachedExport {
            try await exportVideoAsync(
                frames: frames,
                frameDuration: frameDuration,
                targetAspectRatio: targetAspectRatio,
                targetLongEdge: targetLongEdge
            )
        }
    }

    func exportGIF(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval = 1.0,
        targetAspectRatio: CGFloat? = nil,
        targetLongEdge: CGFloat? = nil
    ) async throws -> URL {
        guard !frames.isEmpty else {
            throw TimelapseVideoExporterError.noFrames
        }
        guard frameDuration.isFinite, frameDuration > 0 else {
            throw TimelapseVideoExporterError.invalidFrameDuration
        }

        return try await runDetachedExport {
            try exportGIFAsync(
                frames: frames,
                frameDuration: frameDuration,
                targetAspectRatio: targetAspectRatio,
                targetLongEdge: targetLongEdge
            )
        }
    }

    private func exportVideoAsync(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval,
        targetAspectRatio: CGFloat?,
        targetLongEdge: CGFloat?
    ) async throws -> URL {
        guard let firstFrame = frames.first else {
            throw TimelapseVideoExporterError.noFrames
        }
        let firstImageSize = normalizedImageSize(at: firstFrame.photoURL) ?? CGSize(width: 1080, height: 1920)

        // Avoid attempting full-resolution exports first, which can spike memory
        // when users select many high-resolution frames.
        let strategyDimensions: [CGFloat] = [2160, 1440, 1080]
        var lastError: Error = TimelapseVideoExporterError.couldNotCreateWriter
        var attemptedRenderSizes = Set<CGSize>()

        for maxDimension in strategyDimensions {
            try Task.checkCancellation()
            do {
                let renderSize = normalizedRenderSize(
                    for: firstImageSize,
                    maxDimension: maxDimension,
                    targetAspectRatio: targetAspectRatio,
                    targetLongEdge: targetLongEdge
                )
                guard attemptedRenderSizes.insert(renderSize).inserted else {
                    continue
                }
                return try await exportVideo(
                    frames: frames,
                    frameDuration: frameDuration,
                    renderSize: renderSize
                )
            } catch TimelapseVideoExporterError.unreadableFrame(let number) {
                throw TimelapseVideoExporterError.unreadableFrame(number)
            } catch {
                try Task.checkCancellation()
                lastError = error
            }
        }

        throw lastError
    }

    private func exportGIFAsync(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval,
        targetAspectRatio: CGFloat?,
        targetLongEdge: CGFloat?
    ) throws -> URL {
        guard let firstFrame = frames.first else {
            throw TimelapseVideoExporterError.noFrames
        }
        let firstImageSize = normalizedImageSize(at: firstFrame.photoURL) ?? CGSize(width: 1080, height: 1920)
        let strategyDimensions: [CGFloat] = [2160, 1440, 1080]
        var lastError: Error = TimelapseVideoExporterError.couldNotCreateGIFDestination
        var attemptedRenderSizes = Set<CGSize>()

        for maxDimension in strategyDimensions {
            try Task.checkCancellation()
            do {
                let renderSize = normalizedRenderSize(
                    for: firstImageSize,
                    maxDimension: maxDimension,
                    targetAspectRatio: targetAspectRatio,
                    targetLongEdge: targetLongEdge
                )
                guard attemptedRenderSizes.insert(renderSize).inserted else {
                    continue
                }
                return try exportGIF(
                    frames: frames,
                    frameDuration: frameDuration,
                    renderSize: renderSize
                )
            } catch TimelapseVideoExporterError.unreadableFrame(let number) {
                throw TimelapseVideoExporterError.unreadableFrame(number)
            } catch {
                try Task.checkCancellation()
                lastError = error
            }
        }

        throw lastError
    }

    private func exportVideo(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval,
        renderSize: CGSize
    ) async throws -> URL {
        let outputURL = makeOutputURL()
        var shouldKeepOutput = false
        defer {
            if !shouldKeepOutput {
                removeOutputFileIfPresent(at: outputURL)
            }
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let writerBox = AssetWriterBox(writer)
        defer {
            if !shouldKeepOutput {
                writerBox.cancelIfWriting()
            }
        }

        let nominalFrameRate = max(
            1,
            min(60, Int32((1 / max(frameDuration, 1.0 / 60.0)).rounded()))
        )
        let compressionProps: [String: Any] = [
            AVVideoAverageBitRateKey: targetBitrate(for: renderSize),
            AVVideoExpectedSourceFrameRateKey: nominalFrameRate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
        ]
        let outputSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(renderSize.width),
            AVVideoHeightKey: Int(renderSize.height),
            AVVideoCompressionPropertiesKey: compressionProps
        ]
        guard writer.canApply(outputSettings: outputSettings, forMediaType: .video) else {
            throw TimelapseVideoExporterError.couldNotCreateWriter
        }

        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings)
        writerInput.expectsMediaDataInRealTime = false

        let sourceAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: Int(renderSize.width),
            kCVPixelBufferHeightKey as String: Int(renderSize.height),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferPoolMinimumBufferCountKey as String: 2
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: sourceAttributes
        )

        guard writer.canAdd(writerInput) else {
            throw writer.error ?? TimelapseVideoExporterError.couldNotCreateWriter
        }
        writer.add(writerInput)

        guard writer.startWriting() else {
            throw writer.error ?? TimelapseVideoExporterError.couldNotCreateWriter
        }
        writer.startSession(atSourceTime: .zero)
        guard let pixelBufferPool = adaptor.pixelBufferPool else {
            throw TimelapseVideoExporterError.couldNotCreatePixelBuffer
        }

        for (frameIndex, frame) in frames.enumerated() {
            try Task.checkCancellation()
            guard let normalizedImage = loadCGImage(
                at: frame.photoURL,
                renderSize: renderSize
            ) else {
                throw TimelapseVideoExporterError.unreadableFrame(frameIndex + 1)
            }
            while !writerInput.isReadyForMoreMediaData {
                try Task.checkCancellation()
                guard writer.status == .writing else {
                    throw writer.error ?? TimelapseVideoExporterError.couldNotAppendFrame
                }
                try await Task.sleep(for: .milliseconds(2))
            }
            try Task.checkCancellation()
            guard writer.status == .writing else {
                throw writer.error ?? TimelapseVideoExporterError.couldNotAppendFrame
            }

            let buffer = autoreleasepool { () -> CVPixelBuffer? in
                makePixelBuffer(
                    pool: pixelBufferPool,
                    renderSize: renderSize,
                    image: normalizedImage
                )
            }
            guard let buffer else {
                throw TimelapseVideoExporterError.couldNotCreatePixelBuffer
            }

            let presentationTime = CMTime(
                seconds: Double(frameIndex) * frameDuration,
                preferredTimescale: Self.preferredTimescale
            )
            guard adaptor.append(buffer, withPresentationTime: presentationTime) else {
                throw writer.error ?? TimelapseVideoExporterError.couldNotAppendFrame
            }
        }

        let endTime = CMTime(
            seconds: Double(frames.count) * frameDuration,
            preferredTimescale: Self.preferredTimescale
        )
        writerInput.markAsFinished()
        writer.endSession(atSourceTime: endTime)
        try await finishWriting(writerBox)

        guard writer.status == .completed else {
            throw writer.error ?? TimelapseVideoExporterError.couldNotFinish
        }

        try Task.checkCancellation()
        shouldKeepOutput = true
        return outputURL
    }

    private func exportGIF(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval,
        renderSize: CGSize
    ) throws -> URL {
        let outputURL = makeOutputURL(fileExtension: "gif")
        var shouldKeepOutput = false
        defer {
            if !shouldKeepOutput {
                removeOutputFileIfPresent(at: outputURL)
            }
        }

        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw TimelapseVideoExporterError.couldNotCreateGIFDestination
        }

        let gifProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(destination, gifProperties as CFDictionary)

        let frameDelay = max(0.02, frameDuration)
        let frameProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: frameDelay,
                kCGImagePropertyGIFUnclampedDelayTime: frameDelay
            ]
        ]

        for (frameIndex, frame) in frames.enumerated() {
            try Task.checkCancellation()
            guard let normalizedImage = loadCGImage(
                at: frame.photoURL,
                renderSize: renderSize
            ) else {
                throw TimelapseVideoExporterError.unreadableFrame(frameIndex + 1)
            }

            guard let renderedImage = renderCGImage(normalizedImage, renderSize: renderSize) else {
                throw TimelapseVideoExporterError.couldNotEncodeGIFFrame
            }

            CGImageDestinationAddImage(destination, renderedImage, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw TimelapseVideoExporterError.couldNotFinalizeGIF
        }

        try Task.checkCancellation()
        shouldKeepOutput = true
        return outputURL
    }

    private func finishWriting(_ writerBox: AssetWriterBox) async throws {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                writerBox.writer.finishWriting {
                    if writerBox.writer.status == .completed {
                        continuation.resume(returning: ())
                    } else {
                        continuation.resume(
                            throwing: writerBox.writer.error ?? TimelapseVideoExporterError.couldNotFinish
                        )
                    }
                }
            }
        } onCancel: {
            writerBox.cancelIfWriting()
        }
    }

    private func normalizedRenderSize(
        for sourceSize: CGSize,
        maxDimension: CGFloat?,
        targetAspectRatio: CGFloat?,
        targetLongEdge: CGFloat?
    ) -> CGSize {
        let requestedLongEdge = validPositiveDimension(targetLongEdge)
        let fallbackLongEdge = validPositiveDimension(maxDimension)
        let workingLongEdge: CGFloat?
        switch (requestedLongEdge, fallbackLongEdge) {
        case let (.some(requested), .some(fallback)):
            workingLongEdge = min(requested, fallback)
        case let (.some(requested), .none):
            workingLongEdge = requested
        case let (.none, .some(fallback)):
            workingLongEdge = fallback
        case (.none, .none):
            workingLongEdge = nil
        }
        let scaledSize = scaledSizeIfNeeded(sourceSize, maxDimension: workingLongEdge)
        let aspectRatio = resolvedAspectRatio(for: scaledSize, targetAspectRatio: targetAspectRatio)

        let resolvedSize: CGSize
        if let workingLongEdge, workingLongEdge > 0, targetAspectRatio != nil {
            resolvedSize = fixedSize(for: aspectRatio, longEdge: workingLongEdge)
        } else {
            resolvedSize = fittedSize(for: scaledSize, aspectRatio: aspectRatio)
        }

        let fallbackWidth = max(2, Int(resolvedSize.width.rounded()))
        let fallbackHeight = max(2, Int(resolvedSize.height.rounded()))
        let alignedWidth = fallbackWidth + (fallbackWidth % 2)
        let alignedHeight = fallbackHeight + (fallbackHeight % 2)
        return CGSize(width: alignedWidth, height: alignedHeight)
    }

    private func fixedSize(for aspectRatio: CGFloat, longEdge: CGFloat) -> CGSize {
        guard aspectRatio > 0, longEdge > 0 else { return CGSize(width: 1080, height: 1920) }
        if aspectRatio < 1 {
            return CGSize(width: longEdge * aspectRatio, height: longEdge)
        }
        return CGSize(width: longEdge, height: longEdge / aspectRatio)
    }

    private func resolvedAspectRatio(for size: CGSize, targetAspectRatio: CGFloat?) -> CGFloat {
        if let targetAspectRatio, targetAspectRatio.isFinite, targetAspectRatio > 0 {
            return targetAspectRatio
        }
        guard size.height > 0 else { return Self.fallbackPortraitAspectRatio }
        return size.width / size.height
    }

    private func fittedSize(for size: CGSize, aspectRatio: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0, aspectRatio > 0 else { return size }
        if aspectRatio >= 1 {
            let width = size.width
            return CGSize(width: width, height: width / aspectRatio)
        }

        let height = size.height
        return CGSize(width: height * aspectRatio, height: height)
    }

    private func scaledSizeIfNeeded(_ size: CGSize, maxDimension: CGFloat?) -> CGSize {
        guard let maxDimension else { return size }
        let largestDimension = max(size.width, size.height)
        guard largestDimension > maxDimension, largestDimension > 0 else { return size }
        let scale = maxDimension / largestDimension
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private func targetBitrate(for renderSize: CGSize) -> Int {
        let pixelsPerFrame = renderSize.width * renderSize.height
        let referencePixels: CGFloat = 1_080 * 1_920
        let resolutionScale = pixelsPerFrame / referencePixels
        let bitrate = Int((10_000_000 * resolutionScale).rounded())
        return min(16_000_000, max(4_000_000, bitrate))
    }

    private func makeOutputURL(fileExtension: String = "mp4") -> URL {
        let directory = FileManager.default.temporaryDirectory
        let url = directory.appendingPathComponent("nokori-timelapse-\(UUID().uuidString).\(fileExtension)")
        return url
    }

    private func runDetachedExport(
        operation: @escaping @Sendable () async throws -> URL
    ) async throws -> URL {
        try Task.checkCancellation()

        let exportTask = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try await operation()
        }

        return try await withTaskCancellationHandler {
            let outputURL = try await exportTask.value
            do {
                try Task.checkCancellation()
                return outputURL
            } catch {
                removeOutputFileIfPresent(at: outputURL)
                throw error
            }
        } onCancel: {
            exportTask.cancel()
        }
    }

    private func validPositiveDimension(_ value: CGFloat?) -> CGFloat? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private func removeOutputFileIfPresent(at url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func makePixelBuffer(
        pool: CVPixelBufferPool,
        renderSize: CGSize,
        image: CGImage
    ) -> CVPixelBuffer? {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer)
        guard status == kCVReturnSuccess, let pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(pixelBuffer),
            width: Int(renderSize.width),
            height: Int(renderSize.height),
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return nil
        }

        let sourceSize = CGSize(width: max(1, image.width), height: max(1, image.height))
        let drawRect = aspectFillRect(for: sourceSize, in: CGRect(origin: .zero, size: renderSize))
        // Pooled buffers may contain earlier frames under transparent pixels.
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(origin: .zero, size: renderSize))
        context.interpolationQuality = .high
        context.draw(image, in: drawRect)

        return pixelBuffer
    }

    private func normalizedImageSize(at url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return orientedSize(of: source)
    }

    private func orientedSize(of source: CGImageSource) -> CGSize? {
        guard let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation)
            ? CGSize(width: height, height: width)
            : CGSize(width: width, height: height)
    }

    private func loadCGImage(at url: URL, renderSize: CGSize) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // Size the decode for the visible crop. A landscape source needs more
        // pixels along its long edge to fill a portrait export without blurring.
        let size = orientedSize(of: source) ?? renderSize
        let crop = aspectFillRect(for: size, in: CGRect(origin: .zero, size: renderSize))
        let maxPixelSize = Int(min(4096, max(crop.width, crop.height).rounded(.up)))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCache: false,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceThumbnailMaxPixelSize: max(2, maxPixelSize)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func aspectFillRect(for sourceSize: CGSize, in bounds: CGRect) -> CGRect {
        guard sourceSize.width > 0, sourceSize.height > 0 else { return bounds }
        let widthScale = bounds.width / sourceSize.width
        let heightScale = bounds.height / sourceSize.height
        let scale = max(widthScale, heightScale)
        let scaledSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        let origin = CGPoint(
            x: bounds.midX - (scaledSize.width / 2),
            y: bounds.midY - (scaledSize.height / 2)
        )
        return CGRect(origin: origin, size: scaledSize)
    }

    private func renderCGImage(_ image: CGImage, renderSize: CGSize) -> CGImage? {
        let width = max(2, Int(renderSize.width.rounded()))
        let height = max(2, Int(renderSize.height.rounded()))
        let renderBounds = CGRect(x: 0, y: 0, width: width, height: height)

        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.interpolationQuality = .high
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(renderBounds)

        let sourceSize = CGSize(width: max(1, image.width), height: max(1, image.height))
        let drawRect = aspectFillRect(for: sourceSize, in: renderBounds)
        context.draw(image, in: drawRect)

        return context.makeImage()
    }
}

// Encoding mutations stay on one detached task. This box only lets the writer's
// thread-safe status/cancellation surface cross the finish callback boundary.
private nonisolated final class AssetWriterBox: @unchecked Sendable {
    let writer: AVAssetWriter

    init(_ writer: AVAssetWriter) {
        self.writer = writer
    }

    func cancelIfWriting() {
        guard writer.status == .writing else { return }
        writer.cancelWriting()
    }
}
