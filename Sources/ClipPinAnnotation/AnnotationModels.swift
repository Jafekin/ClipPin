import AppKit
import CoreGraphics
import Foundation

// MARK: - Required Public Contract

public enum AnnotationToolKind: String, CaseIterable, Codable, Sendable {
    case select, rectangle, ellipse, spotlight, arrow, polyline, pencil, marker,
         magnifier, text, watermark, serial, mosaicRect, mosaicBrush, autoMosaic, eraser
}

public struct AnnotationToolbarActionCallbacks {
    public var onFinishCopy: (() -> Void)?
    public var onPinToScreen: (() -> Void)?
    public var onSaveToFile: (() -> Void)?
    public var onTriggerOCR: (() -> Void)?
    public var onTriggerLongShot: (() -> Void)? // nil when hosted inside a Pin window
    public var onCancel: (() -> Void)?

    public init(
        onFinishCopy: (() -> Void)? = nil,
        onPinToScreen: (() -> Void)? = nil,
        onSaveToFile: (() -> Void)? = nil,
        onTriggerOCR: (() -> Void)? = nil,
        onTriggerLongShot: (() -> Void)? = nil,
        onCancel: (() -> Void)? = nil
    ) {
        self.onFinishCopy = onFinishCopy
        self.onPinToScreen = onPinToScreen
        self.onSaveToFile = onSaveToFile
        self.onTriggerOCR = onTriggerOCR
        self.onTriggerLongShot = onTriggerLongShot
        self.onCancel = onCancel
    }
}

// MARK: - Normalized Geometry & Color Primitives

/// Normalized color stored in sRGB component space (0...1).
public struct AnnotationColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0.0), 1.0)
        self.green = min(max(green, 0.0), 1.0)
        self.blue = min(max(blue, 0.0), 1.0)
        self.alpha = min(max(alpha, 0.0), 1.0)
    }

    public init(nsColor: NSColor) {
        let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.init(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            alpha: Double(converted.alphaComponent)
        )
    }

    public var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(red),
            green: CGFloat(green),
            blue: CGFloat(blue),
            alpha: CGFloat(alpha)
        )
    }

    public var cgColor: CGColor {
        nsColor.cgColor
    }

    public func withAlpha(_ newAlpha: Double) -> AnnotationColor {
        AnnotationColor(red: red, green: green, blue: blue, alpha: newAlpha)
    }

    public static let red = AnnotationColor(red: 1.0, green: 0.231, blue: 0.188)
    public static let orange = AnnotationColor(red: 1.0, green: 0.584, blue: 0.0)
    public static let yellow = AnnotationColor(red: 1.0, green: 0.8, blue: 0.0)
    public static let green = AnnotationColor(red: 0.204, green: 0.78, blue: 0.349)
    public static let blue = AnnotationColor(red: 0.0, green: 0.478, blue: 1.0)
    public static let purple = AnnotationColor(red: 0.686, green: 0.322, blue: 0.871)
    public static let white = AnnotationColor(red: 1.0, green: 1.0, blue: 1.0)
    public static let black = AnnotationColor(red: 0.11, green: 0.11, blue: 0.118)
    public static let gray = AnnotationColor(red: 0.55, green: 0.55, blue: 0.58)

    public static let palette: [AnnotationColor] = [
        .red, .orange, .yellow, .green, .blue, .purple, .white, .black
    ]
}

/// Top-left-origin normalized coordinate relative to the base image (`0...1` on each axis).
public struct NormalizedPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public init(cgPoint: CGPoint, in size: CGSize) {
        let w = max(Double(size.width), 1.0)
        let h = max(Double(size.height), 1.0)
        self.x = Double(cgPoint.x) / w
        self.y = Double(cgPoint.y) / h
    }

    public func cgPoint(in size: CGSize) -> CGPoint {
        CGPoint(x: CGFloat(x) * size.width, y: CGFloat(y) * size.height)
    }

    public func clamped(minX: Double = 0, maxX: Double = 1, minY: Double = 0, maxY: Double = 1) -> NormalizedPoint {
        NormalizedPoint(
            x: min(max(x, minX), maxX),
            y: min(max(y, minY), maxY)
        )
    }

    public func offsetBy(dx: Double, dy: Double) -> NormalizedPoint {
        NormalizedPoint(x: x + dx, y: y + dy)
    }
}

/// Top-left-origin normalized rectangle relative to the base image (`0...1` on each axis).
public struct NormalizedRect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public init(from a: NormalizedPoint, to b: NormalizedPoint) {
        self.x = min(a.x, b.x)
        self.y = min(a.y, b.y)
        self.width = abs(b.x - a.x)
        self.height = abs(b.y - a.y)
    }

    public init(cgRect: CGRect, in size: CGSize) {
        let w = max(Double(size.width), 1.0)
        let h = max(Double(size.height), 1.0)
        let std = cgRect.standardized
        self.x = Double(std.origin.x) / w
        self.y = Double(std.origin.y) / h
        self.width = Double(std.width) / w
        self.height = Double(std.height) / h
    }

    public var standardized: NormalizedRect {
        let rx = width < 0 ? x + width : x
        let ry = height < 0 ? y + height : y
        return NormalizedRect(x: rx, y: ry, width: abs(width), height: abs(height))
    }

    public var minX: Double { standardized.x }
    public var maxX: Double { let s = standardized; return s.x + s.width }
    public var minY: Double { standardized.y }
    public var maxY: Double { let s = standardized; return s.y + s.height }
    public var center: NormalizedPoint {
        let s = standardized
        return NormalizedPoint(x: s.x + s.width * 0.5, y: s.y + s.height * 0.5)
    }

    public func cgRect(in size: CGSize) -> CGRect {
        let s = standardized
        return CGRect(
            x: CGFloat(s.x) * size.width,
            y: CGFloat(s.y) * size.height,
            width: CGFloat(s.width) * size.width,
            height: CGFloat(s.height) * size.height
        )
    }

    public func offsetBy(dx: Double, dy: Double) -> NormalizedRect {
        let s = standardized
        return NormalizedRect(x: s.x + dx, y: s.y + dy, width: s.width, height: s.height)
    }

    public func clampedToUnit() -> NormalizedRect {
        let s = standardized
        let x0 = min(max(s.x, 0.0), 1.0)
        let y0 = min(max(s.y, 0.0), 1.0)
        let x1 = min(max(s.x + s.width, 0.0), 1.0)
        let y1 = min(max(s.y + s.height, 0.0), 1.0)
        return NormalizedRect(x: x0, y: y0, width: max(0.0, x1 - x0), height: max(0.0, y1 - y0))
    }

    public func intersects(_ other: NormalizedRect) -> Bool {
        let a = standardized
        let b = other.standardized
        return a.x < b.x + b.width && a.x + a.width > b.x && a.y < b.y + b.height && a.y + a.height > b.y
    }
}

// MARK: - Tool Options

public enum AnnotationShapeKind: String, Codable, Equatable, Sendable {
    case rectangle
    case ellipse
}

public enum SpotlightMode: String, Codable, Equatable, Sendable {
    case cutoutDim
    case highlightFill
}

public enum MosaicMode: String, Codable, Equatable, Sendable {
    case pixelate
    case blur
}

public enum MagnifierShape: String, Codable, Equatable, Sendable {
    case circle
    case rectangle
}

// MARK: - Watermark

public struct AnnotationWatermark: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var text: String
    public var color: AnnotationColor
    public var opacity: Double
    public var fontSize: Double // in image points
    public var rotationDegrees: Double

    public init(
        isEnabled: Bool = false,
        text: String = "ClipPin",
        color: AnnotationColor = .gray,
        opacity: Double = 0.25,
        fontSize: Double = 22.0,
        rotationDegrees: Double = -30.0
    ) {
        self.isEnabled = isEnabled
        self.text = text
        self.color = color
        self.opacity = min(max(opacity, 0.05), 1.0)
        self.fontSize = min(max(fontSize, 8.0), 96.0)
        self.rotationDegrees = rotationDegrees
    }

    public var isVisible: Bool {
        isEnabled && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Annotation Items

public enum AnnotationItemPayload: Codable, Equatable, Sendable {
    case shape(
        kind: AnnotationShapeKind,
        rect: NormalizedRect,
        color: AnnotationColor,
        lineWidth: Double,
        isFilled: Bool,
        isRounded: Bool
    )
    case spotlight(
        mode: SpotlightMode,
        rect: NormalizedRect,
        color: AnnotationColor,
        opacity: Double,
        isRounded: Bool
    )
    case arrow(
        start: NormalizedPoint,
        end: NormalizedPoint,
        color: AnnotationColor,
        lineWidth: Double,
        hasArrowhead: Bool
    )
    case polyline(
        points: [NormalizedPoint],
        color: AnnotationColor,
        lineWidth: Double,
        hasArrowhead: Bool
    )
    case stroke(
        points: [NormalizedPoint],
        isMarker: Bool,
        color: AnnotationColor,
        lineWidth: Double
    )
    case magnifier(
        sourceCenter: NormalizedPoint,
        sourceRadiusRatio: Double, // fraction of min(imagePointWidth, imagePointHeight)
        lensCenter: NormalizedPoint,
        lensRadiusRatio: Double, // fraction of min(imagePointWidth, imagePointHeight)
        zoom: Double,
        shape: MagnifierShape,
        borderColor: AnnotationColor,
        borderWidth: Double
    )
    case text(
        origin: NormalizedPoint,
        text: String,
        fontSize: Double, // in image points
        isBold: Bool,
        color: AnnotationColor,
        hasPillBackground: Bool
    )
    case serial(
        center: NormalizedPoint,
        number: Int,
        radiusPoints: Double, // in image points
        color: AnnotationColor,
        isFilled: Bool
    )
    case mosaicRect(
        rect: NormalizedRect,
        mode: MosaicMode,
        strength: Double,
        autoRedactionID: String?
    )
    case mosaicBrush(
        points: [NormalizedPoint],
        mode: MosaicMode,
        strength: Double,
        brushWidth: Double // in image points
    )
}

public struct AnnotationItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var payload: AnnotationItemPayload

    public init(id: UUID = UUID(), payload: AnnotationItemPayload) {
        self.id = id
        self.payload = payload
    }
}

// MARK: - Annotation Document

public struct AnnotationDocument: Codable, Equatable, Sendable {
    public var items: [AnnotationItem]
    public var watermark: AnnotationWatermark?
    public var serialNextNumber: Int

    public var isEmpty: Bool {
        items.isEmpty && !(watermark?.isVisible ?? false)
    }

    public init() {
        self.items = []
        self.watermark = nil
        self.serialNextNumber = 1
    }

    public init(
        items: [AnnotationItem],
        watermark: AnnotationWatermark? = nil,
        serialNextNumber: Int = 1
    ) {
        self.items = items
        self.watermark = watermark
        self.serialNextNumber = max(1, serialNextNumber)
    }

    public func encodedJSON() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(self)
    }

    public static func decode(from data: Data) -> AnnotationDocument? {
        let decoder = JSONDecoder()
        return try? decoder.decode(AnnotationDocument.self, from: data)
    }
}
