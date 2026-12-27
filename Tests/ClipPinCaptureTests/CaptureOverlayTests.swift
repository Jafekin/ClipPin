import AppKit
import ClipPinAnnotation
import Testing
@testable import ClipPinCapture

@MainActor
@Suite(.serialized)
struct CaptureOverlayTests {
    private func makeOverlay() throws -> CaptureOverlayView {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let image = try #require(CGContext(
            data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage())
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let snapshot = DisplayCaptureSnapshot(
            screen: screen, displayID: CaptureGeometry.screenDisplayID(for: screen),
            frame: frame, scaleFactor: 1, image: image
        )
        let overlay = CaptureOverlayView(frame: frame, snapshot: snapshot, mode: .edit)
        overlay.safeVisibleBoundsOverride = frame
        return overlay
    }

    private func controls(in view: NSView) -> [NSControl] {
        guard !view.isHidden else { return [] }
        if let control = view as? NSControl, control.action != nil { return [control] }
        return view.subviews.flatMap { controls(in: $0) }
    }

    @Test("Toolbar controls receive clicks below, above and inside a selection")
    func annotationToolbarHits() throws {
        let overlay = try makeOverlay()
        let host = NSView(frame: overlay.bounds)
        host.addSubview(overlay)
        var didFinish = false
        let session = AnnotationSessionController(
            baseImage: overlay.snapshot.image, dpiScale: 1,
            callbacks: .init(onFinishCopy: { didFinish = true }, onTriggerLongShot: {})
        )
        let toolbar = session.toolbarView
        overlay.applySelectionForShowcase(CGRect(x: 385, y: 290, width: 540, height: 320))
        overlay.mountAnnotation(canvasView: session.canvasView, toolbarView: toolbar)
        defer { overlay.teardown() }

        func hit(at control: NSControl) -> NSView? {
            let center = NSPoint(x: control.bounds.midX, y: control.bounds.midY)
            return overlay.hitTest(control.convert(center, to: host))
        }

        toolbar.layoutSubtreeIfNeeded()
        let buttons = controls(in: toolbar)
        let shape = try #require(buttons.first { $0.identifier?.rawValue == "shape" })
        let shapeButton = try #require(hit(at: shape) as? NSButton)
        shapeButton.performClick(nil)
        #expect(session.activeTool == .rectangle)

        for rect in [try #require(overlay.selectionLocalRect),
                     CGRect(x: 20, y: 35, width: 480, height: 320), overlay.bounds] {
            overlay.applySelectionRect(rect, notifyFinished: false)
            toolbar.layoutSubtreeIfNeeded()
            let allControls = controls(in: toolbar)
            #expect(allControls.count > buttons.count)
            for control in allControls {
                #expect(hit(at: control) === control, "Missed \(control.toolTip ?? control.description) in \(rect)")
            }
        }

        // The trailing actions must still be accessible on narrow displays.
        let safe = CGRect(x: 40, y: 30, width: 600, height: 720)
        overlay.safeVisibleBoundsOverride = safe
        overlay.positionToolbarSmartly()
        toolbar.layoutSubtreeIfNeeded()
        #expect(safe.contains(toolbar.frame))
        for control in controls(in: toolbar) {
            #expect(hit(at: control) === control, "Missed a control in the compact toolbar")
        }
        overlay.safeVisibleBoundsOverride = overlay.bounds
        overlay.positionToolbarSmartly()
        #expect(toolbar.bounds.size == toolbar.intrinsicContentSize)

        let finish = try #require(buttons.first { $0.identifier?.rawValue == "finish" })
        let finishButton = try #require(hit(at: finish) as? NSButton)
        finishButton.performClick(nil)
        #expect(didFinish)
    }

    @Test("Canvas children get clicks but resize handles and space-drag stay on the overlay")
    func canvasHits() throws {
        let overlay = try makeOverlay()
        let host = NSView(frame: overlay.bounds)
        host.addSubview(overlay)
        overlay.setFrameOrigin(NSPoint(x: 42, y: 21))
        let rect = CGRect(x: 440, y: 250, width: 520, height: 350)
        overlay.applySelectionForShowcase(rect)
        let canvas = NSView(frame: rect)
        let text = NSTextView(frame: CGRect(x: 25, y: 35, width: 150, height: 30))
        canvas.addSubview(text)
        overlay.mountAnnotation(canvasView: canvas, toolbarView: NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 50)))
        defer { overlay.teardown() }

        let point = text.convert(NSPoint(x: 50, y: 15), to: host)
        #expect(overlay.hitTest(point) === text)
        #expect(overlay.hitTest(overlay.convert(NSPoint(x: rect.midX, y: rect.maxY), to: host)) === overlay)
        #expect(overlay.hitTest(NSPoint(x: 5, y: 5)) == nil)
        overlay.isSpaceHeld = true
        #expect(overlay.hitTest(point) === overlay)
    }
}
