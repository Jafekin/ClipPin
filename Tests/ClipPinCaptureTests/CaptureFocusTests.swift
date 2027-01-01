import AppKit
import ClipPinCore
import Testing
@testable import ClipPinCapture

/// A capture activates ClipPin. Ending it must put the user back in the app they came from, or
/// their next keystroke goes to a pin or to nobody until they click.
///
/// Focus belongs to the whole process, so each test body runs in its own. They take turns because
/// only one process can be in front.
@Suite(.serialized)
struct CaptureFocusTests {
    @Test("Ending a capture does not give the keyboard to a visible pin")
    func visiblePinStaysUnfocused() async {
        await #expect(processExitsWith: .success) {
            let pin = await makePin()
            await whileAppRuns([
                {
                    pin.orderFrontRegardless()
                    startCapture()
                },
                {
                    endCapture()
                    #expect(pin.isVisible)
                    #expect(NSApp.keyWindow == nil)
                }
            ])
        }
    }

    @Test("Ending a capture returns to the pin whose text was being edited")
    func editedPinGetsKeyboardBack() async {
        await #expect(processExitsWith: .success) {
            let pin = await makePin()
            await whileAppRuns([
                {
                    let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
                    pin.contentView?.addSubview(editor)
                    pin.makeKeyAndOrderFront(nil)
                    pin.makeFirstResponder(editor)
                    startCapture()
                },
                {
                    endCapture()
                    #expect(NSApp.keyWindow === pin)
                }
            ])
        }
    }

    @Test("Ending a capture returns to the app that was in front")
    func previousAppComesBack() async {
        await #expect(processExitsWith: .success) {
            await whileAppRuns([
                { startCapture() },
                {
                    // macOS or another test may have kept this process from coming to the front.
                    guard NSApp.isActive else { exit(EXIT_SUCCESS) }
                    endCapture()
                }
            ], until: { !NSApp.isActive })
            await #expect(!NSApp.isActive)
        }
    }
}

/// Pins live in another module. They decide who may focus them in the same way.
private final class PinLikePanel: NSPanel {
    override var canBecomeKey: Bool { PanelFocusReturn.allowsKey(self) }
}

@MainActor
private func makePin() -> NSPanel {
    let pin = PinLikePanel(
        contentRect: CGRect(x: 100, y: 100, width: 200, height: 100),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
    )
    pin.alphaValue = 0
    return pin
}

@MainActor
private func endCapture() {
    let overlay = ScreenCaptureCoordinator.shared.activeOverlayPanelForTesting
    overlay?.makeKey()
    #expect(overlay?.isKeyWindow == true)
    ScreenCaptureCoordinator.shared.cancelCapture()
}

@MainActor
private func startCapture() {
    guard let screen = NSScreen.main,
          let image = CGContext(
            data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          )?.makeImage() else {
        Issue.record("Could not create the screen snapshot")
        return
    }
    ScreenCaptureCoordinator.shared.startCaptureForTesting(snapshots: [DisplayCaptureSnapshot(
        screen: screen, displayID: CaptureGeometry.screenDisplayID(for: screen),
        frame: CGRect(x: 0, y: 0, width: 64, height: 64), scaleFactor: 1, image: image
    )])
}

/// Runs the steps inside the app's event loop, once it has launched and far enough apart for
/// macOS to switch apps. Then waits for `done`, which can take seconds on a slow machine.
@MainActor
private func whileAppRuns(_ steps: [@MainActor () -> Void], until done: @escaping @MainActor () -> Bool = { true }) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    run(steps[...], until: done)
    app.run()
}

@MainActor
private func run(_ steps: ArraySlice<@MainActor () -> Void>, until done: @escaping @MainActor () -> Bool) {
    guard let step = steps.first else { return stopApp(when: done) }
    // Starts counting after the step before. Times set in advance can all be over once a slow launch ends.
    let timer = Timer(timeInterval: 0.5, repeats: false) { _ in
        MainActor.assumeIsolated {
            step()
            run(steps.dropFirst(), until: done)
        }
    }
    RunLoop.main.add(timer, forMode: .common)
}

@MainActor
private func stopApp(when done: @escaping @MainActor () -> Bool) {
    // Until then this process may hold the keyboard of whoever uses the machine.
    let deadline = Date(timeIntervalSinceNow: 20)
    let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
        MainActor.assumeIsolated {
            guard done() || Date() > deadline else { return }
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
}
