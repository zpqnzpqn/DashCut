import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import DashCutCore

final class ImagingEngineTests: XCTestCase {

    // MARK: - AnnotationGeometry Tests

    func testNormalizedToPixelConversionsTopLeftAndBottomLeft() {
        let size = CGSize(width: 1280, height: 720)
        let point = NormalizedPoint(x: 0.25, y: 0.25)

        let topLeft = AnnotationGeometry.pixelPoint(from: point, imageSize: size, origin: .topLeft)
        XCTAssertEqual(topLeft.x, 320, accuracy: 1e-6)
        XCTAssertEqual(topLeft.y, 180, accuracy: 1e-6)

        let bottomLeft = AnnotationGeometry.pixelPoint(from: point, imageSize: size, origin: .bottomLeft)
        XCTAssertEqual(bottomLeft.x, 320, accuracy: 1e-6)
        XCTAssertEqual(bottomLeft.y, 540, accuracy: 1e-6)

        let roundTripTop = AnnotationGeometry.normalizedPoint(from: topLeft, imageSize: size, origin: .topLeft)
        let roundTripBottom = AnnotationGeometry.normalizedPoint(from: bottomLeft, imageSize: size, origin: .bottomLeft)
        XCTAssertEqual(roundTripTop.x, point.x, accuracy: 1e-6)
        XCTAssertEqual(roundTripTop.y, point.y, accuracy: 1e-6)
        XCTAssertEqual(roundTripBottom.x, point.x, accuracy: 1e-6)
        XCTAssertEqual(roundTripBottom.y, point.y, accuracy: 1e-6)

        let rect = NormalizedRect(x: 0.1, y: 0.2, width: 0.5, height: 0.25)
        let cgRectBottom = AnnotationGeometry.pixelRect(from: rect, imageSize: size, origin: .bottomLeft)
        XCTAssertEqual(cgRectBottom.minX, 128, accuracy: 1e-6)
        XCTAssertEqual(cgRectBottom.width, 640, accuracy: 1e-6)
        XCTAssertEqual(cgRectBottom.height, 180, accuracy: 1e-6)
        // Top-left y=0.2..0.45 -> bottom-left y=(1 - 0.45)*720 = 396
        XCTAssertEqual(cgRectBottom.minY, 396, accuracy: 1e-6)

        let roundTripRect = AnnotationGeometry.normalizedRect(from: cgRectBottom, imageSize: size, origin: .bottomLeft)
        XCTAssertEqual(roundTripRect.x, rect.x, accuracy: 1e-6)
        XCTAssertEqual(roundTripRect.y, rect.y, accuracy: 1e-6)
        XCTAssertEqual(roundTripRect.width, rect.width, accuracy: 1e-6)
        XCTAssertEqual(roundTripRect.height, rect.height, accuracy: 1e-6)
    }

    func testCropCoordinateMappingRoundTrip() {
        let crop = NormalizedRect(x: 0.2, y: 0.1, width: 0.5, height: 0.5)
        let originalPoint = NormalizedPoint(x: 0.45, y: 0.35)

        let mapped = AnnotationGeometry.mapThroughCrop(originalPoint, cropRect: crop)
        XCTAssertEqual(mapped.x, 0.5, accuracy: 1e-6)
        XCTAssertEqual(mapped.y, 0.5, accuracy: 1e-6)

        let restored = AnnotationGeometry.mapFromCrop(mapped, cropRect: crop)
        XCTAssertEqual(restored.x, originalPoint.x, accuracy: 1e-6)
        XCTAssertEqual(restored.y, originalPoint.y, accuracy: 1e-6)

        let rect = NormalizedRect(x: 0.3, y: 0.2, width: 0.2, height: 0.1)
        let mappedRect = AnnotationGeometry.mapThroughCrop(rect, cropRect: crop)
        XCTAssertEqual(mappedRect.x, 0.2, accuracy: 1e-6)
        XCTAssertEqual(mappedRect.y, 0.2, accuracy: 1e-6)
        XCTAssertEqual(mappedRect.width, 0.4, accuracy: 1e-6)
        XCTAssertEqual(mappedRect.height, 0.2, accuracy: 1e-6)

        let restoredRect = AnnotationGeometry.mapFromCrop(mappedRect, cropRect: crop)
        XCTAssertEqual(restoredRect.x, rect.x, accuracy: 1e-6)
        XCTAssertEqual(restoredRect.y, rect.y, accuracy: 1e-6)
        XCTAssertEqual(restoredRect.width, rect.width, accuracy: 1e-6)
        XCTAssertEqual(restoredRect.height, rect.height, accuracy: 1e-6)
    }

    func testConnectorSegmentDoesNotOverlapSourceOrTarget() {
        let source = CGRect(x: 100, y: 100, width: 80, height: 40)
        let target = CGRect(x: 400, y: 300, width: 200, height: 200)

        // Rounded rect target
        let roundedSeg = AnnotationGeometry.connectorSegment(
            from: source,
            to: target,
            targetShape: .roundedRect
        )
        XCTAssertNotNil(roundedSeg)
        if let seg = roundedSeg {
            // Start must lie on source boundary, never strictly inside
            XCTAssertFalse(source.insetBy(dx: 0.5, dy: 0.5).contains(seg.start))
            XCTAssertTrue(source.insetBy(dx: -0.5, dy: -0.5).contains(seg.start))
            // End must lie outside interior of target
            XCTAssertFalse(target.insetBy(dx: 0.5, dy: 0.5).contains(seg.end))
        }

        // Circle target
        let circleSeg = AnnotationGeometry.connectorSegment(
            from: source,
            to: target,
            targetShape: .circle
        )
        XCTAssertNotNil(circleSeg)
        if let seg = circleSeg {
            let radius = target.width / 2.0
            let distToCenter = hypot(seg.end.x - target.midX, seg.end.y - target.midY)
            XCTAssertEqual(distToCenter, radius, accuracy: 1e-3)
        }

        // Overlapping rects return nil
        let overlappingTarget = CGRect(x: 120, y: 110, width: 100, height: 100)
        XCTAssertNil(
            AnnotationGeometry.connectorSegment(
                from: source,
                to: overlappingTarget,
                targetShape: .roundedRect
            )
        )
    }

    func testArrowHeadPoints() {
        let start = CGPoint(x: 100, y: 100)
        let end = CGPoint(x: 200, y: 100)
        let points = AnnotationGeometry.arrowHeadPoints(from: start, to: end, headLength: 20)
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0], end)
        XCTAssertLessThan(points[1].x, end.x)
        XCTAssertLessThan(points[2].x, end.x)
        // Symmetric across y = 100
        XCTAssertEqual(points[1].y - 100, -(points[2].y - 100), accuracy: 1e-5)

        // Zero-length arrow returns empty
        XCTAssertTrue(AnnotationGeometry.arrowHeadPoints(from: start, to: start, headLength: 20).isEmpty)
    }

    // MARK: - ImageRenderer Pipeline Tests

    func testCropOutputsExactPixelDimensions() async throws {
        let source = try makeQuadrantTestImage(width: 1280, height: 720)
        let renderer = ImageRenderer()

        let edits = ImageEditState(
            cropRect: NormalizedRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        )
        let rendered = try await renderer.renderCGImage(sourceImage: source, edits: edits, timestampText: nil)
        XCTAssertEqual(rendered.width, 640)
        XCTAssertEqual(rendered.height, 360)

        let jpegData = try await renderer.renderJPEG(
            sourceImage: source,
            edits: edits,
            timestampText: nil,
            quality: 0.90,
            maxBytes: 4 * 1024 * 1024
        )
        let decoded = try decodeJPEG(jpegData)
        XCTAssertEqual(decoded.width, 640)
        XCTAssertEqual(decoded.height, 360)
        XCTAssertLessThan(jpegData.count, 4 * 1024 * 1024)
    }

    func testFullAnnotationPipelinePixelVerificationAndDeterminism() async throws {
        // Quadrant layout (top-left normalized):
        // Top-Left (0..0.5, 0..0.5): Blue (20, 60, 210)
        // Top-Right (0.5..1, 0..0.5): Green (30, 185, 65) with high-contrast vertical stripes in [0.55..0.75, 0.1..0.3]
        // Bottom-Left (0..0.5, 0.5..1): Gray (110, 110, 110)
        // Bottom-Right (0.5..1, 0.5..1): Light Gray (200, 200, 200)
        let source = try makeQuadrantTestImage(width: 1280, height: 720)
        let renderer = ImageRenderer()

        // 1. Rounded-rect callout magnifying Green quadrant into Blue quadrant
        let roundedCallout = MagnifierCallout(
            sourceRect: NormalizedRect(x: 0.80, y: 0.10, width: 0.10, height: 0.10),
            targetRect: NormalizedRect(x: 0.05, y: 0.05, width: 0.25, height: 0.25),
            shape: .roundedRect,
            borderColor: .red,
            lineWidth: 6.0,
            sharpenEnabled: true,
            sharpenIntensity: 0.65
        )

        // 2. Circle callout magnifying Blue quadrant into Bottom-Left gray quadrant
        let circleCallout = MagnifierCallout(
            sourceRect: NormalizedRect(x: 0.35, y: 0.10, width: 0.08, height: 0.08),
            targetRect: NormalizedRect(x: 0.08, y: 0.55, width: 0.22, height: 0.35),
            shape: .circle,
            borderColor: .red,
            lineWidth: 6.0,
            sharpenEnabled: false,
            sharpenIntensity: 0.0
        )

        // 3. Red highlight rectangle in Bottom-Right quadrant
        let highlightRect = ShapeAnnotation(
            kind: .rectangle,
            startPoint: NormalizedPoint(x: 0.55, y: 0.55),
            endPoint: NormalizedPoint(x: 0.75, y: 0.75),
            color: .red,
            lineWidth: 6.0
        )

        // 4. Red arrow pointing across middle
        let arrow = ShapeAnnotation(
            kind: .arrow,
            startPoint: NormalizedPoint(x: 0.42, y: 0.60),
            endPoint: NormalizedPoint(x: 0.52, y: 0.60),
            color: .red,
            lineWidth: 6.0
        )

        // 5. Privacy mosaic over the striped patch in Top-Right quadrant
        let mosaic = MosaicRect(
            rect: NormalizedRect(x: 0.55, y: 0.10, width: 0.20, height: 0.20),
            blockScale: 24.0
        )

        let edits = ImageEditState(
            cropRect: nil,
            callouts: [roundedCallout, circleCallout],
            shapes: [highlightRect, arrow],
            mosaics: [mosaic],
            showTimestampWatermark: true
        )

        let timestamp = "2026-12-26 17:05:12"
        let firstRender = try await renderer.renderCGImage(
            sourceImage: source,
            edits: edits,
            timestampText: timestamp
        )
        let secondRender = try await renderer.renderCGImage(
            sourceImage: source,
            edits: edits,
            timestampText: timestamp
        )

        XCTAssertEqual(firstRender.width, 1280)
        XCTAssertEqual(firstRender.height, 720)

        // Deterministic non-destructive re-render check
        let firstPixels = try extractRGBABytes(from: firstRender)
        let secondPixels = try extractRGBABytes(from: secondRender)
        XCTAssertEqual(firstPixels, secondPixels, "Repeated renders of identical inputs must be deterministic")

        // Verify red highlight rectangle top border at normalized (0.65, 0.55) -> pixel (832, 396) top-left
        let rectBorderColor = pixelRGBA(in: firstPixels, width: 1280, x: 832, y: 396)
        XCTAssertGreaterThan(rectBorderColor.r, 190, "Expected red highlight border pixel")
        XCTAssertLessThan(rectBorderColor.g, 110)
        XCTAssertLessThan(rectBorderColor.b, 110)

        // Verify red arrow shaft at normalized (0.47, 0.60) -> pixel (602, 432) top-left
        let arrowShaftColor = pixelRGBA(in: firstPixels, width: 1280, x: 602, y: 432)
        XCTAssertGreaterThan(arrowShaftColor.r, 190, "Expected red arrow shaft pixel")
        XCTAssertLessThan(arrowShaftColor.g, 110)
        XCTAssertLessThan(arrowShaftColor.b, 110)

        // Verify roundedRect callout border at top edge (x: 0.175 -> 224, y: 0.05 -> 36)
        let roundedBorderColor = pixelRGBA(in: firstPixels, width: 1280, x: 224, y: 36)
        XCTAssertGreaterThan(roundedBorderColor.r, 190, "Expected red border on roundedRect callout")
        XCTAssertLessThan(roundedBorderColor.g, 110)

        // Verify roundedRect callout interior contains magnified GREEN from sourceRect in Top-Right
        let roundedInteriorColor = pixelRGBA(in: firstPixels, width: 1280, x: 224, y: 126)
        XCTAssertGreaterThan(roundedInteriorColor.g, 140, "Expected magnified green content inside roundedRect callout")
        XCTAssertLessThan(roundedInteriorColor.b, 120)

        // Verify circle callout border at top apex (x: 0.19 -> 243, y: 0.55 -> 396)
        let circleBorderColor = pixelRGBA(in: firstPixels, width: 1280, x: 243, y: 396)
        XCTAssertGreaterThan(circleBorderColor.r, 190, "Expected red border on circle callout")

        // Verify circle callout interior contains magnified BLUE from sourceRect in Top-Left
        let circleInteriorColor = pixelRGBA(in: firstPixels, width: 1280, x: 243, y: 522)
        XCTAssertGreaterThan(circleInteriorColor.b, 160, "Expected magnified blue content inside circle callout")
        XCTAssertLessThan(circleInteriorColor.r, 90)

        // Verify mosaic altered the striped area (high-contrast stripes averaged out)
        let sourcePixels = try extractRGBABytes(from: source)
        let mosaicDiff = regionDifferenceCount(
            a: sourcePixels,
            b: firstPixels,
            width: 1280,
            xRange: 710..<950,
            yRange: 80..<210
        )
        XCTAssertGreaterThan(mosaicDiff, 1000, "Mosaic should alter striped pixels inside mosaic rect")

        // Verify watermark modified bottom-right corner compared to render without watermark
        var noWatermarkEdits = edits
        noWatermarkEdits.showTimestampWatermark = false
        let noWatermarkRender = try await renderer.renderCGImage(
            sourceImage: source,
            edits: noWatermarkEdits,
            timestampText: timestamp
        )
        let noWatermarkPixels = try extractRGBABytes(from: noWatermarkRender)
        let watermarkDiff = regionDifferenceCount(
            a: noWatermarkPixels,
            b: firstPixels,
            width: 1280,
            xRange: 960..<1265,
            yRange: 650..<710
        )
        XCTAssertGreaterThan(watermarkDiff, 500, "Timestamp watermark should visibly render in bottom-right corner")

        // Verify JPEG encoding < 4MB and decodable
        let jpegData = try await renderer.renderJPEG(
            sourceImage: source,
            edits: edits,
            timestampText: timestamp,
            quality: 0.90,
            maxBytes: 4 * 1024 * 1024
        )
        XCTAssertLessThan(jpegData.count, 4 * 1024 * 1024)
        XCTAssertGreaterThan(jpegData.count, 1024)
        // JPEG SOI marker 0xFF 0xD8
        XCTAssertEqual(jpegData[0], 0xFF)
        XCTAssertEqual(jpegData[1], 0xD8)

        let decoded = try decodeJPEG(jpegData)
        XCTAssertEqual(decoded.width, 1280)
        XCTAssertEqual(decoded.height, 720)
    }

    func testCapturedFrameProtocolRenderAndTightByteBudget() async throws {
        let source = try makeQuadrantTestImage(width: 1280, height: 720)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dashcut-imaging-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pngURL = tempDir.appendingPathComponent("frame.png")
        try writePNG(image: source, to: pngURL)

        let frame = CapturedFrame(
            timestampSeconds: 12.5,
            sourceClipID: UUID(),
            imageURL: pngURL,
            pixelWidth: 1280,
            pixelHeight: 720,
            edits: ImageEditState(
                shapes: [
                    ShapeAnnotation(
                        kind: .rectangle,
                        startPoint: NormalizedPoint(x: 0.1, y: 0.1),
                        endPoint: NormalizedPoint(x: 0.4, y: 0.4),
                        color: .red,
                        lineWidth: 4.0
                    )
                ],
                showTimestampWatermark: true
            )
        )

        let renderer: any ImageRendering = ImageRenderer()

        // Standard 4MB budget
        let standardJPEG = try await renderer.renderJPEG(
            frame: frame,
            timestampText: "2026-12-26 17:05:12",
            quality: 0.92,
            maxBytes: 4 * 1024 * 1024
        )
        XCTAssertLessThan(standardJPEG.count, 4 * 1024 * 1024)
        let decodedStandard = try decodeJPEG(standardJPEG)
        XCTAssertEqual(decodedStandard.width, 1280)
        XCTAssertEqual(decodedStandard.height, 720)

        // Tight budget forcing quality step-down / downscale
        let tightLimit = 20 * 1024
        let tightJPEG = try await renderer.renderJPEG(
            frame: frame,
            timestampText: "2026-12-26 17:05:12",
            quality: 0.95,
            maxBytes: tightLimit
        )
        XCTAssertLessThan(tightJPEG.count, tightLimit)
        let decodedTight = try decodeJPEG(tightJPEG)
        XCTAssertGreaterThanOrEqual(decodedTight.width, 64)
        XCTAssertGreaterThanOrEqual(decodedTight.height, 64)
    }

    // MARK: - Test Helpers

    private func makeQuadrantTestImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw ImageRenderingError.failedToCreateContext
        }

        let halfW = CGFloat(width) / 2.0
        let halfH = CGFloat(height) / 2.0

        // CoreGraphics bottom-left coordinates:
        // Top-Left quadrant (y = halfH..height): Blue
        ctx.setFillColor(CGColor(srgbRed: 20.0 / 255.0, green: 60.0 / 255.0, blue: 210.0 / 255.0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: halfH, width: halfW, height: halfH))

        // Top-Right quadrant (x = halfW..width, y = halfH..height): Green
        ctx.setFillColor(CGColor(srgbRed: 30.0 / 255.0, green: 185.0 / 255.0, blue: 65.0 / 255.0, alpha: 1))
        ctx.fill(CGRect(x: halfW, y: halfH, width: halfW, height: halfH))

        // High-contrast vertical stripes inside Top-Right [0.55..0.75, 0.10..0.30] (top-left norm)
        // Bottom-left y = (1 - 0.30)*height .. (1 - 0.10)*height
        let stripeMinX = Int(Double(width) * 0.55)
        let stripeMaxX = Int(Double(width) * 0.75)
        let stripeMinY = CGFloat(height) * 0.70
        let stripeHeight = CGFloat(height) * 0.20
        for x in stride(from: stripeMinX, to: stripeMaxX, by: 4) {
            let isWhite = ((x - stripeMinX) / 4) % 2 == 0
            ctx.setFillColor(isWhite ? CGColor(gray: 1, alpha: 1) : CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: CGFloat(x), y: stripeMinY, width: 4, height: stripeHeight))
        }

        // Bottom-Left quadrant (x = 0..halfW, y = 0..halfH): Medium Gray
        ctx.setFillColor(CGColor(srgbRed: 110.0 / 255.0, green: 110.0 / 255.0, blue: 110.0 / 255.0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: halfW, height: halfH))

        // Bottom-Right quadrant (x = halfW..width, y = 0..halfH): Light Gray
        ctx.setFillColor(CGColor(srgbRed: 200.0 / 255.0, green: 200.0 / 255.0, blue: 200.0 / 255.0, alpha: 1))
        ctx.fill(CGRect(x: halfW, y: 0, width: halfW, height: halfH))

        guard let image = ctx.makeImage() else {
            throw ImageRenderingError.failedToRenderImage
        }
        return image
    }

    private func writePNG(image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageRenderingError.failedToEncodeJPEG
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw ImageRenderingError.failedToEncodeJPEG
        }
    }

    private func decodeJPEG(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ImageRenderingError.failedToRenderImage
        }
        return image
    }

    /// Extracts top-left ordered RGBA8 bytes from a `CGImage`.
    private func extractRGBABytes(from image: CGImage) throws -> [UInt8] {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let ctx = CGContext(
                data: ptr.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                return false
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else {
            throw ImageRenderingError.failedToCreateContext
        }
        return bytes
    }

    private func pixelRGBA(in bytes: [UInt8], width: Int, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let offset = (y * width + x) * 4
        return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
    }

    private func regionDifferenceCount(
        a: [UInt8],
        b: [UInt8],
        width: Int,
        xRange: Range<Int>,
        yRange: Range<Int>
    ) -> Int {
        var count = 0
        for y in yRange {
            for x in xRange {
                let idx = (y * width + x) * 4
                let dr = abs(Int(a[idx]) - Int(b[idx]))
                let dg = abs(Int(a[idx + 1]) - Int(b[idx + 1]))
                let db = abs(Int(a[idx + 2]) - Int(b[idx + 2]))
                if dr + dg + db > 30 {
                    count += 1
                }
            }
        }
        return count
    }
}
