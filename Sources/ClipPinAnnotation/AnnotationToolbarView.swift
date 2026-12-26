import AppKit
import CoreGraphics
import CoreText
import Foundation

protocol AnnotationToolbarDelegate: AnyObject {
    var activeTool: AnnotationToolKind { get }
    var currentStyle: AnnotationToolStyle { get }
    var document: AnnotationDocument { get }
    var selectedItem: AnnotationItem? { get }
    var canUndo: Bool { get }
    var canRedo: Bool { get }
    var isDrawingPolyline: Bool { get }
    var autoMosaicStatusText: String { get }
    var autoMosaicBoxCount: Int { get }
    var showCaptureActions: Bool { get }
    var callbacks: AnnotationToolbarActionCallbacks { get }

    func toolbarDidSelectTool(_ tool: AnnotationToolKind)
    func toolbarDidUpdateStyle(_ mutate: (inout AnnotationToolStyle) -> Void)
    func toolbarDidClickUndo()
    func toolbarDidClickRedo()
    func toolbarDidClickFinishPolyline()
    func toolbarDidClickAutoMosaicAll()
    func toolbarDidClickDeleteSelected()
    func toolbarDidClickDuplicateSelected()
    func toolbarDidAdjustSerialNextNumber(delta: Int)
    func toolbarDidToggleWatermarkEnabled(_ enabled: Bool)
    func toolbarDidChangeWatermarkText(_ text: String)
    func toolbarDidRequestColorPanel(from sender: NSButton)
    func toolbarDidChangeLayout()
    func toolbarWillInvokeTerminalOrModalAction()
    func toolbarDidUnmountFromWindow()
}

// MARK: - Continuous Squircle & Optical Typography Helpers

enum ToolbarDrawing {
    /// Crisp concentric rounded rectangle `CGPath` shared identically by `NSVisualEffectView.maskImage`,
    /// glass veil fill, dual-hairline borders, and shadow path so all 4 corners have zero bleed or curvature drift.
    static func continuousRoundedCGPath(in rect: CGRect, radius rawRadius: CGFloat) -> CGPath {
        guard rect.width > 0 && rect.height > 0 else { return CGMutablePath() }
        let r = min(max(0, rawRadius), min(rect.width, rect.height) * 0.5)
        guard r > 0.25 else {
            return CGPath(rect: rect, transform: nil)
        }
        return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    static func makeMaskImage(size: CGSize, radius: CGFloat) -> NSImage? {
        guard size.width >= 2 && size.height >= 2 else { return nil }
        let img = NSImage(size: size, flipped: false) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.clear(rect)
            cg.addPath(continuousRoundedCGPath(in: rect, radius: radius))
            cg.setFillColor(NSColor.black.cgColor)
            cg.fillPath()
            return true
        }
        return img
    }

    /// Locale-invariant geometric `"Aa"` template icon (`isTemplate = true`) so `CFBundleDevelopmentRegion = zh_CN`
    /// never auto-substitutes SF Symbol `"textformat"` with squeezed Chinese `"格式"` text.
    static let textAaTemplateImage: NSImage = {
        let size = NSSize(width: 20, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            let baseFont = NSFont.systemFont(ofSize: 14.2, weight: .medium)
            let font: NSFont
            if let desc = baseFont.fontDescriptor.withDesign(.rounded),
               let rounded = NSFont(descriptor: desc, size: 14.2) {
                font = rounded
            } else {
                font = baseFont
            }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black,
                .kern: -0.2
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Aa", attributes: attrs))
            let ink = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            cg.textMatrix = .identity
            cg.textPosition = CGPoint(
                x: rect.midX - ink.midX,
                y: rect.midY - ink.midY
            )
            CTLineDraw(line, cg)
            return true
        }
        img.isTemplate = true
        return img
    }()

    /// Draws `text` optically dead-centered inside `rect` (in a flipped or unflipped `CGContext`)
    /// using CoreText glyph ink bounds anchored to `"H中2x"` vertical reference so CJK & Latin baselines align cleanly.
    static func drawCenteredLabel(
        _ text: String,
        in rect: CGRect,
        font: NSFont,
        color: NSColor,
        isFlippedContext: Bool,
        in ctx: CGContext
    ) {
        guard !text.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let inkBounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])

        let refLine = CTLineCreateWithAttributedString(NSAttributedString(string: "H中2x", attributes: attrs))
        let refBounds = CTLineGetBoundsWithOptions(refLine, [.useGlyphPathBounds])

        ctx.saveGState()
        ctx.translateBy(x: rect.midX, y: rect.midY)
        if isFlippedContext {
            ctx.scaleBy(x: 1, y: -1)
        }
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: -inkBounds.midX, y: -refBounds.midY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}

/// Dynamic Light/Dark vertical hairline divider that resolves color at draw time (never freezing a stale `CGColor`).
private final class ToolbarHairlineDividerView: NSView {
    override var isFlipped: Bool { true }
    override func isAccessibilityElement() -> Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color = isDark
            ? NSColor.white.withAlphaComponent(0.16)
            : NSColor.black.withAlphaComponent(0.13)
        ctx.setFillColor(color.cgColor)
        ctx.fill(bounds)
    }
}

/// Single-line watermark `NSTextField` exposing view-level VoiceOver `.textField` metadata directly.
final class WatermarkInputTextField: NSTextField {
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilityLabel() -> String? { "水印文字输入框" }
    override func accessibilityValue() -> String? {
        stringValue.isEmpty ? (placeholderString ?? "水印文字") : stringValue
    }
}

/// Appearance-reactive rounded input slot for `.watermark` text editing, updating Light/Dark fill & border
/// dynamically on `viewDidChangeEffectiveAppearance()` and optically centering its single-line `NSTextField`.
final class WatermarkInputContainerView: NSView {
    let textField: NSTextField
    override func isAccessibilityElement() -> Bool { false }

    init(frame frameRect: NSRect, text: String, delegate: NSTextFieldDelegate?) {
        let tf = WatermarkInputTextField(frame: .zero)
        self.textField = tf
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6.5
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.75

        tf.isBordered = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        tf.textColor = .labelColor
        tf.lineBreakMode = .byTruncatingTail
        tf.cell?.wraps = false
        tf.cell?.isScrollable = true
        tf.cell?.usesSingleLineMode = true
        tf.placeholderString = "水印文字"
        tf.setAccessibilityLabel("水印文字输入框")
        tf.stringValue = text
        tf.delegate = delegate
        addSubview(tf)

        layoutTextField()
        updateAppearanceColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        layoutTextField()
    }

    private func layoutTextField() {
        let fitH = ceil(textField.fittingSize.height)
        let tfH = min(bounds.height, max(14.0, fitH))
        let tfY = round((bounds.height - tfH) * 0.5)
        textField.frame = CGRect(
            x: 7.0,
            y: tfY,
            width: max(16.0, bounds.width - 14.0),
            height: tfH
        )
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAppearanceColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearanceColors()
    }

    func updateAppearanceColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isDark {
                layer?.backgroundColor = NSColor.black.withAlphaComponent(0.32).cgColor
                layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
            } else {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(0.90).cgColor
                layer?.borderColor = NSColor.black.withAlphaComponent(0.15).cgColor
            }
        }
        needsDisplay = true
    }
}

// MARK: - Capsule Surface & Glass Chrome

private final class ToolbarCapsuleChromeView: NSView {
    let cornerRadius: CGFloat

    override var isFlipped: Bool { true }

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              bounds.width > 2, bounds.height > 2 else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let outerPath = ToolbarDrawing.continuousRoundedCGPath(in: bounds, radius: cornerRadius)

        ctx.saveGState()
        ctx.addPath(outerPath)
        ctx.clip()

        let veilColor = isDark
            ? NSColor(calibratedWhite: 0.12, alpha: 0.78)
            : NSColor.white.withAlphaComponent(0.88)
        ctx.setFillColor(veilColor.cgColor)
        ctx.fill(bounds)

        // Outer hairline border
        let outerBorderRect = bounds.insetBy(dx: 0.375, dy: 0.375)
        let outerBorderPath = ToolbarDrawing.continuousRoundedCGPath(in: outerBorderRect, radius: max(1, cornerRadius - 0.375))
        ctx.addPath(outerBorderPath)
        ctx.setStrokeColor((isDark
            ? NSColor.black.withAlphaComponent(0.58)
            : NSColor.black.withAlphaComponent(0.13)).cgColor)
        ctx.setLineWidth(0.75)
        ctx.strokePath()

        // Inner crisp glass highlight rim
        let innerRect = bounds.insetBy(dx: 1.0, dy: 1.0)
        if innerRect.width > 2 && innerRect.height > 2 {
            let innerPath = ToolbarDrawing.continuousRoundedCGPath(in: innerRect, radius: max(1, cornerRadius - 1.0))
            ctx.addPath(innerPath)
            ctx.setStrokeColor((isDark
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor.white.withAlphaComponent(0.72)).cgColor)
            ctx.setLineWidth(0.5)
            ctx.strokePath()
        }
        ctx.restoreGState()
    }
}

private final class ToolbarCapsuleView: NSView {
    let effectView = NSVisualEffectView()
    private let chromeView = ToolbarCapsuleChromeView(cornerRadius: 12)
    let contentView = NSView()
    private var lastMaskedSize: CGSize = .zero

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.20
        layer?.shadowRadius = 9
        layer?.shadowOffset = CGSize(width: 0, height: -2)

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        addSubview(effectView)

        addSubview(chromeView)

        contentView.wantsLayer = true
        addSubview(contentView)

        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        effectView.frame = bounds
        chromeView.frame = bounds
        contentView.frame = bounds
        if bounds.size != lastMaskedSize && bounds.width >= 4 && bounds.height >= 4 {
            lastMaskedSize = bounds.size
            effectView.maskImage = ToolbarDrawing.makeMaskImage(size: bounds.size, radius: 12)
            layer?.shadowPath = ToolbarDrawing.continuousRoundedCGPath(in: bounds, radius: 12)
        }
        chromeView.needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.shadowOpacity = isDark ? 0.34 : 0.16
        chromeView.needsDisplay = true
    }
}

// MARK: - Custom Continuous Controls

final class ToolbarIconButton: NSButton {
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    var isSelectedTool = false {
        didSet { needsDisplay = true; updateAppearance() }
    }
    var customTint: NSColor? {
        didSet { needsDisplay = true; updateAppearance() }
    }
    var isPrimaryAccentPill = false {
        didSet { needsDisplay = true; updateAppearance() }
    }
    var explicitAccessibilityLabel: String?

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        if let base = explicitAccessibilityLabel ?? toolTip, !base.isEmpty {
            return isSelectedTool ? "\(base)（已选中）" : base
        }
        return "工具栏按钮"
    }
    override func accessibilityValue() -> Any? {
        if isSelectedTool { return "已选中" }
        return isEnabled ? "可用" : "不可用"
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 7.5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        focusRingType = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func updateAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isPrimaryAccentPill {
            let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
            layer?.backgroundColor = accent.withAlphaComponent(isHovered ? 0.88 : 1.0).cgColor
            layer?.borderWidth = 0.5
            layer?.borderColor = NSColor.white.withAlphaComponent(0.28).cgColor
            contentTintColor = .white
            return
        }
        if !isEnabled {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
            contentTintColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.36 : 0.28)
            return
        }
        if isSelectedTool {
            let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
            layer?.backgroundColor = accent.withAlphaComponent(isDark ? 0.30 : 0.16).cgColor
            layer?.borderWidth = 0.75
            layer?.borderColor = accent.withAlphaComponent(isDark ? 0.58 : 0.36).cgColor
            contentTintColor = accent
        } else if isHovered {
            layer?.borderWidth = 0
            if customTint == .systemRed {
                layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(isDark ? 0.22 : 0.13).cgColor
                contentTintColor = .systemRed
            } else {
                layer?.backgroundColor = (
                    isDark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.065)
                ).cgColor
                contentTintColor = customTint ?? .labelColor
            }
        } else {
            layer?.borderWidth = 0
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = customTint ?? .labelColor
        }
    }
}

/// Custom continuous pill segmented control with CoreText ink-centered `11.5pt` medium labels,
/// vibrant active accent pill, hover feedback, and zero boxy AppKit `NSSegmentedControl` chrome.
final class ToolbarPillSegmentedControl: NSControl {
    var items: [String] {
        didSet { needsDisplay = true }
    }
    var selectedSegment: Int {
        didSet { needsDisplay = true }
    }
    var accessibilityGroupTitle: String = "工具模式"
    private var hoveredSegment: Int?
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        let current = items.indices.contains(selectedSegment) ? items[selectedSegment] : ""
        return "\(accessibilityGroupTitle)：\(items.joined(separator: " / "))（当前：\(current)）"
    }
    override func accessibilityValue() -> Any? {
        items.indices.contains(selectedSegment) ? items[selectedSegment] : nil
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !items.isEmpty else { return false }
        selectedSegment = (selectedSegment + 1) % items.count
        if let action {
            sendAction(action, to: target)
        }
        return true
    }

    init(items: [String], selected: Int, frame: NSRect, target: AnyObject?, action: Selector?) {
        self.items = items
        self.selectedSegment = selected
        super.init(frame: frame)
        self.target = target
        self.action = action
        wantsLayer = true
        focusRingType = .none
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func computedSegmentRects() -> [CGRect] {
        guard !items.isEmpty else { return [] }
        let innerBounds = bounds.insetBy(dx: 2.0, dy: 2.0)
        guard innerBounds.width > 4 else { return [] }

        let measureFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let measuredWidths: [CGFloat] = items.map { title in
            let line = CTLineCreateWithAttributedString(
                NSAttributedString(string: title, attributes: [.font: measureFont])
            )
            let ink = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            return max(14.0, ceil(ink.width))
        }
        let totalTextW = measuredWidths.reduce(0, +)
        let extraPerSeg = max(4.0, (innerBounds.width - totalTextW) / CGFloat(items.count))
        let rawSegWidths = measuredWidths.map { $0 + extraPerSeg }
        let rawTotal = max(1.0, rawSegWidths.reduce(0, +))
        let scale = innerBounds.width / rawTotal

        var rects: [CGRect] = []
        var cursorX = innerBounds.minX
        for i in items.indices {
            let w = (i == items.count - 1)
                ? max(1.0, innerBounds.maxX - cursorX)
                : round(rawSegWidths[i] * scale)
            rects.append(CGRect(x: cursorX, y: innerBounds.minY, width: w, height: innerBounds.height))
            cursorX += w
        }
        return rects
    }

    private func segmentIndex(at point: CGPoint) -> Int? {
        guard !items.isEmpty, bounds.contains(point) else { return nil }
        let rects = computedSegmentRects()
        for (i, r) in rects.enumerated() where point.x <= r.maxX || i == rects.count - 1 {
            return i
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let next = segmentIndex(at: pt)
        if next != hoveredSegment {
            hoveredSegment = next
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredSegment != nil {
            hoveredSegment = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = segmentIndex(at: pt) {
            selectedSegment = idx
            if let action {
                sendAction(action, to: target)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, !items.isEmpty else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue

        // Outer recessed continuous pill track
        let trackPath = ToolbarDrawing.continuousRoundedCGPath(in: bounds, radius: 7.5)
        ctx.saveGState()
        ctx.addPath(trackPath)
        ctx.setFillColor((isDark
            ? NSColor.white.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.055)).cgColor)
        ctx.fillPath()

        let trackBorderPath = ToolbarDrawing.continuousRoundedCGPath(in: bounds.insetBy(dx: 0.25, dy: 0.25), radius: 7.25)
        ctx.addPath(trackBorderPath)
        ctx.setStrokeColor((isDark
            ? NSColor.white.withAlphaComponent(0.11)
            : NSColor.black.withAlphaComponent(0.08)).cgColor)
        ctx.setLineWidth(0.5)
        ctx.strokePath()

        let count = items.count
        let segRects = computedSegmentRects()

        // Subtle hairline divider only between two inactive segments
        for i in 1..<count where segRects.indices.contains(i) {
            if i != selectedSegment && (i - 1) != selectedSegment {
                let divX = round(segRects[i].minX) + 0.25
                ctx.setStrokeColor(NSColor.labelColor.withAlphaComponent(isDark ? 0.16 : 0.13).cgColor)
                ctx.setLineWidth(0.5)
                ctx.move(to: CGPoint(x: divX, y: bounds.minY + 6.5))
                ctx.addLine(to: CGPoint(x: divX, y: bounds.maxY - 6.5))
                ctx.strokePath()
            }
        }

        for (i, title) in items.enumerated() where segRects.indices.contains(i) {
            let segRect = segRects[i]
            let isSelected = (i == selectedSegment)
            let isHovered = (i == hoveredSegment)

            if isSelected {
                let pillPath = ToolbarDrawing.continuousRoundedCGPath(in: segRect, radius: 5.8)
                ctx.saveGState()
                ctx.setShadow(
                    offset: CGSize(width: 0, height: 0.8),
                    blur: 2.2,
                    color: NSColor.black.withAlphaComponent(isDark ? 0.32 : 0.18).cgColor
                )
                ctx.addPath(pillPath)
                ctx.setFillColor(accent.cgColor)
                ctx.fillPath()
                ctx.restoreGState()

                let innerRim = ToolbarDrawing.continuousRoundedCGPath(in: segRect.insetBy(dx: 0.35, dy: 0.35), radius: 5.45)
                ctx.addPath(innerRim)
                ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.24).cgColor)
                ctx.setLineWidth(0.5)
                ctx.strokePath()
            } else if isHovered {
                let hoverPath = ToolbarDrawing.continuousRoundedCGPath(in: segRect.insetBy(dx: 0.5, dy: 0.5), radius: 5.5)
                ctx.addPath(hoverPath)
                ctx.setFillColor((isDark
                    ? NSColor.white.withAlphaComponent(0.08)
                    : NSColor.black.withAlphaComponent(0.045)).cgColor)
                ctx.fillPath()
            }

            let font = NSFont.systemFont(ofSize: 11.5, weight: isSelected ? .semibold : .medium)
            let textColor = isSelected
                ? NSColor.white
                : NSColor.labelColor.withAlphaComponent(isDark ? 0.88 : 0.82)
            ToolbarDrawing.drawCenteredLabel(
                title,
                in: segRect,
                font: font,
                color: textColor,
                isFlippedContext: true,
                in: ctx
            )
        }

        ctx.restoreGState()
    }
}

typealias ToolbarSegmentControl = ToolbarPillSegmentedControl

/// Custom continuous pill toggle / action button matching `ToolbarPillSegmentedControl` aesthetics.
final class ToolbarPillButton: NSButton {
    var isToggleMode = false
    var pillLabel: String = "" {
        didSet { needsDisplay = true }
    }
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        let base = (toolTip?.isEmpty == false) ? toolTip! : pillLabel
        if isToggleMode {
            return "\(base)（\(state == .on ? "已开启" : "未开启")）"
        }
        return base
    }
    override func accessibilityValue() -> Any? {
        if isToggleMode {
            return state == .on ? "已开启" : "未开启"
        }
        return isEnabled ? pillLabel : "\(pillLabel)（不可用）"
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        performClick(nil)
        return true
    }

    init(title: String, isToggle: Bool, isOn: Bool = false, frame: NSRect, target: AnyObject?, action: Selector?) {
        self.pillLabel = title
        self.isToggleMode = isToggle
        super.init(frame: frame)
        self.isBordered = false
        self.title = ""
        self.focusRingType = .none
        self.setButtonType(isToggle ? .pushOnPushOff : .momentaryPushIn)
        self.state = isOn ? .on : .off
        self.target = target
        self.action = action
        self.wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        let active = isToggleMode && (state == .on)

        let path = ToolbarDrawing.continuousRoundedCGPath(in: bounds.insetBy(dx: 0.25, dy: 0.25), radius: 6.2)
        ctx.saveGState()

        if !isEnabled {
            ctx.addPath(path)
            ctx.setFillColor((isDark ? NSColor.white.withAlphaComponent(0.04) : NSColor.black.withAlphaComponent(0.03)).cgColor)
            ctx.fillPath()
            ToolbarDrawing.drawCenteredLabel(
                pillLabel,
                in: bounds,
                font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                color: NSColor.labelColor.withAlphaComponent(0.32),
                isFlippedContext: true,
                in: ctx
            )
            ctx.restoreGState()
            return
        }

        if active {
            ctx.addPath(path)
            ctx.setFillColor(accent.withAlphaComponent(isDark ? 0.30 : 0.16).cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(accent.withAlphaComponent(isDark ? 0.62 : 0.40).cgColor)
            ctx.setLineWidth(0.75)
            ctx.strokePath()
        } else {
            let bgAlpha: CGFloat = isHovered ? (isDark ? 0.13 : 0.08) : (isDark ? 0.08 : 0.05)
            ctx.addPath(path)
            ctx.setFillColor((isDark ? NSColor.white : NSColor.black).withAlphaComponent(bgAlpha).cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor((isDark ? NSColor.white.withAlphaComponent(0.11) : NSColor.black.withAlphaComponent(0.08)).cgColor)
            ctx.setLineWidth(0.5)
            ctx.strokePath()
        }

        let labelColor = active
            ? (isDark ? NSColor.white : accent)
            : NSColor.labelColor.withAlphaComponent(isDark ? 0.88 : 0.84)
        ToolbarDrawing.drawCenteredLabel(
            pillLabel,
            in: bounds,
            font: NSFont.systemFont(ofSize: 11.5, weight: active ? .semibold : .medium),
            color: labelColor,
            isFlippedContext: true,
            in: ctx
        )
        ctx.restoreGState()
    }
}

/// Custom color swatch control with unclipped active drop shadow, crisp white ring,
/// and boosted Light/Dark contrast rims (`white 0.38` 1.0pt on dark-on-dark black, `black 0.26` 1.0pt on light-on-light white).
final class ColorSwatchButton: NSButton {
    var swatchColor: AnnotationColor = .red {
        didSet { needsDisplay = true }
    }
    var swatchName: String = "颜色"
    var isActiveSwatch: Bool = false {
        didSet { needsDisplay = true }
    }
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        isActiveSwatch ? "颜色：\(swatchName)（已选中）" : "颜色：\(swatchName)"
    }
    override func accessibilityValue() -> Any? {
        isActiveSwatch ? "\(swatchName)（已选中）" : swatchName
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        performClick(nil)
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        focusRingType = .none
        wantsLayer = true
        layer?.masksToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        let inset: CGFloat = isActiveSwatch ? 2.2 : (isHovered ? 2.6 : 3.2)
        let circle = bounds.insetBy(dx: inset, dy: inset)

        ctx.saveGState()
        if isActiveSwatch {
            ctx.setShadow(
                offset: CGSize(width: 0, height: 1.0),
                blur: 3.2,
                color: NSColor.black.withAlphaComponent(isDark ? 0.55 : 0.34).cgColor
            )
            let ringRect = circle.insetBy(dx: -1.65, dy: -1.65)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: ringRect)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)

            ctx.setStrokeColor(accent.withAlphaComponent(isDark ? 0.88 : 0.78).cgColor)
            ctx.setLineWidth(1.05)
            ctx.strokeEllipse(in: ringRect)
        }

        // Main color fill
        ctx.setFillColor(swatchColor.cgColor)
        ctx.fillEllipse(in: circle)

        // Adaptive contrast border so white on Light glass and black on Dark glass pop crisply
        let lum = 0.299 * swatchColor.red + 0.587 * swatchColor.green + 0.114 * swatchColor.blue
        let borderColor: NSColor
        let borderWidth: CGFloat
        if lum > 0.85 {
            borderColor = isDark
                ? NSColor.white.withAlphaComponent(0.32)
                : NSColor.black.withAlphaComponent(0.28)
            borderWidth = isDark ? 0.85 : 1.0
        } else if lum < 0.18 {
            borderColor = isDark
                ? NSColor.white.withAlphaComponent(0.40)
                : NSColor.black.withAlphaComponent(0.20)
            borderWidth = isDark ? 1.0 : 0.85
        } else {
            borderColor = NSColor.black.withAlphaComponent(0.14)
            borderWidth = 0.75
        }
        ctx.setStrokeColor(borderColor.cgColor)
        ctx.setLineWidth(borderWidth)
        ctx.strokeEllipse(in: circle.insetBy(dx: borderWidth * 0.25, dy: borderWidth * 0.25))
        ctx.restoreGState()
    }
}

/// Visual stroke-width dot selector (CleanShot X / PixPin style).
final class StrokeWidthDotButton: NSButton {
    var dotDiameter: CGFloat = 5.0 {
        didSet { needsDisplay = true }
    }
    var strokeWidthPt: Double = 4.0
    var presetAccessibilityLabel: String?
    var isActivePreset: Bool = false {
        didSet { needsDisplay = true }
    }
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        let base = presetAccessibilityLabel ?? toolTip ?? "线条粗细"
        return isActivePreset ? "\(base)（已选中）" : base
    }
    override func accessibilityValue() -> Any? {
        let ptText = strokeWidthPt.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(strokeWidthPt))pt"
            : String(format: "%.1fpt", strokeWidthPt)
        return isActivePreset ? "\(ptText)（已选中）" : ptText
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        performClick(nil)
        return true
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        title = ""
        focusRingType = .none
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        let pillPath = ToolbarDrawing.continuousRoundedCGPath(in: bounds.insetBy(dx: 0.5, dy: 0.5), radius: 6.2)

        ctx.saveGState()
        if isActivePreset {
            ctx.addPath(pillPath)
            ctx.setFillColor(accent.withAlphaComponent(isDark ? 0.30 : 0.16).cgColor)
            ctx.fillPath()
            ctx.addPath(pillPath)
            ctx.setStrokeColor(accent.withAlphaComponent(isDark ? 0.58 : 0.36).cgColor)
            ctx.setLineWidth(0.75)
            ctx.strokePath()
        } else if isHovered {
            ctx.addPath(pillPath)
            ctx.setFillColor((isDark ? NSColor.white.withAlphaComponent(0.11) : NSColor.black.withAlphaComponent(0.06)).cgColor)
            ctx.fillPath()
        }

        let d = min(max(3.5, dotDiameter), min(bounds.width, bounds.height) - 8)
        let dotRect = CGRect(
            x: bounds.midX - d * 0.5,
            y: bounds.midY - d * 0.5,
            width: d,
            height: d
        )
        let dotColor = isActivePreset ? accent : NSColor.labelColor.withAlphaComponent(0.84)
        ctx.setFillColor(dotColor.cgColor)
        ctx.fillEllipse(in: dotRect)
        ctx.restoreGState()
    }
}

/// Continuous secondary-toolbar parameter slider with complete macOS VoiceOver label, role, and formatted value.
final class ToolbarContinuousSlider: NSSlider {
    var parameterTitle: String = ""
    var valueFormatter: ((Double) -> String)?

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .slider }
    override func accessibilityLabel() -> String? {
        parameterTitle.isEmpty ? "参数调节滑块" : "\(parameterTitle)调节滑块"
    }
    override func accessibilityValue() -> Any? {
        if let valueFormatter {
            return valueFormatter(doubleValue)
        }
        if maxValue <= 1.0 {
            return "\(Int((doubleValue * 100.0).rounded()))%"
        }
        return "\(Int(doubleValue.rounded()))"
    }
}

// MARK: - Main AnnotationToolbarView

final class AnnotationToolbarView: NSView, NSTextFieldDelegate {
    weak var delegate: AnnotationToolbarDelegate?

    private let primaryCapsule = ToolbarCapsuleView()
    private let secondaryCapsule = ToolbarCapsuleView()
    private var primaryButtons: [String: ToolbarIconButton] = [:]
    private var undoButton: ToolbarIconButton?
    private var redoButton: ToolbarIconButton?
    private var watermarkTextField: NSTextField?
    private var strokePresetsInFlight: [Double] = [2.0, 4.0, 7.0]
    private var wasMountedInWindow = false

    private let primaryHeight: CGFloat = 42
    private let secondaryHeight: CGFloat = 36
    private let capsuleGap: CGFloat = 6
    private let outerPadX: CGFloat = 4
    private let outerPadTop: CGFloat = 2
    private let outerPadBottom: CGFloat = 6

    private static let swatchTooltips = [
        "红色", "橙色", "黄色", "绿色", "蓝色", "紫色", "白色", "黑色"
    ]

    private enum PrimaryGroup: String, CaseIterable {
        case select
        case shape
        case spotlight
        case arrow
        case brush
        case magnifier
        case text
        case serial
        case mosaic
        case eraser

        func defaultTool(current: AnnotationToolKind) -> AnnotationToolKind {
            switch self {
            case .select: return .select
            case .shape: return (current == .ellipse) ? .ellipse : .rectangle
            case .spotlight: return .spotlight
            case .arrow: return (current == .polyline) ? .polyline : .arrow
            case .brush: return (current == .marker) ? .marker : .pencil
            case .magnifier: return .magnifier
            case .text: return (current == .watermark) ? .watermark : .text
            case .serial: return .serial
            case .mosaic:
                if current == .mosaicBrush || current == .autoMosaic { return current }
                return .mosaicRect
            case .eraser: return .eraser
            }
        }

        func contains(_ tool: AnnotationToolKind) -> Bool {
            switch self {
            case .select: return tool == .select
            case .shape: return tool == .rectangle || tool == .ellipse
            case .spotlight: return tool == .spotlight
            case .arrow: return tool == .arrow || tool == .polyline
            case .brush: return tool == .pencil || tool == .marker
            case .magnifier: return tool == .magnifier
            case .text: return tool == .text || tool == .watermark
            case .serial: return tool == .serial
            case .mosaic: return tool == .mosaicRect || tool == .mosaicBrush || tool == .autoMosaic
            case .eraser: return tool == .eraser
            }
        }

        func symbolName(activeTool: AnnotationToolKind, style: AnnotationToolStyle) -> String {
            switch self {
            case .select:
                return "cursorarrow"
            case .shape:
                return activeTool == .ellipse ? "circle" : "square"
            case .spotlight:
                return "scope"
            case .arrow:
                if activeTool == .polyline {
                    return "point.topleft.down.curvedto.point.bottomright.up"
                }
                if activeTool == .arrow && !style.arrowHasHead {
                    return "line.diagonal"
                }
                return "arrow.up.right"
            case .brush:
                return activeTool == .marker ? "highlighter" : "pencil.tip"
            case .magnifier:
                return "plus.magnifyingglass"
            case .text:
                return activeTool == .watermark ? "seal" : "textformat"
            case .serial:
                return "1.circle"
            case .mosaic:
                return "square.grid.3x3"
            case .eraser:
                return "eraser"
            }
        }

        func iconImage(activeTool: AnnotationToolKind, style: AnnotationToolStyle, symbolConfig: NSImage.SymbolConfiguration) -> NSImage? {
            if self == .text && activeTool != .watermark {
                return ToolbarDrawing.textAaTemplateImage
            }
            let sym = symbolName(activeTool: activeTool, style: style)
            return NSImage(systemSymbolName: sym, accessibilityDescription: tooltip)?
                .withSymbolConfiguration(symbolConfig)
        }

        var tooltip: String {
            switch self {
            case .select: return "选择与移动 (V) · ⌥拖拽复制 · ⌃拖拽关闭吸附 · Tab 切换 · 方向键微移 · ⌘[/] 调层级 · ⌘D 复制 · ⌫ 删除"
            case .shape: return "形状：矩形 (R) / 椭圆 (O) · 按住 ⇧ 正方/正圆"
            case .spotlight: return "聚光灯 / 高亮 (S)"
            case .arrow: return "箭头 / 直线 (A / L) · 折线 (⇧L) · 按住 ⇧ 45° 吸附"
            case .brush: return "画笔 / 荧光笔 (B / H)"
            case .magnifier: return "放大镜 (M)"
            case .text: return "文字 (T) / 水印 (W)"
            case .serial: return "序号标记 (N)"
            case .mosaic: return "马赛克 / 模糊 / 智能文字打码 (X)"
            case .eraser: return "橡皮擦 (E)"
            }
        }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(primaryCapsule)
        addSubview(secondaryCapsule)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let contentW = max(primaryCapsule.frame.width, secondaryCapsule.isHidden ? 0 : secondaryCapsule.frame.width)
        let contentH = primaryHeight + (secondaryCapsule.isHidden ? 0 : capsuleGap + secondaryHeight)
        return NSSize(
            width: max(contentW + outerPadX * 2, 200),
            height: contentH + outerPadTop + outerPadBottom
        )
    }

    override func layout() {
        super.layout()
        positionCapsulesWithinBounds()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            wasMountedInWindow = true
        } else if wasMountedInWindow {
            wasMountedInWindow = false
            delegate?.toolbarDidUnmountFromWindow()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshAppearanceRecursively(in: self)
    }

    private func refreshAppearanceRecursively(in root: NSView) {
        if let iconBtn = root as? ToolbarIconButton {
            iconBtn.updateAppearance()
        } else if let wmBox = root as? WatermarkInputContainerView {
            wmBox.updateAppearanceColors()
        }
        root.needsDisplay = true
        for child in root.subviews {
            refreshAppearanceRecursively(in: child)
        }
    }

    func rebuildAll() {
        rebuildPrimaryBar()
        rebuildSecondaryBar()
        relayoutCapsules()
    }

    func updateState() {
        guard let delegate else { return }
        let active = delegate.activeTool
        let style = delegate.currentStyle
        let symConfig = NSImage.SymbolConfiguration(pointSize: 14.0, weight: .medium)

        for group in PrimaryGroup.allCases {
            guard let btn = primaryButtons[group.rawValue] else { continue }
            let isSelected = group.contains(active)
            btn.image = group.iconImage(activeTool: active, style: style, symbolConfig: symConfig)
            stylePrimaryButton(btn, selected: isSelected)
        }

        undoButton?.isEnabled = delegate.canUndo
        undoButton?.updateAppearance()
        redoButton?.isEnabled = delegate.canRedo
        redoButton?.updateAppearance()
        rebuildSecondaryBar()
        relayoutCapsules()
    }

    private func positionCapsulesWithinBounds() {
        let availW = max(bounds.width, primaryCapsule.frame.width + outerPadX * 2)
        let primaryX = max(outerPadX, round((availW - primaryCapsule.frame.width) * 0.5))
        primaryCapsule.frame.origin = CGPoint(x: primaryX, y: outerPadTop)

        if !secondaryCapsule.isHidden {
            let secX = max(outerPadX, round((availW - secondaryCapsule.frame.width) * 0.5))
            secondaryCapsule.frame.origin = CGPoint(
                x: secX,
                y: outerPadTop + primaryHeight + capsuleGap
            )
        }
    }

    private func relayoutCapsules() {
        let contentW = max(primaryCapsule.frame.width, secondaryCapsule.isHidden ? 0 : secondaryCapsule.frame.width)
        let totalW = contentW + outerPadX * 2
        let totalH = outerPadTop + primaryHeight + (secondaryCapsule.isHidden ? 0 : capsuleGap + secondaryHeight) + outerPadBottom
        setFrameSize(NSSize(width: totalW, height: totalH))
        positionCapsulesWithinBounds()
        invalidateIntrinsicContentSize()
        delegate?.toolbarDidChangeLayout()
    }

    // MARK: - Primary Bar

    private func rebuildPrimaryBar() {
        let host = primaryCapsule.contentView
        host.subviews.forEach { $0.removeFromSuperview() }
        primaryButtons.removeAll()
        guard let delegate else { return }

        var x: CGFloat = 8
        let btnSize: CGFloat = 30
        let step: CGFloat = 32
        let midY = (primaryHeight - btnSize) * 0.5
        let active = delegate.activeTool
        let style = delegate.currentStyle

        let symConfig = NSImage.SymbolConfiguration(pointSize: 14.0, weight: .medium)
        for group in PrimaryGroup.allCases {
            let btn = makeIconButton(
                symbol: group.symbolName(activeTool: active, style: style),
                tooltip: group.tooltip,
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handlePrimaryToolClick(_:))
            )
            btn.image = group.iconImage(activeTool: active, style: style, symbolConfig: symConfig)
            btn.identifier = NSUserInterfaceItemIdentifier(group.rawValue)
            stylePrimaryButton(btn, selected: group.contains(active))
            host.addSubview(btn)
            primaryButtons[group.rawValue] = btn
            x += step
        }

        x += 5
        host.addSubview(makeDivider(x: x, height: primaryHeight))
        x += 8

        let uBtn = makeIconButton(
            symbol: "arrow.uturn.backward",
            tooltip: "撤销 (⌘Z)",
            frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
            target: self,
            action: #selector(handleUndo)
        )
        uBtn.isEnabled = delegate.canUndo
        uBtn.updateAppearance()
        host.addSubview(uBtn)
        undoButton = uBtn
        x += step

        let rBtn = makeIconButton(
            symbol: "arrow.uturn.forward",
            tooltip: "重做 (⇧⌘Z)",
            frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
            target: self,
            action: #selector(handleRedo)
        )
        rBtn.isEnabled = delegate.canRedo
        rBtn.updateAppearance()
        host.addSubview(rBtn)
        redoButton = rBtn
        x += step

        x += 5
        host.addSubview(makeDivider(x: x, height: primaryHeight))
        x += 8

        if delegate.showCaptureActions {
            let ocrBtn = makeIconButton(
                symbol: "text.viewfinder",
                tooltip: "文字识别 OCR",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleOCR)
            )
            host.addSubview(ocrBtn)
            x += step

            if delegate.callbacks.onTriggerLongShot != nil {
                let lsBtn = makeIconButton(
                    symbol: "arrow.up.and.down.text.horizontal",
                    tooltip: "滚动长截图",
                    frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                    target: self,
                    action: #selector(handleLongShot)
                )
                host.addSubview(lsBtn)
                x += step
            }

            let saveBtn = makeIconButton(
                symbol: "square.and.arrow.down",
                tooltip: "保存为 PNG (⌘S)",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleSave)
            )
            host.addSubview(saveBtn)
            x += step

            let pinBtn = makeIconButton(
                symbol: "pin",
                tooltip: "贴到桌面 (⌘T)",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handlePin)
            )
            host.addSubview(pinBtn)
            x += step

            let cancelBtn = makeIconButton(
                symbol: "xmark",
                tooltip: "取消 (ESC)",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleCancel)
            )
            cancelBtn.customTint = .systemRed
            host.addSubview(cancelBtn)
            x += step + 2

            let doneBtn = makeIconButton(
                symbol: "checkmark",
                tooltip: "完成并复制 (↵ / ⌘C)",
                frame: CGRect(x: x, y: midY, width: 36, height: btnSize),
                target: self,
                action: #selector(handleFinishCopy)
            )
            doneBtn.isPrimaryAccentPill = true
            host.addSubview(doneBtn)
            x += 38
        } else {
            let ocrBtn = makeIconButton(
                symbol: "text.viewfinder",
                tooltip: "文字识别 OCR",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleOCR)
            )
            host.addSubview(ocrBtn)
            x += step

            let saveBtn = makeIconButton(
                symbol: "square.and.arrow.down",
                tooltip: "另存为 PNG (⌘S)",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleSave)
            )
            host.addSubview(saveBtn)
            x += step + 2

            if delegate.callbacks.onCancel != nil {
                let cancelBtn = makeIconButton(
                    symbol: "xmark",
                    tooltip: "取消修改 (ESC)",
                    frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                    target: self,
                    action: #selector(handleCancel)
                )
                cancelBtn.customTint = .systemRed
                host.addSubview(cancelBtn)
                x += step + 2
            }

            let doneBtn = makeIconButton(
                symbol: "checkmark",
                tooltip: "完成标注 (ESC)",
                frame: CGRect(x: x, y: midY, width: 36, height: btnSize),
                target: self,
                action: #selector(handleFinishCopy)
            )
            doneBtn.isPrimaryAccentPill = true
            host.addSubview(doneBtn)
            x += 38
        }

        primaryCapsule.frame = CGRect(x: 0, y: 0, width: x + 7, height: primaryHeight)
    }

    // MARK: - Secondary Style Bar

    private func rebuildSecondaryBar() {
        let host = secondaryCapsule.contentView
        host.subviews.forEach { $0.removeFromSuperview() }
        watermarkTextField = nil
        guard let delegate else {
            secondaryCapsule.isHidden = true
            return
        }

        let tool = delegate.activeTool
        let selectedItem = delegate.selectedItem
        let style = delegate.currentStyle
        var x: CGFloat = 8

        func addColors() {
            let activeColor = style.color
            let btnSize: CGFloat = 22
            for (idx, swatch) in AnnotationColor.palette.enumerated() {
                let btn = ColorSwatchButton(frame: CGRect(
                    x: x,
                    y: (secondaryHeight - btnSize) * 0.5,
                    width: btnSize,
                    height: btnSize
                ))
                btn.swatchColor = swatch
                btn.isActiveSwatch = abs(activeColor.red - swatch.red) < 0.04 &&
                    abs(activeColor.green - swatch.green) < 0.04 &&
                    abs(activeColor.blue - swatch.blue) < 0.04
                if Self.swatchTooltips.indices.contains(idx) {
                    btn.swatchName = Self.swatchTooltips[idx]
                    btn.toolTip = Self.swatchTooltips[idx]
                }
                btn.tag = idx
                btn.target = self
                btn.action = #selector(handleSwatchClick(_:))
                host.addSubview(btn)
                x += 23
            }

            x += 2
            let pickerBtn = makeIconButton(
                symbol: "paintpalette",
                tooltip: "调色板与透明度…",
                frame: CGRect(x: x, y: (secondaryHeight - 26) * 0.5, width: 26, height: 26),
                target: self,
                action: #selector(handleColorPanelClick(_:))
            )
            host.addSubview(pickerBtn)
            x += 28
        }

        func addStrokeDots(currentWidth: Double, presets: [Double] = [2.0, 4.0, 7.0], dotDiameters: [CGFloat] = [4.5, 7.5, 11.0]) {
            strokePresetsInFlight = presets
            let closestIdx = presets.enumerated().min(by: { abs($0.element - currentWidth) < abs($1.element - currentWidth) })?.offset ?? 1
            let labels = ["细", "中", "粗"]
            for i in presets.indices {
                let btn = StrokeWidthDotButton(frame: CGRect(
                    x: x,
                    y: (secondaryHeight - 24) * 0.5,
                    width: 24,
                    height: 24
                ))
                btn.dotDiameter = dotDiameters.indices.contains(i) ? dotDiameters[i] : 6.0
                btn.strokeWidthPt = presets[i]
                btn.isActivePreset = (i == closestIdx)
                let labelName = labels.indices.contains(i) ? labels[i] : "粗细"
                btn.presetAccessibilityLabel = "线条粗细：\(labelName) \(Int(presets[i]))pt"
                btn.toolTip = "\(labelName) (\(Int(presets[i]))pt) · 按 [ / ] 微调"
                btn.tag = i
                btn.target = self
                btn.action = #selector(handleStrokeDotClick(_:))
                host.addSubview(btn)
                x += 25
            }
            x += 2
        }

        func addSep() {
            x += 2
            host.addSubview(makeDivider(x: x, height: secondaryHeight))
            x += 9
        }

        func addSegment(items: [String], selected: Int, width: CGFloat, tooltip: String? = nil, action: Selector) {
            let seg = ToolbarPillSegmentedControl(
                items: items,
                selected: selected,
                frame: CGRect(x: x, y: (secondaryHeight - 24) * 0.5, width: width, height: 24),
                target: self,
                action: action
            )
            seg.toolTip = tooltip ?? items.joined(separator: " / ")
            host.addSubview(seg)
            x += width + 6
        }

        func addToggle(title: String, tooltip: String? = nil, isOn: Bool, width: CGFloat, action: Selector) {
            let btn = ToolbarPillButton(
                title: title,
                isToggle: true,
                isOn: isOn,
                frame: CGRect(x: x, y: (secondaryHeight - 24) * 0.5, width: width, height: 24),
                target: self,
                action: action
            )
            btn.toolTip = tooltip ?? title
            host.addSubview(btn)
            x += width + 5
        }

        func addActionPill(title: String, tooltip: String? = nil, enabled: Bool = true, width: CGFloat, action: Selector) {
            let btn = ToolbarPillButton(
                title: title,
                isToggle: false,
                frame: CGRect(x: x, y: (secondaryHeight - 24) * 0.5, width: width, height: 24),
                target: self,
                action: action
            )
            btn.isEnabled = enabled
            btn.toolTip = tooltip ?? title
            host.addSubview(btn)
            x += width + 5
        }

        func addSlider(label: String, value: Double, min: Double, max: Double, width: CGFloat = 72, action: Selector) {
            let lbl = NSTextField(labelWithString: label)
            lbl.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            lbl.textColor = .secondaryLabelColor
            lbl.setAccessibilityElement(false)
            lbl.sizeToFit()
            lbl.frame.origin = CGPoint(x: x, y: round((secondaryHeight - lbl.frame.height) * 0.5))
            host.addSubview(lbl)
            x += lbl.frame.width + 4

            let slider = ToolbarContinuousSlider(value: value, minValue: min, maxValue: max, target: self, action: action)
            slider.parameterTitle = label
            slider.valueFormatter = { val in
                if label == "浓度" || label == "透明" {
                    return "\(Int((val * 100.0).rounded()))%"
                } else if label == "角度" {
                    return "\(Int(val.rounded()))°"
                } else if label == "字号" || label == "大小" {
                    return "\(Int(val.rounded()))pt"
                }
                return "\(Int(val.rounded()))"
            }
            slider.controlSize = .small
            slider.isContinuous = true
            let sliderH = Swift.max(18.0, ceil(slider.fittingSize.height))
            slider.frame = CGRect(x: x, y: round((secondaryHeight - sliderH) * 0.5), width: width, height: sliderH)
            host.addSubview(slider)
            x += width + 6
        }

        // Determine effective controls
        switch tool {
        case .select:
            guard let sel = selectedItem else {
                // Keep screenshot unobstructed in idle .select mode (CleanShot X / PixPin style)
                secondaryCapsule.isHidden = true
                secondaryCapsule.frame = .zero
                return
            }
            addColors()
            addSep()
            switch sel.payload {
            case let .shape(kind, _, _, lw, isFilled, isRounded):
                addStrokeDots(currentWidth: lw)
                addToggle(title: "填充", isOn: isFilled, width: 42, action: #selector(handleToggleFilled(_:)))
                if kind == .rectangle {
                    addToggle(title: "圆角", isOn: isRounded, width: 42, action: #selector(handleToggleRounded(_:)))
                }
            case let .arrow(_, _, _, lw, _), let .polyline(_, _, lw, _):
                addStrokeDots(currentWidth: lw)
            case let .stroke(_, isMarker, _, lw):
                if isMarker {
                    addStrokeDots(currentWidth: lw, presets: [10.0, 18.0, 26.0], dotDiameters: [5.5, 8.5, 12.0])
                } else {
                    addStrokeDots(currentWidth: lw)
                }
            case let .spotlight(_, _, _, opacity, isRounded):
                addToggle(title: "圆角", isOn: isRounded, width: 42, action: #selector(handleToggleRounded(_:)))
                addSlider(label: "浓度", value: opacity, min: 0.15, max: 0.85, width: 72, action: #selector(handleSpotlightOpacitySlider(_:)))
            case let .text(_, _, fs, isBold, _, hasPill):
                addSlider(label: "字号", value: fs, min: 10, max: 64, width: 68, action: #selector(handleFontSizeSlider(_:)))
                addToggle(title: "B", tooltip: "粗体", isOn: isBold, width: 28, action: #selector(handleToggleBold(_:)))
                addToggle(title: "底色", tooltip: "文字背景衬底", isOn: hasPill, width: 42, action: #selector(handleToggleTextPill(_:)))
            case let .mosaicRect(_, mode, strength, _):
                addSegment(items: ["像素", "模糊"], selected: mode == .pixelate ? 0 : 1, width: 88, action: #selector(handleMosaicModeChange(_:)))
                addSlider(label: "强度", value: strength, min: 4, max: 40, width: 68, action: #selector(handleMosaicStrengthSlider(_:)))
            case let .mosaicBrush(_, mode, strength, _):
                addSegment(items: ["像素", "模糊"], selected: mode == .pixelate ? 0 : 1, width: 88, action: #selector(handleMosaicModeChange(_:)))
                addSlider(label: "强度", value: strength, min: 4, max: 40, width: 68, action: #selector(handleMosaicStrengthSlider(_:)))
            case let .magnifier(_, _, _, _, zoom, shape, _, _):
                addSegment(items: ["圆", "方"], selected: shape == .circle ? 0 : 1, width: 66, action: #selector(handleMagnifierShapeChange(_:)))
                let zIdx = zoom >= 3.5 ? 2 : (zoom >= 2.75 ? 1 : 0)
                addSegment(items: ["2x", "3x", "4x"], selected: zIdx, width: 96, action: #selector(handleMagnifierZoomChange(_:)))
            case let .serial(_, _, radius, _, isFilled):
                addToggle(title: "实心", isOn: isFilled, width: 42, action: #selector(handleToggleSerialFilled(_:)))
                addSlider(label: "大小", value: radius, min: 9, max: 32, width: 64, action: #selector(handleSerialSizeSlider(_:)))
            }
            addSep()
            let dupBtn = makeIconButton(
                symbol: "plus.square.on.square",
                tooltip: "复制标注项 (⌘D / ⌥拖拽)",
                frame: CGRect(x: x, y: (secondaryHeight - 26) * 0.5, width: 26, height: 26),
                target: self,
                action: #selector(handleDuplicateSelected)
            )
            host.addSubview(dupBtn)
            x += 28

            let delBtn = makeIconButton(
                symbol: "trash",
                tooltip: "删除选中项 (⌫)",
                frame: CGRect(x: x, y: (secondaryHeight - 26) * 0.5, width: 26, height: 26),
                target: self,
                action: #selector(handleDeleteSelected)
            )
            delBtn.customTint = .systemRed
            host.addSubview(delBtn)
            x += 26

        case .rectangle, .ellipse:
            addSegment(items: ["矩形", "椭圆"], selected: tool == .rectangle ? 0 : 1, width: 90, tooltip: "矩形 (R) / 椭圆 (O)", action: #selector(handleShapeSubtool(_:)))
            addSep()
            addColors()
            addSep()
            addStrokeDots(currentWidth: style.lineWidth)
            addToggle(title: "填充", isOn: style.isFilled, width: 42, action: #selector(handleToggleFilled(_:)))
            if tool == .rectangle {
                addToggle(title: "圆角", isOn: style.isRounded, width: 42, action: #selector(handleToggleRounded(_:)))
            }

        case .spotlight:
            addSegment(items: ["聚光灯", "高亮框"], selected: style.spotlightMode == .cutoutDim ? 0 : 1, width: 108, tooltip: "聚光灯遮罩 / 高亮框 (S)", action: #selector(handleSpotlightModeChange(_:)))
            addSep()
            addColors()
            addSep()
            addToggle(title: "圆角", isOn: style.isRounded, width: 42, action: #selector(handleToggleRounded(_:)))
            addSlider(label: "浓度", value: style.spotlightOpacity, min: 0.15, max: 0.85, width: 72, action: #selector(handleSpotlightOpacitySlider(_:)))

        case .arrow, .polyline:
            let arrowIdx: Int
            if tool == .polyline {
                arrowIdx = 2
            } else {
                arrowIdx = style.arrowHasHead ? 0 : 1
            }
            addSegment(items: ["箭头", "直线", "折线"], selected: arrowIdx, width: 126, tooltip: "箭头 (A) / 直线 (L) / 折线 (⇧L)", action: #selector(handleArrowSubtool(_:)))
            addSep()
            addColors()
            addSep()
            addStrokeDots(currentWidth: style.lineWidth, presets: [2.5, 4.0, 6.5], dotDiameters: [4.5, 7.5, 11.0])
            if tool == .polyline {
                addToggle(title: "箭头", isOn: style.polylineHasHead, width: 42, action: #selector(handleTogglePolylineHead(_:)))
                if delegate.isDrawingPolyline {
                    addActionPill(title: "完成", tooltip: "结束绘制折线 (↵)", width: 44, action: #selector(handleFinishPolyline))
                }
            }

        case .pencil, .marker:
            addSegment(items: ["画笔", "荧光笔"], selected: tool == .pencil ? 0 : 1, width: 102, tooltip: "画笔 (B) / 荧光笔 (H)", action: #selector(handleBrushSubtool(_:)))
            addSep()
            addColors()
            addSep()
            if tool == .marker {
                addStrokeDots(currentWidth: style.lineWidth, presets: [10.0, 18.0, 26.0], dotDiameters: [5.5, 8.5, 12.0])
            } else {
                addStrokeDots(currentWidth: style.lineWidth)
            }

        case .magnifier:
            addSegment(items: ["圆形", "方形"], selected: style.magnifierShape == .circle ? 0 : 1, width: 88, tooltip: "放大镜形状 (M)", action: #selector(handleMagnifierShapeChange(_:)))
            addSep()
            let zIdx = style.magnifierZoom >= 3.5 ? 2 : (style.magnifierZoom >= 2.75 ? 1 : 0)
            addSegment(items: ["2x", "3x", "4x"], selected: zIdx, width: 100, action: #selector(handleMagnifierZoomChange(_:)))
            addSep()
            addColors()

        case .text:
            addSegment(items: ["文字", "水印"], selected: 0, width: 88, tooltip: "文字 (T) / 水印 (W)", action: #selector(handleTextSubtool(_:)))
            addSep()
            addColors()
            addSep()
            addSlider(label: "字号", value: style.fontSize, min: 10, max: 64, width: 66, action: #selector(handleFontSizeSlider(_:)))
            addToggle(title: "B", tooltip: "粗体", isOn: style.isBold, width: 28, action: #selector(handleToggleBold(_:)))
            addToggle(title: "底色", tooltip: "文字背景衬底（⌘回车或回车完成 · ⇧回车换行）", isOn: style.textPillBackground, width: 42, action: #selector(handleToggleTextPill(_:)))

        case .watermark:
            addSegment(items: ["文字", "水印"], selected: 1, width: 88, tooltip: "文字 (T) / 水印 (W)", action: #selector(handleTextSubtool(_:)))
            addSep()
            let isOn = delegate.document.watermark?.isEnabled ?? false
            addToggle(title: isOn ? "已开" : "开启", isOn: isOn, width: 46, action: #selector(handleWatermarkToggle(_:)))

            let wmText = delegate.document.watermark?.text ?? style.watermarkText
            let tfBox = WatermarkInputContainerView(
                frame: CGRect(x: x, y: (secondaryHeight - 24) * 0.5, width: 92, height: 24),
                text: wmText,
                delegate: self
            )
            host.addSubview(tfBox)
            watermarkTextField = tfBox.textField
            x += 98

            addSlider(label: "透明", value: delegate.document.watermark?.opacity ?? style.watermarkOpacity, min: 0.08, max: 0.75, width: 52, action: #selector(handleWatermarkOpacity(_:)))
            addSlider(label: "字号", value: delegate.document.watermark?.fontSize ?? style.watermarkFontSize, min: 12, max: 52, width: 50, action: #selector(handleWatermarkFontSize(_:)))
            addSlider(label: "角度", value: delegate.document.watermark?.rotationDegrees ?? style.watermarkRotation, min: -60, max: 60, width: 50, action: #selector(handleWatermarkRotation(_:)))

        case .serial:
            addColors()
            addSep()
            addToggle(title: "实心", isOn: style.serialFilled, width: 42, action: #selector(handleToggleSerialFilled(_:)))
            addSlider(label: "大小", value: style.serialRadius, min: 9, max: 32, width: 62, action: #selector(handleSerialSizeSlider(_:)))
            addSep()
            addActionPill(title: "−", tooltip: "减小下一序号", width: 24, action: #selector(handleSerialDec))
            let numLbl = NSTextField(labelWithString: "#\(delegate.document.serialNextNumber)")
            numLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
            numLbl.setAccessibilityLabel("下一序号 #\(delegate.document.serialNextNumber)")
            numLbl.sizeToFit()
            numLbl.frame.origin = CGPoint(x: x, y: round((secondaryHeight - numLbl.frame.height) * 0.5))
            host.addSubview(numLbl)
            x += numLbl.frame.width + 5
            addActionPill(title: "+", tooltip: "增大下一序号", width: 24, action: #selector(handleSerialInc))

        case .mosaicRect, .mosaicBrush, .autoMosaic:
            let subIdx: Int = (tool == .mosaicBrush) ? 1 : ((tool == .autoMosaic) ? 2 : 0)
            addSegment(items: ["框选", "涂抹", "智能文字"], selected: subIdx, width: 162, tooltip: "马赛克框选 (X) / 涂抹 / 智能文字打码", action: #selector(handleMosaicSubtool(_:)))
            addSep()
            addSegment(items: ["像素", "模糊"], selected: style.mosaicMode == .pixelate ? 0 : 1, width: 88, tooltip: "打码样式：像素化 / 高斯模糊", action: #selector(handleMosaicModeChange(_:)))
            addSlider(label: "强度", value: style.mosaicStrength, min: 4, max: 40, width: 62, action: #selector(handleMosaicStrengthSlider(_:)))
            if tool == .mosaicBrush {
                addStrokeDots(currentWidth: style.mosaicBrushWidth, presets: [14.0, 24.0, 38.0], dotDiameters: [5.5, 8.5, 12.0])
            } else if tool == .autoMosaic {
                addSep()
                let statusLbl = NSTextField(labelWithString: delegate.autoMosaicStatusText)
                statusLbl.font = NSFont.systemFont(ofSize: 11, weight: .medium)
                statusLbl.textColor = .secondaryLabelColor
                statusLbl.setAccessibilityLabel("文字识别状态：\(delegate.autoMosaicStatusText)")
                statusLbl.sizeToFit()
                statusLbl.frame.origin = CGPoint(x: x, y: round((secondaryHeight - statusLbl.frame.height) * 0.5))
                host.addSubview(statusLbl)
                x += statusLbl.frame.width + 6

                addActionPill(
                    title: "全部打码",
                    tooltip: "一键打码所有检测到的文字",
                    enabled: delegate.autoMosaicBoxCount > 0,
                    width: 72,
                    action: #selector(handleAutoMosaicAll)
                )
            }

        case .eraser:
            let hint = NSTextField(labelWithString: "点击或划过标注即可擦除 · ⌘Z 撤销")
            hint.font = NSFont.systemFont(ofSize: 11.5)
            hint.textColor = .secondaryLabelColor
            hint.setAccessibilityLabel("橡皮擦提示：点击或划过标注即可擦除，⌘Z 撤销")
            hint.sizeToFit()
            hint.frame.origin = CGPoint(x: x + 3, y: round((secondaryHeight - hint.frame.height) * 0.5))
            host.addSubview(hint)
            x += hint.frame.width + 12
        }

        secondaryCapsule.isHidden = false
        secondaryCapsule.frame = CGRect(x: 0, y: 0, width: x + 7, height: secondaryHeight)
    }

    // MARK: - UI Factory

    private func makeIconButton(
        symbol: String,
        tooltip: String,
        frame: CGRect,
        target: AnyObject,
        action: Selector
    ) -> ToolbarIconButton {
        let btn = ToolbarIconButton(frame: frame)
        btn.isBordered = false
        btn.title = ""
        btn.toolTip = tooltip
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 14.0, weight: .medium))
        btn.imagePosition = .imageOnly
        btn.target = target
        btn.action = action
        btn.updateAppearance()
        return btn
    }

    private func stylePrimaryButton(_ btn: ToolbarIconButton, selected: Bool) {
        btn.isSelectedTool = selected
    }

    private func makeDivider(x: CGFloat, height: CGFloat) -> NSView {
        ToolbarHairlineDividerView(frame: CGRect(x: x, y: 9, width: 0.75, height: height - 18))
    }

    // MARK: - Actions

    @objc private func handlePrimaryToolClick(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue,
              let group = PrimaryGroup(rawValue: raw),
              let delegate else { return }
        delegate.toolbarDidSelectTool(group.defaultTool(current: delegate.activeTool))
    }

    @objc private func handleUndo() { delegate?.toolbarDidClickUndo() }
    @objc private func handleRedo() { delegate?.toolbarDidClickRedo() }
    @objc private func handleOCR() {
        delegate?.toolbarWillInvokeTerminalOrModalAction()
        delegate?.callbacks.onTriggerOCR?()
    }
    @objc private func handleLongShot() {
        delegate?.toolbarWillInvokeTerminalOrModalAction()
        delegate?.callbacks.onTriggerLongShot?()
    }
    @objc private func handleSave() {
        delegate?.toolbarWillInvokeTerminalOrModalAction()
        delegate?.callbacks.onSaveToFile?()
    }
    @objc private func handlePin() {
        delegate?.toolbarWillInvokeTerminalOrModalAction()
        delegate?.callbacks.onPinToScreen?()
    }
    @objc private func handleCancel() {
        delegate?.toolbarWillInvokeTerminalOrModalAction()
        delegate?.callbacks.onCancel?()
    }
    @objc private func handleFinishCopy() {
        delegate?.toolbarWillInvokeTerminalOrModalAction()
        delegate?.callbacks.onFinishCopy?()
    }
    @objc private func handleFinishPolyline() { delegate?.toolbarDidClickFinishPolyline() }
    @objc private func handleAutoMosaicAll() { delegate?.toolbarDidClickAutoMosaicAll() }
    @objc private func handleDeleteSelected() { delegate?.toolbarDidClickDeleteSelected() }
    @objc private func handleDuplicateSelected() { delegate?.toolbarDidClickDuplicateSelected() }
    @objc private func handleSerialDec() { delegate?.toolbarDidAdjustSerialNextNumber(delta: -1) }
    @objc private func handleSerialInc() { delegate?.toolbarDidAdjustSerialNextNumber(delta: 1) }

    @objc private func handleSwatchClick(_ sender: NSButton) {
        guard AnnotationColor.palette.indices.contains(sender.tag) else { return }
        let color = AnnotationColor.palette[sender.tag]
        delegate?.toolbarDidUpdateStyle { $0.color = color }
    }

    @objc private func handleStrokeDotClick(_ sender: NSButton) {
        guard strokePresetsInFlight.indices.contains(sender.tag), let delegate else { return }
        let chosen = strokePresetsInFlight[sender.tag]
        if delegate.activeTool == .mosaicBrush {
            delegate.toolbarDidUpdateStyle { $0.mosaicBrushWidth = chosen }
        } else {
            delegate.toolbarDidUpdateStyle { $0.lineWidth = chosen }
        }
    }

    @objc private func handleColorPanelClick(_ sender: NSButton) {
        delegate?.toolbarDidRequestColorPanel(from: sender)
    }

    @objc private func handleShapeSubtool(_ sender: ToolbarPillSegmentedControl) {
        delegate?.toolbarDidSelectTool(sender.selectedSegment == 1 ? .ellipse : .rectangle)
    }

    @objc private func handleArrowSubtool(_ sender: ToolbarPillSegmentedControl) {
        switch sender.selectedSegment {
        case 1:
            delegate?.toolbarDidUpdateStyle { $0.arrowHasHead = false }
            delegate?.toolbarDidSelectTool(.arrow)
        case 2:
            delegate?.toolbarDidSelectTool(.polyline)
        default:
            delegate?.toolbarDidUpdateStyle { $0.arrowHasHead = true }
            delegate?.toolbarDidSelectTool(.arrow)
        }
    }

    @objc private func handleBrushSubtool(_ sender: ToolbarPillSegmentedControl) {
        delegate?.toolbarDidSelectTool(sender.selectedSegment == 1 ? .marker : .pencil)
    }

    @objc private func handleTextSubtool(_ sender: ToolbarPillSegmentedControl) {
        delegate?.toolbarDidSelectTool(sender.selectedSegment == 1 ? .watermark : .text)
    }

    @objc private func handleMosaicSubtool(_ sender: ToolbarPillSegmentedControl) {
        switch sender.selectedSegment {
        case 1: delegate?.toolbarDidSelectTool(.mosaicBrush)
        case 2: delegate?.toolbarDidSelectTool(.autoMosaic)
        default: delegate?.toolbarDidSelectTool(.mosaicRect)
        }
    }

    @objc private func handleToggleFilled(_ sender: NSButton) {
        let on = sender.state == .on
        delegate?.toolbarDidUpdateStyle { $0.isFilled = on }
    }

    @objc private func handleToggleRounded(_ sender: NSButton) {
        let on = sender.state == .on
        delegate?.toolbarDidUpdateStyle { $0.isRounded = on }
    }

    @objc private func handleTogglePolylineHead(_ sender: NSButton) {
        let on = sender.state == .on
        delegate?.toolbarDidUpdateStyle { $0.polylineHasHead = on }
    }

    @objc private func handleToggleBold(_ sender: NSButton) {
        let on = sender.state == .on
        delegate?.toolbarDidUpdateStyle { $0.isBold = on }
    }

    @objc private func handleToggleTextPill(_ sender: NSButton) {
        let on = sender.state == .on
        delegate?.toolbarDidUpdateStyle { $0.textPillBackground = on }
    }

    @objc private func handleToggleSerialFilled(_ sender: NSButton) {
        let on = sender.state == .on
        delegate?.toolbarDidUpdateStyle { $0.serialFilled = on }
    }

    @objc private func handleFontSizeSlider(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.fontSize = val }
    }

    @objc private func handleSpotlightModeChange(_ sender: ToolbarPillSegmentedControl) {
        let mode: SpotlightMode = (sender.selectedSegment == 1) ? .highlightFill : .cutoutDim
        delegate?.toolbarDidUpdateStyle {
            $0.spotlightMode = mode
            if mode == .highlightFill && $0.color == .black {
                $0.color = .yellow
                $0.spotlightOpacity = 0.32
            } else if mode == .cutoutDim && $0.color == .yellow {
                $0.color = .black
                $0.spotlightOpacity = 0.52
            }
        }
    }

    @objc private func handleSpotlightOpacitySlider(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.spotlightOpacity = val }
    }

    @objc private func handleMosaicModeChange(_ sender: ToolbarPillSegmentedControl) {
        let mode: MosaicMode = (sender.selectedSegment == 1) ? .blur : .pixelate
        delegate?.toolbarDidUpdateStyle { $0.mosaicMode = mode }
    }

    @objc private func handleMosaicStrengthSlider(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.mosaicStrength = val }
    }

    @objc private func handleMagnifierShapeChange(_ sender: ToolbarPillSegmentedControl) {
        let shape: MagnifierShape = (sender.selectedSegment == 1) ? .rectangle : .circle
        delegate?.toolbarDidUpdateStyle { $0.magnifierShape = shape }
    }

    @objc private func handleMagnifierZoomChange(_ sender: ToolbarPillSegmentedControl) {
        let zoom: Double = sender.selectedSegment == 2 ? 4.0 : (sender.selectedSegment == 1 ? 3.0 : 2.0)
        delegate?.toolbarDidUpdateStyle { $0.magnifierZoom = zoom }
    }

    @objc private func handleSerialSizeSlider(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.serialRadius = val }
    }

    @objc private func handleWatermarkToggle(_ sender: NSButton) {
        delegate?.toolbarDidToggleWatermarkEnabled(sender.state == .on)
    }

    @objc private func handleWatermarkOpacity(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.watermarkOpacity = val }
    }

    @objc private func handleWatermarkFontSize(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.watermarkFontSize = val }
    }

    @objc private func handleWatermarkRotation(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.watermarkRotation = val }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField, tf === watermarkTextField else { return }
        delegate?.toolbarDidChangeWatermarkText(tf.stringValue)
    }
}
