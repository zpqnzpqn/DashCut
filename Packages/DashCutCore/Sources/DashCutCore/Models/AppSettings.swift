import Foundation
import Observation

/// Persistent application settings backed by an injected `UserDefaults` store.
@Observable
@MainActor
public final class AppSettings {
    private enum Key {
        static let outputRootDirectory = "dashcut.outputRootDirectory"
        static let ffmpegPath = "dashcut.ffmpegPath"
        static let defaultPortalID = "dashcut.defaultPortalID"
        static let defaultCodec = "dashcut.defaultCodec"
        static let defaultMaxTotalSizeMB = "dashcut.defaultMaxTotalSizeMB"
        static let defaultMuteAudio = "dashcut.defaultMuteAudio"
        static let defaultJPEGQuality = "dashcut.defaultJPEGQuality"
        static let defaultKeepOriginals = "dashcut.defaultKeepOriginals"
        static let reporterProfile = "dashcut.reporterProfile"
        static let locationPresets = "dashcut.locationPresets"
        static let violationPresets = "dashcut.violationPresets"
        static let recentAddresses = "dashcut.recentAddresses"
        static let submissionHistory = "dashcut.submissionHistory"
    }

    @ObservationIgnored
    private let defaults: UserDefaults

    public var outputRootDirectory: URL {
        didSet {
            defaults.set(outputRootDirectory.path, forKey: Key.outputRootDirectory)
        }
    }

    public var ffmpegPath: String {
        didSet {
            defaults.set(ffmpegPath, forKey: Key.ffmpegPath)
        }
    }

    public var defaultPortalID: String {
        didSet {
            defaults.set(defaultPortalID, forKey: Key.defaultPortalID)
        }
    }

    public var defaultCodec: VideoCodecOption {
        didSet {
            defaults.set(defaultCodec.rawValue, forKey: Key.defaultCodec)
        }
    }

    public var defaultMaxTotalSizeMB: Double {
        didSet {
            defaults.set(defaultMaxTotalSizeMB, forKey: Key.defaultMaxTotalSizeMB)
        }
    }

    public var defaultMuteAudio: Bool {
        didSet {
            defaults.set(defaultMuteAudio, forKey: Key.defaultMuteAudio)
        }
    }

    public var defaultJPEGQuality: Double {
        didSet {
            defaults.set(defaultJPEGQuality, forKey: Key.defaultJPEGQuality)
        }
    }

    public var defaultKeepOriginals: Bool {
        didSet {
            defaults.set(defaultKeepOriginals, forKey: Key.defaultKeepOriginals)
        }
    }

    public var reporterProfile: ReporterProfile {
        didSet {
            Self.saveCodable(reporterProfile, forKey: Key.reporterProfile, in: defaults)
        }
    }

    public var locationPresets: [LocationPreset] {
        didSet {
            Self.saveCodable(locationPresets, forKey: Key.locationPresets, in: defaults)
        }
    }

    public var violationPresets: [ViolationPreset] {
        didSet {
            Self.saveCodable(violationPresets, forKey: Key.violationPresets, in: defaults)
        }
    }

    public var recentAddresses: [String] {
        didSet {
            defaults.set(recentAddresses, forKey: Key.recentAddresses)
        }
    }

    public var submissionHistory: [SubmissionRecord] {
        didSet {
            Self.saveCodable(submissionHistory, forKey: Key.submissionHistory, in: defaults)
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let savedPath = defaults.string(forKey: Key.outputRootDirectory), !savedPath.isEmpty {
            self.outputRootDirectory = URL(fileURLWithPath: savedPath, isDirectory: true)
        } else {
            self.outputRootDirectory = Self.defaultOutputRootDirectory
        }

        self.ffmpegPath = defaults.string(forKey: Key.ffmpegPath) ?? "/opt/homebrew/bin/ffmpeg"
        self.defaultPortalID = defaults.string(forKey: Key.defaultPortalID) ?? "kaohsiung-kcg"

        if let codecRaw = defaults.string(forKey: Key.defaultCodec),
           let codec = VideoCodecOption(rawValue: codecRaw) {
            self.defaultCodec = codec
        } else {
            self.defaultCodec = .h264
        }

        if defaults.object(forKey: Key.defaultMaxTotalSizeMB) != nil {
            self.defaultMaxTotalSizeMB = defaults.double(forKey: Key.defaultMaxTotalSizeMB)
        } else {
            self.defaultMaxTotalSizeMB = 60.0
        }

        if defaults.object(forKey: Key.defaultMuteAudio) != nil {
            self.defaultMuteAudio = defaults.bool(forKey: Key.defaultMuteAudio)
        } else {
            self.defaultMuteAudio = true
        }

        if defaults.object(forKey: Key.defaultJPEGQuality) != nil {
            self.defaultJPEGQuality = defaults.double(forKey: Key.defaultJPEGQuality)
        } else {
            self.defaultJPEGQuality = 0.92
        }

        if defaults.object(forKey: Key.defaultKeepOriginals) != nil {
            self.defaultKeepOriginals = defaults.bool(forKey: Key.defaultKeepOriginals)
        } else {
            self.defaultKeepOriginals = false
        }

        self.reporterProfile = Self.loadCodable(ReporterProfile.self, forKey: Key.reporterProfile, in: defaults) ?? ReporterProfile()
        self.locationPresets = Self.loadCodable([LocationPreset].self, forKey: Key.locationPresets, in: defaults) ?? []
        self.violationPresets = Self.loadCodable([ViolationPreset].self, forKey: Key.violationPresets, in: defaults) ?? Self.defaultViolationPresets
        self.recentAddresses = defaults.stringArray(forKey: Key.recentAddresses) ?? []
        self.submissionHistory = Self.loadCodable([SubmissionRecord].self, forKey: Key.submissionHistory, in: defaults) ?? []
    }

    public static var defaultOutputRootDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Movies", isDirectory: true)
            .appendingPathComponent("DashCutExports", isDirectory: true)
    }

    public static let defaultViolationPresets: [ViolationPreset] = [
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000153")!,
            label: "未依規定使用方向燈",
            categoryCode: "153",
            subItemKeyword: "未依規定使用燈光",
            defaultNotes: "車輛轉彎或變換車道時未依規定全程使用方向燈。"
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000161")!,
            label: "闖紅燈",
            categoryCode: "161",
            subItemKeyword: "闖紅燈",
            defaultNotes: "號誌紅燈亮起時仍違規超越停止線駛入路口。"
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000158")!,
            label: "轉彎變換車道違規",
            categoryCode: "158",
            subItemKeyword: "轉彎或變換車道",
            defaultNotes: "車輛未依規定車道轉彎或違規跨越雙白線變換車道。"
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000164")!,
            label: "違規臨時停車",
            categoryCode: "164",
            subItemKeyword: "臨時停車",
            defaultNotes: "車輛於禁止臨時停車處所（紅線／路口十公尺內）違規臨時停車。"
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000165")!,
            label: "違規停車",
            categoryCode: "165",
            subItemKeyword: "違規停車",
            defaultNotes: "車輛於禁止停車處所違規停車。"
        )
    ]

    public func addRecentAddress(_ address: String, maxCount: Int = 15) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = recentAddresses.filter { $0 != trimmed }
        updated.insert(trimmed, at: 0)
        if updated.count > maxCount {
            updated = Array(updated.prefix(maxCount))
        }
        recentAddresses = updated
    }

    public func recordSubmission(_ record: SubmissionRecord) {
        var updated = submissionHistory
        updated.insert(record, at: 0)
        submissionHistory = updated
    }

    private static func saveCodable<T: Encodable>(_ value: T, forKey key: String, in defaults: UserDefaults) {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func loadCodable<T: Decodable>(_ type: T.Type, forKey key: String, in defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        let decoder = JSONDecoder()
        return try? decoder.decode(type, from: data)
    }
}
