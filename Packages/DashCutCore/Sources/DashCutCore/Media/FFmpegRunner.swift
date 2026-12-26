import Foundation
import os

/// Errors thrown by `FFmpegRunner` when locating binaries, probing media, or executing FFmpeg processes.
public enum FFmpegError: Error, LocalizedError, Sendable {
    case ffmpegNotFound
    case ffprobeNotFound
    case processFailed(exitCode: Int32, stderr: String)
    case invalidProbeOutput(String)

    public var errorDescription: String? {
        switch self {
        case .ffmpegNotFound:
            return "FFmpeg executable was not found. Install FFmpeg via Homebrew or configure its path."
        case .ffprobeNotFound:
            return "FFprobe executable was not found alongside FFmpeg or in standard Homebrew paths."
        case .processFailed(let exitCode, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "FFmpeg process exited with status \(exitCode)."
            }
            return "FFmpeg process exited with status \(exitCode): \(trimmed)"
        case .invalidProbeOutput(let detail):
            return "Failed to parse ffprobe metadata: \(detail)"
        }
    }
}

/// Swift 6 strict-concurrency wrapper around `ffmpeg` and `ffprobe` CLI processes.
public struct FFmpegRunner: FFmpegRunning, Sendable {
    public let preferredFFmpegPath: String?

    public init(preferredFFmpegPath: String? = nil) {
        self.preferredFFmpegPath = preferredFFmpegPath
    }

    public func findFFmpegPath(preferred: String? = nil) -> String? {
        let candidates: [String?] = [
            preferred,
            preferredFFmpegPath,
            "/opt/homebrew/bin/ffmpeg",
            "/usr/local/bin/ffmpeg",
            "/usr/bin/ffmpeg",
        ]

        let fm = FileManager.default
        for candidate in candidates {
            guard let path = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !path.isEmpty else {
                continue
            }
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    public func findFFprobePath(ffmpegPath: String? = nil) -> String? {
        var candidates: [String] = []

        if let resolvedFFmpeg = ffmpegPath ?? findFFmpegPath(preferred: nil) {
            let sibling = URL(fileURLWithPath: resolvedFFmpeg)
                .deletingLastPathComponent()
                .appendingPathComponent("ffprobe")
                .path
            candidates.append(sibling)
        }

        candidates.append(contentsOf: [
            "/opt/homebrew/bin/ffprobe",
            "/usr/local/bin/ffprobe",
            "/usr/bin/ffprobe",
        ])

        let fm = FileManager.default
        for path in candidates {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        return nil
    }

    public func probe(url: URL) async throws -> VideoProbeInfo {
        guard let ffprobePath = findFFprobePath(ffmpegPath: findFFmpegPath(preferred: nil)) else {
            throw FFmpegError.ffprobeNotFound
        }

        let arguments = [
            "-v", "quiet",
            "-print_format", "json",
            "-show_format",
            "-show_streams",
            url.path,
        ]

        let stdoutData = try await executeCaptureStdout(
            executablePath: ffprobePath,
            arguments: arguments
        )

        return try Self.parseProbeJSON(stdoutData)
    }

    public func run(
        arguments: [String],
        expectedDuration: Double?,
        onProgress: (@Sendable (FFmpegProgress) -> Void)?
    ) async throws {
        guard let ffmpegPath = findFFmpegPath(preferred: nil) else {
            throw FFmpegError.ffmpegNotFound
        }

        var finalArguments: [String] = []
        if !arguments.contains("-hide_banner") {
            finalArguments.append("-hide_banner")
        }
        if !arguments.contains("-progress") {
            finalArguments.append(contentsOf: ["-nostats", "-progress", "pipe:1"])
        }
        finalArguments.append(contentsOf: arguments)

        try await executeWithProgress(
            executablePath: ffmpegPath,
            arguments: finalArguments,
            expectedDuration: expectedDuration,
            onProgress: onProgress
        )
    }

    // MARK: - Process Execution Helpers

    private final class ProgressProcessBox: @unchecked Sendable {
        struct State {
            var process: Process?
            var continuation: CheckedContinuation<Void, any Error>?
            var isCancelled: Bool = false
            var stdoutBuffer: Data = Data()
            var stderrBuffer: Data = Data()
        }

        let lock = OSAllocatedUnfairLock(initialState: State())
    }

    private func executeWithProgress(
        executablePath: String,
        arguments: [String],
        expectedDuration: Double?,
        onProgress: (@Sendable (FFmpegProgress) -> Void)?
    ) async throws {
        try Task.checkCancellation()

        let box = ProgressProcessBox()

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice

                let alreadyCancelled: Bool = box.lock.withLock { state in
                    if state.isCancelled {
                        return true
                    }
                    state.process = process
                    state.continuation = continuation
                    return false
                }

                if alreadyCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }

                    let lines: [String] = box.lock.withLock { state in
                        state.stdoutBuffer.append(chunk)
                        var extracted: [String] = []
                        let newlineByte: UInt8 = 0x0A
                        while let idx = state.stdoutBuffer.firstIndex(of: newlineByte) {
                            let lineData = state.stdoutBuffer[state.stdoutBuffer.startIndex..<idx]
                            if let line = String(data: lineData, encoding: .utf8) {
                                extracted.append(line.trimmingCharacters(in: .whitespacesAndNewlines))
                            }
                            state.stdoutBuffer.removeSubrange(state.stdoutBuffer.startIndex...idx)
                        }
                        return extracted
                    }

                    guard let onProgress else { return }
                    for line in lines {
                        if let progress = Self.parseProgressLine(line, expectedDuration: expectedDuration) {
                            onProgress(progress)
                        }
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    box.lock.withLock { state in
                        let maxStderrBytes = 65_536
                        if state.stderrBuffer.count < maxStderrBytes {
                            let remaining = maxStderrBytes - state.stderrBuffer.count
                            state.stderrBuffer.append(chunk.prefix(remaining))
                        }
                    }
                }

                process.terminationHandler = { terminated in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remainingStderr = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                    let outcome: (CheckedContinuation<Void, any Error>?, Bool, String) = box.lock.withLock { state in
                        if !remainingStderr.isEmpty && state.stderrBuffer.count < 65_536 {
                            let remaining = 65_536 - state.stderrBuffer.count
                            state.stderrBuffer.append(remainingStderr.prefix(remaining))
                        }
                        let cont = state.continuation
                        state.continuation = nil
                        state.process = nil
                        let stderrText = String(data: state.stderrBuffer, encoding: .utf8) ?? ""
                        return (cont, state.isCancelled, stderrText)
                    }

                    guard let cont = outcome.0 else { return }

                    if outcome.1 {
                        cont.resume(throwing: CancellationError())
                    } else if terminated.terminationStatus == 0 {
                        if let onProgress, let expected = expectedDuration, expected > 0 {
                            onProgress(FFmpegProgress(outTimeSeconds: expected, fractionCompleted: 1.0))
                        }
                        cont.resume(returning: ())
                    } else {
                        cont.resume(throwing: FFmpegError.processFailed(
                            exitCode: terminated.terminationStatus,
                            stderr: outcome.2
                        ))
                    }
                }

                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    let cont: CheckedContinuation<Void, any Error>? = box.lock.withLock { state in
                        let c = state.continuation
                        state.continuation = nil
                        state.process = nil
                        return c
                    }
                    cont?.resume(throwing: error)
                }
            }
        } onCancel: {
            let processToTerminate: Process? = box.lock.withLock { state in
                state.isCancelled = true
                return state.process
            }
            if let processToTerminate, processToTerminate.isRunning {
                processToTerminate.terminate()
            }
        }
    }

    private final class CaptureProcessBox: @unchecked Sendable {
        struct State {
            var process: Process?
            var continuation: CheckedContinuation<Data, any Error>?
            var isCancelled: Bool = false
            var stdoutBuffer: Data = Data()
            var stderrBuffer: Data = Data()
        }

        let lock = OSAllocatedUnfairLock(initialState: State())
    }

    private func executeCaptureStdout(
        executablePath: String,
        arguments: [String]
    ) async throws -> Data {
        try Task.checkCancellation()

        let box = CaptureProcessBox()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, any Error>) in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe
                process.standardInput = FileHandle.nullDevice

                let alreadyCancelled: Bool = box.lock.withLock { state in
                    if state.isCancelled {
                        return true
                    }
                    state.process = process
                    state.continuation = continuation
                    return false
                }

                if alreadyCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    box.lock.withLock { state in
                        state.stdoutBuffer.append(chunk)
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    box.lock.withLock { state in
                        if state.stderrBuffer.count < 65_536 {
                            let remaining = 65_536 - state.stderrBuffer.count
                            state.stderrBuffer.append(chunk.prefix(remaining))
                        }
                    }
                }

                process.terminationHandler = { terminated in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                    let outcome: (CheckedContinuation<Data, any Error>?, Bool, Data, String) = box.lock.withLock { state in
                        if !remainingOut.isEmpty {
                            state.stdoutBuffer.append(remainingOut)
                        }
                        if !remainingErr.isEmpty && state.stderrBuffer.count < 65_536 {
                            let remaining = 65_536 - state.stderrBuffer.count
                            state.stderrBuffer.append(remainingErr.prefix(remaining))
                        }
                        let cont = state.continuation
                        state.continuation = nil
                        state.process = nil
                        let errString = String(data: state.stderrBuffer, encoding: .utf8) ?? ""
                        return (cont, state.isCancelled, state.stdoutBuffer, errString)
                    }

                    guard let cont = outcome.0 else { return }

                    if outcome.1 {
                        cont.resume(throwing: CancellationError())
                    } else if terminated.terminationStatus == 0 {
                        cont.resume(returning: outcome.2)
                    } else {
                        cont.resume(throwing: FFmpegError.processFailed(
                            exitCode: terminated.terminationStatus,
                            stderr: outcome.3
                        ))
                    }
                }

                do {
                    try process.run()
                } catch {
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    let cont: CheckedContinuation<Data, any Error>? = box.lock.withLock { state in
                        let c = state.continuation
                        state.continuation = nil
                        state.process = nil
                        return c
                    }
                    cont?.resume(throwing: error)
                }
            }
        } onCancel: {
            let processToTerminate: Process? = box.lock.withLock { state in
                state.isCancelled = true
                return state.process
            }
            if let processToTerminate, processToTerminate.isRunning {
                processToTerminate.terminate()
            }
        }
    }

    // MARK: - Parsing

    static func parseProgressLine(_ line: String, expectedDuration: Double?) -> FFmpegProgress? {
        guard line.hasPrefix("out_time_us=") else { return nil }
        let rawValue = line.dropFirst("out_time_us=".count)
        guard let microseconds = Double(rawValue), microseconds >= 0 else { return nil }

        let seconds = microseconds / 1_000_000.0
        let fraction: Double
        if let expected = expectedDuration, expected > 0 {
            fraction = min(max(seconds / expected, 0.0), 1.0)
        } else {
            fraction = 0.0
        }
        return FFmpegProgress(outTimeSeconds: seconds, fractionCompleted: fraction)
    }

    private struct FFprobePayload: Decodable {
        struct Format: Decodable {
            let duration: String?
        }
        struct Stream: Decodable {
            let codec_type: String?
            let codec_name: String?
            let width: Int?
            let height: Int?
            let avg_frame_rate: String?
            let r_frame_rate: String?
            let duration: String?
        }

        let format: Format?
        let streams: [Stream]?
    }

    static func parseProbeJSON(_ data: Data) throws -> VideoProbeInfo {
        let payload: FFprobePayload
        do {
            payload = try JSONDecoder().decode(FFprobePayload.self, from: data)
        } catch {
            throw FFmpegError.invalidProbeOutput(error.localizedDescription)
        }

        let streams = payload.streams ?? []
        guard let videoStream = streams.first(where: { $0.codec_type == "video" }) else {
            throw FFmpegError.invalidProbeOutput("No video stream found.")
        }

        let audioStream = streams.first(where: { $0.codec_type == "audio" })

        let duration = payload.format?.duration.flatMap(Double.init)
            ?? videoStream.duration.flatMap(Double.init)
            ?? 0.0

        let fps = parseRationalFPS(videoStream.avg_frame_rate)
            ?? parseRationalFPS(videoStream.r_frame_rate)
            ?? 30.0

        let width = videoStream.width ?? 0
        let height = videoStream.height ?? 0

        return VideoProbeInfo(
            durationSeconds: max(0.0, duration),
            fps: fps,
            width: width,
            height: height,
            hasAudio: audioStream != nil,
            videoCodec: videoStream.codec_name,
            audioCodec: audioStream?.codec_name
        )
    }

    private static func parseRationalFPS(_ raw: String?) -> Double? {
        guard let raw, !raw.isEmpty else { return nil }
        let parts = raw.split(separator: "/")
        if parts.count == 2,
           let num = Double(parts[0]),
           let den = Double(parts[1]),
           num > 0, den > 0 {
            let value = num / den
            return value.isFinite && value > 0 ? value : nil
        }
        if let direct = Double(raw), direct.isFinite, direct > 0 {
            return direct
        }
        return nil
    }
}
