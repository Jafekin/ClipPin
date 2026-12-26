import AppKit
import CoreGraphics
import Foundation
import ClipPinCore
import ClipPinAnnotation

/// Zero-overhead deterministic @2x visual showcase renderer for ClipPinCapture HUDs and overlays.
/// Holds zero static state and allocates nothing unless explicitly called during visual verification.
public enum CaptureShowcaseRenderer {
    @MainActor
    public static func renderShowcasePNGs(into outputDirectory: URL) throws {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let screen = NSScreen.main ?? NSScreen.screens.first
        let logicalSize = CGSize(width: 960, height: 600)
        let dpiScale: CGFloat = 2.0
        guard let syntheticDesktop = makeSyntheticDesktopCGImage(logicalSize: logicalSize, scale: dpiScale) else {
            return
        }

        // 1. MagnifierHUDView (HEX & RGB at max 6K coordinates)
        if let patch = CaptureImageHelper.samplePatch(
            from: syntheticDesktop,
            atLocalPoint: CGPoint(x: 200, y: 410),
            screenFrame: CGRect(origin: .zero, size: logicalSize),
            gridSize: MagnifierHUDView.gridSize
        ) {
            let magHex = MagnifierHUDView(frame: NSRect(origin: .zero, size: MagnifierHUDView.hudSize))
            magHex.update(
                patchImage: patch.patchImage,
                cursorPixelPos: CGPoint(x: 2480, y: 1360),
                selectionPixelSize: CGSize(width: 1280, height: 840),
                sampledColor: SampledColor(r: 10, g: 132, b: 255),
                useRGBFormat: false
            )
            try writeViewPNG(magHex, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_magnifier_hex.png"))

            let magRGB = MagnifierHUDView(frame: NSRect(origin: .zero, size: MagnifierHUDView.hudSize))
            magRGB.update(
                patchImage: patch.patchImage,
                cursorPixelPos: CGPoint(x: 6016, y: 3384),
                selectionPixelSize: CGSize(width: 2560, height: 1600),
                sampledColor: SampledColor(r: 255, g: 149, b: 0),
                useRGBFormat: true
            )
            try writeViewPNG(magRGB, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_magnifier_rgb.png"))
        }

        // 2. ToastHUD Capsule
        let toastView = ToastHUD.makeToastView(message: "已复制截图 (1240×780)")
        try writeViewPNG(toastView, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_toast_hud.png"))

        guard let targetScreen = screen else { return }
        let snap = DisplayCaptureSnapshot(
            screen: targetScreen,
            displayID: CaptureGeometry.screenDisplayID(for: targetScreen),
            frame: CGRect(origin: .zero, size: logicalSize),
            scaleFactor: dpiScale,
            image: syntheticDesktop
        )

        // 3. Window Hover Snapping Overlay + Frosted Header Pill + Magnifier
        let hoverOverlay = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: logicalSize),
            snapshot: snap,
            mode: .edit
        )
        let safariIcon = NSWorkspace.shared.icon(for: .application)
        safariIcon.size = NSSize(width: 16, height: 16)
        let mockWin = WindowSnapshot(
            windowID: 101,
            ownerPID: 99999,
            ownerName: "Safari 浏览器",
            title: "ScreenCaptureKit — Apple Developer",
            appIcon: safariIcon,
            appKitFrame: CGRect(x: 110, y: 110, width: 620, height: 390)
        )
        hoverOverlay.setWindowSnapshots([mockWin])
        hoverOverlay.seedHover(atLocalPoint: CGPoint(x: 360, y: 310))
        try writeViewPNG(hoverOverlay, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_window_snap.png"))
        hoverOverlay.teardown()

        // 4. Active Dragging Selection Overlay (Rule-of-Thirds + Live Dimensions Pill + Magnifier)
        let dragOverlay = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: logicalSize),
            snapshot: snap,
            mode: .edit
        )
        dragOverlay.applySelectionForShowcase(CGRect(x: 110, y: 150, width: 520, height: 340), asActiveDrag: true)
        try writeViewPNG(dragOverlay, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_dragging_thirds.png"))
        dragOverlay.teardown()

        // 5. Editing Selection Overlay + 8×8 Handles + Dimensions Pill + Mounted Annotation Toolbar
        let editOverlay = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: logicalSize),
            snapshot: snap,
            mode: .edit
        )
        let selRect = CGRect(x: 110, y: 130, width: 620, height: 380)
        if let cropped = CaptureImageHelper.crop(image: syntheticDesktop, localRect: selRect, screenFrame: snap.frame) {
            editOverlay.applySelectionForShowcase(selRect, asActiveDrag: false)
            let session = AnnotationSessionController(
                baseImage: cropped,
                dpiScale: dpiScale,
                document: AnnotationDocument(),
                showCaptureActions: true
            )
            editOverlay.mountAnnotation(canvasView: session.canvasView, toolbarView: session.toolbarView)
            try writeViewPNG(editOverlay, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_selection_editing.png"))
        }
        editOverlay.teardown()

        // 6. Full-Screen Selection Overlay verifying Notch/MenuBar & Dock Safe Inset Layout
        let fullOverlay = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: logicalSize),
            snapshot: snap,
            mode: .edit
        )
        let fullRect = CGRect(origin: .zero, size: logicalSize)
        if let croppedFull = CaptureImageHelper.crop(image: syntheticDesktop, localRect: fullRect, screenFrame: snap.frame) {
            fullOverlay.applySelectionForShowcase(fullRect, asActiveDrag: false)
            let fullSession = AnnotationSessionController(
                baseImage: croppedFull,
                dpiScale: dpiScale,
                document: AnnotationDocument(),
                showCaptureActions: true
            )
            fullOverlay.mountAnnotation(canvasView: fullSession.canvasView, toolbarView: fullSession.toolbarView)
            try writeViewPNG(fullOverlay, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_fullscreen_notch_safe.png"))
        }
        fullOverlay.teardown()

        // 7. LongShotController Control Capsule
        if let cropped = CaptureImageHelper.crop(image: syntheticDesktop, localRect: selRect, screenFrame: snap.frame) {
            let ls = LongShotController()
            ls.start(
                screenRect: CGRect(x: 200, y: 200, width: 420, height: 360),
                initialImage: cropped,
                screen: targetScreen,
                dpiScale: dpiScale
            )
            if let lsView = ls.controlContentViewForShowcase {
                try writeViewPNG(lsView, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_longshot_hud.png"))
            }
            ls.stopAndCleanup()
        }

        // 8. OCRResultPopoverController (Light & Dark)
        let ocr = OCRResultPopoverController()
        let demoOCR = OCRAnalysisResult(
            blocks: [],
            qrPayloads: ["https://developer.apple.com/documentation/screencapturekit"],
            fullText: "ClipPin 原生 macOS 截图与离线 OCR\n支持中英文混排识别与二维码解析，识别浮窗始终置于全屏遮罩之上。"
        )
        ocr.show(result: demoOCR, anchorRect: CGRect(x: 200, y: 200, width: 320, height: 240), onScreen: targetScreen)
        if let ocrView = ocr.window?.contentView {
            ocrView.appearance = NSAppearance(named: .aqua)
            try writeViewPNG(ocrView, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_ocr_popover.png"))
            ocrView.appearance = NSAppearance(named: .darkAqua)
            try writeViewPNG(ocrView, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_ocr_popover_dark.png"))
        }
        ocr.close()
    }

    @MainActor
    private static func writeViewPNG(_ view: NSView, scale: CGFloat, to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        guard size.width >= 1, size.height >= 1 else { return }
        let pxW = Int(round(size.width * scale))
        let pxH = Int(round(size.height * scale))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try data.write(to: url, options: .atomic)
        }
    }

    private static func makeSyntheticDesktopCGImage(logicalSize: CGSize, scale: CGFloat) -> CGImage? {
        let w = Int(logicalSize.width * scale)
        let h = Int(logicalSize.height * scale)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.scaleBy(x: scale, y: scale)

        // Wallpaper gradient
        let colors = [
            CGColor(srgbRed: 0.11, green: 0.16, blue: 0.28, alpha: 1.0),
            CGColor(srgbRed: 0.07, green: 0.24, blue: 0.36, alpha: 1.0)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: logicalSize.height),
                end: CGPoint(x: logicalSize.width, y: 0),
                options: []
            )
        }

        // Simulated Safari window card at (110, 110, 620, 390)
        let winRect = CGRect(x: 110, y: 110, width: 620, height: 390)
        let winPath = CaptureGeometry.continuousRoundedPath(in: winRect, radius: 11)
        ctx.saveGState()
        ctx.addPath(winPath)
        ctx.clip()
        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0))
        ctx.fill(winRect)

        // Titlebar strip
        ctx.setFillColor(CGColor(srgbRed: 0.90, green: 0.92, blue: 0.95, alpha: 1.0))
        ctx.fill(CGRect(x: winRect.minX, y: winRect.maxY - 38, width: winRect.width, height: 38))

        // Traffic lights
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.37, blue: 0.34, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: winRect.minX + 14, y: winRect.maxY - 24, width: 11, height: 11))
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.74, blue: 0.18, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: winRect.minX + 32, y: winRect.maxY - 24, width: 11, height: 11))
        ctx.setFillColor(CGColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: winRect.minX + 50, y: winRect.maxY - 24, width: 11, height: 11))

        // Accent hero banner inside window
        ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1.0))
        ctx.fill(CGRect(x: winRect.minX + 28, y: winRect.maxY - 140, width: 260, height: 72))

        // Mock content bars
        ctx.setFillColor(CGColor(srgbRed: 0.20, green: 0.24, blue: 0.30, alpha: 0.85))
        ctx.fill(CGRect(x: winRect.minX + 28, y: winRect.maxY - 180, width: 420, height: 14))
        ctx.setFillColor(CGColor(srgbRed: 0.45, green: 0.50, blue: 0.58, alpha: 0.55))
        ctx.fill(CGRect(x: winRect.minX + 28, y: winRect.maxY - 208, width: 520, height: 10))
        ctx.fill(CGRect(x: winRect.minX + 28, y: winRect.maxY - 228, width: 470, height: 10))
        ctx.restoreGState()

        return ctx.makeImage()
    }
}
