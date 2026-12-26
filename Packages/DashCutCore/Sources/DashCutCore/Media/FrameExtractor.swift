import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Errors thrown by `FrameExtractor` when extracting native-resolution still frames.
public enum FrameExtractorError: Error, LocalizedError, Sendable {
    case emptyClips
    case imageEncodingFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .emptyClips:
            return "Cannot extract a frame when no clips are loaded."
        case .imageEncodingFailed(let url):
            return "Failed to write extracted frame image to \(url.path)."
        }
    }
}

/// Extracts frame-accurate, native-resolution still frames directly from individual source clips.
public struct FrameExtractor: FrameExtracting, Sendable {
    public init() {}

    public func extractFrame(
        clips: [VideoClip],
        atTime: Double,
        outputDirectory: URL
    ) async throws -> CapturedFrame {
        let mapper = TimelineMapper(clips: clips)
        guard let position = mapper.map(timelineSeconds: atTime) else {
            throw FrameExtractorError.emptyClips
        }

        let clip = position.clip
        let safeLocalTime: Double
        if clip.durationSeconds > 0.002 && position.localTimeSeconds >= clip.durationSeconds - 0.001 {
            safeLocalTime = max(0.0, clip.durationSeconds - 0.002)
        } else {
            safeLocalTime = max(0.0, position.localTimeSeconds)
        }

        let asset = AVURLAsset(url: clip.playbackURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = .zero

        let requestedCMTime = CMTime(seconds: safeLocalTime, preferredTimescale: 60_000)
        let (cgImage, _) = try await generator.image(at: requestedCMTime)

        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let outputURL = outputDirectory.appendingPathComponent("frame_\(UUID().uuidString).png")

        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw FrameExtractorError.imageEncodingFailed(outputURL)
        }

        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw FrameExtractorError.imageEncodingFailed(outputURL)
        }

        let clampedTimeline = min(max(0.0, atTime), mapper.totalDuration)
        let capturedDate = clip.detectedStartDate.map {
            TimestampParser.adjustedDate(baseDate: $0, trimStartSeconds: position.localTimeSeconds)
        }

        return CapturedFrame(
            timestampSeconds: clampedTimeline,
            sourceClipID: clip.id,
            capturedDate: capturedDate,
            imageURL: outputURL,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height
        )
    }

    public func stepTime(
        clips: [VideoClip],
        from: Double,
        framesDelta: Int
    ) -> Double {
        let mapper = TimelineMapper(clips: clips)
        guard let position = mapper.map(timelineSeconds: from) else {
            return max(0.0, from)
        }

        let frameDuration = Self.rationalFrameDuration(forFPS: position.clip.fps)
        let stepped = from + Double(framesDelta) * frameDuration
        return min(max(0.0, stepped), mapper.totalDuration)
    }

    /// Computes exact rational frame duration for common NTSC / integer frame rates.
    static func rationalFrameDuration(forFPS fps: Double) -> Double {
        guard fps.isFinite, fps > 0 else {
            return 1.0 / 30.0
        }

        let ntscRates: [(nominal: Double, numerator: Double, denominator: Double)] = [
            (23.976, 1001.0, 24_000.0),
            (29.97, 1001.0, 30_000.0),
            (59.94, 1001.0, 60_000.0),
            (119.88, 1001.0, 120_000.0),
        ]

        for rate in ntscRates where abs(fps - rate.nominal) < 0.02 {
            return rate.numerator / rate.denominator
        }

        let rounded = fps.rounded()
        if abs(fps - rounded) < 0.01, rounded > 0 {
            return 1.0 / rounded
        }

        return 1.0 / fps
    }
}
