import Foundation

/// Represents an imported dashcam video clip with its metadata and playback URL.
public struct VideoClip: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var originalURL: URL
    public var playbackURL: URL
    public var durationSeconds: Double
    public var fps: Double
    public var naturalWidth: Int
    public var naturalHeight: Int
    public var detectedStartDate: Date?
    public var hasAudio: Bool
    public var videoCodec: String?
    public var audioCodec: String?

    public init(
        id: UUID = UUID(),
        originalURL: URL,
        playbackURL: URL,
        durationSeconds: Double,
        fps: Double,
        naturalWidth: Int,
        naturalHeight: Int,
        detectedStartDate: Date? = nil,
        hasAudio: Bool = true,
        videoCodec: String? = nil,
        audioCodec: String? = nil
    ) {
        self.id = id
        self.originalURL = originalURL
        self.playbackURL = playbackURL
        self.durationSeconds = durationSeconds
        self.fps = fps
        self.naturalWidth = naturalWidth
        self.naturalHeight = naturalHeight
        self.detectedStartDate = detectedStartDate
        self.hasAudio = hasAudio
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
    }
}
