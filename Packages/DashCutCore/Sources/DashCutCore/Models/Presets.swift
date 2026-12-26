import Foundation

/// Saved location shortcut for frequent intersections or road segments.
public struct LocationPreset: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var label: String
    public var district: String
    public var precinctArea: String
    public var address: String

    public init(
        id: UUID = UUID(),
        label: String,
        district: String,
        precinctArea: String = "",
        address: String
    ) {
        self.id = id
        self.label = label
        self.district = district
        self.precinctArea = precinctArea
        self.address = address
    }
}

/// Scenario grouping for violation presets in quick-pick and settings UI.
public enum ViolationPresetGroup: String, CaseIterable, Codable, Sendable, Equatable, Hashable, Identifiable {
    case lightsAndSignals = "燈光與號誌"
    case lanesAndTurns = "車道與轉彎"
    case dangerousAndPedestrian = "危險駕駛與行人"
    case reportableParking = "可檢舉違停"
    case driverBehavior = "駕駛行為"
    case custom = "自訂"

    public var id: String { rawValue }
}

/// Saved violation category shortcut with default description notes.
public struct ViolationPreset: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var label: String
    public var categoryCode: String
    public var subItemKeyword: String
    public var defaultNotes: String
    public var group: ViolationPresetGroup
    public var isPinned: Bool

    private enum CodingKeys: String, CodingKey {
        case id
        case label
        case categoryCode
        case subItemKeyword
        case defaultNotes
        case group
        case isPinned
    }

    public init(
        id: UUID = UUID(),
        label: String,
        categoryCode: String,
        subItemKeyword: String,
        defaultNotes: String = "",
        group: ViolationPresetGroup = .custom,
        isPinned: Bool = false
    ) {
        self.id = id
        self.label = label
        self.categoryCode = categoryCode
        self.subItemKeyword = subItemKeyword
        self.defaultNotes = defaultNotes
        self.group = group
        self.isPinned = isPinned
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.label = try container.decode(String.self, forKey: .label)
        self.categoryCode = try container.decode(String.self, forKey: .categoryCode)
        self.subItemKeyword = try container.decode(String.self, forKey: .subItemKeyword)
        self.defaultNotes = try container.decodeIfPresent(String.self, forKey: .defaultNotes) ?? ""
        self.group = try container.decodeIfPresent(ViolationPresetGroup.self, forKey: .group) ?? .custom
        self.isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }
}

public enum SubmissionStatus: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case exported
    case submitted

    public var id: String { rawValue }
}

/// Historical record of an exported or submitted traffic violation report.
public struct SubmissionRecord: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var createdAt: Date
    public var violationDate: Date
    public var licensePlate: String
    public var district: String
    public var address: String
    public var exportFolderPath: String
    public var status: SubmissionStatus

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        violationDate: Date,
        licensePlate: String,
        district: String,
        address: String,
        exportFolderPath: String,
        status: SubmissionStatus = .exported
    ) {
        self.id = id
        self.createdAt = createdAt
        self.violationDate = violationDate
        self.licensePlate = licensePlate
        self.district = district
        self.address = address
        self.exportFolderPath = exportFolderPath
        self.status = status
    }
}
