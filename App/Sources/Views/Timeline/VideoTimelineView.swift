import AppKit
import AVFoundation
import AVKit
import DashCutCore
import ImageIO
import SwiftUI

/// Pure SwiftUI dashcam video timeline workspace with pixel-sharp loupe inspection,
/// dual-handle trim scrubber, frame-accurate transport controls, and captured-frame filmstrip.
@MainActor
struct VideoTimelineView: View {
    let player: AVPlayer
    let clips: [VideoClip]
    let capturedFrames: [CapturedFrame]
    @Binding var currentTime: Double
    let totalDuration: Double
    @Binding var trimStart: Double
    @Binding var trimEnd: Double
    let pausedPreviewImage: CGImage?
    let isExtractingFrame: Bool

    let onSeek: (Double) -> Void
    let onStepFrames: (Int) -> Void
    let onTogglePlayPause: () -> Void
    let onSetTrimStart: () -> Void
    let onSetTrimEnd: () -> Void
    let onCaptureFrame: () -> Void
    let onSelectCapturedFrame: (CapturedFrame) -> Void
    let onImportVideos: () -> Void

    @State private var isPlaying: Bool = false
    @State private var isLoupeEnabled: Bool = false
    @State private var loupeZoomFactor: CGFloat = 3.0
    @State private var hoverLocation: CGPoint?
    @State private var isViewVisible: Bool = false

    private static let canvasBackground = Color(nsColor: .underPageBackgroundColor)
    private static let panelBackground = Color(nsColor: .controlBackgroundColor)
    private static let filmstripBackground = Color(nsColor: .windowBackgroundColor)
    private static let loupeSize = CGSize(width: 216, height: 156)

    init(
        player: AVPlayer,
        clips: [VideoClip],
        capturedFrames: [CapturedFrame],
        currentTime: Binding<Double>,
        totalDuration: Double,
        trimStart: Binding<Double>,
        trimEnd: Binding<Double>,
        pausedPreviewImage: CGImage?,
        isExtractingFrame: Bool,
        onSeek: @escaping (Double) -> Void,
        onStepFrames: @escaping (Int) -> Void,
        onTogglePlayPause: @escaping () -> Void,
        onSetTrimStart: @escaping () -> Void,
        onSetTrimEnd: @escaping () -> Void,
        onCaptureFrame: @escaping () -> Void,
        onSelectCapturedFrame: @escaping (CapturedFrame) -> Void,
        onImportVideos: @escaping () -> Void
    ) {
        self.player = player
        self.clips = clips
        self.capturedFrames = capturedFrames
        self._currentTime = currentTime
        self.totalDuration = totalDuration
        self._trimStart = trimStart
        self._trimEnd = trimEnd
        self.pausedPreviewImage = pausedPreviewImage
        self.isExtractingFrame = isExtractingFrame
        self.onSeek = onSeek
        self.onStepFrames = onStepFrames
        self.onTogglePlayPause = onTogglePlayPause
        self.onSetTrimStart = onSetTrimStart
        self.onSetTrimEnd = onSetTrimEnd
        self.onCaptureFrame = onCaptureFrame
        self.onSelectCapturedFrame = onSelectCapturedFrame
        self.onImportVideos = onImportVideos
    }

    private var activePosition: TimelinePosition? {
        TimelineMapper(clips: clips).map(timelineSeconds: currentTime)
    }

    var body: some View {
        VStack(spacing: 0) {
            videoCanvasSection
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            scrubberSection
                .background(Self.panelBackground)

            Divider()

            transportBarSection
                .background(Self.panelBackground)

            Divider()

            filmstripSection
                .background(Self.filmstripBackground)
        }
        .background(Self.canvasBackground)
        .background(
            TimelineKeyDownMonitor(isEnabled: isViewVisible && !clips.isEmpty) { event in
                handleKeyDown(event)
            }
        )
        .onAppear {
            isViewVisible = true
            isPlaying = player.timeControlStatus == .playing
        }
        .onDisappear {
            isViewVisible = false
        }
        .onReceive(
            player.publisher(for: \.timeControlStatus)
                .receive(on: RunLoop.main)
        ) { status in
            isPlaying = (status == .playing)
        }
    }

    // MARK: - Video Canvas & Empty State

    @ViewBuilder
    private var videoCanvasSection: some View {
        if clips.isEmpty {
            emptyImportCanvas
        } else {
            GeometryReader { geometry in
                let canvasSize = geometry.size
                let videoRect = fittedVideoRect(in: canvasSize)

                ZStack {
                    Self.canvasBackground

                    TimelinePlayerCanvas(player: player)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Top status HUD
                    VStack {
                        HStack(alignment: .center, spacing: 10) {
                            if let pos = activePosition {
                                clipInfoBadge(position: pos)
                            }

                            Spacer()

                            if isExtractingFrame {
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .controlSize(.small)
                                    Text("擷取高畫質影格中…")
                                        .font(.caption.weight(.medium))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.65), in: Capsule())
                                .environment(\.colorScheme, .dark)
                            }

                            timecodeBadge
                        }
                        .padding(12)

                        if isLoupeEnabled && pausedPreviewImage == nil {
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                Text("暫停影片以啟用像素放大鏡檢視車牌")
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.65), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1)
                            )
                        }

                        Spacer()
                    }
                    .allowsHitTesting(false)

                    // Pixel-sharp Loupe Overlay when paused & hovering over video frame
                    if isLoupeEnabled,
                       let previewImage = pausedPreviewImage,
                       let hover = hoverLocation,
                       videoRect.width > 1,
                       videoRect.height > 1,
                       videoRect.contains(hover) {
                        let normalized = CGPoint(
                            x: (hover.x - videoRect.minX) / videoRect.width,
                            y: (hover.y - videoRect.minY) / videoRect.height
                        )

                        // Subtle target indicator at the exact cursor position
                        Circle()
                            .strokeBorder(.yellow.opacity(0.9), lineWidth: 1.5)
                            .background(Circle().fill(.black.opacity(0.25)))
                            .frame(width: 14, height: 14)
                            .position(hover)
                            .allowsHitTesting(false)

                        FrameLoupeOverlay(
                            image: previewImage,
                            normalizedPoint: normalized,
                            zoomFactor: loupeZoomFactor,
                            size: Self.loupeSize
                        )
                        .position(loupeCenter(for: hover, in: canvasSize))
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let location):
                        hoverLocation = location
                    case .ended:
                        hoverLocation = nil
                    }
                }
            }
            .clipped()
        }
    }

    private var emptyImportCanvas: some View {
        ZStack {
            Self.canvasBackground

            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(width: 72, height: 72)

                    Image(systemName: "film.stack")
                        .font(.system(size: 30, weight: .regular))
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 6) {
                    Text("尚未匯入行車記錄器影片")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.primary)

                    Text("支援多段檔案自動串接時間軸，精準逐格檢視車牌並擷取舉證畫面")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                Button(action: onImportVideos) {
                    Label("匯入行車記錄器影片 (MP4 / MOV / .TS)", systemImage: "square.and.arrow.down")
                        .font(.body.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(36)
            .frame(maxWidth: 480)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: .separatorColor),
                        style: StrokeStyle(lineWidth: 1.25, dash: [7, 6])
                    )
            )
            .padding(24)
        }
    }

    private func clipInfoBadge(position: TimelinePosition) -> some View {
        let clip = position.clip
        return HStack(spacing: 6) {
            Image(systemName: "video.fill")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.72))

            Text(clip.originalURL.lastPathComponent)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 220, alignment: .leading)

            if clips.count > 1 {
                Text("(\(position.clipIndex + 1)/\(clips.count))")
                    .foregroundStyle(.white.opacity(0.65))
            }

            if clip.naturalWidth > 0 && clip.naturalHeight > 0 {
                Text("·")
                    .foregroundStyle(.white.opacity(0.45))
                Text("\(clip.naturalWidth)×\(clip.naturalHeight)")
                    .foregroundStyle(.white.opacity(0.75))
            }

            if clip.fps > 0 {
                Text("·")
                    .foregroundStyle(.white.opacity(0.45))
                Text(String(format: "%.0ffps", clip.fps))
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.65), in: Capsule())
    }

    private var timecodeBadge: some View {
        HStack(spacing: 4) {
            Text(TimelineTimeFormatter.format(currentTime))
                .foregroundStyle(.white)
            Text("/")
                .foregroundStyle(.white.opacity(0.45))
            Text(TimelineTimeFormatter.format(totalDuration))
                .foregroundStyle(.white.opacity(0.72))
        }
        .font(.system(.caption, design: .monospaced).weight(.medium))
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.black.opacity(0.65), in: Capsule())
    }

    private func fittedVideoRect(in containerSize: CGSize) -> CGRect {
        guard containerSize.width > 0, containerSize.height > 0 else { return .zero }

        let aspectRatio: CGFloat
        if let img = pausedPreviewImage, img.width > 0, img.height > 0 {
            aspectRatio = CGFloat(img.width) / CGFloat(img.height)
        } else if let clip = activePosition?.clip, clip.naturalWidth > 0, clip.naturalHeight > 0 {
            aspectRatio = CGFloat(clip.naturalWidth) / CGFloat(clip.naturalHeight)
        } else {
            aspectRatio = 16.0 / 9.0
        }

        let containerAspect = containerSize.width / containerSize.height
        let fittedSize: CGSize
        if containerAspect > aspectRatio {
            let h = containerSize.height
            fittedSize = CGSize(width: h * aspectRatio, height: h)
        } else {
            let w = containerSize.width
            fittedSize = CGSize(width: w, height: w / aspectRatio)
        }

        return CGRect(
            x: (containerSize.width - fittedSize.width) / 2.0,
            y: (containerSize.height - fittedSize.height) / 2.0,
            width: fittedSize.width,
            height: fittedSize.height
        )
    }

    private func loupeCenter(for cursor: CGPoint, in canvasSize: CGSize) -> CGPoint {
        let halfW = Self.loupeSize.width / 2.0
        let halfH = Self.loupeSize.height / 2.0
        let margin: CGFloat = 14.0
        let cursorOffset: CGFloat = 22.0

        var x = cursor.x + halfW + cursorOffset
        if x + halfW + margin > canvasSize.width {
            x = cursor.x - halfW - cursorOffset
        }

        var y = cursor.y - halfH - cursorOffset
        if y - halfH - margin < 0 {
            y = cursor.y + halfH + cursorOffset
        }

        let clampedX = min(max(halfW + margin, x), max(halfW + margin, canvasSize.width - halfW - margin))
        let clampedY = min(max(halfH + margin, y), max(halfH + margin, canvasSize.height - halfH - margin))
        return CGPoint(x: clampedX, y: clampedY)
    }

    // MARK: - Scrubber Section

    private var scrubberSection: some View {
        VStack(spacing: 6) {
            HStack {
                HStack(spacing: 4) {
                    Text("起點")
                        .foregroundStyle(.secondary)
                    Text(TimelineTimeFormatter.format(trimStart))
                        .foregroundStyle(.primary)
                }

                Spacer()

                HStack(spacing: 8) {
                    Text("目前 \(TimelineTimeFormatter.format(currentTime))")
                        .foregroundStyle(.primary)
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text("裁切長度 \(TimelineTimeFormatter.format(max(0, trimEnd - trimStart)))")
                        .foregroundStyle(Color.accentColor)
                }

                Spacer()

                HStack(spacing: 4) {
                    Text("終點")
                        .foregroundStyle(.secondary)
                    Text(TimelineTimeFormatter.format(trimEnd))
                        .foregroundStyle(.primary)
                }
            }
            .font(.system(size: 11, design: .monospaced))
            .monospacedDigit()

            DualHandleTrimScrubber(
                clips: clips,
                capturedFrames: capturedFrames,
                currentTime: $currentTime,
                totalDuration: totalDuration,
                trimStart: $trimStart,
                trimEnd: $trimEnd,
                onSeek: onSeek
            )
            .frame(height: 36)
            .disabled(clips.isEmpty || totalDuration <= 0)
            .opacity(clips.isEmpty ? 0.45 : 1.0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Transport Bar Section

    private var transportBarSection: some View {
        HStack(spacing: 10) {
            // Trim In / Out controls
            HStack(spacing: 6) {
                Button(action: onSetTrimStart) {
                    Label("設起點 (I)", systemImage: "bracket.square.left")
                        .font(.callout)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(clips.isEmpty)
                .help("將目前時間設為裁切起點 (I)")

                Button(action: onSetTrimEnd) {
                    Label("設終點 (O)", systemImage: "bracket.square.right")
                        .font(.callout)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(clips.isEmpty)
                .help("將目前時間設為裁切終點 (O)")
            }

            Spacer(minLength: 8)

            // Playback & Frame-Stepping controls
            HStack(spacing: 4) {
                Button {
                    onStepFrames(-5)
                } label: {
                    Text("-5f")
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .frame(minWidth: 32)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(clips.isEmpty)
                .help("倒退 5 格 (⇧←)")

                Button {
                    onStepFrames(-1)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "backward.frame.fill")
                            .font(.caption2)
                        Text("-1f")
                            .font(.system(.caption, design: .monospaced).weight(.medium))
                    }
                    .frame(minWidth: 44)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(clips.isEmpty)
                .help("上一格 (←)")

                Button(action: onTogglePlayPause) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.body.weight(.semibold))
                        .frame(width: 34, height: 18)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(clips.isEmpty)
                .help(isPlaying ? "暫停 (Space)" : "播放 (Space)")

                Button {
                    onStepFrames(1)
                } label: {
                    HStack(spacing: 3) {
                        Text("+1f")
                            .font(.system(.caption, design: .monospaced).weight(.medium))
                        Image(systemName: "forward.frame.fill")
                            .font(.caption2)
                    }
                    .frame(minWidth: 44)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(clips.isEmpty)
                .help("下一格 (→)")

                Button {
                    onStepFrames(5)
                } label: {
                    Text("+5f")
                        .font(.system(.caption, design: .monospaced).weight(.medium))
                        .frame(minWidth: 32)
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(clips.isEmpty)
                .help("前進 5 格 (⇧→)")
            }

            Spacer(minLength: 8)

            // Loupe & Primary Capture Action
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Toggle(isOn: $isLoupeEnabled) {
                        Label("放大鏡", systemImage: "magnifyingglass")
                            .font(.callout)
                    }
                    .toggleStyle(.button)
                    .controlSize(.regular)
                    .disabled(clips.isEmpty)
                    .help("開關像素放大鏡，於暫停畫面檢視車牌清晰度 (L)")

                    if isLoupeEnabled {
                        Button {
                            cycleLoupeZoom()
                        } label: {
                            Text(String(format: "%.0f×", loupeZoomFactor))
                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                .frame(minWidth: 26)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .help("切換放大倍率 (2× / 3× / 5×)")
                    }
                }

                Button(action: onCaptureFrame) {
                    HStack(spacing: 6) {
                        if isExtractingFrame {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "camera.fill")
                        }
                        Text("抓圖加入證據 (C)")
                            .fontWeight(.semibold)
                    }
                    .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(clips.isEmpty || isExtractingFrame)
                .help("擷取目前影格並加入舉證照片清單 (C)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func cycleLoupeZoom() {
        switch loupeZoomFactor {
        case ..<2.5:
            loupeZoomFactor = 3.0
        case 2.5..<4.0:
            loupeZoomFactor = 5.0
        default:
            loupeZoomFactor = 2.0
        }
    }

    // MARK: - Keyboard Shortcuts

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard !clips.isEmpty else { return event }

        let disallowedModifiers: NSEvent.ModifierFlags = [.command, .option, .control]
        if !event.modifierFlags.intersection(disallowedModifiers).isEmpty {
            return event
        }

        let isShift = event.modifierFlags.contains(.shift)

        switch event.keyCode {
        case 49: // Space
            onTogglePlayPause()
            return nil
        case 123: // Left Arrow
            onStepFrames(isShift ? -5 : -1)
            return nil
        case 124: // Right Arrow
            onStepFrames(isShift ? 5 : 1)
            return nil
        default:
            break
        }

        guard let key = event.charactersIgnoringModifiers?.lowercased() else {
            return event
        }

        switch key {
        case "i":
            onSetTrimStart()
            return nil
        case "o":
            onSetTrimEnd()
            return nil
        case "c":
            if !isExtractingFrame {
                onCaptureFrame()
            }
            return nil
        case "l":
            isLoupeEnabled.toggle()
            return nil
        default:
            return event
        }
    }

    // MARK: - Bottom Captured Frames Filmstrip

    private var filmstripSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("已擷取證據影格 (\(capturedFrames.count))", systemImage: "photo.on.rectangle.angled")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if !capturedFrames.isEmpty {
                    Text("點擊縮圖立即進行裁切與標註")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 16)

            if capturedFrames.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .foregroundStyle(.tertiary)
                    Text("尚無擷取影格 — 暫停於清晰車牌畫面後，按 C 或點擊「抓圖加入證據」")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(Array(capturedFrames.enumerated()), id: \.element.id) { index, frame in
                            CapturedFrameThumbnailCard(
                                frame: frame,
                                index: index + 1,
                                onSelect: { onSelectCapturedFrame(frame) }
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
            }
        }
        .padding(.top, 8)
    }
}

// MARK: - AVPlayerView Wrapper (No Floating Controls)

@MainActor
private struct TimelinePlayerCanvas: NSViewRepresentable {
    let player: AVPlayer
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.allowsPictureInPicturePlayback = false
        view.updatesNowPlayingInfoCenter = false
        view.wantsLayer = true
        applyAdaptiveBackground(to: view)
        view.player = player
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        _ = colorScheme
        applyAdaptiveBackground(to: nsView)
    }

    private func applyAdaptiveBackground(to view: AVPlayerView) {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NSColor.underPageBackgroundColor.cgColor
        }
    }
}

// MARK: - Dual-Handle Trim Scrubber

@MainActor
private struct DualHandleTrimScrubber: View {
    let clips: [VideoClip]
    let capturedFrames: [CapturedFrame]
    @Binding var currentTime: Double
    let totalDuration: Double
    @Binding var trimStart: Double
    @Binding var trimEnd: Double
    let onSeek: (Double) -> Void

    private let handleWidth: CGFloat = 14
    private let trackHeight: CGFloat = 24

    private var safeDuration: Double {
        max(0.001, totalDuration)
    }

    private var minTrimGap: Double {
        min(0.1, safeDuration)
    }

    var body: some View {
        GeometryReader { geometry in
            let totalWidth = max(1, geometry.size.width)
            let trackWidth = max(1, totalWidth - handleWidth * 2)
            let mapper = TimelineMapper(clips: clips)

            let startFraction = clampedFraction(trimStart / safeDuration)
            let endFraction = clampedFraction(trimEnd / safeDuration)
            let playheadFraction = clampedFraction(currentTime / safeDuration)

            let startX = handleWidth + startFraction * trackWidth
            let endX = handleWidth + endFraction * trackWidth
            let playheadX = handleWidth + playheadFraction * trackWidth

            ZStack(alignment: .leading) {
                // 1. Multi-clip track background with clip boundaries
                clipTrackBackground(mapper: mapper, trackWidth: trackWidth)
                    .frame(width: trackWidth, height: trackHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .offset(x: handleWidth)

                // 2. Dimmed excluded regions outside [trimStart, trimEnd]
                if startFraction > 0 {
                    Rectangle()
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.62))
                        .frame(width: startFraction * trackWidth, height: trackHeight)
                        .clipShape(
                            UnevenRoundedRectangle(
                                topLeadingRadius: 6,
                                bottomLeadingRadius: 6,
                                bottomTrailingRadius: 0,
                                topTrailingRadius: 0
                            )
                        )
                        .offset(x: handleWidth)
                        .allowsHitTesting(false)
                }

                if endFraction < 1 {
                    let trailingWidth = (1 - endFraction) * trackWidth
                    Rectangle()
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.62))
                        .frame(width: trailingWidth, height: trackHeight)
                        .clipShape(
                            UnevenRoundedRectangle(
                                topLeadingRadius: 0,
                                bottomLeadingRadius: 0,
                                bottomTrailingRadius: 6,
                                topTrailingRadius: 6
                            )
                        )
                        .offset(x: endX)
                        .allowsHitTesting(false)
                }

                // 3. Active trim window highlight & top/bottom rails
                let activeWidth = max(0, endX - startX)
                ZStack {
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.16))
                    VStack {
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(height: 2.5)
                        Spacer()
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(height: 2.5)
                    }
                }
                .frame(width: activeWidth, height: trackHeight)
                .offset(x: startX)
                .allowsHitTesting(false)

                // 4. Captured frame markers along the track
                ForEach(capturedFrames) { frame in
                    let frac = clampedFraction(frame.timestampSeconds / safeDuration)
                    let markerX = handleWidth + frac * trackWidth
                    Rectangle()
                        .fill(Color.orange)
                        .frame(width: 5, height: 5)
                        .rotationEffect(.degrees(45))
                        .position(x: markerX, y: geometry.size.height / 2.0 + trackHeight / 2.0 - 4)
                        .allowsHitTesting(false)
                }

                // 5. Scrubbing hit target across the track
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .frame(width: trackWidth, height: geometry.size.height)
                    .offset(x: handleWidth)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let fraction = clampedFraction(value.location.x / trackWidth)
                                let newTime = fraction * totalDuration
                                currentTime = newTime
                                onSeek(newTime)
                            }
                    )

                // 6. Left trim handle (trimStart)
                trimHandleView(isLeading: true)
                    .frame(width: handleWidth, height: trackHeight + 4)
                    .position(x: startX - handleWidth / 2.0, y: geometry.size.height / 2.0)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("scrubberSpace"))
                            .onChanged { value in
                                let fraction = clampedFraction((value.location.x - handleWidth) / trackWidth)
                                let maxAllowed = max(0, trimEnd - minTrimGap)
                                let newStart = min(max(0, fraction * totalDuration), maxAllowed)
                                trimStart = newStart
                                currentTime = newStart
                                onSeek(newStart)
                            }
                    )

                // 7. Right trim handle (trimEnd)
                trimHandleView(isLeading: false)
                    .frame(width: handleWidth, height: trackHeight + 4)
                    .position(x: endX + handleWidth / 2.0, y: geometry.size.height / 2.0)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named("scrubberSpace"))
                            .onChanged { value in
                                let fraction = clampedFraction((value.location.x - handleWidth) / trackWidth)
                                let minAllowed = min(totalDuration, trimStart + minTrimGap)
                                let newEnd = max(min(totalDuration, fraction * totalDuration), minAllowed)
                                trimEnd = newEnd
                                currentTime = newEnd
                                onSeek(newEnd)
                            }
                    )

                // 8. Playhead needle
                VStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.primary)
                        .frame(width: 8, height: 6)
                    Rectangle()
                        .fill(Color.primary)
                        .frame(width: 2, height: trackHeight + 4)
                }
                .shadow(color: .black.opacity(0.25), radius: 1.5, x: 0, y: 1)
                .position(x: playheadX, y: geometry.size.height / 2.0 - 1)
                .allowsHitTesting(false)
            }
            .coordinateSpace(name: "scrubberSpace")
        }
    }

    private func clipTrackBackground(mapper: TimelineMapper, trackWidth: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Color.primary.opacity(0.08)

            ForEach(Array(clips.enumerated()), id: \.element.id) { index, _ in
                if let range = mapper.clipRange(forClipIndex: index) {
                    let startX = clampedFraction(range.lowerBound / safeDuration) * trackWidth
                    let endX = clampedFraction(range.upperBound / safeDuration) * trackWidth
                    let segWidth = max(1, endX - startX)

                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(
                                index.isMultiple(of: 2)
                                    ? Color.primary.opacity(0.09)
                                    : Color.primary.opacity(0.15)
                            )

                        if segWidth >= 34 {
                            Text("#\(index + 1)")
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 5)
                        }

                        if index > 0 {
                            Rectangle()
                                .fill(Color(nsColor: .separatorColor))
                                .frame(width: 1)
                        }
                    }
                    .frame(width: segWidth, height: trackHeight)
                    .offset(x: startX)
                }
            }
        }
    }

    private func trimHandleView(isLeading: Bool) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: isLeading ? 5 : 1,
            bottomLeadingRadius: isLeading ? 5 : 1,
            bottomTrailingRadius: isLeading ? 1 : 5,
            topTrailingRadius: isLeading ? 1 : 5
        )
        return ZStack {
            shape
                .fill(Color.accentColor)
            VStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 3, height: 1.5)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func clampedFraction(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0.0), 1.0)
    }
}

// MARK: - Captured Frame Filmstrip Card

@MainActor
private struct CapturedFrameThumbnailCard: View {
    let frame: CapturedFrame
    let index: Int
    let onSelect: () -> Void

    @State private var thumbnail: CGImage?
    @State private var isHovering: Bool = false

    var body: some View {
        Button(action: onSelect) {
            ZStack {
                Color(nsColor: .underPageBackgroundColor)

                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1.0)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                }

                // Top-left index & top-right edit indicator
                VStack {
                    HStack {
                        Text("#\(index)")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.65), in: Capsule())

                        Spacer()

                        if frame.edits != .empty {
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.yellow)
                                .shadow(color: .black.opacity(0.6), radius: 2)
                        }
                    }

                    Spacer()

                    HStack {
                        Spacer()
                        Text(TimelineTimeFormatter.format(frame.timestampSeconds))
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                .padding(5)
            }
            .frame(width: 112, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHovering ? Color.accentColor : Color(nsColor: .separatorColor),
                        lineWidth: isHovering ? 2 : 1
                    )
            )
            .shadow(color: .black.opacity(isHovering ? 0.35 : 0.12), radius: isHovering ? 6 : 2, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovering = hovering
        }
        .task(id: frame.imageURL) {
            thumbnail = await Self.loadThumbnail(from: frame.imageURL, maxPixelSize: 280)
        }
        .help("點擊編輯影格 #\(index) (\(TimelineTimeFormatter.format(frame.timestampSeconds)))")
    }

    private static func loadThumbnail(from url: URL, maxPixelSize: Int) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                return nil
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }.value
    }
}

// MARK: - Timecode Formatting Helper

private enum TimelineTimeFormatter {
    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else {
            return "00:00.00"
        }
        let totalCentiseconds = Int((seconds * 100.0).rounded())
        let centiseconds = totalCentiseconds % 100
        let totalSecs = totalCentiseconds / 100
        let secs = totalSecs % 60
        let totalMins = totalSecs / 60
        let mins = totalMins % 60
        let hours = totalMins / 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d.%02d", hours, mins, secs, centiseconds)
        } else {
            return String(format: "%02d:%02d.%02d", mins, secs, centiseconds)
        }
    }
}

// MARK: - Local KeyDown Monitor (Guarded against NSTextView / WKWebView)

@MainActor
private struct TimelineKeyDownMonitor: NSViewRepresentable {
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
