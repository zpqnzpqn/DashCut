import Foundation

/// A mapped point inside a single clip corresponding to a merged timeline timestamp.
public struct TimelinePosition: Sendable, Equatable {
    public let clip: VideoClip
    public let clipIndex: Int
    public let localTimeSeconds: Double

    public init(clip: VideoClip, clipIndex: Int, localTimeSeconds: Double) {
        self.clip = clip
        self.clipIndex = clipIndex
        self.localTimeSeconds = localTimeSeconds
    }
}

/// Pure, thread-safe mapper between merged multi-clip timeline timestamps and individual clip local times.
public struct TimelineMapper: Sendable, Equatable {
    public let clips: [VideoClip]

    public init(clips: [VideoClip]) {
        self.clips = clips
    }

    /// Total duration across all clips in seconds.
    public var totalDuration: Double {
        clips.reduce(0.0) { $0 + max(0.0, $1.durationSeconds) }
    }

    /// Maps a merged timeline timestamp (in seconds) to the owning clip, its index, and its local time.
    /// Out-of-bounds timestamps are clamped to `[0, totalDuration]`.
    public func map(timelineSeconds: Double) -> TimelinePosition? {
        guard !clips.isEmpty else { return nil }

        let total = totalDuration
        let clamped = min(max(0.0, timelineSeconds), total)

        var elapsed = 0.0
        for (index, clip) in clips.enumerated() {
            let clipDuration = max(0.0, clip.durationSeconds)
            let isLast = index == clips.count - 1
            if clamped < elapsed + clipDuration || isLast {
                let local = min(max(0.0, clamped - elapsed), clipDuration)
                return TimelinePosition(clip: clip, clipIndex: index, localTimeSeconds: local)
            }
            elapsed += clipDuration
        }

        return nil
    }

    /// Maps a clip index and local time back to merged timeline seconds.
    public func timelineSeconds(forClipIndex clipIndex: Int, localTimeSeconds: Double) -> Double? {
        guard let start = startTime(forClipIndex: clipIndex) else { return nil }
        let clipDuration = max(0.0, clips[clipIndex].durationSeconds)
        let clampedLocal = min(max(0.0, localTimeSeconds), clipDuration)
        return start + clampedLocal
    }

    /// Returns the merged timeline start offset in seconds for `clipIndex`.
    public func startTime(forClipIndex clipIndex: Int) -> Double? {
        guard clips.indices.contains(clipIndex) else { return nil }
        var elapsed = 0.0
        for index in 0..<clipIndex {
            elapsed += max(0.0, clips[index].durationSeconds)
        }
        return elapsed
    }

    /// Returns the merged timeline range `[start, end)` for `clipIndex`.
    public func clipRange(forClipIndex clipIndex: Int) -> Range<Double>? {
        guard let start = startTime(forClipIndex: clipIndex) else { return nil }
        let duration = max(0.0, clips[clipIndex].durationSeconds)
        return start..<(start + duration)
    }
}
