import AppKit
import Carbon.HIToolbox
import ClipPinCore
import SwiftUI

struct ShortcutRecorderView: NSViewRepresentable {
    let target: ShortcutTarget
    let combo: KeyCombo
    @Binding var isRecording: Bool
    var conflictReason: String? = nil
    let validate: (KeyCombo) -> Bool
    let onComboChanged: (KeyCombo) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderControl {
        let control = ShortcutRecorderControl()
        updateNSView(control, context: context)
        return control
    }

    func updateNSView(_ nsView: ShortcutRecorderControl, context: Context) {
        nsView.modifiersOnly = target == .local(.pinDragExport)
        nsView.isGlobal = target.isGlobal
        nsView.validate = validate
        nsView.onComboChanged = onComboChanged
        nsView.onRecordingChanged = { recording in
            DispatchQueue.main.async {
                if self.isRecording != recording {
                    self.isRecording = recording
                }
            }
        }
        nsView.update(
            actionTitle: target.title,
            combo: combo,
            isRecording: isRecording,
            conflictReason: conflictReason
        )
    }
}

final class ShortcutRecorderControl: NSView {
    var modifiersOnly = false
    var isGlobal = true
    var validate: ((KeyCombo) -> Bool)?
    private var pendingModifiers: NSEvent.ModifierFlags = []
    var onComboChanged: ((KeyCombo) -> Void)?
    var onRecordingChanged: ((Bool) -> Void)?

    private var actionTitle: String = "快捷键"
    private var currentCombo: KeyCombo = .disabled()
    private var conflictReason: String?
    private var isRecording: Bool = false
    private var isHovered: Bool = false
    private var isClearHovered: Bool = false
    private var trackingAreaRef: NSTrackingArea?
    private var localKeyMonitor: Any?

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 120, height: 28) }

    private var showsInlineClearButton: Bool {
        isHovered && !isRecording && !currentCombo.isDisabled
    }

    private var clearButtonRect: NSRect {
        let size: CGFloat = 15
        return NSRect(
            x: bounds.maxX - size - 6.5,
            y: bounds.midY - size / 2,
            width: size,
            height: size
        )
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopMonitoring()
    }

    func update(actionTitle: String, combo: KeyCombo, isRecording: Bool, conflictReason: String?) {
        let changed = (self.actionTitle != actionTitle)
            || (currentCombo != combo)
            || (self.isRecording != isRecording)
            || (self.conflictReason != conflictReason)
        self.actionTitle = actionTitle
        currentCombo = combo
        self.conflictReason = conflictReason

        if self.isRecording != isRecording {
            self.isRecording = isRecording
            if isRecording {
                window?.makeFirstResponder(self)
                startMonitoring()
            } else {
                stopMonitoring()
            }
        }

        refreshToolTip()
        if changed {
            needsDisplay = true
        }
    }

    private func refreshToolTip() {
        if let reason = conflictReason, !reason.isEmpty {
            toolTip = "冲突：\(reason)\n点击重新录制组合键（Esc 取消，⌫ 停用）"
        } else if currentCombo.isDisabled {
            toolTip = "点击设置快捷键（Esc 取消）"
        } else {
            toolTip = "点击录制新快捷键（Esc 取消，⌫ 或悬停点击 × 停用）"
        }
    }

    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .button
    }

    override func accessibilityLabel() -> String? {
        let valueText = isRecording
            ? "正在录制，按下组合键"
            : (currentCombo.isDisabled ? "未绑定" : currentCombo.displayString)
        if let reason = conflictReason, !reason.isEmpty {
            return "\(actionTitle) 快捷键：\(valueText)（冲突：\(reason)）"
        }
        return "\(actionTitle) 快捷键：\(valueText)"
    }

    override func accessibilityPerformPress() -> Bool {
        setRecording(!isRecording)
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        updateClearHoverState(with: event)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        updateClearHoverState(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isClearHovered = false
        needsDisplay = true
    }

    private func updateClearHoverState(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hoveringClear = showsInlineClearButton && clearButtonRect.insetBy(dx: -2, dy: -2).contains(pt)
        if hoveringClear != isClearHovered {
            isClearHovered = hoveringClear
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if showsInlineClearButton && clearButtonRect.insetBy(dx: -2, dy: -2).contains(pt) {
            let disabled = KeyCombo.disabled()
            currentCombo = disabled
            isClearHovered = false
            setRecording(false)
            needsDisplay = true
            onComboChanged?(disabled)
            return
        }
        setRecording(!isRecording)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isRecording {
            handleRecordedKeyEvent(event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func resignFirstResponder() -> Bool {
        if isRecording {
            setRecording(false)
        }
        return super.resignFirstResponder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil && isRecording {
            setRecording(false)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let outerRect = bounds.insetBy(dx: 1, dy: 1)
        let outerPath = NSBezierPath(roundedRect: outerRect, xRadius: 7.5, yRadius: 7.5)

        let hasConflict = (conflictReason != nil && !currentCombo.isDisabled)

        let slotBg: NSColor
        let slotBorder: NSColor

        if isRecording {
            slotBg = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.20 : 0.11)
            slotBorder = NSColor.controlAccentColor
        } else if hasConflict {
            slotBg = NSColor.systemOrange.withAlphaComponent(isDark ? 0.11 : 0.06)
            slotBorder = NSColor.systemOrange.withAlphaComponent(isHovered ? 0.78 : 0.52)
        } else if isHovered {
            slotBg = isDark
                ? NSColor(white: 1.0, alpha: 0.08)
                : NSColor(white: 0.0, alpha: 0.045)
            slotBorder = isDark
                ? NSColor(white: 1.0, alpha: 0.24)
                : NSColor(white: 0.0, alpha: 0.20)
        } else {
            slotBg = isDark
                ? NSColor(white: 1.0, alpha: 0.045)
                : NSColor(white: 0.0, alpha: 0.028)
            slotBorder = isDark
                ? NSColor(white: 1.0, alpha: 0.12)
                : NSColor(white: 0.0, alpha: 0.10)
        }

        slotBg.setFill()
        outerPath.fill()
        slotBorder.setStroke()
        outerPath.lineWidth = isRecording ? 1.5 : 0.85
        outerPath.stroke()

        if isRecording {
            drawCenteredPrompt(modifiersOnly ? "按下并松开修饰键…" : "按下快捷键…", color: .controlAccentColor, weight: .semibold)
            return
        }

        if currentCombo.isDisabled {
            drawCenteredPrompt(
                isHovered ? "点击录制…" : "未绑定",
                color: isHovered ? .secondaryLabelColor : .tertiaryLabelColor,
                weight: .regular
            )
            return
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.labelColor,
            .kern: 1.0
        ]
        let label = currentCombo.displayString as NSString
        let size = label.size(withAttributes: attrs)
        let maxX = showsInlineClearButton ? clearButtonRect.minX - 4 : bounds.maxX - 4
        let x = min(bounds.midX - size.width / 2, maxX - size.width)
        label.draw(at: NSPoint(x: x.rounded(), y: round(bounds.midY - size.height / 2)), withAttributes: attrs)

        if showsInlineClearButton {
            drawInlineClearButton(isDark: isDark)
        }
    }

    private func drawCenteredPrompt(_ text: String, color: NSColor, weight: NSFont.Weight) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: weight),
            .foregroundColor: color
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let pt = NSPoint(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2 + 0.5
        )
        (text as NSString).draw(at: pt, withAttributes: attrs)
    }

    private func drawInlineClearButton(isDark: Bool) {
        let rect = clearButtonRect
        let circle = NSBezierPath(ovalIn: rect)
        let fill: NSColor
        let crossColor: NSColor
        if isClearHovered {
            fill = isDark ? NSColor(white: 1.0, alpha: 0.28) : NSColor(white: 0.0, alpha: 0.22)
            crossColor = .labelColor
        } else {
            fill = isDark ? NSColor(white: 1.0, alpha: 0.14) : NSColor(white: 0.0, alpha: 0.10)
            crossColor = .secondaryLabelColor
        }
        fill.setFill()
        circle.fill()

        let d: CGFloat = 2.8
        let cross = NSBezierPath()
        cross.move(to: NSPoint(x: rect.midX - d, y: rect.midY - d))
        cross.line(to: NSPoint(x: rect.midX + d, y: rect.midY + d))
        cross.move(to: NSPoint(x: rect.midX - d, y: rect.midY + d))
        cross.line(to: NSPoint(x: rect.midX + d, y: rect.midY - d))
        cross.lineWidth = 1.35
        cross.lineCapStyle = .round
        crossColor.setStroke()
        cross.stroke()
    }

    private func setRecording(_ recording: Bool) {
        guard isRecording != recording else { return }
        isRecording = recording
        if recording {
            window?.makeFirstResponder(self)
            startMonitoring()
        } else {
            stopMonitoring()
        }
        needsDisplay = true
        onRecordingChanged?(recording)
    }

    private func startMonitoring() {
        stopMonitoring()
        let mask: NSEvent.EventTypeMask = modifiersOnly ? [.flagsChanged, .keyDown] : .keyDown
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self, self.isRecording, let window = self.window,
                  event.window === window || (event.window == nil && window.isKeyWindow) else { return event }
            if event.type == .flagsChanged {
                let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
                if flags.isEmpty && !self.pendingModifiers.isEmpty {
                    let combo = KeyCombo.modifiersOnly(self.pendingModifiers)
                    self.pendingModifiers = []
                    self.accept(combo)
                } else if flags.isSuperset(of: self.pendingModifiers) {
                    self.pendingModifiers = flags
                }
                return event
            }
            self.handleRecordedKeyEvent(event)
            return nil
        }
    }

    private func stopMonitoring() {
        pendingModifiers = []
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func handleRecordedKeyEvent(_ event: NSEvent) {
        let keyCode = UInt32(event.keyCode)
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])

        // Esc cancels recording without modifying current shortcut.
        if Int(keyCode) == kVK_Escape && flags.isEmpty {
            setRecording(false)
            return
        }

        // Delete/Backspace without modifiers clears/disables the shortcut.
        if (Int(keyCode) == kVK_Delete || Int(keyCode) == kVK_ForwardDelete) && flags.isEmpty {
            let disabled = KeyCombo.disabled()
            currentCombo = disabled
            setRecording(false)
            onComboChanged?(disabled)
            return
        }

        if modifiersOnly {
            pendingModifiers = []
            NSSound.beep()
            return
        }

        let carbonMods = KeyCombo.carbonModifiers(from: flags)
        guard !isGlobal || carbonMods != 0 || KeyCombo.isFunctionKey(keyCode) else {
            NSSound.beep()
            return
        }
        let code = isGlobal ? keyCode : KeyCombo.canonicalKeyCode(keyCode)
        accept(KeyCombo(keyCode: code, carbonModifiers: carbonMods))
    }

    private func accept(_ combo: KeyCombo) {
        guard validate?(combo) != false else {
            NSSound.beep()
            return
        }
        currentCombo = combo
        setRecording(false)
        onComboChanged?(combo)
    }
}
