import CoreLocation
import DashCutCore
import MapKit
import SwiftUI

/// Right-hand Inspector panel for editing a `ViolationCase`, configuring `ExportOptions`,
/// picking a location on the map, and triggering export / portal submission.
@MainActor
public struct CaseInspectorView: View {
    @Binding public var violationCase: ViolationCase
    @Binding public var exportOptions: ExportOptions
    public let portal: any ReportPortalAdapter
    public let availablePortals: [any ReportPortalAdapter]
    public let locationPresets: [LocationPreset]
    public let violationPresets: [ViolationPreset]
    public let recentAddresses: [String]
    @Binding public var lastMapCoordinate: GeoCoordinate?
    public let isExporting: Bool
    public let exportProgress: Double
    public let lastExportResult: ExportResult?
    public let onSelectPortal: @MainActor (String) -> Void
    public let onAutoResolveAddress: @MainActor () -> Void
    public let onExport: @MainActor () -> Void
    public let onCopySummary: @MainActor () -> Void
    public let onRevealInFinder: @MainActor () -> Void
    public let onProceedToSubmit: @MainActor () -> Void

    @State private var isShowingMapPicker: Bool = false

    public init(
        violationCase: Binding<ViolationCase>,
        exportOptions: Binding<ExportOptions>,
        portal: any ReportPortalAdapter,
        availablePortals: [any ReportPortalAdapter],
        locationPresets: [LocationPreset],
        violationPresets: [ViolationPreset],
        recentAddresses: [String],
        lastMapCoordinate: Binding<GeoCoordinate?>,
        isExporting: Bool,
        exportProgress: Double,
        lastExportResult: ExportResult?,
        onSelectPortal: @escaping @MainActor (String) -> Void,
        onAutoResolveAddress: @escaping @MainActor () -> Void,
        onExport: @escaping @MainActor () -> Void,
        onCopySummary: @escaping @MainActor () -> Void,
        onRevealInFinder: @escaping @MainActor () -> Void,
        onProceedToSubmit: @escaping @MainActor () -> Void
    ) {
        self._violationCase = violationCase
        self._exportOptions = exportOptions
        self.portal = portal
        self.availablePortals = availablePortals
        self.locationPresets = locationPresets
        self.violationPresets = violationPresets
        self.recentAddresses = recentAddresses
        self._lastMapCoordinate = lastMapCoordinate
        self.isExporting = isExporting
        self.exportProgress = exportProgress
        self.lastExportResult = lastExportResult
        self.onSelectPortal = onSelectPortal
        self.onAutoResolveAddress = onAutoResolveAddress
        self.onExport = onExport
        self.onCopySummary = onCopySummary
        self.onRevealInFinder = onRevealInFinder
        self.onProceedToSubmit = onProceedToSubmit
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                portalSection
                vehicleSection
                dateAndDeadlineSection
                locationSection
                violationSection
                exportSection
            }
            .padding(12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: $isShowingMapPicker) {
            MapPinPickerView(
                lastCoordinate: $lastMapCoordinate,
                initialCoordinate: violationCase.resolvedCoordinate
            ) { resolved in
                applyResolvedLocation(resolved)
            }
        }
    }

    // MARK: - 1. 檢舉縣市

    private var portalSection: some View {
        let portals = availablePortals.isEmpty ? [portal] : availablePortals
        let portalSelection = Binding<String>(
            get: {
                let current = violationCase.portalID
                if portals.contains(where: { $0.portalID == current }) {
                    return current
                }
                return portal.portalID
            },
            set: { newID in
                violationCase.portalID = newID
                onSelectPortal(newID)
            }
        )

        return InspectorSectionCard(title: "檢舉縣市", systemImage: "building.columns") {
            VStack(alignment: .leading, spacing: 6) {
                Picker("檢舉平台", selection: portalSelection) {
                    ForEach(portals, id: \.portalID) { item in
                        Text(item.displayName).tag(item.portalID)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)

                HStack(spacing: 8) {
                    Label(
                        "總容量上限 \(Int(portal.maxTotalSizeMB)) MB",
                        systemImage: "externaldrive"
                    )
                    if let maxFiles = portal.maxFileCount {
                        Text("• 最多 \(maxFiles) 檔")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 2. 違規車輛

    private var vehicleSection: some View {
        let plateBinding = Binding<String>(
            get: { violationCase.licensePlate },
            set: { newValue in
                violationCase.licensePlate = newValue.uppercased()
            }
        )

        return InspectorSectionCard(title: "違規車輛", systemImage: "car.fill") {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("車牌號碼")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("例：ABC-1234", text: plateBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced).weight(.medium))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("車種")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("車種", selection: $violationCase.vehicleType) {
                        ForEach(VehicleType.allCases) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - 3. 違規時間與 7 日期限倒數

    private var dateAndDeadlineSection: some View {
        let dateBinding = Binding<Date>(
            get: { violationCase.violationDate },
            set: { newDate in
                violationCase.violationDate = newDate
                violationCase.isDateManuallyEdited = true
            }
        )
        let deadlineStatus = CaseNaming.deadlineStatus(violationDate: violationCase.violationDate)

        return InspectorSectionCard(title: "違規時間與 7 日期限", systemImage: "calendar.badge.clock") {
            VStack(alignment: .leading, spacing: 8) {
                DatePicker(
                    "違規日期時間",
                    selection: dateBinding,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
                .datePickerStyle(.field)

                deadlineBadge(for: deadlineStatus)
            }
        }
    }

    private func deadlineBadge(for status: DeadlineStatus) -> some View {
        let icon: String
        let text: String
        let tint: Color

        switch status {
        case .safe(let daysLeft):
            icon = "checkmark.shield.fill"
            text = "期限安全：尚餘 \(daysLeft) 天（7 日法定檢舉期間內）"
            tint = .green
        case .urgent(let daysLeft):
            icon = "exclamationmark.triangle.fill"
            if daysLeft == 0 {
                text = "今日截止！請務必於今日完成送出"
                tint = Color(red: 0.92, green: 0.35, blue: 0.12)
            } else {
                text = "即將截止：僅剩 \(daysLeft) 天"
                tint = .orange
            }
        case .expired(let daysOver):
            icon = "xmark.octagon.fill"
            text = "已逾期 \(daysOver) 天（超過 7 日法定舉發期限）"
            tint = .red
        }

        return HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
            Text(text)
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(tint.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - 4. 違規地點

    private var locationSection: some View {
        let districts = portal.districts
        let precinctAreas = portal.precinctAreas

        let districtBinding = Binding<String>(
            get: {
                if violationCase.district.isEmpty || districts.contains(violationCase.district) {
                    return violationCase.district
                }
                return ""
            },
            set: { newDistrict in
                violationCase.district = newDistrict
                if newDistrict.isEmpty {
                    violationCase.isNearSanminBoundary = false
                } else if newDistrict != "三民區", precinctAreas.contains(newDistrict) {
                    violationCase.precinctArea = newDistrict
                    violationCase.isNearSanminBoundary = false
                }
            }
        )

        let precinctBinding = Binding<String>(
            get: {
                if violationCase.precinctArea.isEmpty || precinctAreas.contains(violationCase.precinctArea) {
                    return violationCase.precinctArea
                }
                return ""
            },
            set: { newPrecinct in
                violationCase.precinctArea = newPrecinct
            }
        )

        return InspectorSectionCard(title: "違規地點", systemImage: "mappin.and.ellipse") {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    isShowingMapPicker = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 18, weight: .semibold))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("地圖放針選點")
                                .font(.subheadline.weight(.semibold))
                            Text("點選地圖自動帶出行政區、分局與地址")
                                .font(.caption2)
                                .opacity(0.88)
                        }
                        Spacer(minLength: 4)
                        Text("⌘M")
                            .font(.caption2.monospaced().weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut("m", modifiers: .command)
                .help("開啟地圖選點視窗，點擊地圖自動帶入行政區、分局與門牌 (⌘M)")

                if !locationPresets.isEmpty || !recentAddresses.isEmpty {
                    HStack(spacing: 8) {
                        if !locationPresets.isEmpty {
                            Menu {
                                ForEach(locationPresets) { preset in
                                    Button(preset.label) {
                                        violationCase.district = preset.district
                                        violationCase.precinctArea = preset.precinctArea.isEmpty
                                            ? preset.district
                                            : preset.precinctArea
                                        violationCase.address = preset.address
                                        violationCase.isNearSanminBoundary = false
                                    }
                                }
                            } label: {
                                Label("常用地點", systemImage: "star")
                                    .font(.caption)
                            }
                            .menuStyle(.borderedButton)
                            .controlSize(.small)
                        }

                        if !recentAddresses.isEmpty {
                            Menu {
                                ForEach(recentAddresses, id: \.self) { addr in
                                    Button(addr) {
                                        violationCase.address = addr
                                        onAutoResolveAddress()
                                    }
                                }
                            } label: {
                                Label("最近地點", systemImage: "clock.arrow.circlepath")
                                    .font(.caption)
                            }
                            .menuStyle(.borderedButton)
                            .controlSize(.small)
                        }
                    }
                }

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("行政區")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("行政區", selection: districtBinding) {
                            Text("請選擇").tag("")
                            ForEach(districts, id: \.self) { district in
                                Text(district).tag(district)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("違規行政區／分局")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("違規行政區", selection: precinctBinding) {
                            Text("請選擇").tag("")
                            ForEach(precinctAreas, id: \.self) { area in
                                Text(area).tag(area)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: .infinity)
                    }
                }

                if violationCase.isNearSanminBoundary {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.caption)
                        Text("此地點鄰近三民一／三民二分局交界（民族一路），請確認轄區分局。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("詳細地址或路口")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextField("例：民族一路208號前", text: $violationCase.address)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit {
                            onAutoResolveAddress()
                        }

                    HStack(spacing: 6) {
                        Button("改為路口") {
                            violationCase.address = LocationResolver.convertToIntersectionDraft(
                                from: violationCase.address
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(violationCase.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("將門牌地址轉換為路口草稿格式")

                        Spacer()

                        Button {
                            onAutoResolveAddress()
                        } label: {
                            Label("解析", systemImage: "location.magnifyingglass")
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .disabled(violationCase.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("依輸入地址自動解析行政區、分局與座標")
                    }
                }

                if let coordinate = violationCase.resolvedCoordinate {
                    readOnlyMiniMap(coordinate: coordinate)
                }
            }
        }
    }

    private func readOnlyMiniMap(coordinate: GeoCoordinate) -> some View {
        let clCoord = CLLocationCoordinate2D(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        let region = MKCoordinateRegion(
            center: clCoord,
            span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004)
        )

        return ZStack(alignment: .bottomTrailing) {
            Map(position: .constant(.region(region)), interactionModes: []) {
                Marker(
                    violationCase.address.isEmpty ? "違規地點" : violationCase.address,
                    coordinate: clCoord
                )
                .tint(.red)
            }
            .mapStyle(.standard)
            .frame(height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                isShowingMapPicker = true
            }

            Text(String(format: "%.5f, %.5f", coordinate.latitude, coordinate.longitude))
                .font(.caption2.monospacedDigit())
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 4))
                .padding(6)
        }
    }

    private func applyResolvedLocation(_ resolved: ResolvedLocation) {
        if let district = resolved.district, !district.isEmpty {
            violationCase.district = district
        }
        if let precinct = resolved.precinctArea, !precinct.isEmpty {
            violationCase.precinctArea = precinct
        }
        if let matchedAddress = resolved.matchedAddress, !matchedAddress.isEmpty {
            violationCase.address = matchedAddress
        }
        violationCase.resolvedCoordinate = resolved.coordinate
        violationCase.isNearSanminBoundary = resolved.isNearSanminBoundary
        if let coord = resolved.coordinate {
            lastMapCoordinate = coord
        }
    }

    // MARK: - 5. 違規事實

    private var violationSection: some View {
        let categories = portal.violationCategories
        let pinnedPresets = violationPresets.filter(\.isPinned)
        let categoryBinding = Binding<String>(
            get: {
                if violationCase.violationCategoryCode.isEmpty
                    || categories.contains(where: { $0.code == violationCase.violationCategoryCode }) {
                    return violationCase.violationCategoryCode
                }
                return ""
            },
            set: { newCode in
                violationCase.violationCategoryCode = newCode
            }
        )

        return InspectorSectionCard(title: "違規事實", systemImage: "exclamationmark.bubble") {
            VStack(alignment: .leading, spacing: 8) {
                if !pinnedPresets.isEmpty {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 112), spacing: 6)],
                        alignment: .leading,
                        spacing: 6
                    ) {
                        ForEach(pinnedPresets) { preset in
                            let isActive = isViolationPresetActive(preset)
                            Button {
                                applyViolationPreset(preset)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: isActive ? "bolt.fill" : "pin.fill")
                                        .font(.caption2)
                                    Text(preset.label)
                                        .font(.caption.weight(isActive ? .semibold : .medium))
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                                .background(
                                    isActive
                                        ? Color.accentColor.opacity(0.16)
                                        : Color(nsColor: .quaternaryLabelColor).opacity(0.25),
                                    in: Capsule()
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            isActive
                                                ? Color.accentColor.opacity(0.55)
                                                : Color(nsColor: .separatorColor).opacity(0.6),
                                            lineWidth: 1
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                            .help("一鍵套用「\(preset.label)」（\(preset.group.rawValue)）")
                        }
                    }
                }

                if !violationPresets.isEmpty {
                    Menu {
                        ForEach(ViolationPresetGroup.allCases) { group in
                            let groupPresets = violationPresets.filter { $0.group == group }
                            if !groupPresets.isEmpty {
                                Section(group.rawValue) {
                                    ForEach(groupPresets) { preset in
                                        Button {
                                            applyViolationPreset(preset)
                                        } label: {
                                            if preset.isPinned {
                                                Label(preset.label, systemImage: "pin.fill")
                                            } else {
                                                Text(preset.label)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } label: {
                        Label("套用常用違規範本", systemImage: "bolt.fill")
                            .font(.caption)
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("違規類別（18 類）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("違規類別", selection: categoryBinding) {
                        Text("請選擇違規類別").tag("")
                        ForEach(categories) { category in
                            Text(category.title).tag(category.code)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("細項關鍵字")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("例：紅燈右轉、未依規定使用方向燈", text: $violationCase.violationSubItem)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("內容備註")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $violationCase.notes)
                            .font(.callout)
                            .frame(minHeight: 60, maxHeight: 92)
                            .padding(4)
                            .background(Color(nsColor: .textBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                            )

                        if violationCase.notes.isEmpty {
                            Text("選填：補充說明違規經過或車道位置…")
                                .font(.callout)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 8)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
    }

    private func applyViolationPreset(_ preset: ViolationPreset) {
        violationCase.violationCategoryCode = preset.categoryCode
        violationCase.violationSubItem = preset.subItemKeyword
        if !preset.defaultNotes.isEmpty {
            violationCase.notes = preset.defaultNotes
        }
    }

    private func isViolationPresetActive(_ preset: ViolationPreset) -> Bool {
        !preset.categoryCode.isEmpty
            && violationCase.violationCategoryCode == preset.categoryCode
            && violationCase.violationSubItem == preset.subItemKeyword
    }

    // MARK: - 6. 匯出設定與執行

    private var exportSection: some View {
        let maxSizeBinding = Binding<MaxTotalSizeChoice>(
            get: { MaxTotalSizeChoice.from(megabytes: exportOptions.maxTotalSizeMB) },
            set: { choice in exportOptions.maxTotalSizeMB = choice.megabytes }
        )

        return InspectorSectionCard(title: "匯出設定與執行", systemImage: "square.and.arrow.up") {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("影片編碼")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("影片編碼", selection: $exportOptions.codec) {
                        Text("H.264（預設）").tag(VideoCodecOption.h264)
                        Text("H.265").tag(VideoCodecOption.h265)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if exportOptions.codec == .h265 {
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(.orange)
                                .font(.caption)
                            Text("H.265 檔案較小，但部分檢舉平台或舊版播放器可能不相容，建議優先使用 H.264。")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("總容量上限")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("總容量上限", selection: maxSizeBinding) {
                        ForEach(MaxTotalSizeChoice.allCases) { choice in
                            Text(choice.displayTitle).tag(choice)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }

                Toggle("一鍵靜音（移除車內音訊）", isOn: $exportOptions.muteAudio)
                    .font(.callout)

                Toggle("保留未標註原圖", isOn: $exportOptions.keepOriginals)
                    .font(.callout)

                if isExporting {
                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: min(max(exportProgress, 0), 1), total: 1.0)
                        HStack {
                            Text("正在匯出案件檔案…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(min(max(exportProgress, 0), 1) * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Button {
                    onExport()
                } label: {
                    HStack {
                        if isExporting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "tray.and.arrow.down.fill")
                        }
                        Text(isExporting ? "匯出中…" : "匯出案件檔案")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isExporting)
                .keyboardShortcut("e", modifiers: .command)
                .help("匯出案件檔案 (⌘E)")

                if let result = lastExportResult {
                    exportResultPanel(result)
                }
            }
        }
    }

    private func exportResultPanel(_ result: ExportResult) -> some View {
        let sizeText = ByteCountFormatter.string(
            fromByteCount: result.totalBytes,
            countStyle: .file
        )
        let fileCount = (result.videoURL != nil ? 1 : 0) + result.imageURLs.count

        return VStack(alignment: .leading, spacing: 8) {
            Divider()

            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("匯出完成：共 \(fileCount) 檔（\(sizeText)）")
                    .font(.caption.weight(.semibold))
            }

            if !result.warnings.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(result.warnings, id: \.self) { warning in
                        Text("• \(warning)")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    onCopySummary()
                } label: {
                    Label("一鍵複製摘要", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .help("一鍵複製檢舉摘要 (⇧⌘C)")

                Button {
                    onRevealInFinder()
                } label: {
                    Label("在 Finder 顯示", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("在 Finder 中開啟匯出的案件資料夾")
            }

            Button {
                onProceedToSubmit()
            } label: {
                Text("前往送出檢舉 →")
                    .fontWeight(.bold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.large)
            .help("切換至檢舉平台並準備自動填表")
        }
    }
}

// MARK: - Private Helpers

private enum MaxTotalSizeChoice: String, CaseIterable, Identifiable, Hashable {
    case mb60
    case mb30
    case mb20
    case unlimited

    var id: String { rawValue }

    var megabytes: Double? {
        switch self {
        case .mb60: return 60.0
        case .mb30: return 30.0
        case .mb20: return 20.0
        case .unlimited: return nil
        }
    }

    var displayTitle: String {
        switch self {
        case .mb60: return "60 MB（高雄上限）"
        case .mb30: return "30 MB"
        case .mb20: return "20 MB"
        case .unlimited: return "不限"
        }
    }

    static func from(megabytes: Double?) -> MaxTotalSizeChoice {
        guard let megabytes else { return .unlimited }
        if abs(megabytes - 60.0) < 0.5 { return .mb60 }
        if abs(megabytes - 30.0) < 0.5 { return .mb30 }
        if abs(megabytes - 20.0) < 0.5 { return .mb20 }
        return .mb60
    }
}

@MainActor
private struct InspectorSectionCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
        )
    }
}
