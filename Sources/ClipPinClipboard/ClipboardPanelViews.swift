import AppKit
import ClipPinCore
import Foundation

// MARK: - Hairline Divider

final class ClipboardHairlineView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        updateColor()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }

    private func updateColor() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = (
            isDark
                ? NSColor.white.withAlphaComponent(0.11)
                : NSColor.black.withAlphaComponent(0.085)
        ).cgColor
    }
}

// MARK: - Floating Vibrancy Panel

final class ClipboardFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class ClipboardVibrancyRootView: NSVisualEffectView {
    private let glassVeilLayer = CALayer()
    private let innerRimLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 13
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        glassVeilLayer.cornerRadius = 13
        glassVeilLayer.cornerCurve = .continuous
        layer?.addSublayer(glassVeilLayer)

        innerRimLayer.cornerRadius = 12.5
        innerRimLayer.cornerCurve = .continuous
        innerRimLayer.borderWidth = 0.5
        layer?.addSublayer(innerRimLayer)

        updateAppearanceColors()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassVeilLayer.frame = bounds
        innerRimLayer.frame = bounds.insetBy(dx: 0.5, dy: 0.5)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearanceColors()
    }

    private func updateAppearanceColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            glassVeilLayer.backgroundColor = NSColor(calibratedWhite: 0.11, alpha: 0.72).cgColor
            layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
            innerRimLayer.borderColor = NSColor.white.withAlphaComponent(0.06).cgColor
        } else {
            // Luminous frosted white glass matching native macOS Spotlight / Maccy look
            glassVeilLayer.backgroundColor = NSColor.white.withAlphaComponent(0.84).cgColor
            layer?.borderColor = NSColor.black.withAlphaComponent(0.13).cgColor
            innerRimLayer.borderColor = NSColor.white.withAlphaComponent(0.75).cgColor
        }
    }
}

// MARK: - Compact Hover Icon Button

final class ClipboardIconButton: NSButton {
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    var isDestructive = false
    var isActiveAccent = false {
        didSet { updateAppearance() }
    }

    init(symbolName: String, tooltip: String, pointSize: CGFloat = 13.5, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: tooltip)?
            .withSymbolConfiguration(config)
        imagePosition = .imageOnly
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        toolTip = tooltip
        self.target = target
        self.action = action
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        focusRingType = .none
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func setSymbol(_ symbolName: String, pointSize: CGFloat = 13.5) {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        image = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(config)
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

    private func updateAppearance() {
        if !isEnabled {
            contentTintColor = .tertiaryLabelColor
            layer?.backgroundColor = NSColor.clear.cgColor
            return
        }

        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isHovered {
            if isDestructive {
                layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.14).cgColor
                contentTintColor = .systemRed
            } else {
                layer?.backgroundColor = (
                    isDark ? NSColor.white.withAlphaComponent(0.11) : NSColor.black.withAlphaComponent(0.065)
                ).cgColor
                contentTintColor = isActiveAccent ? .controlAccentColor : .labelColor
            }
        } else if isActiveAccent {
            layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.22 : 0.11).cgColor
            contentTintColor = .controlAccentColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            contentTintColor = .secondaryLabelColor
        }
    }
}

// MARK: - Search Input Container

final class ClipboardSearchBarView: NSView {
    let textField = NSTextField()
    private let iconView = NSImageView()
    private let clearButton = NSButton()
    var onClear: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
        iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "搜索")?
            .withSymbolConfiguration(symbolConfig)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        textField.placeholderString = "搜索..."
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        textField.textColor = .labelColor
        textField.usesSingleLineMode = true
        textField.cell?.isScrollable = true
        textField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textField)

        let clearConfig = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "清除搜索")?
            .withSymbolConfiguration(clearConfig)
        clearButton.isBordered = false
        clearButton.imagePosition = .imageOnly
        clearButton.contentTintColor = .tertiaryLabelColor
        clearButton.target = self
        clearButton.action = #selector(handleClear)
        clearButton.isHidden = true
        clearButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(clearButton)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            textField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            textField.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -4),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -0.5),

            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 16),
            clearButton.heightAnchor.constraint(equalToConstant: 16),
        ])
        updateColors()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func updateClearVisibility() {
        clearButton.isHidden = textField.stringValue.isEmpty
    }

    @objc private func handleClear() {
        onClear?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        if isDark {
            layer?.backgroundColor = NSColor.white.withAlphaComponent(0.085).cgColor
            layer?.borderColor = NSColor.white.withAlphaComponent(0.09).cgColor
        } else {
            layer?.backgroundColor = NSColor.black.withAlphaComponent(0.05).cgColor
            layer?.borderColor = NSColor.black.withAlphaComponent(0.055).cgColor
        }
    }
}

// MARK: - Hover-Aware Table View

final class ClipboardHoverTableView: NSTableView {
    var onHoverRowChanged: ((Int) -> Void)?
    private var hoverTrackingArea: NSTrackingArea?
    private var lastHoverPoint: NSPoint?
    private var ignoreHoverUntilMouseMoves = false

    func suppressHoverUntilMouseMoves() {
        ignoreHoverUntilMouseMoves = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if ignoreHoverUntilMouseMoves {
            if let last = lastHoverPoint, hypot(point.x - last.x, point.y - last.y) < 2.0 {
                return
            }
            ignoreHoverUntilMouseMoves = false
        }
        lastHoverPoint = point
        let row = self.row(at: point)
        if row >= 0 && row < numberOfRows {
            onHoverRowChanged?(row)
        }
    }

    override func mouseExited(with event: NSEvent) {
        lastHoverPoint = nil
    }
}

// MARK: - Table Row & Cell Views

final class ClipboardTableRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let pillRect = bounds.insetBy(dx: 8, dy: 0.5)
        let path = NSBezierPath(roundedRect: pillRect, xRadius: 7, yRadius: 7)
        NSColor.controlAccentColor.setFill()
        path.fill()
    }

    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override var isSelected: Bool {
        didSet {
            if oldValue != isSelected {
                for subview in subviews {
                    if let cell = subview as? ClipboardRowCellView {
                        cell.applySelectionStyle(isSelected)
                    }
                }
            }
        }
    }
}

final class ClipboardRowCellView: NSTableCellView {
    static let textRowHeight: CGFloat = 29
    static let imageMaxHeight: CGFloat = 52
    static let imageMaxWidth: CGFloat = 232

    private let leadingIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let thumbnailContainer = NSView()
    private let thumbnailImageView = NSImageView()
    private let pinIconView = NSImageView()
    private let shortcutLabel = NSTextField(labelWithString: "")

    private var thumbWidthConstraint: NSLayoutConstraint!
    private var thumbHeightConstraint: NSLayoutConstraint!
    private var titleLeadingToIconConstraint: NSLayoutConstraint!
    private var titleLeadingToEdgeConstraint: NSLayoutConstraint!
    private var pinTrailingToShortcutConstraint: NSLayoutConstraint!
    private var pinTrailingToEdgeConstraint: NSLayoutConstraint!

    private var isImageRow = false
    private var isPinnedRow = false
    private var isRowSelected = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        leadingIconView.imageScaling = .scaleProportionallyDown
        leadingIconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leadingIconView)

        titleLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        thumbnailContainer.wantsLayer = true
        thumbnailContainer.layer?.cornerRadius = 4
        thumbnailContainer.layer?.cornerCurve = .continuous
        thumbnailContainer.layer?.masksToBounds = true
        thumbnailContainer.layer?.borderWidth = 0.5
        thumbnailContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(thumbnailContainer)

        thumbnailImageView.imageScaling = .scaleAxesIndependently
        thumbnailImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailContainer.addSubview(thumbnailImageView)

        let pinConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        pinIconView.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "已固定")?
            .withSymbolConfiguration(pinConfig)
        pinIconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pinIconView)

        shortcutLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        shortcutLabel.alignment = .right
        shortcutLabel.setContentHuggingPriority(.required, for: .horizontal)
        shortcutLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(shortcutLabel)

        thumbWidthConstraint = thumbnailContainer.widthAnchor.constraint(equalToConstant: 80)
        thumbHeightConstraint = thumbnailContainer.heightAnchor.constraint(equalToConstant: Self.imageMaxHeight)
        titleLeadingToIconConstraint = titleLabel.leadingAnchor.constraint(equalTo: leadingIconView.trailingAnchor, constant: 6)
        titleLeadingToEdgeConstraint = titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15)
        pinTrailingToShortcutConstraint = pinIconView.trailingAnchor.constraint(equalTo: shortcutLabel.leadingAnchor, constant: -6)
        pinTrailingToEdgeConstraint = pinIconView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -15)

        NSLayoutConstraint.activate([
            leadingIconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            leadingIconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            leadingIconView.widthAnchor.constraint(equalToConstant: 14),
            leadingIconView.heightAnchor.constraint(equalToConstant: 14),

            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: pinIconView.leadingAnchor, constant: -10),
            titleLeadingToEdgeConstraint,

            thumbnailContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15),
            thumbnailContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbWidthConstraint,
            thumbHeightConstraint,

            thumbnailImageView.leadingAnchor.constraint(equalTo: thumbnailContainer.leadingAnchor),
            thumbnailImageView.trailingAnchor.constraint(equalTo: thumbnailContainer.trailingAnchor),
            thumbnailImageView.topAnchor.constraint(equalTo: thumbnailContainer.topAnchor),
            thumbnailImageView.bottomAnchor.constraint(equalTo: thumbnailContainer.bottomAnchor),

            shortcutLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -15),
            shortcutLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            shortcutLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 52),

            pinIconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinIconView.widthAnchor.constraint(equalToConstant: 12),
            pinIconView.heightAnchor.constraint(equalToConstant: 12),
            pinTrailingToShortcutConstraint,
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailImageView.image = nil
        leadingIconView.image = nil
        titleLabel.stringValue = ""
        shortcutLabel.stringValue = ""
        pinIconView.isHidden = true
    }

    func configure(
        record: ClipboardItemRecord,
        rowIndex: Int,
        thumbnail: NSImage?,
        isSelected: Bool
    ) {
        isPinnedRow = record.isPinned
        isImageRow = record.contentType == .image

        if let badge = ClipboardFormatting.shortcutLabel(forRow: rowIndex) {
            shortcutLabel.stringValue = badge
            shortcutLabel.isHidden = false
            pinTrailingToEdgeConstraint.isActive = false
            pinTrailingToShortcutConstraint.isActive = true
        } else {
            shortcutLabel.stringValue = ""
            shortcutLabel.isHidden = true
            pinTrailingToShortcutConstraint.isActive = false
            pinTrailingToEdgeConstraint.isActive = true
        }

        pinIconView.isHidden = !isPinnedRow

        if isImageRow {
            leadingIconView.isHidden = true
            titleLabel.isHidden = true
            thumbnailContainer.isHidden = false

            thumbnailImageView.image = thumbnail
            let size = ClipboardFormatting.thumbnailDisplaySize(
                record: record,
                image: thumbnail,
                maxWidth: Self.imageMaxWidth,
                maxHeight: Self.imageMaxHeight
            )
            thumbWidthConstraint.constant = size.width
            thumbHeightConstraint.constant = size.height
        } else {
            thumbnailContainer.isHidden = true
            thumbnailImageView.image = nil
            titleLabel.isHidden = false
            titleLabel.stringValue = ClipboardFormatting.singleLinePreview(for: record)

            if record.contentType == .file {
                let docConfig = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
                leadingIconView.image = NSImage(systemSymbolName: "doc", accessibilityDescription: "文件")?
                    .withSymbolConfiguration(docConfig)
                leadingIconView.isHidden = false
                titleLeadingToEdgeConstraint.isActive = false
                titleLeadingToIconConstraint.isActive = true
            } else {
                leadingIconView.image = nil
                leadingIconView.isHidden = true
                titleLeadingToIconConstraint.isActive = false
                titleLeadingToEdgeConstraint.isActive = true
            }
        }

        applySelectionStyle(isSelected)
    }

    func applySelectionStyle(_ selected: Bool) {
        isRowSelected = selected
        if selected {
            titleLabel.textColor = .white
            leadingIconView.contentTintColor = .white.withAlphaComponent(0.92)
            shortcutLabel.textColor = .white.withAlphaComponent(0.84)
            pinIconView.contentTintColor = .white.withAlphaComponent(0.95)
            thumbnailContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
        } else {
            titleLabel.textColor = .labelColor
            leadingIconView.contentTintColor = .secondaryLabelColor
            shortcutLabel.textColor = .secondaryLabelColor
            pinIconView.contentTintColor = .controlAccentColor.withAlphaComponent(0.9)
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            thumbnailContainer.layer?.borderColor = (
                isDark
                    ? NSColor.white.withAlphaComponent(0.16)
                    : NSColor.black.withAlphaComponent(0.10)
            ).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySelectionStyle(isRowSelected)
    }
}

// MARK: - Right Preview Pane

final class ClipboardPreviewPaneView: NSView {
    var onPinToDesktop: (() -> Void)?
    var onTogglePinList: (() -> Void)?
    var onPaste: (() -> Void)?
    var onDelete: (() -> Void)?
    var onCopyOCRText: (() -> Void)?

    private let leftDivider = ClipboardHairlineView()
    private let toolbarView = NSView()
    private let copyOCRButton = NSButton()
    private let pinToDesktopButton: ClipboardIconButton
    private let pinToListButton: ClipboardIconButton
    private let pasteButton: ClipboardIconButton
    private let deleteButton: ClipboardIconButton

    private let contentArea = NSView()
    private let textScrollView = NSScrollView()
    private let textView = NSTextView()
    private let imagePreviewContainer = NSView()
    private let previewImageView = NSImageView()
    private let ocrBox = NSView()
    private let ocrHeaderLabel = NSTextField(labelWithString: "图中文字")
    private let ocrScrollView = NSScrollView()
    private let ocrTextView = NSTextView()
    private let emptyStateView = NSView()
    private let emptyIconView = NSImageView()
    private let emptyLabel = NSTextField(labelWithString: "暂无剪贴板记录")

    private let footerDivider = ClipboardHairlineView()
    private let footerView = NSView()
    private let appIconView = NSImageView()
    private let appValueLabel = NSTextField(labelWithString: "未知应用")
    private let firstCopiedValueLabel = NSTextField(labelWithString: "—")
    private let lastCopiedValueLabel = NSTextField(labelWithString: "—")
    private let copyCountValueLabel = NSTextField(labelWithString: "0")
    private let imageDimLabel = NSTextField(labelWithString: "")

    private var imageBottomToContainerConstraint: NSLayoutConstraint!
    private var imageBottomToOCRConstraint: NSLayoutConstraint!

    override init(frame frameRect: NSRect) {
        pinToDesktopButton = ClipboardIconButton(
            symbolName: "rectangle.on.rectangle",
            tooltip: "贴到桌面 (⌥D)",
            target: nil,
            action: nil
        )
        pinToListButton = ClipboardIconButton(
            symbolName: "pin",
            tooltip: "固定到列表顶部 (⌥P)",
            target: nil,
            action: nil
        )
        pasteButton = ClipboardIconButton(
            symbolName: "doc.on.clipboard",
            tooltip: "粘贴 (↩)",
            target: nil,
            action: nil
        )
        deleteButton = ClipboardIconButton(
            symbolName: "trash",
            tooltip: "删除 (⌥⌫)",
            target: nil,
            action: nil
        )
        deleteButton.isDestructive = true

        super.init(frame: frameRect)
        setupHierarchy()
        wireButtons()
        updateColors()
        showEmpty(message: "暂无剪贴板记录")
    }

    required init?(coder: NSCoder) {
        nil
    }

    private func wireButtons() {
        pinToDesktopButton.target = self
        pinToDesktopButton.action = #selector(handlePinToDesktop)
        pinToListButton.target = self
        pinToListButton.action = #selector(handleTogglePinList)
        pasteButton.target = self
        pasteButton.action = #selector(handlePaste)
        deleteButton.target = self
        deleteButton.action = #selector(handleDelete)
    }

    private func setupHierarchy() {
        leftDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leftDivider)

        toolbarView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(toolbarView)

        let ocrBtnConfig = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        copyOCRButton.image = NSImage(systemSymbolName: "doc.text.viewfinder", accessibilityDescription: "复制图中文字")?
            .withSymbolConfiguration(ocrBtnConfig)
        copyOCRButton.toolTip = "复制图中识别到的文字"
        copyOCRButton.target = self
        copyOCRButton.action = #selector(handleCopyOCR)
        copyOCRButton.isHidden = true
        copyOCRButton.translatesAutoresizingMaskIntoConstraints = false
        toolbarView.addSubview(copyOCRButton)

        let buttonStack = NSStackView(views: [pinToDesktopButton, pinToListButton, pasteButton, deleteButton])
        buttonStack.orientation = .horizontal
        buttonStack.spacing = 4
        buttonStack.alignment = .centerY
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        toolbarView.addSubview(buttonStack)

        for btn in [pinToDesktopButton, pinToListButton, pasteButton, deleteButton] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                btn.widthAnchor.constraint(equalToConstant: 26),
                btn.heightAnchor.constraint(equalToConstant: 26),
            ])
        }

        contentArea.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentArea)

        // Text preview
        textScrollView.hasVerticalScroller = true
        textScrollView.hasHorizontalScroller = false
        textScrollView.autohidesScrollers = true
        textScrollView.drawsBackground = false
        textScrollView.borderType = .noBorder
        textScrollView.translatesAutoresizingMaskIntoConstraints = false

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3.0
        textView.defaultParagraphStyle = paragraph
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 14, height: 8)
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textScrollView.documentView = textView
        contentArea.addSubview(textScrollView)

        // Image preview + OCR snippet
        imagePreviewContainer.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(imagePreviewContainer)

        previewImageView.imageScaling = .scaleProportionallyDown
        previewImageView.imageAlignment = .alignCenter
        previewImageView.wantsLayer = true
        previewImageView.layer?.cornerRadius = 6
        previewImageView.layer?.cornerCurve = .continuous
        previewImageView.layer?.masksToBounds = true
        previewImageView.layer?.borderWidth = 0.5
        previewImageView.translatesAutoresizingMaskIntoConstraints = false
        imagePreviewContainer.addSubview(previewImageView)

        ocrBox.wantsLayer = true
        ocrBox.layer?.cornerRadius = 8
        ocrBox.layer?.cornerCurve = .continuous
        ocrBox.layer?.masksToBounds = true
        ocrBox.layer?.borderWidth = 0.5
        ocrBox.isHidden = true
        ocrBox.translatesAutoresizingMaskIntoConstraints = false
        imagePreviewContainer.addSubview(ocrBox)

        ocrHeaderLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        ocrHeaderLabel.textColor = .secondaryLabelColor
        ocrHeaderLabel.translatesAutoresizingMaskIntoConstraints = false
        ocrBox.addSubview(ocrHeaderLabel)

        ocrScrollView.hasVerticalScroller = true
        ocrScrollView.autohidesScrollers = true
        ocrScrollView.drawsBackground = false
        ocrScrollView.borderType = .noBorder
        ocrScrollView.translatesAutoresizingMaskIntoConstraints = false

        ocrTextView.isEditable = false
        ocrTextView.isSelectable = true
        ocrTextView.drawsBackground = false
        ocrTextView.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        ocrTextView.textColor = .labelColor
        ocrTextView.textContainerInset = NSSize(width: 4, height: 2)
        ocrTextView.isHorizontallyResizable = false
        ocrTextView.isVerticallyResizable = true
        ocrTextView.autoresizingMask = [.width]
        ocrTextView.textContainer?.widthTracksTextView = true
        ocrScrollView.documentView = ocrTextView
        ocrBox.addSubview(ocrScrollView)

        // Empty state
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        contentArea.addSubview(emptyStateView)

        let emptyConfig = NSImage.SymbolConfiguration(pointSize: 28, weight: .ultraLight)
        emptyIconView.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)?
            .withSymbolConfiguration(emptyConfig)
        emptyIconView.contentTintColor = .tertiaryLabelColor
        emptyIconView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.addSubview(emptyIconView)

        emptyLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.addSubview(emptyLabel)

        // Footer divider & metadata
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footerDivider)

        footerView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(footerView)

        let appKeyLabel = makeMetaKeyLabel("应用：")
        let firstKeyLabel = makeMetaKeyLabel("首次复制时间：")
        let lastKeyLabel = makeMetaKeyLabel("上次复制时间：")
        let countKeyLabel = makeMetaKeyLabel("复制次数：")

        for valueLabel in [appValueLabel, firstCopiedValueLabel, lastCopiedValueLabel, copyCountValueLabel] {
            valueLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
            valueLabel.textColor = .labelColor
            valueLabel.lineBreakMode = .byTruncatingTail
            valueLabel.translatesAutoresizingMaskIntoConstraints = false
        }

        imageDimLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        imageDimLabel.textColor = .secondaryLabelColor
        imageDimLabel.alignment = .right
        imageDimLabel.translatesAutoresizingMaskIntoConstraints = false

        appIconView.imageScaling = .scaleProportionallyDown
        appIconView.translatesAutoresizingMaskIntoConstraints = false

        let appRow = NSStackView(views: [appKeyLabel, appIconView, appValueLabel])
        appRow.orientation = .horizontal
        appRow.spacing = 4
        appRow.alignment = .centerY
        appRow.translatesAutoresizingMaskIntoConstraints = false

        let firstRow = NSStackView(views: [firstKeyLabel, firstCopiedValueLabel])
        firstRow.orientation = .horizontal
        firstRow.spacing = 2
        firstRow.alignment = .centerY
        firstRow.translatesAutoresizingMaskIntoConstraints = false

        let lastRow = NSStackView(views: [lastKeyLabel, lastCopiedValueLabel])
        lastRow.orientation = .horizontal
        lastRow.spacing = 2
        lastRow.alignment = .centerY
        lastRow.translatesAutoresizingMaskIntoConstraints = false

        let countSpacer = NSView()
        countSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let countRow = NSStackView(views: [countKeyLabel, copyCountValueLabel, countSpacer, imageDimLabel])
        countRow.orientation = .horizontal
        countRow.spacing = 2
        countRow.alignment = .centerY
        countRow.translatesAutoresizingMaskIntoConstraints = false

        let metaStack = NSStackView(views: [appRow, firstRow, lastRow, countRow])
        metaStack.orientation = .vertical
        metaStack.alignment = .leading
        metaStack.spacing = 4
        metaStack.translatesAutoresizingMaskIntoConstraints = false
        footerView.addSubview(metaStack)

        imageBottomToContainerConstraint = previewImageView.bottomAnchor.constraint(
            equalTo: imagePreviewContainer.bottomAnchor,
            constant: -12
        )
        imageBottomToOCRConstraint = previewImageView.bottomAnchor.constraint(
            equalTo: ocrBox.topAnchor,
            constant: -10
        )

        NSLayoutConstraint.activate([
            leftDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            leftDivider.topAnchor.constraint(equalTo: topAnchor),
            leftDivider.bottomAnchor.constraint(equalTo: bottomAnchor),
            leftDivider.widthAnchor.constraint(equalToConstant: 0.5),

            toolbarView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            toolbarView.leadingAnchor.constraint(equalTo: leftDivider.trailingAnchor, constant: 14),
            toolbarView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            toolbarView.heightAnchor.constraint(equalToConstant: 30),

            copyOCRButton.leadingAnchor.constraint(equalTo: toolbarView.leadingAnchor),
            copyOCRButton.trailingAnchor.constraint(lessThanOrEqualTo: buttonStack.leadingAnchor, constant: -8),
            copyOCRButton.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),
            copyOCRButton.heightAnchor.constraint(equalToConstant: 24),
            copyOCRButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 102),

            buttonStack.trailingAnchor.constraint(equalTo: toolbarView.trailingAnchor),
            buttonStack.centerYAnchor.constraint(equalTo: toolbarView.centerYAnchor),

            contentArea.topAnchor.constraint(equalTo: toolbarView.bottomAnchor, constant: 2),
            contentArea.leadingAnchor.constraint(equalTo: leftDivider.trailingAnchor),
            contentArea.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentArea.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),

            textScrollView.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor, constant: 2),
            textScrollView.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor, constant: -2),
            textScrollView.topAnchor.constraint(equalTo: contentArea.topAnchor),
            textScrollView.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor, constant: -4),

            imagePreviewContainer.leadingAnchor.constraint(equalTo: contentArea.leadingAnchor),
            imagePreviewContainer.trailingAnchor.constraint(equalTo: contentArea.trailingAnchor),
            imagePreviewContainer.topAnchor.constraint(equalTo: contentArea.topAnchor),
            imagePreviewContainer.bottomAnchor.constraint(equalTo: contentArea.bottomAnchor),

            previewImageView.leadingAnchor.constraint(equalTo: imagePreviewContainer.leadingAnchor, constant: 14),
            previewImageView.trailingAnchor.constraint(equalTo: imagePreviewContainer.trailingAnchor, constant: -14),
            previewImageView.topAnchor.constraint(equalTo: imagePreviewContainer.topAnchor, constant: 8),
            imageBottomToContainerConstraint,

            ocrBox.leadingAnchor.constraint(equalTo: imagePreviewContainer.leadingAnchor, constant: 14),
            ocrBox.trailingAnchor.constraint(equalTo: imagePreviewContainer.trailingAnchor, constant: -14),
            ocrBox.bottomAnchor.constraint(equalTo: imagePreviewContainer.bottomAnchor, constant: -12),
            ocrBox.heightAnchor.constraint(equalToConstant: 78),

            ocrHeaderLabel.leadingAnchor.constraint(equalTo: ocrBox.leadingAnchor, constant: 10),
            ocrHeaderLabel.topAnchor.constraint(equalTo: ocrBox.topAnchor, constant: 6),

            ocrScrollView.leadingAnchor.constraint(equalTo: ocrBox.leadingAnchor, constant: 6),
            ocrScrollView.trailingAnchor.constraint(equalTo: ocrBox.trailingAnchor, constant: -6),
            ocrScrollView.topAnchor.constraint(equalTo: ocrHeaderLabel.bottomAnchor, constant: 2),
            ocrScrollView.bottomAnchor.constraint(equalTo: ocrBox.bottomAnchor, constant: -5),

            emptyStateView.centerXAnchor.constraint(equalTo: contentArea.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: contentArea.centerYAnchor),

            emptyIconView.topAnchor.constraint(equalTo: emptyStateView.topAnchor),
            emptyIconView.centerXAnchor.constraint(equalTo: emptyStateView.centerXAnchor),

            emptyLabel.topAnchor.constraint(equalTo: emptyIconView.bottomAnchor, constant: 8),
            emptyLabel.leadingAnchor.constraint(equalTo: emptyStateView.leadingAnchor),
            emptyLabel.trailingAnchor.constraint(equalTo: emptyStateView.trailingAnchor),
            emptyLabel.bottomAnchor.constraint(equalTo: emptyStateView.bottomAnchor),

            footerDivider.leadingAnchor.constraint(equalTo: leftDivider.trailingAnchor, constant: 14),
            footerDivider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            footerDivider.bottomAnchor.constraint(equalTo: footerView.topAnchor),
            footerDivider.heightAnchor.constraint(equalToConstant: 0.5),

            footerView.leadingAnchor.constraint(equalTo: leftDivider.trailingAnchor),
            footerView.trailingAnchor.constraint(equalTo: trailingAnchor),
            footerView.bottomAnchor.constraint(equalTo: bottomAnchor),
            footerView.heightAnchor.constraint(equalToConstant: 94),

            appIconView.widthAnchor.constraint(equalToConstant: 14),
            appIconView.heightAnchor.constraint(equalToConstant: 14),

            metaStack.leadingAnchor.constraint(equalTo: footerView.leadingAnchor, constant: 14),
            metaStack.trailingAnchor.constraint(equalTo: footerView.trailingAnchor, constant: -14),
            metaStack.centerYAnchor.constraint(equalTo: footerView.centerYAnchor),

            appRow.widthAnchor.constraint(equalTo: metaStack.widthAnchor),
            firstRow.widthAnchor.constraint(equalTo: metaStack.widthAnchor),
            lastRow.widthAnchor.constraint(equalTo: metaStack.widthAnchor),
            countRow.widthAnchor.constraint(equalTo: metaStack.widthAnchor),
        ])
    }

    private func makeMetaKeyLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let ocrTitleColor: NSColor = isDark ? .white : .controlAccentColor
        copyOCRButton.imagePosition = .imageLeading
        copyOCRButton.isBordered = false
        copyOCRButton.wantsLayer = true
        copyOCRButton.layer?.cornerRadius = 6
        copyOCRButton.layer?.cornerCurve = .continuous
        copyOCRButton.layer?.masksToBounds = true
        copyOCRButton.layer?.borderWidth = 0.5
        copyOCRButton.attributedTitle = NSAttributedString(
            string: " 复制图中文字",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                .foregroundColor: ocrTitleColor,
            ]
        )
        copyOCRButton.contentTintColor = ocrTitleColor
        if isDark {
            copyOCRButton.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
            copyOCRButton.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.38).cgColor
            ocrBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
            ocrBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor
            previewImageView.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        } else {
            copyOCRButton.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.09).cgColor
            copyOCRButton.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
            ocrBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.035).cgColor
            ocrBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor
            previewImageView.layer?.borderColor = NSColor.black.withAlphaComponent(0.09).cgColor
        }
    }

    func update(
        record: ClipboardItemRecord?,
        fullImage: NSImage?,
        appIcon: NSImage?,
        emptyMessage: String = "暂无剪贴板记录"
    ) {
        guard let record else {
            showEmpty(message: emptyMessage)
            return
        }

        emptyStateView.isHidden = true
        setActionButtonsEnabled(true)

        pinToListButton.setSymbol(record.isPinned ? "pin.fill" : "pin")
        pinToListButton.isActiveAccent = record.isPinned
        pinToListButton.toolTip = record.isPinned ? "取消固定 (⌥P)" : "固定到列表顶部 (⌥P)"

        appIconView.image = appIcon
        appValueLabel.stringValue = record.sourceAppName ?? "未知应用"
        firstCopiedValueLabel.stringValue = ClipboardFormatting.formatChineseDate(record.firstCopiedAt)
        lastCopiedValueLabel.stringValue = ClipboardFormatting.formatChineseDate(record.lastCopiedAt)
        copyCountValueLabel.stringValue = "\(record.copyCount)"

        switch record.contentType {
        case .image:
            textScrollView.isHidden = true
            textView.string = ""
            imagePreviewContainer.isHidden = false
            previewImageView.image = fullImage
            imageDimLabel.stringValue = ClipboardFormatting.imageMetadataSummary(for: record) ?? ""

            let ocr = record.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !ocr.isEmpty {
                copyOCRButton.isHidden = false
                ocrBox.isHidden = false
                ocrTextView.string = ocr
                ocrScrollView.contentView.scroll(to: .zero)
                ocrScrollView.reflectScrolledClipView(ocrScrollView.contentView)
                imageBottomToContainerConstraint.isActive = false
                imageBottomToOCRConstraint.isActive = true
            } else {
                copyOCRButton.isHidden = true
                ocrBox.isHidden = true
                ocrTextView.string = ""
                imageBottomToOCRConstraint.isActive = false
                imageBottomToContainerConstraint.isActive = true
            }

        case .text, .file:
            imagePreviewContainer.isHidden = true
            previewImageView.image = nil
            copyOCRButton.isHidden = true
            ocrBox.isHidden = true
            ocrTextView.string = ""
            imageDimLabel.stringValue = record.contentType == .file ? "文件" : ""
            textScrollView.isHidden = false
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3.0
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]
            textView.textStorage?.setAttributedString(
                NSAttributedString(string: record.textContent ?? "", attributes: attrs)
            )
            textScrollView.contentView.scroll(to: .zero)
            textScrollView.reflectScrolledClipView(textScrollView.contentView)
        }
    }

    func showEmpty(message: String) {
        previewImageView.image = nil
        textView.string = ""
        ocrTextView.string = ""
        textScrollView.isHidden = true
        imagePreviewContainer.isHidden = true
        copyOCRButton.isHidden = true
        ocrBox.isHidden = true
        emptyStateView.isHidden = false
        emptyLabel.stringValue = message

        setActionButtonsEnabled(false)
        pinToListButton.setSymbol("pin")
        pinToListButton.isActiveAccent = false

        appIconView.image = nil
        appValueLabel.stringValue = "—"
        firstCopiedValueLabel.stringValue = "—"
        lastCopiedValueLabel.stringValue = "—"
        copyCountValueLabel.stringValue = "0"
        imageDimLabel.stringValue = ""
    }

    func clearForIdle() {
        previewImageView.image = nil
        textView.string = ""
        ocrTextView.string = ""
        appIconView.image = nil
    }

    private func setActionButtonsEnabled(_ enabled: Bool) {
        pinToDesktopButton.isEnabled = enabled
        pinToListButton.isEnabled = enabled
        pasteButton.isEnabled = enabled
        deleteButton.isEnabled = enabled
    }

    @objc private func handlePinToDesktop() { onPinToDesktop?() }
    @objc private func handleTogglePinList() { onTogglePinList?() }
    @objc private func handlePaste() { onPaste?() }
    @objc private func handleDelete() { onDelete?() }
    @objc private func handleCopyOCR() { onCopyOCRText?() }
}
