import AppKit
import AVFoundation
import CoreGraphics
import DashCutCore
import Foundation
import Observation
import UniformTypeIdentifiers

/// Three-stage guided workflow for DashCut.
public enum WorkflowStep: Int, CaseIterable, Identifiable, Sendable {
    case timeline = 0
    case canvas = 1
    case portal = 2

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .timeline: return "① 剪輯抓圖"
        case .canvas: return "② 圖片加工"
        case .portal: return "③ 送出檢舉"
        }
    }

    public var systemImage: String {
        switch self {
        case .timeline: return "film"
        case .canvas: return "pencil.and.outline"
        case .portal: return "paperplane"
        }
    }
}

/// Currently selected item in the left media sidebar.
public enum SidebarSelection: Equatable, Sendable {
    case clip(UUID)
    case frame(UUID)
}

/// Central `@MainActor` workspace state coordinator for the DashCut macOS app.
@Observable
@MainActor
public final class WorkspaceViewModel {
    // MARK: - Dependencies & Persistent Settings

    public let settings: AppSettings
    public let secretStore: any SecretStoreProtocol

    // MARK: - Navigation & Media State

    public var activeStep: WorkflowStep = .timeline
    public var clips: [VideoClip] = []
    public var capturedFrames: [CapturedFrame] = []
    public var selectedFrameID: UUID?
    public var sidebarSelection: SidebarSelection? = nil
    public var frameHistories: [UUID: AnnotationHistory] = [:]
    public var frameImages: [UUID: NSImage] = [:]

    // MARK: - Playback & Timeline State

    public let player: AVPlayer = AVPlayer()
    public var currentTime: Double = 0
    public var totalDuration: Double = 0
    public var pausedPreviewImage: CGImage?
    public var isExtractingFrame: Bool = false
    public var isImportingVideos: Bool = false

    // MARK: - Case & Export State

    public var violationCase: ViolationCase
    public var exportOptions: ExportOptions
    public var lastMapCoordinate: GeoCoordinate?
    public var isExporting: Bool = false
    public var exportProgress: Double = 0
    public var lastExportResult: ExportResult?

    // MARK: - Feedback Banners

    public var errorMessage: String?
    public var statusMessage: String?

    // MARK: - Internal Services & Session Management

    @ObservationIgnored
    private let frameExtractor = FrameExtractor()

    @ObservationIgnored
    private let locationResolver = LocationResolver()

    @ObservationIgnored
    private let imageRenderer = ImageRenderer()

    @ObservationIgnored
    private var sessionDirectoryURL: URL

    @ObservationIgnored
    private var timeObserverToken: Any?

    @ObservationIgnored
    private var previewTask: Task<Void, Never>?

    @ObservationIgnored
    private var statusClearTask: Task<Void, Never>?

    @ObservationIgnored
    private var lastSubmissionRecordID: UUID?

    @ObservationIgnored
    private var isSeekingProgrammatically: Bool = false

    // MARK: - Initialization

    public init(
        settings: AppSettings = AppSettings(),
        secretStore: any SecretStoreProtocol = KeychainService()
    ) {
        self.settings = settings
        self.secretStore = secretStore
        self.violationCase = ViolationCase(portalID: settings.defaultPortalID)
        self.exportOptions = Self.makeDefaultExportOptions(from: settings)
        self.sessionDirectoryURL = Self.makeSessionDirectoryURL()

        VideoEngine.cleanupStaleTempSessions()
        setupPlayerTimeObserver()
    }

    // MARK: - Derived Properties

    public var activePortal: any ReportPortalAdapter {
        PortalRegistry.portal(forID: violationCase.portalID) ?? PortalRegistry.defaultPortal
    }

    public var availablePortals: [any ReportPortalAdapter] {
        PortalRegistry.allPortals
    }

    public var trimStart: Double {
        get {
            let raw = exportOptions.trimStartSeconds ?? 0
            return min(max(0, raw), max(0, totalDuration))
        }
        set {
            let clamped = min(max(0, newValue), trimEnd)
            exportOptions.trimStartSeconds = clamped
            syncViolationDateWithTrimStartIfNeeded()
        }
    }

    public var trimEnd: Double {
        get {
            let raw = exportOptions.trimEndSeconds ?? totalDuration
            return min(max(trimStart, raw), max(0, totalDuration))
        }
        set {
            let clamped = min(max(trimStart, newValue), max(0, totalDuration))
            exportOptions.trimEndSeconds = clamped
        }
    }

    public var selectedClipID: UUID? {
        if case .clip(let id) = sidebarSelection {
            return id
        }
        return nil
    }

    public var selectedFrame: CapturedFrame? {
        guard let selectedFrameID else { return nil }
        return capturedFrames.first(where: { $0.id == selectedFrameID })
    }

    public var selectedFrameImage: NSImage? {
        guard let selectedFrameID else { return nil }
        return frameImages[selectedFrameID]
    }

    public var selectedFrameEditState: ImageEditState {
        get {
            guard let selectedFrameID,
                  let frame = capturedFrames.first(where: { $0.id == selectedFrameID }) else {
                return .empty
            }
            return frame.edits
        }
        set {
            guard let selectedFrameID,
                  let index = capturedFrames.firstIndex(where: { $0.id == selectedFrameID }) else {
                return
            }
            capturedFrames[index].edits = newValue
        }
    }

    public var canUndoSelectedFrame: Bool {
        guard let selectedFrameID else { return false }
        return frameHistories[selectedFrameID]?.canUndo ?? false
    }

    public var canRedoSelectedFrame: Bool {
        guard let selectedFrameID else { return false }
        return frameHistories[selectedFrameID]?.canRedo ?? false
    }

    public var selectedFrameTimestampPreviewText: String? {
        guard let frame = selectedFrame else { return nil }
        let date = frame.capturedDate ?? violationCase.violationDate
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    public var reporterIDNumber: String {
        (try? secretStore.load(key: SettingsView.reporterIDNumberKeychainKey)) ?? ""
    }

    // MARK: - Video Import & Clip Management

    public func presentImportPanel() {
        let panel = NSOpenPanel()
        panel.title = "匯入行車記錄器影片"
        panel.message = "可一次選取多段影片（支援 MP4 / MOV / TS），將依序自動串接時間軸。"
        panel.prompt = "匯入"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true

        var allowedTypes: [UTType] = [.mpeg4Movie, .quickTimeMovie, .movie, .mpeg2TransportStream]
        if let tsType = UTType(filenameExtension: "ts") {
            allowedTypes.append(tsType)
        }
        if let mtsType = UTType(filenameExtension: "mts") {
            allowedTypes.append(mtsType)
        }
        panel.allowedContentTypes = allowedTypes

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            let selectedURLs = panel.urls
            Task { @MainActor [weak self] in
                await self?.importVideos(urls: selectedURLs)
            }
        }
    }

    public func importVideos(urls: [URL]) async {
        let videoURLs = urls.filter { $0.isFileURL }
        guard !videoURLs.isEmpty else { return }

        isImportingVideos = true
        errorMessage = nil
        defer { isImportingVideos = false }

        let wasEmpty = clips.isEmpty
        let engine = makeVideoEngine()
        var importedCount = 0

        for url in videoURLs {
            do {
                let clip = try await engine.importClip(url: url, sessionDirectory: sessionDirectoryURL)
                clips.append(clip)
                importedCount += 1
            } catch {
                errorMessage = "匯入「\(url.lastPathComponent)」失敗：\(error.localizedDescription)"
            }
        }

        guard importedCount > 0 else { return }

        await rebuildPlayerComposition()

        if wasEmpty {
            exportOptions.trimStartSeconds = 0
            exportOptions.trimEndSeconds = totalDuration
            currentTime = 0
        } else {
            if exportOptions.trimStartSeconds == nil {
                exportOptions.trimStartSeconds = 0
            }
            exportOptions.trimEndSeconds = totalDuration
        }

        syncViolationDateWithTrimStartIfNeeded()
        activeStep = .timeline
        showTemporaryStatus("已匯入 \(importedCount) 段影片")
    }

    public func moveClips(fromOffsets source: IndexSet, toOffset destination: Int) {
        clips.move(fromOffsets: source, toOffset: destination)
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.rebuildPlayerComposition()
            self.syncViolationDateWithTrimStartIfNeeded()
        }
    }

    public func selectClip(_ clip: VideoClip) {
        sidebarSelection = .clip(clip.id)
        activeStep = .timeline
    }

    public func removeClip(id: UUID) {
        clips.removeAll { $0.id == id }
        if sidebarSelection == .clip(id) {
            sidebarSelection = nil
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.rebuildPlayerComposition()
            if self.clips.isEmpty {
                self.exportOptions.trimStartSeconds = nil
                self.exportOptions.trimEndSeconds = nil
                self.currentTime = 0
                self.pausedPreviewImage = nil
            } else {
                let start = min(max(0, self.exportOptions.trimStartSeconds ?? 0), self.totalDuration)
                let end = min(max(start, self.exportOptions.trimEndSeconds ?? self.totalDuration), self.totalDuration)
                self.exportOptions.trimStartSeconds = start
                self.exportOptions.trimEndSeconds = end
                self.currentTime = min(self.currentTime, self.totalDuration)
                self.syncViolationDateWithTrimStartIfNeeded()
            }
        }
    }

    // MARK: - Playback, Seeking, Stepping & Trimming

    public func seek(to seconds: Double) {
        guard !clips.isEmpty, totalDuration > 0 else { return }
        let clamped = min(max(0, seconds), totalDuration)
        currentTime = clamped
        isSeekingProgrammatically = true

        let targetTime = CMTime(seconds: clamped, preferredTimescale: 60_000)
        player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSeekingProgrammatically = false
                if self.player.timeControlStatus != .playing {
                    self.schedulePausedPreviewRefresh(at: clamped)
                }
            }
        }
    }

    public func stepFrames(_ delta: Int) {
        guard !clips.isEmpty else { return }
        if player.timeControlStatus == .playing {
            player.pause()
        }
        let stepped = frameExtractor.stepTime(clips: clips, from: currentTime, framesDelta: delta)
        currentTime = stepped

        let targetTime = CMTime(seconds: stepped, preferredTimescale: 60_000)
        isSeekingProgrammatically = true
        player.seek(to: targetTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSeekingProgrammatically = false
            }
        }
        schedulePausedPreviewRefresh(at: stepped)
    }

    public func togglePlayPause() {
        guard !clips.isEmpty else { return }
        if player.timeControlStatus == .playing {
            player.pause()
            schedulePausedPreviewRefresh(at: currentTime)
        } else {
            if totalDuration > 0, currentTime >= totalDuration - 0.05 {
                currentTime = 0
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            previewTask?.cancel()
            pausedPreviewImage = nil
            player.play()
        }
    }

    public func setTrimStartToCurrent() {
        guard !clips.isEmpty else { return }
        let clamped = min(max(0, currentTime), totalDuration)
        exportOptions.trimStartSeconds = clamped
        if let end = exportOptions.trimEndSeconds, end < clamped {
            exportOptions.trimEndSeconds = totalDuration
        }
        syncViolationDateWithTrimStartIfNeeded()
    }

    public func setTrimEndToCurrent() {
        guard !clips.isEmpty else { return }
        let clamped = min(max(0, currentTime), totalDuration)
        exportOptions.trimEndSeconds = clamped
        if let start = exportOptions.trimStartSeconds, start > clamped {
            exportOptions.trimStartSeconds = 0
            syncViolationDateWithTrimStartIfNeeded()
        }
    }

    // MARK: - Frame Capture & Annotation Editing

    public func captureCurrentFrame() {
        guard !clips.isEmpty, !isExtractingFrame else { return }
        if player.timeControlStatus == .playing {
            player.pause()
        }

        let targetTime = currentTime
        let currentClips = clips
        let framesDir = sessionDirectoryURL.appendingPathComponent("frames", isDirectory: true)
        isExtractingFrame = true
        errorMessage = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isExtractingFrame = false }
            do {
                let frame = try await self.frameExtractor.extractFrame(
                    clips: currentClips,
                    atTime: targetTime,
                    outputDirectory: framesDir
                )
                if let nsImage = NSImage(contentsOf: frame.imageURL) {
                    self.frameImages[frame.id] = nsImage
                }
                self.frameHistories[frame.id] = AnnotationHistory(initial: frame.edits)
                self.capturedFrames.append(frame)
                self.selectedFrameID = frame.id
                self.showTemporaryStatus("已擷取證據影格 #\(self.capturedFrames.count)")
            } catch {
                self.errorMessage = "擷取影格失敗：\(error.localizedDescription)"
            }
        }
    }

    public func selectCapturedFrame(_ frame: CapturedFrame) {
        selectedFrameID = frame.id
        sidebarSelection = .frame(frame.id)
        if frameImages[frame.id] == nil, let loaded = NSImage(contentsOf: frame.imageURL) {
            frameImages[frame.id] = loaded
        }
        if frameHistories[frame.id] == nil {
            frameHistories[frame.id] = AnnotationHistory(initial: frame.edits)
        }
        activeStep = .canvas
    }

    public func removeCapturedFrame(id: UUID) {
        capturedFrames.removeAll { $0.id == id }
        frameHistories.removeValue(forKey: id)
        frameImages.removeValue(forKey: id)
        if selectedFrameID == id {
            selectedFrameID = capturedFrames.first?.id
        }
        if sidebarSelection == .frame(id) {
            sidebarSelection = nil
        }
    }

    @discardableResult
    public func deleteSelectedSidebarItem() -> Bool {
        switch sidebarSelection {
        case .clip(let id):
            removeClip(id: id)
            return true
        case .frame(let id):
            removeCapturedFrame(id: id)
            return true
        case nil:
            return false
        }
    }

    public func commitFrameEdit(_ newState: ImageEditState) {
        guard let frameID = selectedFrameID,
              let index = capturedFrames.firstIndex(where: { $0.id == frameID }) else {
            return
        }
        var history = frameHistories[frameID] ?? AnnotationHistory(initial: capturedFrames[index].edits)
        history.push(newState)
        frameHistories[frameID] = history
        capturedFrames[index].edits = history.current
    }

    public func undoFrameEdit() {
        guard let frameID = selectedFrameID,
              let index = capturedFrames.firstIndex(where: { $0.id == frameID }),
              var history = frameHistories[frameID],
              let previous = history.undo() else {
            return
        }
        frameHistories[frameID] = history
        capturedFrames[index].edits = previous
    }

    public func redoFrameEdit() {
        guard let frameID = selectedFrameID,
              let index = capturedFrames.firstIndex(where: { $0.id == frameID }),
              var history = frameHistories[frameID],
              let next = history.redo() else {
            return
        }
        frameHistories[frameID] = history
        capturedFrames[index].edits = next
    }

    // MARK: - Portal & Location Resolution

    public func selectPortal(_ portalID: String) {
        violationCase.portalID = portalID
        let portal = activePortal
        if !violationCase.district.isEmpty, !portal.districts.contains(violationCase.district) {
            violationCase.district = ""
        }
        if !violationCase.precinctArea.isEmpty, !portal.precinctAreas.contains(violationCase.precinctArea) {
            violationCase.precinctArea = ""
        }
    }

    public func autoResolveAddress() {
        let queryAddress = violationCase.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !queryAddress.isEmpty else { return }

        errorMessage = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let resolved = await self.locationResolver.resolve(address: queryAddress, cityHint: "高雄市")
            if let district = resolved.district, !district.isEmpty {
                self.violationCase.district = district
            }
            if let precinct = resolved.precinctArea, !precinct.isEmpty {
                self.violationCase.precinctArea = precinct
            }
            self.violationCase.resolvedCoordinate = resolved.coordinate
            self.violationCase.isNearSanminBoundary = resolved.isNearSanminBoundary
            if let coord = resolved.coordinate {
                self.lastMapCoordinate = coord
            }
            if resolved.district != nil || resolved.coordinate != nil {
                self.showTemporaryStatus("已完成地址解析")
            } else {
                self.showTemporaryStatus("找不到對應行政區，請手動選取或使用地圖選點")
            }
        }
    }

    // MARK: - Export, Clipboard, Finder & Portal Submission

    public func exportCurrentCase() {
        guard !isExporting else { return }
        guard !clips.isEmpty || !capturedFrames.isEmpty else {
            errorMessage = "請先匯入影片或擷取至少一張證據畫面後再匯出。"
            return
        }

        isExporting = true
        exportProgress = 0
        errorMessage = nil

        let currentClips = clips
        let currentFrames = capturedFrames
        let currentCase = violationCase
        var currentOptions = exportOptions
        if !currentClips.isEmpty {
            currentOptions.trimStartSeconds = trimStart
            currentOptions.trimEndSeconds = trimEnd
        }
        let currentPortal = activePortal
        let outputRoot = settings.outputRootDirectory
        let exporter = makeCaseExporter()

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isExporting = false }

            do {
                let result = try await exporter.exportCase(
                    clips: currentClips,
                    frames: currentFrames,
                    caseData: currentCase,
                    options: currentOptions,
                    portal: currentPortal,
                    outputRootURL: outputRoot,
                    onProgress: { [weak self] fraction in
                        Task { @MainActor [weak self] in
                            self?.exportProgress = min(max(fraction, 0), 1)
                        }
                    }
                )
                self.lastExportResult = result
                self.exportProgress = 1.0

                let trimmedAddress = currentCase.address.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedAddress.isEmpty {
                    self.settings.addRecentAddress(trimmedAddress)
                }

                let record = SubmissionRecord(
                    violationDate: currentCase.violationDate,
                    licensePlate: CaseNaming.sanitizeLicensePlate(currentCase.licensePlate),
                    district: currentCase.district,
                    address: trimmedAddress,
                    exportFolderPath: result.caseFolderURL.path,
                    status: .exported
                )
                self.settings.recordSubmission(record)
                self.lastSubmissionRecordID = record.id

                self.showTemporaryStatus("匯出完成：\(result.caseFolderURL.lastPathComponent)")
            } catch {
                self.errorMessage = "匯出案件失敗：\(error.localizedDescription)"
            }
        }
    }

    public func copySummaryToClipboard() {
        let summary = CaseNaming.formatCaseSummary(caseData: violationCase, portal: activePortal)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(summary, forType: .string)
        showTemporaryStatus("已複製案件摘要至剪貼簿")
    }

    public func revealExportInFinder() {
        guard let folderURL = lastExportResult?.caseFolderURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folderURL])
    }

    public func proceedToSubmit() {
        activeStep = .portal
    }

    public func markCurrentCaseSubmitted() {
        if let recordID = lastSubmissionRecordID,
           let index = settings.submissionHistory.firstIndex(where: { $0.id == recordID }) {
            settings.submissionHistory[index].status = .submitted
        } else {
            let record = SubmissionRecord(
                violationDate: violationCase.violationDate,
                licensePlate: CaseNaming.sanitizeLicensePlate(violationCase.licensePlate),
                district: violationCase.district,
                address: violationCase.address.trimmingCharacters(in: .whitespacesAndNewlines),
                exportFolderPath: lastExportResult?.caseFolderURL.path ?? "",
                status: .submitted
            )
            settings.recordSubmission(record)
            lastSubmissionRecordID = record.id
        }
        showTemporaryStatus("已標記本案為「已送出」")
    }

    // MARK: - New Case Reset (Cmd + N)

    public func startNewCase() {
        previewTask?.cancel()
        previewTask = nil

        player.pause()
        player.replaceCurrentItem(with: nil)

        let oldSessionDir = sessionDirectoryURL
        sessionDirectoryURL = Self.makeSessionDirectoryURL()
        try? FileManager.default.removeItem(at: oldSessionDir)

        clips = []
        capturedFrames = []
        selectedFrameID = nil
        sidebarSelection = nil
        frameHistories = [:]
        frameImages = [:]

        currentTime = 0
        totalDuration = 0
        pausedPreviewImage = nil
        isExtractingFrame = false
        isImportingVideos = false

        // Preserve settings, Keychain profile, and lastMapCoordinate.
        violationCase = ViolationCase(portalID: settings.defaultPortalID)
        exportOptions = Self.makeDefaultExportOptions(from: settings)
        isExporting = false
        exportProgress = 0
        lastExportResult = nil
        lastSubmissionRecordID = nil

        errorMessage = nil
        activeStep = .timeline
        showTemporaryStatus("已開啟新案件")
    }

    public func dismissError() {
        errorMessage = nil
    }

    // MARK: - Private Composition & Preview Helpers

    private func makeVideoEngine() -> VideoEngine {
        let trimmedPath = settings.ffmpegPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let runner = FFmpegRunner(preferredFFmpegPath: trimmedPath.isEmpty ? nil : trimmedPath)
        return VideoEngine(ffmpeg: runner)
    }

    private func makeCaseExporter() -> CaseExporter {
        CaseExporter(videoEngine: makeVideoEngine(), imageRenderer: imageRenderer)
    }

    private func rebuildPlayerComposition() async {
        previewTask?.cancel()
        player.pause()

        guard !clips.isEmpty else {
            player.replaceCurrentItem(with: nil)
            totalDuration = 0
            currentTime = 0
            pausedPreviewImage = nil
            return
        }

        let composition = AVMutableComposition()
        guard let compositionVideoTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            errorMessage = "無法建立影片時間軸軌道。"
            return
        }

        var compositionAudioTrack: AVMutableCompositionTrack?
        var cursor = CMTime.zero
        var firstPreferredTransform: CGAffineTransform?

        for clip in clips {
            let asset = AVURLAsset(url: clip.playbackURL)
            do {
                let videoTracks = try await asset.loadTracks(withMediaType: .video)
                let duration = try await asset.load(.duration)
                guard let sourceVideo = videoTracks.first, duration.isValid, duration > .zero else {
                    continue
                }

                let timeRange = CMTimeRange(start: .zero, duration: duration)
                try compositionVideoTrack.insertTimeRange(timeRange, of: sourceVideo, at: cursor)

                if firstPreferredTransform == nil {
                    firstPreferredTransform = try await sourceVideo.load(.preferredTransform)
                }

                let audioTracks = try await asset.loadTracks(withMediaType: .audio)
                if let sourceAudio = audioTracks.first {
                    if compositionAudioTrack == nil {
                        compositionAudioTrack = composition.addMutableTrack(
                            withMediaType: .audio,
                            preferredTrackID: kCMPersistentTrackID_Invalid
                        )
                    }
                    try? compositionAudioTrack?.insertTimeRange(timeRange, of: sourceAudio, at: cursor)
                }

                cursor = CMTimeAdd(cursor, duration)
            } catch {
                errorMessage = "載入影片「\(clip.originalURL.lastPathComponent)」預覽失敗：\(error.localizedDescription)"
            }
        }

        if let transform = firstPreferredTransform {
            compositionVideoTrack.preferredTransform = transform
        }

        let item = AVPlayerItem(asset: composition)
        player.replaceCurrentItem(with: item)

        let mapperDuration = TimelineMapper(clips: clips).totalDuration
        let compositionSeconds = cursor.isValid && cursor.seconds.isFinite ? cursor.seconds : 0
        totalDuration = mapperDuration > 0 ? mapperDuration : compositionSeconds
        currentTime = min(max(0, currentTime), totalDuration)

        let seekTarget = CMTime(seconds: currentTime, preferredTimescale: 60_000)
        await player.seek(to: seekTarget, toleranceBefore: .zero, toleranceAfter: .zero)
        schedulePausedPreviewRefresh(at: currentTime)
    }

    private func setupPlayerTimeObserver() {
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isSeekingProgrammatically else { return }
                let seconds = time.seconds
                if seconds.isFinite, seconds >= 0 {
                    self.currentTime = min(seconds, max(0, self.totalDuration))
                }
            }
        }
    }

    private func schedulePausedPreviewRefresh(at timelineTime: Double) {
        previewTask?.cancel()
        let currentClips = clips
        guard let position = TimelineMapper(clips: currentClips).map(timelineSeconds: timelineTime) else {
            pausedPreviewImage = nil
            return
        }

        let clip = position.clip
        let safeLocalTime: Double
        if clip.durationSeconds > 0.002 && position.localTimeSeconds >= clip.durationSeconds - 0.001 {
            safeLocalTime = max(0.0, clip.durationSeconds - 0.002)
        } else {
            safeLocalTime = max(0.0, position.localTimeSeconds)
        }
        let playbackURL = clip.playbackURL

        previewTask = Task { @MainActor [weak self] in
            let image = await Self.generatePreviewCGImage(url: playbackURL, localSeconds: safeLocalTime)
            guard !Task.isCancelled else { return }
            self?.pausedPreviewImage = image
        }
    }

    private nonisolated static func generatePreviewCGImage(url: URL, localSeconds: Double) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = .zero

        let requestedCMTime = CMTime(seconds: localSeconds, preferredTimescale: 60_000)
        guard let (cgImage, _) = try? await generator.image(at: requestedCMTime) else {
            return nil
        }
        return cgImage
    }

    private func syncViolationDateWithTrimStartIfNeeded() {
        guard !violationCase.isDateManuallyEdited,
              let firstBaseDate = clips.first?.detectedStartDate else {
            return
        }
        let offset = max(0, exportOptions.trimStartSeconds ?? 0)
        violationCase.violationDate = TimestampParser.adjustedDate(
            baseDate: firstBaseDate,
            trimStartSeconds: offset
        )
    }

    private func showTemporaryStatus(_ message: String) {
        statusClearTask?.cancel()
        statusMessage = message
        statusClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            if self?.statusMessage == message {
                self?.statusMessage = nil
            }
        }
    }

    private static func makeDefaultExportOptions(from settings: AppSettings) -> ExportOptions {
        ExportOptions(
            codec: settings.defaultCodec,
            maxTotalSizeMB: settings.defaultMaxTotalSizeMB > 0 ? settings.defaultMaxTotalSizeMB : nil,
            muteAudio: settings.defaultMuteAudio,
            jpegQuality: settings.defaultJPEGQuality,
            keepOriginals: settings.defaultKeepOriginals
        )
    }

    private static func makeSessionDirectoryURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DashCutSessions", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
    }
}
