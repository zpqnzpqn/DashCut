import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import DashCutCore

final class MediaEngineTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("DashCutMediaTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    // MARK: - TimestampParser Tests

    func testTimestampParserSupportsSixPlusDashcamFormats() throws {
        let tz = TimeZone(secondsFromGMT: 8 * 3600)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz

        let cases: [(filename: String, year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int)] = [
            ("20261226_143000.mp4", 2026, 12, 26, 14, 30, 0),
            ("2026-12-26_14-30-00.mov", 2026, 12, 26, 14, 30, 0),
            ("FILE261226-143012F.TS", 2026, 12, 26, 14, 30, 12),
            ("NO20261226-143000-000123.MP4", 2026, 12, 26, 14, 30, 0),
            ("REC_20261226_143000_F.mp4", 2026, 12, 26, 14, 30, 0),
            ("20261226143000_0001.mp4", 2026, 12, 26, 14, 30, 0),
            ("2026_1226_143000_001.MP4", 2026, 12, 26, 14, 30, 0),
        ]

        for testCase in cases {
            let parsed = TimestampParser.parseFromFilename(testCase.filename, timeZone: tz)
            XCTAssertNotNil(parsed, "Expected to parse timestamp from \(testCase.filename)")
            if let parsed {
                let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: parsed)
                XCTAssertEqual(comps.year, testCase.year, testCase.filename)
                XCTAssertEqual(comps.month, testCase.month, testCase.filename)
                XCTAssertEqual(comps.day, testCase.day, testCase.filename)
                XCTAssertEqual(comps.hour, testCase.hour, testCase.filename)
                XCTAssertEqual(comps.minute, testCase.minute, testCase.filename)
                XCTAssertEqual(comps.second, testCase.second, testCase.filename)
            }
        }

        // Invalid calendar date (Feb 30) must return nil.
        XCTAssertNil(TimestampParser.parseFromFilename("20260230_143000.mp4", timeZone: tz))
        // Unrelated filename must return nil.
        XCTAssertNil(TimestampParser.parseFromFilename("dashcam_clip_sample.mp4", timeZone: tz))
    }

    func testTimestampParserTrimOffsetAndFallback() async throws {
        let tz = TimeZone(secondsFromGMT: 0)!
        let baseDate = try XCTUnwrap(TimestampParser.parseFromFilename("20261226_143000.mp4", timeZone: tz))
        let adjusted = TimestampParser.adjustedDate(baseDate: baseDate, trimStartSeconds: 12.5)
        XCTAssertEqual(adjusted.timeIntervalSince(baseDate), 12.5, accuracy: 0.001)

        // Fallback to filesystem modification date when filename has no timestamp.
        let dummyURL = tempRoot.appendingPathComponent("no_timestamp_here.bin")
        try Data("hello".utf8).write(to: dummyURL)
        let detected = await TimestampParser.detectStartDate(for: dummyURL, timeZone: tz)
        XCTAssertNotNil(detected)
    }

    // MARK: - TimelineMapper Tests

    func testTimelineMapperMapsAndClampsAcrossClips() throws {
        let clipA = VideoClip(
            originalURL: URL(fileURLWithPath: "/tmp/a.mp4"),
            playbackURL: URL(fileURLWithPath: "/tmp/a.mp4"),
            durationSeconds: 10.0,
            fps: 30.0,
            naturalWidth: 1920,
            naturalHeight: 1080
        )
        let clipB = VideoClip(
            originalURL: URL(fileURLWithPath: "/tmp/b.mp4"),
            playbackURL: URL(fileURLWithPath: "/tmp/b.mp4"),
            durationSeconds: 15.0,
            fps: 30.0,
            naturalWidth: 1920,
            naturalHeight: 1080
        )

        let mapper = TimelineMapper(clips: [clipA, clipB])
        XCTAssertEqual(mapper.totalDuration, 25.0, accuracy: 0.0001)

        let pos0 = try XCTUnwrap(mapper.map(timelineSeconds: -2.0))
        XCTAssertEqual(pos0.clipIndex, 0)
        XCTAssertEqual(pos0.localTimeSeconds, 0.0, accuracy: 0.0001)

        let posMid = try XCTUnwrap(mapper.map(timelineSeconds: 12.5))
        XCTAssertEqual(posMid.clipIndex, 1)
        XCTAssertEqual(posMid.clip.id, clipB.id)
        XCTAssertEqual(posMid.localTimeSeconds, 2.5, accuracy: 0.0001)

        let posEnd = try XCTUnwrap(mapper.map(timelineSeconds: 99.0))
        XCTAssertEqual(posEnd.clipIndex, 1)
        XCTAssertEqual(posEnd.localTimeSeconds, 15.0, accuracy: 0.0001)
    }

    // MARK: - TS Import & Remux Tests

    func testImportTSClipRemuxesToPlayableAVAsset() async throws {
        let tsURL = try SyntheticVideoFactory.generateVideo(
            in: tempRoot,
            filename: "FILE261226-143012F.TS",
            format: .ts,
            durationSeconds: 2.0
        )
        let sessionDir = tempRoot.appendingPathComponent("session", isDirectory: true)

        let engine = VideoEngine()
        let clip = try await engine.importClip(url: tsURL, sessionDirectory: sessionDir)

        XCTAssertEqual(clip.originalURL, tsURL)
        XCTAssertNotEqual(clip.playbackURL, tsURL)
        XCTAssertEqual(clip.playbackURL.pathExtension.lowercased(), "mp4")
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.playbackURL.path))
        XCTAssertEqual(clip.naturalWidth, 640)
        XCTAssertEqual(clip.naturalHeight, 360)
        XCTAssertNotNil(clip.detectedStartDate)

        // Confirm AVFoundation can natively load and play the remuxed clip.
        let asset = AVURLAsset(url: clip.playbackURL)
        let isPlayable = try await asset.load(.isPlayable)
        let duration = try await asset.load(.duration)
        XCTAssertTrue(isPlayable, "Remuxed .TS clip must be playable by AVAsset")
        XCTAssertGreaterThan(duration.seconds, 1.5)
    }

    // MARK: - Multi-Clip Merge + Trim + Mute Tests

    func testExportMergedVideoMultiClipTrimAndMute() async throws {
        let clip1URL = try SyntheticVideoFactory.generateVideo(
            in: tempRoot,
            filename: "20261226_143000.mp4",
            format: .mp4,
            durationSeconds: 2.0
        )
        let clip2URL = try SyntheticVideoFactory.generateVideo(
            in: tempRoot,
            filename: "20261226_143002.mp4",
            format: .mp4,
            durationSeconds: 2.0
        )

        let sessionDir = tempRoot.appendingPathComponent("session_merge", isDirectory: true)
        let runner = FFmpegRunner()
        let engine = VideoEngine(ffmpeg: runner)

        let clip1 = try await engine.importClip(url: clip1URL, sessionDirectory: sessionDir)
        let clip2 = try await engine.importClip(url: clip2URL, sessionDirectory: sessionDir)

        let outputURL = tempRoot.appendingPathComponent("merged_trimmed_muted.mp4")
        let options = ExportOptions(
            codec: .h264,
            maxTotalSizeMB: nil,
            muteAudio: true,
            trimStartSeconds: 0.5,
            trimEndSeconds: 3.0
        )

        let exportedURL = try await engine.exportMergedVideo(
            clips: [clip1, clip2],
            options: options,
            videoBudgetBytes: nil,
            outputURL: outputURL,
            onProgress: nil
        )

        XCTAssertEqual(exportedURL, outputURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportedURL.path))

        let probe = try await runner.probe(url: exportedURL)
        XCTAssertEqual(probe.durationSeconds, 2.5, accuracy: 0.25)
        XCTAssertFalse(probe.hasAudio, "Muted export must have 0 audio tracks")
        XCTAssertEqual(probe.width, 640)
        XCTAssertEqual(probe.height, 360)
    }

    // MARK: - 2-Pass Size Cap Tests

    func testExportMergedVideoTwoPassSizeCapStrictlyUnderBudget() async throws {
        let clipURL = try SyntheticVideoFactory.generateVideo(
            in: tempRoot,
            filename: "20261226_143100.mp4",
            format: .mp4,
            durationSeconds: 3.0
        )

        let sessionDir = tempRoot.appendingPathComponent("session_cap", isDirectory: true)
        let runner = FFmpegRunner()
        let engine = VideoEngine(ffmpeg: runner)
        let clip = try await engine.importClip(url: clipURL, sessionDirectory: sessionDir)

        let budgetBytes: Int64 = 500_000 // 500 KB budget
        let outputURL = tempRoot.appendingPathComponent("capped_2pass.mp4")
        let options = ExportOptions(
            codec: .h264,
            maxTotalSizeMB: 0.5,
            muteAudio: true
        )

        let exportedURL = try await engine.exportMergedVideo(
            clips: [clip],
            options: options,
            videoBudgetBytes: budgetBytes,
            outputURL: outputURL,
            onProgress: nil
        )

        let attrs = try FileManager.default.attributesOfItem(atPath: exportedURL.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? Int64.max
        XCTAssertGreaterThan(fileSize, 0)
        XCTAssertLessThan(fileSize, budgetBytes, "2-pass output (\(fileSize) bytes) must be strictly under budget (\(budgetBytes) bytes)")

        let probe = try await runner.probe(url: exportedURL)
        XCTAssertEqual(probe.durationSeconds, 3.0, accuracy: 0.3)
    }

    // MARK: - FrameExtractor Tests

    func testFrameExtractorStepsThreeConsecutiveFramesWithDistinctPixels() async throws {
        let clipURL = try SyntheticVideoFactory.generateVideo(
            in: tempRoot,
            filename: "20261226_143200.mp4",
            format: .mp4,
            durationSeconds: 2.0,
            width: 640,
            height: 360,
            fps: 30
        )

        let sessionDir = tempRoot.appendingPathComponent("session_frames", isDirectory: true)
        let framesDir = tempRoot.appendingPathComponent("extracted_frames", isDirectory: true)
        let engine = VideoEngine()
        let clip = try await engine.importClip(url: clipURL, sessionDirectory: sessionDir)

        let extractor = FrameExtractor()
        let t0 = 0.2
        let t1 = extractor.stepTime(clips: [clip], from: t0, framesDelta: 1)
        let t2 = extractor.stepTime(clips: [clip], from: t1, framesDelta: 1)

        XCTAssertGreaterThan(t1, t0)
        XCTAssertGreaterThan(t2, t1)
        XCTAssertEqual(t1 - t0, 1.0 / 30.0, accuracy: 0.0001)
        XCTAssertEqual(t2 - t1, 1.0 / 30.0, accuracy: 0.0001)

        let frame0 = try await extractor.extractFrame(clips: [clip], atTime: t0, outputDirectory: framesDir)
        let frame1 = try await extractor.extractFrame(clips: [clip], atTime: t1, outputDirectory: framesDir)
        let frame2 = try await extractor.extractFrame(clips: [clip], atTime: t2, outputDirectory: framesDir)

        for frame in [frame0, frame1, frame2] {
            XCTAssertEqual(frame.pixelWidth, 640)
            XCTAssertEqual(frame.pixelHeight, 360)
            XCTAssertEqual(frame.sourceClipID, clip.id)
            XCTAssertNotNil(frame.capturedDate)
            XCTAssertTrue(FileManager.default.fileExists(atPath: frame.imageURL.path))
        }

        let pixels0 = try loadRGBAPixels(from: frame0.imageURL, expectedWidth: 640, expectedHeight: 360)
        let pixels1 = try loadRGBAPixels(from: frame1.imageURL, expectedWidth: 640, expectedHeight: 360)
        let pixels2 = try loadRGBAPixels(from: frame2.imageURL, expectedWidth: 640, expectedHeight: 360)

        XCTAssertNotEqual(pixels0, pixels1, "Frame 0 and Frame 1 must have distinct pixel bytes")
        XCTAssertNotEqual(pixels1, pixels2, "Frame 1 and Frame 2 must have distinct pixel bytes")
        XCTAssertNotEqual(pixels0, pixels2, "Frame 0 and Frame 2 must have distinct pixel bytes")
    }

    // MARK: - Stale Temp Session Cleanup Test

    func testCleanupStaleTempSessionsRemovesOnlyOldEntries() throws {
        let sessionsRoot = tempRoot.appendingPathComponent("DashCutSessions", isDirectory: true)
        let oldDir = sessionsRoot.appendingPathComponent("old_session", isDirectory: true)
        let freshDir = sessionsRoot.appendingPathComponent("fresh_session", isDirectory: true)
        try FileManager.default.createDirectory(at: oldDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: freshDir, withIntermediateDirectories: true)

        let twoDaysAgo = Date().addingTimeInterval(-2 * 86_400)
        try FileManager.default.setAttributes([.modificationDate: twoDaysAgo], ofItemAtPath: oldDir.path)

        VideoEngine.cleanupStaleTempSessions(olderThanSeconds: 3_600, in: sessionsRoot)

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshDir.path))
    }

    // MARK: - Helpers

    private func loadRGBAPixels(from url: URL, expectedWidth: Int, expectedHeight: Int) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            XCTFail("Failed to decode CGImage at \(url.path)")
            return Data()
        }

        XCTAssertEqual(cgImage.width, expectedWidth)
        XCTAssertEqual(cgImage.height, expectedHeight)

        let bytesPerRow = expectedWidth * 4
        var data = Data(count: bytesPerRow * expectedHeight)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        data.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: expectedWidth,
                    height: expectedHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else {
                XCTFail("Failed to create CGContext")
                return
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: expectedWidth, height: expectedHeight))
        }

        return data
    }
}
