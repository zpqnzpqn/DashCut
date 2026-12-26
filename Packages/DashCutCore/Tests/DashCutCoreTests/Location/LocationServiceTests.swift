import Foundation
import XCTest
@testable import DashCutCore

final class LocationServiceTests: XCTestCase {

    // MARK: - SanminPrecinctClassifier Real Kaohsiung Landmarks

    func testSanminPrecinctClassifierRealLandmarks() {
        // 1. Kaohsiung Main Station (west of Minzu 1st Rd)
        let mainStation = SanminPrecinctClassifier.classify(latitude: 22.6396, longitude: 120.3026)
        XCTAssertEqual(mainStation.precinctArea, "三民一分局")
        XCTAssertFalse(mainStation.isNearBoundary)
        XCTAssertGreaterThan(mainStation.distanceToBoundaryMeters, 1000.0)

        // 2. Bo'ai 1st Rd & Shiquan 1st Rd (west of Minzu 1st Rd)
        let boaiShiquan = SanminPrecinctClassifier.classify(latitude: 22.6468, longitude: 120.3032)
        XCTAssertEqual(boaiShiquan.precinctArea, "三民一分局")
        XCTAssertFalse(boaiShiquan.isNearBoundary)
        XCTAssertGreaterThan(boaiShiquan.distanceToBoundaryMeters, 1000.0)

        // 3. Zhonghua 2nd Rd & Jiuru 2nd Rd (west of Minzu 1st Rd)
        let zhonghuaJiuru = SanminPrecinctClassifier.classify(latitude: 22.6418, longitude: 120.2925)
        XCTAssertEqual(zhonghuaJiuru.precinctArea, "三民一分局")
        XCTAssertFalse(zhonghuaJiuru.isNearBoundary)
        XCTAssertGreaterThan(zhonghuaJiuru.distanceToBoundaryMeters, 2000.0)

        // 4. Wenzao Ursuline Univ / Minzu 1st Rd east
        let wenzao = SanminPrecinctClassifier.classify(latitude: 22.6710, longitude: 120.3210)
        XCTAssertEqual(wenzao.precinctArea, "三民二分局")
        XCTAssertFalse(wenzao.isNearBoundary)

        // 5. Jiangong Rd & Dachang 2nd Rd (east of Minzu 1st Rd)
        let jiangongDachang = SanminPrecinctClassifier.classify(latitude: 22.6515, longitude: 120.3285)
        XCTAssertEqual(jiangongDachang.precinctArea, "三民二分局")
        XCTAssertFalse(jiangongDachang.isNearBoundary)
        XCTAssertGreaterThan(jiangongDachang.distanceToBoundaryMeters, 1000.0)

        // 6. Yangming Rd & Jiemin Rd (east of Minzu 1st Rd)
        let yangmingJiemin = SanminPrecinctClassifier.classify(latitude: 22.6425, longitude: 120.3350)
        XCTAssertEqual(yangmingJiemin.precinctArea, "三民二分局")
        XCTAssertFalse(yangmingJiemin.isNearBoundary)
        XCTAssertGreaterThan(yangmingJiemin.distanceToBoundaryMeters, 1500.0)

        // 7. Directly on Minzu 1st Rd & Shiquan 1st Rd
        let minzuShiquan = SanminPrecinctClassifier.classify(latitude: 22.6470, longitude: 120.3142)
        XCTAssertEqual(minzuShiquan.precinctArea, "三民二分局")
        XCTAssertTrue(minzuShiquan.isNearBoundary)
        XCTAssertLessThan(minzuShiquan.distanceToBoundaryMeters, 1.0)
    }

    func testSanminPrecinctClassifierBoundaryEdgeCases() {
        // ~10m west of Minzu 1st Rd centerline (still on-road bias -> 三民二分局 & near boundary)
        let onRoadWest = SanminPrecinctClassifier.classify(latitude: 22.6470, longitude: 120.31411)
        XCTAssertEqual(onRoadWest.precinctArea, "三民二分局")
        XCTAssertTrue(onRoadWest.isNearBoundary)

        // ~25m west of Minzu 1st Rd centerline (west side -> 三民一分局 & near boundary)
        let nearWest = SanminPrecinctClassifier.classify(latitude: 22.6470, longitude: 120.31396)
        XCTAssertEqual(nearWest.precinctArea, "三民一分局")
        XCTAssertTrue(nearWest.isNearBoundary)

        // ~25m east of Minzu 1st Rd centerline (east side -> 三民二分局 & near boundary)
        let nearEast = SanminPrecinctClassifier.classify(latitude: 22.6470, longitude: 120.31444)
        XCTAssertEqual(nearEast.precinctArea, "三民二分局")
        XCTAssertTrue(nearEast.isNearBoundary)
    }

    // MARK: - Kaohsiung District Extraction Tests

    func testAll38KaohsiungDistrictsExtracted() {
        XCTAssertEqual(LocationResolver.kaohsiungDistricts.count, 38)
        for district in LocationResolver.kaohsiungDistricts {
            let sampleAddress = "高雄市\(district)中正路100號"
            XCTAssertEqual(
                LocationResolver.extractKaohsiungDistrict(from: sampleAddress),
                district,
                "Failed to extract \(district) from \(sampleAddress)"
            )
        }
    }

    func testExtractKaohsiungDistrictVariants() {
        XCTAssertEqual(
            LocationResolver.extractKaohsiungDistrict(from: "高雄市左營區博愛二路777號"),
            "左營區"
        )
        XCTAssertEqual(
            LocationResolver.extractKaohsiungDistrict(from: "三民區民族一路與十全一路口"),
            "三民區"
        )
        XCTAssertEqual(
            LocationResolver.extractKaohsiungDistrict(from: "高雄市那瑪夏區達卡努瓦里"),
            "那瑪夏區"
        )
        XCTAssertEqual(
            LocationResolver.extractKaohsiungDistrict(from: "高雄市鼓山区美术馆路80号"),
            "鼓山區"
        )
        XCTAssertEqual(
            LocationResolver.extractKaohsiungDistrict(from: "Sanmin District, Kaohsiung City"),
            "三民區"
        )
        XCTAssertEqual(
            LocationResolver.extractKaohsiungDistrict(from: "Fongshan District"),
            "鳳山區"
        )
        XCTAssertNil(LocationResolver.extractKaohsiungDistrict(from: "台北市信義區市府路1號"))
        XCTAssertNil(LocationResolver.extractKaohsiungDistrict(from: "   "))
    }

    func testBuildSearchQueryPrefixing() {
        XCTAssertEqual(
            LocationResolver.buildSearchQuery(address: "十全一路與民族一路口", cityHint: nil),
            "高雄市十全一路與民族一路口"
        )
        XCTAssertEqual(
            LocationResolver.buildSearchQuery(address: "高雄市三民區建工路", cityHint: "高雄市"),
            "高雄市三民區建工路"
        )
        XCTAssertEqual(
            LocationResolver.buildSearchQuery(address: "高雄火車站", cityHint: "高雄市"),
            "高雄火車站"
        )
        XCTAssertEqual(
            LocationResolver.buildSearchQuery(address: "   ", cityHint: "高雄市"),
            ""
        )
    }

    // MARK: - LocationResolver Integration & Offline Fallback Tests

    func testResolveSanminWestAssignsPrecinctOne() async {
        let resolver = LocationResolver(searchProvider: { query in
            XCTAssertTrue(query.hasPrefix("高雄市"))
            return [
                MapSearchCandidate(
                    coordinate: GeoCoordinate(latitude: 22.6468, longitude: 120.3032),
                    subLocality: "三民區",
                    locality: "高雄市",
                    formattedAddress: "807台灣高雄市三民區博愛一路",
                    name: "博愛一路與十全一路口"
                )
            ]
        })

        let resolved = await resolver.resolve(address: "博愛一路與十全一路口", cityHint: nil)
        XCTAssertEqual(resolved.district, "三民區")
        XCTAssertEqual(resolved.precinctArea, "三民一分局")
        XCTAssertFalse(resolved.isNearSanminBoundary)
        XCTAssertEqual(resolved.coordinate, GeoCoordinate(latitude: 22.6468, longitude: 120.3032))
        XCTAssertEqual(resolved.matchedAddress, "807台灣高雄市三民區博愛一路")
    }

    func testResolveSanminOnMinzuRoadAssignsPrecinctTwoAndFlagsBoundary() async {
        let resolver = LocationResolver(searchProvider: { _ in
            [
                MapSearchCandidate(
                    coordinate: GeoCoordinate(latitude: 22.6470, longitude: 120.3142),
                    subLocality: "Sanmin District",
                    locality: "Kaohsiung City",
                    formattedAddress: "Minzu 1st Rd & Shiquan 1st Rd, Sanmin District, Kaohsiung",
                    name: "Minzu 1st Rd"
                )
            ]
        })

        let resolved = await resolver.resolve(address: "民族一路與十全一路口", cityHint: "高雄市")
        XCTAssertEqual(resolved.district, "三民區")
        XCTAssertEqual(resolved.precinctArea, "三民二分局")
        XCTAssertTrue(resolved.isNearSanminBoundary)
    }

    func testResolveNonSanminDistrictSetsPrecinctToDistrict() async {
        let resolver = LocationResolver(searchProvider: { _ in
            [
                MapSearchCandidate(
                    coordinate: GeoCoordinate(latitude: 22.6675, longitude: 120.3025),
                    subLocality: "左營區",
                    locality: "高雄市",
                    formattedAddress: "813台灣高雄市左營區博愛二路777號",
                    name: "漢神巨蛋"
                )
            ]
        })

        let resolved = await resolver.resolve(address: "博愛二路777號", cityHint: "高雄市")
        XCTAssertEqual(resolved.district, "左營區")
        XCTAssertEqual(resolved.precinctArea, "左營區")
        XCTAssertFalse(resolved.isNearSanminBoundary)
        XCTAssertNotNil(resolved.coordinate)
    }

    func testResolveOfflineErrorStillReturnsExtractedDistrict() async {
        struct SimulatedOfflineError: Error {}

        let resolver = LocationResolver(searchProvider: { _ in
            throw SimulatedOfflineError()
        })

        let resolved = await resolver.resolve(address: "高雄市苓雅區中正一路100號", cityHint: "高雄市")
        XCTAssertEqual(resolved.district, "苓雅區")
        XCTAssertEqual(resolved.precinctArea, "苓雅區")
        XCTAssertNil(resolved.coordinate)
        XCTAssertFalse(resolved.isNearSanminBoundary)
    }

    func testResolveEmptyAddressReturnsEmptyLocation() async {
        let resolver = LocationResolver(searchProvider: { _ in
            XCTFail("Search provider should not be called for empty address")
            return []
        })

        let resolved = await resolver.resolve(address: "   \n ", cityHint: nil)
        XCTAssertEqual(resolved, ResolvedLocation())
    }

    // MARK: - Street Address Formatting & Intersection Draft Tests

    func testFormatKaohsiungStreetAddress() {
        // Standard house number with 號
        XCTAssertEqual(
            LocationResolver.formatKaohsiungStreetAddress(
                thoroughfare: "民族一路",
                subThoroughfare: "208號",
                appendFrontSuffix: true
            ),
            "民族一路208號前"
        )

        // Numeric-only subThoroughfare adds 號 and 前
        XCTAssertEqual(
            LocationResolver.formatKaohsiungStreetAddress(
                thoroughfare: "民族一路",
                subThoroughfare: "208",
                appendFrontSuffix: true
            ),
            "民族一路208號前"
        )

        // Already has 號前 -> avoids duplicate 號 or 前
        XCTAssertEqual(
            LocationResolver.formatKaohsiungStreetAddress(
                thoroughfare: "民族一路",
                subThoroughfare: "208號前",
                appendFrontSuffix: true
            ),
            "民族一路208號前"
        )

        // appendFrontSuffix = false omits/strips 前
        XCTAssertEqual(
            LocationResolver.formatKaohsiungStreetAddress(
                thoroughfare: "民族一路",
                subThoroughfare: "208號",
                appendFrontSuffix: false
            ),
            "民族一路208號"
        )
        XCTAssertEqual(
            LocationResolver.formatKaohsiungStreetAddress(
                thoroughfare: "民族一路",
                subThoroughfare: "208號前",
                appendFrontSuffix: false
            ),
            "民族一路208號"
        )

        // Nil or empty subThoroughfare returns just thoroughfare
        XCTAssertEqual(
            LocationResolver.formatKaohsiungStreetAddress(
                thoroughfare: "民族一路",
                subThoroughfare: nil,
                appendFrontSuffix: true
            ),
            "民族一路"
        )
        XCTAssertEqual(
            LocationResolver.formatKaohsiungStreetAddress(
                thoroughfare: "民族一路",
                subThoroughfare: "   ",
                appendFrontSuffix: true
            ),
            "民族一路"
        )

        // Nil or empty thoroughfare returns nil
        XCTAssertNil(
            LocationResolver.formatKaohsiungStreetAddress(
                thoroughfare: nil,
                subThoroughfare: "208號",
                appendFrontSuffix: true
            )
        )
        XCTAssertNil(
            LocationResolver.formatKaohsiungStreetAddress(
                thoroughfare: " ",
                subThoroughfare: "208號",
                appendFrontSuffix: true
            )
        )
    }

    func testConvertToIntersectionDraft() {
        XCTAssertEqual(
            LocationResolver.convertToIntersectionDraft(from: "民族一路208號前"),
            "民族一路與 路口"
        )
        XCTAssertEqual(
            LocationResolver.convertToIntersectionDraft(from: "博愛二路777號"),
            "博愛二路與 路口"
        )
        XCTAssertEqual(
            LocationResolver.convertToIntersectionDraft(from: "青年路二段123-1號前"),
            "青年路二段與 路口"
        )
        XCTAssertEqual(
            LocationResolver.convertToIntersectionDraft(from: "九如一路50巷12號前"),
            "九如一路與 路口"
        )
        XCTAssertEqual(
            LocationResolver.convertToIntersectionDraft(from: "建工路"),
            "建工路與 路口"
        )
        // Idempotent if already an intersection
        XCTAssertEqual(
            LocationResolver.convertToIntersectionDraft(from: "民族一路與 路口"),
            "民族一路與 路口"
        )
        XCTAssertEqual(
            LocationResolver.convertToIntersectionDraft(from: "民族一路與十全一路口"),
            "民族一路與十全一路口"
        )
        // Empty input
        XCTAssertEqual(
            LocationResolver.convertToIntersectionDraft(from: "   "),
            ""
        )
    }

    // MARK: - Reverse Geocoding (Map Pin Drop) Tests

    func testReverseGeocodeSanminClassifiesPrecinctAndFormatsAddress() async {
        let coord = GeoCoordinate(latitude: 22.6470, longitude: 120.3142)
        let resolver = LocationResolver(reverseGeocodeProvider: { _ in
            [
                ReverseGeocodeCandidate(
                    subLocality: "三民區",
                    locality: "高雄市",
                    thoroughfare: "民族一路",
                    subThoroughfare: "208號",
                    name: "民族一路208號"
                )
            ]
        })

        let resolved = await resolver.reverseGeocode(coordinate: coord, appendFrontSuffix: true)
        XCTAssertEqual(resolved.district, "三民區")
        XCTAssertEqual(resolved.precinctArea, "三民二分局")
        XCTAssertTrue(resolved.isNearSanminBoundary)
        XCTAssertEqual(resolved.coordinate, coord)
        XCTAssertEqual(resolved.matchedAddress, "民族一路208號前")
    }

    func testReverseGeocodeOfflineErrorReturnsCoordinateGracefully() async {
        struct OfflineError: Error {}
        let coord = GeoCoordinate(latitude: 22.6396, longitude: 120.3026)
        let resolver = LocationResolver(reverseGeocodeProvider: { _ in
            throw OfflineError()
        })

        let resolved = await resolver.reverseGeocode(coordinate: coord)
        XCTAssertEqual(resolved.coordinate, coord)
        XCTAssertNil(resolved.district)
        XCTAssertNil(resolved.precinctArea)
        XCTAssertFalse(resolved.isNearSanminBoundary)
    }
}
