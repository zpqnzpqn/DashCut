import CoreGraphics
import DashCutCore
import SwiftUI

// MARK: - AnnotationColor SwiftUI Mapping

extension AnnotationColor {
    var swiftUIColor: Color {
        let c = rgba
        return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }

    var localizedName: String {
        switch self {
        case .red:
            return "紅色"
        case .yellow:
            return "黃色"
        case .white:
            return "白色"
        case .cyan:
            return "青色"
        }
    }
}

// MARK: - Selection & Drag Models

enum CanvasSelection: Equatable, Sendable {
    case callout(UUID)
    case shape(UUID)
    case mosaic(UUID)
    case crop
}

enum ResizeCorner: CaseIterable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    func resized(
        rect: NormalizedRect,
        deltaX: Double,
        deltaY: Double,
        minSize: Double
    ) -> NormalizedRect {
        let safeMin = min(max(minSize, 0.01), 0.9)
        var minX = rect.minX
        var minY = rect.minY
        var maxX = rect.maxX
        var maxY = rect.maxY

        switch self {
        case .topLeft:
            minX = min(max(rect.minX + deltaX, 0.0), maxX - safeMin)
            minY = min(max(rect.minY + deltaY, 0.0), maxY - safeMin)
        case .topRight:
            maxX = max(min(rect.maxX + deltaX, 1.0), minX + safeMin)
            minY = min(max(rect.minY + deltaY, 0.0), maxY - safeMin)
        case .bottomLeft:
            minX = min(max(rect.minX + deltaX, 0.0), maxX - safeMin)
            maxY = max(min(rect.maxY + deltaY, 1.0), minY + safeMin)
        case .bottomRight:
            maxX = max(min(rect.maxX + deltaX, 1.0), minX + safeMin)
            maxY = max(min(rect.maxY + deltaY, 1.0), minY + safeMin)
        }

        return NormalizedRect(
            x: minX,
            y: minY,
            width: max(maxX - minX, safeMin),
            height: max(maxY - minY, safeMin)
        )
    }
}

// MARK: - Geometry Helpers

enum CanvasLayoutMath {
    static func fittedImageRect(imageSize: CGSize, in containerSize: CGSize, padding: CGFloat = 20) -> CGRect {
        let availableWidth = max(containerSize.width - padding * 2, 1)
        let availableHeight = max(containerSize.height - padding * 2, 1)
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(
                x: padding,
                y: padding,
                width: availableWidth,
                height: availableHeight
            )
        }

        let widthRatio = availableWidth / imageSize.width
        let heightRatio = availableHeight / imageSize.height
        let scale = min(widthRatio, heightRatio)

        let fittedWidth = imageSize.width * scale
        let fittedHeight = imageSize.height * scale
        let originX = (containerSize.width - fittedWidth) / 2.0
        let originY = (containerSize.height - fittedHeight) / 2.0
        return CGRect(x: originX, y: originY, width: fittedWidth, height: fittedHeight)
    }

    static func translatedRect(
        _ rect: NormalizedRect,
        deltaX: Double,
        deltaY: Double
    ) -> NormalizedRect {
        let clampedX = min(max(rect.x + deltaX, 0.0), max(0.0, 1.0 - rect.width))
        let clampedY = min(max(rect.y + deltaY, 0.0), max(0.0, 1.0 - rect.height))
        return NormalizedRect(x: clampedX, y: clampedY, width: rect.width, height: rect.height)
    }

    /// Computes a target callout rect scaled proportionally from `newSource`,
    /// preserving the exact aspect ratio `w / h == newSource.width / newSource.height`,
    /// centered on `previousTarget` and clamped inside `[0, 1]`.
    static func syncedTargetRect(
        for newSource: NormalizedRect,
        previousTarget: NormalizedRect,
        scale: Double
    ) -> NormalizedRect {
        let safeSourceW = max(newSource.width, 0.0001)
        let safeSourceH = max(newSource.height, 0.0001)
        let safeScale = max(scale, 0.1)

        var w = safeSourceW * safeScale
        var h = safeSourceH * safeScale

        let maxExtent = 0.92
        if w > maxExtent || h > maxExtent {
            let factor = min(maxExtent / w, maxExtent / h)
            w *= factor
            h *= factor
        }

        let clampedX = min(max(previousTarget.midX - w / 2.0, 0.0), max(0.0, 1.0 - w))
        let clampedY = min(max(previousTarget.midY - h / 2.0, 0.0), max(0.0, 1.0 - h))
        return NormalizedRect(x: clampedX, y: clampedY, width: w, height: h)
    }

    /// Resizes `initial` from `corner` while anchoring the opposite corner and
    /// strictly maintaining `newW / newH == aspectRatio` inside `[0, 1]`.
    static func aspectLockedResizedRect(
        initial: NormalizedRect,
        corner: ResizeCorner,
        deltaX: Double,
        deltaY: Double,
        aspectRatio: Double,
        minWidth: Double
    ) -> NormalizedRect {
        let safeAspect = max(aspectRatio, 0.01)

        let anchorX: Double
        let anchorY: Double
        let signX: Double
        let signY: Double
        let availW: Double
        let availH: Double

        switch corner {
        case .topLeft:
            anchorX = initial.maxX
            anchorY = initial.maxY
            signX = -1.0
            signY = -1.0
            availW = anchorX
            availH = anchorY
        case .topRight:
            anchorX = initial.minX
            anchorY = initial.maxY
            signX = 1.0
            signY = -1.0
            availW = 1.0 - anchorX
            availH = anchorY
        case .bottomLeft:
            anchorX = initial.maxX
            anchorY = initial.minY
            signX = -1.0
            signY = 1.0
            availW = anchorX
            availH = 1.0 - anchorY
        case .bottomRight:
            anchorX = initial.minX
            anchorY = initial.minY
            signX = 1.0
            signY = 1.0
            availW = 1.0 - anchorX
            availH = 1.0 - anchorY
        }

        // Project drag delta onto the unit vector along the aspect-locked outward diagonal.
        let diagLength = hypot(safeAspect, 1.0)
        let unitX = (signX * safeAspect) / diagLength
        let unitY = signY / diagLength
        let projection = deltaX * unitX + deltaY * unitY
        let deltaW = projection * (safeAspect / diagLength)

        let maxW = max(min(availW, availH * safeAspect), 0.0001)
        let minHeightWidth = 0.02 * safeAspect
        let effectiveMinW = min(max(minWidth, minHeightWidth), maxW)

        let desiredW = initial.width + deltaW
        let clampedW = min(max(desiredW, effectiveMinW), maxW)
        let clampedH = clampedW / safeAspect

        let originX: Double
        let originY: Double
        switch corner {
        case .topLeft:
            originX = anchorX - clampedW
            originY = anchorY - clampedH
        case .topRight:
            originX = anchorX
            originY = anchorY - clampedH
        case .bottomLeft:
            originX = anchorX - clampedW
            originY = anchorY
        case .bottomRight:
            originX = anchorX
            originY = anchorY
        }

        return NormalizedRect(
            x: min(max(originX, 0.0), max(0.0, 1.0 - clampedW)),
            y: min(max(originY, 0.0), max(0.0, 1.0 - clampedH)),
            width: clampedW,
            height: clampedH
        )
    }
}

// MARK: - Crop Scrim Shape

struct CropScrimShape: Shape {
    let cutout: CGRect

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRect(cutout)
        return path
    }
}

// MARK: - Live Magnified Bubble Preview

struct MagnifierBubbleContentView: View {
    let sourceCGImage: CGImage?
    let sourceRect: NormalizedRect
    let shape: CalloutShape
    let cornerRadius: CGFloat
    let sharpenEnabled: Bool

    var body: some View {
        Group {
            if let cropped = croppedCGImage {
                Image(decorative: cropped, scale: 1.0)
                    .resizable()
                    .interpolation(.high)
                    .contrast(sharpenEnabled ? 1.08 : 1.0)
            } else {
                Color.black.opacity(0.6)
                    .overlay {
                        Image(systemName: "magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .clipShape(calloutClipShape)
    }

    private var croppedCGImage: CGImage? {
        guard let sourceCGImage, sourceCGImage.width > 0, sourceCGImage.height > 0 else {
            return nil
        }
        let pixelRect = AnnotationGeometry.integerPixelRect(
            from: sourceRect,
            imageWidth: sourceCGImage.width,
            imageHeight: sourceCGImage.height,
            origin: .topLeft
        )
        return sourceCGImage.cropping(to: pixelRect)
    }

    private var calloutClipShape: AnyShape {
        switch shape {
        case .roundedRect:
            AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .circle:
            AnyShape(Ellipse())
        }
    }
}

// MARK: - Mosaic Preview Overlay

struct MosaicPreviewView: View {
    let sourceCGImage: CGImage?
    let rect: NormalizedRect
    let blockScale: Double
    let isSelected: Bool

    var body: some View {
        ZStack {
            if let cropped = croppedCGImage {
                Image(decorative: cropped, scale: 1.0)
                    .resizable()
                    .interpolation(.none)
                    .blur(radius: max(4.0, CGFloat(blockScale) * 0.45))
                    .clipped()
            } else {
                Rectangle()
                    .fill(.ultraThinMaterial)
            }

            // Subtle mosaic grid texture so privacy blocks are immediately recognizable
            Canvas { context, size in
                let step = max(6.0, min(14.0, CGFloat(blockScale) * 0.6))
                var y: CGFloat = 0
                var row = 0
                while y < size.height {
                    var x: CGFloat = 0
                    var col = 0
                    while x < size.width {
                        if (row + col).isMultiple(of: 2) {
                            let tile = CGRect(x: x, y: y, width: step, height: step)
                            context.fill(Path(tile), with: .color(.white.opacity(0.10)))
                        }
                        x += step
                        col += 1
                    }
                    y += step
                    row += 1
                }
            }
            .allowsHitTesting(false)
        }
        .clipped()
        .overlay {
            Rectangle()
                .strokeBorder(
                    isSelected ? Color.accentColor : Color.white.opacity(0.55),
                    style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: isSelected ? [] : [5, 4])
                )
        }
    }

    private var croppedCGImage: CGImage? {
        guard let sourceCGImage, sourceCGImage.width > 0, sourceCGImage.height > 0 else {
            return nil
        }
        let pixelRect = AnnotationGeometry.integerPixelRect(
            from: rect,
            imageWidth: sourceCGImage.width,
            imageHeight: sourceCGImage.height,
            origin: .topLeft
        )
        return sourceCGImage.cropping(to: pixelRect)
    }
}

// MARK: - Arrow Annotation Drawing

struct ArrowAnnotationGraphic: View {
    let start: CGPoint
    let end: CGPoint
    let color: Color
    let lineWidth: CGFloat

    var body: some View {
        let headLength = max(lineWidth * 4.5, 14.0)
        let shaftEnd = AnnotationGeometry.arrowShaftEnd(from: start, to: end, headLength: headLength)
        let headPoints = AnnotationGeometry.arrowHeadPoints(from: start, to: end, headLength: headLength)

        ZStack {
            Path { path in
                path.move(to: start)
                path.addLine(to: shaftEnd)
            }
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))

            if headPoints.count == 3 {
                Path { path in
                    path.move(to: headPoints[0])
                    path.addLine(to: headPoints[1])
                    path.addLine(to: headPoints[2])
                    path.closeSubpath()
                }
                .fill(color)
            }
        }
        .shadow(color: .black.opacity(0.45), radius: 2, x: 0, y: 1)
    }
}

// MARK: - Draggable Resize Handle

struct ResizeHandleView: View {
    let accentColor: Color
    let size: CGFloat

    init(accentColor: Color = .white, size: CGFloat = 11) {
        self.accentColor = accentColor
        self.size = size
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: size, height: size)
                .overlay {
                    Circle()
                        .strokeBorder(accentColor, lineWidth: 2)
                }
                .shadow(color: .black.opacity(0.6), radius: 2, x: 0, y: 1)
        }
        .frame(width: 24, height: 24)
        .contentShape(Rectangle())
    }
}
