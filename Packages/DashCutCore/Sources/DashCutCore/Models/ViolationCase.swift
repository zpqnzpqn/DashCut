import Foundation

/// WGS-84 geographic coordinate.
public struct GeoCoordinate: Codable, Sendable, Equatable, Hashable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

/// Six exact vehicle types supported by the Kaohsiung Police traffic violation portal.
public enum VehicleType: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case car = "汽車"
    case trailer = "拖車"
    case heavyMotorcycle = "重機"
    case lightMotorcycle = "輕機"
    case powerMachinery = "動力機械"
    case tempPlate = "臨時車牌"

    public var id: String { rawValue }

    public var displayName: String { rawValue }

    /// 0-based radio button index matching the Kaohsiung portal form order.
    public var radioIndex: Int {
        switch self {
        case .car: return 0
        case .trailer: return 1
        case .heavyMotorcycle: return 2
        case .lightMotorcycle: return 3
        case .powerMachinery: return 4
        case .tempPlate: return 5
        }
    }
}

/// Statutory 7-day traffic violation reporting deadline status.
public enum DeadlineStatus: Codable, Sendable, Equatable, Hashable {
    case safe(daysLeft: Int)
    case urgent(daysLeft: Int)
    case expired(daysOver: Int)

    /// Computes deadline status relative to `now` (Taiwan Road Traffic Management and Penalty Act 7-day window).
    public static func evaluate(
        violationDate: Date,
        now: Date = Date(),
        maxDays: Int = 7,
        calendar: Calendar = .current
    ) -> DeadlineStatus {
        let startViolation = calendar.startOfDay(for: violationDate)
        let startNow = calendar.startOfDay(for: now)
        let elapsedDays = calendar.dateComponents([.day], from: startViolation, to: startNow).day ?? 0
        let remaining = maxDays - elapsedDays
        if remaining < 0 {
            return .expired(daysOver: -remaining)
        } else if remaining <= 2 {
            return .urgent(daysLeft: remaining)
        } else {
            return .safe(daysLeft: remaining)
        }
    }
}

/// Structured traffic violation case metadata used for export and portal autofill.
public struct ViolationCase: Codable, Sendable, Equatable, Hashable {
    public var licensePlate: String
    public var vehicleType: VehicleType
    public var violationDate: Date
    public var isDateManuallyEdited: Bool
    public var portalID: String
    public var district: String
    public var precinctArea: String
    public var address: String
    public var violationCategoryCode: String
    public var violationSubItem: String
    public var notes: String
    public var resolvedCoordinate: GeoCoordinate?
    public var isNearSanminBoundary: Bool

    public init(
        licensePlate: String = "",
        vehicleType: VehicleType = .car,
        violationDate: Date = Date(),
        isDateManuallyEdited: Bool = false,
        portalID: String = "kaohsiung-kcg",
        district: String = "",
        precinctArea: String = "",
        address: String = "",
        violationCategoryCode: String = "",
        violationSubItem: String = "",
        notes: String = "",
        resolvedCoordinate: GeoCoordinate? = nil,
        isNearSanminBoundary: Bool = false
    ) {
        self.licensePlate = licensePlate
        self.vehicleType = vehicleType
        self.violationDate = violationDate
        self.isDateManuallyEdited = isDateManuallyEdited
        self.portalID = portalID
        self.district = district
        self.precinctArea = precinctArea
        self.address = address
        self.violationCategoryCode = violationCategoryCode
        self.violationSubItem = violationSubItem
        self.notes = notes
        self.resolvedCoordinate = resolvedCoordinate
        self.isNearSanminBoundary = isNearSanminBoundary
    }
}
