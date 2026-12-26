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

        // 7. PinOCRPopoverViewController — Sonoma/Sequoia Dynamic Height, 0px Flush Text & QR URL "打开" (Light & Dark)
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
            let vc = PinOCRPopoverViewController(
                result: demoOCR,
                onCopyText: { _ in },
                onOpenURL: { _ in },
                onClearHighlights: {},
                onClose: {}
            )
            let popSize = vc.computedPopoverSize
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
        ("双指捏合缩放 · 磁吸对齐 · ⌘拖拽导出 · 双击折叠胶囊" as NSString)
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
