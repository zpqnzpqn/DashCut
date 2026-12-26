import Foundation

public enum VideoCodecOption: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case h264
    case h265

    public var id: String { rawValue }
}

/// Configuration for exporting trimmed/merged video and annotated JPEG frames.
public struct ExportOptions: Codable, Sendable, Equatable, Hashable {
    public var codec: VideoCodecOption
    public var maxTotalSizeMB: Double?
    public var muteAudio: Bool
    public var jpegQuality: Double
    public var maxImageSizeMB: Double
    public var keepOriginals: Bool
    public var trimStartSeconds: Double?
    public var trimEndSeconds: Double?

    public init(
        codec: VideoCodecOption = .h264,
        maxTotalSizeMB: Double? = 60.0,
        muteAudio: Bool = true,
        jpegQuality: Double = 0.92,
        maxImageSizeMB: Double = 4.0,
        keepOriginals: Bool = false,
        trimStartSeconds: Double? = nil,
        trimEndSeconds: Double? = nil
    ) {
        self.codec = codec
        self.maxTotalSizeMB = maxTotalSizeMB
        self.muteAudio = muteAudio
        self.jpegQuality = jpegQuality
        self.maxImageSizeMB = maxImageSizeMB
        self.keepOriginals = keepOriginals
        self.trimStartSeconds = trimStartSeconds
        self.trimEndSeconds = trimEndSeconds
    }
}

/// Output summary produced by a case export operation.
public struct ExportResult: Codable, Sendable, Equatable, Hashable {
    public var caseFolderURL: URL
    public var videoURL: URL?
    public var imageURLs: [URL]
    public var originalImageURLs: [URL]
    public var infoFileURL: URL
    public var totalBytes: Int64
    public var warnings: [String]

    public init(
        caseFolderURL: URL,
        videoURL: URL?,
        imageURLs: [URL],
        originalImageURLs: [URL] = [],
        infoFileURL: URL,
        totalBytes: Int64,
        warnings: [String] = []
    ) {
        self.caseFolderURL = caseFolderURL
        self.videoURL = videoURL
        self.imageURLs = imageURLs
        self.originalImageURLs = originalImageURLs
        self.infoFileURL = infoFileURL
        self.totalBytes = totalBytes
        self.warnings = warnings
    }
}
