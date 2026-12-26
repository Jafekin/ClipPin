import Foundation

/// Last-used style parameters for an annotation tool, persisted per tool in `UserDefaults`.
public struct AnnotationToolStyle: Codable, Equatable, Sendable {
    public var color: AnnotationColor
    public var lineWidth: Double
    public var isFilled: Bool
    public var isRounded: Bool
    public var spotlightMode: SpotlightMode
    public var spotlightOpacity: Double
    public var arrowHasHead: Bool
    public var polylineHasHead: Bool
    public var fontSize: Double
    public var isBold: Bool
    public var textPillBackground: Bool
    public var watermarkText: String
    public var watermarkOpacity: Double
    public var watermarkFontSize: Double
    public var watermarkRotation: Double
    public var serialFilled: Bool
    public var serialRadius: Double
    public var mosaicMode: MosaicMode
    public var mosaicStrength: Double
    public var mosaicBrushWidth: Double
    public var magnifierZoom: Double
    public var magnifierShape: MagnifierShape

    public init(
        color: AnnotationColor = .red,
        lineWidth: Double = 3.0,
        isFilled: Bool = false,
        isRounded: Bool = true,
        spotlightMode: SpotlightMode = .cutoutDim,
        spotlightOpacity: Double = 0.52,
        arrowHasHead: Bool = true,
        polylineHasHead: Bool = true,
        fontSize: Double = 18.0,
        isBold: Bool = false,
        textPillBackground: Bool = false,
        watermarkText: String = "ClipPin",
        watermarkOpacity: Double = 0.25,
        watermarkFontSize: Double = 22.0,
        watermarkRotation: Double = -30.0,
        serialFilled: Bool = true,
        serialRadius: Double = 13.0,
        mosaicMode: MosaicMode = .pixelate,
        mosaicStrength: Double = 12.0,
        mosaicBrushWidth: Double = 18.0,
        magnifierZoom: Double = 2.5,
        magnifierShape: MagnifierShape = .circle
    ) {
        self.color = color
        self.lineWidth = lineWidth
        self.isFilled = isFilled
        self.isRounded = isRounded
        self.spotlightMode = spotlightMode
        self.spotlightOpacity = spotlightOpacity
        self.arrowHasHead = arrowHasHead
        self.polylineHasHead = polylineHasHead
        self.fontSize = fontSize
        self.isBold = isBold
        self.textPillBackground = textPillBackground
        self.watermarkText = watermarkText
        self.watermarkOpacity = watermarkOpacity
        self.watermarkFontSize = watermarkFontSize
        self.watermarkRotation = watermarkRotation
        self.serialFilled = serialFilled
        self.serialRadius = serialRadius
        self.mosaicMode = mosaicMode
        self.mosaicStrength = mosaicStrength
        self.mosaicBrushWidth = mosaicBrushWidth
        self.magnifierZoom = magnifierZoom
        self.magnifierShape = magnifierShape
    }

    public static func defaults(for tool: AnnotationToolKind) -> AnnotationToolStyle {
        switch tool {
        case .spotlight:
            return AnnotationToolStyle(color: .black, isRounded: true, spotlightMode: .cutoutDim, spotlightOpacity: 0.52)
        case .marker:
            return AnnotationToolStyle(color: .yellow, lineWidth: 16.0)
        case .pencil:
            return AnnotationToolStyle(color: .red, lineWidth: 3.0)
        case .arrow:
            return AnnotationToolStyle(color: .red, lineWidth: 3.5, arrowHasHead: true)
        case .polyline:
            return AnnotationToolStyle(color: .red, lineWidth: 3.0, polylineHasHead: true)
        case .text:
            return AnnotationToolStyle(color: .red, fontSize: 18.0, isBold: true, textPillBackground: false)
        case .watermark:
            return AnnotationToolStyle(color: .gray, watermarkText: "ClipPin", watermarkOpacity: 0.25, watermarkFontSize: 22.0, watermarkRotation: -30.0)
        case .serial:
            return AnnotationToolStyle(color: .red, serialFilled: true, serialRadius: 13.0)
        case .mosaicRect, .autoMosaic:
            return AnnotationToolStyle(mosaicMode: .pixelate, mosaicStrength: 12.0)
        case .mosaicBrush:
            return AnnotationToolStyle(mosaicMode: .pixelate, mosaicStrength: 12.0, mosaicBrushWidth: 20.0)
        case .magnifier:
            return AnnotationToolStyle(color: .white, lineWidth: 2.5, magnifierZoom: 2.5, magnifierShape: .circle)
        case .rectangle, .ellipse:
            return AnnotationToolStyle(color: .red, lineWidth: 3.0, isFilled: false, isRounded: true)
        case .select, .eraser:
            return AnnotationToolStyle()
        }
    }
}

final class AnnotationStyleStore {
    static let shared = AnnotationStyleStore()

    private let defaults: UserDefaults
    private let keyPrefix = "ClipPin.AnnotationStyle."

    init(userDefaults: UserDefaults = .standard) {
        self.defaults = userDefaults
    }

    func style(for tool: AnnotationToolKind) -> AnnotationToolStyle {
        let key = keyPrefix + tool.rawValue
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(AnnotationToolStyle.self, from: data) {
            return decoded
        }
        return AnnotationToolStyle.defaults(for: tool)
    }

    func setStyle(_ style: AnnotationToolStyle, for tool: AnnotationToolKind) {
        let key = keyPrefix + tool.rawValue
        if let data = try? JSONEncoder().encode(style) {
            defaults.set(data, forKey: key)
        }
    }

    func update(for tool: AnnotationToolKind, _ mutate: (inout AnnotationToolStyle) -> Void) -> AnnotationToolStyle {
        var current = style(for: tool)
        mutate(&current)
        setStyle(current, for: tool)
        return current
    }
}
