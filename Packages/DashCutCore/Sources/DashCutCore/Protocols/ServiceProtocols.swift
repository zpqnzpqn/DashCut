import Foundation

// MARK: - Secret Storage

public protocol SecretStoreProtocol: Sendable {
    func save(key: String, value: String) throws
    func load(key: String) throws -> String?
    func delete(key: String) throws
}

// MARK: - FFmpeg / Media Probing

public struct VideoProbeInfo: Codable, Sendable, Equatable, Hashable {
    public var durationSeconds: Double
    public var fps: Double
    public var width: Int
    public var height: Int
    public var hasAudio: Bool
    public var videoCodec: String?
    public var audioCodec: String?

    public init(
        durationSeconds: Double,
        fps: Double,
        width: Int,
        height: Int,
        hasAudio: Bool,
        videoCodec: String? = nil,
        audioCodec: String? = nil
    ) {
        self.durationSeconds = durationSeconds
        self.fps = fps
        self.width = width
        self.height = height
        self.hasAudio = hasAudio
        self.videoCodec = videoCodec
        self.audioCodec = audioCodec
    }
}

public struct FFmpegProgress: Sendable, Equatable, Hashable {
    public var outTimeSeconds: Double
    public var fractionCompleted: Double

    public init(outTimeSeconds: Double, fractionCompleted: Double) {
        self.outTimeSeconds = outTimeSeconds
        self.fractionCompleted = min(max(fractionCompleted, 0), 1)
    }
}

public protocol FFmpegRunning: Sendable {
    func findFFmpegPath(preferred: String?) -> String?
    func findFFprobePath(ffmpegPath: String?) -> String?
    func probe(url: URL) async throws -> VideoProbeInfo
    func run(
        arguments: [String],
        expectedDuration: Double?,
        onProgress: (@Sendable (FFmpegProgress) -> Void)?
    ) async throws
}

// MARK: - Video Engine & Frame Extraction

public protocol VideoEngineProtocol: Sendable {
    func importClip(url: URL, sessionDirectory: URL) async throws -> VideoClip
    func exportMergedVideo(
        clips: [VideoClip],
        options: ExportOptions,
        videoBudgetBytes: Int64?,
        outputURL: URL,
        onProgress: (@Sendable (FFmpegProgress) -> Void)?
    ) async throws -> URL
}

public protocol FrameExtracting: Sendable {
    func extractFrame(
        clips: [VideoClip],
        atTime: Double,
        outputDirectory: URL
    ) async throws -> CapturedFrame

    func stepTime(
        clips: [VideoClip],
        from: Double,
        framesDelta: Int
    ) -> Double
}

// MARK: - Image Rendering

public protocol ImageRendering: Sendable {
    func renderJPEG(
        frame: CapturedFrame,
        timestampText: String?,
        quality: Double,
        maxBytes: Int?
    ) async throws -> Data
}

// MARK: - Location Resolution

public struct ResolvedLocation: Codable, Sendable, Equatable, Hashable {
    public var district: String?
    public var precinctArea: String?
    public var coordinate: GeoCoordinate?
    public var isNearSanminBoundary: Bool
    public var matchedAddress: String?

    public init(
        district: String? = nil,
        precinctArea: String? = nil,
        coordinate: GeoCoordinate? = nil,
        isNearSanminBoundary: Bool = false,
        matchedAddress: String? = nil
    ) {
        self.district = district
        self.precinctArea = precinctArea
        self.coordinate = coordinate
        self.isNearSanminBoundary = isNearSanminBoundary
        self.matchedAddress = matchedAddress
    }
}

public protocol LocationResolving: Sendable {
    func resolve(address: String, cityHint: String?) async -> ResolvedLocation
}

// MARK: - Report Portal Adapter

public struct ViolationCategoryOption: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: String { code }
    public var code: String
    public var title: String

    public init(code: String, title: String) {
        self.code = code
        self.title = title
    }
}

public struct PortalScriptPayload: Codable, Sendable, Equatable, Hashable {
    public var script: String
    public var arguments: [String: String]

    public init(script: String, arguments: [String: String] = [:]) {
        self.script = script
        self.arguments = arguments
    }
}

public struct PortalValidationIssue: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var message: String
    public var isBlocking: Bool

    public init(
        id: UUID = UUID(),
        message: String,
        isBlocking: Bool
    ) {
        self.id = id
        self.message = message
        self.isBlocking = isBlocking
    }
}

public protocol ReportPortalAdapter: Sendable {
    var portalID: String { get }
    var displayName: String { get }
    var entryURL: URL { get }
    var maxFileCount: Int? { get }
    var maxTotalSizeMB: Double { get }
    var districts: [String] { get }
    var precinctAreas: [String] { get }
    var violationCategories: [ViolationCategoryOption] { get }

    func validate(
        caseData: ViolationCase,
        fileCount: Int,
        totalBytes: Int64
    ) -> [PortalValidationIssue]

    func autoAcceptStatementScript() -> PortalScriptPayload

    func autoFillFormScript(
        profile: ReporterProfile,
        idNumber: String?,
        caseData: ViolationCase
    ) -> PortalScriptPayload
}

// MARK: - Case Exporter

public protocol CaseExporting: Sendable {
    func exportCase(
        clips: [VideoClip],
        frames: [CapturedFrame],
        caseData: ViolationCase,
        options: ExportOptions,
        portal: (any ReportPortalAdapter)?,
        outputRootURL: URL,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> ExportResult
}
