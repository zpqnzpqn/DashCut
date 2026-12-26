import Foundation
import XCTest
@testable import DashCutCore

final class FoundationContractsTests: XCTestCase {

    // MARK: - Codable Round-Trip Tests

    func testVideoClipCodableRoundTrip() throws {
        let clip = VideoClip(
            id: UUID(),
            originalURL: URL(fileURLWithPath: "/tmp/dashcam_001.ts"),
            playbackURL: URL(fileURLWithPath: "/tmp/session/dashcam_001.mp4"),
            durationSeconds: 60.5,
            fps: 29.97,
            naturalWidth: 1920,
            naturalHeight: 1080,
            detectedStartDate: Date(timeIntervalSince1970: 1_770_000_000),
            hasAudio: true,
            videoCodec: "h264",
            audioCodec: "aac"
        )

        let decoded = try roundTrip(clip)
        XCTAssertEqual(decoded, clip)
    }

    func testImageAnnotationsAndCapturedFrameCodableRoundTrip() throws {
        let callout = MagnifierCallout(
            sourceRect: NormalizedRect(x: 0.4, y: 0.5, width: 0.12, height: 0.06),
            targetRect: NormalizedRect(x: 0.65, y: 0.1, width: 0.3, height: 0.18),
            shape: .roundedRect,
            borderColor: .yellow,
            lineWidth: 4.0,
            sharpenEnabled: true,
            sharpenIntensity: 0.75
        )
        let shape = ShapeAnnotation(
            kind: .arrow,
            startPoint: NormalizedPoint(x: 0.2, y: 0.2),
            endPoint: NormalizedPoint(x: 0.42, y: 0.51),
            color: .cyan,
            lineWidth: 3.5
        )
        let mosaic = MosaicRect(
            rect: NormalizedRect(x: 0.05, y: 0.8, width: 0.2, height: 0.1),
            blockScale: 20.0
        )
        let editState = ImageEditState(
            cropRect: NormalizedRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9),
            callouts: [callout],
            shapes: [shape],
            mosaics: [mosaic],
            showTimestampWatermark: true
        )
        let frame = CapturedFrame(
            timestampSeconds: 12.34,
            sourceClipID: UUID(),
            capturedDate: Date(timeIntervalSince1970: 1_770_000_012),
            imageURL: URL(fileURLWithPath: "/tmp/frame_001.png"),
            pixelWidth: 1920,
            pixelHeight: 1080,
            edits: editState
        )

        let decoded = try roundTrip(frame)
        XCTAssertEqual(decoded, frame)
        XCTAssertTrue(decoded.edits.hasEdits)
        XCTAssertFalse(ImageEditState.empty.hasEdits)
    }

    func testNormalizedGeometryClamping() {
        let point = NormalizedPoint(x: -0.5, y: 1.8).clamped()
        XCTAssertEqual(point, NormalizedPoint(x: 0, y: 1))

        let rect = NormalizedRect(x: -0.2, y: 0.9, width: 0.5, height: 0.4).clamped(minSize: 0.05)
        XCTAssertEqual(rect.x, 0, accuracy: 1e-9)
        XCTAssertEqual(rect.y, 0.9, accuracy: 1e-9)
        XCTAssertEqual(rect.width, 0.5, accuracy: 1e-9)
        XCTAssertEqual(rect.height, 0.1, accuracy: 1e-9)
    }

    func testViolationCaseAndEnumsCodableRoundTrip() throws {
        XCTAssertEqual(VehicleType.allCases.count, 6)
        XCTAssertEqual(VehicleType.allCases.map(\.radioIndex), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(VehicleType.car.rawValue, "汽車")
        XCTAssertEqual(VehicleType.trailer.rawValue, "拖車")
        XCTAssertEqual(VehicleType.heavyMotorcycle.rawValue, "重機")
        XCTAssertEqual(VehicleType.lightMotorcycle.rawValue, "輕機")
        XCTAssertEqual(VehicleType.powerMachinery.rawValue, "動力機械")
        XCTAssertEqual(VehicleType.tempPlate.rawValue, "臨時車牌")

        let violationCase = ViolationCase(
            licensePlate: "ABC-1234",
            vehicleType: .heavyMotorcycle,
            violationDate: Date(timeIntervalSince1970: 1_770_000_000),
            isDateManuallyEdited: true,
            portalID: "kaohsiung-kcg",
            district: "三民區",
            precinctArea: "三民二分局",
            address: "高雄市三民區建工路415號",
            violationCategoryCode: "153",
            violationSubItem: "未依規定使用燈光",
            notes: "變換車道未打方向燈",
            resolvedCoordinate: GeoCoordinate(latitude: 22.6512, longitude: 120.3289),
            isNearSanminBoundary: true
        )

        let decodedCase = try roundTrip(violationCase)
        XCTAssertEqual(decodedCase, violationCase)

        let statuses: [DeadlineStatus] = [.safe(daysLeft: 5), .urgent(daysLeft: 1), .expired(daysOver: 2)]
        XCTAssertEqual(try roundTrip(statuses), statuses)
    }

    func testDeadlineStatusEvaluation() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!

        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 12))!
        let safeDate = calendar.date(byAdding: .day, value: -2, to: now)!
        let urgentDate = calendar.date(byAdding: .day, value: -6, to: now)!
        let expiredDate = calendar.date(byAdding: .day, value: -9, to: now)!

        XCTAssertEqual(DeadlineStatus.evaluate(violationDate: safeDate, now: now, calendar: calendar), .safe(daysLeft: 5))
        XCTAssertEqual(DeadlineStatus.evaluate(violationDate: urgentDate, now: now, calendar: calendar), .urgent(daysLeft: 1))
        XCTAssertEqual(DeadlineStatus.evaluate(violationDate: expiredDate, now: now, calendar: calendar), .expired(daysOver: 2))
    }

    func testReporterProfilePresetsAndExportCodableRoundTrip() throws {
        let profile = ReporterProfile(
            name: "王小明",
            nationality: .domestic,
            gender: .male,
            address: "高雄市左營區博愛二路100號",
            email: "reporter@example.com",
            phone: "0912345678"
        )
        XCTAssertEqual(try roundTrip(profile), profile)

        let locationPreset = LocationPreset(
            label: "公司路口",
            district: "左營區",
            precinctArea: "左營分局",
            address: "高雄市左營區博愛二路與裕誠路口"
        )
        XCTAssertEqual(try roundTrip(locationPreset), locationPreset)

        let violationPreset = ViolationPreset(
            label: "未依規定使用方向燈",
            categoryCode: "153",
            subItemKeyword: "未依規定使用燈光",
            defaultNotes: "未打方向燈"
        )
        XCTAssertEqual(try roundTrip(violationPreset), violationPreset)

        let submission = SubmissionRecord(
            createdAt: Date(timeIntervalSince1970: 1_770_000_500),
            violationDate: Date(timeIntervalSince1970: 1_770_000_000),
            licensePlate: "XYZ-9876",
            district: "左營區",
            address: "高雄市左營區博愛二路100號",
            exportFolderPath: "/tmp/DashCutExports/20260202_XYZ-9876",
            status: .submitted
        )
        XCTAssertEqual(try roundTrip(submission), submission)

        let options = ExportOptions(
            codec: .h265,
            maxTotalSizeMB: 55.0,
            muteAudio: false,
            jpegQuality: 0.88,
            maxImageSizeMB: 3.0,
            keepOriginals: true,
            trimStartSeconds: 1.5,
            trimEndSeconds: 18.0
        )
        XCTAssertEqual(try roundTrip(options), options)

        let result = ExportResult(
            caseFolderURL: URL(fileURLWithPath: "/tmp/case"),
            videoURL: URL(fileURLWithPath: "/tmp/case/evidence.mp4"),
            imageURLs: [URL(fileURLWithPath: "/tmp/case/frame_01.jpg")],
            originalImageURLs: [URL(fileURLWithPath: "/tmp/case/originals/frame_01.png")],
            infoFileURL: URL(fileURLWithPath: "/tmp/case/case_info.txt"),
            totalBytes: 12_345_678,
            warnings: ["接近檔案大小上限"]
        )
        XCTAssertEqual(try roundTrip(result), result)
    }

    func testServiceProtocolDTOsCodableRoundTrip() throws {
        let probe = VideoProbeInfo(
            durationSeconds: 30.0,
            fps: 30.0,
            width: 1920,
            height: 1080,
            hasAudio: true,
            videoCodec: "h264",
            audioCodec: "aac"
        )
        XCTAssertEqual(try roundTrip(probe), probe)

        let resolved = ResolvedLocation(
            district: "三民區",
            precinctArea: "三民一分局",
            coordinate: GeoCoordinate(latitude: 22.64, longitude: 120.31),
            isNearSanminBoundary: true,
            matchedAddress: "高雄市三民區十全一路"
        )
        XCTAssertEqual(try roundTrip(resolved), resolved)

        let category = ViolationCategoryOption(code: "153", title: "未依規定使用方向燈")
        XCTAssertEqual(try roundTrip(category), category)
        XCTAssertEqual(category.id, "153")

        let payload = PortalScriptPayload(script: "return true;", arguments: ["plate": "ABC-1234"])
        XCTAssertEqual(try roundTrip(payload), payload)

        let issue = PortalValidationIssue(message: "缺少車牌號碼", isBlocking: true)
        XCTAssertEqual(try roundTrip(issue), issue)
    }

    // MARK: - AnnotationHistory Undo / Redo Tests

    func testAnnotationHistoryUndoRedo() {
        var history = AnnotationHistory()
        XCTAssertFalse(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.current, .empty)

        var state1 = ImageEditState.empty
        state1.showTimestampWatermark = true
        history.push(state1)

        var state2 = state1
        state2.mosaics.append(MosaicRect(rect: NormalizedRect(x: 0.1, y: 0.1, width: 0.2, height: 0.1)))
        history.push(state2)

        // Pushing identical state is a no-op
        history.push(state2)

        XCTAssertTrue(history.canUndo)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.current, state2)

        XCTAssertEqual(history.undo(), state1)
        XCTAssertTrue(history.canUndo)
        XCTAssertTrue(history.canRedo)

        XCTAssertEqual(history.undo(), .empty)
        XCTAssertFalse(history.canUndo)
        XCTAssertTrue(history.canRedo)
        XCTAssertNil(history.undo())

        XCTAssertEqual(history.redo(), state1)
        XCTAssertEqual(history.current, state1)

        // Pushing a new branch clears redo stack
        var state3 = state1
        state3.cropRect = NormalizedRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        history.push(state3)
        XCTAssertFalse(history.canRedo)
        XCTAssertEqual(history.current, state3)
    }

    // MARK: - AppSettings Persistence Tests

    @MainActor
    func testAppSettingsPersistenceWithIsolatedUserDefaults() throws {
        let suiteName = "com.zpqnzpqn.DashCutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.ffmpegPath, "/opt/homebrew/bin/ffmpeg")
        XCTAssertEqual(settings.defaultPortalID, "kaohsiung-kcg")
        XCTAssertEqual(settings.defaultCodec, .h264)
        XCTAssertEqual(settings.defaultMaxTotalSizeMB, 60.0, accuracy: 1e-9)
        XCTAssertTrue(settings.defaultMuteAudio)
        XCTAssertEqual(settings.defaultJPEGQuality, 0.92, accuracy: 1e-9)
        XCTAssertFalse(settings.defaultKeepOriginals)
        XCTAssertEqual(settings.violationPresets.count, 10)
        XCTAssertEqual(
            Set(settings.violationPresets.map(\.categoryCode)),
            ["149", "153", "154", "155", "156", "158", "161", "165"]
        )
        XCTAssertEqual(settings.violationPresets.filter(\.isPinned).count, 5)

        let customExportDir = URL(fileURLWithPath: "/tmp/CustomDashCutExports", isDirectory: true)
        settings.outputRootDirectory = customExportDir
        settings.ffmpegPath = "/usr/local/bin/ffmpeg"
        settings.defaultCodec = .h265
        settings.defaultMaxTotalSizeMB = 45.0
        settings.defaultMuteAudio = false
        settings.defaultJPEGQuality = 0.85
        settings.defaultKeepOriginals = true
        settings.reporterProfile = ReporterProfile(
            name: "陳小華",
            nationality: .domestic,
            gender: .female,
            address: "高雄市鼓山區美術東二路",
            email: "chen@example.com",
            phone: "0987654321"
        )
        settings.addRecentAddress("高雄市三民區建工路415號")
        settings.addRecentAddress("高雄市左營區博愛二路100號")
        settings.recordSubmission(
            SubmissionRecord(
                violationDate: Date(timeIntervalSince1970: 1_770_000_000),
                licensePlate: "AAA-1111",
                district: "三民區",
                address: "高雄市三民區建工路415號",
                exportFolderPath: "/tmp/CustomDashCutExports/case1",
                status: .exported
            )
        )

        // Reload in a new AppSettings instance backed by the same suite
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.outputRootDirectory.path, customExportDir.path)
        XCTAssertEqual(reloaded.ffmpegPath, "/usr/local/bin/ffmpeg")
        XCTAssertEqual(reloaded.defaultCodec, .h265)
        XCTAssertEqual(reloaded.defaultMaxTotalSizeMB, 45.0, accuracy: 1e-9)
        XCTAssertFalse(reloaded.defaultMuteAudio)
        XCTAssertEqual(reloaded.defaultJPEGQuality, 0.85, accuracy: 1e-9)
        XCTAssertTrue(reloaded.defaultKeepOriginals)
        XCTAssertEqual(reloaded.reporterProfile.name, "陳小華")
        XCTAssertEqual(reloaded.recentAddresses, ["高雄市左營區博愛二路100號", "高雄市三民區建工路415號"])
        XCTAssertEqual(reloaded.submissionHistory.count, 1)
        XCTAssertEqual(reloaded.submissionHistory.first?.licensePlate, "AAA-1111")
    }

    func testViolationPresetLegacyJSONBackwardCompatibility() throws {
        let legacyJSON = """
        {
            "id": "00000000-0000-0000-0000-000000000153",
            "label": "未依規定使用方向燈",
            "categoryCode": "153",
            "subItemKeyword": "未依規定使用燈光",
            "defaultNotes": "未打方向燈"
        }
        """
        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(ViolationPreset.self, from: data)

        XCTAssertEqual(decoded.id, UUID(uuidString: "00000000-0000-0000-0000-000000000153"))
        XCTAssertEqual(decoded.label, "未依規定使用方向燈")
        XCTAssertEqual(decoded.categoryCode, "153")
        XCTAssertEqual(decoded.subItemKeyword, "未依規定使用燈光")
        XCTAssertEqual(decoded.defaultNotes, "未打方向燈")
        XCTAssertEqual(decoded.group, .custom)
        XCTAssertFalse(decoded.isPinned)

        let modern = ViolationPreset(
            id: decoded.id,
            label: decoded.label,
            categoryCode: decoded.categoryCode,
            subItemKeyword: decoded.subItemKeyword,
            defaultNotes: decoded.defaultNotes,
            group: .lightsAndSignals,
            isPinned: true
        )
        XCTAssertEqual(try roundTrip(modern), modern)
    }

    @MainActor
    func testAppSettingsAutoUpgradesLegacyV1ViolationPresets() throws {
        let suiteName = "com.zpqnzpqn.DashCutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let legacyJSON = """
        [
            {"id":"00000000-0000-0000-0000-000000000153","label":"未依規定使用方向燈","categoryCode":"153","subItemKeyword":"未依規定使用燈光","defaultNotes":"old1"},
            {"id":"00000000-0000-0000-0000-000000000161","label":"闖紅燈","categoryCode":"161","subItemKeyword":"闖紅燈","defaultNotes":"old2"},
            {"id":"00000000-0000-0000-0000-000000000158","label":"轉彎變換車道違規","categoryCode":"158","subItemKeyword":"轉彎或變換車道","defaultNotes":"old3"},
            {"id":"00000000-0000-0000-0000-000000000164","label":"違規臨時停車","categoryCode":"164","subItemKeyword":"臨時停車","defaultNotes":"old4"},
            {"id":"00000000-0000-0000-0000-000000000165","label":"違規停車","categoryCode":"165","subItemKeyword":"違規停車","defaultNotes":"old5"}
        ]
        """
        defaults.set(try XCTUnwrap(legacyJSON.data(using: .utf8)), forKey: "dashcut.violationPresets")

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.violationPresets, AppSettings.defaultViolationPresets)
        XCTAssertEqual(settings.violationPresets.count, 10)

        // Verify the upgraded Top 10 presets were persisted back to UserDefaults.
        let persistedData = try XCTUnwrap(defaults.data(forKey: "dashcut.violationPresets"))
        let persistedPresets = try JSONDecoder().decode([ViolationPreset].self, from: persistedData)
        XCTAssertEqual(persistedPresets, AppSettings.defaultViolationPresets)
    }

    @MainActor
    func testMergeDefaultViolationPresetsPreservesCustomAndAddsMissingOnly() throws {
        let suiteName = "com.zpqnzpqn.DashCutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }

        let customPreset = ViolationPreset(
            label: "自訂高架橋違規",
            categoryCode: "158",
            subItemKeyword: "高架",
            defaultNotes: "使用者自訂備註",
            group: .custom,
            isPinned: true
        )
        let existingByID = ViolationPreset(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000153")!,
            label: "方向燈（已改名）",
            categoryCode: "153",
            subItemKeyword: "燈光",
            defaultNotes: "自訂修改過的方向燈預設",
            group: .lightsAndSignals,
            isPinned: true
        )
        let existingByLabel = ViolationPreset(
            id: UUID(),
            label: "闖紅燈",
            categoryCode: "161",
            subItemKeyword: "闖紅燈",
            defaultNotes: "自訂闖紅燈備註",
            group: .lightsAndSignals,
            isPinned: false
        )

        let settings = AppSettings(defaults: defaults)
        settings.violationPresets = [customPreset, existingByID, existingByLabel]

        let addedCount = settings.mergeDefaultViolationPresets()
        XCTAssertEqual(addedCount, 8)
        XCTAssertEqual(settings.violationPresets.count, 11)
        XCTAssertEqual(settings.violationPresets[0], customPreset)
        XCTAssertEqual(settings.violationPresets[1], existingByID)
        XCTAssertEqual(settings.violationPresets[2], existingByLabel)

        // Calling a second time should be a no-op.
        XCTAssertEqual(settings.mergeDefaultViolationPresets(), 0)
        XCTAssertEqual(settings.violationPresets.count, 11)
    }

    // MARK: - SyntheticVideoFactory Tests

    func testSyntheticVideoFactoryGeneratesMP4AndTS() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DashCutSyntheticTests-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let (mp4URL, tsURL) = try SyntheticVideoFactory.generateMP4AndTS(in: tempDir)

        XCTAssertTrue(FileManager.default.fileExists(atPath: mp4URL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tsURL.path))

        let mp4Size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: mp4URL.path)[.size] as? NSNumber).intValue
        let tsSize = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: tsURL.path)[.size] as? NSNumber).intValue

        XCTAssertGreaterThan(mp4Size, 1_000, "Generated MP4 should be non-empty")
        XCTAssertGreaterThan(tsSize, 1_000, "Generated TS should be non-empty")
    }

    // MARK: - Helpers

    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: data)
    }
}
