import AppKit
import ClipPinAnnotation
import Testing
@testable import ClipPinPinning

@MainActor
@Suite(.serialized)
struct PinCollapseTests {
    @Test("Repeatedly expanding a pin restores both the window and its content", arguments: [true, false])
    func collapseAndRestore(animated: Bool) async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let visible = screen.visibleFrame
        let origin = CGPoint(x: visible.minX + 30, y: visible.minY + 40)
        let image = try #require(CGContext(
            data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        let payloads: [PinContentPayload] = [
            .image(baseImage: image, dpiScale: 1, document: AnnotationDocument(), storedImageRelPath: nil),
            .text("ClipPin"),
            .text(String(repeating: "A line of text\n", count: 60))
        ]

        for payload in payloads {
            let initial: CGRect
            switch payload {
            case .image:
                initial = CGRect(origin: origin, size: CGSize(width: 400, height: 240))
            case let .text(text):
                let size = PinUtilities.measureTextPinSize(for: text, zoomScale: 1, maxScreenWidth: visible.width)
                initial = CGRect(origin: origin, size: size)
            }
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
            let root = try #require(pin.panel.contentView)
            root.layoutSubtreeIfNeeded()
            let card = root.subviews.compactMap { $0 as? PinTextCardView }.first
            let scroll = card?.subviews.compactMap { $0 as? NSScrollView }.first
            if card?.hasScrollableOverflow == true {
                scroll?.documentView?.scroll(CGPoint(x: 0, y: 120))
                try #require(scroll?.contentView.bounds.minY == 120)
            }
            let scrollOrigin = scroll?.contentView.bounds.origin

            for collapsed in [true, false, true, false] {
                pin.toggleCollapse(animated: animated)
                // Yield to the main actor for the NSAnimationContext completion. On a slow machine, other
                // suites can keep it busy for seconds, so the deadline only stops a test that never ends.
                let deadline = ContinuousClock.now + .seconds(60)
                while pin.isAnimatingCollapse && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(10))
                }
                try #require(!pin.isAnimatingCollapse, "The window animation never completed")
                #expect(pin.isCollapsed == collapsed)
                #expect(pin.panel.frame.height == (collapsed ? PinConstants.miniBadgeHeight : initial.height))
                #expect(pin.panel.frame.maxY == initial.maxY)
                guard !collapsed else { continue }
                #expect(pin.panel.frame == initial)
                if !pin.isImagePin {
                    root.layoutSubtreeIfNeeded()
                    let card = try #require(card)
                    #expect(card.superview === root)
                    #expect(card.frame == root.bounds)
                    let copy = try #require(card.subviews.first { $0 is PinButtonView })
                    #expect(root.visibleRect.contains(copy.convert(copy.bounds, to: root)))
                    let scroll = try #require(scroll)
                    #expect(root.visibleRect.contains(scroll.convert(scroll.bounds, to: root)))
                    #expect(scroll.contentView.bounds.origin == scrollOrigin)
                }
            }
        }
    }
}
