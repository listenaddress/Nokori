//
//  TimelapseVideoExporter.swift
//  Nokori
//

import AVFoundation
import CoreVideo
import Foundation
import UIKit

struct ReelSelectedFrame {
    let id: String
    let image: UIImage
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
        }
    }
}

struct TimelapseVideoExporter {
    private let framesPerSecond: Int32 = 1
    private let maxDimension: CGFloat = 1080

    func exportVideo(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval = 1.0
    ) async throws -> URL {
        guard !frames.isEmpty else {
            throw TimelapseVideoExporterError.noFrames
        }

        return try await Task.detached(priority: .userInitiated) {
            try await exportVideoAsync(frames: frames, frameDuration: frameDuration)
        }.value
    }

    private func exportVideoAsync(
        frames: [ReelSelectedFrame],
        frameDuration: TimeInterval
    ) async throws -> URL {
        let uiImages = frames.map(\.image)
        guard let firstImage = uiImages.first else {
            throw TimelapseVideoExporterError.noFrames
        }

        let renderSize = normalizedRenderSize(for: firstImage.size)
        let outputURL = makeOutputURL()

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        let compressionProps: [String: Any] = [AVVideoAverageBitRateKey: 2_000_000]
        let outputSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(renderSize.width),
            AVVideoHeightKey: Int(renderSize.height),
            AVVideoCompressionPropertiesKey: compressionProps
        ]
        let writerInput = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings)
        writerInput.expectsMediaDataInRealTime = false

        let sourceAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: Int(renderSize.width),
            kCVPixelBufferHeightKey as String: Int(renderSize.height),
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: sourceAttributes
        )

        guard writer.canAdd(writerInput) else {
            throw TimelapseVideoExporterError.couldNotCreateWriter
        }
        writer.add(writerInput)

        guard writer.startWriting() else {
            throw TimelapseVideoExporterError.couldNotCreateWriter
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

        for image in uiImages {
            for _ in 0..<repeatedFrameCount {
                while !writerInput.isReadyForMoreMediaData {
                    Thread.sleep(forTimeInterval: 0.002)
                }

                guard let buffer = makePixelBuffer(
                    pool: pixelBufferPool,
                    renderSize: renderSize,
                    image: image
                ) else {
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

    private func normalizedRenderSize(for sourceSize: CGSize) -> CGSize {
        let width = max(sourceSize.width, 1)
        let height = max(sourceSize.height, 1)
        let scale = min(1, maxDimension / max(width, height))

        let rawWidth = max(2, Int((width * scale).rounded()))
        let rawHeight = max(2, Int((height * scale).rounded()))

        let alignedWidth = max(16, rawWidth - (rawWidth % 16))
        let alignedHeight = max(16, rawHeight - (rawHeight % 16))
        return CGSize(width: alignedWidth, height: alignedHeight)
    }

    private func makeOutputURL() -> URL {
        let directory = FileManager.default.temporaryDirectory
        let url = directory.appendingPathComponent("nokori-timelapse-\(UUID().uuidString).mp4")
        return url
    }

    private func makePixelBuffer(
        pool: CVPixelBufferPool,
        renderSize: CGSize,
        image: UIImage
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

        context.setFillColor(UIColor.black.cgColor)
        context.fill(CGRect(origin: .zero, size: renderSize))

        let sourceSize = image.size.width > 0 && image.size.height > 0 ? image.size : renderSize
        let drawRect = AVMakeRect(aspectRatio: sourceSize, insideRect: CGRect(origin: .zero, size: renderSize))
        guard let normalizedCGImage = normalizedCGImage(from: image) else {
            return nil
        }

        context.draw(normalizedCGImage, in: drawRect)

        return pixelBuffer
    }

    private func normalizedCGImage(from image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cgImage = image.cgImage {
            return cgImage
        }

        let size = CGSize(
            width: max(1, image.size.width),
            height: max(1, image.size.height)
        )
        let renderer = UIGraphicsImageRenderer(size: size)
        let normalized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return normalized.cgImage
    }
}
