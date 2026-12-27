import AppKit
import ClipPinAnnotation
import Testing
@testable import ClipPinPinning

@MainActor
@Suite(.serialized)
struct PinCollapseTests {
    @Test("AppKit can animate image and text pins repeatedly without losing their expanded frame")
    func animateCollapseAndRestore() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let visible = screen.visibleFrame
        let initial = CGRect(x: visible.minX + 30, y: visible.minY + 40, width: 400, height: 240)
        let image = try #require(CGContext(
            data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        let payloads: [PinContentPayload] = [
            .image(baseImage: image, dpiScale: 1, document: AnnotationDocument(), storedImageRelPath: nil),
            .text("ClipPin")
        ]

        for payload in payloads {
            let pin = PinPanelController(
                payload: payload, initialFrame: initial, initialZoom: 1, initialOpacity: 1,
                onClose: { _, _ in }, onStateChanged: {}, onToggleAllVisibility: {}
            )
            // The window must be ordered in to exercise the actual animator proxy.
            pin.panel.alphaValue = 0
            pin.panel.ignoresMouseEvents = true
            pin.show()
            defer { pin.hideTemporarily() }
            try #require(pin.panel.isVisible)

            for collapsed in [true, false, true, false] {
                pin.toggleCollapse()
                // Yield to the main actor for the NSAnimationContext completion.
                let deadline = ContinuousClock.now + .seconds(2)
                while pin.isAnimatingCollapse && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(10))
                }
                try #require(!pin.isAnimatingCollapse, "The window animation never completed")
                #expect(pin.isCollapsed == collapsed)
                #expect(pin.panel.frame.height == (collapsed ? PinConstants.miniBadgeHeight : initial.height))
                #expect(pin.panel.frame.maxY == initial.maxY)
                if !collapsed { #expect(pin.panel.frame == initial) }
            }
        }
    }
}
