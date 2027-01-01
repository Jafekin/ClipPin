import AppKit
import ClipPinAnnotation
import Testing
@testable import ClipPinPinning

/// The window server cannot draw a surface of 2^28 pixels. Such a pin turns invisible and lets
/// clicks through, so nobody can find it, zoom it back or close it.
@MainActor
struct PinZoomLimitTests {
    private static let undrawablePixels: CGFloat = 268_435_456

    @Test("Zooming in stops before a large pin turns invisible")
    func zoomStopsWhilePinIsDrawable() throws {
        let pin = try makePin(width: 1333, height: 2316, zoom: 1)
        pin.applyZoom(5, anchorScreenPoint: nil, showFeedback: false)
        #expect(pin.zoomScale > 4)
        #expect(pixels(of: pin) < Self.undrawablePixels)
        #expect(abs(pin.panel.frame.width - 1333 * pin.zoomScale) <= 1)
    }

    @Test("A pin saved at an undrawable size reopens at a drawable one")
    func restoredPinIsDrawable() throws {
        let pin = try makePin(width: 1333, height: 2316, zoom: 5)
        #expect(pin.zoomScale > 4)
        #expect(pixels(of: pin) < Self.undrawablePixels)
        #expect(abs(pin.panel.frame.width - 1333 * pin.zoomScale) <= 1)
        #expect(abs(pin.panel.frame.maxY - 800) <= 1, "The visible top edge stays in place")
    }

    @Test("Ordinary pins still zoom to 500%")
    func ordinaryPinReachesFullZoom() throws {
        let pin = try makePin(width: 800, height: 600, zoom: 1)
        pin.applyZoom(5, anchorScreenPoint: nil, showFeedback: false)
        #expect(pin.zoomScale == 5)
        #expect(pin.panel.frame.size == CGSize(width: 4000, height: 3000))
    }

    /// On a 2x display, the densest there is.
    private func pixels(of pin: PinPanelController) -> CGFloat {
        pin.panel.frame.width * pin.panel.frame.height * 4
    }

    private func makePin(width: Int, height: Int, zoom: CGFloat) throws -> PinPanelController {
        _ = NSApplication.shared
        let image = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        let size = CGSize(width: CGFloat(width) * zoom, height: CGFloat(height) * zoom)
        return PinPanelController(
            payload: .image(baseImage: image, dpiScale: 1, document: AnnotationDocument(), storedImageRelPath: nil),
            initialFrame: CGRect(origin: CGPoint(x: 0, y: 800 - size.height), size: size),
            initialZoom: zoom, initialOpacity: 1,
            onClose: { _, _ in }, onStateChanged: {}, onToggleAllVisibility: {}
        )
    }
}
