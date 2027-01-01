import AppKit
import Testing
@testable import ClipPinAnnotation
@testable import ClipPinClipboard
@testable import ClipPinPinning

/// Pasting from history posts ⌘V right after the history panel closes. macOS delivers it to
/// whichever window holds the keyboard, so closing the panel must not hand that to a pin.
///
/// AppKit only picks a new key window while the app's event loop is running, so each test runs
/// `NSApp`. That changes the whole process, hence the exit tests: each body gets its own process.
struct ClipboardPanelFocusTests {
    @Test("Closing clipboard history does not give the keyboard to a visible pin")
    func visiblePinStaysUnfocused() async {
        await #expect(processExitsWith: .success) {
            await whileAppRuns {
                let pin = makePin()
                pin.orderFrontRegardless()
                let history = makeHistory()
                history.makeKeyAndOrderFront(nil)
                #expect(history.isKeyWindow)
                history.orderOut(nil)
                #expect(NSApp.keyWindow == nil)

                pin.makeKey()
                #expect(pin.isKeyWindow, "A pin still takes the keyboard when asked to")
            }
        }
    }

    /// A pin can be on screen without anyone seeing it or being able to click it, for example when
    /// it is too large for the window server to draw.
    @Test("Closing clipboard history does not give the keyboard to an invisible, click-through pin")
    func invisiblePinStaysUnfocused() async {
        await #expect(processExitsWith: .success) {
            await whileAppRuns {
                let pin = makePin()
                pin.ignoresMouseEvents = true
                pin.orderFrontRegardless()
                let center = NSPoint(x: pin.frame.midX, y: pin.frame.midY)
                #expect(pin.isVisible)
                #expect(pin.alphaValue == 0)
                #expect(NSWindow.windowNumber(at: center, belowWindowWithWindowNumber: 0) != pin.windowNumber)

                let history = makeHistory()
                history.makeKeyAndOrderFront(nil)
                #expect(history.isKeyWindow)
                history.orderOut(nil)
                #expect(NSApp.keyWindow == nil)
            }
        }
    }

    @Test("Closing clipboard history does not give the keyboard to a visible annotation toolbar")
    func visibleToolbarStaysUnfocused() async {
        await #expect(processExitsWith: .success) {
            await whileAppRuns {
                guard let image = CGContext(
                    data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )?.makeImage() else {
                    Issue.record("Could not create the annotated image")
                    return
                }
                let session = AnnotationSessionController(baseImage: image, dpiScale: 1, showCaptureActions: false)
                let toolbar = PinToolbarPanel(toolbarView: session.toolbarView)
                toolbar.alphaValue = 0
                toolbar.orderFrontRegardless()
                let history = makeHistory()
                history.makeKeyAndOrderFront(nil)
                #expect(history.isKeyWindow)
                history.orderOut(nil)
                #expect(NSApp.keyWindow == nil)
            }
        }
    }

    @Test("Dismissing history returns the keyboard to the pin that had it")
    func dismissingReturnsFocusToPreviousPin() async {
        await #expect(processExitsWith: .success) {
            await whileAppRuns {
                let pin = makePin()
                pin.makeKeyAndOrderFront(nil)
                let otherPin = makePin()
                otherPin.orderFrontRegardless()
                let history = makeHistory()
                history.makeKeyAndOrderFront(nil)
                history.orderOut(nil)
                #expect(NSApp.keyWindow === pin)
            }
        }
    }

    @Test("Pasting returns the keyboard to a focused pin only while its text is being edited")
    func pastingReturnsFocusOnlyToEditedText() async {
        await #expect(processExitsWith: .success) {
            await whileAppRuns {
                let pin = makePin()
                let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: 120, height: 40))
                pin.contentView?.addSubview(editor)
                let history = makeHistory()
                for editing in [false, true] {
                    pin.makeKeyAndOrderFront(nil)
                    pin.makeFirstResponder(editing ? editor : nil)
                    history.makeKeyAndOrderFront(nil)
                    history.prepareToPaste()
                    history.orderOut(nil)
                    #expect(NSApp.keyWindow === (editing ? pin : nil))
                }
            }
        }
    }
}

@MainActor
private func makePin() -> PinPanel {
    let pin = PinPanel(
        contentRect: CGRect(x: 100, y: 100, width: 320, height: 160),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    pin.alphaValue = 0
    return pin
}

@MainActor
private func makeHistory() -> ClipboardFloatingPanel {
    let history = ClipboardFloatingPanel(
        contentRect: CGRect(x: 100, y: 100, width: 440, height: 300),
        styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
        backing: .buffered, defer: false
    )
    history.isReleasedWhenClosed = false
    history.alphaValue = 0
    return history
}

/// Runs `body` inside the app's event loop. Call it only in an exit test.
@MainActor
func whileAppRuns(_ body: @escaping @MainActor () -> Void) {
    let app = NSApplication.shared
    let timer = Timer(timeInterval: 0, repeats: false) { _ in
        MainActor.assumeIsolated {
            body()
            NSApp.stop(nil)
            // `stop` takes effect after the next event.
            if let event = NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0
            ) {
                NSApp.postEvent(event, atStart: true)
            }
        }
    }
    RunLoop.main.add(timer, forMode: .common)
    app.run()
}
