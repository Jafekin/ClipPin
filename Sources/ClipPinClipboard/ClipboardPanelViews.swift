import AppKit
import ClipPinCore
import Foundation

// MARK: - Appearance Helper

extension NSView {
    var clipPinIsDark: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    func performWithEffectiveAppearance(_ updates: (_ isDark: Bool) -> Void) {
        let dark = clipPinIsDark
        effectiveAppearance.performAsCurrentDrawingAppearance {
            updates(dark)
        }
    }
}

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
        performWithEffectiveAppearance { isDark in
            layer?.backgroundColor = (
                isDark
                    ? NSColor.white.withAlphaComponent(0.105)
                    : NSColor.black.withAlphaComponent(0.08)
            ).cgColor
        }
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
        maskImage = Self.makeContinuousRoundedMaskImage(cornerRadius: 13.5)
        wantsLayer = true
        layer?.cornerRadius = 13.5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        glassVeilLayer.cornerRadius = 13.5
        glassVeilLayer.cornerCurve = .continuous
        layer?.addSublayer(glassVeilLayer)

        innerRimLayer.cornerRadius = 13.0
        innerRimLayer.cornerCurve = .continuous
        innerRimLayer.borderWidth = 0.5
        layer?.addSublayer(innerRimLayer)

        updateAppearanceColors()
    }

    private static func makeContinuousRoundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let cap = ceil(cornerRadius) + 2
        let side = cap * 2 + 4
        let size = NSSize(width: side, height: side)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            path.fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: cap, left: cap, bottom: cap, right: cap)
        img.resizingMode = .stretch
        return img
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
        performWithEffectiveAppearance { isDark in
            if isDark {
                glassVeilLayer.backgroundColor = NSColor(
                    srgbRed: 0.105,
                    green: 0.110,
                    blue: 0.126,
                    alpha: 0.85
                ).cgColor
                layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
                innerRimLayer.borderColor = NSColor.white.withAlphaComponent(0.065).cgColor
            } else {
                glassVeilLayer.backgroundColor = NSColor(
                    srgbRed: 0.976,
                    green: 0.978,
                    blue: 0.985,
                    alpha: 0.90
                ).cgColor
                layer?.borderColor = NSColor.black.withAlphaComponent(0.13).cgColor
                innerRimLayer.borderColor = NSColor.white.withAlphaComponent(0.80).cgColor
            }
        }
    }
}

// MARK: - Compact Hover Icon Button (Exact Pixel Square Without NSButtonCell Insets)

final class ClipboardIconButton: NSView {
    weak var target: AnyObject?
    var action: Selector?
    var isEnabled: Bool = true {
        didSet { updateAppearance() }
    }
    var isDestructive = false
    var isActiveAccent = false {
        didSet { updateAppearance() }
    }

    private let iconView = NSImageView()
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false
    private var currentPointSize: CGFloat

    init(symbolName: String, tooltip: String, pointSize: CGFloat = 13.0, target: AnyObject?, action: Selector?) {
        self.currentPointSize = pointSize
        self.target = target
        self.action = action
        super.init(frame: .zero)

        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        self.toolTip = tooltip

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        NSLayoutConstraint.activate([
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        setSymbol(symbolName, pointSize: pointSize)
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func setSymbol(_ symbolName: String, pointSize: CGFloat? = nil) {
        let size = pointSize ?? currentPointSize
        currentPointSize = size
        let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip)?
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
        isPressed = false
        updateAppearance()
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        updateAppearance()
    }

    override func mouseUp(with event: NSEvent) {
        guard isEnabled else { return }
        let wasPressed = isPressed
        isPressed = false
        updateAppearance()
        let pt = convert(event.locationInWindow, from: nil)
        if wasPressed, bounds.contains(pt), let action {
            NSApp.sendAction(action, to: target, from: self)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    // MARK: - VoiceOver Accessibility

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        toolTip
    }

    override func accessibilityValue() -> Any? {
        isActiveAccent ? "已开启" : nil
    }

    override func isAccessibilityEnabled() -> Bool {
        isEnabled
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, let action else { return false }
        return NSApp.sendAction(action, to: target, from: self)
    }

    private func updateAppearance() {
        performWithEffectiveAppearance { isDark in
            if !isEnabled {
                iconView.contentTintColor = .tertiaryLabelColor
                layer?.backgroundColor = NSColor.clear.cgColor
                return
            }

            let pressBoost: CGFloat = isPressed ? 0.06 : 0.0
            if isHovered || isPressed {
                if isDestructive {
                    layer?.backgroundColor = NSColor.systemRed.withAlphaComponent((isDark ? 0.22 : 0.13) + pressBoost).cgColor
                    iconView.contentTintColor = .systemRed
                } else {
                    layer?.backgroundColor = (
                        isDark
                            ? NSColor.white.withAlphaComponent(0.11 + pressBoost)
                            : NSColor.black.withAlphaComponent(0.065 + pressBoost)
                    ).cgColor
                    iconView.contentTintColor = isActiveAccent ? .controlAccentColor : .labelColor
                }
            } else if isActiveAccent {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.26 : 0.13).cgColor
                iconView.contentTintColor = isDark ? .white : .controlAccentColor
            } else {
                layer?.backgroundColor = NSColor.clear.cgColor
                iconView.contentTintColor = .secondaryLabelColor
            }
        }
    }
}

// MARK: - Custom Aligned Pill Action Button (0px CJK + SF Symbol Baseline Drift)

final class ClipboardActionPillButton: NSView {
    var onClick: (() -> Void)?
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let shortcutLabel = NSTextField(labelWithString: "")
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false
    private var isPressed = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 6.5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        titleLabel.lineBreakMode = .byClipping
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        shortcutLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        shortcutLabel.lineBreakMode = .byClipping
        shortcutLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        shortcutLabel.setContentHuggingPriority(.required, for: .horizontal)
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, titleLabel, shortcutLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 24),
            iconView.widthAnchor.constraint(equalToConstant: 12.5),
            iconView.heightAnchor.constraint(equalToConstant: 12.5),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8.5),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8.5),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        updateColors()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func configure(symbolName: String, title: String, shortcut: String? = nil, tooltip: String) {
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
            .withSymbolConfiguration(config)
        titleLabel.stringValue = title
        if let shortcut, !shortcut.isEmpty {
            shortcutLabel.stringValue = shortcut
            shortcutLabel.isHidden = false
        } else {
            shortcutLabel.stringValue = ""
            shortcutLabel.isHidden = true
        }
        self.toolTip = tooltip
        updateColors()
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
        updateColors()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        updateColors()
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        updateColors()
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        updateColors()
        let pt = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(pt) {
            onClick?()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    // MARK: - VoiceOver Accessibility

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        if let tip = toolTip, !tip.isEmpty {
            return tip
        }
        return titleLabel.stringValue
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    private func updateColors() {
        performWithEffectiveAppearance { isDark in
            let fg: NSColor = isDark ? .white : .controlAccentColor
            iconView.contentTintColor = fg
            titleLabel.textColor = fg
            shortcutLabel.textColor = fg.withAlphaComponent(0.75)

            let alphaBoost: CGFloat = isPressed ? 0.12 : (isHovered ? 0.06 : 0.0)
            if isDark {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.24 + alphaBoost).cgColor
                layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.46 + alphaBoost).cgColor
            } else {
                layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.10 + alphaBoost).cgColor
                layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.28 + alphaBoost).cgColor
            }
        }
    }
}

// MARK: - Search Input Container

private final class ClipboardPassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

final class ClipboardSearchBarView: NSView {
    let textField = NSTextField()
    private let placeholderLabel = ClipboardPassthroughLabel(labelWithString: "搜索文本、应用或图中文字…")
    private let iconView = NSImageView()
    private let clearButton = NSButton()
    private var editorTextObserver: NSObjectProtocol?
    var onClear: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8.5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "搜索")?
            .withSymbolConfiguration(symbolConfig)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        placeholderLabel.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        placeholderLabel.lineBreakMode = .byTruncatingTail
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholderLabel)

        textField.placeholderString = nil
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = NSFont.systemFont(ofSize: 13.5, weight: .regular)
        textField.textColor = .labelColor
        textField.usesSingleLineMode = true
        textField.cell?.isScrollable = true
        textField.setAccessibilityLabel("搜索剪贴板历史")
        textField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textField)

        let clearConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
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
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            textField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            textField.trailingAnchor.constraint(equalTo: clearButton.leadingAnchor, constant: -4),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),

            placeholderLabel.leadingAnchor.constraint(equalTo: textField.leadingAnchor, constant: 2),
            placeholderLabel.trailingAnchor.constraint(equalTo: textField.trailingAnchor),
            placeholderLabel.centerYAnchor.constraint(equalTo: textField.centerYAnchor),

            clearButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            clearButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            clearButton.widthAnchor.constraint(equalToConstant: 16),
            clearButton.heightAnchor.constraint(equalToConstant: 16),
        ])

        editorTextObserver = NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let editor = note.object as? NSTextView,
                  editor === self.textField.currentEditor() else {
                return
            }
            self.updateClearVisibility()
        }

        updateColors()
    }

    deinit {
        if let observer = editorTextObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    func updateClearVisibility() {
        let editorHasContent: Bool
        if let editor = textField.currentEditor() as? NSTextView {
            editorHasContent = !editor.string.isEmpty || editor.hasMarkedText()
        } else {
            editorHasContent = false
        }
        let hasAnyText = !textField.stringValue.isEmpty || editorHasContent
        placeholderLabel.isHidden = hasAnyText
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
        performWithEffectiveAppearance { isDark in
            let placeholderColor = isDark
                ? NSColor(srgbRed: 0.88, green: 0.90, blue: 0.95, alpha: 0.58)
                : NSColor(srgbRed: 0.20, green: 0.23, blue: 0.28, alpha: 0.56)
            placeholderLabel.textColor = placeholderColor
            iconView.contentTintColor = placeholderColor

            if isDark {
                layer?.backgroundColor = NSColor.white.withAlphaComponent(0.085).cgColor
                layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
            } else {
                layer?.backgroundColor = NSColor.black.withAlphaComponent(0.048).cgColor
                layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor
            }
        }
    }
}

// MARK: - Filter Pill Strip

final class ClipboardFilterBarView: NSView {
    var onSelectCategory: ((ClipboardFilterCategory) -> Void)?
    private var pillButtons: [ClipboardFilterCategory: ClipboardFilterPillView] = [:]

    var selectedCategory: ClipboardFilterCategory = .all {
        didSet {
            for (category, pill) in pillButtons {
                pill.isSelected = (category == selectedCategory)
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        var views: [NSView] = []
        for category in ClipboardFilterCategory.allCases {
            let pill = ClipboardFilterPillView(category: category)
            pill.isSelected = (category == .all)
            pill.onTap = { [weak self] in
                self?.onSelectCategory?(category)
            }
            pillButtons[category] = pill
            views.append(pill)
        }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        views.append(spacer)

        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }
}

private final class ClipboardFilterPillView: NSView {
    let category: ClipboardFilterCategory
    var onTap: (() -> Void)?

    var isSelected: Bool = false {
        didSet {
            if oldValue != isSelected {
                updateAppearance()
            }
        }
    }

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private var trackingAreaRef: NSTrackingArea?
    private var isHovered = false

    init(category: ClipboardFilterCategory) {
        self.category = category
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6.5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        toolTip = category.tooltipText

        let symConfig = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        iconView.image = NSImage(systemSymbolName: category.symbolName, accessibilityDescription: category.title)?
            .withSymbolConfiguration(symConfig)
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = category.title
        titleLabel.lineBreakMode = .byClipping
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [iconView, titleLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 3.5
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            iconView.widthAnchor.constraint(equalToConstant: 11.5),
            iconView.heightAnchor.constraint(equalToConstant: 11.5),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) {
        nil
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

    override func mouseDown(with event: NSEvent) {
        onTap?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    // MARK: - VoiceOver Accessibility

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        "筛选：\(category.title)"
    }

    override func accessibilityValue() -> Any? {
        isSelected ? "已选中" : "未选中"
    }

    override func isAccessibilitySelected() -> Bool {
        isSelected
    }

    override func accessibilityPerformPress() -> Bool {
        onTap?()
        return true
    }

    private func updateAppearance() {
        performWithEffectiveAppearance { isDark in
            if isSelected {
                titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
                if isDark {
                    layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.32).cgColor
                    layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.62).cgColor
                    titleLabel.textColor = .white
                    iconView.contentTintColor = .white
                } else {
                    layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.13).cgColor
                    layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.36).cgColor
                    titleLabel.textColor = .controlAccentColor
                    iconView.contentTintColor = .controlAccentColor
                }
            } else if isHovered {
                titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
                titleLabel.textColor = .labelColor
                iconView.contentTintColor = .secondaryLabelColor
                if isDark {
                    layer?.backgroundColor = NSColor.white.withAlphaComponent(0.09).cgColor
                    layer?.borderColor = NSColor.white.withAlphaComponent(0.11).cgColor
                } else {
                    layer?.backgroundColor = NSColor.black.withAlphaComponent(0.055).cgColor
                    layer?.borderColor = NSColor.black.withAlphaComponent(0.075).cgColor
                }
            } else {
                titleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
                titleLabel.textColor = .secondaryLabelColor
                iconView.contentTintColor = .tertiaryLabelColor
                if isDark {
                    layer?.backgroundColor = NSColor.white.withAlphaComponent(0.032).cgColor
                    layer?.borderColor = NSColor.white.withAlphaComponent(0.06).cgColor
                } else {
                    layer?.backgroundColor = NSColor.black.withAlphaComponent(0.022).cgColor
                    layer?.borderColor = NSColor.black.withAlphaComponent(0.048).cgColor
                }
            }
        }
    }
}

// MARK: - Color Swatch View (Supports Checkerboard Transparency & Contrast Rim)

final class ClipboardColorSwatchView: NSView {
    var parsedColor: ClipboardParsedColor? {
        didSet { needsDisplay = true }
    }

    var cornerRadius: CGFloat = 4.5 {
        didSet { needsDisplay = true }
    }

    var isOnSelectedRow: Bool = false {
        didSet {
            if oldValue != isOnSelectedRow {
                needsDisplay = true
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let parsedColor else { return }
        let drawRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        guard drawRect.width > 1, drawRect.height > 1 else { return }

        let clipPath = NSBezierPath(roundedRect: drawRect, xRadius: cornerRadius, yRadius: cornerRadius)
        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()

        if parsedColor.alpha < 0.999 {
            let cellSize: CGFloat = max(4, min(8, round(min(drawRect.width, drawRect.height) / 3)))
            let lightCheck = NSColor(calibratedWhite: 0.94, alpha: 1.0)
            let darkCheck = NSColor(calibratedWhite: 0.76, alpha: 1.0)
            var y = drawRect.minY
            var rowIdx = 0
            while y < drawRect.maxY {
                var x = drawRect.minX
                var colIdx = 0
                while x < drawRect.maxX {
                    (((rowIdx + colIdx) % 2 == 0) ? lightCheck : darkCheck).setFill()
                    NSRect(x: x, y: y, width: cellSize, height: cellSize).fill()
                    x += cellSize
                    colIdx += 1
                }
                y += cellSize
                rowIdx += 1
            }
        }

        parsedColor.nsColor.setFill()
        drawRect.fill(using: .sourceOver)
        NSGraphicsContext.restoreGraphicsState()

        let strokePath = NSBezierPath(roundedRect: drawRect, xRadius: cornerRadius, yRadius: cornerRadius)
        strokePath.lineWidth = isOnSelectedRow ? 1.2 : 0.8
        if isOnSelectedRow {
            NSColor.white.withAlphaComponent(0.90).setStroke()
        } else {
            let isDark = clipPinIsDark
            (isDark
                ? NSColor.white.withAlphaComponent(0.26)
                : NSColor.black.withAlphaComponent(0.16)
            ).setStroke()
        }
        strokePath.stroke()
    }
}

// MARK: - Hover-Aware & Context-Menu Table View

final class ClipboardHoverTableView: NSTableView {
    var onBuildContextMenu: ((Int) -> NSMenu?)?

    private(set) var hoveredRow: Int = -1
    private var hoverTrackingArea: NSTrackingArea?
    private var lastHoverPoint: NSPoint?
    private var ignoreHoverUntilMouseMoves = false

    func suppressHoverUntilMouseMoves() {
        ignoreHoverUntilMouseMoves = true
    }

    func resetHoverState() {
        setHoveredRow(-1)
        lastHoverPoint = nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func scrollWheel(with event: NSEvent) {
        suppressHoverUntilMouseMoves()
        if hoveredRow != -1 {
            setHoveredRow(-1)
        }
        super.scrollWheel(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if ignoreHoverUntilMouseMoves {
            if let last = lastHoverPoint, hypot(point.x - last.x, point.y - last.y) < 2.5 {
                return
            }
            ignoreHoverUntilMouseMoves = false
        }
        lastHoverPoint = point
        let row = self.row(at: point)
        if row >= 0 && row < numberOfRows {
            setHoveredRow(row)
        } else {
            setHoveredRow(-1)
        }
    }

    override func mouseExited(with event: NSEvent) {
        lastHoverPoint = nil
        setHoveredRow(-1)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        guard row >= 0 && row < numberOfRows else {
            return nil
        }
        return onBuildContextMenu?(row)
    }

    private func setHoveredRow(_ newRow: Int) {
        guard newRow != hoveredRow else { return }
        let oldRow = hoveredRow
        hoveredRow = newRow

        if oldRow >= 0 && oldRow < numberOfRows,
           let oldRowView = rowView(atRow: oldRow, makeIfNecessary: false) as? ClipboardTableRowView {
            oldRowView.isHovered = false
        }
        if newRow >= 0 && newRow < numberOfRows,
           let newRowView = rowView(atRow: newRow, makeIfNecessary: false) as? ClipboardTableRowView {
            newRowView.isHovered = true
        }
    }
}

// MARK: - Custom Inset Rounded Pill Table Row View

final class ClipboardTableRowView: NSTableRowView {
    private let pillLayer = CALayer()

    var isHovered: Bool = false {
        didSet {
            if oldValue != isHovered {
                updatePillAppearance()
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        pillLayer.cornerRadius = 8
        pillLayer.cornerCurve = .continuous
        pillLayer.masksToBounds = true
        layer?.insertSublayer(pillLayer, at: 0)
        updatePillAppearance()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        isHovered = false
        updatePillAppearance()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillLayer.frame = bounds.insetBy(dx: 6, dy: 0.5)
        CATransaction.commit()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        // Handled cleanly by pillLayer with .continuous squircle corner curve.
    }

    override func drawBackground(in dirtyRect: NSRect) {
        // Transparent background so vibrancy shines through cleanly.
    }

    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override var isSelected: Bool {
        didSet {
            if oldValue != isSelected {
                updatePillAppearance()
                syncCellSelectionState()
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updatePillAppearance()
        syncCellSelectionState()
    }

    private func syncCellSelectionState() {
        for subview in subviews {
            if let cell = subview as? ClipboardRowCellView {
                cell.applySelectionStyle(isSelected)
            }
        }
    }

    private func updatePillAppearance() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        performWithEffectiveAppearance { isDark in
            if isSelected {
                pillLayer.backgroundColor = NSColor.controlAccentColor.cgColor
                pillLayer.borderWidth = 0.5
                pillLayer.borderColor = NSColor.white.withAlphaComponent(isDark ? 0.18 : 0.14).cgColor
            } else if isHovered {
                pillLayer.backgroundColor = (
                    isDark
                        ? NSColor.white.withAlphaComponent(0.08)
                        : NSColor.black.withAlphaComponent(0.045)
                ).cgColor
                pillLayer.borderWidth = 0
                pillLayer.borderColor = nil
            } else {
                pillLayer.backgroundColor = NSColor.clear.cgColor
                pillLayer.borderWidth = 0
                pillLayer.borderColor = nil
            }
        }
        CATransaction.commit()
    }
}

// MARK: - Rich Row Cell View

final class ClipboardRowCellView: NSTableCellView {
    static let textRowHeight: CGFloat = 34
    static let imageMaxHeight: CGFloat = 46
    static let imageMaxWidth: CGFloat = 144

    // Leading content indicators
    private let leadingContainer = NSView()
    private let leadingIconView = NSImageView()
    private let colorSwatchView = ClipboardColorSwatchView()

    // Text / File / URL / Color row labels
    private let textClusterStack = NSStackView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let inlineSubtitlePill = NSTextField(labelWithString: "")

    // Image row thumbnail + caption
    private let imageRowContainer = NSView()
    private let thumbnailContainer = NSView()
    private let thumbnailImageView = NSImageView()
    private let imageTitleLabel = NSTextField(labelWithString: "")
    private let imageMetaLabel = NSTextField(labelWithString: "")

    // Trailing origin & shortcut cluster
    private let trailingClusterStack = NSStackView()
    private let pinIconView = NSImageView()
    private let sourceAppIconPlate = NSView()
    private let sourceAppIconView = NSImageView()
    private let shortcutLabel = NSTextField(labelWithString: "")

    private var thumbWidthConstraint: NSLayoutConstraint!
    private var thumbHeightConstraint: NSLayoutConstraint!

    private var isRowSelected = false
    private var currentShortcutText: String = ""
    private var currentSearchQuery: String = ""
    private var currentTitleText: String = ""
    private var currentTitlePointSize: CGFloat = 13.0
    private var currentTitleIsMonospaced: Bool = false
    private var currentTitleBaseWeight: NSFont.Weight = .regular
    private var currentInlineSubtitleText: String = ""
    private var currentImageTitleText: String = ""
    private var currentSemantic: ClipboardSemanticContent = .text(flavor: .prose, charCount: 0, lineCount: 1)
    private var leadingIconIsTemplate = true
    private var leadingIconUsesAccentWhenUnselected = false
    private var sourceAppIconIsTemplate = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupViews()
    }

    required init?(coder: NSCoder) {
        nil
    }

    private func setupViews() {
        // 1. Trailing cluster: [pin.fill] [18x18 Plate -> 16x16 App Icon] [⇧⌘1]
        let pinConfig = NSImage.SymbolConfiguration(pointSize: 10.5, weight: .semibold)
        pinIconView.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "已固定")?
            .withSymbolConfiguration(pinConfig)
        pinIconView.imageScaling = .scaleProportionallyDown
        pinIconView.translatesAutoresizingMaskIntoConstraints = false

        sourceAppIconPlate.wantsLayer = true
        sourceAppIconPlate.layer?.cornerRadius = 4.5
        sourceAppIconPlate.layer?.cornerCurve = .continuous
        sourceAppIconPlate.layer?.masksToBounds = true
        sourceAppIconPlate.translatesAutoresizingMaskIntoConstraints = false

        sourceAppIconView.imageScaling = .scaleProportionallyUpOrDown
        sourceAppIconView.translatesAutoresizingMaskIntoConstraints = false
        sourceAppIconPlate.addSubview(sourceAppIconView)

        shortcutLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        shortcutLabel.alignment = .right
        shortcutLabel.lineBreakMode = .byClipping
        shortcutLabel.setContentHuggingPriority(.required, for: .horizontal)
        shortcutLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        shortcutLabel.translatesAutoresizingMaskIntoConstraints = false

        trailingClusterStack.orientation = .horizontal
        trailingClusterStack.alignment = .centerY
        trailingClusterStack.spacing = 6
        trailingClusterStack.addArrangedSubview(pinIconView)
        trailingClusterStack.addArrangedSubview(sourceAppIconPlate)
        trailingClusterStack.addArrangedSubview(shortcutLabel)
        trailingClusterStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingClusterStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingClusterStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trailingClusterStack)

        // 2. Leading 16x16 slot for non-image rows
        leadingContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leadingContainer)

        leadingIconView.imageScaling = .scaleProportionallyUpOrDown
        leadingIconView.translatesAutoresizingMaskIntoConstraints = false
        leadingContainer.addSubview(leadingIconView)

        colorSwatchView.cornerRadius = 4.5
        colorSwatchView.translatesAutoresizingMaskIntoConstraints = false
        leadingContainer.addSubview(colorSwatchView)

        // 3. Text cluster (title + optional inline subtitle)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.truncatesLastVisibleLine = true
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        inlineSubtitlePill.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        inlineSubtitlePill.lineBreakMode = .byTruncatingMiddle
        inlineSubtitlePill.maximumNumberOfLines = 1
        inlineSubtitlePill.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        inlineSubtitlePill.setContentHuggingPriority(.required, for: .horizontal)
        inlineSubtitlePill.translatesAutoresizingMaskIntoConstraints = false

        textClusterStack.orientation = .horizontal
        textClusterStack.alignment = .centerY
        textClusterStack.spacing = 7
        textClusterStack.addArrangedSubview(titleLabel)
        textClusterStack.addArrangedSubview(inlineSubtitlePill)
        textClusterStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textClusterStack)

        // 4. Image row container (thumbnail + two-line caption)
        imageRowContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageRowContainer)

        thumbnailContainer.wantsLayer = true
        thumbnailContainer.layer?.cornerRadius = 6
        thumbnailContainer.layer?.cornerCurve = .continuous
        thumbnailContainer.layer?.masksToBounds = true
        thumbnailContainer.layer?.borderWidth = 0.5
        thumbnailContainer.translatesAutoresizingMaskIntoConstraints = false
        imageRowContainer.addSubview(thumbnailContainer)

        thumbnailImageView.imageScaling = .scaleProportionallyUpOrDown
        thumbnailImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailContainer.addSubview(thumbnailImageView)

        imageTitleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        imageTitleLabel.lineBreakMode = .byTruncatingTail
        imageTitleLabel.maximumNumberOfLines = 1
        imageTitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        imageMetaLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        imageMetaLabel.lineBreakMode = .byTruncatingTail
        imageMetaLabel.maximumNumberOfLines = 1
        imageMetaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageMetaLabel.translatesAutoresizingMaskIntoConstraints = false

        let imageLabelsStack = NSStackView(views: [imageTitleLabel, imageMetaLabel])
        imageLabelsStack.orientation = .vertical
        imageLabelsStack.alignment = .leading
        imageLabelsStack.spacing = 2
        imageLabelsStack.translatesAutoresizingMaskIntoConstraints = false
        imageRowContainer.addSubview(imageLabelsStack)

        thumbWidthConstraint = thumbnailContainer.widthAnchor.constraint(equalToConstant: 72)
        thumbHeightConstraint = thumbnailContainer.heightAnchor.constraint(equalToConstant: Self.imageMaxHeight)

        NSLayoutConstraint.activate([
            // Trailing cluster
            trailingClusterStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -15),
            trailingClusterStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            pinIconView.widthAnchor.constraint(equalToConstant: 11),
            pinIconView.heightAnchor.constraint(equalToConstant: 11),

            sourceAppIconPlate.widthAnchor.constraint(equalToConstant: 18),
            sourceAppIconPlate.heightAnchor.constraint(equalToConstant: 18),

            sourceAppIconView.centerXAnchor.constraint(equalTo: sourceAppIconPlate.centerXAnchor),
            sourceAppIconView.centerYAnchor.constraint(equalTo: sourceAppIconPlate.centerYAnchor),
            sourceAppIconView.widthAnchor.constraint(equalToConstant: 16),
            sourceAppIconView.heightAnchor.constraint(equalToConstant: 16),

            // Leading icon / swatch
            leadingContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            leadingContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            leadingContainer.widthAnchor.constraint(equalToConstant: 16),
            leadingContainer.heightAnchor.constraint(equalToConstant: 16),

            leadingIconView.leadingAnchor.constraint(equalTo: leadingContainer.leadingAnchor),
            leadingIconView.trailingAnchor.constraint(equalTo: leadingContainer.trailingAnchor),
            leadingIconView.topAnchor.constraint(equalTo: leadingContainer.topAnchor),
            leadingIconView.bottomAnchor.constraint(equalTo: leadingContainer.bottomAnchor),

            colorSwatchView.leadingAnchor.constraint(equalTo: leadingContainer.leadingAnchor),
            colorSwatchView.trailingAnchor.constraint(equalTo: leadingContainer.trailingAnchor),
            colorSwatchView.topAnchor.constraint(equalTo: leadingContainer.topAnchor),
            colorSwatchView.bottomAnchor.constraint(equalTo: leadingContainer.bottomAnchor),

            // Text cluster
            textClusterStack.leadingAnchor.constraint(equalTo: leadingContainer.trailingAnchor, constant: 8),
            textClusterStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingClusterStack.leadingAnchor, constant: -10),
            textClusterStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            inlineSubtitlePill.widthAnchor.constraint(lessThanOrEqualToConstant: 184),

            // Image row container
            imageRowContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            imageRowContainer.trailingAnchor.constraint(lessThanOrEqualTo: trailingClusterStack.leadingAnchor, constant: -10),
            imageRowContainer.topAnchor.constraint(equalTo: topAnchor),
            imageRowContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            thumbnailContainer.leadingAnchor.constraint(equalTo: imageRowContainer.leadingAnchor),
            thumbnailContainer.centerYAnchor.constraint(equalTo: imageRowContainer.centerYAnchor),
            thumbWidthConstraint,
            thumbHeightConstraint,

            thumbnailImageView.leadingAnchor.constraint(equalTo: thumbnailContainer.leadingAnchor),
            thumbnailImageView.trailingAnchor.constraint(equalTo: thumbnailContainer.trailingAnchor),
            thumbnailImageView.topAnchor.constraint(equalTo: thumbnailContainer.topAnchor),
            thumbnailImageView.bottomAnchor.constraint(equalTo: thumbnailContainer.bottomAnchor),

            imageLabelsStack.leadingAnchor.constraint(equalTo: thumbnailContainer.trailingAnchor, constant: 9),
            imageLabelsStack.trailingAnchor.constraint(equalTo: imageRowContainer.trailingAnchor),
            imageLabelsStack.centerYAnchor.constraint(equalTo: imageRowContainer.centerYAnchor),
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        thumbnailImageView.image = nil
        leadingIconView.image = nil
        sourceAppIconView.image = nil
        colorSwatchView.parsedColor = nil
        titleLabel.stringValue = ""
        inlineSubtitlePill.stringValue = ""
        imageTitleLabel.stringValue = ""
        imageMetaLabel.stringValue = ""
        currentShortcutText = ""
        currentSearchQuery = ""
        currentTitleText = ""
        currentInlineSubtitleText = ""
        currentImageTitleText = ""
        shortcutLabel.stringValue = ""
        pinIconView.isHidden = true
    }

    func configure(
        record: ClipboardItemRecord,
        semantic: ClipboardSemanticContent,
        rowIndex: Int,
        searchQuery: String,
        thumbnail: NSImage?,
        sourceAppIcon: NSImage,
        fileIcon: NSImage?,
        isSelected: Bool
    ) {
        currentSemantic = semantic
        currentSearchQuery = searchQuery
        currentTitleText = ""
        currentInlineSubtitleText = ""
        currentImageTitleText = ""

        // Trailing cluster
        pinIconView.isHidden = !record.isPinned
        sourceAppIconView.image = sourceAppIcon
        sourceAppIconIsTemplate = sourceAppIcon.isTemplate

        if let badge = ClipboardFormatting.shortcutLabel(forRow: rowIndex) {
            currentShortcutText = badge
            shortcutLabel.isHidden = false
        } else {
            currentShortcutText = ""
            shortcutLabel.stringValue = ""
            shortcutLabel.isHidden = true
        }

        switch semantic {
        case .image:
            leadingContainer.isHidden = true
            textClusterStack.isHidden = true
            imageRowContainer.isHidden = false

            thumbnailImageView.image = thumbnail
            let size = ClipboardFormatting.thumbnailDisplaySize(
                record: record,
                image: thumbnail,
                maxWidth: Self.imageMaxWidth,
                maxHeight: Self.imageMaxHeight
            )
            thumbWidthConstraint.constant = size.width
            thumbHeightConstraint.constant = size.height

            let ocrText = record.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !ocrText.isEmpty {
                let collapsedOCR = ClipboardFormatting.collapseWhitespace(ocrText)
                currentImageTitleText = ClipboardFormatting.searchWindowedPreview(
                    collapsedOCR,
                    query: searchQuery,
                    visibleLeadThreshold: 11,
                    leadContextChars: 6
                )
            } else {
                currentImageTitleText = "图像截图"
            }
            if let meta = ClipboardFormatting.imageMetadataSummary(for: record) {
                imageMetaLabel.stringValue = meta
                imageMetaLabel.isHidden = false
            } else {
                imageMetaLabel.stringValue = ""
                imageMetaLabel.isHidden = true
            }

        case .color(let color):
            imageRowContainer.isHidden = true
            thumbnailImageView.image = nil
            leadingContainer.isHidden = false
            textClusterStack.isHidden = false

            leadingIconView.isHidden = true
            colorSwatchView.isHidden = false
            colorSwatchView.parsedColor = color

            currentTitlePointSize = 12.5
            currentTitleIsMonospaced = true
            currentTitleBaseWeight = .medium
            titleLabel.lineBreakMode = .byTruncatingTail
            currentTitleText = color.rawText
            currentInlineSubtitleText = color.compactRGBBadge
            inlineSubtitlePill.isHidden = false

        case .timestamp(let ts):
            imageRowContainer.isHidden = true
            thumbnailImageView.image = nil
            leadingContainer.isHidden = false
            textClusterStack.isHidden = false

            colorSwatchView.isHidden = true
            leadingIconView.isHidden = false
            let clockConfig = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
            leadingIconView.image = NSImage(systemSymbolName: "clock", accessibilityDescription: "时间戳")?
                .withSymbolConfiguration(clockConfig)
            leadingIconIsTemplate = true
            leadingIconUsesAccentWhenUnselected = true

            currentTitlePointSize = 12.5
            currentTitleIsMonospaced = true
            currentTitleBaseWeight = .medium
            titleLabel.lineBreakMode = .byTruncatingTail
            currentTitleText = ts.rawText
            currentInlineSubtitleText = ts.localFormattedString
            inlineSubtitlePill.isHidden = false

        case .jwt(let jwt):
            imageRowContainer.isHidden = true
            thumbnailImageView.image = nil
            leadingContainer.isHidden = false
            textClusterStack.isHidden = false

            colorSwatchView.isHidden = true
            leadingIconView.isHidden = false
            let keyConfig = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            leadingIconView.image = (
                NSImage(systemSymbolName: "key.horizontal", accessibilityDescription: "JWT 令牌")
                ?? NSImage(systemSymbolName: "key", accessibilityDescription: "JWT 令牌")
            )?.withSymbolConfiguration(keyConfig)
            leadingIconIsTemplate = true
            leadingIconUsesAccentWhenUnselected = true

            currentTitlePointSize = 12.5
            currentTitleIsMonospaced = true
            currentTitleBaseWeight = .regular
            titleLabel.lineBreakMode = .byTruncatingMiddle
            currentTitleText = jwt.rawText
            currentInlineSubtitleText = jwt.compactRowSubtitle()
            inlineSubtitlePill.isHidden = false

        case .file:
            imageRowContainer.isHidden = true
            thumbnailImageView.image = nil
            leadingContainer.isHidden = false
            textClusterStack.isHidden = false

            colorSwatchView.isHidden = true
            leadingIconView.isHidden = false
            leadingIconView.image = fileIcon
            leadingIconIsTemplate = fileIcon?.isTemplate ?? false
            leadingIconUsesAccentWhenUnselected = false

            currentTitlePointSize = 13.0
            currentTitleIsMonospaced = false
            currentTitleBaseWeight = .regular
            titleLabel.lineBreakMode = .byTruncatingMiddle
            currentTitleText = ClipboardFormatting.singleLinePreview(for: record, semantic: semantic)

            if let sub = ClipboardFormatting.rowInlineSubtitle(for: record, semantic: semantic) {
                currentInlineSubtitleText = sub
                inlineSubtitlePill.isHidden = false
            } else {
                currentInlineSubtitleText = ""
                inlineSubtitlePill.stringValue = ""
                inlineSubtitlePill.isHidden = true
            }

        case .url:
            imageRowContainer.isHidden = true
            thumbnailImageView.image = nil
            leadingContainer.isHidden = false
            textClusterStack.isHidden = false

            colorSwatchView.isHidden = true
            leadingIconView.isHidden = false
            let linkConfig = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
            leadingIconView.image = NSImage(systemSymbolName: "link", accessibilityDescription: "链接")?
                .withSymbolConfiguration(linkConfig)
            leadingIconIsTemplate = true
            leadingIconUsesAccentWhenUnselected = true

            currentTitlePointSize = 13.0
            currentTitleIsMonospaced = false
            currentTitleBaseWeight = .regular
            titleLabel.lineBreakMode = .byTruncatingMiddle
            currentTitleText = ClipboardFormatting.singleLinePreview(for: record, semantic: semantic)
            currentInlineSubtitleText = ""
            inlineSubtitlePill.stringValue = ""
            inlineSubtitlePill.isHidden = true

        case .text(let flavor, _, _):
            imageRowContainer.isHidden = true
            thumbnailImageView.image = nil
            leadingContainer.isHidden = false
            textClusterStack.isHidden = false

            colorSwatchView.isHidden = true
            leadingIconView.isHidden = false
            let symName = flavor.isMonospaced ? "chevron.left.forwardslash.chevron.right" : "text.alignleft"
            let symConfig = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
            leadingIconView.image = NSImage(systemSymbolName: symName, accessibilityDescription: flavor.badgeTitle)?
                .withSymbolConfiguration(symConfig)
            leadingIconIsTemplate = true
            leadingIconUsesAccentWhenUnselected = false

            currentTitlePointSize = flavor.isMonospaced ? 12.5 : 13.0
            currentTitleIsMonospaced = flavor.isMonospaced
            currentTitleBaseWeight = .regular
            titleLabel.lineBreakMode = .byTruncatingTail
            let basePreview = ClipboardFormatting.singleLinePreview(for: record, semantic: semantic)
            currentTitleText = ClipboardFormatting.searchWindowedPreview(
                basePreview,
                query: searchQuery,
                visibleLeadThreshold: 18,
                leadContextChars: 10
            )
            currentInlineSubtitleText = ""
            inlineSubtitlePill.stringValue = ""
            inlineSubtitlePill.isHidden = true
        }

        applySelectionStyle(isSelected)
    }

    func applySelectionStyle(_ selected: Bool) {
        isRowSelected = selected
        colorSwatchView.isOnSelectedRow = selected

        performWithEffectiveAppearance { isDark in
            let shortcutColor: NSColor = selected
                ? NSColor.white.withAlphaComponent(0.88)
                : .tertiaryLabelColor
            if !currentShortcutText.isEmpty {
                shortcutLabel.attributedStringValue = NSAttributedString(
                    string: currentShortcutText,
                    attributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular),
                        .foregroundColor: shortcutColor,
                        .kern: 0.65,
                    ]
                )
            }

            if selected {
                imageMetaLabel.textColor = NSColor.white.withAlphaComponent(0.80)
                pinIconView.contentTintColor = NSColor.white.withAlphaComponent(0.96)

                if leadingIconIsTemplate {
                    leadingIconView.contentTintColor = NSColor.white.withAlphaComponent(0.92)
                } else {
                    leadingIconView.contentTintColor = nil
                }

                if sourceAppIconIsTemplate {
                    sourceAppIconView.contentTintColor = NSColor.white.withAlphaComponent(0.90)
                    sourceAppIconPlate.layer?.backgroundColor = NSColor.clear.cgColor
                    sourceAppIconPlate.layer?.borderWidth = 0
                } else {
                    sourceAppIconView.contentTintColor = nil
                    sourceAppIconPlate.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.24).cgColor
                    sourceAppIconPlate.layer?.borderWidth = 0.5
                    sourceAppIconPlate.layer?.borderColor = NSColor.white.withAlphaComponent(0.38).cgColor
                }

                thumbnailContainer.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
                thumbnailContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.62).cgColor
            } else {
                imageMetaLabel.textColor = .secondaryLabelColor
                pinIconView.contentTintColor = .controlAccentColor

                if leadingIconIsTemplate {
                    leadingIconView.contentTintColor = leadingIconUsesAccentWhenUnselected
                        ? .controlAccentColor
                        : .secondaryLabelColor
                } else {
                    leadingIconView.contentTintColor = nil
                }

                if sourceAppIconIsTemplate {
                    sourceAppIconView.contentTintColor = .secondaryLabelColor
                } else {
                    sourceAppIconView.contentTintColor = nil
                }
                sourceAppIconPlate.layer?.backgroundColor = NSColor.clear.cgColor
                sourceAppIconPlate.layer?.borderWidth = 0
                sourceAppIconPlate.layer?.borderColor = nil

                thumbnailContainer.layer?.backgroundColor = (
                    isDark
                        ? NSColor.white.withAlphaComponent(0.06)
                        : NSColor.black.withAlphaComponent(0.035)
                ).cgColor
                thumbnailContainer.layer?.borderColor = (
                    isDark
                        ? NSColor.white.withAlphaComponent(0.18)
                        : NSColor.black.withAlphaComponent(0.12)
                ).cgColor
            }

            applyHighlightedRowLabels(selected: selected, isDark: isDark)
        }
    }

    private func applyHighlightedRowLabels(selected: Bool, isDark: Bool) {
        // 1. Primary title label (non-image rows)
        if !currentTitleText.isEmpty {
            if let highlighted = ClipboardFormatting.makeHighlightedRowAttributedString(
                text: currentTitleText,
                query: currentSearchQuery,
                pointSize: currentTitlePointSize,
                isMonospaced: currentTitleIsMonospaced,
                baseWeight: currentTitleBaseWeight,
                lineBreakMode: titleLabel.lineBreakMode,
                baseUnselectedColor: .labelColor,
                isSelected: selected,
                isDark: isDark
            ) {
                titleLabel.attributedStringValue = highlighted
            } else {
                titleLabel.font = currentTitleIsMonospaced
                    ? NSFont.monospacedSystemFont(ofSize: currentTitlePointSize, weight: currentTitleBaseWeight)
                    : NSFont.systemFont(ofSize: currentTitlePointSize, weight: currentTitleBaseWeight)
                titleLabel.textColor = selected ? .white : .labelColor
                titleLabel.stringValue = currentTitleText
            }
        }

        // 2. Inline subtitle pill (color RGB / single-file size)
        if !currentInlineSubtitleText.isEmpty {
            if let highlightedSub = ClipboardFormatting.makeHighlightedRowAttributedString(
                text: currentInlineSubtitleText,
                query: currentSearchQuery,
                pointSize: 11.0,
                isMonospaced: true,
                baseWeight: .regular,
                lineBreakMode: .byTruncatingMiddle,
                baseUnselectedColor: .secondaryLabelColor,
                isSelected: selected,
                isDark: isDark
            ) {
                inlineSubtitlePill.attributedStringValue = highlightedSub
            } else {
                inlineSubtitlePill.font = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .regular)
                inlineSubtitlePill.textColor = selected
                    ? NSColor.white.withAlphaComponent(0.78)
                    : .secondaryLabelColor
                inlineSubtitlePill.stringValue = currentInlineSubtitleText
            }
        }

        // 3. Image / OCR primary caption label
        if !currentImageTitleText.isEmpty {
            if let highlightedOCR = ClipboardFormatting.makeHighlightedRowAttributedString(
                text: currentImageTitleText,
                query: currentSearchQuery,
                pointSize: 12.5,
                isMonospaced: false,
                baseWeight: .medium,
                lineBreakMode: .byTruncatingTail,
                baseUnselectedColor: .labelColor,
                isSelected: selected,
                isDark: isDark
            ) {
                imageTitleLabel.attributedStringValue = highlightedOCR
            } else {
                imageTitleLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
                imageTitleLabel.textColor = selected ? .white : .labelColor
                imageTitleLabel.stringValue = currentImageTitleText
            }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySelectionStyle(isRowSelected)
    }
}

// MARK: - Raycast / Maccy Footer Status & Keycap Hint Bar (26pt)

final class ClipboardFooterBarView: NSView {
    private let topHairline = ClipboardHairlineView()
    private let countLabel = NSTextField(labelWithString: "0 项")
    private let hintsStack = NSStackView()
    private let saveHintView = ClipboardFooterHintItemView(keys: "⌘S", title: "另存")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        self.toolTip = "快捷键：↵ 粘贴 · ⌥↵ 纯文本 · ⌘C 仅复制 · ⌘S 另存为… · ⌥D 贴图 · ⌥P 固定 · ⌘1–5 筛选 · ⌘, 设置"

        topHairline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(topHairline)

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        countLabel.textColor = .secondaryLabelColor
        countLabel.lineBreakMode = .byClipping
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countLabel)

        saveHintView.isHidden = true
        let hintViews: [NSView] = [
            ClipboardFooterHintItemView(keys: "↵", title: "粘贴"),
            ClipboardFooterHintItemView(keys: "⌥↵", title: "纯文本"),
            ClipboardFooterHintItemView(keys: "⌥D", title: "贴图"),
            ClipboardFooterHintItemView(keys: "⌥P", title: "固定"),
            saveHintView,
            ClipboardFooterHintItemView(keys: "⌘\\", title: "预览"),
        ]

        hintsStack.setViews(hintViews, in: .leading)
        hintsStack.orientation = .horizontal
        hintsStack.alignment = .centerY
        hintsStack.spacing = 8
        hintsStack.detachesHiddenViews = true
        hintsStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hintsStack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 26),

            topHairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            topHairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            topHairline.topAnchor.constraint(equalTo: topAnchor),
            topHairline.heightAnchor.constraint(equalToConstant: 0.5),

            countLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            countLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0.5),

            hintsStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            hintsStack.leadingAnchor.constraint(greaterThanOrEqualTo: countLabel.trailingAnchor, constant: 10),
            hintsStack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 0.5),
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func updateCount(displayed: Int, totalBeforeFilter: Int, isFiltered: Bool) {
        if isFiltered && displayed != totalBeforeFilter {
            countLabel.stringValue = "\(displayed) / \(totalBeforeFilter) 项"
        } else {
            countLabel.stringValue = "\(displayed) 项"
        }
    }

    func setExpandedMode(_ expanded: Bool) {
        saveHintView.isHidden = !expanded
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        performWithEffectiveAppearance { isDark in
            layer?.backgroundColor = (
                isDark
                    ? NSColor.white.withAlphaComponent(0.022)
                    : NSColor.black.withAlphaComponent(0.018)
            ).cgColor
        }
    }
}

private final class ClipboardFooterHintItemView: NSView {
    private let keysText: String
    private let keycapBox = NSView()
    private let keycapLabel = NSTextField(labelWithString: "")
    private let actionLabel = NSTextField(labelWithString: "")

    init(keys: String, title: String) {
        self.keysText = keys
        super.init(frame: .zero)

        keycapBox.wantsLayer = true
        keycapBox.layer?.cornerRadius = 3.5
        keycapBox.layer?.cornerCurve = .continuous
        keycapBox.layer?.masksToBounds = true
        keycapBox.layer?.borderWidth = 0.5
        keycapBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keycapBox)

        keycapLabel.alignment = .center
        keycapLabel.lineBreakMode = .byClipping
        keycapLabel.setContentHuggingPriority(.required, for: .horizontal)
        keycapLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        keycapLabel.translatesAutoresizingMaskIntoConstraints = false
        keycapBox.addSubview(keycapLabel)

        actionLabel.stringValue = title
        actionLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        actionLabel.textColor = .secondaryLabelColor
        actionLabel.lineBreakMode = .byClipping
        actionLabel.setContentHuggingPriority(.required, for: .horizontal)
        actionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(actionLabel)

        NSLayoutConstraint.activate([
            keycapBox.leadingAnchor.constraint(equalTo: leadingAnchor),
            keycapBox.centerYAnchor.constraint(equalTo: centerYAnchor),
            keycapBox.heightAnchor.constraint(equalToConstant: 15.5),
            keycapBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 15.5),

            keycapLabel.leadingAnchor.constraint(equalTo: keycapBox.leadingAnchor, constant: 4.5),
            keycapLabel.trailingAnchor.constraint(equalTo: keycapBox.trailingAnchor, constant: -4.5),
            keycapLabel.centerYAnchor.constraint(equalTo: keycapBox.centerYAnchor),

            actionLabel.leadingAnchor.constraint(equalTo: keycapBox.trailingAnchor, constant: 3.5),
            actionLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            topAnchor.constraint(equalTo: keycapBox.topAnchor),
            bottomAnchor.constraint(equalTo: keycapBox.bottomAnchor),
        ])

        updateAppearance()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        performWithEffectiveAppearance { isDark in
            let kernVal: CGFloat = keysText.count > 1 ? 0.8 : 0.0
            keycapLabel.attributedStringValue = NSAttributedString(
                string: keysText,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
                    .foregroundColor: NSColor.secondaryLabelColor,
                    .kern: kernVal,
                ]
            )
            if isDark {
                keycapBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.085).cgColor
                keycapBox.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
            } else {
                keycapBox.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.048).cgColor
                keycapBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.10).cgColor
            }
        }
    }
}
