import AppKit
import ClipPinAnnotation
import ClipPinClipboard
import ClipPinCore
import ClipPinPinning
import CoreGraphics

enum DemoPreviewHelper {
    static func launch(settingsController: SettingsWindowController) {
        let now = Date()
        let demoRecords: [ClipboardItemRecord] = [
            ClipboardItemRecord(
                id: 101,
                contentType: .text,
                textContent: """
                // ClipPin 原生低内存剪贴板 + 截图贴图工作流
                let storage = ClipPinStorage.shared
                let items = storage.fetchItems(query: "OCR", limit: 200)
                print("命中记录：\\(items.count) 条")
                """,
                contentHash: "demo-101",
                byteSize: 162,
                sourceAppBundleID: "com.apple.Terminal",
                sourceAppName: "终端",
                firstCopiedAt: now.addingTimeInterval(-3600 * 5),
                lastCopiedAt: now.addingTimeInterval(-120),
                copyCount: 3,
                isPinned: true
            ),
            ClipboardItemRecord(
                id: 102,
                contentType: .text,
                textContent: "会议纪要：本周完成 Maccy 与 PixPin 合一替换方案，目标常驻物理内存控制在 45 MB 以内，同时保留双栏搜索、向量标注、滚动长截图与离线中文 OCR。",
                contentHash: "demo-102",
                byteSize: 198,
                sourceAppBundleID: "com.apple.Notes",
                sourceAppName: "备忘录",
                firstCopiedAt: now.addingTimeInterval(-7200),
                lastCopiedAt: now.addingTimeInterval(-600),
                copyCount: 2,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 103,
                contentType: .text,
                textContent: "https://developer.apple.com/documentation/screencapturekit",
                contentHash: "demo-103",
                byteSize: 58,
                sourceAppBundleID: "com.apple.Safari",
                sourceAppName: "Safari 浏览器",
                firstCopiedAt: now.addingTimeInterval(-10800),
                lastCopiedAt: now.addingTimeInterval(-1500),
                copyCount: 1,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 104,
                contentType: .file,
                textContent: "/Users/jafekin/Pictures/截图/ClipPin_2026-12-27_00-35-10.png\n/Users/jafekin/Codes/ClipPin/README.md",
                contentHash: "demo-104",
                byteSize: 96,
                sourceAppBundleID: "com.apple.finder",
                sourceAppName: "访达",
                firstCopiedAt: now.addingTimeInterval(-18000),
                lastCopiedAt: now.addingTimeInterval(-2400),
                copyCount: 1,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 105,
                contentType: .text,
                textContent: "bash scripts/build_app.sh && open -a ClipPin",
                contentHash: "demo-105",
                byteSize: 42,
                sourceAppBundleID: "com.apple.Terminal",
                sourceAppName: "终端",
                firstCopiedAt: now.addingTimeInterval(-26000),
                lastCopiedAt: now.addingTimeInterval(-4200),
                copyCount: 4,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 106,
                contentType: .text,
                textContent: "com.depthpicture.pixpin.metadata",
                contentHash: "demo-106",
                byteSize: 32,
                sourceAppBundleID: "com.apple.dt.Xcode",
                sourceAppName: "Xcode",
                firstCopiedAt: now.addingTimeInterval(-40000),
                lastCopiedAt: now.addingTimeInterval(-8000),
                copyCount: 1,
                isPinned: false
            )
        ]

        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // 1. Open Clipboard Dual-Pane panel on the left side.
        ClipboardPanelController.shared.showPanel(
            withRecordsOverride: demoRecords,
            forcePreviewExpanded: true
        )
        if let clipWindow = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 800 }) {
            let clipX = max(visible.minX + 18, visible.minX + 24)
            let clipY = max(visible.minY + 40, visible.midY - clipWindow.frame.height / 2 + 20)
            clipWindow.setFrameOrigin(NSPoint(x: clipX, y: clipY))
        }

        // 2. Open Settings window on Hotkeys tab showing live PixPin/Maccy conflict status.
        let settingsWidth: CGFloat = 680
        let settingsHeight: CGFloat = 536
        let settingsX = max(visible.minX + 24, visible.maxX - settingsWidth - 24)
        let settingsY = max(visible.minY + 240, visible.maxY - settingsHeight - 28)
        settingsController.showWindow(
            tab: .hotkeys,
            origin: NSPoint(x: settingsX, y: settingsY)
        )

        // 3. Open one crisp @2x vector sample Pin window near bottom-right.
        if let sampleCG = renderSamplePinCard(dpiScale: 2.0) {
            let pinWidth: CGFloat = 340
            let pinHeight: CGFloat = 198
            let pinX = max(visible.minX + 24, visible.maxX - pinWidth - 36)
            let pinY = max(visible.minY + 28, settingsY - pinHeight - 22)
            PinWindowManager.shared.pinImage(
                baseImage: sampleCG,
                dpiScale: 2.0,
                document: AnnotationDocument(),
                initialScreenFrame: CGRect(x: pinX, y: pinY, width: pinWidth, height: pinHeight)
            )
        }
    }

    private static func renderSamplePinCard(dpiScale: CGFloat) -> CGImage? {
        let logicalWidth: CGFloat = 340
        let logicalHeight: CGFloat = 198
        let pixelWidth = Int(logicalWidth * dpiScale)
        let pixelHeight = Int(logicalHeight * dpiScale)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.scaleBy(x: dpiScale, y: dpiScale)

        // Deep slate-indigo gradient backdrop
        let gradColors = [
            CGColor(srgbRed: 0.09, green: 0.12, blue: 0.21, alpha: 1.0),
            CGColor(srgbRed: 0.12, green: 0.24, blue: 0.38, alpha: 1.0)
        ] as CFArray
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: logicalHeight),
                end: CGPoint(x: logicalWidth, y: 0),
                options: []
            )
        }

        // Subtle grid accent
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.05)
        ctx.setLineWidth(1)
        for x in stride(from: 24, to: logicalWidth, by: 24) {
            ctx.move(to: CGPoint(x: x, y: 0))
            ctx.addLine(to: CGPoint(x: x, y: logicalHeight))
        }
        for y in stride(from: 24, to: logicalHeight, by: 24) {
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: logicalWidth, y: y))
        }
        ctx.strokePath()

        // Glowing cyan/teal accent ring
        ctx.setFillColor(red: 0.19, green: 0.72, blue: 0.90, alpha: 0.18)
        ctx.fillEllipse(in: CGRect(x: logicalWidth - 132, y: logicalHeight - 108, width: 140, height: 140))

        // AppKit text drawing inside flipped/unflipped context
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        // Pill badge top-left
        let badgeRect = NSRect(x: 20, y: logicalHeight - 44, width: 112, height: 22)
        let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 11, yRadius: 11)
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.95, alpha: 0.22).setFill()
        badgePath.fill()
        NSColor(srgbRed: 0.35, green: 0.85, blue: 1.0, alpha: 0.45).setStroke()
        badgePath.lineWidth = 1
        badgePath.stroke()

        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 0.72, green: 0.93, blue: 1.0, alpha: 1.0)
        ]
        ("桌面悬浮贴图 · 示例" as NSString).draw(at: NSPoint(x: 31, y: logicalHeight - 40), withAttributes: badgeAttrs)

        // Main heading
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 20, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        ("ClipPin @2x Retina" as NSString).draw(at: NSPoint(x: 20, y: logicalHeight - 82), withAttributes: titleAttrs)

        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.78)
        ]
        ("滚轮缩放 · ⌥滚轮调透明度 · 双击折叠 · ⌘E 二次标注" as NSString)
            .draw(at: NSPoint(x: 20, y: logicalHeight - 104), withAttributes: subAttrs)

        // Mock vector callout annotation box + arrow
        let calloutRect = NSRect(x: 20, y: 26, width: 170, height: 48)
        let calloutPath = NSBezierPath(roundedRect: calloutRect, xRadius: 8, yRadius: 8)
        NSColor(srgbRed: 1.0, green: 0.32, blue: 0.32, alpha: 0.14).setFill()
        calloutPath.fill()
        NSColor(srgbRed: 1.0, green: 0.38, blue: 0.34, alpha: 0.95).setStroke()
        calloutPath.lineWidth = 2.0
        calloutPath.stroke()

        let metricTitle: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 1.0, green: 0.72, blue: 0.68, alpha: 1.0)
        ]
        ("原生零依赖 · 离线 OCR" as NSString).draw(at: NSPoint(x: 32, y: 54), withAttributes: metricTitle)

        let metricVal: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.92)
        ]
        ("PNG 144 DPI · ESC 归档" as NSString).draw(at: NSPoint(x: 32, y: 35), withAttributes: metricVal)

        // Serial badge #1
        let serialRect = NSRect(x: 274, y: 34, width: 34, height: 34)
        let serialPath = NSBezierPath(ovalIn: serialRect)
        NSColor(srgbRed: 1.0, green: 0.35, blue: 0.32, alpha: 1.0).setFill()
        serialPath.fill()
        let numAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        ("1" as NSString).draw(at: NSPoint(x: 286.5, y: 41.5), withAttributes: numAttrs)

        // Connecting arrow from callout to serial badge
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 196, y: 51))
        arrow.line(to: NSPoint(x: 266, y: 51))
        arrow.lineWidth = 2.4
        arrow.lineCapStyle = .round
        NSColor(srgbRed: 1.0, green: 0.38, blue: 0.34, alpha: 0.95).setStroke()
        arrow.stroke()

        let arrowHead = NSBezierPath()
        arrowHead.move(to: NSPoint(x: 258, y: 57))
        arrowHead.line(to: NSPoint(x: 268, y: 51))
        arrowHead.line(to: NSPoint(x: 258, y: 45))
        arrowHead.lineWidth = 2.4
        arrowHead.lineJoinStyle = .round
        arrowHead.lineCapStyle = .round
        arrowHead.stroke()

        NSGraphicsContext.restoreGraphicsState()

        return ctx.makeImage()
    }
}
