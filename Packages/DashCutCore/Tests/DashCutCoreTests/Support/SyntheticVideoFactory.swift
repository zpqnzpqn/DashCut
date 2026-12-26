import Foundation

/// Generates deterministic synthetic `.mp4` and `.ts` videos using FFmpeg for unit and integration tests.
public enum SyntheticVideoFactory: Sendable {
    public enum FactoryError: Error, LocalizedError, Sendable {
        case ffmpegNotFound(String)
        case generationFailed(exitCode: Int32, stderr: String)

        public var errorDescription: String? {
            switch self {
            case .ffmpegNotFound(let path):
                return "FFmpeg binary not found at \(path)."
            case .generationFailed(let exitCode, let stderr):
                return "FFmpeg failed with exit code \(exitCode): \(stderr)"
            }
        }
    }

    public enum ContainerFormat: String, Sendable {
        case mp4
        case ts
    }

    public static let defaultFFmpegPath = "/opt/homebrew/bin/ffmpeg"

    /// Generates a 2-second, 640x360, 30fps synthetic video with distinct per-frame visuals (`testsrc2` + `drawbox`)
    /// and a 440Hz sine wave audio track.
    @discardableResult
    public static func generateVideo(
        in directory: URL,
        filename: String? = nil,
        format: ContainerFormat,
        durationSeconds: Double = 2.0,
        width: Int = 640,
        height: Int = 360,
        fps: Int = 30,
        ffmpegPath: String = defaultFFmpegPath
    ) throws -> URL {
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath) else {
            throw FactoryError.ffmpegNotFound(ffmpegPath)
        }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let resolvedName = filename ?? "synthetic_\(UUID().uuidString.prefix(8)).\(format.rawValue)"
        let outputURL = directory.appendingPathComponent(resolvedName)

        let videoFilter = "testsrc2=size=\(width)x\(height):rate=\(fps):duration=\(durationSeconds),drawbox=x=20:y=20:w=120:h=60:color=red@0.85:t=fill"
        let audioFilter = "sine=frequency=440:sample_rate=44100:duration=\(durationSeconds)"

        var arguments: [String] = [
            "-y",
            "-hide_banner",
            "-loglevel", "error",
            "-f", "lavfi",
            "-i", videoFilter,
            "-f", "lavfi",
            "-i", audioFilter,
            "-c:v", "libx264",
            "-pix_fmt", "yuv420p",
            "-preset", "ultrafast",
            "-c:a", "aac",
            "-b:a", "96k",
            "-shortest"
        ]

        switch format {
        case .mp4:
            arguments.append(contentsOf: ["-movflags", "+faststart", outputURL.path])
        case .ts:
            arguments.append(contentsOf: ["-f", "mpegts", outputURL.path])
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = arguments

        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = FileHandle.nullDevice

        try process.run()
        process.waitUntilExit()

        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        if process.terminationStatus != 0 {
            let stderrString = String(data: stderrData, encoding: .utf8) ?? ""
            throw FactoryError.generationFailed(exitCode: process.terminationStatus, stderr: stderrString)
        }

        return outputURL
    }

    /// Convenience helper that generates both an `.mp4` and a `.ts` test clip in `directory`.
    public static func generateMP4AndTS(
        in directory: URL,
        ffmpegPath: String = defaultFFmpegPath
    ) throws -> (mp4: URL, ts: URL) {
        let mp4 = try generateVideo(in: directory, filename: "sample.mp4", format: .mp4, ffmpegPath: ffmpegPath)
        let ts = try generateVideo(in: directory, filename: "sample.ts", format: .ts, ffmpegPath: ffmpegPath)
        return (mp4, ts)
    }
}
