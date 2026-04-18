//
//  TimelapseVideoExporter.swift
//  Nokori
//

import AVFoundation
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import UIKit

struct ReelSelectedFrame {
    let id: String
    let photoURL: URL
}

struct ReelFrameOrderItem: Equatable {
    let id: String
    let captureDate: Date?
    let selectionIndex: Int
}

enum ReelFrameOrder {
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

enum TimelapseVideoExporterError: Error {
    case noFrames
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
        case .noFrames:
            return "No frames were available for export."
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

struct TimelapseVideoExporter {
    private let framesPerSecond: Int32 = 1

    func exportVideo(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval = 1.0,
        targetAspectRatio: CGFloat? = nil,
        targetLongEdge: CGFloat? = nil
    ) async throws -> URL {
        guard !frames.isEmpty else {
            throw TimelapseVideoExporterError.noFrames
        }

        return try await Task.detached(priority: .userInitiated) {
            try await exportVideoAsync(
                frames: frames,
                frameDuration: frameDuration,
                targetAspectRatio: targetAspectRatio,
                targetLongEdge: targetLongEdge
            )
        }.value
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

        return try await Task.detached(priority: .userInitiated) {
            try exportGIFAsync(
                frames: frames,
                frameDuration: frameDuration,
                targetAspectRatio: targetAspectRatio,
                targetLongEdge: targetLongEdge
            )
        }.value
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
        let strategyDimensions: [CGFloat?] = [2160, 1440, 1080]
        var lastError: Error = TimelapseVideoExporterError.couldNotCreateWriter

        for maxDimension in strategyDimensions {
            do {
                let renderSize = normalizedRenderSize(
                    for: firstImageSize,
                    maxDimension: maxDimension,
                    targetAspectRatio: targetAspectRatio,
                    targetLongEdge: targetLongEdge
                )
                return try await exportVideo(
                    frames: frames,
                    frameDuration: frameDuration,
                    renderSize: renderSize
                )
            } catch {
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
        let strategyDimensions: [CGFloat?] = [2160, 1440, 1080]
        var lastError: Error = TimelapseVideoExporterError.couldNotCreateGIFDestination

        for maxDimension in strategyDimensions {
            do {
                let renderSize = normalizedRenderSize(
                    for: firstImageSize,
                    maxDimension: maxDimension,
                    targetAspectRatio: targetAspectRatio,
                    targetLongEdge: targetLongEdge
                )
                return try exportGIF(
                    frames: frames,
                    frameDuration: frameDuration,
                    renderSize: renderSize
                )
            } catch {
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
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)

        let compressionProps: [String: Any] = [
            AVVideoAverageBitRateKey: targetBitrate(for: renderSize),
            AVVideoExpectedSourceFrameRateKey: framesPerSecond,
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

        let repeatedFrameCount = max(
            1,
            Int((frameDuration * Double(framesPerSecond)).rounded(.toNearestOrAwayFromZero))
        )
        var frameIndex: Int64 = 0
        var didAppendAnyFrame = false
        let frameDurationTime = CMTime(value: 1, timescale: framesPerSecond)

        let thumbnailMaxPixelSize = Int(max(renderSize.width, renderSize.height))
        for frame in frames {
            guard let normalizedImage = loadCGImage(
                at: frame.photoURL,
                maxPixelSize: thumbnailMaxPixelSize
            ) else {
                throw TimelapseVideoExporterError.couldNotCreatePixelBuffer
            }
            for _ in 0..<repeatedFrameCount {
                while !writerInput.isReadyForMoreMediaData {
                    Thread.sleep(forTimeInterval: 0.002)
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

                let presentationTime = CMTimeMultiply(frameDurationTime, multiplier: Int32(frameIndex))
                guard adaptor.append(buffer, withPresentationTime: presentationTime) else {
                    throw writer.error ?? TimelapseVideoExporterError.couldNotAppendFrame
                }
                frameIndex += 1
                didAppendAnyFrame = true
            }
        }

        guard didAppendAnyFrame else {
            throw TimelapseVideoExporterError.noFrames
        }

        writerInput.markAsFinished()
        try await finishWriting(writer)

        guard writer.status == .completed else {
            throw writer.error ?? TimelapseVideoExporterError.couldNotFinish
        }

        return outputURL
    }

    private func exportGIF(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval,
        renderSize: CGSize
    ) throws -> URL {
        let outputURL = makeOutputURL(fileExtension: "gif")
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

        let thumbnailMaxPixelSize = Int(max(renderSize.width, renderSize.height))
        for frame in frames {
            guard let normalizedImage = loadCGImage(
                at: frame.photoURL,
                maxPixelSize: thumbnailMaxPixelSize
            ) else {
                throw TimelapseVideoExporterError.couldNotEncodeGIFFrame
            }

            guard let renderedImage = renderCGImage(normalizedImage, renderSize: renderSize) else {
                throw TimelapseVideoExporterError.couldNotEncodeGIFFrame
            }

            CGImageDestinationAddImage(destination, renderedImage, frameProperties as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            throw TimelapseVideoExporterError.couldNotFinalizeGIF
        }

        return outputURL
    }

    private func finishWriting(_ writer: AVAssetWriter) async throws {
        try await withCheckedThrowingContinuation { continuation in
            writer.finishWriting {
                if writer.status == .completed {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: writer.error ?? TimelapseVideoExporterError.couldNotFinish)
                }
            }
        }
    }

    private func normalizedRenderSize(
        for sourceSize: CGSize,
        maxDimension: CGFloat?,
        targetAspectRatio: CGFloat?,
        targetLongEdge: CGFloat?
    ) -> CGSize {
        let workingLongEdge = targetLongEdge ?? maxDimension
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
        if let targetAspectRatio, targetAspectRatio > 0 {
            return targetAspectRatio
        }
        guard size.height > 0 else { return 9.0 / 16.0 }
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
        // High bitrate to preserve still-image detail frame-to-frame.
        let bitsPerPixel: CGFloat = 4.5
        let bitrate = Int((pixelsPerFrame * CGFloat(framesPerSecond) * bitsPerPixel).rounded())
        return max(10_000_000, bitrate)
    }

    private func makeOutputURL(fileExtension: String = "mp4") -> URL {
        let directory = FileManager.default.temporaryDirectory
        let url = directory.appendingPathComponent("nokori-timelapse-\(UUID().uuidString).\(fileExtension)")
        return url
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
        context.draw(image, in: drawRect)

        return pixelBuffer
    }

    private func normalizedImageSize(at url: URL) -> CGSize? {
        guard let normalizedImage = loadCGImage(at: url, maxPixelSize: 4096) else {
            return nil
        }
        return CGSize(width: normalizedImage.width, height: normalizedImage.height)
    }

    private func loadCGImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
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
        context.setFillColor(UIColor.black.cgColor)
        context.fill(renderBounds)

        let sourceSize = CGSize(width: max(1, image.width), height: max(1, image.height))
        let drawRect = aspectFillRect(for: sourceSize, in: renderBounds)
        context.draw(image, in: drawRect)

        return context.makeImage()
    }
}
