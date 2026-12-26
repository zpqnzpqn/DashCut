import Foundation
import JavaScriptCore
import XCTest
@testable import DashCutCore

final class KaohsiungPortalsTests: XCTestCase {

    private let adapter = KaohsiungPoliceAdapter()

    // MARK: - License Plate Splitting

    func testSplitLicensePlateCases() {
        let upper = KaohsiungPoliceAdapter.splitLicensePlate("ABC-1234")
        XCTAssertEqual(upper.prefix, "ABC")
        XCTAssertEqual(upper.suffix, "1234")

        let lower = KaohsiungPoliceAdapter.splitLicensePlate("abc-1234")
        XCTAssertEqual(lower.prefix, "ABC")
        XCTAssertEqual(lower.suffix, "1234")

        let numericFirst = KaohsiungPoliceAdapter.splitLicensePlate(" 1234-AB ")
        XCTAssertEqual(numericFirst.prefix, "1234")
        XCTAssertEqual(numericFirst.suffix, "AB")

        let noHyphen = KaohsiungPoliceAdapter.splitLicensePlate("XYZ999")
        XCTAssertEqual(noHyphen.prefix, "XYZ999")
        XCTAssertEqual(noHyphen.suffix, "")
    }

    // MARK: - Catalog & Registry

    func testCatalogCountsAndVerifiedEntries() {
        XCTAssertEqual(KaohsiungCatalog.districts.count, 38)
        XCTAssertEqual(Set(KaohsiungCatalog.districts).count, 38)
        XCTAssertEqual(KaohsiungCatalog.districts.first, "三民區")
        XCTAssertEqual(KaohsiungCatalog.districts.last, "旗津區")

        XCTAssertEqual(KaohsiungCatalog.precinctAreas.count, 40)
        XCTAssertEqual(KaohsiungCatalog.precinctAreas[0], "三民一分局")
        XCTAssertEqual(KaohsiungCatalog.precinctAreas[1], "三民二分局")
        XCTAssertEqual(Array(KaohsiungCatalog.precinctAreas.dropFirst(2)), KaohsiungCatalog.districts)

        XCTAssertEqual(KaohsiungCatalog.violationCategories.count, 18)
        XCTAssertEqual(KaohsiungCatalog.violationCategories.first?.code, "147")
        XCTAssertEqual(KaohsiungCatalog.violationCategories.last?.code, "165")
        XCTAssertFalse(KaohsiungCatalog.violationCategories.contains { $0.code == "160" })
        XCTAssertEqual(
            KaohsiungCatalog.violationCategories.first { $0.code == "156" }?.title,
            "不當駕駛行為(車道 、避讓)(第45條)"
        )
    }

    func testAdapterMetadataAndPortalRegistry() {
        XCTAssertEqual(adapter.portalID, "kaohsiung-kcg")
        XCTAssertEqual(adapter.displayName, "高雄市警察局（交通違規檢舉）")
        XCTAssertEqual(adapter.entryURL.absoluteString, "https://policemail.kcg.gov.tw/Statement.aspx")
        XCTAssertNil(adapter.maxFileCount)
        XCTAssertEqual(adapter.maxTotalSizeMB, 60.0)
        XCTAssertEqual(adapter.districts.count, 38)
        XCTAssertEqual(adapter.precinctAreas.count, 40)
        XCTAssertEqual(adapter.violationCategories.count, 18)

        XCTAssertEqual(PortalRegistry.allPortals.count, 1)
        XCTAssertEqual(PortalRegistry.defaultPortal.portalID, "kaohsiung-kcg")
        XCTAssertEqual(PortalRegistry.portal(forID: "kaohsiung-kcg")?.portalID, "kaohsiung-kcg")
        XCTAssertNil(PortalRegistry.portal(forID: "non-existent"))
    }

    // MARK: - Validation

    func testValidateValidCasePasses() {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let validCase = makeValidCase(violationDate: now)
        let exactLimitBytes: Int64 = 60 * 1024 * 1024

        let issues = adapter.validate(
            caseData: validCase,
            fileCount: 2,
            totalBytes: exactLimitBytes,
            now: now
        )
        XCTAssertTrue(issues.isEmpty, "Expected no validation issues, got: \(issues)")
    }

    func testValidateExceeds60MBLimit() {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let validCase = makeValidCase(violationDate: now)
        let overLimitBytes: Int64 = 60 * 1024 * 1024 + 1

        let issues = adapter.validate(
            caseData: validCase,
            fileCount: 1,
            totalBytes: overLimitBytes,
            now: now
        )
        XCTAssertEqual(issues.count, 1)
        XCTAssertTrue(issues[0].isBlocking)
        XCTAssertTrue(issues[0].message.contains("60"))
    }

    func testValidateMissingFieldsAndZeroFiles() {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        let emptyCase = ViolationCase(
            licensePlate: "   ",
            violationDate: now,
            district: "",
            address: "",
            violationCategoryCode: ""
        )

        let issues = adapter.validate(
            caseData: emptyCase,
            fileCount: 0,
            totalBytes: 0,
            now: now
        )
        // Missing: fileCount, licensePlate, district, address, violationCategoryCode
        XCTAssertEqual(issues.count, 5)
        XCTAssertTrue(issues.allSatisfy(\.isBlocking))
    }

    func testValidateSevenDayDeadlineRule() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 5, day: 20, hour: 12))!
        let eightDaysAgo = calendar.date(byAdding: .day, value: -8, to: now)!
        let sixDaysAgo = calendar.date(byAdding: .day, value: -6, to: now)!

        let expiredIssues = adapter.validate(
            caseData: makeValidCase(violationDate: eightDaysAgo),
            fileCount: 1,
            totalBytes: 1024,
            now: now
        )
        XCTAssertEqual(expiredIssues.count, 1)
        XCTAssertTrue(expiredIssues[0].isBlocking)

        let urgentIssues = adapter.validate(
            caseData: makeValidCase(violationDate: sixDaysAgo),
            fileCount: 1,
            totalBytes: 1024,
            now: now
        )
        XCTAssertEqual(urgentIssues.count, 1)
        XCTAssertFalse(urgentIssues[0].isBlocking)
    }

    // MARK: - JavaScript Syntax Validation via JavaScriptCore

    func testAutoAcceptStatementScriptParsesAsValidJavaScript() {
        let payload = adapter.autoAcceptStatementScript()
        XCTAssertTrue(payload.arguments.isEmpty)
        assertValidAsyncJavaScript(payload)
    }

    func testAutoFillFormScriptParsesAsValidJavaScriptAndAvoidsInterpolation() {
        let maliciousInjection = #"Test"; alert('xss'); // \n `template`"#
        let profile = ReporterProfile(
            name: maliciousInjection,
            nationality: .domestic,
            gender: .female,
            address: "高雄市左營區博愛二路777號",
            email: "reporter@example.com",
            phone: "0912345678"
        )
        let caseData = ViolationCase(
            licensePlate: "abc-1234",
            vehicleType: .heavyMotorcycle,
            violationDate: Date(timeIntervalSince1970: 1_770_000_000),
            district: "左營區",
            precinctArea: "左營區",
            address: "博愛二路與至聖路口",
            violationCategoryCode: "161",
            violationSubItem: "闖紅燈",
            notes: maliciousInjection
        )

        let payload = adapter.autoFillFormScript(
            profile: profile,
            idNumber: "E123456789",
            caseData: caseData
        )

        // Verify user data is passed via arguments, never interpolated into script text
        XCTAssertEqual(payload.arguments["name"], maliciousInjection)
        XCTAssertEqual(payload.arguments["notes"], maliciousInjection)
        XCTAssertEqual(payload.arguments["platePrefix"], "ABC")
        XCTAssertEqual(payload.arguments["plateSuffix"], "1234")
        XCTAssertEqual(payload.arguments["carTypeIndex"], String(VehicleType.heavyMotorcycle.radioIndex))
        XCTAssertFalse(payload.script.contains(maliciousInjection))
        XCTAssertFalse(payload.script.contains("E123456789"))

        // Verify exact JavaScript syntax validity using JavaScriptCore
        assertValidAsyncJavaScript(payload)
    }

    // MARK: - Helpers

    private func makeValidCase(violationDate: Date) -> ViolationCase {
        ViolationCase(
            licensePlate: "ABC-1234",
            vehicleType: .car,
            violationDate: violationDate,
            district: "三民區",
            precinctArea: "三民一分局",
            address: "九如二路100號",
            violationCategoryCode: "161",
            violationSubItem: "闖紅燈",
            notes: "闖紅燈直行"
        )
    }

    private func assertValidAsyncJavaScript(
        _ payload: PortalScriptPayload,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let context = JSContext() else {
            XCTFail("Failed to initialize JSContext", file: file, line: line)
            return
        }

        var capturedException: String?
        context.exceptionHandler = { _, exception in
            capturedException = exception?.toString() ?? "Unknown JS exception"
        }

        let paramList = payload.arguments.keys.sorted().joined(separator: ", ")
        let wrappedSource = """
        const __dashcutCheck = async function(\(paramList)) {
        \(payload.script)
        };
        typeof __dashcutCheck;
        """

        let result = context.evaluateScript(wrappedSource)
        XCTAssertNil(capturedException, "JavaScript syntax error: \(capturedException ?? "")", file: file, line: line)
        XCTAssertEqual(result?.toString(), "function", file: file, line: line)
    }
}
