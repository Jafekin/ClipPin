import AppKit
import CoreGraphics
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
    func toolbarDidAdjustSerialNextNumber(delta: Int)
    func toolbarDidToggleWatermarkEnabled(_ enabled: Bool)
    func toolbarDidChangeWatermarkText(_ text: String)
    func toolbarDidRequestColorPanel(from sender: NSButton)
    func toolbarDidChangeLayout()
}

private final class ToolbarCapsuleView: NSView {
    let effectView = NSVisualEffectView()
    private let veilLayer = CALayer()
    let contentView = NSView()

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.24
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -3)

        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 11
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 0.5
        addSubview(effectView)

        veilLayer.cornerRadius = 11
        veilLayer.cornerCurve = .continuous
        effectView.layer?.addSublayer(veilLayer)

        contentView.wantsLayer = true
        effectView.addSubview(contentView)

        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        effectView.frame = bounds
        contentView.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        veilLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            veilLayer.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.72).cgColor
            effectView.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
            layer?.shadowOpacity = 0.36
        } else {
            veilLayer.backgroundColor = NSColor.white.withAlphaComponent(0.84).cgColor
            effectView.layer?.borderColor = NSColor.black.withAlphaComponent(0.12).cgColor
            layer?.shadowOpacity = 0.18
        }
    }
}

private final class ToolbarIconButton: NSButton {
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    var isSelectedTool = false {
        didSet { updateAppearance() }
    }
    var customTint: NSColor? {
        didSet { updateAppearance() }
    }
    var isPrimaryAccentPill = false {
        didSet { updateAppearance() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 7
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
        if isPrimaryAccentPill {
            layer?.backgroundColor = NSColor.controlAccentColor
                .withAlphaComponent(isHovered ? 0.88 : 1.0).cgColor
            contentTintColor = .white
            return
        }
        if !isEnabled {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = .tertiaryLabelColor
            return
        }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isSelectedTool {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.28 : 0.16).cgColor
            contentTintColor = .controlAccentColor
        } else if isHovered {
            if customTint == .systemRed {
                layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.14).cgColor
                contentTintColor = .systemRed
            } else {
                layer?.backgroundColor = (
                    isDark ? NSColor.white.withAlphaComponent(0.11) : NSColor.black.withAlphaComponent(0.065)
                ).cgColor
                contentTintColor = customTint ?? .labelColor
            }
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = customTint ?? .labelColor
        }
    }
}

final class AnnotationToolbarView: NSView, NSTextFieldDelegate {
    weak var delegate: AnnotationToolbarDelegate?

    private let primaryCapsule = ToolbarCapsuleView()
    private let secondaryCapsule = ToolbarCapsuleView()
    private var primaryButtons: [String: ToolbarIconButton] = [:]
    private var undoButton: ToolbarIconButton?
    private var redoButton: ToolbarIconButton?
    private var watermarkTextField: NSTextField?

    private let primaryHeight: CGFloat = 40
    private let secondaryHeight: CGFloat = 36
    private let capsuleGap: CGFloat = 7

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

        var symbolName: String {
            switch self {
            case .select: return "cursorarrow"
            case .shape: return "square"
            case .spotlight: return "scope"
            case .arrow: return "arrow.up.right"
            case .brush: return "pencil"
            case .magnifier: return "plus.magnifyingglass"
            case .text: return "textformat"
            case .serial: return "1.circle"
            case .mosaic: return "square.grid.3x3"
            case .eraser: return "eraser"
            }
        }

        var tooltip: String {
            switch self {
            case .select: return "选择 / 移动 / 调整"
            case .shape: return "形状（矩形 / 椭圆）"
            case .spotlight: return "聚光灯 / 高亮"
            case .arrow: return "箭头 / 直线 / 折线"
            case .brush: return "画笔 / 荧光笔"
            case .magnifier: return "放大镜"
            case .text: return "文字 / 水印"
            case .serial: return "序号标记"
            case .mosaic: return "马赛克 / 模糊 / 智能文字打码"
            case .eraser: return "橡皮擦"
            }
        }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(primaryCapsule)
        addSubview(secondaryCapsule)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let w = max(primaryCapsule.frame.width, secondaryCapsule.isHidden ? 0 : secondaryCapsule.frame.width)
        let h = primaryHeight + (secondaryCapsule.isHidden ? 0 : capsuleGap + secondaryHeight)
        return NSSize(width: max(w, 200), height: h)
    }

    func rebuildAll() {
        rebuildPrimaryBar()
        rebuildSecondaryBar()
        relayoutCapsules()
    }

    func updateState() {
        guard let delegate else { return }
        let active = delegate.activeTool

        for group in PrimaryGroup.allCases {
            guard let btn = primaryButtons[group.rawValue] else { continue }
            let isSelected = group.contains(active)
            stylePrimaryButton(btn, selected: isSelected)
        }

        undoButton?.isEnabled = delegate.canUndo
        undoButton?.updateAppearance()
        redoButton?.isEnabled = delegate.canRedo
        redoButton?.updateAppearance()
        rebuildSecondaryBar()
        relayoutCapsules()
    }

    private func relayoutCapsules() {
        let totalW = max(primaryCapsule.frame.width, secondaryCapsule.isHidden ? 0 : secondaryCapsule.frame.width)
        primaryCapsule.frame.origin = CGPoint(x: round((totalW - primaryCapsule.frame.width) * 0.5), y: 0)
        if !secondaryCapsule.isHidden {
            secondaryCapsule.frame.origin = CGPoint(
                x: round((totalW - secondaryCapsule.frame.width) * 0.5),
                y: primaryHeight + capsuleGap
            )
        }
        let totalH = primaryHeight + (secondaryCapsule.isHidden ? 0 : capsuleGap + secondaryHeight)
        setFrameSize(NSSize(width: totalW, height: totalH))
        invalidateIntrinsicContentSize()
        delegate?.toolbarDidChangeLayout()
    }

    // MARK: - Primary Bar

    private func rebuildPrimaryBar() {
        let host = primaryCapsule.contentView
        host.subviews.forEach { $0.removeFromSuperview() }
        primaryButtons.removeAll()
        guard let delegate else { return }

        var x: CGFloat = 7
        let btnSize: CGFloat = 30
        let midY = (primaryHeight - btnSize) * 0.5

        for group in PrimaryGroup.allCases {
            let btn = makeIconButton(
                symbol: group.symbolName,
                tooltip: group.tooltip,
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handlePrimaryToolClick(_:))
            )
            btn.identifier = NSUserInterfaceItemIdentifier(group.rawValue)
            stylePrimaryButton(btn, selected: group.contains(delegate.activeTool))
            host.addSubview(btn)
            primaryButtons[group.rawValue] = btn
            x += 31
        }

        x += 4
        host.addSubview(makeDivider(x: x, height: primaryHeight))
        x += 9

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
        x += 31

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
        x += 31

        x += 4
        host.addSubview(makeDivider(x: x, height: primaryHeight))
        x += 9

        if delegate.showCaptureActions {
            let ocrBtn = makeIconButton(
                symbol: "text.viewfinder",
                tooltip: "文字识别 OCR",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleOCR)
            )
            host.addSubview(ocrBtn)
            x += 31

            if delegate.callbacks.onTriggerLongShot != nil {
                let lsBtn = makeIconButton(
                    symbol: "arrow.up.and.down.text.horizontal",
                    tooltip: "滚动长截图",
                    frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                    target: self,
                    action: #selector(handleLongShot)
                )
                host.addSubview(lsBtn)
                x += 31
            }

            let saveBtn = makeIconButton(
                symbol: "square.and.arrow.down",
                tooltip: "保存为 PNG (⌘S)",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleSave)
            )
            host.addSubview(saveBtn)
            x += 31

            let pinBtn = makeIconButton(
                symbol: "pin",
                tooltip: "贴到桌面 (⌘T)",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handlePin)
            )
            host.addSubview(pinBtn)
            x += 31

            let cancelBtn = makeIconButton(
                symbol: "xmark",
                tooltip: "取消 (ESC)",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleCancel)
            )
            cancelBtn.customTint = .systemRed
            host.addSubview(cancelBtn)
            x += 32

            let doneBtn = makeIconButton(
                symbol: "checkmark",
                tooltip: "完成并复制 (⌘C / ↵)",
                frame: CGRect(x: x, y: midY, width: 34, height: btnSize),
                target: self,
                action: #selector(handleFinishCopy)
            )
            doneBtn.isPrimaryAccentPill = true
            host.addSubview(doneBtn)
            x += 36
        } else {
            let ocrBtn = makeIconButton(
                symbol: "text.viewfinder",
                tooltip: "文字识别 OCR",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleOCR)
            )
            host.addSubview(ocrBtn)
            x += 31

            let saveBtn = makeIconButton(
                symbol: "square.and.arrow.down",
                tooltip: "保存为 PNG",
                frame: CGRect(x: x, y: midY, width: btnSize, height: btnSize),
                target: self,
                action: #selector(handleSave)
            )
            host.addSubview(saveBtn)
            x += 32

            let doneBtn = makeIconButton(
                symbol: "checkmark",
                tooltip: "完成编辑",
                frame: CGRect(x: x, y: midY, width: 34, height: btnSize),
                target: self,
                action: #selector(handleFinishCopy)
            )
            doneBtn.isPrimaryAccentPill = true
            host.addSubview(doneBtn)
            x += 36
        }

        primaryCapsule.frame = CGRect(x: 0, y: 0, width: x + 6, height: primaryHeight)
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
        var x: CGFloat = 10

        func addColors() {
            let activeColor = style.color
            for (idx, swatch) in AnnotationColor.palette.enumerated() {
                let swatchSize: CGFloat = 17
                let btn = NSButton(frame: CGRect(x: x, y: (secondaryHeight - swatchSize) * 0.5, width: swatchSize, height: swatchSize))
                btn.isBordered = false
                btn.title = ""
                btn.wantsLayer = true
                btn.layer?.cornerRadius = swatchSize / 2
                btn.layer?.backgroundColor = swatch.cgColor
                let isMatch = abs(activeColor.red - swatch.red) < 0.04 &&
                    abs(activeColor.green - swatch.green) < 0.04 &&
                    abs(activeColor.blue - swatch.blue) < 0.04
                if isMatch {
                    btn.layer?.borderWidth = 2.2
                    btn.layer?.borderColor = NSColor.white.cgColor
                    btn.layer?.shadowColor = NSColor.black.cgColor
                    btn.layer?.shadowOpacity = 0.35
                    btn.layer?.shadowRadius = 2.5
                    btn.layer?.shadowOffset = .zero
                } else {
                    btn.layer?.borderWidth = 0.75
                    btn.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.22).cgColor
                }
                btn.tag = idx
                btn.target = self
                btn.action = #selector(handleSwatchClick(_:))
                host.addSubview(btn)
                x += 22
            }

            let pickerBtn = makeIconButton(
                symbol: "paintpalette",
                tooltip: "自定义颜色",
                frame: CGRect(x: x, y: (secondaryHeight - 24) * 0.5, width: 24, height: 24),
                target: self,
                action: #selector(handleColorPanelClick(_:))
            )
            host.addSubview(pickerBtn)
            x += 28
        }

        func addSep() {
            host.addSubview(makeDivider(x: x, height: secondaryHeight))
            x += 8
        }

        func addSegment(items: [String], selected: Int, width: CGFloat, action: Selector) {
            let seg = NSSegmentedControl(labels: items, trackingMode: .selectOne, target: self, action: action)
            seg.segmentStyle = .rounded
            seg.controlSize = .small
            seg.selectedSegment = selected
            seg.frame = CGRect(x: x, y: (secondaryHeight - 22) * 0.5, width: width, height: 22)
            host.addSubview(seg)
            x += width + 6
        }

        func addToggle(title: String, isOn: Bool, width: CGFloat, action: Selector) {
            let btn = NSButton(frame: CGRect(x: x, y: (secondaryHeight - 22) * 0.5, width: width, height: 22))
            btn.bezelStyle = .rounded
            btn.controlSize = .small
            btn.setButtonType(.pushOnPushOff)
            btn.title = title
            btn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            btn.state = isOn ? .on : .off
            btn.target = self
            btn.action = action
            host.addSubview(btn)
            x += width + 5
        }

        func addSlider(label: String, value: Double, min: Double, max: Double, width: CGFloat = 78, action: Selector) {
            let lbl = NSTextField(labelWithString: label)
            lbl.font = NSFont.systemFont(ofSize: 11)
            lbl.textColor = .secondaryLabelColor
            lbl.sizeToFit()
            lbl.frame.origin = CGPoint(x: x, y: (secondaryHeight - lbl.frame.height) * 0.5)
            host.addSubview(lbl)
            x += lbl.frame.width + 4

            let slider = NSSlider(value: value, minValue: min, maxValue: max, target: self, action: action)
            slider.controlSize = .small
            slider.isContinuous = true
            slider.frame = CGRect(x: x, y: (secondaryHeight - 16) * 0.5, width: width, height: 16)
            host.addSubview(slider)
            x += width + 6
        }

        // Determine effective controls
        switch tool {
        case .select:
            guard let sel = selectedItem else {
                let hint = NSTextField(labelWithString: "点击选中标注可拖动或调整，Delete 删除，双击文字重编辑")
                hint.font = NSFont.systemFont(ofSize: 11.5)
                hint.textColor = .secondaryLabelColor
                hint.sizeToFit()
                hint.frame.origin = CGPoint(x: x, y: (secondaryHeight - hint.frame.height) * 0.5)
                host.addSubview(hint)
                x += hint.frame.width + 10
                secondaryCapsule.isHidden = false
                secondaryCapsule.frame = CGRect(x: 0, y: 0, width: x, height: secondaryHeight)
                return
            }
            addColors()
            addSep()
            switch sel.payload {
            case let .shape(_, _, _, lw, isFilled, isRounded):
                addToggle(title: "填充", isOn: isFilled, width: 44, action: #selector(handleToggleFilled(_:)))
                addToggle(title: "圆角", isOn: isRounded, width: 44, action: #selector(handleToggleRounded(_:)))
                addSlider(label: "粗细", value: lw, min: 1, max: 16, width: 68, action: #selector(handleLineWidthSlider(_:)))
            case let .arrow(_, _, _, lw, _), let .polyline(_, _, lw, _), let .stroke(_, _, _, lw):
                addSlider(label: "粗细", value: lw, min: 1, max: 28, width: 78, action: #selector(handleLineWidthSlider(_:)))
            case let .spotlight(_, _, _, opacity, isRounded):
                addToggle(title: "圆角", isOn: isRounded, width: 44, action: #selector(handleToggleRounded(_:)))
                addSlider(label: "浓度", value: opacity, min: 0.15, max: 0.85, width: 78, action: #selector(handleSpotlightOpacitySlider(_:)))
            case let .text(_, _, fs, isBold, _, hasPill):
                addSlider(label: "字号", value: fs, min: 10, max: 64, width: 72, action: #selector(handleFontSizeSlider(_:)))
                addToggle(title: "B", isOn: isBold, width: 28, action: #selector(handleToggleBold(_:)))
                addToggle(title: "底色", isOn: hasPill, width: 44, action: #selector(handleToggleTextPill(_:)))
            case let .mosaicRect(_, mode, strength, _):
                addSegment(items: ["像素", "模糊"], selected: mode == .pixelate ? 0 : 1, width: 92, action: #selector(handleMosaicModeChange(_:)))
                addSlider(label: "强度", value: strength, min: 4, max: 40, width: 74, action: #selector(handleMosaicStrengthSlider(_:)))
            case let .mosaicBrush(_, mode, strength, _):
                addSegment(items: ["像素", "模糊"], selected: mode == .pixelate ? 0 : 1, width: 92, action: #selector(handleMosaicModeChange(_:)))
                addSlider(label: "强度", value: strength, min: 4, max: 40, width: 74, action: #selector(handleMosaicStrengthSlider(_:)))
            case let .magnifier(_, _, _, _, zoom, shape, _, _):
                addSegment(items: ["圆", "方"], selected: shape == .circle ? 0 : 1, width: 64, action: #selector(handleMagnifierShapeChange(_:)))
                let zIdx = zoom >= 3.5 ? 2 : (zoom >= 2.75 ? 1 : 0)
                addSegment(items: ["2x", "3x", "4x"], selected: zIdx, width: 96, action: #selector(handleMagnifierZoomChange(_:)))
            case let .serial(_, _, radius, _, isFilled):
                addToggle(title: "实心", isOn: isFilled, width: 44, action: #selector(handleToggleSerialFilled(_:)))
                addSlider(label: "大小", value: radius, min: 9, max: 32, width: 68, action: #selector(handleSerialSizeSlider(_:)))
            }
            addSep()
            let delBtn = makeIconButton(
                symbol: "trash",
                tooltip: "删除选中项 (Delete)",
                frame: CGRect(x: x, y: (secondaryHeight - 24) * 0.5, width: 24, height: 24),
                target: self,
                action: #selector(handleDeleteSelected)
            )
            delBtn.customTint = .systemRed
            host.addSubview(delBtn)
            x += 28

        case .rectangle, .ellipse:
            addSegment(items: ["矩形", "椭圆"], selected: tool == .rectangle ? 0 : 1, width: 88, action: #selector(handleShapeSubtool(_:)))
            addSep()
            addColors()
            addSep()
            addToggle(title: "填充", isOn: style.isFilled, width: 42, action: #selector(handleToggleFilled(_:)))
            if tool == .rectangle {
                addToggle(title: "圆角", isOn: style.isRounded, width: 42, action: #selector(handleToggleRounded(_:)))
            }
            addSlider(label: "粗细", value: style.lineWidth, min: 1, max: 16, width: 70, action: #selector(handleLineWidthSlider(_:)))

        case .spotlight:
            addSegment(items: ["聚光灯", "高亮框"], selected: style.spotlightMode == .cutoutDim ? 0 : 1, width: 108, action: #selector(handleSpotlightModeChange(_:)))
            addSep()
            addColors()
            addSep()
            addToggle(title: "圆角", isOn: style.isRounded, width: 42, action: #selector(handleToggleRounded(_:)))
            addSlider(label: "浓度", value: style.spotlightOpacity, min: 0.15, max: 0.85, width: 76, action: #selector(handleSpotlightOpacitySlider(_:)))

        case .arrow, .polyline:
            let arrowIdx: Int
            if tool == .polyline {
                arrowIdx = 2
            } else {
                arrowIdx = style.arrowHasHead ? 0 : 1
            }
            addSegment(items: ["箭头", "直线", "折线"], selected: arrowIdx, width: 126, action: #selector(handleArrowSubtool(_:)))
            addSep()
            addColors()
            addSep()
            addSlider(label: "粗细", value: style.lineWidth, min: 1, max: 16, width: 72, action: #selector(handleLineWidthSlider(_:)))
            if tool == .polyline {
                addToggle(title: "箭头", isOn: style.polylineHasHead, width: 42, action: #selector(handleTogglePolylineHead(_:)))
                if delegate.isDrawingPolyline {
                    let finishBtn = NSButton(title: "完成", target: self, action: #selector(handleFinishPolyline))
                    finishBtn.bezelStyle = .rounded
                    finishBtn.controlSize = .small
                    finishBtn.frame = CGRect(x: x, y: (secondaryHeight - 22) * 0.5, width: 48, height: 22)
                    host.addSubview(finishBtn)
                    x += 52
                }
            }

        case .pencil, .marker:
            addSegment(items: ["画笔", "荧光笔"], selected: tool == .pencil ? 0 : 1, width: 102, action: #selector(handleBrushSubtool(_:)))
            addSep()
            addColors()
            addSep()
            addSlider(label: "粗细", value: style.lineWidth, min: 1, max: 32, width: 82, action: #selector(handleLineWidthSlider(_:)))

        case .magnifier:
            addSegment(items: ["圆形", "方形"], selected: style.magnifierShape == .circle ? 0 : 1, width: 88, action: #selector(handleMagnifierShapeChange(_:)))
            addSep()
            let zIdx = style.magnifierZoom >= 3.5 ? 2 : (style.magnifierZoom >= 2.75 ? 1 : 0)
            addSegment(items: ["2x", "3x", "4x"], selected: zIdx, width: 102, action: #selector(handleMagnifierZoomChange(_:)))
            addSep()
            addColors()

        case .text:
            addSegment(items: ["文字", "水印"], selected: 0, width: 88, action: #selector(handleTextSubtool(_:)))
            addSep()
            addColors()
            addSep()
            addSlider(label: "字号", value: style.fontSize, min: 10, max: 64, width: 72, action: #selector(handleFontSizeSlider(_:)))
            addToggle(title: "B", isOn: style.isBold, width: 28, action: #selector(handleToggleBold(_:)))
            addToggle(title: "底色", isOn: style.textPillBackground, width: 42, action: #selector(handleToggleTextPill(_:)))

        case .watermark:
            addSegment(items: ["文字", "水印"], selected: 1, width: 88, action: #selector(handleTextSubtool(_:)))
            addSep()
            let isOn = delegate.document.watermark?.isEnabled ?? false
            addToggle(title: isOn ? "已启用" : "启用", isOn: isOn, width: 52, action: #selector(handleWatermarkToggle(_:)))
            let tf = NSTextField(frame: CGRect(x: x, y: (secondaryHeight - 22) * 0.5, width: 96, height: 22))
            tf.controlSize = .small
            tf.font = NSFont.systemFont(ofSize: 11)
            tf.placeholderString = "水印文字"
            tf.stringValue = delegate.document.watermark?.text ?? style.watermarkText
            tf.delegate = self
            host.addSubview(tf)
            watermarkTextField = tf
            x += 102
            addSlider(label: "透明", value: delegate.document.watermark?.opacity ?? style.watermarkOpacity, min: 0.08, max: 0.75, width: 58, action: #selector(handleWatermarkOpacity(_:)))
            addSlider(label: "字号", value: delegate.document.watermark?.fontSize ?? style.watermarkFontSize, min: 12, max: 52, width: 54, action: #selector(handleWatermarkFontSize(_:)))
            addSlider(label: "角度", value: delegate.document.watermark?.rotationDegrees ?? style.watermarkRotation, min: -60, max: 60, width: 54, action: #selector(handleWatermarkRotation(_:)))

        case .serial:
            addColors()
            addSep()
            addToggle(title: "实心", isOn: style.serialFilled, width: 44, action: #selector(handleToggleSerialFilled(_:)))
            addSlider(label: "大小", value: style.serialRadius, min: 9, max: 32, width: 68, action: #selector(handleSerialSizeSlider(_:)))
            addSep()
            let decBtn = NSButton(title: "−", target: self, action: #selector(handleSerialDec))
            decBtn.bezelStyle = .rounded
            decBtn.controlSize = .small
            decBtn.frame = CGRect(x: x, y: (secondaryHeight - 22) * 0.5, width: 24, height: 22)
            host.addSubview(decBtn)
            x += 27
            let numLbl = NSTextField(labelWithString: "下一序号: \(delegate.document.serialNextNumber)")
            numLbl.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            numLbl.sizeToFit()
            numLbl.frame.origin = CGPoint(x: x, y: (secondaryHeight - numLbl.frame.height) * 0.5)
            host.addSubview(numLbl)
            x += numLbl.frame.width + 4
            let incBtn = NSButton(title: "+", target: self, action: #selector(handleSerialInc))
            incBtn.bezelStyle = .rounded
            incBtn.controlSize = .small
            incBtn.frame = CGRect(x: x, y: (secondaryHeight - 22) * 0.5, width: 24, height: 22)
            host.addSubview(incBtn)
            x += 28

        case .mosaicRect, .mosaicBrush, .autoMosaic:
            let subIdx: Int = (tool == .mosaicBrush) ? 1 : ((tool == .autoMosaic) ? 2 : 0)
            addSegment(items: ["框选", "画笔", "智能文字"], selected: subIdx, width: 146, action: #selector(handleMosaicSubtool(_:)))
            addSep()
            addSegment(items: ["像素", "模糊"], selected: style.mosaicMode == .pixelate ? 0 : 1, width: 88, action: #selector(handleMosaicModeChange(_:)))
            addSlider(label: "强度", value: style.mosaicStrength, min: 4, max: 40, width: 66, action: #selector(handleMosaicStrengthSlider(_:)))
            if tool == .mosaicBrush {
                addSlider(label: "粗细", value: style.mosaicBrushWidth, min: 8, max: 52, width: 62, action: #selector(handleMosaicBrushWidthSlider(_:)))
            } else if tool == .autoMosaic {
                addSep()
                let statusLbl = NSTextField(labelWithString: delegate.autoMosaicStatusText)
                statusLbl.font = NSFont.systemFont(ofSize: 11)
                statusLbl.textColor = .secondaryLabelColor
                statusLbl.sizeToFit()
                statusLbl.frame.origin = CGPoint(x: x, y: (secondaryHeight - statusLbl.frame.height) * 0.5)
                host.addSubview(statusLbl)
                x += statusLbl.frame.width + 8

                let allBtn = NSButton(title: "一键打码全部文字", target: self, action: #selector(handleAutoMosaicAll))
                allBtn.bezelStyle = .rounded
                allBtn.controlSize = .small
                allBtn.isEnabled = delegate.autoMosaicBoxCount > 0
                allBtn.sizeToFit()
                allBtn.frame = CGRect(x: x, y: (secondaryHeight - 22) * 0.5, width: max(112, allBtn.frame.width), height: 22)
                host.addSubview(allBtn)
                x += allBtn.frame.width + 6
            }

        case .eraser:
            let hint = NSTextField(labelWithString: "点击或拖过标注即可擦除（支持 ⌘Z 撤销）")
            hint.font = NSFont.systemFont(ofSize: 11.5)
            hint.textColor = .secondaryLabelColor
            hint.sizeToFit()
            hint.frame.origin = CGPoint(x: x, y: (secondaryHeight - hint.frame.height) * 0.5)
            host.addSubview(hint)
            x += hint.frame.width + 8
        }

        secondaryCapsule.isHidden = false
        secondaryCapsule.frame = CGRect(x: 0, y: 0, width: x + 6, height: secondaryHeight)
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
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium))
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
        let v = NSView(frame: CGRect(x: x, y: 8, width: 0.75, height: height - 16))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
        return v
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
    @objc private func handleOCR() { delegate?.callbacks.onTriggerOCR?() }
    @objc private func handleLongShot() { delegate?.callbacks.onTriggerLongShot?() }
    @objc private func handleSave() { delegate?.callbacks.onSaveToFile?() }
    @objc private func handlePin() { delegate?.callbacks.onPinToScreen?() }
    @objc private func handleCancel() { delegate?.callbacks.onCancel?() }
    @objc private func handleFinishCopy() { delegate?.callbacks.onFinishCopy?() }
    @objc private func handleFinishPolyline() { delegate?.toolbarDidClickFinishPolyline() }
    @objc private func handleAutoMosaicAll() { delegate?.toolbarDidClickAutoMosaicAll() }
    @objc private func handleDeleteSelected() { delegate?.toolbarDidClickDeleteSelected() }
    @objc private func handleSerialDec() { delegate?.toolbarDidAdjustSerialNextNumber(delta: -1) }
    @objc private func handleSerialInc() { delegate?.toolbarDidAdjustSerialNextNumber(delta: 1) }

    @objc private func handleSwatchClick(_ sender: NSButton) {
        guard AnnotationColor.palette.indices.contains(sender.tag) else { return }
        let color = AnnotationColor.palette[sender.tag]
        delegate?.toolbarDidUpdateStyle { $0.color = color }
    }

    @objc private func handleColorPanelClick(_ sender: NSButton) {
        delegate?.toolbarDidRequestColorPanel(from: sender)
    }

    @objc private func handleShapeSubtool(_ sender: NSSegmentedControl) {
        delegate?.toolbarDidSelectTool(sender.selectedSegment == 1 ? .ellipse : .rectangle)
    }

    @objc private func handleArrowSubtool(_ sender: NSSegmentedControl) {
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

    @objc private func handleBrushSubtool(_ sender: NSSegmentedControl) {
        delegate?.toolbarDidSelectTool(sender.selectedSegment == 1 ? .marker : .pencil)
    }

    @objc private func handleTextSubtool(_ sender: NSSegmentedControl) {
        delegate?.toolbarDidSelectTool(sender.selectedSegment == 1 ? .watermark : .text)
    }

    @objc private func handleMosaicSubtool(_ sender: NSSegmentedControl) {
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

    @objc private func handleLineWidthSlider(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.lineWidth = val }
    }

    @objc private func handleFontSizeSlider(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.fontSize = val }
    }

    @objc private func handleSpotlightModeChange(_ sender: NSSegmentedControl) {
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

    @objc private func handleMosaicModeChange(_ sender: NSSegmentedControl) {
        let mode: MosaicMode = (sender.selectedSegment == 1) ? .blur : .pixelate
        delegate?.toolbarDidUpdateStyle { $0.mosaicMode = mode }
    }

    @objc private func handleMosaicStrengthSlider(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.mosaicStrength = val }
    }

    @objc private func handleMosaicBrushWidthSlider(_ sender: NSSlider) {
        let val = sender.doubleValue
        delegate?.toolbarDidUpdateStyle { $0.mosaicBrushWidth = val }
    }

    @objc private func handleMagnifierShapeChange(_ sender: NSSegmentedControl) {
        let shape: MagnifierShape = (sender.selectedSegment == 1) ? .rectangle : .circle
        delegate?.toolbarDidUpdateStyle { $0.magnifierShape = shape }
    }

    @objc private func handleMagnifierZoomChange(_ sender: NSSegmentedControl) {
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
