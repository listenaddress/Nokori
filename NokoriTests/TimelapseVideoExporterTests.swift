//
//  TimelapseVideoExporterTests.swift
//  NokoriTests
//

import AVFoundation
import Foundation
import Testing
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Nokori

@MainActor
struct TimelapseVideoExporterTests {
    @Test
    func videoHonorsQuarterSecondPaceAndRequestedLayout() async throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("TimelapseVideoExporterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let frameURLs = try [CGColor(gray: 0, alpha: 1), CGColor(gray: 1, alpha: 1)].enumerated().map { index, color in
            let url = rootURL.appendingPathComponent("frame-\(index).png")
            try Self.imageData(color: color).write(to: url, options: .atomic)
            return url
        }
        let frames = frameURLs.enumerated().map { index, url in
            ReelSelectedFrame(id: "frame-\(index)", photoURL: url)
        }

        let outputURL = try await TimelapseVideoExporter().exportVideo(
            frames: frames,
            frameDuration: 0.25,
            targetAspectRatio: 2.0 / 3.0,
            targetLongEdge: 300
        )
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let asset = AVURLAsset(url: outputURL)
        let duration = try await asset.load(.duration)
        #expect(abs(duration.seconds - 0.5) < 0.08)

        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(tracks.first)
        let naturalSize = try await track.load(.naturalSize)
        #expect(abs(naturalSize.width - 200) < 1)
        #expect(abs(naturalSize.height - 300) < 1)
    }

    @Test
    func invalidFrameDurationIsRejectedBeforeExport() async {
        do {
            _ = try await TimelapseVideoExporter().exportVideo(
                frames: [ReelSelectedFrame(id: "missing", photoURL: URL(fileURLWithPath: "/missing"))],
                frameDuration: 0
            )
            Issue.record("A zero frame duration should be rejected")
        } catch TimelapseVideoExporterError.invalidFrameDuration {
            // Expected.
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test
    func gifKeepsEveryFrameAndItsDelay() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.imageData(color: CGColor(gray: 0.5, alpha: 1)).write(to: url)
        let frames = (0..<3).map { ReelSelectedFrame(id: String($0), photoURL: url) }
        let output = try await TimelapseVideoExporter().exportGIF(
            frames: frames, frameDuration: 0.25, targetAspectRatio: 2.0 / 3, targetLongEdge: 300
        )
        defer { try? FileManager.default.removeItem(at: output) }
        let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 3)
        for index in frames.indices {
            let image = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            #expect(image.width == 200 && image.height == 300)
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            #expect(gif?[kCGImagePropertyGIFDelayTime] as? Double == 0.25)
        }
    }

    @Test
    func unreadableFrameReportsItsPlaybackPosition() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        try Self.imageData(color: CGColor(gray: 1, alpha: 1)).write(to: url)
        let frames = [
            ReelSelectedFrame(id: "first", photoURL: url),
            ReelSelectedFrame(id: "missing", photoURL: url.appendingPathExtension("missing"))
        ]
        do {
            _ = try await TimelapseVideoExporter().exportGIF(frames: frames, targetLongEdge: 120)
            Issue.record("An incomplete reel must fail")
        } catch TimelapseVideoExporterError.unreadableFrame(let number) {
            #expect(number == 2)
        }
    }

    private static func imageData(color: CGColor) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: 40, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
