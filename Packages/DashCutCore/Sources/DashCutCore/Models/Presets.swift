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

/// Saved violation category shortcut with default description notes.
public struct ViolationPreset: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var label: String
    public var categoryCode: String
    public var subItemKeyword: String
    public var defaultNotes: String

    public init(
        id: UUID = UUID(),
        label: String,
        categoryCode: String,
        subItemKeyword: String,
        defaultNotes: String = ""
    ) {
        self.id = id
        self.label = label
        self.categoryCode = categoryCode
        self.subItemKeyword = subItemKeyword
        self.defaultNotes = defaultNotes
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
