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
        hoverOverlay.refreshMagnifier(useRGBFormat: false)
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
        dragOverlay.refreshMagnifier(useRGBFormat: false)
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

        // 6. Small 56×56pt App-Icon Selection Overlay verifying hidden mid-edge handles, handle-clearing dimensions pill & non-overlapping toolbar
        if let iconDesktop = makeSyntheticDesktopCGImage(logicalSize: logicalSize, scale: dpiScale, drawCenterAppIconBadge: true) {
            let smallSnap = DisplayCaptureSnapshot(
                screen: targetScreen,
                displayID: CaptureGeometry.screenDisplayID(for: targetScreen),
                frame: CGRect(origin: .zero, size: logicalSize),
                scaleFactor: dpiScale,
                image: iconDesktop
            )
            let smallOverlay = CaptureOverlayView(
                frame: NSRect(origin: .zero, size: logicalSize),
                snapshot: smallSnap,
                mode: .edit
            )
            smallOverlay.safeVisibleBoundsOverride = deterministicSafeBounds
            let smallRect = CGRect(x: 492, y: 312, width: 56, height: 56)
            if let croppedSmall = CaptureImageHelper.crop(image: iconDesktop, localRect: smallRect, screenFrame: smallSnap.frame) {
                smallOverlay.applySelectionForShowcase(smallRect, asActiveDrag: false)
                let smallSession = AnnotationSessionController(
                    baseImage: croppedSmall,
                    dpiScale: dpiScale,
                    document: AnnotationDocument(),
                    showCaptureActions: true
                )
                smallOverlay.mountAnnotation(canvasView: smallSession.canvasView, toolbarView: smallSession.toolbarView)
                try writeViewPNG(smallOverlay, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_small_selection.png"))
            }
            smallOverlay.teardown()
        }

        // 7. Full-Screen Selection Overlay verifying Unclipped 8×8 Edge Handles + Notch/Dock Safe Inset Layout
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

        // 8. LongShotController Control Capsule (Active & Paused states with ContinuousVisualEffectView maskImage)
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

        if let tallStitched = makeSyntheticTallStitchedCGImage(scale: dpiScale) {
            let lsPaused = LongShotController()
            lsPaused.start(
                screenRect: CGRect(x: 200, y: 200, width: 440, height: 360),
                initialImage: tallStitched,
                screen: targetScreen,
                dpiScale: dpiScale
            )
            lsPaused.setPausedForShowcase()
            if let lsPausedView = lsPaused.controlContentViewForShowcase {
                lsPausedView.layoutSubtreeIfNeeded()
                try writeViewPNG(lsPausedView, scale: dpiScale, to: outputDirectory.appendingPathComponent("capture_longshot_paused_hud.png"))
            }
            lsPaused.stopAndCleanup()
        }

        // 8. OCRResultPopoverController (Light & Dark, dynamic compact height & bleed-free continuous corners)
        try? FileManager.default.removeItem(at: outputDirectory.appendingPathComponent("capture_ocr_popover.png"))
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

    private static func makeSyntheticDesktopCGImage(
        logicalSize: CGSize,
        scale: CGFloat,
        drawCenterAppIconBadge: Bool = false
    ) -> CGImage? {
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

        // Simulated macOS Menu Bar (top 38pt) + MacBook camera Notch + subtle menu status pills
        let menuBarH: CGFloat = 38
        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.07, blue: 0.12, alpha: 0.62))
        ctx.fill(CGRect(x: 0, y: logicalSize.height - menuBarH, width: logicalSize.width, height: menuBarH))
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.10))
        ctx.fill(CGRect(x: 0, y: logicalSize.height - menuBarH, width: logicalSize.width, height: 0.5))

        // Left & right menu bar hint capsules so top bar reads clearly as macOS Menu Bar
        let menuItemY = logicalSize.height - 23
        for (mx, mw) in [(18.0, 14.0), (44.0, 42.0), (96.0, 28.0), (134.0, 32.0), (176.0, 28.0)] {
            ctx.addPath(CaptureGeometry.continuousRoundedPath(in: CGRect(x: mx, y: menuItemY, width: mw, height: 8), radius: 4))
            ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: mx < 25 ? 0.52 : 0.34))
            ctx.fillPath()
        }
        for (mx, mw) in [(logicalSize.width - 94, 76.0), (logicalSize.width - 132, 26.0), (logicalSize.width - 166, 22.0)] {
            ctx.addPath(CaptureGeometry.continuousRoundedPath(in: CGRect(x: mx, y: menuItemY, width: mw, height: 8), radius: 4))
            ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.36))
            ctx.fillPath()
        }

        let notchW: CGFloat = 164
        let notchRect = CGRect(x: (logicalSize.width - notchW) * 0.5, y: logicalSize.height - 32, width: notchW, height: 32)
        ctx.addPath(CaptureGeometry.continuousRoundedPath(in: notchRect, radius: 9))
        ctx.setFillColor(CGColor(srgbRed: 0.01, green: 0.01, blue: 0.02, alpha: 0.98))
        ctx.fillPath()

        // Realistic macOS Dock shelf with 6 colorful continuous-squircle app tiles + vertical Dock divider
        let tileSize: CGFloat = 30
        let tileGap: CGFloat = 7
        let leftCount = 5
        let dockPadX: CGFloat = 10
        let divSpace: CGFloat = 9
        let dockW = dockPadX
            + CGFloat(leftCount) * tileSize
            + CGFloat(leftCount - 1) * tileGap
            + divSpace + 1 + divSpace
            + tileSize
            + dockPadX
        let dockH: CGFloat = 44
        let dockRect = CGRect(x: round((logicalSize.width - dockW) * 0.5), y: 5, width: dockW, height: dockH)
        let dockPath = CaptureGeometry.continuousRoundedPath(in: dockRect, radius: 13)
        ctx.saveGState()
        ctx.addPath(dockPath)
        ctx.setFillColor(CGColor(srgbRed: 0.88, green: 0.93, blue: 1.0, alpha: 0.16))
        ctx.fillPath()
        ctx.addPath(dockPath)
        ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.24))
        ctx.setLineWidth(0.75)
        ctx.strokePath()

        let tilePalette: [(r: CGFloat, g: CGFloat, b: CGFloat, active: Bool)] = [
            (0.14, 0.62, 1.00, true),  // Finder blue
            (0.04, 0.52, 1.00, true),  // Safari azure
            (1.00, 0.64, 0.08, false), // Notes amber
            (0.18, 0.82, 0.36, true),  // Messages emerald
            (0.40, 0.38, 0.92, false), // System/Xcode indigo
            (0.44, 0.76, 0.96, false)  // Downloads folder sky
        ]

        var tileX = dockRect.minX + dockPadX
        let tileY = dockRect.minY + 8
        for (idx, spec) in tilePalette.enumerated() {
            if idx == leftCount {
                let divX = round(tileX - tileGap + divSpace) + 0.5
                ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.26))
                ctx.setLineWidth(1.0)
                ctx.move(to: CGPoint(x: divX, y: dockRect.minY + 9))
                ctx.addLine(to: CGPoint(x: divX, y: dockRect.maxY - 9))
                ctx.strokePath()
                tileX = floor(divX) + 1 + divSpace
            }

            let tRect = CGRect(x: tileX, y: tileY, width: tileSize, height: tileSize)
            let tPath = CaptureGeometry.continuousRoundedPath(in: tRect, radius: 7.5)
            ctx.addPath(tPath)
            ctx.setFillColor(CGColor(srgbRed: spec.r, green: spec.g, blue: spec.b, alpha: 0.92))
            ctx.fillPath()

            // Subtle inner glass highlight glyph + specular border so each Dock tile reads like a real app icon
            let glyphRect = tRect.insetBy(dx: 7.5, dy: 7.5)
            ctx.addPath(CaptureGeometry.continuousRoundedPath(in: glyphRect, radius: 4))
            ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.32))
            ctx.fillPath()

            ctx.addPath(tPath)
            ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.30))
            ctx.setLineWidth(0.6)
            ctx.strokePath()

            if spec.active {
                ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.78))
                ctx.fillEllipse(in: CGRect(x: tRect.midX - 1.5, y: dockRect.minY + 2.5, width: 3.0, height: 3.0))
            }

            tileX += tileSize + tileGap
        }
        ctx.restoreGState()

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

        if drawCenterAppIconBadge {
            let badgeRect = CGRect(x: 492, y: 312, width: 56, height: 56)
            let badgePath = CaptureGeometry.continuousRoundedPath(in: badgeRect, radius: 13)
            ctx.saveGState()
            ctx.addPath(badgePath)
            ctx.clip()
            let badgeColors = [
                CGColor(srgbRed: 0.06, green: 0.56, blue: 1.0, alpha: 1.0),
                CGColor(srgbRed: 0.24, green: 0.34, blue: 0.94, alpha: 1.0)
            ] as CFArray
            if let bGrad = CGGradient(colorsSpace: cs, colors: badgeColors, locations: [0.0, 1.0]) {
                ctx.drawLinearGradient(
                    bGrad,
                    start: CGPoint(x: badgeRect.minX, y: badgeRect.maxY),
                    end: CGPoint(x: badgeRect.maxX, y: badgeRect.minY),
                    options: []
                )
            }
            // Crisp white camera/crosshair glyph inside the 56×56 app icon tile
            let innerRing = badgeRect.insetBy(dx: 14, dy: 14)
            ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.92))
            ctx.setLineWidth(2.6)
            ctx.strokeEllipse(in: innerRing)
            ctx.setFillColor(CGColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.95))
            ctx.fillEllipse(in: badgeRect.insetBy(dx: 23, dy: 23))
            ctx.restoreGState()
        }

        return ctx.makeImage()
    }

    private static func makeSyntheticTallStitchedCGImage(scale: CGFloat) -> CGImage? {
        let logicalW: CGFloat = 440
        let logicalH: CGFloat = 1080
        let w = Int(logicalW * scale)
        let h = Int(logicalH * scale)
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

        ctx.setFillColor(CGColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: logicalW, height: logicalH))

        // Top header bar
        ctx.setFillColor(CGColor(srgbRed: 0.90, green: 0.92, blue: 0.95, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: logicalH - 42, width: logicalW, height: 42))
        ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1.0))
        ctx.fill(CGRect(x: 24, y: logicalH - 148, width: logicalW - 48, height: 82))

        // Repeating article sections across the tall stitched scroll capture
        let sectionColors: [CGColor] = [
            CGColor(srgbRed: 0.14, green: 0.62, blue: 1.0, alpha: 0.18),
            CGColor(srgbRed: 0.18, green: 0.80, blue: 0.46, alpha: 0.18),
            CGColor(srgbRed: 0.42, green: 0.40, blue: 0.94, alpha: 0.18)
        ]
        var cursorY = logicalH - 188
        for idx in 0..<4 {
            ctx.setFillColor(CGColor(srgbRed: 0.18, green: 0.22, blue: 0.28, alpha: 0.88))
            ctx.fill(CGRect(x: 24, y: cursorY, width: 250, height: 14))
            cursorY -= 24
            ctx.setFillColor(CGColor(srgbRed: 0.42, green: 0.48, blue: 0.56, alpha: 0.55))
            ctx.fill(CGRect(x: 24, y: cursorY, width: logicalW - 48, height: 10))
            cursorY -= 18
            ctx.fill(CGRect(x: 24, y: cursorY, width: logicalW - 84, height: 10))
            cursorY -= 78
            let cardRect = CGRect(x: 24, y: cursorY, width: logicalW - 48, height: 62)
            ctx.addPath(CaptureGeometry.continuousRoundedPath(in: cardRect, radius: 8))
            ctx.setFillColor(sectionColors[idx % sectionColors.count])
            ctx.fillPath()
            cursorY -= 38
        }
        return ctx.makeImage()
    }
}
