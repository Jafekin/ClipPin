import AppKit
import ApplicationServices
import ClipPinAnnotation
import ClipPinClipboard
import ClipPinCore
import ClipPinPinning
import CoreGraphics
import Foundation

enum DemoPreviewHelper {
    private static var tempAssetsDirectory: URL?

    // MARK: - Interactive Demo Preview (`--demo-preview`)

    static func launch(settingsController: SettingsWindowController) {
        let demoRecords = buildRichDemoRecords()

        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // 1. Open Clipboard Dual-Pane panel on the left side.
        ClipboardPanelController.shared.showPanel(
            withRecordsOverride: demoRecords,
            forcePreviewExpanded: true
        )
        if let clipWindow = findClipboardWindow(excluding: settingsController.window) {
            let clipX = max(visible.minX + 18, visible.minX + 24)
            let clipY = max(visible.minY + 40, visible.midY - clipWindow.frame.height / 2 + 20)
            clipWindow.setFrameOrigin(NSPoint(x: clipX, y: clipY))
        }

        // 2. Open Settings window on Hotkeys tab showing live PixPin/Maccy conflict status.
        let settingsWidth: CGFloat = SettingsWindowController.contentWidth
        let settingsHeight: CGFloat = SettingsTab.hotkeys.preferredContentHeight + 68
        let settingsX = max(visible.minX + 24, visible.maxX - settingsWidth - 24)
        let settingsY = max(visible.minY + 240, visible.maxY - settingsHeight - 28)
        settingsController.showWindow(
            tab: .hotkeys,
            origin: NSPoint(x: settingsX, y: settingsY),
            animated: false
        )

        // 3. Open one crisp @2x vector-annotated sample Pin window near bottom-right.
        if let sampleCG = renderSamplePinBaseCard(dpiScale: 2.0) {
            let pinWidth: CGFloat = 360
            let pinHeight: CGFloat = 220
            let pinX = max(visible.minX + 24, visible.maxX - pinWidth - 36)
            let pinY = max(visible.minY + 28, settingsY - pinHeight - 22)
            PinWindowManager.shared.pinImage(
                baseImage: sampleCG,
                dpiScale: 2.0,
                document: buildSampleAnnotationDocument(),
                initialScreenFrame: CGRect(x: pinX, y: pinY, width: pinWidth, height: pinHeight)
            )
        }
    }

    // MARK: - Deterministic Multi-Theme Snapshot Suite (`--snapshot-suite <output-dir>`)

    static func runSnapshotSuite(
        outputDirectoryPath: String,
        settingsController: SettingsWindowController
    ) {
        DispatchQueue.main.async {
            let outputDir = URL(
                fileURLWithPath: NSString(string: outputDirectoryPath).expandingTildeInPath,
                isDirectory: true
            )
            try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

            let demoRecords = buildRichDemoRecords()
            let canUseScreenCapture = CGPreflightScreenCaptureAccess()
            var generatedFiles: [String] = []

            let themes: [(suffix: String, appearanceName: NSAppearance.Name)] = [
                ("light", .aqua),
                ("dark", .darkAqua)
            ]

            // 1. Settings Window — All 4 Native NSToolbar Tabs (Light & Dark)
            let tabSnapshots: [(name: String, tab: SettingsTab)] = [
                ("settings_about", .about),
                ("settings_hotkeys", .hotkeys),
                ("settings_clipboard", .clipboard),
                ("settings_general", .general)
            ]
            for entry in tabSnapshots {
                autoreleasepool {
                    settingsController.showWindow(tab: entry.tab, animated: false)
                    if let settingsWin = settingsController.window {
                        centerWindowOnMainScreen(settingsWin)
                        pumpRunLoop(seconds: 0.14)

                        for theme in themes {
                            let filename = "\(entry.name)_\(theme.suffix).png"
                            let destURL = outputDir.appendingPathComponent(filename)
                            if captureWindowSnapshot(
                                window: settingsWin,
                                appearanceName: theme.appearanceName,
                                destinationURL: destURL,
                                preferScreenCapture: canUseScreenCapture
                            ) {
                                generatedFiles.append(destURL.path)
                            }
                        }
                    }
                }
            }
            settingsController.window?.orderOut(nil)
            pumpRunLoop(seconds: 0.05)

            // 2. Clipboard Collapsed & Expanded (Light & Dark)
            for (modeName, expanded) in [("clipboard_collapsed", false), ("clipboard_expanded", true)] {
                autoreleasepool {
                    ClipboardPanelController.shared.closePanel()
                    pumpRunLoop(seconds: 0.06)

                    ClipboardPanelController.shared.showPanel(
                        withRecordsOverride: demoRecords,
                        forcePreviewExpanded: expanded
                    )
                    pumpRunLoop(seconds: 0.16)

                    if let clipWindow = findClipboardWindow(excluding: settingsController.window) {
                        centerWindowOnMainScreen(clipWindow)
                        for theme in themes {
                            let filename = "\(modeName)_\(theme.suffix).png"
                            let destURL = outputDir.appendingPathComponent(filename)
                            if captureWindowSnapshot(
                                window: clipWindow,
                                appearanceName: theme.appearanceName,
                                destinationURL: destURL,
                                preferScreenCapture: canUseScreenCapture
                            ) {
                                generatedFiles.append(destURL.path)
                            }
                        }
                    }
                    ClipboardPanelController.shared.closePanel()
                    pumpRunLoop(seconds: 0.05)
                }
            }

            // 3. Floating Image Pin with Live Vector Annotations (Light & Dark)
            if let sampleCG = renderSamplePinBaseCard(dpiScale: 2.0) {
                let beforeIDs = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
                let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
                    ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
                let pinWidth: CGFloat = 360
                let pinHeight: CGFloat = 220
                let pinFrame = CGRect(
                    x: round(visible.midX - pinWidth / 2),
                    y: round(visible.midY - pinHeight / 2),
                    width: pinWidth,
                    height: pinHeight
                )
                PinWindowManager.shared.pinImage(
                    baseImage: sampleCG,
                    dpiScale: 2.0,
                    document: buildSampleAnnotationDocument(),
                    initialScreenFrame: pinFrame
                )
                pumpRunLoop(seconds: 0.16)

                if let pinWin = findNewlyVisiblePinWindow(excludingWindowNumbers: beforeIDs) {
                    for theme in themes {
                        let filename = "pin_image_\(theme.suffix).png"
                        let destURL = outputDir.appendingPathComponent(filename)
                        if captureWindowSnapshot(
                            window: pinWin,
                            appearanceName: theme.appearanceName,
                            destinationURL: destURL,
                            preferScreenCapture: canUseScreenCapture
                        ) {
                            generatedFiles.append(destURL.path)
                        }
                    }
                    pinWin.orderOut(nil)
                }
                pumpRunLoop(seconds: 0.05)
            }

            // 4. Floating Text Pin Card (Light & Dark)
            do {
                let beforeIDs = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
                PinWindowManager.shared.pinText(
                    "ClipPin 桌面便签贴图\n• 滚轮平滑缩放 · ⌥滚轮调透明度\n• 双击折叠迷你胶囊 · ESC 归档可恢复"
                )
                pumpRunLoop(seconds: 0.16)

                if let textPinWin = findNewlyVisiblePinWindow(excludingWindowNumbers: beforeIDs) {
                    centerWindowOnMainScreen(textPinWin)
                    for theme in themes {
                        let filename = "pin_text_\(theme.suffix).png"
                        let destURL = outputDir.appendingPathComponent(filename)
                        if captureWindowSnapshot(
                            window: textPinWin,
                            appearanceName: theme.appearanceName,
                            destinationURL: destURL,
                            preferScreenCapture: canUseScreenCapture
                        ) {
                            generatedFiles.append(destURL.path)
                        }
                    }
                    textPinWin.orderOut(nil)
                }
            }

            // Reset appearance before exit
            NSApp.appearance = nil

            let summary: [String: Any] = [
                "outputDirectory": outputDir.path,
                "screenCaptureUsed": canUseScreenCapture,
                "count": generatedFiles.count,
                "files": generatedFiles
            ]
            if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]),
               let json = String(data: data, encoding: .utf8) {
                print(json)
                fflush(stdout)
            }

            cleanupTemporaryAssets()
            NSApp.terminate(nil)
        }
    }

    static func cleanupTemporaryAssets() {
        if let dir = tempAssetsDirectory {
            try? FileManager.default.removeItem(at: dir)
            tempAssetsDirectory = nil
        }
    }

    // MARK: - Snapshot Rendering & Fallback

    private static func captureWindowSnapshot(
        window: NSWindow,
        appearanceName: NSAppearance.Name,
        destinationURL: URL,
        preferScreenCapture: Bool
    ) -> Bool {
        guard let appearance = NSAppearance(named: appearanceName) else { return false }

        NSApp.appearance = appearance
        window.appearance = appearance
        window.alphaValue = 1.0
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()

        if let root = window.contentView?.superview ?? window.contentView {
            invalidateViewHierarchy(root)
        }
        pumpRunLoop(seconds: 0.18)
        window.alphaValue = 1.0
        window.displayIfNeeded()
        window.display()
        pumpRunLoop(seconds: 0.05)

        try? FileManager.default.removeItem(at: destinationURL)

        if preferScreenCapture && window.windowNumber > 0 {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", destinationURL.path]
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0,
                   let attrs = try? FileManager.default.attributesOfItem(atPath: destinationURL.path),
                   let size = attrs[.size] as? NSNumber,
                   size.intValue > 128 {
                    return true
                }
            } catch {
                // Fall through to @2x cacheDisplay fallback.
            }
        }

        return captureWindowViaBitmapFallback(
            window: window,
            appearance: appearance,
            destinationURL: destinationURL
        )
    }

    private static func captureWindowViaBitmapFallback(
        window: NSWindow,
        appearance: NSAppearance,
        destinationURL: URL
    ) -> Bool {
        guard let targetView = window.contentView?.superview ?? window.contentView else {
            return false
        }
        targetView.layoutSubtreeIfNeeded()
        let logicalBounds = targetView.bounds
        guard logicalBounds.width > 2, logicalBounds.height > 2 else { return false }

        let scale: CGFloat = 2.0
        let pxW = max(1, Int((logicalBounds.width * scale).rounded()))
        let pxH = max(1, Int((logicalBounds.height * scale).rounded()))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return false
        }
        rep.size = logicalBounds.size

        appearance.performAsCurrentDrawingAppearance {
            targetView.cacheDisplay(in: logicalBounds, to: rep)
        }

        let pngData: Data?
        if let cg = rep.cgImage, let hiDPIData = ImageCodec.encodePNGData(from: cg, dpiScale: scale) {
            pngData = hiDPIData
        } else {
            pngData = rep.representation(using: .png, properties: [:])
        }

        guard let data = pngData else { return false }
        do {
            try data.write(to: destinationURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func invalidateViewHierarchy(_ view: NSView) {
        view.needsLayout = true
        view.needsDisplay = true
        for sub in view.subviews {
            invalidateViewHierarchy(sub)
        }
        view.layoutSubtreeIfNeeded()
    }

    private static func centerWindowOnMainScreen(_ window: NSWindow) {
        let visible = (window.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: round(visible.midX - window.frame.width / 2),
            y: round(visible.midY - window.frame.height / 2)
        )
        window.setFrameOrigin(origin)
    }

    private static func findClipboardWindow(excluding settingsWindow: NSWindow?) -> NSWindow? {
        if let exact = NSApp.windows.first(where: {
            $0.isVisible
                && $0 !== settingsWindow
                && NSStringFromClass(type(of: $0)).contains("Clipboard")
        }) {
            return exact
        }
        return NSApp.windows.first(where: {
            $0.isVisible
                && $0 !== settingsWindow
                && !NSStringFromClass(type(of: $0)).contains("StatusBar")
                && $0.frame.width >= 380
        })
    }

    private static func findNewlyVisiblePinWindow(excludingWindowNumbers existing: Set<Int>) -> NSWindow? {
        if let exact = NSApp.windows.first(where: {
            $0.isVisible
                && !existing.contains($0.windowNumber)
                && NSStringFromClass(type(of: $0)).contains("PinPanel")
        }) {
            return exact
        }
        return NSApp.windows.first(where: {
            $0.isVisible
                && !existing.contains($0.windowNumber)
                && !NSStringFromClass(type(of: $0)).contains("StatusBar")
        })
    }

    private static func pumpRunLoop(seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.015))
        }
    }

    // MARK: - Rich Demo Dataset & Vector Sample Assets

    private static func ensureTempAssetsDirectory() -> URL {
        if let existing = tempAssetsDirectory {
            try? FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
            return existing
        }
        let dir = URL(
            fileURLWithPath: "/tmp/clippin-demo-\(ProcessInfo.processInfo.processIdentifier)",
            isDirectory: true
        )
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        tempAssetsDirectory = dir
        return dir
    }

    private static func buildRichDemoRecords() -> [ClipboardItemRecord] {
        let now = Date()
        let tempDir = ensureTempAssetsDirectory()

        // Create a temporary @2x PNG screenshot + 360px JPEG thumbnail + real Markdown file in /tmp
        let imageURL = tempDir.appendingPathComponent("ClipPin_Retina_Preview.png")
        let thumbURL = tempDir.appendingPathComponent("ClipPin_Retina_Preview_thumb.jpg")
        let notesURL = tempDir.appendingPathComponent("ClipPin_macOS_Architecture.md")

        var imageByteSize = 48_640
        var pixelW = 680
        var pixelH = 396
        if let sampleCG = renderSamplePinBaseCard(dpiScale: 2.0),
           let pngData = ImageCodec.encodePNGData(from: sampleCG, dpiScale: 2.0) {
            try? pngData.write(to: imageURL, options: .atomic)
            imageByteSize = pngData.count
            pixelW = sampleCG.width
            pixelH = sampleCG.height
            if let thumbData = ImageCodec.encodeJPEGThumbnailData(from: pngData, maxPixelSize: 360) {
                try? thumbData.write(to: thumbURL, options: .atomic)
            }
        }
        let markdownSample = "# ClipPin Architecture\n- Native AppKit + SQLite WAL + Vision OCR (< 35 MB RAM)\n"
        try? Data(markdownSample.utf8).write(to: notesURL, options: .atomic)

        let swiftCode = """
        // ClipPin 原生低内存剪贴板 + 截图贴图工作流
        let storage = ClipPinStorage.shared
        let items = storage.fetchItems(query: "OCR", limit: 200)
        let footprint = ProcessMetrics.formattedMegabytes(ProcessMetrics.currentPhysFootprintBytes())
        print("命中记录：\\(items.count) 条 · 常驻内存：\\(footprint)")
        """

        return [
            ClipboardItemRecord(
                id: 101,
                contentType: .text,
                textContent: swiftCode,
                contentHash: "demo-101",
                byteSize: Data(swiftCode.utf8).count,
                sourceAppBundleID: "com.apple.Terminal",
                sourceAppName: "终端",
                firstCopiedAt: now.addingTimeInterval(-3600 * 5),
                lastCopiedAt: now.addingTimeInterval(-90),
                copyCount: 3,
                isPinned: true
            ),
            ClipboardItemRecord(
                id: 102,
                contentType: .image,
                textContent: nil,
                ocrText: "ClipPin @2x Retina 144 DPI 桌面贴图与离线中文 OCR",
                contentHash: "demo-102",
                imageRelPath: imageURL.path,
                thumbRelPath: thumbURL.path,
                imageWidth: pixelW,
                imageHeight: pixelH,
                byteSize: imageByteSize,
                dpiScale: 2.0,
                sourceAppBundleID: "com.apple.screencaptureui",
                sourceAppName: "截图",
                firstCopiedAt: now.addingTimeInterval(-5400),
                lastCopiedAt: now.addingTimeInterval(-240),
                copyCount: 1,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 103,
                contentType: .text,
                textContent: "#0A84FF",
                contentHash: "demo-103",
                byteSize: 7,
                sourceAppBundleID: "com.apple.DigitalColorMeter",
                sourceAppName: "数码测色计",
                firstCopiedAt: now.addingTimeInterval(-6400),
                lastCopiedAt: now.addingTimeInterval(-420),
                copyCount: 2,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 104,
                contentType: .text,
                textContent: "https://developer.apple.com/design/human-interface-guidelines/macos",
                contentHash: "demo-104",
                byteSize: 67,
                sourceAppBundleID: "com.apple.Safari",
                sourceAppName: "Safari 浏览器",
                firstCopiedAt: now.addingTimeInterval(-10800),
                lastCopiedAt: now.addingTimeInterval(-960),
                copyCount: 1,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 105,
                contentType: .text,
                textContent: "会议纪要：完成 Maccy + PixPin 纯原生合一适配，常驻物理内存稳定低于 35 MB，支持双栏即时搜索、16 工具向量标注与离线中文 OCR。",
                contentHash: "demo-105",
                byteSize: 196,
                sourceAppBundleID: "com.apple.Notes",
                sourceAppName: "备忘录",
                firstCopiedAt: now.addingTimeInterval(-7200),
                lastCopiedAt: now.addingTimeInterval(-1500),
                copyCount: 2,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 106,
                contentType: .file,
                textContent: "\(imageURL.path)\n\(notesURL.path)",
                contentHash: "demo-106",
                byteSize: 128,
                sourceAppBundleID: "com.apple.finder",
                sourceAppName: "访达",
                firstCopiedAt: now.addingTimeInterval(-18000),
                lastCopiedAt: now.addingTimeInterval(-2400),
                copyCount: 1,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 107,
                contentType: .text,
                textContent: "bash scripts/build_app.sh && open ~/Applications/ClipPin.app",
                contentHash: "demo-107",
                byteSize: 60,
                sourceAppBundleID: "com.apple.Terminal",
                sourceAppName: "终端",
                firstCopiedAt: now.addingTimeInterval(-26000),
                lastCopiedAt: now.addingTimeInterval(-4200),
                copyCount: 4,
                isPinned: false
            )
        ]
    }

    private static func buildSampleAnnotationDocument() -> AnnotationDocument {
        // Normalized coordinates are top-left-origin (0...1 on each axis) matching AnnotationModels.
        let items: [AnnotationItem] = [
            AnnotationItem(
                payload: .shape(
                    kind: .rectangle,
                    rect: NormalizedRect(x: 0.052, y: 0.54, width: 0.52, height: 0.34),
                    color: .red,
                    lineWidth: 2.5,
                    isFilled: false,
                    isRounded: true
                )
            ),
            AnnotationItem(
                payload: .arrow(
                    start: NormalizedPoint(x: 0.59, y: 0.71),
                    end: NormalizedPoint(x: 0.79, y: 0.71),
                    color: .red,
                    lineWidth: 3.2,
                    hasArrowhead: true
                )
            ),
            AnnotationItem(
                payload: .serial(
                    center: NormalizedPoint(x: 0.855, y: 0.71),
                    number: 1,
                    radiusPoints: 13.0,
                    color: .red,
                    isFilled: true
                )
            ),
            AnnotationItem(
                payload: .text(
                    origin: NormalizedPoint(x: 0.62, y: 0.13),
                    text: "⌘E 二次编辑",
                    fontSize: 12.5,
                    isBold: true,
                    color: .yellow,
                    hasPillBackground: true
                )
            )
        ]
        return AnnotationDocument(items: items, watermark: nil, serialNextNumber: 2)
    }

    private static func renderSamplePinBaseCard(dpiScale: CGFloat) -> CGImage? {
        let logicalWidth: CGFloat = 360
        let logicalHeight: CGFloat = 220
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
            CGColor(srgbRed: 0.08, green: 0.12, blue: 0.22, alpha: 1.0),
            CGColor(srgbRed: 0.11, green: 0.23, blue: 0.37, alpha: 1.0)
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
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.045)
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

        // Glowing cyan ambient accent
        ctx.setFillColor(red: 0.18, green: 0.72, blue: 0.92, alpha: 0.16)
        ctx.fillEllipse(in: CGRect(x: logicalWidth - 138, y: logicalHeight - 116, width: 148, height: 148))

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        // Top-left status pill
        let badgeRect = NSRect(x: 20, y: logicalHeight - 42, width: 124, height: 22)
        let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 11, yRadius: 11)
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.95, alpha: 0.22).setFill()
        badgePath.fill()
        NSColor(srgbRed: 0.35, green: 0.85, blue: 1.0, alpha: 0.45).setStroke()
        badgePath.lineWidth = 1
        badgePath.stroke()

        let badgeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 0.74, green: 0.94, blue: 1.0, alpha: 1.0)
        ]
        ("桌面悬浮贴图 · @2x" as NSString).draw(at: NSPoint(x: 30, y: logicalHeight - 38), withAttributes: badgeAttrs)

        // Heading & subtitle
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 19, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        ("ClipPin Retina Pin" as NSString).draw(at: NSPoint(x: 20, y: logicalHeight - 76), withAttributes: titleAttrs)

        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.78)
        ]
        ("滚轮缩放 · ⌥滚轮调透明度 · 双击折叠胶囊" as NSString)
            .draw(at: NSPoint(x: 20, y: logicalHeight - 97), withAttributes: subAttrs)

        // Metric card inside bottom-left (framed by live AnnotationDocument rectangle!)
        let metricCard = NSRect(x: 26, y: 34, width: 174, height: 60)
        let metricPath = NSBezierPath(roundedRect: metricCard, xRadius: 8, yRadius: 8)
        NSColor(white: 1.0, alpha: 0.08).setFill()
        metricPath.fill()

        let metricTitle: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor(srgbRed: 0.72, green: 0.90, blue: 1.0, alpha: 1.0)
        ]
        ("纯原生零依赖 · 离线 OCR" as NSString).draw(at: NSPoint(x: 36, y: 68), withAttributes: metricTitle)

        let metricVal: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.95)
        ]
        ("RAM < 35 MB · 144 DPI" as NSString).draw(at: NSPoint(x: 36, y: 46), withAttributes: metricVal)

        NSGraphicsContext.restoreGraphicsState()

        return ctx.makeImage()
    }
}
