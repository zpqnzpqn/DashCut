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
        if let loadedPresets = Self.loadCodable([ViolationPreset].self, forKey: Key.violationPresets, in: defaults) {
            if loadedPresets.count == 5 && Set(loadedPresets.map(\.id)) == Self.legacyV1DefaultViolationPresetIDs {
                self.violationPresets = Self.defaultViolationPresets
                Self.saveCodable(Self.defaultViolationPresets, forKey: Key.violationPresets, in: defaults)
            } else {
                self.violationPresets = loadedPresets
            }
        } else {
            self.violationPresets = Self.defaultViolationPresets
        }
        self.recentAddresses = defaults.stringArray(forKey: Key.recentAddresses) ?? []
        self.submissionHistory = Self.loadCodable([SubmissionRecord].self, forKey: Key.submissionHistory, in: defaults) ?? []
    }

    public static var defaultOutputRootDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Movies", isDirectory: true)
            .appendingPathComponent("DashCutExports", isDirectory: true)
    }

    public static let legacyV1DefaultViolationPresetIDs: Set<UUID> = [
        UUID(uuidString: "00000000-0000-0000-0000-000000000153")!,
        UUID(uuidString: "00000000-0000-0000-0000-000000000161")!,
        UUID(uuidString: "00000000-0000-0000-0000-000000000158")!,
        UUID(uuidString: "00000000-0000-0000-0000-000000000164")!,
        UUID(uuidString: "00000000-0000-0000-0000-000000000165")!
    ]

    public static let defaultViolationPresets: [ViolationPreset] = [
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000153")!,
            label: "未依規定使用方向燈",
            categoryCode: "153",
            subItemKeyword: "未依規定使用燈光",
            defaultNotes: "車輛轉彎或變換車道時未依規定全程使用方向燈。",
            group: .lightsAndSignals,
            isPinned: true
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000161")!,
            label: "闖紅燈",
            categoryCode: "161",
            subItemKeyword: "闖紅燈",
            defaultNotes: "號誌紅燈亮起時仍違規超越停止線駛入路口。",
            group: .lightsAndSignals,
            isPinned: true
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000001161")!,
            label: "紅燈右轉",
            categoryCode: "161",
            subItemKeyword: "紅燈右轉",
            defaultNotes: "號誌紅燈亮起時違規右轉駛入路口。",
            group: .lightsAndSignals,
            isPinned: false
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000158")!,
            label: "跨越雙白線／槽化線",
            categoryCode: "158",
            subItemKeyword: "跨越",
            defaultNotes: "車輛行駛中違規跨越雙白實線或槽化線變換車道。",
            group: .lanesAndTurns,
            isPinned: true
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000001158")!,
            label: "未依規定車道轉彎（鬼切）",
            categoryCode: "158",
            subItemKeyword: "轉彎",
            defaultNotes: "車輛轉彎未先駛入規定車道，或直行車佔用轉彎專用車道。",
            group: .lanesAndTurns,
            isPinned: false
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000156")!,
            label: "逆向行駛／駛入來車道",
            categoryCode: "156",
            subItemKeyword: "來車道",
            defaultNotes: "車輛違規跨越分向限制線駛入對向來車道逆向行駛。",
            group: .lanesAndTurns,
            isPinned: false
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000155")!,
            label: "未停讓行人",
            categoryCode: "155",
            subItemKeyword: "行人",
            defaultNotes: "車輛行經行人穿越道未暫停禮讓行人先行通過。",
            group: .dangerousAndPedestrian,
            isPinned: true
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000154")!,
            label: "惡意逼車／驟然變換車道",
            categoryCode: "154",
            subItemKeyword: "迫近",
            defaultNotes: "車輛任意以迫近、驟然變換車道或車道中驟然減速方式逼迫他車讓道。",
            group: .dangerousAndPedestrian,
            isPinned: false
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000165")!,
            label: "併排／斑馬線／路口違停",
            categoryCode: "165",
            subItemKeyword: "違規停車",
            defaultNotes: "車輛於併排、行人穿越道或交岔路口十公尺內違規停車，影響交通與視線。",
            group: .reportableParking,
            isPinned: true
        ),
        ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000149")!,
            label: "騎機車未戴安全帽",
            categoryCode: "149",
            subItemKeyword: "安全帽",
            defaultNotes: "機車駕駛人或附載座人行駛於道路未依規定戴安全帽。",
            group: .driverBehavior,
            isPinned: false
        )
    ]

    @discardableResult
    public func mergeDefaultViolationPresets() -> Int {
        let existingIDs = Set(violationPresets.map(\.id))
        let existingLabels = Set(violationPresets.map(\.label))
        let missing = Self.defaultViolationPresets.filter { preset in
            !existingIDs.contains(preset.id) && !existingLabels.contains(preset.label)
        }
        guard !missing.isEmpty else { return 0 }
        violationPresets.append(contentsOf: missing)
        return missing.count
    }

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
