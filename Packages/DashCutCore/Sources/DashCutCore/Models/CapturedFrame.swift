import Foundation

/// A still frame extracted from a video clip, paired with its non-destructive edits.
public struct CapturedFrame: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var timestampSeconds: Double
    public var sourceClipID: UUID
    public var capturedDate: Date?
    public var imageURL: URL
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var edits: ImageEditState

    public init(
        id: UUID = UUID(),
        timestampSeconds: Double,
        sourceClipID: UUID,
        capturedDate: Date? = nil,
        imageURL: URL,
        pixelWidth: Int,
        pixelHeight: Int,
        edits: ImageEditState = .empty
    ) {
        self.id = id
        self.timestampSeconds = timestampSeconds
        self.sourceClipID = sourceClipID
        self.capturedDate = capturedDate
        self.imageURL = imageURL
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.edits = edits
    }
}
