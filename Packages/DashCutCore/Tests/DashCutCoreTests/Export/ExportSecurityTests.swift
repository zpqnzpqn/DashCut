import Foundation
import os
import XCTest
@testable import DashCutCore

final class ExportSecurityTests: XCTestCase {

    // MARK: - CaseNaming Tests

    func testSanitizeLicensePlate() {
        XCTAssertEqual(CaseNaming.sanitizeLicensePlate("abc-1234"), "ABC-1234")
        XCTAssertEqual(CaseNaming.sanitizeLicensePlate("  aB / c\\: * ? \" < > | 9 8 7 \n\t"), "ABC987")
        XCTAssertEqual(CaseNaming.sanitizeLicensePlate("   /\\:*?\"<>|   "), "")
        XCTAssertEqual(CaseNaming.sanitizeLicensePlate("KHH-0001"), "KHH-0001")
    }

    func testFolderNameFormatAndNoPlateFallback() throws {
        let tz = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz

        let date = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 8, minute: 5, second: 42))
        )

        let caseWithPlate = ViolationCase(licensePlate: "ab/c-1234 ", violationDate: date)
        XCTAssertEqual(
            CaseNaming.folderName(for: caseWithPlate, timeZone: tz),
            "20260615_0805_ABC-1234"
        )

        let caseWithoutPlate = ViolationCase(licensePlate: " /\\:*?\"<>| ", violationDate: date)
        XCTAssertEqual(
            CaseNaming.folderName(for: caseWithoutPlate, timeZone: tz),
            "20260615_0805_NOPLATE"
        )
    }

    func testUniqueFolderURLCollisionSuffixing() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("DashCutUniqueFolderTests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let baseName = "20260615_0805_ABC-1234"

        let first = CaseNaming.uniqueFolderURL(root: root, baseName: baseName, fileManager: fm)
        XCTAssertEqual(first.lastPathComponent, baseName)
        try fm.createDirectory(at: first, withIntermediateDirectories: true)

        let second = CaseNaming.uniqueFolderURL(root: root, baseName: baseName, fileManager: fm)
        XCTAssertEqual(second.lastPathComponent, "\(baseName)_2")
        try fm.createDirectory(at: second, withIntermediateDirectories: true)

        let third = CaseNaming.uniqueFolderURL(root: root, baseName: baseName, fileManager: fm)
        XCTAssertEqual(third.lastPathComponent, "\(baseName)_3")
    }

    func testSevenDayDeadlineBoundaryArticle7Dash1() throws {
        let tz = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz

        // Violation occurs on June 1 (Day 1).
        let violationDate = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 23, minute: 50))
        )

        let day1 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 23, minute: 59)))
        let day5 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 5, hour: 10, minute: 0)))
        let day6 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 6, hour: 0, minute: 1)))
        let day7 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 7, hour: 18, minute: 0)))
        let day8 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 8, hour: 0, minute: 1)))
        let day10 = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 12, minute: 0)))

        XCTAssertEqual(CaseNaming.deadlineStatus(violationDate: violationDate, now: day1, calendar: calendar), .safe(daysLeft: 6))
        XCTAssertEqual(CaseNaming.deadlineStatus(violationDate: violationDate, now: day5, calendar: calendar), .safe(daysLeft: 2))
        XCTAssertEqual(CaseNaming.deadlineStatus(violationDate: violationDate, now: day6, calendar: calendar), .urgent(daysLeft: 1))
        XCTAssertEqual(CaseNaming.deadlineStatus(violationDate: violationDate, now: day7, calendar: calendar), .urgent(daysLeft: 0))
        XCTAssertEqual(CaseNaming.deadlineStatus(violationDate: violationDate, now: day8, calendar: calendar), .expired(daysOver: 1))
        XCTAssertEqual(CaseNaming.deadlineStatus(violationDate: violationDate, now: day10, calendar: calendar), .expired(daysOver: 3))
    }

    func testFormatCaseSummary() throws {
        let tz = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz

        let date = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 9, minute: 30, second: 15))
        )

        let caseData = ViolationCase(
            licensePlate: "abc-5678",
            vehicleType: .heavyMotorcycle,
            violationDate: date,
            portalID: "kaohsiung-kcg",
            district: "三民區",
            precinctArea: "三民二分局",
            address: "高雄市三民區建工路415號",
            violationCategoryCode: "153",
            violationSubItem: "變換車道未依規定使用方向燈",
            notes: "未打方向燈即切入內側車道",
            resolvedCoordinate: GeoCoordinate(latitude: 22.651200, longitude: 120.328900),
            isNearSanminBoundary: true
        )

        let portal = MockReportPortalAdapter(maxTotalSizeMB: 60.0)
        let summary = CaseNaming.formatCaseSummary(caseData: caseData, portal: portal, timeZone: tz)

        XCTAssertTrue(summary.contains("高雄市政府警察局交通違規檢舉系統"))
        XCTAssertTrue(summary.contains("ABC-5678"))
        XCTAssertTrue(summary.contains("重機"))
        XCTAssertTrue(summary.contains("2026-06-15 09:30:15"))
        XCTAssertTrue(summary.contains("三民區 / 三民二分局"))
        XCTAssertTrue(summary.contains("高雄市三民區建工路415號"))
        XCTAssertTrue(summary.contains("153 未依規定使用燈光"))
        XCTAssertTrue(summary.contains("變換車道未依規定使用方向燈"))
        XCTAssertTrue(summary.contains("22.651200, 120.328900"))
        XCTAssertTrue(summary.contains("三民一／三民二分局限界"))
        XCTAssertTrue(summary.contains("未打方向燈即切入內側車道"))
    }

    // MARK: - InMemorySecretStore Tests

    func testInMemorySecretStoreSaveLoadUpdateDelete() throws {
        let store = InMemorySecretStore()

        XCTAssertNil(try store.load(key: "reporter_id_number"))

        try store.save(key: "reporter_id_number", value: "E123456789")
        XCTAssertEqual(try store.load(key: "reporter_id_number"), "E123456789")

        // Update existing key
        try store.save(key: "reporter_id_number", value: "S223456789")
        XCTAssertEqual(try store.load(key: "reporter_id_number"), "S223456789")

        // Delete existing key
        try store.delete(key: "reporter_id_number")
        XCTAssertNil(try store.load(key: "reporter_id_number"))

        // Deleting missing key is a no-op
        XCTAssertNoThrow(try store.delete(key: "non_existent_key"))
    }

    // MARK: - CaseExporter Tests

    func testCaseExporterOrderingBudgetOriginalsAndInfoFile() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("DashCutExportTests-\(UUID().uuidString)", isDirectory: true)
        let sourceDir = tempRoot.appendingPathComponent("sources", isDirectory: true)
        let outputRoot = tempRoot.appendingPathComponent("exports", isDirectory: true)
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Create two mock original frame source PNGs
        let origFrame1URL = sourceDir.appendingPathComponent("raw_1.png")
        let origFrame2URL = sourceDir.appendingPathComponent("raw_2.png")
        try Data("PNG_RAW_1".utf8).write(to: origFrame1URL)
        try Data("PNG_RAW_2".utf8).write(to: origFrame2URL)

        let clipID = UUID()
        let clip = VideoClip(
            id: clipID,
            originalURL: sourceDir.appendingPathComponent("clip1.mp4"),
            playbackURL: sourceDir.appendingPathComponent("clip1.mp4"),
            durationSeconds: 10.0,
            fps: 30.0,
            naturalWidth: 1920,
            naturalHeight: 1080
        )

        let frame1 = CapturedFrame(
            timestampSeconds: 2.0,
            sourceClipID: clipID,
            imageURL: origFrame1URL,
            pixelWidth: 1920,
            pixelHeight: 1080,
            edits: ImageEditState(showTimestampWatermark: true)
        )
        let frame2 = CapturedFrame(
            timestampSeconds: 5.0,
            sourceClipID: clipID,
            imageURL: origFrame2URL,
            pixelWidth: 1920,
            pixelHeight: 1080,
            edits: ImageEditState(showTimestampWatermark: false)
        )

        let eventLog = EventRecorder()
        let frame1Bytes = 300_000
        let frame2Bytes = 450_000
        let expectedImagesBytes = Int64(frame1Bytes + frame2Bytes)
        let renderedVideoBytes = 1_200_000

        let mockRenderer = MockImageRenderer(
            payloadSizes: [frame1Bytes, frame2Bytes],
            eventLog: eventLog
        )
        let mockVideoEngine = MockVideoEngine(
            outputByteCount: renderedVideoBytes,
            eventLog: eventLog
        )
        let mockPortal = MockReportPortalAdapter(
            maxTotalSizeMB: 40.0,
            issuesToReturn: [PortalValidationIssue(message: "測試提醒：請確認地點", isBlocking: false)]
        )

        let exporter = CaseExporter(videoEngine: mockVideoEngine, imageRenderer: mockRenderer)

        let caseData = ViolationCase(
            licensePlate: "xyz-9876",
            vehicleType: .car,
            violationDate: Date(timeIntervalSince1970: 1_780_000_000),
            portalID: mockPortal.portalID,
            district: "左營區",
            precinctArea: "左營分局",
            address: "高雄市左營區博愛二路100號",
            violationCategoryCode: "153",
            violationSubItem: "未依規定使用燈光"
        )

        // options.maxTotalSizeMB = 60.0, portal.maxTotalSizeMB = 40.0 -> effective = min(60, 40) = 40.0 MB
        let optionsWithOriginals = ExportOptions(
            codec: .h264,
            maxTotalSizeMB: 60.0,
            muteAudio: true,
            jpegQuality: 0.9,
            maxImageSizeMB: 4.0,
            keepOriginals: true
        )

        let result = try await exporter.exportCase(
            clips: [clip],
            frames: [frame1, frame2],
            caseData: caseData,
            options: optionsWithOriginals,
            portal: mockPortal,
            outputRootURL: outputRoot,
            onProgress: nil
        )

        // 1. Assert images were rendered strictly BEFORE video export.
        XCTAssertEqual(eventLog.snapshot(), ["renderJPEG:0", "renderJPEG:1", "exportMergedVideo"])

        // 2. Assert exact videoBudgetBytes = Int64(min(60, 40) * 1_048_576 * 0.96) - actualImagesBytes.
        let expectedTotalBudget = Int64(40.0 * CaseExporter.bytesPerMegabyte * 0.96)
        let expectedVideoBudget = expectedTotalBudget - expectedImagesBytes
        XCTAssertEqual(mockVideoEngine.lastReceivedVideoBudgetBytes, expectedVideoBudget)

        // 3. Assert folder structure & filenames.
        let baseName = CaseNaming.folderName(for: caseData)
        XCTAssertEqual(result.caseFolderURL.lastPathComponent, baseName)
        XCTAssertEqual(result.imageURLs.map(\.lastPathComponent), ["\(baseName)_01.jpg", "\(baseName)_02.jpg"])
        XCTAssertEqual(result.videoURL?.lastPathComponent, "\(baseName).mp4")
        XCTAssertEqual(result.infoFileURL.lastPathComponent, "info.txt")

        for url in result.imageURLs {
            XCTAssertTrue(fm.fileExists(atPath: url.path))
        }
        XCTAssertTrue(fm.fileExists(atPath: try XCTUnwrap(result.videoURL).path))
        XCTAssertTrue(fm.fileExists(atPath: result.infoFileURL.path))

        // 4. Assert originals/ folder created and populated when keepOriginals == true.
        let originalsDir = result.caseFolderURL.appendingPathComponent("originals", isDirectory: true)
        XCTAssertTrue(fm.fileExists(atPath: originalsDir.path))
        XCTAssertEqual(
            result.originalImageURLs.map(\.lastPathComponent),
            ["\(baseName)_01.png", "\(baseName)_02.png"]
        )
        for url in result.originalImageURLs {
            XCTAssertTrue(fm.fileExists(atPath: url.path))
        }

        // 5. Assert info.txt content.
        let infoContent = try String(contentsOf: result.infoFileURL, encoding: .utf8)
        XCTAssertTrue(infoContent.contains("XYZ-9876"))
        XCTAssertTrue(infoContent.contains("高雄市左營區博愛二路100號"))
        XCTAssertTrue(infoContent.contains("高雄市政府警察局交通違規檢舉系統"))

        // 6. Assert totalBytes and portal validation invocation & warnings.
        let expectedEvidenceBytes = expectedImagesBytes + Int64(renderedVideoBytes)
        XCTAssertEqual(result.totalBytes, expectedEvidenceBytes)
        XCTAssertEqual(mockPortal.lastValidatedFileCount, 3) // 2 JPEGs + 1 MP4
        XCTAssertEqual(mockPortal.lastValidatedTotalBytes, expectedEvidenceBytes)
        XCTAssertEqual(result.warnings, ["測試提醒：請確認地點"])

        // 7. Export a second time with keepOriginals == false: verify collision suffix _2 and no originals/.
        let optionsWithoutOriginals = ExportOptions(
            codec: .h264,
            maxTotalSizeMB: 30.0,
            keepOriginals: false
        )
        let secondRenderer = MockImageRenderer(payloadSizes: [100_000], eventLog: EventRecorder())
        let secondEngine = MockVideoEngine(outputByteCount: 500_000, eventLog: EventRecorder())
        let secondExporter = CaseExporter(videoEngine: secondEngine, imageRenderer: secondRenderer)

        let secondResult = try await secondExporter.exportCase(
            clips: [clip],
            frames: [frame1],
            caseData: caseData,
            options: optionsWithoutOriginals,
            portal: mockPortal,
            outputRootURL: outputRoot,
            onProgress: nil
        )

        XCTAssertEqual(secondResult.caseFolderURL.lastPathComponent, "\(baseName)_2")
        XCTAssertTrue(secondResult.originalImageURLs.isEmpty)
        let secondOriginalsDir = secondResult.caseFolderURL.appendingPathComponent("originals", isDirectory: true)
        XCTAssertFalse(fm.fileExists(atPath: secondOriginalsDir.path))
    }

    func testVideoBudgetFloorClampsToMinimum512KB() {
        let budget = CaseExporter.computeVideoBudgetBytes(
            optionsMaxTotalSizeMB: 1.0,
            portalMaxTotalSizeMB: 1.0,
            totalImagesBytes: 5_000_000
        )
        XCTAssertEqual(budget, 512_000)

        let unlimited = CaseExporter.computeVideoBudgetBytes(
            optionsMaxTotalSizeMB: nil,
            portalMaxTotalSizeMB: nil,
            totalImagesBytes: 500_000
        )
        XCTAssertNil(unlimited)
    }

    func testWatermarkTextResolutionAndExporterPropagation() async throws {
        let tz = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz

        let defaultDate = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 7, minute: 58, second: 13))
        )

        // 1. Default date formatting
        let defaultEdit = ImageEditState(showTimestampWatermark: true)
        XCTAssertEqual(
            defaultEdit.resolvedWatermarkText(defaultDate: defaultDate, timeZone: tz),
            "2026-12-27 07:58:13"
        )

        // 2. Shifted customWatermarkDate (±seconds)
        let shiftedMinus = ImageEditState(
            showTimestampWatermark: true,
            customWatermarkDate: defaultDate.addingTimeInterval(-10)
        )
        XCTAssertEqual(
            shiftedMinus.resolvedWatermarkText(defaultDate: defaultDate, timeZone: tz),
            "2026-12-27 07:58:03"
        )

        let shiftedPlus = ImageEditState(
            showTimestampWatermark: true,
            customWatermarkDate: defaultDate.addingTimeInterval(1)
        )
        XCTAssertEqual(
            shiftedPlus.resolvedWatermarkText(defaultDate: defaultDate, timeZone: tz),
            "2026-12-27 07:58:14"
        )

        // 3. customWatermarkText override (trimmed) takes precedence over customWatermarkDate
        let customTextEdit = ImageEditState(
            showTimestampWatermark: true,
            customWatermarkDate: defaultDate.addingTimeInterval(10),
            customWatermarkText: "  2026-12-27 07:59:00 (校準)  "
        )
        XCTAssertEqual(
            customTextEdit.resolvedWatermarkText(defaultDate: defaultDate, timeZone: tz),
            "2026-12-27 07:59:00 (校準)"
        )

        // Whitespace-only customWatermarkText falls back to customWatermarkDate ?? defaultDate
        let whitespaceTextEdit = ImageEditState(
            showTimestampWatermark: true,
            customWatermarkDate: defaultDate.addingTimeInterval(5),
            customWatermarkText: "   "
        )
        XCTAssertEqual(
            whitespaceTextEdit.resolvedWatermarkText(defaultDate: defaultDate, timeZone: tz),
            "2026-12-27 07:58:18"
        )

        // 4. Backward-compatible JSON decoding without customWatermarkDate / customWatermarkText
        let legacyJSON = """
        {
          "callouts": [],
          "shapes": [],
          "mosaics": [],
          "showTimestampWatermark": true
        }
        """
        let decodedLegacy = try JSONDecoder().decode(ImageEditState.self, from: Data(legacyJSON.utf8))
        XCTAssertTrue(decodedLegacy.showTimestampWatermark)
        XCTAssertNil(decodedLegacy.customWatermarkDate)
        XCTAssertNil(decodedLegacy.customWatermarkText)

        // 5. CaseExporter passes customized watermark text to ImageRendering.renderJPEG
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory
            .appendingPathComponent("DashCutWatermarkExportTests-\(UUID().uuidString)", isDirectory: true)
        let sourceDir = tempRoot.appendingPathComponent("sources", isDirectory: true)
        let outputRoot = tempRoot.appendingPathComponent("exports", isDirectory: true)
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let img1URL = sourceDir.appendingPathComponent("f1.png")
        let img2URL = sourceDir.appendingPathComponent("f2.png")
        let img3URL = sourceDir.appendingPathComponent("f3.png")
        try Data("PNG1".utf8).write(to: img1URL)
        try Data("PNG2".utf8).write(to: img2URL)
        try Data("PNG3".utf8).write(to: img3URL)

        let clipID = UUID()
        let shiftedDate = defaultDate.addingTimeInterval(-3)
        let frameWithShiftedDate = CapturedFrame(
            timestampSeconds: 1.0,
            sourceClipID: clipID,
            capturedDate: defaultDate,
            imageURL: img1URL,
            pixelWidth: 1920,
            pixelHeight: 1080,
            edits: ImageEditState(
                showTimestampWatermark: true,
                customWatermarkDate: shiftedDate
            )
        )
        let frameWithCustomText = CapturedFrame(
            timestampSeconds: 2.0,
            sourceClipID: clipID,
            capturedDate: defaultDate,
            imageURL: img2URL,
            pixelWidth: 1920,
            pixelHeight: 1080,
            edits: ImageEditState(
                showTimestampWatermark: true,
                customWatermarkDate: shiftedDate,
                customWatermarkText: "2026-12-27 08:00:01"
            )
        )
        let frameWatermarkOff = CapturedFrame(
            timestampSeconds: 3.0,
            sourceClipID: clipID,
            capturedDate: defaultDate,
            imageURL: img3URL,
            pixelWidth: 1920,
            pixelHeight: 1080,
            edits: ImageEditState(
                showTimestampWatermark: false,
                customWatermarkText: "SHOULD_NOT_APPEAR"
            )
        )

        let eventLog = EventRecorder()
        let mockRenderer = MockImageRenderer(payloadSizes: [10_000, 10_000, 10_000], eventLog: eventLog)
        let mockVideoEngine = MockVideoEngine(outputByteCount: 0, eventLog: eventLog)
        let exporter = CaseExporter(videoEngine: mockVideoEngine, imageRenderer: mockRenderer)

        let caseData = ViolationCase(
            licensePlate: "ABC-1234",
            violationDate: defaultDate
        )

        _ = try await exporter.exportCase(
            clips: [],
            frames: [frameWithShiftedDate, frameWithCustomText, frameWatermarkOff],
            caseData: caseData,
            options: ExportOptions(),
            portal: nil,
            outputRootURL: outputRoot,
            onProgress: nil
        )

        let expectedShiftedString = ImageEditState(
            showTimestampWatermark: true,
            customWatermarkDate: shiftedDate
        ).resolvedWatermarkText(defaultDate: defaultDate)

        XCTAssertEqual(
            mockRenderer.recordedTimestampTexts,
            [expectedShiftedString, "2026-12-27 08:00:01", nil]
        )
    }
}

// MARK: - Test Doubles

private final class EventRecorder: Sendable {
    private let events = OSAllocatedUnfairLock<[String]>(initialState: [])

    func record(_ event: String) {
        events.withLock { $0.append(event) }
    }

    func snapshot() -> [String] {
        events.withLock { $0 }
    }
}

private final class MockImageRenderer: ImageRendering, Sendable {
    private let payloadSizes: [Int]
    private let callIndex = OSAllocatedUnfairLock<Int>(initialState: 0)
    private let timestampTexts = OSAllocatedUnfairLock<[String?]>(initialState: [])
    private let eventLog: EventRecorder

    var recordedTimestampTexts: [String?] {
        timestampTexts.withLock { $0 }
    }

    init(payloadSizes: [Int], eventLog: EventRecorder) {
        self.payloadSizes = payloadSizes
        self.eventLog = eventLog
    }

    func renderJPEG(
        frame: CapturedFrame,
        timestampText: String?,
        quality: Double,
        maxBytes: Int?
    ) async throws -> Data {
        let idx = callIndex.withLock { current -> Int in
            let value = current
            current += 1
            return value
        }
        timestampTexts.withLock { $0.append(timestampText) }
        eventLog.record("renderJPEG:\(idx)")
        let size = idx < payloadSizes.count ? payloadSizes[idx] : 1024
        return Data(repeating: 0xFF, count: size)
    }
}

private final class MockVideoEngine: VideoEngineProtocol, Sendable {
    private let outputByteCount: Int
    private let eventLog: EventRecorder
    private let recordedBudget = OSAllocatedUnfairLock<Int64?>(initialState: nil)

    var lastReceivedVideoBudgetBytes: Int64? {
        recordedBudget.withLock { $0 }
    }

    init(outputByteCount: Int, eventLog: EventRecorder) {
        self.outputByteCount = outputByteCount
        self.eventLog = eventLog
    }

    func importClip(url: URL, sessionDirectory: URL) async throws -> VideoClip {
        VideoClip(
            originalURL: url,
            playbackURL: url,
            durationSeconds: 10,
            fps: 30,
            naturalWidth: 1920,
            naturalHeight: 1080
        )
    }

    func exportMergedVideo(
        clips: [VideoClip],
        options: ExportOptions,
        videoBudgetBytes: Int64?,
        outputURL: URL,
        onProgress: (@Sendable (FFmpegProgress) -> Void)?
    ) async throws -> URL {
        eventLog.record("exportMergedVideo")
        recordedBudget.withLock { $0 = videoBudgetBytes }
        onProgress?(FFmpegProgress(outTimeSeconds: 5, fractionCompleted: 0.5))
        let payload = Data(repeating: 0x00, count: outputByteCount)
        try payload.write(to: outputURL, options: .atomic)
        onProgress?(FFmpegProgress(outTimeSeconds: 10, fractionCompleted: 1.0))
        return outputURL
    }
}

private final class MockReportPortalAdapter: ReportPortalAdapter, Sendable {
    let portalID: String = "kaohsiung-kcg"
    let displayName: String = "高雄市政府警察局交通違規檢舉系統"
    let entryURL: URL = URL(string: "https://kpd.kcg.gov.tw/traffic")!
    let maxFileCount: Int? = 5
    let maxTotalSizeMB: Double
    let districts: [String] = ["三民區", "左營區"]
    let precinctAreas: [String] = ["三民一分局", "三民二分局", "左營分局"]
    let violationCategories: [ViolationCategoryOption] = [
        ViolationCategoryOption(code: "153", title: "未依規定使用燈光")
    ]

    private let issuesToReturn: [PortalValidationIssue]
    private let validationState = OSAllocatedUnfairLock<(Int?, Int64?)>(initialState: (nil, nil))

    var lastValidatedFileCount: Int? {
        validationState.withLock { $0.0 }
    }

    var lastValidatedTotalBytes: Int64? {
        validationState.withLock { $0.1 }
    }

    init(maxTotalSizeMB: Double, issuesToReturn: [PortalValidationIssue] = []) {
        self.maxTotalSizeMB = maxTotalSizeMB
        self.issuesToReturn = issuesToReturn
    }

    func validate(
        caseData: ViolationCase,
        fileCount: Int,
        totalBytes: Int64
    ) -> [PortalValidationIssue] {
        validationState.withLock { $0 = (fileCount, totalBytes) }
        return issuesToReturn
    }

    func autoAcceptStatementScript() -> PortalScriptPayload {
        PortalScriptPayload(script: "")
    }

    func autoFillFormScript(
        profile: ReporterProfile,
        idNumber: String?,
        caseData: ViolationCase
    ) -> PortalScriptPayload {
        PortalScriptPayload(script: "")
    }
}
