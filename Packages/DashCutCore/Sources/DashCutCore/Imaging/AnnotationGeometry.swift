import CoreGraphics
import Foundation

/// Coordinate system origin for converting between normalized coordinates and pixel coordinates.
public enum CoordinateOrigin: Sendable, Equatable, Hashable {
    /// Origin at the top-left corner (SwiftUI, UIKit, `NormalizedPoint`, `NormalizedRect`).
    case topLeft
    /// Origin at the bottom-left corner (CoreGraphics, CoreImage).
    case bottomLeft
}

/// Line segment connecting a callout source rectangle edge to its target bubble edge.
public struct ConnectorSegment: Sendable, Equatable, Hashable {
    public var start: CGPoint
    public var end: CGPoint

    public init(start: CGPoint, end: CGPoint) {
        self.start = start
        self.end = end
    }
}

/// Pure Sendable geometry helpers shared between SwiftUI annotation previews and offscreen rendering.
public enum AnnotationGeometry: Sendable {

    // MARK: - Normalized <-> Pixel Conversion

    /// Converts a top-left normalized point `[0, 1]` to pixel coordinates in the requested origin space.
    public static func pixelPoint(
        from point: NormalizedPoint,
        imageSize: CGSize,
        origin: CoordinateOrigin = .topLeft
    ) -> CGPoint {
        let x = CGFloat(point.x) * imageSize.width
        let y: CGFloat
        switch origin {
        case .topLeft:
            y = CGFloat(point.y) * imageSize.height
        case .bottomLeft:
            y = (1.0 - CGFloat(point.y)) * imageSize.height
        }
        return CGPoint(x: x, y: y)
    }

    /// Converts a top-left normalized rectangle `[0, 1]` to pixel coordinates in the requested origin space.
    public static func pixelRect(
        from rect: NormalizedRect,
        imageSize: CGSize,
        origin: CoordinateOrigin = .topLeft
    ) -> CGRect {
        let x = CGFloat(rect.x) * imageSize.width
        let width = CGFloat(rect.width) * imageSize.width
        let height = CGFloat(rect.height) * imageSize.height
        let y: CGFloat
        switch origin {
        case .topLeft:
            y = CGFloat(rect.y) * imageSize.height
        case .bottomLeft:
            y = (1.0 - CGFloat(rect.y) - CGFloat(rect.height)) * imageSize.height
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Converts a pixel point in the specified origin space back to a top-left normalized point.
    public static func normalizedPoint(
        from point: CGPoint,
        imageSize: CGSize,
        origin: CoordinateOrigin = .topLeft
    ) -> NormalizedPoint {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return .zero
        }
        let x = Double(point.x / imageSize.width)
        let y: Double
        switch origin {
        case .topLeft:
            y = Double(point.y / imageSize.height)
        case .bottomLeft:
            y = 1.0 - Double(point.y / imageSize.height)
        }
        return NormalizedPoint(x: x, y: y)
    }

    /// Converts a pixel rectangle in the specified origin space back to a top-left normalized rectangle.
    public static func normalizedRect(
        from rect: CGRect,
        imageSize: CGSize,
        origin: CoordinateOrigin = .topLeft
    ) -> NormalizedRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return NormalizedRect(x: 0, y: 0, width: 0, height: 0)
        }
        let x = Double(rect.minX / imageSize.width)
        let width = Double(rect.width / imageSize.width)
        let height = Double(rect.height / imageSize.height)
        let y: Double
        switch origin {
        case .topLeft:
            y = Double(rect.minY / imageSize.height)
        case .bottomLeft:
            y = 1.0 - Double(rect.maxY / imageSize.height)
        }
        return NormalizedRect(x: x, y: y, width: width, height: height)
    }

    /// Computes an exact 1x integer-aligned pixel rectangle clamped within `[0, imageWidth] x [0, imageHeight]`.
    public static func integerPixelRect(
        from rect: NormalizedRect,
        imageWidth: Int,
        imageHeight: Int,
        origin: CoordinateOrigin = .topLeft
    ) -> CGRect {
        guard imageWidth > 0, imageHeight > 0 else {
            return .zero
        }

        let clamped = rect.clamped()
        let rawMinX = Int((clamped.minX * Double(imageWidth)).rounded())
        let rawMaxX = Int((clamped.maxX * Double(imageWidth)).rounded())
        let rawMinY = Int((clamped.minY * Double(imageHeight)).rounded())
        let rawMaxY = Int((clamped.maxY * Double(imageHeight)).rounded())

        let minX = min(max(rawMinX, 0), imageWidth - 1)
        let maxX = min(max(rawMaxX, minX + 1), imageWidth)
        let minY = min(max(rawMinY, 0), imageHeight - 1)
        let maxY = min(max(rawMaxY, minY + 1), imageHeight)

        let pixelW = maxX - minX
        let pixelH = maxY - minY

        switch origin {
        case .topLeft:
            return CGRect(x: minX, y: minY, width: pixelW, height: pixelH)
        case .bottomLeft:
            return CGRect(x: minX, y: imageHeight - maxY, width: pixelW, height: pixelH)
        }
    }

    // MARK: - Crop Coordinate Mapping

    /// Maps a full-image normalized point into the coordinate space of an optional `cropRect`.
    public static func mapThroughCrop(
        _ point: NormalizedPoint,
        cropRect: NormalizedRect?
    ) -> NormalizedPoint {
        guard let crop = cropRect?.clamped(), crop.width > 0, crop.height > 0 else {
            return point
        }
        return NormalizedPoint(
            x: (point.x - crop.x) / crop.width,
            y: (point.y - crop.y) / crop.height
        )
    }

    /// Maps a full-image normalized rectangle into the coordinate space of an optional `cropRect`.
    public static func mapThroughCrop(
        _ rect: NormalizedRect,
        cropRect: NormalizedRect?
    ) -> NormalizedRect {
        guard let crop = cropRect?.clamped(), crop.width > 0, crop.height > 0 else {
            return rect
        }
        return NormalizedRect(
            x: (rect.x - crop.x) / crop.width,
            y: (rect.y - crop.y) / crop.height,
            width: rect.width / crop.width,
            height: rect.height / crop.height
        )
    }

    /// Inverse of `mapThroughCrop`: maps a point in cropped coordinates back to full-image normalized coordinates.
    public static func mapFromCrop(
        _ point: NormalizedPoint,
        cropRect: NormalizedRect?
    ) -> NormalizedPoint {
        guard let crop = cropRect?.clamped(), crop.width > 0, crop.height > 0 else {
            return point
        }
        return NormalizedPoint(
            x: crop.x + point.x * crop.width,
            y: crop.y + point.y * crop.height
        )
    }

    /// Inverse of `mapThroughCrop`: maps a rectangle in cropped coordinates back to full-image normalized coordinates.
    public static func mapFromCrop(
        _ rect: NormalizedRect,
        cropRect: NormalizedRect?
    ) -> NormalizedRect {
        guard let crop = cropRect?.clamped(), crop.width > 0, crop.height > 0 else {
            return rect
        }
        return NormalizedRect(
            x: crop.x + rect.x * crop.width,
            y: crop.y + rect.y * crop.height,
            width: rect.width * crop.width,
            height: rect.height * crop.height
        )
    }

    // MARK: - Callout Styling & Connector Geometry

    /// Standard proportional corner radius shared between SwiftUI preview and offscreen rendering.
    public static func calloutCornerRadius(for rect: CGRect, shape: CalloutShape) -> CGFloat {
        let minSide = min(rect.width, rect.height)
        switch shape {
        case .circle:
            return minSide / 2.0
        case .roundedRect:
            return minSide * 0.12
        }
    }

    /// Computes the nearest border-to-border connector segment between `sourceRect` and `targetRect`.
    ///
    /// Returns `nil` when the two regions overlap or touch along their center-to-center line so
    /// the connector never draws inside either the source box or the magnified bubble.
    public static func connectorSegment(
        from sourceRect: CGRect,
        to targetRect: CGRect,
        targetShape: CalloutShape,
        targetCornerRadius: CGFloat? = nil
    ) -> ConnectorSegment? {
        let sourceCenter = CGPoint(x: sourceRect.midX, y: sourceRect.midY)
        let targetCenter = CGPoint(x: targetRect.midX, y: targetRect.midY)

        let dx = targetCenter.x - sourceCenter.x
        let dy = targetCenter.y - sourceCenter.y
        let distance = hypot(dx, dy)
        guard distance > 1e-6 else {
            return nil
        }

        // Ray parameter t in [0, 1] along center-to-center vector (dx, dy)
        let tSource = rayExitParameterForRect(
            halfWidth: sourceRect.width / 2.0,
            halfHeight: sourceRect.height / 2.0,
            dx: dx,
            dy: dy
        )

        let tTarget: CGFloat
        switch targetShape {
        case .circle:
            tTarget = rayExitParameterForEllipse(
                rx: targetRect.width / 2.0,
                ry: targetRect.height / 2.0,
                dx: -dx,
                dy: -dy
            )
        case .roundedRect:
            let radius = targetCornerRadius ?? calloutCornerRadius(for: targetRect, shape: .roundedRect)
            tTarget = rayExitParameterForRoundedRect(
                halfWidth: targetRect.width / 2.0,
                halfHeight: targetRect.height / 2.0,
                cornerRadius: radius,
                dx: -dx,
                dy: -dy
            )
        }

        // If the exit points meet or cross, the shapes overlap along the connecting line.
        guard tSource + tTarget < 1.0 - 1e-6 else {
            return nil
        }

        let start = CGPoint(
            x: sourceCenter.x + tSource * dx,
            y: sourceCenter.y + tSource * dy
        )
        let end = CGPoint(
            x: targetCenter.x - tTarget * dx,
            y: targetCenter.y - tTarget * dy
        )
        return ConnectorSegment(start: start, end: end)
    }

    // MARK: - Arrow Geometry

    /// Computes the 3 polygon vertices `[tip, leftWing, rightWing]` of an arrowhead pointing from `start` to `end`.
    public static func arrowHeadPoints(
        from start: CGPoint,
        to end: CGPoint,
        headLength: CGFloat,
        headAngle: CGFloat = .pi / 6.0
    ) -> [CGPoint] {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1e-6, headLength > 0 else {
            return []
        }

        let effectiveLength = min(headLength, length)
        let angle = atan2(dy, dx)

        let leftWing = CGPoint(
            x: end.x - effectiveLength * cos(angle - headAngle),
            y: end.y - effectiveLength * sin(angle - headAngle)
        )
        let rightWing = CGPoint(
            x: end.x - effectiveLength * cos(angle + headAngle),
            y: end.y - effectiveLength * sin(angle + headAngle)
        )

        return [end, leftWing, rightWing]
    }

    /// Computes the trimmed end point for an arrow shaft so thick strokes do not protrude past the tip.
    public static func arrowShaftEnd(
        from start: CGPoint,
        to end: CGPoint,
        headLength: CGFloat
    ) -> CGPoint {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1e-6 else {
            return end
        }
        let inset = min(headLength * 0.72, length)
        let ux = dx / length
        let uy = dy / length
        return CGPoint(x: end.x - ux * inset, y: end.y - uy * inset)
    }

    // MARK: - Color Conversion

    /// Creates an sRGB `CGColor` matching `AnnotationColor`.
    public static func cgColor(for color: AnnotationColor) -> CGColor {
        let c = color.rgba
        return CGColor(
            srgbRed: CGFloat(c.red),
            green: CGFloat(c.green),
            blue: CGFloat(c.blue),
            alpha: CGFloat(c.alpha)
        )
    }

    // MARK: - Private Ray Intersection Helpers

    private static func rayExitParameterForRect(
        halfWidth: CGFloat,
        halfHeight: CGFloat,
        dx: CGFloat,
        dy: CGFloat
    ) -> CGFloat {
        guard halfWidth > 0, halfHeight > 0 else { return 0 }
        let tx = abs(dx) > 1e-9 ? halfWidth / abs(dx) : .infinity
        let ty = abs(dy) > 1e-9 ? halfHeight / abs(dy) : .infinity
        return min(tx, ty)
    }

    private static func rayExitParameterForEllipse(
        rx: CGFloat,
        ry: CGFloat,
        dx: CGFloat,
        dy: CGFloat
    ) -> CGFloat {
        guard rx > 0, ry > 0 else { return 0 }
        let nx = dx / rx
        let ny = dy / ry
        let denom = hypot(nx, ny)
        guard denom > 1e-9 else { return 0 }
        return 1.0 / denom
    }

    private static func rayExitParameterForRoundedRect(
        halfWidth: CGFloat,
        halfHeight: CGFloat,
        cornerRadius: CGFloat,
        dx: CGFloat,
        dy: CGFloat
    ) -> CGFloat {
        let tBox = rayExitParameterForRect(
            halfWidth: halfWidth,
            halfHeight: halfHeight,
            dx: dx,
            dy: dy
        )
        let r = min(max(cornerRadius, 0), min(halfWidth, halfHeight))
        guard r > 1e-6 else { return tBox }

        let ix = tBox * dx
        let iy = tBox * dy
        let innerX = halfWidth - r
        let innerY = halfHeight - r

        // Only adjust if the ray exits through the rounded corner region.
        guard abs(ix) > innerX, abs(iy) > innerY else {
            return tBox
        }

        let cx = dx >= 0 ? innerX : -innerX
        let cy = dy >= 0 ? innerY : -innerY

        let a = dx * dx + dy * dy
        let b = -2.0 * (dx * cx + dy * cy)
        let c = cx * cx + cy * cy - r * r
        let discriminant = max(0, b * b - 4.0 * a * c)
        guard a > 1e-12 else { return tBox }

        return (-b + sqrt(discriminant)) / (2.0 * a)
    }
}
