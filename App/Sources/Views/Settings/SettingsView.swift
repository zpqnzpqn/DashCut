import AppKit
import DashCutCore
import SwiftUI

/// Native macOS Settings window (`Cmd + ,`) for configuring general export defaults,
/// reporter profile (with Keychain-backed ID number), and location/violation presets.
@MainActor
public struct SettingsView: View {
    public static let reporterIDNumberKeychainKey = "reporter_id_number"

    private enum SettingsTab: Hashable {
        case general
        case reporter
        case presets
    }

    @Bindable private var settings: AppSettings
    private let secretStore: any SecretStoreProtocol
    private let idNumberKey: String

    @State private var selectedTab: SettingsTab = .general

    public init(
        settings: AppSettings,
        secretStore: any SecretStoreProtocol = KeychainService(),
        idNumberKey: String = SettingsView.reporterIDNumberKeychainKey
    ) {
        self.settings = settings
        self.secretStore = secretStore
        self.idNumberKey = idNumberKey
    }

    public var body: some View {
        TabView(selection: $selectedTab) {
            GeneralExportSettingsTab(settings: settings)
                .tabItem {
                    Label("一般與輸出", systemImage: "gearshape")
                }
                .tag(SettingsTab.general)

            ReporterProfileSettingsTab(
                settings: settings,
                secretStore: secretStore,
                idNumberKey: idNumberKey
            )
            .tabItem {
                Label("檢舉人個資", systemImage: "person.text.rectangle")
            }
            .tag(SettingsTab.reporter)

            PresetsSettingsTab(settings: settings)
                .tabItem {
                    Label("常用地點與違規範本", systemImage: "list.bullet.rectangle")
                }
                .tag(SettingsTab.presets)
        }
        .frame(width: 600, height: 460)
    }
}

// MARK: - Tab 1: 一般與輸出

@MainActor
private struct GeneralExportSettingsTab: View {
    @Bindable var settings: AppSettings

    @State private var ffmpegStatusMessage: String?

    private var trimmedFFmpegPath: String {
        settings.ffmpegPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isFFmpegExecutable: Bool {
        guard !trimmedFFmpegPath.isEmpty else { return false }
        return FileManager.default.isExecutableFile(atPath: trimmedFFmpegPath)
    }

    private var outputDirectoryPathBinding: Binding<String> {
        Binding(
            get: { settings.outputRootDirectory.path },
            set: { newValue in
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                let expanded = (trimmed as NSString).expandingTildeInPath
                settings.outputRootDirectory = URL(fileURLWithPath: expanded, isDirectory: true)
            }
        )
    }

    private var maxTotalSizeSelectionBinding: Binding<Double> {
        Binding(
            get: {
                let current = settings.defaultMaxTotalSizeMB
                if current <= 0 { return 0 }
                if current == 60 || current == 30 || current == 20 { return current }
                return 60
            },
            set: { newValue in
                settings.defaultMaxTotalSizeMB = newValue
            }
        )
    }

    var body: some View {
        Form {
            Section("路徑與外部工具") {
                LabeledContent("預設輸出資料夾") {
                    HStack(spacing: 8) {
                        TextField("輸出資料夾路徑", text: outputDirectoryPathBinding)
                            .textFieldStyle(.roundedBorder)
                        Button("選擇資料夾…") {
                            chooseOutputDirectory()
                        }
                        .help("選擇預設匯出案件的根目錄資料夾")
                    }
                }

                LabeledContent("FFmpeg 執行檔") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            TextField("/opt/homebrew/bin/ffmpeg", text: $settings.ffmpegPath)
                                .textFieldStyle(.roundedBorder)
                            Button("自動偵測") {
                                autoDetectFFmpeg()
                            }
                            .help("自動搜尋系統中已安裝的 FFmpeg 執行檔路徑")
                        }

                        HStack(spacing: 6) {
                            Image(systemName: isFFmpegExecutable ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(isFFmpegExecutable ? .green : .red)
                                .accessibilityHidden(true)
                            Text(isFFmpegExecutable ? "已找到可執行的 FFmpeg" : "找不到可執行的 FFmpeg 檔案")
                                .font(.caption)
                                .foregroundStyle(isFFmpegExecutable ? Color.secondary : Color.red)

                            if let ffmpegStatusMessage {
                                Text("· \(ffmpegStatusMessage)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Section("預設檢舉平台與輸出規格") {
                Picker("預設檢舉平台", selection: $settings.defaultPortalID) {
                    ForEach(PortalRegistry.allPortals, id: \.portalID) { portal in
                        Text(portal.displayName).tag(portal.portalID)
                    }
                }

                Picker("預設影片編碼", selection: $settings.defaultCodec) {
                    Text("H.264 相容模式 [預設]").tag(VideoCodecOption.h264)
                    Text("H.265 高壓縮模式").tag(VideoCodecOption.h265)
                }

                Picker("預設總檔案大小上限", selection: maxTotalSizeSelectionBinding) {
                    Text("60 MB").tag(60.0)
                    Text("30 MB").tag(30.0)
                    Text("20 MB").tag(20.0)
                    Text("不限").tag(0.0)
                }

                Toggle("預設移除影片音訊（靜音）", isOn: $settings.defaultMuteAudio)

                LabeledContent("JPEG 截圖品質") {
                    HStack(spacing: 10) {
                        Slider(value: $settings.defaultJPEGQuality, in: 0.5...1.0, step: 0.01)
                        Text("\(Int((settings.defaultJPEGQuality * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 42, alignment: .trailing)
                    }
                }

                Toggle("輸出時同時保留未標註原始截圖", isOn: $settings.defaultKeepOriginals)
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.ffmpegPath) { _, _ in
            ffmpegStatusMessage = nil
        }
    }

    private func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.outputRootDirectory
        panel.prompt = "選擇"
        panel.message = "選擇 DashCut 預設匯出資料夾"

        if panel.runModal() == .OK, let url = panel.url {
            settings.outputRootDirectory = url
        }
    }

    private func autoDetectFFmpeg() {
        let runner = FFmpegRunner(preferredFFmpegPath: nil)
        if let detected = runner.findFFmpegPath(preferred: nil) {
            settings.ffmpegPath = detected
            ffmpegStatusMessage = "自動偵測完成"
        } else {
            ffmpegStatusMessage = "未在常見路徑找到 FFmpeg"
        }
    }
}

// MARK: - Tab 2: 檢舉人個資

@MainActor
private struct ReporterProfileSettingsTab: View {
    private enum KeychainFeedback: Equatable {
        case none
        case saved
        case deleted
        case error(String)
    }

    @Bindable var settings: AppSettings
    let secretStore: any SecretStoreProtocol
    let idNumberKey: String

    @State private var idNumberInput: String = ""
    @State private var persistedIDNumber: String = ""
    @State private var isIDNumberVisible: Bool = false
    @State private var feedback: KeychainFeedback = .none

    private var hasUnsavedIDChanges: Bool {
        idNumberInput.trimmingCharacters(in: .whitespacesAndNewlines) != persistedIDNumber
    }

    var body: some View {
        Form {
            Section("基本資料") {
                TextField("真實姓名", text: $settings.reporterProfile.name)

                Picker("國籍", selection: $settings.reporterProfile.nationality) {
                    ForEach(Nationality.allCases) { nationality in
                        Text(nationality.rawValue).tag(nationality)
                    }
                }
                .pickerStyle(.segmented)

                Picker("性別", selection: $settings.reporterProfile.gender) {
                    ForEach(Gender.allCases) { gender in
                        Text(gender.rawValue).tag(gender)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("身分證字號（macOS 鑰匙圈加密儲存）") {
                LabeledContent("身分證字號") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Group {
                                if isIDNumberVisible {
                                    TextField("請輸入身分證字號或居留證號", text: $idNumberInput)
                                } else {
                                    SecureField("請輸入身分證字號或居留證號", text: $idNumberInput)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .onSubmit {
                                saveIDNumberToKeychain()
                            }

                            Button {
                                isIDNumberVisible.toggle()
                            } label: {
                                Image(systemName: isIDNumberVisible ? "eye.slash" : "eye")
                            }
                            .buttonStyle(.borderless)
                            .help(isIDNumberVisible ? "隱藏身分證字號" : "顯示身分證字號")

                            Button("儲存") {
                                saveIDNumberToKeychain()
                            }
                            .disabled(!hasUnsavedIDChanges)
                            .help("將身分證字號加密儲存至本機 macOS 鑰匙圈")

                            if !persistedIDNumber.isEmpty || !idNumberInput.isEmpty {
                                Button("清除", role: .destructive) {
                                    deleteIDNumberFromKeychain()
                                }
                                .help("從本機 macOS 鑰匙圈移除已儲存的身分證字號")
                            }
                        }

                        keychainStatusView
                    }
                }

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(.green)
                        .padding(.top, 1)
                    Text("身分證字號僅加密儲存於本機 macOS 鑰匙圈（Keychain），絕不會寫入一般設定檔（UserDefaults），也不會離開這台 Mac。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("聯絡方式") {
                TextField("聯絡地址", text: $settings.reporterProfile.address)
                TextField("電子信箱", text: $settings.reporterProfile.email)
                TextField("聯絡電話", text: $settings.reporterProfile.phone)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            loadIDNumberFromKeychain()
        }
        .onChange(of: idNumberInput) { _, _ in
            if case .saved = feedback {
                feedback = .none
            } else if case .deleted = feedback {
                feedback = .none
            }
        }
    }

    @ViewBuilder
    private var keychainStatusView: some View {
        switch feedback {
        case .saved:
            Label("已安全儲存於 macOS 鑰匙圈", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .deleted:
            Label("已從 macOS 鑰匙圈清除", systemImage: "trash.circle.fill")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .error(let message):
            Label("鑰匙圈存取失敗：\(message)", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
        case .none:
            if hasUnsavedIDChanges {
                Label("有尚未儲存的變更，請點選「儲存」寫入鑰匙圈", systemImage: "circle.dotted")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if !persistedIDNumber.isEmpty {
                Label("已從 macOS 鑰匙圈載入", systemImage: "checkmark.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("尚未於鑰匙圈儲存身分證字號")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func loadIDNumberFromKeychain() {
        do {
            let loaded = try secretStore.load(key: idNumberKey) ?? ""
            persistedIDNumber = loaded
            idNumberInput = loaded
            feedback = .none
        } catch {
            feedback = .error(error.localizedDescription)
        }
    }

    private func saveIDNumberToKeychain() {
        let trimmed = idNumberInput.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if trimmed.isEmpty {
                try secretStore.delete(key: idNumberKey)
                persistedIDNumber = ""
                idNumberInput = ""
                feedback = .deleted
            } else {
                try secretStore.save(key: idNumberKey, value: trimmed)
                persistedIDNumber = trimmed
                idNumberInput = trimmed
                feedback = .saved
            }
        } catch {
            feedback = .error(error.localizedDescription)
        }
    }

    private func deleteIDNumberFromKeychain() {
        do {
            try secretStore.delete(key: idNumberKey)
            persistedIDNumber = ""
            idNumberInput = ""
            feedback = .deleted
        } catch {
            feedback = .error(error.localizedDescription)
        }
    }
}

// MARK: - Tab 3: 常用地點與違規範本

@MainActor
private struct PresetsSettingsTab: View {
    private enum PresetSection: String, CaseIterable, Identifiable {
        case locations = "常用地點"
        case violations = "違規範本"

        var id: String { rawValue }
    }

    @Bindable var settings: AppSettings

    @State private var activeSection: PresetSection = .locations
    @State private var selectedLocationID: UUID?
    @State private var selectedViolationID: UUID?
    @State private var isTabVisible: Bool = false
    @State private var editingLocation: LocationPreset?
    @State private var isCreatingLocation: Bool = false
    @State private var editingViolation: ViolationPreset?
    @State private var isCreatingViolation: Bool = false
    @State private var mergeStatusMessage: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Picker("範本類型", selection: $activeSection) {
                    Text("常用地點 (\(settings.locationPresets.count))").tag(PresetSection.locations)
                    Text("違規範本 (\(settings.violationPresets.count))").tag(PresetSection.violations)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 280)

                Spacer()

                Button {
                    switch activeSection {
                    case .locations:
                        isCreatingLocation = true
                    case .violations:
                        isCreatingViolation = true
                    }
                } label: {
                    Label("新增", systemImage: "plus")
                }
                .controlSize(.small)
                .help(activeSection == .locations ? "新增常用地點範本" : "新增常用違規範本")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            Group {
                switch activeSection {
                case .locations:
                    locationPresetList
                case .violations:
                    violationPresetList
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, activeSection == .violations ? 0 : 14)

            if activeSection == .violations {
                HStack(spacing: 8) {
                    if let mergeStatusMessage {
                        Label(mergeStatusMessage, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("補齊內建範本") {
                        let added = settings.mergeDefaultViolationPresets()
                        mergeStatusMessage = added > 0
                            ? "已補齊 \(added) 筆內建範本"
                            : "所有內建範本皆已存在"
                    }
                    .controlSize(.small)
                    .help("保留現有自訂與釘選設定，僅補齊缺少的內建常用違規範本")

                    Button("重設預設範本") {
                        settings.violationPresets = AppSettings.defaultViolationPresets
                        selectedViolationID = nil
                        mergeStatusMessage = nil
                    }
                    .controlSize(.small)
                    .help("還原為內建的常用違規範本清單")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
        }
        .onChange(of: activeSection) { _, _ in
            mergeStatusMessage = nil
        }
        .background(
            PresetsKeyDownMonitor(isEnabled: isTabVisible) { event in
                handleKeyDown(event)
            }
        )
        .onAppear {
            isTabVisible = true
        }
        .onDisappear {
            isTabVisible = false
        }
        .sheet(isPresented: $isCreatingLocation) {
            LocationPresetEditorSheet(preset: nil) { created in
                settings.locationPresets.append(created)
            }
        }
        .sheet(item: $editingLocation) { preset in
            LocationPresetEditorSheet(preset: preset) { updated in
                if let index = settings.locationPresets.firstIndex(where: { $0.id == updated.id }) {
                    settings.locationPresets[index] = updated
                }
            }
        }
        .sheet(isPresented: $isCreatingViolation) {
            ViolationPresetEditorSheet(preset: nil) { created in
                settings.violationPresets.append(created)
            }
        }
        .sheet(item: $editingViolation) { preset in
            ViolationPresetEditorSheet(preset: preset) { updated in
                if let index = settings.violationPresets.firstIndex(where: { $0.id == updated.id }) {
                    settings.violationPresets[index] = updated
                }
            }
        }
    }

    @ViewBuilder
    private var locationPresetList: some View {
        if settings.locationPresets.isEmpty {
            ContentUnavailableView {
                Label("尚未建立常用地點", systemImage: "mappin.slash")
            } description: {
                Text("新增常檢舉的路口或路段，建立案件時可一鍵帶入行政區、分局與地址。")
            } actions: {
                Button("新增常用地點") {
                    isCreatingLocation = true
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        } else {
            List(selection: $selectedLocationID) {
                ForEach(settings.locationPresets) { preset in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(preset.label)
                                    .font(.headline)
                                Text(preset.district)
                                    .font(.caption)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                                if !preset.precinctArea.isEmpty {
                                    Text(preset.precinctArea)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(preset.address)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button {
                            editingLocation = preset
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        .help("編輯常用地點")

                        Button(role: .destructive) {
                            if selectedLocationID == preset.id {
                                selectedLocationID = nil
                            }
                            settings.locationPresets.removeAll { $0.id == preset.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("刪除選取範本 (⌫ / ⌦)")
                    }
                    .padding(.vertical, 3)
                    .tag(preset.id)
                }
                .onDelete { offsets in
                    settings.locationPresets.remove(atOffsets: offsets)
                    if let selected = selectedLocationID,
                       !settings.locationPresets.contains(where: { $0.id == selected }) {
                        selectedLocationID = nil
                    }
                }
            }
            .listStyle(.bordered)
        }
    }

    @ViewBuilder
    private var violationPresetList: some View {
        if settings.violationPresets.isEmpty {
            ContentUnavailableView {
                Label("尚未建立違規範本", systemImage: "doc.text")
            } description: {
                Text("新增常見違規態樣與預設說明文字，加速案件表單填寫。")
            } actions: {
                Button("新增違規範本") {
                    isCreatingViolation = true
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        } else {
            List(selection: $selectedViolationID) {
                ForEach(settings.violationPresets) { preset in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(preset.label)
                                    .font(.headline)
                                Text(preset.group.rawValue)
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .foregroundStyle(Color.accentColor)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    .lineLimit(1)
                                Text(categoryTitle(for: preset.categoryCode))
                                    .font(.caption)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                                    .lineLimit(1)
                            }
                            if !preset.subItemKeyword.isEmpty {
                                Text("細項關鍵字：\(preset.subItemKeyword)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !preset.defaultNotes.isEmpty {
                                Text(preset.defaultNotes)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer()

                        Button {
                            if let index = settings.violationPresets.firstIndex(where: { $0.id == preset.id }) {
                                settings.violationPresets[index].isPinned.toggle()
                            }
                        } label: {
                            Image(systemName: preset.isPinned ? "pin.fill" : "pin")
                                .foregroundStyle(preset.isPinned ? Color.orange : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help("釘選／取消釘選為右側快捷按鈕")

                        Button {
                            editingViolation = preset
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        .help("編輯違規範本")

                        Button(role: .destructive) {
                            if selectedViolationID == preset.id {
                                selectedViolationID = nil
                            }
                            settings.violationPresets.removeAll { $0.id == preset.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("刪除選取範本 (⌫ / ⌦)")
                    }
                    .padding(.vertical, 3)
                    .tag(preset.id)
                }
                .onDelete { offsets in
                    settings.violationPresets.remove(atOffsets: offsets)
                    if let selected = selectedViolationID,
                       !settings.violationPresets.contains(where: { $0.id == selected }) {
                        selectedViolationID = nil
                    }
                }
            }
            .listStyle(.bordered)
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        let disallowedModifiers: NSEvent.ModifierFlags = [.command, .option, .control]
        if !event.modifierFlags.intersection(disallowedModifiers).isEmpty {
            return event
        }

        // Backspace (51) or Forward Delete (117)
        guard event.keyCode == 51 || event.keyCode == 117 else {
            return event
        }

        switch activeSection {
        case .locations:
            guard let id = selectedLocationID,
                  settings.locationPresets.contains(where: { $0.id == id }) else {
                return event
            }
            settings.locationPresets.removeAll { $0.id == id }
            selectedLocationID = nil
            return nil

        case .violations:
            guard let id = selectedViolationID,
                  settings.violationPresets.contains(where: { $0.id == id }) else {
                return event
            }
            settings.violationPresets.removeAll { $0.id == id }
            selectedViolationID = nil
            return nil
        }
    }

    private func categoryTitle(for code: String) -> String {
        KaohsiungCatalog.violationCategories.first(where: { $0.code == code })?.title ?? "代碼 \(code)"
    }
}

// MARK: - Local KeyDown Monitor for Presets (Guarded against NSTextView / WKWebView)

@MainActor
private struct PresetsKeyDownMonitor: NSViewRepresentable {
    let isEnabled: Bool
    let onKeyDown: @MainActor (NSEvent) -> NSEvent?

    func makeCoordinator() -> Coordinator {
        Coordinator(isEnabled: isEnabled, onKeyDown: onKeyDown)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.hostView = view
        context.coordinator.syncMonitorState()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.isEnabled = isEnabled
        context.coordinator.onKeyDown = onKeyDown
        context.coordinator.syncMonitorState()
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    @MainActor
    final class Coordinator {
        weak var hostView: NSView?
        var isEnabled: Bool
        var onKeyDown: @MainActor (NSEvent) -> NSEvent?
        private var monitor: Any?

        init(isEnabled: Bool, onKeyDown: @escaping @MainActor (NSEvent) -> NSEvent?) {
            self.isEnabled = isEnabled
            self.onKeyDown = onKeyDown
        }

        func syncMonitorState() {
            if isEnabled {
                installIfNeeded()
            } else {
                uninstall()
            }
        }

        private func installIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isEnabled else { return event }
                guard let hostWindow = self.hostView?.window,
                      hostWindow.isKeyWindow,
                      event.window === hostWindow else {
                    return event
                }
                let responder = NSApp.keyWindow?.firstResponder
                if responder is NSTextView { return event }
                if let view = responder as? NSView, String(describing: type(of: view)).contains("WK") {
                    return event
                }
                return self.onKeyDown(event)
            }
        }

        func uninstall() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}

// MARK: - Preset Editor Sheets

@MainActor
private struct LocationPresetEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let existingID: UUID?
    private let onSave: (LocationPreset) -> Void

    @State private var label: String
    @State private var district: String
    @State private var precinctArea: String
    @State private var address: String

    init(preset: LocationPreset?, onSave: @escaping (LocationPreset) -> Void) {
        self.existingID = preset?.id
        self.onSave = onSave
        let defaultDistrict = KaohsiungCatalog.districts.first ?? "三民區"
        _label = State(initialValue: preset?.label ?? "")
        _district = State(initialValue: preset?.district ?? defaultDistrict)
        _precinctArea = State(initialValue: preset?.precinctArea ?? "")
        _address = State(initialValue: preset?.address ?? "")
    }

    private var canSave: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existingID == nil ? "新增常用地點" : "編輯常用地點")
                .font(.headline)

            Form {
                TextField("名稱（例如：公司路口）", text: $label)

                Picker("行政區", selection: $district) {
                    ForEach(KaohsiungCatalog.districts, id: \.self) { item in
                        Text(item).tag(item)
                    }
                }

                Picker("違規發生地區／分局", selection: $precinctArea) {
                    Text("不指定（自動對應）").tag("")
                    ForEach(KaohsiungCatalog.precinctAreas, id: \.self) { area in
                        Text(area).tag(area)
                    }
                }

                TextField("詳細地址或路口", text: $address)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("儲存") {
                    let result = LocationPreset(
                        id: existingID ?? UUID(),
                        label: label.trimmingCharacters(in: .whitespacesAndNewlines),
                        district: district,
                        precinctArea: precinctArea,
                        address: address.trimmingCharacters(in: .whitespacesAndNewlines)
                    )
                    onSave(result)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(18)
        .frame(width: 440)
    }
}

@MainActor
private struct ViolationPresetEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let existingID: UUID?
    private let onSave: (ViolationPreset) -> Void

    @State private var label: String
    @State private var categoryCode: String
    @State private var subItemKeyword: String
    @State private var defaultNotes: String
    @State private var group: ViolationPresetGroup
    @State private var isPinned: Bool

    init(preset: ViolationPreset?, onSave: @escaping (ViolationPreset) -> Void) {
        self.existingID = preset?.id
        self.onSave = onSave
        let defaultCode = KaohsiungCatalog.violationCategories.first?.code ?? "153"
        _label = State(initialValue: preset?.label ?? "")
        _categoryCode = State(initialValue: preset?.categoryCode ?? defaultCode)
        _subItemKeyword = State(initialValue: preset?.subItemKeyword ?? "")
        _defaultNotes = State(initialValue: preset?.defaultNotes ?? "")
        _group = State(initialValue: preset?.group ?? .custom)
        _isPinned = State(initialValue: preset?.isPinned ?? false)
    }

    private var canSave: Bool {
        !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !categoryCode.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existingID == nil ? "新增違規範本" : "編輯違規範本")
                .font(.headline)

            Form {
                TextField("範本名稱（例如：未依規定使用方向燈）", text: $label)

                Picker("情境分類", selection: $group) {
                    ForEach(ViolationPresetGroup.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }

                Toggle("常用釘選（顯示於右側一鍵快捷區）", isOn: $isPinned)

                Picker("違規大類", selection: $categoryCode) {
                    ForEach(KaohsiungCatalog.violationCategories) { category in
                        Text("\(category.code) - \(category.title)").tag(category.code)
                    }
                }

                TextField("違規細項關鍵字", text: $subItemKeyword)

                LabeledContent("預設說明文字") {
                    TextEditor(text: $defaultNotes)
                        .font(.body)
                        .frame(minHeight: 72, maxHeight: 110)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
                        )
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("儲存") {
                    let result = ViolationPreset(
                        id: existingID ?? UUID(),
                        label: label.trimmingCharacters(in: .whitespacesAndNewlines),
                        categoryCode: categoryCode,
                        subItemKeyword: subItemKeyword.trimmingCharacters(in: .whitespacesAndNewlines),
                        defaultNotes: defaultNotes.trimmingCharacters(in: .whitespacesAndNewlines),
                        group: group,
                        isPinned: isPinned
                    )
                    onSave(result)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(18)
        .frame(width: 480)
    }
}
