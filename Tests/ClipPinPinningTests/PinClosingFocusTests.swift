import AppKit
import Testing
@testable import ClipPinPinning

/// A closed pin gives the keyboard back to the app the user is working in, not to another pin.
struct PinClosingFocusTests {
    @Test("Closing or hiding the focused pin does not focus another pin", arguments: [true, false])
    func otherPinStaysUnfocused(closing: Bool) async {
        // Exit tests cannot capture the argument before Swift 6.3.
        if closing {
            await #expect(processExitsWith: .success) { await checkOtherPinStaysUnfocused { $0.close(pushToClosedStack: false) } }
        } else {
            await #expect(processExitsWith: .success) { await checkOtherPinStaysUnfocused { $0.hideTemporarily() } }
        }
    }

    @Test("Closing an unfocused pin leaves the keyboard where it is")
    func focusedPinKeepsKeyboard() async {
        await #expect(processExitsWith: .success) {
            await whileAppRuns {
                let focused = makePin()
                let other = makePin()
                other.show()
                focused.panel.makeKeyAndOrderFront(nil)
                other.close(pushToClosedStack: false)
                #expect(NSApp.keyWindow === focused.panel)
            }
        }
    }
}

@MainActor
private func checkOtherPinStaysUnfocused(_ dismiss: @escaping @MainActor (PinPanelController) -> Void) {
    whileAppRuns {
        let focused = makePin()
        let other = makePin()
        other.show()
        focused.panel.makeKeyAndOrderFront(nil)
        #expect(focused.panel.isKeyWindow)
        dismiss(focused)
        #expect(other.panel.isVisible)
        #expect(NSApp.keyWindow == nil)
    }
}

@MainActor
private func makePin() -> PinPanelController {
    let pin = PinPanelController(
        payload: .text("ClipPin"), initialFrame: CGRect(x: 100, y: 100, width: 204, height: 104),
        initialZoom: 1, initialOpacity: 1,
        onClose: { _, _ in }, onStateChanged: {}, onToggleAllVisibility: {}
    )
    pin.panel.alphaValue = 0
    return pin
}
