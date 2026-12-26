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
        let logicalSize = CGSize(width: 1040, height: 680)
        // Deterministic MacBook Pro Notch/MenuBar (top 38pt) + Dock (bottom 54pt) safe visible bounds
        let deterministicSafeBounds = CGRect(x: 0, y: 54, width: logicalSize.width, height: logicalSize.height - 54 - 38)
        let dpiScale: CGFloat = 2.0
        guard let syntheticDesktop = makeSyntheticDesktopCGImage(logicalSize: logicalSize, scale: dpiScale) else {
            return
        }

        // 1. MagnifierHUDView (HEX & RGB at max 6K coordinates)
        if let patch = CaptureImageHelper.samplePatch(
            from: syntheticDesktop,
            atLocalPoint: CGPoint(x: 240, y: 470),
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

        // 2. ToastHUD Capsule (36pt height, bleed-free continuous capsule)
        let toastView = ToastHUD.makeToastView(message: "已复制截图 (1360×800)")
        try writeViewPNG(toastView, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_toast_hud.png"))

        guard let targetScreen = screen else { return }
        let snap = DisplayCaptureSnapshot(
            screen: targetScreen,
            displayID: CaptureGeometry.screenDisplayID(for: targetScreen),
            frame: CGRect(origin: .zero, size: logicalSize),
            scaleFactor: dpiScale,
            image: syntheticDesktop
        )

        let mockWindowFrame = CGRect(x: 150, y: 176, width: 740, height: 400)

        // 3. Window Hover Snapping Overlay + Real Safari Icon + 7pt Frosted Header Pill Gap + Magnifier
        let hoverOverlay = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: logicalSize),
            snapshot: snap,
            mode: .edit
        )
        hoverOverlay.safeVisibleBoundsOverride = deterministicSafeBounds
        let safariIcon = resolveRealSafariIcon()
        let mockWin = WindowSnapshot(
            windowID: 101,
            ownerPID: 99999,
            ownerName: "Safari 浏览器",
            title: "ScreenCaptureKit — Apple Developer",
            appIcon: safariIcon,
            appKitFrame: mockWindowFrame
        )
        hoverOverlay.setWindowSnapshots([mockWin])
        hoverOverlay.seedHover(atLocalPoint: CGPoint(x: 420, y: 360))
        try writeViewPNG(hoverOverlay, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_window_snap.png"))
        hoverOverlay.teardown()

        // 4. Active Dragging Selection Overlay (Rule-of-Thirds + Live Dimensions Pill + Magnifier)
        let dragOverlay = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: logicalSize),
            snapshot: snap,
            mode: .edit
        )
        dragOverlay.safeVisibleBoundsOverride = deterministicSafeBounds
        dragOverlay.applySelectionForShowcase(CGRect(x: 150, y: 200, width: 560, height: 360), asActiveDrag: true)
        try writeViewPNG(dragOverlay, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_dragging_thirds.png"))
        dragOverlay.teardown()

        // 5. Editing Selection Overlay + 8×8 Handles + Dimensions Pill + Centered Below-Selection Floating Toolbar
        let editOverlay = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: logicalSize),
            snapshot: snap,
            mode: .edit
        )
        editOverlay.safeVisibleBoundsOverride = deterministicSafeBounds
        let selRect = mockWindowFrame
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

        // 6. Full-Screen Selection Overlay verifying Unclipped 8×8 Edge Handles + Notch/Dock Safe Inset Layout
        let fullOverlay = CaptureOverlayView(
            frame: NSRect(origin: .zero, size: logicalSize),
            snapshot: snap,
            mode: .edit
        )
        fullOverlay.safeVisibleBoundsOverride = deterministicSafeBounds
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

        // 7. LongShotController Control Capsule (with ContinuousVisualEffectView maskImage)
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

        // 8. OCRResultPopoverController (Light & Dark, bleed-free continuous corners & vibrant blue CTA)
        let ocr = OCRResultPopoverController()
        let demoOCR = OCRAnalysisResult(
            blocks: [],
            qrPayloads: ["https://developer.apple.com/documentation/screencapturekit"],
            fullText: "ClipPin 原生 macOS 截图与离线 OCR\n支持中英文混排识别与二维码解析，识别浮窗始终置于全屏遮罩之上。"
        )
        ocr.show(result: demoOCR, anchorRect: CGRect(x: 200, y: 200, width: 320, height: 240), onScreen: targetScreen)
        if let ocrView = ocr.window?.contentView {
            ocrView.appearance = NSAppearance(named: .aqua)
            ocrView.layoutSubtreeIfNeeded()
            try writeViewPNG(ocrView, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_ocr_popover.png"))
            try writeViewPNG(ocrView, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_ocr_popover_light.png"))
            ocrView.appearance = NSAppearance(named: .darkAqua)
            ocrView.layoutSubtreeIfNeeded()
            try writeViewPNG(ocrView, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_ocr_popover_dark.png"))
        }
        ocr.close()
    }

    private static func resolveRealSafariIcon() -> NSImage {
        let rawIcon: NSImage
        if let safariURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
            rawIcon = NSWorkspace.shared.icon(forFile: safariURL.path)
        } else if let finderURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
            rawIcon = NSWorkspace.shared.icon(forFile: finderURL.path)
        } else if let sym = NSImage(systemSymbolName: "safari.fill", accessibilityDescription: nil) {
            rawIcon = sym
        } else {
            rawIcon = NSWorkspace.shared.icon(for: .application)
        }

        let small = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            rawIcon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        return small
    }

    @MainActor
    private static func writeViewPNG(_ view: NSView, scale: CGFloat, to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        let size = view.bounds.size
        guard size.width >= 1, size.height >= 1 else { return }
        let pxW = Int(round(size.width * scale))
        let pxH = Int(round(size.height * scale))
        guard let rawRep = NSBitmapImageRep(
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
        rawRep.size = size
        view.cacheDisplay(in: view.bounds, to: rawRep)

        // Apply exact continuous-corner alpha mask when snapshotting standalone rounded HUD cards
        // (since `NSView.cacheDisplay` bypasses WindowServer's `NSVisualEffectView.maskImage` compositor).
        let clipRadius: CGFloat
        if let continuousEffect = view as? ContinuousVisualEffectView {
            clipRadius = continuousEffect.cornerRadius
        } else if view is MagnifierHUDView {
            clipRadius = 12.0
        } else {
            clipRadius = 0
        }

        if clipRadius > 0, let rawCG = rawRep.cgImage {
            let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            if let ctx = CGContext(
                data: nil,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) {
                ctx.clear(CGRect(x: 0, y: 0, width: pxW, height: pxH))
                ctx.saveGState()
                ctx.scaleBy(x: scale, y: scale)
                ctx.addPath(CaptureGeometry.continuousRoundedPath(in: CGRect(origin: .zero, size: size), radius: clipRadius))
                ctx.clip()
                ctx.draw(rawCG, in: CGRect(origin: .zero, size: size))
                ctx.restoreGState()
                if let maskedCG = ctx.makeImage(),
                   let pngData = CaptureImageHelper.encodePNG(maskedCG, dpiScale: scale) {
                    try pngData.write(to: url, options: .atomic)
                    return
                }
            }
        }

        if let data = rawRep.representation(using: .png, properties: [:]) {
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
            CGColor(srgbRed: 0.10, green: 0.15, blue: 0.27, alpha: 1.0),
            CGColor(srgbRed: 0.06, green: 0.22, blue: 0.34, alpha: 1.0)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: logicalSize.height),
                end: CGPoint(x: logicalSize.width, y: 0),
                options: []
            )
        }

        // Subtle simulated macOS Menu Bar (top 38pt) + MacBook camera Notch + bottom Dock bar
        let menuBarH: CGFloat = 38
        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.07, blue: 0.12, alpha: 0.55))
        ctx.fill(CGRect(x: 0, y: logicalSize.height - menuBarH, width: logicalSize.width, height: menuBarH))
        let notchW: CGFloat = 164
        let notchRect = CGRect(x: (logicalSize.width - notchW) * 0.5, y: logicalSize.height - 32, width: notchW, height: 32)
        ctx.addPath(CaptureGeometry.continuousRoundedPath(in: notchRect, radius: 9))
        ctx.setFillColor(CGColor(srgbRed: 0.01, green: 0.01, blue: 0.02, alpha: 0.96))
        ctx.fillPath()

        let dockW: CGFloat = 360
        let dockRect = CGRect(x: (logicalSize.width - dockW) * 0.5, y: 6, width: dockW, height: 42)
        ctx.addPath(CaptureGeometry.continuousRoundedPath(in: dockRect, radius: 13))
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.12))
        ctx.fillPath()

        // Simulated Safari window card at (150, 176, 740, 400)
        let winRect = CGRect(x: 150, y: 176, width: 740, height: 400)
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
        ctx.fill(CGRect(x: winRect.minX + 28, y: winRect.maxY - 140, width: 280, height: 74))

        // Mock content bars
        ctx.setFillColor(CGColor(srgbRed: 0.20, green: 0.24, blue: 0.30, alpha: 0.85))
        ctx.fill(CGRect(x: winRect.minX + 28, y: winRect.maxY - 182, width: 460, height: 14))
        ctx.setFillColor(CGColor(srgbRed: 0.45, green: 0.50, blue: 0.58, alpha: 0.55))
        ctx.fill(CGRect(x: winRect.minX + 28, y: winRect.maxY - 210, width: 580, height: 10))
        ctx.fill(CGRect(x: winRect.minX + 28, y: winRect.maxY - 230, width: 520, height: 10))
        ctx.restoreGState()

        return ctx.makeImage()
    }
}
