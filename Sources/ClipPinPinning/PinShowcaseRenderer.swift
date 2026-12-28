import AppKit
import CoreGraphics
import Foundation
import ClipPinCore
import ClipPinAnnotation

/// Zero-overhead deterministic `@2x` visual showcase renderer for floating desktop pins.
/// Holds zero static state, never touches user `ClipPinStorage`, and tears down all views after export.
public enum PinShowcaseRenderer {
    @MainActor
    @discardableResult
    public static func renderShowcasePNGs(into outputDirectory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let dpiScale: CGFloat = 2.0
        guard let baseCard = makeShowcaseBaseCard(dpiScale: dpiScale) else {
            return []
        }
        let sampleDocument = makeShowcaseAnnotationDocument()
        var exportedURLs: [URL] = []

        let themes: [(suffix: String, appearanceName: NSAppearance.Name)] = [
            ("light", .aqua),
            ("dark", .darkAqua)
        ]

        // 1. Collapsed Mini Pill — Circular Image Thumbnail Capsule (Light & Dark)
        do {
            let ctrl = makeIsolatedController(
                payload: .image(baseImage: baseCard, dpiScale: dpiScale, document: sampleDocument, storedImageRelPath: nil),
                frame: CGRect(x: 160, y: 160, width: 360, height: 220)
            )
            ctrl.toggleCollapse(animated: false)
            for theme in themes {
                let url = outputDirectory.appendingPathComponent("pin_mini_image_\(theme.suffix).png")
                try exportPanelPNG(ctrl.panel, appearanceName: theme.appearanceName, scale: dpiScale, to: url)
                exportedURLs.append(url)
            }
            ctrl.close(pushToClosedStack: false)
        }

        // 2. Collapsed Mini Pill — Code Symbol Capsule (Light & Dark)
        let codeSnippet = """
        // ClipPin 原生低内存剪贴板 + 截图贴图工作流
        let bytes = ProcessMetrics.currentPhysFootprintBytes()
        let storage = ClipPinStorage.shared
        let items = storage.fetchItems(query: "OCR", limit: 200)
        print("常驻内存：\\(bytes / 1024 / 1024) MB · 命中 \\(items.count) 条")
        """
        do {
            let codeFrame = PinUtilities.initialTextPlacement(text: codeSnippet, near: nil, cascadeIndex: 0)
            let ctrl = makeIsolatedController(payload: .text(codeSnippet), frame: codeFrame)
            ctrl.toggleCollapse(animated: false)
            for theme in themes {
                let url = outputDirectory.appendingPathComponent("pin_mini_code_\(theme.suffix).png")
                try exportPanelPNG(ctrl.panel, appearanceName: theme.appearanceName, scale: dpiScale, to: url)
                exportedURLs.append(url)
            }
            ctrl.close(pushToClosedStack: false)
        }

        // 3. Collapsed Mini Pill — Prose Note Symbol Capsule (Light & Dark)
        let noteSnippet = "会议纪要：本周完成 Maccy 与 PixPin 合一替换方案，常驻物理内存 < 35 MB。"
        do {
            let noteFrame = PinUtilities.initialTextPlacement(text: noteSnippet, near: nil, cascadeIndex: 1)
            let ctrl = makeIsolatedController(payload: .text(noteSnippet), frame: noteFrame)
            ctrl.toggleCollapse(animated: false)
            for theme in themes {
                let url = outputDirectory.appendingPathComponent("pin_mini_note_\(theme.suffix).png")
                try exportPanelPNG(ctrl.panel, appearanceName: theme.appearanceName, scale: dpiScale, to: url)
                exportedURLs.append(url)
            }
            ctrl.close(pushToClosedStack: false)
        }

        // 4. Image Pin with Hover Action Strip + Active `⌘E` Secondary Annotation Accent Glow (Light & Dark)
        do {
            let ctrl = makeIsolatedController(
                payload: .image(baseImage: baseCard, dpiScale: dpiScale, document: sampleDocument, storedImageRelPath: nil),
                frame: CGRect(x: 160, y: 160, width: 360, height: 220)
            )
            ctrl.setShowcaseHoverAndAnnotating(hovered: true, activeAnnotatingAppearance: true)
            for theme in themes {
                let url = outputDirectory.appendingPathComponent("pin_hover_annotating_\(theme.suffix).png")
                try exportPanelPNG(ctrl.panel, appearanceName: theme.appearanceName, scale: dpiScale, to: url)
                exportedURLs.append(url)
            }
            ctrl.close(pushToClosedStack: false)
        }

        // 5. Image Pin with Click-Through Lock Badge (`⌘L`) + Amber Rim Glow (Light & Dark)
        do {
            let ctrl = makeIsolatedController(
                payload: .image(baseImage: baseCard, dpiScale: dpiScale, document: sampleDocument, storedImageRelPath: nil),
                frame: CGRect(x: 160, y: 160, width: 360, height: 220)
            )
            ctrl.setShowcaseClickThroughLocked(true)
            for theme in themes {
                let url = outputDirectory.appendingPathComponent("pin_locked_\(theme.suffix).png")
                try exportPanelPNG(ctrl.panel, appearanceName: theme.appearanceName, scale: dpiScale, to: url)
                exportedURLs.append(url)
            }
            ctrl.close(pushToClosedStack: false)
        }

        // 6. Code-Flavored Text Pin Card with Monospaced Font, 0.5pt Hairline & Bordered Quick-Copy Pill (Light & Dark)
        do {
            let codeFrame = PinUtilities.initialTextPlacement(text: codeSnippet, near: nil, cascadeIndex: 2)
            let ctrl = makeIsolatedController(payload: .text(codeSnippet), frame: codeFrame)
            for theme in themes {
                let url = outputDirectory.appendingPathComponent("pin_text_code_\(theme.suffix).png")
                try exportPanelPNG(ctrl.panel, appearanceName: theme.appearanceName, scale: dpiScale, to: url)
                exportedURLs.append(url)
            }
            ctrl.close(pushToClosedStack: false)
        }

        // 7. Selectable OCR text, highlight toggle and QR link actions (Light & Dark)
        do {
            let demoBlocks = [
                RecognizedTextBlock(
                    text: "ClipPin @2x Retina 贴图离线 OCR",
                    normalizedRect: CGRect(x: 0.06, y: 0.60, width: 0.62, height: 0.12)
                ),
                RecognizedTextBlock(
                    text: "支持二维码链接一键打开与图中高亮框分段复制。",
                    normalizedRect: CGRect(x: 0.06, y: 0.42, width: 0.78, height: 0.12)
                )
            ]
            let demoOCR = OCRAnalysisResult(
                blocks: demoBlocks,
                qrPayloads: ["https://developer.apple.com/design/human-interface-guidelines/macos"],
                fullText: "ClipPin @2x Retina 贴图离线 OCR\n支持二维码链接一键打开与图中高亮框分段复制。"
            )
            let vc = OCRResultsViewController(
                result: demoOCR,
                onCopyText: { _ in },
                onOpenURL: { _ in },
                onSetHighlights: { _ in },
                onClose: {}
            )
            let popSize = vc.contentSize
            let host = PinShowcasePopoverSurfaceView(frame: NSRect(origin: .zero, size: popSize))
            let contentView = vc.view
            contentView.frame = host.bounds
            contentView.autoresizingMask = [.width, .height]
            host.addSubview(contentView)

            for theme in themes {
                let url = outputDirectory.appendingPathComponent("pin_ocr_popover_\(theme.suffix).png")
                try exportStandaloneViewPNG(
                    host,
                    cornerRadius: 13.0,
                    appearanceName: theme.appearanceName,
                    scale: dpiScale,
                    to: url
                )
                exportedURLs.append(url)
            }
        }

        // 8. Image Pin with Interactive OCRHighlightButton Boxes (Over Dark & Light Image Regions) + HUD Toast (Light & Dark)
        if let ocrShowcase = makeShowcaseOCRDualZoneCard(dpiScale: dpiScale) {
            let ctrl = makeIsolatedController(
                payload: .image(
                    baseImage: ocrShowcase.image,
                    dpiScale: dpiScale,
                    document: AnnotationDocument(),
                    storedImageRelPath: nil
                ),
                frame: CGRect(x: 160, y: 160, width: ocrShowcase.logicalSize.width, height: ocrShowcase.logicalSize.height)
            )
            ctrl.setShowcaseOCRHighlights(
                blocks: ocrShowcase.blocks,
                hoveredBlockIndex: 1,
                hudMessage: "识别完成：点击高亮框可复制"
            )
            for theme in themes {
                let url = outputDirectory.appendingPathComponent("pin_ocr_highlights_\(theme.suffix).png")
                try exportPanelPNG(ctrl.panel, appearanceName: theme.appearanceName, scale: dpiScale, to: url)
                exportedURLs.append(url)
            }
            ctrl.close(pushToClosedStack: false)
        }

        // 9. 90° Clockwise Rotated Vector-Annotated Image Pin (`⌘R` real pipeline: swapped portrait 220×360, co-rotated box/arrow/serial, upright unclipped text callout & HUD)
        do {
            var rotationDoc = AnnotationDocument()
            rotationDoc.items = [
                AnnotationItem(payload: .shape(
                    kind: .rectangle,
                    rect: NormalizedRect(x: 0.055, y: 0.57, width: 0.525, height: 0.32),
                    color: .red,
                    lineWidth: 2.5,
                    isFilled: false,
                    isRounded: true
                )),
                AnnotationItem(payload: .arrow(
                    start: NormalizedPoint(x: 0.60, y: 0.73),
                    end: NormalizedPoint(x: 0.755, y: 0.73),
                    color: .red,
                    lineWidth: 3.0,
                    hasArrowhead: true
                )),
                AnnotationItem(payload: .serial(
                    center: NormalizedPoint(x: 0.82, y: 0.73),
                    number: 1,
                    radiusPoints: 14.0,
                    color: .red,
                    isFilled: true
                )),
                AnnotationItem(payload: .text(
                    origin: NormalizedPoint(x: 0.675, y: 0.175),
                    text: "矢量旋转",
                    fontSize: 12.5,
                    isBold: true,
                    color: .red,
                    hasPillBackground: true
                ))
            ]
            rotationDoc.serialNextNumber = 2

            let ctrl = makeIsolatedController(
                payload: .image(baseImage: baseCard, dpiScale: dpiScale, document: rotationDoc, storedImageRelPath: nil),
                frame: CGRect(x: 160, y: 160, width: 360, height: 220)
            )
            _ = ctrl.rotateImage90(clockwise: true, showFeedback: false)
            ctrl.setShowcaseHUDMessage("已顺时针旋转 90°")

            for theme in themes {
                let url = outputDirectory.appendingPathComponent("pin_rotated_90_\(theme.suffix).png")
                try exportPanelPNG(ctrl.panel, appearanceName: theme.appearanceName, scale: dpiScale, to: url)
                exportedURLs.append(url)
            }
            ctrl.close(pushToClosedStack: false)
        }

        return exportedURLs
    }

    // MARK: - Helpers

    @MainActor
    private static func makeIsolatedController(
        payload: PinContentPayload,
        frame: CGRect
    ) -> PinPanelController {
        PinPanelController(
            payload: payload,
            initialFrame: frame,
            initialZoom: 1.0,
            initialOpacity: 1.0,
            onClose: { _, _ in },
            onStateChanged: {},
            onToggleAllVisibility: {}
        )
    }

    @MainActor
    private static func exportPanelPNG(
        _ panel: PinPanel,
        appearanceName: NSAppearance.Name,
        scale: CGFloat,
        to destinationURL: URL
    ) throws {
        guard let appearance = NSAppearance(named: appearanceName),
              let contentView = panel.contentView else {
            return
        }
        panel.appearance = appearance
        contentView.appearance = appearance
        invalidateHierarchy(contentView)
        contentView.layoutSubtreeIfNeeded()

        let size = contentView.bounds.size
        guard size.width >= 2, size.height >= 2 else { return }
        let pxW = max(2, Int((size.width * scale).rounded()))
        let pxH = max(2, Int((size.height * scale).rounded()))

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
        ) else {
            return
        }
        rep.size = size

        appearance.performAsCurrentDrawingAppearance {
            contentView.cacheDisplay(in: contentView.bounds, to: rep)
        }

        if let data = rep.representation(using: .png, properties: [:]) {
            try data.write(to: destinationURL, options: .atomic)
        }
    }

    @MainActor
    private static func exportStandaloneViewPNG(
        _ view: NSView,
        cornerRadius: CGFloat,
        appearanceName: NSAppearance.Name,
        scale: CGFloat,
        to destinationURL: URL
    ) throws {
        guard let appearance = NSAppearance(named: appearanceName) else { return }
        view.appearance = appearance
        invalidateHierarchy(view)
        view.layoutSubtreeIfNeeded()

        let size = view.bounds.size
        guard size.width >= 2, size.height >= 2 else { return }
        let pxW = max(2, Int((size.width * scale).rounded()))
        let pxH = max(2, Int((size.height * scale).rounded()))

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
        ) else {
            return
        }
        rawRep.size = size

        appearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: rawRep)
        }

        if cornerRadius > 0, let rawCG = rawRep.cgImage {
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
                let clipPath = PinUtilities.continuousRoundedPath(
                    in: CGRect(origin: .zero, size: size),
                    radius: cornerRadius
                )
                ctx.addPath(clipPath)
                ctx.clip()
                ctx.draw(rawCG, in: CGRect(origin: .zero, size: size))
                ctx.restoreGState()
                if let maskedCG = ctx.makeImage() {
                    let finalRep = NSBitmapImageRep(cgImage: maskedCG)
                    finalRep.size = size
                    if let data = finalRep.representation(using: .png, properties: [:]) {
                        try data.write(to: destinationURL, options: .atomic)
                        return
                    }
                }
            }
        }

        if let data = rawRep.representation(using: .png, properties: [:]) {
            try data.write(to: destinationURL, options: .atomic)
        }
    }

    @MainActor
    private static func invalidateHierarchy(_ view: NSView) {
        view.needsLayout = true
        view.needsDisplay = true
        for sub in view.subviews {
            invalidateHierarchy(sub)
        }
    }

    private static func makeShowcaseBaseCard(dpiScale: CGFloat) -> CGImage? {
        let logicalW: CGFloat = 360
        let logicalH: CGFloat = 220
        let pxW = Int(logicalW * dpiScale)
        let pxH = Int(logicalH * dpiScale)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.scaleBy(x: dpiScale, y: dpiScale)

        let gradColors = [
            CGColor(srgbRed: 0.08, green: 0.12, blue: 0.22, alpha: 1.0),
            CGColor(srgbRed: 0.11, green: 0.23, blue: 0.37, alpha: 1.0)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: gradColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: logicalH),
                end: CGPoint(x: logicalW, y: 0),
                options: []
            )
        }

        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.05)
        ctx.setLineWidth(1)
        for x in stride(from: 24, to: logicalW, by: 24) {
            ctx.move(to: CGPoint(x: x, y: 0))
            ctx.addLine(to: CGPoint(x: x, y: logicalH))
        }
        for y in stride(from: 24, to: logicalH, by: 24) {
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: logicalW, y: y))
        }
        ctx.strokePath()

        ctx.setFillColor(red: 0.18, green: 0.72, blue: 0.92, alpha: 0.16)
        ctx.fillEllipse(in: CGRect(x: logicalW - 140, y: logicalH - 118, width: 152, height: 152))

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 20, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        ("ClipPin @2x Retina Pin" as NSString).draw(at: NSPoint(x: 22, y: logicalH - 86), withAttributes: titleAttrs)

        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.78)
        ]
        let dragModifier = LocalShortcutAction.pinDragExport.defaultCombo.displayString
        ("双指捏合缩放 · 磁吸对齐 · \(dragModifier)拖拽导出 · 双击折叠胶囊" as NSString)
            .draw(at: NSPoint(x: 22, y: logicalH - 110), withAttributes: subAttrs)

        let cardRect = NSRect(x: 26, y: 30, width: 176, height: 54)
        let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 8, yRadius: 8)
        NSColor.white.withAlphaComponent(0.08).setFill()
        cardPath.fill()

        ("原生零依赖 · 离线 OCR" as NSString).draw(
            at: NSPoint(x: 38, y: 60),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor(srgbRed: 0.68, green: 0.90, blue: 1.0, alpha: 1.0)
            ]
        )
        ("RAM < 35 MB · 144 DPI" as NSString).draw(
            at: NSPoint(x: 38, y: 39),
            withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11.0, weight: .semibold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.92)
            ]
        )

        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private static func makeShowcaseOCRDualZoneCard(
        dpiScale: CGFloat
    ) -> (image: CGImage, logicalSize: CGSize, blocks: [RecognizedTextBlock])? {
        let logicalW: CGFloat = 380.0
        let logicalH: CGFloat = 240.0
        let pxW = Int(logicalW * dpiScale)
        let pxH = Int(logicalH * dpiScale)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.scaleBy(x: dpiScale, y: dpiScale)

        // 1. Dark upper banner & outer frame (tests OCRHighlightButton & HUD contrast over DARK pixels)
        let darkGradColors = [
            CGColor(srgbRed: 0.06, green: 0.10, blue: 0.19, alpha: 1.0),
            CGColor(srgbRed: 0.10, green: 0.19, blue: 0.32, alpha: 1.0)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: darkGradColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: logicalH),
                end: CGPoint(x: logicalW, y: 0),
                options: []
            )
        }

        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.045)
        ctx.setLineWidth(1)
        for x in stride(from: 24, to: logicalW, by: 24) {
            ctx.move(to: CGPoint(x: x, y: 126))
            ctx.addLine(to: CGPoint(x: x, y: logicalH))
        }
        ctx.strokePath()

        // 2. Bright crisp paper-white document card in lower region (tests OCRHighlightButton contrast over LIGHT pixels)
        let paperRect = CGRect(x: 14, y: 18, width: logicalW - 28, height: 112)
        let paperPath = PinUtilities.continuousRoundedPath(in: paperRect, radius: 9.0)
        ctx.saveGState()
        ctx.addPath(paperPath)
        ctx.setFillColor(CGColor(srgbRed: 0.975, green: 0.982, blue: 0.995, alpha: 1.0))
        ctx.fillPath()
        ctx.addPath(paperPath)
        ctx.setLineWidth(0.75)
        ctx.setStrokeColor(CGColor(srgbRed: 0.78, green: 0.83, blue: 0.90, alpha: 0.90))
        ctx.strokePath()
        ctx.restoreGState()

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        // Subtle eyebrow on top-left (kept left of top-right hover action strip)
        let eyebrowAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10.0, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 0.56, green: 0.80, blue: 1.0, alpha: 0.86)
        ]
        ("VISION LIVE TEXT · @2X" as NSString).draw(at: NSPoint(x: 20, y: 210), withAttributes: eyebrowAttrs)

        var blocks: [RecognizedTextBlock] = []

        func drawTrackedLine(
            _ text: String,
            at origin: NSPoint,
            font: NSFont,
            color: NSColor
        ) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color
            ]
            let ns = text as NSString
            ns.draw(at: origin, withAttributes: attrs)
            let sz = ns.size(withAttributes: attrs)
            let normRect = CGRect(
                x: origin.x / logicalW,
                y: (origin.y + 1.0) / logicalH,
                width: ceil(sz.width) / logicalW,
                height: max(12.0, ceil(sz.height) - 2.0) / logicalH
            )
            blocks.append(RecognizedTextBlock(text: text, normalizedRect: normRect))
        }

        // Block 0: White headline over DARK navy region (well below top-right hover strip y=205..233)
        drawTrackedLine(
            "ClipPin @2x 离线文字识别",
            at: NSPoint(x: 22, y: 158),
            font: NSFont.systemFont(ofSize: 18.0, weight: .bold),
            color: .white
        )

        // Block 1: Dark slate ink over BRIGHT paper-white card (rendered in HOVERED state in showcase!)
        drawTrackedLine(
            "点击图中高亮框即可分段复制文字",
            at: NSPoint(x: 28, y: 92),
            font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
            color: NSColor(srgbRed: 0.08, green: 0.12, blue: 0.20, alpha: 1.0)
        )

        // Block 2: Secondary dark ink over BRIGHT paper-white card (rendered in IDLE state, well above HUD y=10..34)
        drawTrackedLine(
            "常驻内存 < 35 MB · 纯原生零外部依赖",
            at: NSPoint(x: 28, y: 58),
            font: NSFont.systemFont(ofSize: 12.0, weight: .medium),
            color: NSColor(srgbRed: 0.24, green: 0.30, blue: 0.40, alpha: 1.0)
        )

        NSGraphicsContext.restoreGraphicsState()
        guard let cgImg = ctx.makeImage() else { return nil }
        return (cgImg, CGSize(width: logicalW, height: logicalH), blocks)
    }

    private static func makeShowcaseAnnotationDocument() -> AnnotationDocument {
        var doc = AnnotationDocument()
        doc.items = [
            AnnotationItem(payload: .shape(
                kind: .rectangle,
                rect: NormalizedRect(x: 0.055, y: 0.57, width: 0.525, height: 0.32),
                color: .red,
                lineWidth: 2.5,
                isFilled: false,
                isRounded: true
            )),
            AnnotationItem(payload: .arrow(
                start: NormalizedPoint(x: 0.60, y: 0.73),
                end: NormalizedPoint(x: 0.79, y: 0.73),
                color: .red,
                lineWidth: 3.0,
                hasArrowhead: true
            )),
            AnnotationItem(payload: .serial(
                center: NormalizedPoint(x: 0.855, y: 0.73),
                number: 1,
                radiusPoints: 14.0,
                color: .red,
                isFilled: true
            ))
        ]
        doc.serialNextNumber = 2
        return doc
    }
}

private final class PinShowcasePopoverSurfaceView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 4, bounds.height > 4,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let radius: CGFloat = 13.0
            let fill = isDark
                ? NSColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 0.97)
                : NSColor(srgbRed: 0.945, green: 0.948, blue: 0.962, alpha: 0.98)

            ctx.saveGState()
            let outerPath = PinUtilities.continuousRoundedPath(in: bounds, radius: radius)
            ctx.addPath(outerPath)
            ctx.clip()
            ctx.setFillColor(fill.cgColor)
            ctx.fill(bounds)

            let outerStroke = PinUtilities.continuousRoundedPath(
                in: bounds.insetBy(dx: 0.25, dy: 0.25),
                radius: radius - 0.25
            )
            ctx.addPath(outerStroke)
            ctx.setLineWidth(0.5)
            ctx.setStrokeColor((isDark
                ? NSColor.black.withAlphaComponent(0.55)
                : NSColor.black.withAlphaComponent(0.16)).cgColor)
            ctx.strokePath()

            let innerStroke = PinUtilities.continuousRoundedPath(
                in: bounds.insetBy(dx: 0.75, dy: 0.75),
                radius: radius - 0.75
            )
            ctx.addPath(innerStroke)
            ctx.setLineWidth(0.5)
            ctx.setStrokeColor((isDark
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor.white.withAlphaComponent(0.75)).cgColor)
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
}
