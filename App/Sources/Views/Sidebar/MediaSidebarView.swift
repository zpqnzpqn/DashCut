import AppKit
import DashCutCore
import SwiftUI
import UniformTypeIdentifiers

/// Left sidebar hosting imported video clips (with drag-and-drop & reordering)
/// and captured evidence frames (with thumbnail preview, edited indicator, and selection).
@MainActor
struct MediaSidebarView: View {
    let clips: [VideoClip]
    let capturedFrames: [CapturedFrame]
    let frameImages: [UUID: NSImage]
    let selectedClipID: UUID?
    let selectedFrameID: UUID?
    let isImportingVideos: Bool

    let onImportVideosButton: () -> Void
    let onDropVideoURLs: ([URL]) -> Void
    let onSelectClip: (VideoClip) -> Void
    let onMoveClips: (IndexSet, Int) -> Void
    let onRemoveClip: (UUID) -> Void
    let onSelectFrame: (CapturedFrame) -> Void
    let onRemoveFrame: (UUID) -> Void

    @State private var isDropTargeted: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            List {
                clipsSection
                capturedFramesSection
            }
            .listStyle(.sidebar)

            Divider()

            importFooterBar
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers: providers)
        }
    }

    // MARK: - Section 1: Imported Video Clips

    private var clipsSection: some View {
        Section {
            if clips.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("尚未匯入影片")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("拖放 MP4 / MOV / TS 至此，或點擊下方「匯入影片」")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
            } else {
                ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                    clipRow(clip: clip, index: index + 1)
                }
                .onMove(perform: onMoveClips)
            }
        } header: {
            HStack {
                Label("影片片段 (\(clips.count))", systemImage: "film.stack")
                Spacer()
                if isImportingVideos {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
    }

    private func clipRow(clip: VideoClip, index: Int) -> some View {
        let isSelected = selectedClipID == clip.id

        return HStack(spacing: 8) {
            Text("\(index)")
                .font(.caption2.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18, height: 18)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))

            VStack(alignment: .leading, spacing: 3) {
                Text(clip.originalURL.lastPathComponent)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 5) {
                    Text(formatDuration(clip.durationSeconds))
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.quaternary, in: Capsule())

                    if clip.fps > 0 {
                        Text(String(format: "%.0ffps", clip.fps))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if clip.naturalWidth > 0 && clip.naturalHeight > 0 {
                        Text("\(clip.naturalWidth)×\(clip.naturalHeight)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            Spacer(minLength: 4)

            Button(role: .destructive) {
                onRemoveClip(clip.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("移除此影片片段 (選取後可按 ⌫ / ⌦)")
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .background(
            isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectClip(clip)
        }
    }

    // MARK: - Section 2: Captured Evidence Frames

    private var capturedFramesSection: some View {
        Section {
            if capturedFrames.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("尚未擷取證據影格")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("在時間軸按 C 抓圖後，點擊縮圖即可進行車牌放大與標註")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
            } else {
                ForEach(Array(capturedFrames.enumerated()), id: \.element.id) { index, frame in
                    capturedFrameRow(frame: frame, index: index + 1)
                }
            }
        } header: {
            Label("證據影格 (\(capturedFrames.count))", systemImage: "photo.on.rectangle.angled")
        }
    }

    private func capturedFrameRow(frame: CapturedFrame, index: Int) -> some View {
        let isSelected = selectedFrameID == frame.id
        let thumbImage = frameImages[frame.id]

        return HStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let thumbImage {
                        Image(nsImage: thumbImage)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.18))
                            .overlay {
                                Image(systemName: "photo")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                    }
                }
                .frame(width: 64, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor : Color.primary.opacity(0.12),
                            lineWidth: isSelected ? 2 : 1
                        )
                )

                Text("#\(index)")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.black.opacity(0.72), in: Capsule())
                    .padding(3)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(formatDuration(frame.timestampSeconds))
                        .font(.caption.monospacedDigit().weight(.medium))

                    if frame.edits.hasEdits {
                        Text("已標註")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor, in: Capsule())
                    }
                }

                Text("\(frame.pixelWidth)×\(frame.pixelHeight)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button(role: .destructive) {
                onRemoveFrame(frame.id)
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("刪除此證據影格 (選取後可按 ⌫ / ⌦)")
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .background(
            isSelected ? Color.accentColor.opacity(0.14) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelectFrame(frame)
        }
    }

    // MARK: - Footer Bar

    private var importFooterBar: some View {
        HStack {
            Button(action: onImportVideosButton) {
                Label("匯入影片", systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(isImportingVideos)
            .help("匯入影片 (⌘O)")
        }
        .padding(10)
        .background(.bar)
    }

    // MARK: - Helpers

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        let validProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !validProviders.isEmpty else { return false }

        let collected = DropURLCollector()
        let group = DispatchGroup()

        for provider in validProviders {
            group.enter()
            provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                if let data,
                   let url = URL(dataRepresentation: data, relativeTo: nil),
                   url.isFileURL {
                    collected.append(url)
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            let urls = collected.urls
            guard !urls.isEmpty else { return }
            MainActor.assumeIsolated {
                onDropVideoURLs(urls)
            }
        }
        return true
    }

    private func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let totalSeconds = Int(seconds.rounded(.down))
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        let tenths = Int(((seconds - Double(totalSeconds)) * 10).rounded(.down))
        if mins >= 60 {
            let hours = mins / 60
            let remMins = mins % 60
            return String(format: "%d:%02d:%02d", hours, remMins, secs)
        }
        return String(format: "%02d:%02d.%d", mins, secs, max(0, min(9, tenths)))
    }
}

/// Thread-safe accumulator for file URLs dropped via `NSItemProvider`.
private final class DropURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        storage.append(url)
        lock.unlock()
    }

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
