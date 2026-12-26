import Foundation

/// Result of classifying a geographic coordinate within Kaohsiung's Sanmin District
/// into either Sanmin 1st Precinct (三民一分局, west of Minzu 1st Rd)
/// or Sanmin 2nd Precinct (三民二分局, east of / on Minzu 1st Rd).
public struct SanminClassification: Sendable, Equatable, Hashable {
    public let precinctArea: String
    public let distanceToBoundaryMeters: Double
    public let isNearBoundary: Bool

    public init(
        precinctArea: String,
        distanceToBoundaryMeters: Double,
        isNearBoundary: Bool
    ) {
        self.precinctArea = precinctArea
        self.distanceToBoundaryMeters = distanceToBoundaryMeters
        self.isNearBoundary = isNearBoundary
    }
}

/// Pure offline geometry classifier for Kaohsiung Sanmin District's two police precincts,
/// divided north-to-south by 民族一路 (Minzu 1st Rd).
///
/// - West of 民族一路 -> 三民一分局
/// - East of or directly on 民族一路 -> 三民二分局
public enum SanminPrecinctClassifier: Sendable {
    public static let sanminDistrictName = "三民區"
    public static let precinctOneName = "三民一分局"
    public static let precinctTwoName = "三民二分局"

    /// Coordinates within this distance (meters) of the Minzu 1st Rd centerline are flagged
    /// as near the precinct boundary so the user can double-check jurisdiction.
    public static let nearBoundaryThresholdMeters: Double = 30.0

    /// On-road bias (meters): points within ~15m of the Minzu 1st Rd centerline (even slightly
    /// west of centerline on the roadway itself) are assigned to 三民二分局.
    public static let onRoadToleranceMeters: Double = 15.0

    /// Ordered polyline of 民族一路 (Minzu 1st Rd) from south to north (ascending latitude):
    /// 1. 建國二路 / 民族陸橋
    /// 2. 九如一路
    /// 3. 十全一路
    /// 4. 同盟一路
    /// 5. 明誠一路
    /// 6. 大順一路 / 大樂
    /// 7. 鼎中 / 天祥一路
    /// 8. 大中一路 / 高鐵
    public static let minzuRoadPolyline: [GeoCoordinate] = [
        GeoCoordinate(latitude: 22.6340, longitude: 120.3147),
        GeoCoordinate(latitude: 22.6410, longitude: 120.3145),
        GeoCoordinate(latitude: 22.6470, longitude: 120.3142),
        GeoCoordinate(latitude: 22.6510, longitude: 120.3140),
        GeoCoordinate(latitude: 22.6590, longitude: 120.3155),
        GeoCoordinate(latitude: 22.6625, longitude: 120.3168),
        GeoCoordinate(latitude: 22.6685, longitude: 120.3188),
        GeoCoordinate(latitude: 22.6775, longitude: 120.3208),
    ]

    /// Classifies a WGS-84 coordinate into 三民一分局 or 三民二分局.
    public static func classify(coordinate: GeoCoordinate) -> SanminClassification {
        classify(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    /// Classifies a WGS-84 latitude/longitude into 三民一分局 or 三民二分局.
    public static func classify(latitude: Double, longitude: Double) -> SanminClassification {
        let boundaryLongitude = interpolatedBoundaryLongitude(atLatitude: latitude)
        let distanceMeters = perpendicularDistanceMeters(latitude: latitude, longitude: longitude)

        let isWestOfRoad = longitude < boundaryLongitude && distanceMeters > onRoadToleranceMeters
        let precinct = isWestOfRoad ? precinctOneName : precinctTwoName
        let isNearBoundary = distanceMeters <= nearBoundaryThresholdMeters

        return SanminClassification(
            precinctArea: precinct,
            distanceToBoundaryMeters: distanceMeters,
            isNearBoundary: isNearBoundary
        )
    }

    /// Linearly interpolates the boundary longitude of Minzu 1st Rd at the given latitude.
    public static func interpolatedBoundaryLongitude(atLatitude latitude: Double) -> Double {
        guard let first = minzuRoadPolyline.first, let last = minzuRoadPolyline.last else {
            return 120.3150
        }
        if latitude <= first.latitude {
            return first.longitude
        }
        if latitude >= last.latitude {
            return last.longitude
        }

        for index in 0..<(minzuRoadPolyline.count - 1) {
            let start = minzuRoadPolyline[index]
            let end = minzuRoadPolyline[index + 1]
            if latitude >= start.latitude && latitude <= end.latitude {
                let latSpan = end.latitude - start.latitude
                guard latSpan > 0 else { return start.longitude }
                let fraction = (latitude - start.latitude) / latSpan
                return start.longitude + fraction * (end.longitude - start.longitude)
            }
        }

        return last.longitude
    }

    /// Computes approximate perpendicular distance in meters from `(latitude, longitude)`
    /// to the Minzu 1st Rd polyline using a local tangent-plane projection.
    private static func perpendicularDistanceMeters(latitude: Double, longitude: Double) -> Double {
        let metersPerDegreeLat = 111_132.0
        let metersPerDegreeLon = 111_320.0 * cos(latitude * .pi / 180.0)

        var minDistance = Double.greatestFiniteMagnitude

        for index in 0..<(minzuRoadPolyline.count - 1) {
            let a = minzuRoadPolyline[index]
            let b = minzuRoadPolyline[index + 1]

            let ax = (a.longitude - longitude) * metersPerDegreeLon
            let ay = (a.latitude - latitude) * metersPerDegreeLat
            let bx = (b.longitude - longitude) * metersPerDegreeLon
            let by = (b.latitude - latitude) * metersPerDegreeLat

            let dx = bx - ax
            let dy = by - ay
            let lengthSquared = dx * dx + dy * dy

            let distance: Double
            if lengthSquared <= 1e-12 {
                distance = hypot(ax, ay)
            } else {
                let t = min(max(-(ax * dx + ay * dy) / lengthSquared, 0.0), 1.0)
                let closestX = ax + t * dx
                let closestY = ay + t * dy
                distance = hypot(closestX, closestY)
            }

            if distance < minDistance {
                minDistance = distance
            }
        }

        return minDistance.isFinite ? minDistance : 0.0
    }
}
