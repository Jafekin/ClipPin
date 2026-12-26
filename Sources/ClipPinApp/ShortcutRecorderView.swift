import AppKit
import Carbon.HIToolbox
import ClipPinCore
import SwiftUI

struct ShortcutRecorderView: NSViewRepresentable {
    let combo: KeyCombo
    @Binding var isRecording: Bool
    let onComboChanged: (KeyCombo) -> Void

    func makeNSView(context: Context) -> ShortcutRecorderControl {
        let control = ShortcutRecorderControl()
        control.onComboChanged = onComboChanged
        control.onRecordingChanged = { recording in
            DispatchQueue.main.async {
                if self.isRecording != recording {
                    self.isRecording = recording
                }
            }
        }
        control.update(combo: combo, isRecording: isRecording)
        return control
    }

    func updateNSView(_ nsView: ShortcutRecorderControl, context: Context) {
        nsView.onComboChanged = onComboChanged
        nsView.onRecordingChanged = { recording in
            DispatchQueue.main.async {
                if self.isRecording != recording {
                    self.isRecording = recording
                }
            }
        }
        nsView.update(combo: combo, isRecording: isRecording)
    }
}

final class ShortcutRecorderControl: NSView {
    var onComboChanged: ((KeyCombo) -> Void)?
    var onRecordingChanged: ((Bool) -> Void)?

    private var currentCombo: KeyCombo = .disabled()
    private var isRecording: Bool = false
    private var isHovered: Bool = false
    private var trackingAreaRef: NSTrackingArea?
    private var localKeyMonitor: Any?

    override var acceptsFirstResponder: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 118, height: 28) }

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

    func update(combo: KeyCombo, isRecording: Bool) {
        let changed = (currentCombo != combo) || (self.isRecording != isRecording)
        currentCombo = combo

        if self.isRecording != isRecording {
            self.isRecording = isRecording
            if isRecording {
                window?.makeFirstResponder(self)
                startMonitoring()
            } else {
                stopMonitoring()
            }
        }

        if changed {
            needsDisplay = true
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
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

    override func mouseDown(with event: NSEvent) {
        setRecording(!isRecording)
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
        let rect = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7)

        let bgColor: NSColor
        let borderColor: NSColor
        let textColor: NSColor

        if isRecording {
            bgColor = NSColor.controlAccentColor.withAlphaComponent(0.14)
            borderColor = NSColor.controlAccentColor
            textColor = NSColor.controlAccentColor
        } else if isHovered {
            bgColor = NSColor.controlBackgroundColor
            borderColor = NSColor.labelColor.withAlphaComponent(0.32)
            textColor = currentCombo.isDisabled ? .secondaryLabelColor : .labelColor
        } else {
            bgColor = NSColor.controlBackgroundColor.withAlphaComponent(0.85)
            borderColor = NSColor.separatorColor.withAlphaComponent(0.9)
            textColor = currentCombo.isDisabled ? .secondaryLabelColor : .labelColor
        }

        bgColor.setFill()
        path.fill()
        borderColor.setStroke()
        path.lineWidth = isRecording ? 1.5 : 1.0
        path.stroke()

        let title: String
        let font: NSFont
        if isRecording {
            title = "按下快捷键…"
            font = .systemFont(ofSize: 12, weight: .medium)
        } else if currentCombo.isDisabled {
            title = "未设置"
            font = .systemFont(ofSize: 12, weight: .regular)
        } else {
            title = currentCombo.displayString
            font = .monospacedSystemFont(ofSize: 12.5, weight: .semibold)
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let size = (title as NSString).size(withAttributes: attrs)
        let drawPoint = NSPoint(
            x: rect.midX - size.width / 2,
            y: rect.midY - size.height / 2 + 0.5
        )
        (title as NSString).draw(at: drawPoint, withAttributes: attrs)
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
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            self.handleRecordedKeyEvent(event)
            return nil
        }
    }

    private func stopMonitoring() {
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

        // Require at least one modifier key (or F1–F12) so plain typing keys are never hijacked globally.
        let carbonMods = KeyCombo.carbonModifiers(from: flags)
        guard carbonMods != 0 || KeyCombo.isFunctionKey(keyCode) else {
            NSSound.beep()
            return
        }

        let newCombo = KeyCombo(keyCode: keyCode, carbonModifiers: carbonMods)
        currentCombo = newCombo
        setRecording(false)
        onComboChanged?(newCombo)
    }
}
