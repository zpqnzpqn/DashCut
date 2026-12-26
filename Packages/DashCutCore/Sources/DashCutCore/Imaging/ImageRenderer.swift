import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Errors produced by `ImageRenderer`.
public enum ImageRenderingError: Error, LocalizedError, Sendable, Equatable {
    case failedToLoadImage(URL)
    case invalidImageDimensions
    case failedToCreateContext
    case failedToRenderImage
    case failedToEncodeJPEG
    case exceedsMaxBytes(actual: Int, limit: Int)

    public var errorDescription: String? {
        switch self {
        case .failedToLoadImage(let url):
            return "Failed to load source image at \(url.path)."
        case .invalidImageDimensions:
            return "Source image has invalid dimensions."
        case .failedToCreateContext:
            return "Failed to create offscreen sRGB rendering context."
        case .failedToRenderImage:
            return "Failed to render final image."
        case .failedToEncodeJPEG:
            return "Failed to encode rendered image as JPEG."
        case .exceedsMaxBytes(let actual, let limit):
            return "Encoded JPEG (\(actual) bytes) exceeds the maximum budget (\(limit) bytes)."
        }
    }
}

/// Offscreen non-destructive image renderer backed by a reusable `CIContext` and 1x sRGB `CGContext`.
public actor ImageRenderer: ImageRendering {
    private let ciContext: CIContext
    private let sRGBColorSpace: CGColorSpace

    public init() {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        self.sRGBColorSpace = colorSpace
        self.ciContext = CIContext(options: [
            .workingColorSpace: colorSpace,
            .outputColorSpace: colorSpace,
            .useSoftwareRenderer: false
        ])
    }

    // MARK: - Public API

    /// Renders a `CapturedFrame` from disk with its non-destructive `edits` into a size-bounded JPEG.
    public func renderJPEG(
        frame: CapturedFrame,
        timestampText: String? = nil,
        quality: Double = 0.90,
        maxBytes: Int? = 4 * 1024 * 1024
    ) async throws -> Data {
        let sourceImage = try loadCGImage(from: frame.imageURL)
        return try renderJPEG(
            sourceImage: sourceImage,
            edits: frame.edits,
            timestampText: timestampText,
            quality: quality,
            maxBytes: maxBytes
        )
    }

    /// Renders an in-memory `CGImage` with non-destructive `edits` into a size-bounded JPEG.
    public func renderJPEG(
        sourceImage: CGImage,
        edits: ImageEditState,
        timestampText: String? = nil,
        quality: Double = 0.90,
        maxBytes: Int? = 4 * 1024 * 1024
    ) throws -> Data {
        let rendered = try renderCGImage(
            sourceImage: sourceImage,
            edits: edits,
            timestampText: timestampText
        )
        return try encodeJPEGWithBudget(
            image: rendered,
            initialQuality: quality,
            maxBytes: maxBytes
        )
    }

    /// Executes the full non-destructive rendering pipeline and returns a 1x sRGB `CGImage`.
    public func renderCGImage(
        sourceImage: CGImage,
        edits: ImageEditState,
        timestampText: String? = nil
    ) throws -> CGImage {
        let sourceWidth = sourceImage.width
        let sourceHeight = sourceImage.height
        guard sourceWidth > 0, sourceHeight > 0 else {
            throw ImageRenderingError.invalidImageDimensions
        }

        let sourceSize = CGSize(width: sourceWidth, height: sourceHeight)
        let originalExtent = CGRect(origin: .zero, size: sourceSize)
        let originalCIImage = CIImage(cgImage: sourceImage)

        // 1. Apply privacy mosaics via CIPixellate masked to each mosaic rect.
        var workingCIImage = originalCIImage
        for mosaic in edits.mosaics {
            let clamped = mosaic.rect.clamped()
            guard clamped.width > 0, clamped.height > 0 else { continue }

            let mosaicPixelRect = AnnotationGeometry.pixelRect(
                from: clamped,
                imageSize: sourceSize,
                origin: .bottomLeft
            ).intersection(originalExtent)
            guard !mosaicPixelRect.isEmpty else { continue }

            let filter = CIFilter.pixellate()
            filter.inputImage = workingCIImage.clampedToExtent()
            filter.scale = Float(max(2.0, mosaic.blockScale))
            filter.center = CGPoint(x: mosaicPixelRect.midX, y: mosaicPixelRect.midY)

            if let pixellated = filter.outputImage {
                let maskedPatch = pixellated.cropped(to: mosaicPixelRect)
                workingCIImage = maskedPatch
                    .composited(over: workingCIImage)
                    .cropped(to: originalExtent)
            }
        }

        // 2. Apply cropRect with exact 1x integer pixel dimensions.
        let cropPixelRect: CGRect
        let effectiveCropRect: NormalizedRect?
        if let requestedCrop = edits.cropRect {
            let integerBottomLeft = AnnotationGeometry.integerPixelRect(
                from: requestedCrop,
                imageWidth: sourceWidth,
                imageHeight: sourceHeight,
                origin: .bottomLeft
            )
            cropPixelRect = integerBottomLeft
            effectiveCropRect = AnnotationGeometry.normalizedRect(
                from: integerBottomLeft,
                imageSize: sourceSize,
                origin: .bottomLeft
            )
        } else {
            cropPixelRect = originalExtent
            effectiveCropRect = nil
        }

        let outputWidth = Int(cropPixelRect.width)
        let outputHeight = Int(cropPixelRect.height)
        guard outputWidth > 0, outputHeight > 0 else {
            throw ImageRenderingError.invalidImageDimensions
        }

        let croppedCIImage = workingCIImage.cropped(to: cropPixelRect)
        guard let baseCGImage = ciContext.createCGImage(
            croppedCIImage,
            from: cropPixelRect,
            format: .RGBA8,
            colorSpace: sRGBColorSpace
        ) else {
            throw ImageRenderingError.failedToRenderImage
        }

        // 3. Render into a 1x sRGB CGContext (never NSBitmapImageRep).
        let context = try makeSRGBContext(width: outputWidth, height: outputHeight)
        let outputSize = CGSize(width: outputWidth, height: outputHeight)
        let outputBounds = CGRect(origin: .zero, size: outputSize)

        context.draw(baseCGImage, in: outputBounds)

        // 4. Draw shape annotations (highlight rectangles and arrows).
        for shape in edits.shapes {
            drawShape(
                shape,
                in: context,
                outputSize: outputSize,
                cropRect: effectiveCropRect
            )
        }

        // 5. Draw magnifier callouts (Lanczos upscale + optional unsharp mask + connector + bubble).
        for callout in edits.callouts {
            drawCallout(
                callout,
                originalCIImage: originalCIImage,
                sourceSize: sourceSize,
                in: context,
                outputSize: outputSize,
                cropRect: effectiveCropRect
            )
        }

        // 6. Optional crisp bottom-right timestamp watermark badge.
        if edits.showTimestampWatermark,
           let trimmedText = timestampText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedText.isEmpty {
            drawTimestampWatermark(trimmedText, in: context, outputSize: outputSize)
        }

        guard let finalImage = context.makeImage() else {
            throw ImageRenderingError.failedToRenderImage
        }
        return finalImage
    }

    // MARK: - Drawing Helpers

    private func drawShape(
        _ shape: ShapeAnnotation,
        in context: CGContext,
        outputSize: CGSize,
        cropRect: NormalizedRect?
    ) {
        let mappedStart = AnnotationGeometry.mapThroughCrop(shape.startPoint, cropRect: cropRect)
        let mappedEnd = AnnotationGeometry.mapThroughCrop(shape.endPoint, cropRect: cropRect)

        let p1 = AnnotationGeometry.pixelPoint(from: mappedStart, imageSize: outputSize, origin: .bottomLeft)
        let p2 = AnnotationGeometry.pixelPoint(from: mappedEnd, imageSize: outputSize, origin: .bottomLeft)
        let strokeColor = AnnotationGeometry.cgColor(for: shape.color)
        let lineWidth = CGFloat(max(1.0, shape.lineWidth))

        context.saveGState()
        defer { context.restoreGState() }

        context.setStrokeColor(strokeColor)
        context.setFillColor(strokeColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch shape.kind {
        case .rectangle:
            let rect = CGRect(
                x: min(p1.x, p2.x),
                y: min(p1.y, p2.y),
                width: abs(p2.x - p1.x),
                height: abs(p2.y - p1.y)
            )
            guard rect.width > 0 || rect.height > 0 else { return }
            context.stroke(rect)

        case .arrow:
            let headLength = max(lineWidth * 4.5, 14.0)
            let headPoints = AnnotationGeometry.arrowHeadPoints(
                from: p1,
                to: p2,
                headLength: headLength
            )
            if headPoints.count == 3 {
                let shaftEnd = AnnotationGeometry.arrowShaftEnd(
                    from: p1,
                    to: p2,
                    headLength: headLength
                )
                context.beginPath()
                context.move(to: p1)
                context.addLine(to: shaftEnd)
                context.strokePath()

                context.beginPath()
                context.move(to: headPoints[0])
                context.addLine(to: headPoints[1])
                context.addLine(to: headPoints[2])
                context.closePath()
                context.fillPath()
            } else {
                context.beginPath()
                context.move(to: p1)
                context.addLine(to: p2)
                context.strokePath()
            }
        }
    }

    private func drawCallout(
        _ callout: MagnifierCallout,
        originalCIImage: CIImage,
        sourceSize: CGSize,
        in context: CGContext,
        outputSize: CGSize,
        cropRect: NormalizedRect?
    ) {
        let clampedSource = callout.sourceRect.clamped()
        let clampedTarget = callout.targetRect.clamped()
        guard clampedSource.width > 0, clampedSource.height > 0,
              clampedTarget.width > 0, clampedTarget.height > 0 else {
            return
        }

        let sourceOriginalRect = AnnotationGeometry.pixelRect(
            from: clampedSource,
            imageSize: sourceSize,
            origin: .bottomLeft
        )
        guard sourceOriginalRect.width >= 1, sourceOriginalRect.height >= 1 else {
            return
        }

        let mappedSource = AnnotationGeometry.mapThroughCrop(clampedSource, cropRect: cropRect)
        let mappedTarget = AnnotationGeometry.mapThroughCrop(clampedTarget, cropRect: cropRect)

        let sourceCanvasRect = AnnotationGeometry.pixelRect(
            from: mappedSource,
            imageSize: outputSize,
            origin: .bottomLeft
        )
        let targetCanvasRect = AnnotationGeometry.pixelRect(
            from: mappedTarget,
            imageSize: outputSize,
            origin: .bottomLeft
        )
        guard targetCanvasRect.width >= 1, targetCanvasRect.height >= 1 else {
            return
        }

        // Extract source patch from original image, upscale cleanly with CILanczosScaleTransform.
        let scaleX = targetCanvasRect.width / sourceOriginalRect.width
        let scaleY = targetCanvasRect.height / sourceOriginalRect.height
        let uniformScale = max(scaleX, scaleY)

        let translatedPatch = originalCIImage
            .cropped(to: sourceOriginalRect)
            .transformed(by: CGAffineTransform(
                translationX: -sourceOriginalRect.minX,
                y: -sourceOriginalRect.minY
            ))
            .clampedToExtent()

        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = translatedPatch
        lanczos.scale = Float(uniformScale)
        lanczos.aspectRatio = 1.0

        guard var magnifiedCI = lanczos.outputImage else { return }

        let scaledWidth = sourceOriginalRect.width * uniformScale
        let scaledHeight = sourceOriginalRect.height * uniformScale
        let targetCropRect = CGRect(
            x: (scaledWidth - targetCanvasRect.width) / 2.0,
            y: (scaledHeight - targetCanvasRect.height) / 2.0,
            width: targetCanvasRect.width,
            height: targetCanvasRect.height
        )

        if callout.sharpenEnabled, callout.sharpenIntensity > 0 {
            let unsharp = CIFilter.unsharpMask()
            unsharp.inputImage = magnifiedCI.cropped(to: targetCropRect).clampedToExtent()
            unsharp.radius = 1.5
            unsharp.intensity = Float(callout.sharpenIntensity)
            if let sharpened = unsharp.outputImage {
                magnifiedCI = sharpened
            }
        }

        let finalPatchCI = magnifiedCI.cropped(to: targetCropRect)
        guard let magnifiedCGImage = ciContext.createCGImage(
            finalPatchCI,
            from: targetCropRect,
            format: .RGBA8,
            colorSpace: sRGBColorSpace
        ) else {
            return
        }

        let borderColor = AnnotationGeometry.cgColor(for: callout.borderColor)
        let lineWidth = CGFloat(max(1.0, callout.lineWidth))
        let cornerRadius = AnnotationGeometry.calloutCornerRadius(for: targetCanvasRect, shape: callout.shape)

        // Draw connector line between source box edge and target bubble edge.
        if let connector = AnnotationGeometry.connectorSegment(
            from: sourceCanvasRect,
            to: targetCanvasRect,
            targetShape: callout.shape,
            targetCornerRadius: cornerRadius
        ) {
            context.saveGState()
            context.setStrokeColor(borderColor)
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)
            context.beginPath()
            context.move(to: connector.start)
            context.addLine(to: connector.end)
            context.strokePath()
            context.restoreGState()
        }

        // Draw source box outline.
        context.saveGState()
        context.setStrokeColor(borderColor)
        context.setLineWidth(lineWidth)
        context.setLineJoin(.round)
        context.stroke(sourceCanvasRect)
        context.restoreGState()

        // Build bubble path.
        let bubblePath: CGPath
        switch callout.shape {
        case .roundedRect:
            bubblePath = CGPath(
                roundedRect: targetCanvasRect,
                cornerWidth: cornerRadius,
                cornerHeight: cornerRadius,
                transform: nil
            )
        case .circle:
            bubblePath = CGPath(ellipseIn: targetCanvasRect, transform: nil)
        }

        // Subtle drop shadow behind bubble.
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -4),
            blur: 10,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)
        )
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        context.addPath(bubblePath)
        context.fillPath()
        context.restoreGState()

        // Clipped magnified content.
        context.saveGState()
        context.addPath(bubblePath)
        context.clip()
        context.draw(magnifiedCGImage, in: targetCanvasRect)
        context.restoreGState()

        // Colored border around bubble.
        context.saveGState()
        context.setStrokeColor(borderColor)
        context.setLineWidth(lineWidth)
        context.addPath(bubblePath)
        context.strokePath()
        context.restoreGState()
    }

    private func drawTimestampWatermark(
        _ text: String,
        in context: CGContext,
        outputSize: CGSize
    ) {
        let fontSize = CGFloat(max(14.0, min(36.0, Double(outputSize.height) * 0.028)))
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, fontSize, nil)
        let textColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

        let attributes: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: textColor
        ]
        guard let attributedString = CFAttributedStringCreate(
            kCFAllocatorDefault,
            text as CFString,
            attributes as CFDictionary
        ) else {
            return
        }

        let line = CTLineCreateWithAttributedString(attributedString)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))

        let padX = fontSize * 0.6
        let padY = fontSize * 0.35
        let margin = CGFloat(max(12.0, Double(outputSize.height) * 0.02))

        let badgeWidth = textWidth + padX * 2.0
        let badgeHeight = ascent + descent + padY * 2.0
        let badgeRect = CGRect(
            x: max(margin, outputSize.width - margin - badgeWidth),
            y: margin,
            width: min(badgeWidth, outputSize.width - margin * 2.0),
            height: badgeHeight
        )
        let badgeRadius = badgeHeight * 0.22
        let badgePath = CGPath(
            roundedRect: badgeRect,
            cornerWidth: badgeRadius,
            cornerHeight: badgeRadius,
            transform: nil
        )

        context.saveGState()
        defer { context.restoreGState() }

        // High-contrast dark pill background
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.74))
        context.addPath(badgePath)
        context.fillPath()

        // Subtle crisp border
        context.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.28))
        context.setLineWidth(1.0)
        context.addPath(badgePath)
        context.strokePath()

        // Draw text
        context.textMatrix = .identity
        context.textPosition = CGPoint(
            x: badgeRect.minX + padX,
            y: badgeRect.minY + padY + descent
        )
        CTLineDraw(line, context)
    }

    // MARK: - Context, Loading, Resizing & JPEG Encoding

    private func makeSRGBContext(width: Int, height: Int) throws -> CGContext {
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: sRGBColorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ImageRenderingError.failedToCreateContext
        }
        context.interpolationQuality = .high
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        return context
    }

    private func loadCGImage(from url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageRenderingError.failedToLoadImage(url)
        }
        return image
    }

    private func resizeCGImage(_ image: CGImage, width: Int, height: Int) throws -> CGImage {
        let context = try makeSRGBContext(width: width, height: height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let resized = context.makeImage() else {
            throw ImageRenderingError.failedToRenderImage
        }
        return resized
    }

    private func encodeJPEGWithBudget(
        image: CGImage,
        initialQuality: Double,
        maxBytes: Int?
    ) throws -> Data {
        let startQuality = min(max(initialQuality, 0.1), 1.0)
        guard let maxBytes else {
            return try encodeJPEG(image: image, quality: startQuality)
        }
        guard maxBytes > 0 else {
            throw ImageRenderingError.exceedsMaxBytes(actual: 0, limit: maxBytes)
        }

        var qualitySteps: [Double] = [startQuality]
        for candidate in [0.85, 0.78, 0.70, 0.60] {
            if let last = qualitySteps.last, candidate < last - 0.001 {
                qualitySteps.append(candidate)
            }
        }

        var lastData = Data()
        for q in qualitySteps {
            let encoded = try encodeJPEG(image: image, quality: q)
            if encoded.count < maxBytes {
                return encoded
            }
            lastData = encoded
        }

        // Only scale down if still >= maxBytes after stepping quality down to 0.60.
        var currentImage = image
        for _ in 0..<12 {
            let nextWidth = max(64, Int((Double(currentImage.width) * 0.82).rounded()))
            let nextHeight = max(64, Int((Double(currentImage.height) * 0.82).rounded()))
            if nextWidth == currentImage.width && nextHeight == currentImage.height {
                break
            }
            currentImage = try resizeCGImage(currentImage, width: nextWidth, height: nextHeight)
            let encoded = try encodeJPEG(image: currentImage, quality: 0.60)
            if encoded.count < maxBytes {
                return encoded
            }
            lastData = encoded
        }

        for fallbackQuality in [0.45, 0.30] {
            let encoded = try encodeJPEG(image: currentImage, quality: fallbackQuality)
            if encoded.count < maxBytes {
                return encoded
            }
            lastData = encoded
        }

        throw ImageRenderingError.exceedsMaxBytes(actual: lastData.count, limit: maxBytes)
    }

    private func encodeJPEG(image: CGImage, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageRenderingError.failedToEncodeJPEG
        }

        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: min(max(quality, 0.05), 1.0)
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageRenderingError.failedToEncodeJPEG
        }
        return data as Data
    }
}
