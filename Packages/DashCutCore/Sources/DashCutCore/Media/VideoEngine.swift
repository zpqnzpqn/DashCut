import Foundation

/// Errors thrown by `VideoEngine` during clip import or merged video export.
public enum VideoEngineError: Error, LocalizedError, Sendable {
    case emptyClips
    case invalidTrimRange(start: Double, end: Double)
    case outputMissing

    public var errorDescription: String? {
        switch self {
        case .emptyClips:
            return "Cannot export video with no clips."
        case .invalidTrimRange(let start, let end):
            return "Invalid trim range: start (\(start)s) must be less than end (\(end)s)."
        case .outputMissing:
            return "Export completed without producing the expected output file."
        }
    }
}

/// Handles dashcam clip import (including `.ts` remuxing for AVFoundation) and multi-clip export.
public struct VideoEngine: VideoEngineProtocol, Sendable {
    private static let remuxExtensions: Set<String> = ["ts", "mts", "m2ts"]
    private static let copyableAudioCodecs: Set<String> = ["aac", "mp3"]

    public let ffmpeg: any FFmpegRunning

    public init(ffmpeg: any FFmpegRunning = FFmpegRunner()) {
        self.ffmpeg = ffmpeg
    }

    // MARK: - Import

    public func importClip(url: URL, sessionDirectory: URL) async throws -> VideoClip {
        let initialProbe = try await ffmpeg.probe(url: url)
        let detectedDate = await TimestampParser.detectStartDate(for: url)

        let ext = url.pathExtension.lowercased()
        let playbackURL: URL
        let finalProbe: VideoProbeInfo

        if Self.remuxExtensions.contains(ext) {
            try FileManager.default.createDirectory(at: sessionDirectory, withIntermediateDirectories: true)
            let stem = url.deletingPathExtension().lastPathComponent
            let remuxURL = sessionDirectory.appendingPathComponent("\(UUID().uuidString)_\(stem).mp4")

            var args: [String] = [
                "-y",
                "-fflags", "+genpts",
                "-i", url.path,
                "-map", "0:v:0",
                "-map", "0:a:0?",
                "-c:v", "copy",
            ]

            if initialProbe.hasAudio {
                let audioCodec = initialProbe.audioCodec?.lowercased() ?? ""
                if Self.copyableAudioCodecs.contains(audioCodec) {
                    args.append(contentsOf: ["-c:a", "copy"])
                } else {
                    args.append(contentsOf: ["-c:a", "aac", "-b:a", "128k"])
                }
            }

            args.append(contentsOf: [
                "-movflags", "+faststart",
                remuxURL.path,
            ])

            try await ffmpeg.run(
                arguments: args,
                expectedDuration: initialProbe.durationSeconds > 0 ? initialProbe.durationSeconds : nil,
                onProgress: nil
            )

            playbackURL = remuxURL
            finalProbe = try await ffmpeg.probe(url: remuxURL)
        } else {
            playbackURL = url
            finalProbe = initialProbe
        }

        return VideoClip(
            originalURL: url,
            playbackURL: playbackURL,
            durationSeconds: finalProbe.durationSeconds,
            fps: finalProbe.fps,
            naturalWidth: finalProbe.width,
            naturalHeight: finalProbe.height,
            detectedStartDate: detectedDate,
            hasAudio: finalProbe.hasAudio,
            videoCodec: finalProbe.videoCodec,
            audioCodec: finalProbe.audioCodec
        )
    }

    // MARK: - Export

    public func exportMergedVideo(
        clips: [VideoClip],
        options: ExportOptions,
        videoBudgetBytes: Int64?,
        outputURL: URL,
        onProgress: (@Sendable (FFmpegProgress) -> Void)?
    ) async throws -> URL {
        guard !clips.isEmpty else {
            throw VideoEngineError.emptyClips
        }

        let fm = FileManager.default
        try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let mapper = TimelineMapper(clips: clips)
        let totalDuration = mapper.totalDuration
        let trimStart = max(0.0, options.trimStartSeconds ?? 0.0)
        let trimEnd = min(totalDuration, options.trimEndSeconds ?? totalDuration)

        guard trimEnd > trimStart else {
            throw VideoEngineError.invalidTrimRange(start: trimStart, end: trimEnd)
        }

        let targetDuration = trimEnd - trimStart
        let hasTrim = trimStart > 0.01 || (totalDuration - trimEnd) > 0.01
        let anyHasAudio = clips.contains(where: { $0.hasAudio })
        let effectiveMute = options.muteAudio || !anyHasAudio

        let tempWorkDir = fm.temporaryDirectory
            .appendingPathComponent("DashCutExport_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempWorkDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: tempWorkDir)
        }

        let concatEligible = Self.canUseConcatDemuxer(clips: clips)
        let inputArgs: [String]
        let filterComplexArgs: [String]
        let mapArgs: [String]

        if clips.count == 1 {
            inputArgs = ["-i", clips[0].playbackURL.path]
            filterComplexArgs = []
            mapArgs = []
        } else if concatEligible {
            let listURL = tempWorkDir.appendingPathComponent("concat_list.txt")
            let listContent = clips.map { clip in
                let escaped = clip.playbackURL.path.replacingOccurrences(of: "'", with: "'\\''")
                return "file '\(escaped)'"
            }.joined(separator: "\n")
            try listContent.write(to: listURL, atomically: true, encoding: .utf8)
            inputArgs = ["-f", "concat", "-safe", "0", "-i", listURL.path]
            filterComplexArgs = []
            mapArgs = []
        } else {
            var inputs: [String] = []
            for clip in clips {
                inputs.append(contentsOf: ["-i", clip.playbackURL.path])
            }
            inputArgs = inputs

            let targetW = clips[0].naturalWidth > 0 ? clips[0].naturalWidth : 1920
            let targetH = clips[0].naturalHeight > 0 ? clips[0].naturalHeight : 1080
            let includeAudioFilter = !effectiveMute && clips.allSatisfy(\.hasAudio)

            var filterParts: [String] = []
            var concatInputs = ""
            for idx in clips.indices {
                filterParts.append(
                    "[\(idx):v]scale=\(targetW):\(targetH):force_original_aspect_ratio=decrease," +
                    "pad=\(targetW):\(targetH):(ow-iw)/2:(oh-ih)/2,setsar=1[v\(idx)]"
                )
                concatInputs += "[v\(idx)]"
                if includeAudioFilter {
                    concatInputs += "[\(idx):a]"
                }
            }
            let aFlag = includeAudioFilter ? "1" : "0"
            let concatOutputs = includeAudioFilter ? "[vout][aout]" : "[vout]"
            filterParts.append("\(concatInputs)concat=n=\(clips.count):v=1:a=\(aFlag)\(concatOutputs)")

            filterComplexArgs = ["-filter_complex", filterParts.joined(separator: ";")]
            mapArgs = includeAudioFilter ? ["-map", "[vout]", "-map", "[aout]"] : ["-map", "[vout]"]
        }

        let trimArgs: [String] = hasTrim
            ? ["-ss", Self.formatSeconds(trimStart), "-t", Self.formatSeconds(targetDuration)]
            : []

        // 1. Lossless fast-path: no size budget, no trim, no mute, homogeneous streams, matching codec.
        let losslessEligible = videoBudgetBytes == nil
            && !hasTrim
            && !options.muteAudio
            && concatEligible
            && Self.allClipsMatchRequestedCodec(clips: clips, codec: options.codec)

        if losslessEligible {
            var args = ["-y"]
            args.append(contentsOf: inputArgs)
            args.append(contentsOf: [
                "-c", "copy",
                "-movflags", "+faststart",
                outputURL.path,
            ])
            try await ffmpeg.run(arguments: args, expectedDuration: targetDuration, onProgress: onProgress)
            guard fm.fileExists(atPath: outputURL.path) else {
                throw VideoEngineError.outputMissing
            }
            return outputURL
        }

        // 2. Unconstrained re-encode using VideoToolbox hardware encoder.
        guard let budgetBytes = videoBudgetBytes else {
            var args = ["-y"]
            args.append(contentsOf: inputArgs)
            args.append(contentsOf: filterComplexArgs)
            args.append(contentsOf: mapArgs)
            args.append(contentsOf: trimArgs)

            switch options.codec {
            case .h264:
                args.append(contentsOf: ["-c:v", "h264_videotoolbox", "-q:v", "65"])
            case .h265:
                args.append(contentsOf: ["-c:v", "hevc_videotoolbox", "-q:v", "65", "-tag:v", "hvc1"])
            }

            if effectiveMute {
                args.append("-an")
            } else {
                args.append(contentsOf: ["-c:a", "aac", "-b:a", "128k"])
            }

            args.append(contentsOf: [
                "-pix_fmt", "yuv420p",
                "-movflags", "+faststart",
                outputURL.path,
            ])

            try await ffmpeg.run(arguments: args, expectedDuration: targetDuration, onProgress: onProgress)
            guard fm.fileExists(atPath: outputURL.path) else {
                throw VideoEngineError.outputMissing
            }
            return outputURL
        }

        // 3. Budget-capped 2-pass software encode (libx264 / libx265) with single 0.85x retry if over budget.
        let safeTotalBitsPerSecond = Double(budgetBytes) * 0.90 * 8.0 / max(targetDuration, 0.1)
        let audioBitrateBps: Double = effectiveMute ? 0.0 : min(96_000.0, safeTotalBitsPerSecond * 0.15)
        let initialVideoBitrateBps = max(50_000.0, safeTotalBitsPerSecond - audioBitrateBps)

        try await runTwoPassEncode(
            inputArgs: inputArgs,
            filterComplexArgs: filterComplexArgs,
            mapArgs: mapArgs,
            trimArgs: trimArgs,
            codec: options.codec,
            effectiveMute: effectiveMute,
            audioBitrateKbps: Int(max(32.0, audioBitrateBps / 1000.0)),
            videoBitrateKbps: Int(max(50.0, initialVideoBitrateBps / 1000.0)),
            targetDuration: targetDuration,
            tempWorkDir: tempWorkDir,
            outputURL: outputURL,
            onProgress: onProgress
        )

        let producedSize = Self.fileSizeBytes(at: outputURL)
        if producedSize > budgetBytes {
            let retryVideoBitrateKbps = max(32, Int((initialVideoBitrateBps * 0.85) / 1000.0))
            let retryAudioBitrateKbps = max(32, Int((audioBitrateBps * 0.85) / 1000.0))
            try await runTwoPassEncode(
                inputArgs: inputArgs,
                filterComplexArgs: filterComplexArgs,
                mapArgs: mapArgs,
                trimArgs: trimArgs,
                codec: options.codec,
                effectiveMute: effectiveMute,
                audioBitrateKbps: retryAudioBitrateKbps,
                videoBitrateKbps: retryVideoBitrateKbps,
                targetDuration: targetDuration,
                tempWorkDir: tempWorkDir,
                outputURL: outputURL,
                onProgress: onProgress
            )
        }

        guard fm.fileExists(atPath: outputURL.path) else {
            throw VideoEngineError.outputMissing
        }
        return outputURL
    }

    // MARK: - Stale Session Cleanup

    /// Deletes stale temporary session directories older than `olderThanSeconds`.
    public static func cleanupStaleTempSessions(
        olderThanSeconds: TimeInterval = 86_400,
        in rootDirectory: URL? = nil
    ) {
        let fm = FileManager.default
        let baseDir = rootDirectory ?? fm.temporaryDirectory.appendingPathComponent("DashCutSessions", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(
            at: baseDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let cutoff = Date().addingTimeInterval(-olderThanSeconds)
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let timestamp = values?.contentModificationDate ?? values?.creationDate
            if let timestamp, timestamp < cutoff {
                try? fm.removeItem(at: entry)
            }
        }
    }

    // MARK: - Private Helpers

    private func runTwoPassEncode(
        inputArgs: [String],
        filterComplexArgs: [String],
        mapArgs: [String],
        trimArgs: [String],
        codec: VideoCodecOption,
        effectiveMute: Bool,
        audioBitrateKbps: Int,
        videoBitrateKbps: Int,
        targetDuration: Double,
        tempWorkDir: URL,
        outputURL: URL,
        onProgress: (@Sendable (FFmpegProgress) -> Void)?
    ) async throws {
        let passPrefix = tempWorkDir
            .appendingPathComponent("ffmpeg2pass_\(UUID().uuidString)")
            .path

        let passLogCleanup: () -> Void = {
            let fm = FileManager.default
            if let files = try? fm.contentsOfDirectory(atPath: tempWorkDir.path) {
                let prefixName = URL(fileURLWithPath: passPrefix).lastPathComponent
                for file in files where file.hasPrefix(prefixName) {
                    try? fm.removeItem(at: tempWorkDir.appendingPathComponent(file))
                }
            }
        }
        defer { passLogCleanup() }

        let bitrateStr = "\(videoBitrateKbps)k"
        let maxrateStr = "\(Int(Double(videoBitrateKbps) * 1.15))k"
        let bufsizeStr = "\(videoBitrateKbps * 2)k"

        // Pass 1
        var pass1Args = ["-y"]
        pass1Args.append(contentsOf: inputArgs)
        pass1Args.append(contentsOf: filterComplexArgs)
        pass1Args.append(contentsOf: mapArgs)
        pass1Args.append(contentsOf: trimArgs)

        switch codec {
        case .h264:
            pass1Args.append(contentsOf: [
                "-c:v", "libx264",
                "-preset", "fast",
                "-b:v", bitrateStr,
                "-maxrate", maxrateStr,
                "-bufsize", bufsizeStr,
                "-pass", "1",
                "-passlogfile", passPrefix,
            ])
        case .h265:
            pass1Args.append(contentsOf: [
                "-c:v", "libx265",
                "-preset", "fast",
                "-b:v", bitrateStr,
                "-x265-params", "pass=1:stats=\(passPrefix).log:log-level=error",
            ])
        }

        pass1Args.append(contentsOf: [
            "-pix_fmt", "yuv420p",
            "-an",
            "-f", "mp4",
            "/dev/null",
        ])

        let pass1Progress: (@Sendable (FFmpegProgress) -> Void)?
        if let onProgress {
            pass1Progress = { @Sendable progress in
                onProgress(FFmpegProgress(
                    outTimeSeconds: progress.outTimeSeconds,
                    fractionCompleted: progress.fractionCompleted * 0.5
                ))
            }
        } else {
            pass1Progress = nil
        }

        try await ffmpeg.run(
            arguments: pass1Args,
            expectedDuration: targetDuration,
            onProgress: pass1Progress
        )

        // Pass 2
        var pass2Args = ["-y"]
        pass2Args.append(contentsOf: inputArgs)
        pass2Args.append(contentsOf: filterComplexArgs)
        pass2Args.append(contentsOf: mapArgs)
        pass2Args.append(contentsOf: trimArgs)

        switch codec {
        case .h264:
            pass2Args.append(contentsOf: [
                "-c:v", "libx264",
                "-preset", "fast",
                "-b:v", bitrateStr,
                "-maxrate", maxrateStr,
                "-bufsize", bufsizeStr,
                "-pass", "2",
                "-passlogfile", passPrefix,
            ])
        case .h265:
            pass2Args.append(contentsOf: [
                "-c:v", "libx265",
                "-preset", "fast",
                "-b:v", bitrateStr,
                "-tag:v", "hvc1",
                "-x265-params", "pass=2:stats=\(passPrefix).log:log-level=error",
            ])
        }

        if effectiveMute {
            pass2Args.append("-an")
        } else {
            pass2Args.append(contentsOf: ["-c:a", "aac", "-b:a", "\(audioBitrateKbps)k"])
        }

        pass2Args.append(contentsOf: [
            "-pix_fmt", "yuv420p",
            "-movflags", "+faststart",
            outputURL.path,
        ])

        let pass2Progress: (@Sendable (FFmpegProgress) -> Void)?
        if let onProgress {
            pass2Progress = { @Sendable progress in
                onProgress(FFmpegProgress(
                    outTimeSeconds: progress.outTimeSeconds,
                    fractionCompleted: 0.5 + progress.fractionCompleted * 0.5
                ))
            }
        } else {
            pass2Progress = nil
        }

        try await ffmpeg.run(
            arguments: pass2Args,
            expectedDuration: targetDuration,
            onProgress: pass2Progress
        )
    }

    private static func canUseConcatDemuxer(clips: [VideoClip]) -> Bool {
        guard let first = clips.first else { return false }
        return clips.dropFirst().allSatisfy { clip in
            clip.naturalWidth == first.naturalWidth
                && clip.naturalHeight == first.naturalHeight
                && clip.videoCodec?.lowercased() == first.videoCodec?.lowercased()
        }
    }

    private static func allClipsMatchRequestedCodec(clips: [VideoClip], codec: VideoCodecOption) -> Bool {
        clips.allSatisfy { clip in
            let current = clip.videoCodec?.lowercased() ?? ""
            switch codec {
            case .h264:
                return current == "h264" || current == "avc1"
            case .h265:
                return current == "hevc" || current == "h265" || current == "hvc1"
            }
        }
    }

    private static func formatSeconds(_ value: Double) -> String {
        String(format: "%.6f", max(0.0, value))
    }

    private static func fileSizeBytes(at url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let number = attrs[.size] as? NSNumber else {
            return 0
        }
        return number.int64Value
    }
}
