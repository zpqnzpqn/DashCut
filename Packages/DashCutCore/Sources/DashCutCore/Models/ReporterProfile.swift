import Foundation

public enum Nationality: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case domestic = "本國籍"
    case foreign = "外籍"

    public var id: String { rawValue }
}

public enum Gender: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case male = "男"
    case female = "女"
    case other = "其他"

    public var id: String { rawValue }
}

/// Non-sensitive reporter profile fields persisted in settings (ID number is stored separately in Keychain).
public struct ReporterProfile: Codable, Sendable, Equatable, Hashable {
    public var name: String
    public var nationality: Nationality
    public var gender: Gender
    public var address: String
    public var email: String
    public var phone: String

    public init(
        name: String = "",
        nationality: Nationality = .domestic,
        gender: Gender = .male,
        address: String = "",
        email: String = "",
        phone: String = ""
    ) {
        self.name = name
        self.nationality = nationality
        self.gender = gender
        self.address = address
        self.email = email
        self.phone = phone
    }
}
