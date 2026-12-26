import CoreLocation
import Foundation
import MapKit

/// Sendable projection of a MapKit search result used internally and for deterministic testing.
public struct MapSearchCandidate: Sendable, Equatable, Hashable {
    public let coordinate: GeoCoordinate?
    public let subLocality: String?
    public let locality: String?
    public let formattedAddress: String?
    public let name: String?

    public init(
        coordinate: GeoCoordinate? = nil,
        subLocality: String? = nil,
        locality: String? = nil,
        formattedAddress: String? = nil,
        name: String? = nil
    ) {
        self.coordinate = coordinate
        self.subLocality = subLocality
        self.locality = locality
        self.formattedAddress = formattedAddress
        self.name = name
    }
}

/// Sendable projection of a `CLPlacemark` reverse-geocoding result.
public struct ReverseGeocodeCandidate: Sendable, Equatable, Hashable {
    public let subLocality: String?
    public let locality: String?
    public let thoroughfare: String?
    public let subThoroughfare: String?
    public let name: String?
    public let areasOfInterest: [String]

    public init(
        subLocality: String? = nil,
        locality: String? = nil,
        thoroughfare: String? = nil,
        subThoroughfare: String? = nil,
        name: String? = nil,
        areasOfInterest: [String] = []
    ) {
        self.subLocality = subLocality
        self.locality = locality
        self.thoroughfare = thoroughfare
        self.subThoroughfare = subThoroughfare
        self.name = name
        self.areasOfInterest = areasOfInterest
    }
}

/// Resolves Kaohsiung street addresses into administrative districts, coordinates, and
/// police precinct areas (including offline Sanmin 1st/2nd Precinct splitting along 民族一路).
public final class LocationResolver: LocationResolving, Sendable {
    public typealias SearchProvider = @Sendable (_ query: String) async throws -> [MapSearchCandidate]
    public typealias ReverseGeocodeProvider = @Sendable (_ coordinate: GeoCoordinate) async throws -> [ReverseGeocodeCandidate]

    /// Default Kaohsiung City center coordinate used for MapKit region bias.
    public static let kaohsiungCenter = GeoCoordinate(latitude: 22.6273, longitude: 120.3014)

    /// Default coordinate span (degrees) covering metropolitan Kaohsiung City.
    public static let kaohsiungRegionSpan: Double = 0.45

    /// All 38 administrative districts of Kaohsiung City (高雄市).
    public static let kaohsiungDistricts: [String] = [
        "楠梓區", "左營區", "鼓山區", "三民區", "鹽埕區", "前金區",
        "新興區", "苓雅區", "前鎮區", "旗津區", "小港區", "鳳山區",
        "大寮區", "鳥松區", "林園區", "仁武區", "大樹區", "大社區",
        "岡山區", "路竹區", "橋頭區", "梓官區", "彌陀區", "永安區",
        "燕巢區", "田寮區", "阿蓮區", "茄萣區", "湖內區", "旗山區",
        "美濃區", "內門區", "杉林區", "甲仙區", "六龜區", "茂林區",
        "桃源區", "那瑪夏區",
    ]

    /// English romanization aliases for MapKit placemarks returned in non-Chinese locales.
    private static let englishDistrictAliases: [(pattern: String, district: String)] = [
        ("namaxia", "那瑪夏區"),
        ("namasia", "那瑪夏區"),
        ("nanzi", "楠梓區"),
        ("nantze", "楠梓區"),
        ("zuoying", "左營區"),
        ("gushan", "鼓山區"),
        ("sanmin", "三民區"),
        ("yancheng", "鹽埕區"),
        ("qianjin", "前金區"),
        ("cianjin", "前金區"),
        ("xinxing", "新興區"),
        ("sinsing", "新興區"),
        ("lingya", "苓雅區"),
        ("qianzhen", "前鎮區"),
        ("cianjhen", "前鎮區"),
        ("qijin", "旗津區"),
        ("cijin", "旗津區"),
        ("xiaogang", "小港區"),
        ("siaogang", "小港區"),
        ("fengshan", "鳳山區"),
        ("fongshan", "鳳山區"),
        ("daliao", "大寮區"),
        ("niaosong", "鳥松區"),
        ("linyuan", "林園區"),
        ("renwu", "仁武區"),
        ("dashu", "大樹區"),
        ("dashe", "大社區"),
        ("gangshan", "岡山區"),
        ("luzhu", "路竹區"),
        ("lujhu", "路竹區"),
        ("qiaotou", "橋頭區"),
        ("ciaotou", "橋頭區"),
        ("ziguan", "梓官區"),
        ("zihguan", "梓官區"),
        ("mituo", "彌陀區"),
        ("yong'an", "永安區"),
        ("yong-an", "永安區"),
        ("yongan", "永安區"),
        ("yanchao", "燕巢區"),
        ("tianliao", "田寮區"),
        ("alian", "阿蓮區"),
        ("qieding", "茄萣區"),
        ("cieding", "茄萣區"),
        ("jiading", "茄萣區"),
        ("hunei", "湖內區"),
        ("qishan", "旗山區"),
        ("cishan", "旗山區"),
        ("meinong", "美濃區"),
        ("neimen", "內門區"),
        ("shanlin", "杉林區"),
        ("jiaxian", "甲仙區"),
        ("jiasian", "甲仙區"),
        ("liugui", "六龜區"),
        ("liouguei", "六龜區"),
        ("maolin", "茂林區"),
        ("taoyuan district", "桃源區"),
    ]

    private let searchProvider: SearchProvider
    private let reverseGeocodeProvider: ReverseGeocodeProvider

    public init(
        searchProvider: SearchProvider? = nil,
        reverseGeocodeProvider: ReverseGeocodeProvider? = nil
    ) {
        self.searchProvider = searchProvider ?? Self.performMapKitSearch(query:)
        self.reverseGeocodeProvider = reverseGeocodeProvider ?? Self.performReverseGeocode(coordinate:)
    }

    // MARK: - String Extraction

    /// Extracts one of the 38 Kaohsiung administrative districts from an arbitrary address
    /// or placemark string, supporting Traditional Chinese, Simplified `区`, and English district names.
    public static func extractKaohsiungDistrict(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let normalizedChinese = trimmed.replacingOccurrences(of: "区", with: "區")
        for district in kaohsiungDistricts {
            if normalizedChinese.contains(district) {
                return district
            }
        }

        let lowercased = trimmed.lowercased()
        for entry in englishDistrictAliases {
            if containsWord(entry.pattern, in: lowercased) {
                return entry.district
            }
        }

        return nil
    }

    /// Instance convenience forwarding to `Self.extractKaohsiungDistrict(from:)`.
    public func extractKaohsiungDistrict(from text: String) -> String? {
        Self.extractKaohsiungDistrict(from: text)
    }

    /// Builds the normalized natural-language query string, prefixing `"高雄市"` (or `cityHint`)
    /// if not already present.
    public static func buildSearchQuery(address: String, cityHint: String?) -> String {
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddress.isEmpty else { return "" }

        let trimmedHint = cityHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effectiveCity = trimmedHint.isEmpty ? "高雄市" : trimmedHint

        if trimmedAddress.contains(effectiveCity) {
            return trimmedAddress
        }
        if effectiveCity == "高雄市" && trimmedAddress.contains("高雄") {
            return trimmedAddress
        }

        return "\(effectiveCity)\(trimmedAddress)"
    }

    /// Formats a Kaohsiung street address from placemark thoroughfare and house number.
    ///
    /// Example: `("民族一路", "208號", true)` -> `"民族一路208號前"`.
    /// Avoids duplicating `"號"` or `"前"` if already present, and returns just the thoroughfare
    /// when `subThoroughfare` is `nil` or empty.
    public static func formatKaohsiungStreetAddress(
        thoroughfare: String?,
        subThoroughfare: String?,
        appendFrontSuffix: Bool = true
    ) -> String? {
        guard let road = thoroughfare?.trimmingCharacters(in: .whitespacesAndNewlines),
              !road.isEmpty else {
            return nil
        }

        guard let rawNumber = subThoroughfare?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawNumber.isEmpty else {
            return road
        }

        var normalizedNumber = rawNumber.replacingOccurrences(of: "号", with: "號")
        if normalizedNumber.hasPrefix(road) {
            normalizedNumber = String(normalizedNumber.dropFirst(road.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !normalizedNumber.isEmpty else {
            return road
        }

        let hasFrontSuffix = normalizedNumber.hasSuffix("前")
        if hasFrontSuffix {
            normalizedNumber = String(normalizedNumber.dropLast())
        }

        if !normalizedNumber.hasSuffix("號") {
            normalizedNumber += "號"
        }

        if appendFrontSuffix {
            normalizedNumber += "前"
        }

        return "\(road)\(normalizedNumber)"
    }

    /// Converts a street-number address into an editable intersection draft for the one-click
    /// "改為路口" UI action (e.g. `"民族一路208號前"` -> `"民族一路與 路口"`).
    public static func convertToIntersectionDraft(from address: String) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if trimmed.contains("與") && trimmed.hasSuffix("路口") {
            return trimmed
        }

        let houseNumberPattern = #"(?:\s*[0-9０-９]+(?:巷|弄))*\s*[0-9０-９]+(?:[之\-－][0-9０-９]+)?(?:[號号](?:之[0-9０-９]+)?)?前?$"#
        var base = trimmed.replacingOccurrences(
            of: houseNumberPattern,
            with: "",
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        if base.hasSuffix("前") && !base.hasSuffix("路口") {
            base = String(base.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !base.isEmpty else {
            return trimmed
        }

        return "\(base)與 路口"
    }

    // MARK: - LocationResolving

    public func resolve(address: String, cityHint: String? = "高雄市") async -> ResolvedLocation {
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAddress.isEmpty else {
            return ResolvedLocation()
        }

        let explicitDistrict = Self.extractKaohsiungDistrict(from: trimmedAddress)
        let query = Self.buildSearchQuery(address: trimmedAddress, cityHint: cityHint)

        let candidates: [MapSearchCandidate]
        do {
            candidates = try await searchProvider(query)
        } catch {
            // Gracefully degrade when offline or when MapKit fails: preserve string-extracted district.
            return buildResolvedLocation(
                district: explicitDistrict,
                coordinate: nil,
                matchedAddress: nil
            )
        }

        let bestCandidate = selectBestCandidate(from: candidates)
        let placemarkDistrict = bestCandidate.flatMap(Self.extractDistrict(from:))
        let finalDistrict = explicitDistrict ?? placemarkDistrict
        let matchedAddress = bestCandidate?.formattedAddress ?? bestCandidate?.name

        return buildResolvedLocation(
            district: finalDistrict,
            coordinate: bestCandidate?.coordinate,
            matchedAddress: matchedAddress
        )
    }

    // MARK: - Reverse Geocoding (Map Pin Drop)

    /// Reverse-geocodes a dropped map pin coordinate into a Kaohsiung district, formatted street
    /// address, and police precinct area (automatically classifying 三民區 via
    /// `SanminPrecinctClassifier`).
    public func reverseGeocode(
        coordinate: GeoCoordinate,
        appendFrontSuffix: Bool = true
    ) async -> ResolvedLocation {
        let candidates: [ReverseGeocodeCandidate]
        do {
            candidates = try await reverseGeocodeProvider(coordinate)
        } catch {
            return ResolvedLocation(coordinate: coordinate)
        }

        guard let candidate = candidates.first else {
            return ResolvedLocation(coordinate: coordinate)
        }

        let district = Self.extractDistrict(from: candidate)
        let formattedStreet = Self.formatKaohsiungStreetAddress(
            thoroughfare: candidate.thoroughfare,
            subThoroughfare: candidate.subThoroughfare,
            appendFrontSuffix: appendFrontSuffix
        )
        let fallbackName = candidate.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedAddress = formattedStreet
            ?? (fallbackName?.isEmpty == false ? fallbackName : nil)
            ?? candidate.areasOfInterest.first

        return buildResolvedLocation(
            district: district,
            coordinate: coordinate,
            matchedAddress: matchedAddress
        )
    }

    // MARK: - Private Helpers

    private func buildResolvedLocation(
        district: String?,
        coordinate: GeoCoordinate?,
        matchedAddress: String?
    ) -> ResolvedLocation {
        if district == SanminPrecinctClassifier.sanminDistrictName, let coordinate {
            let classification = SanminPrecinctClassifier.classify(coordinate: coordinate)
            return ResolvedLocation(
                district: district,
                precinctArea: classification.precinctArea,
                coordinate: coordinate,
                isNearSanminBoundary: classification.isNearBoundary,
                matchedAddress: matchedAddress
            )
        }

        return ResolvedLocation(
            district: district,
            precinctArea: district,
            coordinate: coordinate,
            isNearSanminBoundary: false,
            matchedAddress: matchedAddress
        )
    }

    private func selectBestCandidate(from candidates: [MapSearchCandidate]) -> MapSearchCandidate? {
        guard !candidates.isEmpty else { return nil }
        // Prefer the first candidate that explicitly matches a Kaohsiung district.
        if let kaohsiungMatch = candidates.first(where: { Self.extractDistrict(from: $0) != nil }) {
            return kaohsiungMatch
        }
        return candidates.first
    }

    private static func extractDistrict(from candidate: MapSearchCandidate) -> String? {
        let fields = [
            candidate.subLocality,
            candidate.locality,
            candidate.formattedAddress,
            candidate.name,
        ]
        for field in fields {
            if let value = field, let district = extractKaohsiungDistrict(from: value) {
                return district
            }
        }
        return nil
    }

    private static func extractDistrict(from candidate: ReverseGeocodeCandidate) -> String? {
        let fields = [
            candidate.subLocality,
            candidate.locality,
            candidate.name,
        ]
        for field in fields {
            if let value = field, let district = extractKaohsiungDistrict(from: value) {
                return district
            }
        }
        return nil
    }

    private static func containsWord(_ needle: String, in haystack: String) -> Bool {
        var searchRange = haystack.startIndex..<haystack.endIndex
        while let matchRange = haystack.range(of: needle, options: [], range: searchRange) {
            let beforeOK: Bool
            if matchRange.lowerBound == haystack.startIndex {
                beforeOK = true
            } else {
                let prevChar = haystack[haystack.index(before: matchRange.lowerBound)]
                beforeOK = !prevChar.isLetter
            }

            let afterOK: Bool
            if matchRange.upperBound == haystack.endIndex {
                afterOK = true
            } else {
                let nextChar = haystack[matchRange.upperBound]
                afterOK = !nextChar.isLetter
            }

            if beforeOK && afterOK {
                return true
            }

            searchRange = matchRange.upperBound..<haystack.endIndex
        }
        return false
    }

    @MainActor
    private static func performMapKitSearch(query: String) async throws -> [MapSearchCandidate] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: kaohsiungCenter.latitude,
                longitude: kaohsiungCenter.longitude
            ),
            span: MKCoordinateSpan(
                latitudeDelta: kaohsiungRegionSpan,
                longitudeDelta: kaohsiungRegionSpan
            )
        )

        let search = MKLocalSearch(request: request)
        let response = try await search.start()

        return response.mapItems.map { item in
            let placemark = item.placemark
            let coordinate = placemark.coordinate
            let geoCoordinate: GeoCoordinate? = CLLocationCoordinate2DIsValid(coordinate)
                ? GeoCoordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
                : nil

            return MapSearchCandidate(
                coordinate: geoCoordinate,
                subLocality: placemark.subLocality,
                locality: placemark.locality,
                formattedAddress: placemark.title,
                name: item.name ?? placemark.name
            )
        }
    }

    @MainActor
    private static func performReverseGeocode(
        coordinate: GeoCoordinate
    ) async throws -> [ReverseGeocodeCandidate] {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let geocoder = CLGeocoder()
        let placemarks = try await geocoder.reverseGeocodeLocation(
            location,
            preferredLocale: Locale(identifier: "zh_TW")
        )
        return placemarks.map { placemark in
            ReverseGeocodeCandidate(
                subLocality: placemark.subLocality,
                locality: placemark.locality,
                thoroughfare: placemark.thoroughfare,
                subThoroughfare: placemark.subThoroughfare,
                name: placemark.name,
                areasOfInterest: placemark.areasOfInterest ?? []
            )
        }
    }
}
