import Foundation

/// Orchestrates exporting a complete violation case folder:
/// annotated JPEG frames first, exact image byte accounting, remaining video size budget
/// calculation, merged/trimmed MP4 export, `info.txt` generation, and portal validation.
public final class CaseExporter: CaseExporting, Sendable {
    public static let bytesPerMegabyte: Double = 1_048_576.0
    public static let budgetSafetyFactor: Double = 0.96
    public static let minimumVideoBudgetBytes: Int64 = 512_000

    private let videoEngine: any VideoEngineProtocol
    private let imageRenderer: any ImageRendering

    public init(
        videoEngine: any VideoEngineProtocol,
        imageRenderer: any ImageRendering
    ) {
        self.videoEngine = videoEngine
        self.imageRenderer = imageRenderer
    }

    /// Computes the remaining video byte budget after accounting for exported JPEG frames.
    public static func computeVideoBudgetBytes(
        optionsMaxTotalSizeMB: Double?,
        portalMaxTotalSizeMB: Double?,
        totalImagesBytes: Int64
    ) -> Int64? {
        let effectiveMaxMB: Double?
        switch (optionsMaxTotalSizeMB, portalMaxTotalSizeMB) {
        case let (opt?, portal?):
            effectiveMaxMB = min(opt, portal)
        case let (opt?, nil):
            effectiveMaxMB = opt
        case let (nil, portal?):
            effectiveMaxMB = portal
        case (nil, nil):
            effectiveMaxMB = nil
        }

        guard let effectiveMaxMB, effectiveMaxMB > 0 else {
            return nil
        }

        let maxTotalBytes = effectiveMaxMB * bytesPerMegabyte
        let safeTotalBytes = Int64(maxTotalBytes * budgetSafetyFactor)
        return max(minimumVideoBudgetBytes, safeTotalBytes - totalImagesBytes)
    }

    public func exportCase(
        clips: [VideoClip],
        frames: [CapturedFrame],
        caseData: ViolationCase,
        options: ExportOptions,
        portal: (any ReportPortalAdapter)?,
        outputRootURL: URL,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> ExportResult {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: outputRootURL, withIntermediateDirectories: true)

        // 1. Create unique case subfolder under outputRootURL.
        let baseName = CaseNaming.folderName(for: caseData)
        let caseFolderURL = CaseNaming.uniqueFolderURL(
            root: outputRootURL,
            baseName: baseName,
            fileManager: fileManager
        )
        try fileManager.createDirectory(at: caseFolderURL, withIntermediateDirectories: true)
        onProgress?(0.02)

        // 2. Export all frames FIRST via imageRenderer.renderJPEG(...).
        var imageURLs: [URL] = []
        var originalImageURLs: [URL] = []
        var totalImagesBytes: Int64 = 0

        let originalsDirectoryURL: URL?
        if options.keepOriginals && !frames.isEmpty {
            let dir = caseFolderURL.appendingPathComponent("originals", isDirectory: true)
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            originalsDirectoryURL = dir
        } else {
            originalsDirectoryURL = nil
        }

        let maxImageBytes: Int? = options.maxImageSizeMB > 0
            ? Int(options.maxImageSizeMB * Self.bytesPerMegabyte)
            : nil

        let timestampFormatter = DateFormatter()
        timestampFormatter.locale = Locale(identifier: "en_US_POSIX")
        timestampFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        let frameProgressSpan: Double = clips.isEmpty ? 0.90 : 0.25

        for (index, frame) in frames.enumerated() {
            let timestampText: String? = frame.edits.showTimestampWatermark
                ? timestampFormatter.string(from: frame.capturedDate ?? caseData.violationDate)
                : nil

            let jpegData = try await imageRenderer.renderJPEG(
                frame: frame,
                timestampText: timestampText,
                quality: options.jpegQuality,
                maxBytes: maxImageBytes
            )

            let imageFilename = String(format: "%@_%02d.jpg", baseName, index + 1)
            let imageURL = caseFolderURL.appendingPathComponent(imageFilename)
            try jpegData.write(to: imageURL, options: .atomic)
            imageURLs.append(imageURL)

            // 3. Sum exact image byte counts.
            totalImagesBytes += Int64(jpegData.count)

            if let originalsDirectoryURL, fileManager.fileExists(atPath: frame.imageURL.path) {
                let ext = frame.imageURL.pathExtension.isEmpty ? "png" : frame.imageURL.pathExtension
                let originalFilename = String(format: "%@_%02d.%@", baseName, index + 1, ext)
                let destinationURL = originalsDirectoryURL.appendingPathComponent(originalFilename)
                if fileManager.fileExists(atPath: destinationURL.path) {
                    try fileManager.removeItem(at: destinationURL)
                }
                try fileManager.copyItem(at: frame.imageURL, to: destinationURL)
                originalImageURLs.append(destinationURL)
            }

            if !frames.isEmpty {
                let fraction = Double(index + 1) / Double(frames.count)
                onProgress?(0.02 + fraction * frameProgressSpan)
            }
        }

        // 4. Compute remaining videoBudgetBytes after exact image sizes are known.
        let videoBudgetBytes = Self.computeVideoBudgetBytes(
            optionsMaxTotalSizeMB: options.maxTotalSizeMB,
            portalMaxTotalSizeMB: portal?.maxTotalSizeMB,
            totalImagesBytes: totalImagesBytes
        )

        // 5. Export merged/trimmed video to <baseName>.mp4.
        var exportedVideoURL: URL?
        var videoBytes: Int64 = 0

        if !clips.isEmpty {
            let targetVideoURL = caseFolderURL.appendingPathComponent("\(baseName).mp4")
            let videoProgressStart = 0.02 + frameProgressSpan
            let videoProgressSpan = 0.95 - videoProgressStart

            let producedURL = try await videoEngine.exportMergedVideo(
                clips: clips,
                options: options,
                videoBudgetBytes: videoBudgetBytes,
                outputURL: targetVideoURL,
                onProgress: { progress in
                    onProgress?(videoProgressStart + progress.fractionCompleted * videoProgressSpan)
                }
            )
            exportedVideoURL = producedURL

            if let attrs = try? fileManager.attributesOfItem(atPath: producedURL.path),
               let sizeNumber = attrs[.size] as? NSNumber {
                videoBytes = sizeNumber.int64Value
            }
        }

        let evidenceTotalBytes = totalImagesBytes + videoBytes

        // 6. Write info.txt and run portal validation.
        let infoFileURL = caseFolderURL.appendingPathComponent("info.txt")
        let summaryText = CaseNaming.formatCaseSummary(caseData: caseData, portal: portal)
        try summaryText.write(to: infoFileURL, atomically: true, encoding: .utf8)

        let evidenceFileCount = imageURLs.count + (exportedVideoURL != nil ? 1 : 0)
        var warnings: [String] = []
        if let portal {
            let issues = portal.validate(
                caseData: caseData,
                fileCount: evidenceFileCount,
                totalBytes: evidenceTotalBytes
            )
            warnings.append(contentsOf: issues.map(\.message))
        }

        onProgress?(1.0)

        // 7. Return ExportResult.
        return ExportResult(
            caseFolderURL: caseFolderURL,
            videoURL: exportedVideoURL,
            imageURLs: imageURLs,
            originalImageURLs: originalImageURLs,
            infoFileURL: infoFileURL,
            totalBytes: evidenceTotalBytes,
            warnings: warnings
        )
    }
}
