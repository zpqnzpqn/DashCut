import Foundation

/// A point in normalized image coordinates (0...1, top-left origin).
public struct NormalizedPoint: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double

    public static let zero = NormalizedPoint(x: 0, y: 0)
    public static let center = NormalizedPoint(x: 0.5, y: 0.5)

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func clamped() -> NormalizedPoint {
        NormalizedPoint(
            x: min(max(x, 0), 1),
            y: min(max(y, 0), 1)
        )
    }
}

/// A rectangle in normalized image coordinates (0...1, top-left origin).
public struct NormalizedRect: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public static let full = NormalizedRect(x: 0, y: 0, width: 1, height: 1)

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public var center: NormalizedPoint { NormalizedPoint(x: midX, y: midY) }

    /// Clamps the rectangle so that origin and extent lie within [0, 1].
    public func clamped(minSize: Double = 0.0) -> NormalizedRect {
        let clampedMinSize = min(max(minSize, 0), 1)
        let clampedX = min(max(x, 0), 1 - clampedMinSize)
        let clampedY = min(max(y, 0), 1 - clampedMinSize)
        let clampedW = min(max(width, clampedMinSize), 1 - clampedX)
        let clampedH = min(max(height, clampedMinSize), 1 - clampedY)
        return NormalizedRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)
    }
}

public enum CalloutShape: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case roundedRect
    case circle

    public var id: String { rawValue }
}

public enum AnnotationColor: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case red
    case yellow
    case white
    case cyan

    public var id: String { rawValue }

    /// Normalized RGBA components (0...1) for rendering layers.
    public var rgba: (red: Double, green: Double, blue: Double, alpha: Double) {
        switch self {
        case .red:
            return (0.95, 0.22, 0.22, 1.0)
        case .yellow:
            return (1.0, 0.84, 0.04, 1.0)
        case .white:
            return (1.0, 1.0, 1.0, 1.0)
        case .cyan:
            return (0.15, 0.86, 0.95, 1.0)
        }
    }
}

/// Magnifier callout that enlarges a source region (e.g. a license plate) into a target region.
public struct MagnifierCallout: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var sourceRect: NormalizedRect
    public var targetRect: NormalizedRect
    public var shape: CalloutShape
    public var borderColor: AnnotationColor
    public var lineWidth: Double
    public var sharpenEnabled: Bool
    public var sharpenIntensity: Double

    public init(
        id: UUID = UUID(),
        sourceRect: NormalizedRect,
        targetRect: NormalizedRect,
        shape: CalloutShape = .roundedRect,
        borderColor: AnnotationColor = .red,
        lineWidth: Double = 3.0,
        sharpenEnabled: Bool = true,
        sharpenIntensity: Double = 0.6
    ) {
        self.id = id
        self.sourceRect = sourceRect
        self.targetRect = targetRect
        self.shape = shape
        self.borderColor = borderColor
        self.lineWidth = lineWidth
        self.sharpenEnabled = sharpenEnabled
        self.sharpenIntensity = sharpenIntensity
    }
}

public enum ShapeAnnotationKind: String, Codable, Sendable, CaseIterable, Equatable, Hashable, Identifiable {
    case rectangle
    case arrow

    public var id: String { rawValue }
}

public struct ShapeAnnotation: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var kind: ShapeAnnotationKind
    public var startPoint: NormalizedPoint
    public var endPoint: NormalizedPoint
    public var color: AnnotationColor
    public var lineWidth: Double

    public init(
        id: UUID = UUID(),
        kind: ShapeAnnotationKind,
        startPoint: NormalizedPoint,
        endPoint: NormalizedPoint,
        color: AnnotationColor = .red,
        lineWidth: Double = 3.0
    ) {
        self.id = id
        self.kind = kind
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.color = color
        self.lineWidth = lineWidth
    }
}

/// Privacy mosaic region in normalized coordinates.
public struct MosaicRect: Identifiable, Codable, Sendable, Equatable, Hashable {
    public var id: UUID
    public var rect: NormalizedRect
    public var blockScale: Double

    public init(
        id: UUID = UUID(),
        rect: NormalizedRect,
        blockScale: Double = 16.0
    ) {
        self.id = id
        self.rect = rect
        self.blockScale = blockScale
    }
}

/// Non-destructive edit state applied to a captured frame.
public struct ImageEditState: Codable, Sendable, Equatable, Hashable {
    public var cropRect: NormalizedRect?
    public var callouts: [MagnifierCallout]
    public var shapes: [ShapeAnnotation]
    public var mosaics: [MosaicRect]
    public var showTimestampWatermark: Bool
    public var customWatermarkDate: Date?
    public var customWatermarkText: String?

    public static let empty = ImageEditState()

    private enum CodingKeys: String, CodingKey {
        case cropRect
        case callouts
        case shapes
        case mosaics
        case showTimestampWatermark
        case customWatermarkDate
        case customWatermarkText
    }

    public init(
        cropRect: NormalizedRect? = nil,
        callouts: [MagnifierCallout] = [],
        shapes: [ShapeAnnotation] = [],
        mosaics: [MosaicRect] = [],
        showTimestampWatermark: Bool = false,
        customWatermarkDate: Date? = nil,
        customWatermarkText: String? = nil
    ) {
        self.cropRect = cropRect
        self.callouts = callouts
        self.shapes = shapes
        self.mosaics = mosaics
        self.showTimestampWatermark = showTimestampWatermark
        self.customWatermarkDate = customWatermarkDate
        self.customWatermarkText = customWatermarkText
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.cropRect = try container.decodeIfPresent(NormalizedRect.self, forKey: .cropRect)
        self.callouts = try container.decodeIfPresent([MagnifierCallout].self, forKey: .callouts) ?? []
        self.shapes = try container.decodeIfPresent([ShapeAnnotation].self, forKey: .shapes) ?? []
        self.mosaics = try container.decodeIfPresent([MosaicRect].self, forKey: .mosaics) ?? []
        self.showTimestampWatermark = try container.decodeIfPresent(Bool.self, forKey: .showTimestampWatermark) ?? false
        self.customWatermarkDate = try container.decodeIfPresent(Date.self, forKey: .customWatermarkDate)
        self.customWatermarkText = try container.decodeIfPresent(String.self, forKey: .customWatermarkText)
    }

    public var hasEdits: Bool {
        cropRect != nil || !callouts.isEmpty || !shapes.isEmpty || !mosaics.isEmpty || showTimestampWatermark
    }

    /// Resolves the final timestamp watermark string for preview and JPEG export.
    public func resolvedWatermarkText(defaultDate: Date, timeZone: TimeZone = .current) -> String {
        if let customText = customWatermarkText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customText.isEmpty {
            return customText
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: customWatermarkDate ?? defaultDate)
    }
}

/// Pure value-type undo/redo stack for `ImageEditState`.
public struct AnnotationHistory: Sendable, Equatable {
    private var undoStack: [ImageEditState]
    private var redoStack: [ImageEditState]
    public private(set) var current: ImageEditState
    public let maxDepth: Int

    public init(initial: ImageEditState = .empty, maxDepth: Int = 50) {
        self.current = initial
        self.undoStack = []
        self.redoStack = []
        self.maxDepth = max(1, maxDepth)
    }

    public var canUndo: Bool {
        !undoStack.isEmpty
    }

    public var canRedo: Bool {
        !redoStack.isEmpty
    }

    public mutating func push(_ state: ImageEditState) {
        guard state != current else { return }
        undoStack.append(current)
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        current = state
        redoStack.removeAll()
    }

    @discardableResult
    public mutating func undo() -> ImageEditState? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        current = previous
        return current
    }

    @discardableResult
    public mutating func redo() -> ImageEditState? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        current = next
        return current
    }

    public mutating func reset(to state: ImageEditState = .empty) {
        undoStack.removeAll()
        redoStack.removeAll()
        current = state
    }
}
