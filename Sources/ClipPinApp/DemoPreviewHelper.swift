import AppKit
import ApplicationServices
import ClipPinAnnotation
import ClipPinCapture
import ClipPinClipboard
import ClipPinCore
import ClipPinPinning
import CoreGraphics
import Foundation

enum DemoPreviewHelper {
    private static var tempAssetsDirectory: URL?
    private static var savedSettingsBackup: IsolatedSettingsBackup?

    private struct IsolatedSettingsBackup {
        let rawDefaultsValues: [String: Any?]
        let maxHistoryItems: Int
        let filterConcealedPasswords: Bool
        let ignoredBundleIDs: [String]
        let ignoredPasteboardTypes: [String]
        let autoOCRClipboardImages: Bool
        let autoSaveScreenshots: Bool
        let autoSaveDirectoryPath: String
        let clipboardPreviewExpanded: Bool
        let colorFormatIsRGB: Bool
        let hotkeys: [HotkeyAction: KeyCombo]

        private static var trackedDefaultsKeys: [String] {
            var keys = [
                "ClipPin.maxHistoryItems",
                "ClipPin.filterConcealedPasswords",
                "ClipPin.ignoredBundleIDs",
                "ClipPin.ignoredPasteboardTypes",
                "ClipPin.autoOCRClipboardImages",
                "ClipPin.autoSaveScreenshots",
                "ClipPin.autoSaveDirectoryPath",
                "ClipPin.clipboardPreviewExpanded",
                "ClipPin.colorFormatIsRGB"
            ]
            for action in HotkeyAction.allCases {
                keys.append("ClipPin.hotkey.\(action.rawValue)")
            }
            return keys
        }

        static func captureCurrent() -> IsolatedSettingsBackup {
            let defaults = UserDefaults.standard
            let settings = AppSettings.shared
            var raw: [String: Any?] = [:]
            for key in trackedDefaultsKeys {
                raw[key] = defaults.object(forKey: key)
            }
            var combos: [HotkeyAction: KeyCombo] = [:]
            for action in HotkeyAction.allCases {
                combos[action] = settings.hotkey(for: action)
            }
            return IsolatedSettingsBackup(
                rawDefaultsValues: raw,
                maxHistoryItems: settings.maxHistoryItems,
                filterConcealedPasswords: settings.filterConcealedPasswords,
                ignoredBundleIDs: settings.ignoredBundleIDs,
                ignoredPasteboardTypes: settings.ignoredPasteboardTypes,
                autoOCRClipboardImages: settings.autoOCRClipboardImages,
                autoSaveScreenshots: settings.autoSaveScreenshots,
                autoSaveDirectoryPath: settings.autoSaveDirectoryPath,
                clipboardPreviewExpanded: settings.clipboardPreviewExpanded,
                colorFormatIsRGB: settings.colorFormatIsRGB,
                hotkeys: combos
            )
        }

        static func applyDeterministicDefaults() {
            let settings = AppSettings.shared
            settings.maxHistoryItems = 200
            settings.filterConcealedPasswords = true
            settings.ignoredBundleIDs = AppSettings.defaultIgnoredBundleIDs
            settings.ignoredPasteboardTypes = []
            settings.autoOCRClipboardImages = true
            settings.autoSaveScreenshots = false
            settings.autoSaveDirectoryPath = "~/Pictures/截图"
            settings.clipboardPreviewExpanded = false
            settings.colorFormatIsRGB = false
            for action in HotkeyAction.allCases {
                settings.setHotkey(AppSettings.defaultHotkey(for: action), for: action)
            }
        }

        func restore() {
            let settings = AppSettings.shared
            settings.maxHistoryItems = maxHistoryItems
            settings.filterConcealedPasswords = filterConcealedPasswords
            settings.ignoredBundleIDs = ignoredBundleIDs
            settings.ignoredPasteboardTypes = ignoredPasteboardTypes
            settings.autoOCRClipboardImages = autoOCRClipboardImages
            settings.autoSaveScreenshots = autoSaveScreenshots
            settings.autoSaveDirectoryPath = autoSaveDirectoryPath
            settings.clipboardPreviewExpanded = clipboardPreviewExpanded
            settings.colorFormatIsRGB = colorFormatIsRGB
            for (action, combo) in hotkeys {
                settings.setHotkey(combo, for: action)
            }
            // Restore exact original UserDefaults keys (removing any key that was originally unset).
            let defaults = UserDefaults.standard
            for (key, originalValue) in rawDefaultsValues {
                if let val = originalValue {
                    defaults.set(val, forKey: key)
                } else {
                    defaults.removeObject(forKey: key)
                }
            }
        }
    }

    private static func installIsolatedSettingsDefaultsIfNeeded() {
        if savedSettingsBackup == nil {
            savedSettingsBackup = IsolatedSettingsBackup.captureCurrent()
        }
        IsolatedSettingsBackup.applyDeterministicDefaults()
    }

    private static func restoreIsolatedSettingsIfNeeded() {
        if let backup = savedSettingsBackup {
            backup.restore()
            savedSettingsBackup = nil
        }
    }

    // MARK: - Interactive Demo Preview (`--demo-preview`)

    static func launch(settingsController: SettingsWindowController) {
        installIsolatedSettingsDefaultsIfNeeded()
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
        installIsolatedSettingsDefaultsIfNeeded()

        // Show the initial Settings window immediately during launch, then let applicationDidFinishLaunching
        // return completely to NSApp.run() before capturing so WindowServer grants full active key/main state.
        settingsController.showWindow(tab: .about, animated: false)
        if let win = settingsController.window {
            centerWindowOnMainScreen(win)
        }
        NSApp.activate(ignoringOtherApps: true)

        Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { _ in
            MainActor.assumeIsolated {
                performSnapshotSuiteBody(
                    outputDirectoryPath: outputDirectoryPath,
                    settingsController: settingsController
                )
            }
        }
    }

    @MainActor
    private static func performSnapshotSuiteBody(
        outputDirectoryPath: String,
        settingsController: SettingsWindowController
    ) {
            let outputDir = URL(
                fileURLWithPath: NSString(string: outputDirectoryPath).expandingTildeInPath,
                isDirectory: true
            )
            try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

            NSApp.activate(ignoringOtherApps: true)
            waitUntilAppActive(maxSeconds: 0.35)

            let canUseScreenCapture = CGPreflightScreenCaptureAccess()
            var generatedFiles: [String] = []

            let themes: [(suffix: String, appearanceName: NSAppearance.Name)] = [
                ("light", .aqua),
                ("dark", .darkAqua)
            ]

            // 1. Settings Window — All 4 Native NSToolbar Tabs (Light & Dark, captured before allocating demo images)
            let tabSnapshots: [(name: String, tab: SettingsTab)] = [
                ("settings_about", .about),
                ("settings_hotkeys", .hotkeys),
                ("settings_clipboard", .clipboard),
                ("settings_general", .general)
            ]
            for entry in tabSnapshots {
                autoreleasepool {
                    settingsController.showWindow(tab: entry.tab, animated: false)
                    if entry.tab == .about {
                        autoreleasepool {
                            settingsController.viewModel.refreshRuntimeMetrics()
                        }
                    }
                    if let settingsWin = settingsController.window {
                        centerWindowOnMainScreen(settingsWin)
                        pumpRunLoop(seconds: 0.14)
                        if entry.tab == .about {
                            settingsController.viewModel.refreshRuntimeMetrics()
                            pumpRunLoop(seconds: 0.04)
                        }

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

                        // Deterministic conflict banner + row warnings + active shortcut recorder state
                        if entry.tab == .hotkeys {
                            let savedStates = settingsController.viewModel.demoStates
                            let conflictStates: [HotkeyAction: HotkeyRegistrationState] = [
                                .screenshotEdit: .conflict(reason: "与运行中的 PixPin 默认截图快捷键冲突"),
                                .screenshotCopy: .registered,
                                .pinFromClipboard: .registered,
                                .toggleClipboard: .conflict(reason: "与运行中的 Maccy 默认剪贴板快捷键冲突"),
                                .toggleAllPins: .registered
                            ]
                            settingsController.viewModel.demoStates = conflictStates
                            settingsController.viewModel.recordingAction = .pinFromClipboard
                            pumpRunLoop(seconds: 0.08)

                            for theme in themes {
                                settingsController.viewModel.demoStates = conflictStates
                                settingsController.viewModel.recordingAction = .pinFromClipboard
                                pumpRunLoop(seconds: 0.04)
                                let destURL = outputDir.appendingPathComponent("settings_hotkeys_conflict_\(theme.suffix).png")
                                if captureWindowSnapshot(
                                    window: settingsWin,
                                    appearanceName: theme.appearanceName,
                                    destinationURL: destURL,
                                    preferScreenCapture: canUseScreenCapture
                                ) {
                                    generatedFiles.append(destURL.path)
                                }
                            }

                            settingsController.viewModel.recordingAction = nil
                            settingsController.viewModel.demoStates = savedStates
                            pumpRunLoop(seconds: 0.05)
                        }
                    }
                }
            }
            settingsController.closeWindowForSnapshot()
            pumpRunLoop(seconds: 0.06)

            // Pre-start async Vision OCR for the `.autoMosaic` toolbar showcase right after Settings snapshots
            // so `autoMosaicQueue` finishes in the background while Clipboard, Pin, and Capture snapshots run.
            let prewarmedAnnotation = prepareAnnotationShowcaseContext()

            let demoRecords = buildRichDemoRecords()

            // 2. Clipboard Collapsed, Expanded Code, and Rich Preview Cards (Image+OCR, Color, URL, File)
            autoreleasepool {
                ClipboardPanelController.shared.closePanel()
                pumpRunLoop(seconds: 0.06)

                ClipboardPanelController.shared.showPanel(
                    withRecordsOverride: demoRecords,
                    forcePreviewExpanded: false
                )
                pumpRunLoop(seconds: 0.16)

                if let clipWindow = findClipboardWindow(excluding: settingsController.window) {
                    centerWindowOnMainScreen(clipWindow)
                    for theme in themes {
                        let destURL = outputDir.appendingPathComponent("clipboard_collapsed_\(theme.suffix).png")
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

            autoreleasepool {
                ClipboardPanelController.shared.showPanel(
                    withRecordsOverride: demoRecords,
                    forcePreviewExpanded: true
                )
                pumpRunLoop(seconds: 0.16)

                if let clipWindow = findClipboardWindow(excluding: settingsController.window) {
                    centerWindowOnMainScreen(clipWindow)
                    let rowVariants: [(baseName: String, row: Int)] = [
                        ("clipboard_expanded", 0),           // Swift Code with syntax highlighting & gutter
                        ("clipboard_preview_image", 1),      // @2x Retina Image + OCR text card
                        ("clipboard_preview_color", 2),      // #0A84FF Hero Color Swatch + specs
                        ("clipboard_preview_url", 3),        // Safari Link Inspector card
                        ("clipboard_preview_file", 5),       // Finder Local Files Inspector card
                        ("clipboard_preview_json", 7),       // Minified JSON Pretty-Print Inspector card
                        ("clipboard_preview_timestamp", 8),  // 13-Digit Unix Epoch Timestamp Inspector card
                        ("clipboard_preview_jwt", 9)         // Offline 3-Part Base64URL JWT Inspector card
                    ]
                    for variant in rowVariants {
                        ClipboardPanelController.shared.selectRow(variant.row)
                        pumpRunLoop(seconds: 0.05)
                        ClipboardPanelController.shared.selectRow(variant.row)
                        pumpRunLoop(seconds: 0.06)
                        for theme in themes {
                            let destURL = outputDir.appendingPathComponent("\(variant.baseName)_\(theme.suffix).png")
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

                    // Spotlight search highlighting ("OCR") & empty search state ("不存在的关键词_404")
                    if let root = clipWindow.contentView,
                       let searchField = findEditableSearchTextField(in: root) {
                        let searchScenarios: [(baseName: String, query: String)] = [
                            ("clipboard_search", "OCR"),
                            ("clipboard_empty", "不存在的关键词_404")
                        ]
                        for scenario in searchScenarios {
                            searchField.stringValue = scenario.query
                            if let editor = searchField.currentEditor() {
                                editor.selectedRange = NSRange(
                                    location: (scenario.query as NSString).length,
                                    length: 0
                                )
                            }
                            ClipboardPanelController.shared.controlTextDidChange(
                                Notification(name: NSControl.textDidChangeNotification, object: searchField)
                            )
                            pumpRunLoop(seconds: 0.08)
                            for theme in themes {
                                let destURL = outputDir.appendingPathComponent("\(scenario.baseName)_\(theme.suffix).png")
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
                        searchField.stringValue = ""
                        ClipboardPanelController.shared.controlTextDidChange(
                            Notification(name: NSControl.textDidChangeNotification, object: searchField)
                        )
                        pumpRunLoop(seconds: 0.04)
                    }
                }
                ClipboardPanelController.shared.closePanel()
                pumpRunLoop(seconds: 0.05)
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

            // 4b. Floating Pin Showcase States (Mini Capsules, Hover Strip + Glow, Click-Through Lock, Code Pin)
            autoreleasepool {
                if let pinShowcaseURLs = try? PinShowcaseRenderer.renderShowcasePNGs(into: outputDir) {
                    generatedFiles.append(contentsOf: pinShowcaseURLs.map(\.path))
                }
            }

            // 5. Capture Overlay, Magnifier, Window Snap, LongShot & OCR Showcases
            autoreleasepool {
                let existingBeforeCapture = Set(
                    (try? FileManager.default.contentsOfDirectory(atPath: outputDir.path)) ?? []
                )
                try? CaptureShowcaseRenderer.renderShowcasePNGs(into: outputDir)
                let afterCapture = ((try? FileManager.default.contentsOfDirectory(atPath: outputDir.path)) ?? [])
                    .sorted()
                for name in afterCapture where !existingBeforeCapture.contains(name) && name.hasSuffix(".png") {
                    generatedFiles.append(outputDir.appendingPathComponent(name).path)
                }
            }

            // 6. Annotation Two-Tier Toolbar (Light & Dark, activeTool = .arrow/.text/.autoMosaic/.watermark) + Full Vector Primitives Showcase
            //    Yields back to top-level `NSApp.run()` in 0.05s timer increments while `.autoMosaic` Vision OCR settles
            //    on `DispatchQueue.main` so `annotation_toolbar_mosaic_light/dark.png` captures settled OCR count + active `[全部打码]`.
            renderAnnotationShowcasePNGs(into: outputDir, context: prewarmedAnnotation) { annotationFiles in
                generatedFiles.append(contentsOf: annotationFiles)

                // 7. macOS Menu Bar Status Icon Showcase (Light & Dark menu-bar vibrancy, normal + conflict template + SF Symbols)
                autoreleasepool {
                    generatedFiles.append(contentsOf: renderMenuBarStatusShowcasePNGs(into: outputDir))
                }

                // Reset appearance and restore user's untouched AppSettings / UserDefaults before exit
                NSApp.appearance = nil
                restoreIsolatedSettingsIfNeeded()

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
        restoreIsolatedSettingsIfNeeded()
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
        if window.sharingType == .none {
            window.sharingType = .readOnly
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if window.canBecomeMain {
            window.makeMain()
        }
        window.orderFrontRegardless()

        if let root = window.contentView?.superview ?? window.contentView {
            invalidateViewHierarchy(root)
        }
        pumpRunLoop(seconds: 0.18)
        window.alphaValue = 1.0
        window.displayIfNeeded()
        window.display()
        pumpRunLoop(seconds: 0.06)

        try? FileManager.default.removeItem(at: destinationURL)

        let isTitledWindow = window.styleMask.contains(.titled)
        let canCaptureWindowID = preferScreenCapture
            && window.windowNumber > 0
            && (isTitledWindow || isWindowOnScreenInWindowServer(window.windowNumber))

        if canCaptureWindowID {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            proc.arguments = ["-x", "-o", "-l", "\(window.windowNumber)", destinationURL.path]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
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

    private static func isWindowOnScreenInWindowServer(_ windowNumber: Int) -> Bool {
        guard windowNumber > 0,
              let infoList = CGWindowListCopyWindowInfo(
                  [.optionIncludingWindow],
                  CGWindowID(windowNumber)
              ) as? [[String: Any]],
              let info = infoList.first else {
            return false
        }
        let isOnscreen = (info[kCGWindowIsOnscreen as String] as? Bool) ?? false
        let sharing = (info[kCGWindowSharingState as String] as? Int) ?? 0
        return isOnscreen && sharing != 0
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

    private static func findEditableSearchTextField(in view: NSView) -> NSTextField? {
        if let tf = view as? NSTextField, tf.isEditable {
            return tf
        }
        for sub in view.subviews {
            if let found = findEditableSearchTextField(in: sub) {
                return found
            }
        }
        return nil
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

    private static func waitUntilAppActive(maxSeconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(maxSeconds)
        while Date() < deadline {
            NSApp.activate(ignoringOtherApps: true)
            pumpRunLoop(seconds: 0.04)
            if NSApp.isActive {
                pumpRunLoop(seconds: 0.06)
                break
            }
        }
    }

    private static func pumpRunLoop(seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            while let event = NSApp.nextEvent(
                matching: .any,
                until: .distantPast,
                inMode: .default,
                dequeue: true
            ) {
                NSApp.sendEvent(event)
            }
            NSApp.updateWindows()
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { break }
            _ = CFRunLoopRunInMode(.defaultMode, min(0.015, remaining), false)
        }
    }

    private static func viewContainsAutoMosaicPendingLabel(_ view: NSView) -> Bool {
        if let textField = view as? NSTextField, !textField.isEditable {
            let trimmed = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("识别中") || trimmed == "待识别" {
                return true
            }
        }
        for sub in view.subviews where viewContainsAutoMosaicPendingLabel(sub) {
            return true
        }
        return false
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

        let minifiedJSON = #"{"app":"ClipPin","macos":"14.0+","physFootprintMB":10.4,"modules":["Clipboard","Capture","Annotation","Pinning"]}"#
        let hasXcodeInstalled = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") != nil
        let jsonSourceBundleID = hasXcodeInstalled ? "com.apple.dt.Xcode" : "com.apple.Terminal"
        let jsonSourceAppName = hasXcodeInstalled ? "Xcode" : "终端"

        let epochTimestampMillis = "1766787600000"
        let demoJWTHeader = base64URLEncodeWithoutPadding(#"{"alg":"ES256","typ":"JWT"}"#)
        let demoJWTPayload = base64URLEncodeWithoutPadding(
            #"{"iss":"clippin.macos","sub":"hig-inspector","scope":"clipboard:read ocr:local","iat":1766787600,"exp":1893456000}"#
        )
        let demoJWTSignature = "dGhpcy1pcy1hLWRldGVybWluaXN0aWMtb2ZmbGluZS1lczI1Ni1kZW1vLXNpZ25hdHVyZQ"
        let demoJWTToken = "\(demoJWTHeader).\(demoJWTPayload).\(demoJWTSignature)"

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
            ),
            ClipboardItemRecord(
                id: 108,
                contentType: .text,
                textContent: minifiedJSON,
                contentHash: "demo-108",
                byteSize: Data(minifiedJSON.utf8).count,
                sourceAppBundleID: jsonSourceBundleID,
                sourceAppName: jsonSourceAppName,
                firstCopiedAt: now.addingTimeInterval(-32000),
                lastCopiedAt: now.addingTimeInterval(-5400),
                copyCount: 2,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 109,
                contentType: .text,
                textContent: epochTimestampMillis,
                contentHash: "demo-109",
                byteSize: Data(epochTimestampMillis.utf8).count,
                sourceAppBundleID: "com.apple.Terminal",
                sourceAppName: "终端",
                firstCopiedAt: now.addingTimeInterval(-36000),
                lastCopiedAt: now.addingTimeInterval(-6600),
                copyCount: 1,
                isPinned: false
            ),
            ClipboardItemRecord(
                id: 110,
                contentType: .text,
                textContent: demoJWTToken,
                contentHash: "demo-110",
                byteSize: Data(demoJWTToken.utf8).count,
                sourceAppBundleID: "com.apple.Safari",
                sourceAppName: "Safari 浏览器",
                firstCopiedAt: now.addingTimeInterval(-42000),
                lastCopiedAt: now.addingTimeInterval(-7800),
                copyCount: 2,
                isPinned: false
            )
        ]
    }

    private static func base64URLEncodeWithoutPadding(_ utf8String: String) -> String {
        Data(utf8String.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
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

    // MARK: - Annotation Toolbar & Vector Showcase Snapshots

    private struct AnnotationShowcaseContext {
        let canvasLogical: CGSize
        let dpiScale: CGFloat
        let baseCG: CGImage
        let showcaseDoc: AnnotationDocument
        let session: AnnotationSessionController
    }

    private static func prepareAnnotationShowcaseContext() -> AnnotationShowcaseContext? {
        let dpiScale: CGFloat = 2.0
        let canvasLogical = CGSize(width: 720, height: 420)
        guard let baseCG = renderVectorShowcaseBackdrop(logicalSize: canvasLogical, dpiScale: dpiScale) else {
            return nil
        }

        let showcaseDoc = AnnotationDocument(
            items: [
                AnnotationItem(
                    payload: .spotlight(
                        mode: .cutoutDim,
                        rect: NormalizedRect(x: 0.05, y: 0.09, width: 0.48, height: 0.56),
                        color: .black,
                        opacity: 0.42,
                        isRounded: true
                    )
                ),
                AnnotationItem(
                    payload: .shape(
                        kind: .rectangle,
                        rect: NormalizedRect(x: 0.07, y: 0.13, width: 0.44, height: 0.48),
                        color: .red,
                        lineWidth: 3.0,
                        isFilled: false,
                        isRounded: true
                    )
                ),
                AnnotationItem(
                    payload: .arrow(
                        start: NormalizedPoint(x: 0.69, y: 0.18),
                        end: NormalizedPoint(x: 0.52, y: 0.34),
                        color: .red,
                        lineWidth: 4.0,
                        hasArrowhead: true
                    )
                ),
                AnnotationItem(
                    payload: .arrow(
                        start: NormalizedPoint(x: 0.69, y: 0.49),
                        end: NormalizedPoint(x: 0.52, y: 0.42),
                        color: .white,
                        lineWidth: 4.0,
                        hasArrowhead: true
                    )
                ),
                AnnotationItem(
                    payload: .serial(
                        center: NormalizedPoint(x: 0.73, y: 0.15),
                        number: 1,
                        radiusPoints: 14.0,
                        color: .red,
                        isFilled: true
                    )
                ),
                AnnotationItem(
                    payload: .serial(
                        center: NormalizedPoint(x: 0.80, y: 0.15),
                        number: 12,
                        radiusPoints: 14.0,
                        color: .blue,
                        isFilled: true
                    )
                ),
                AnnotationItem(
                    payload: .magnifier(
                        sourceCenter: NormalizedPoint(x: 0.25, y: 0.36),
                        sourceRadiusRatio: 0.11,
                        lensCenter: NormalizedPoint(x: 0.78, y: 0.70),
                        lensRadiusRatio: 0.20,
                        zoom: 2.2,
                        shape: .circle,
                        borderColor: .blue,
                        borderWidth: 2.8
                    )
                ),
                AnnotationItem(
                    payload: .text(
                        origin: NormalizedPoint(x: 0.08, y: 0.78),
                        text: "CleanShot / PixPin 矢量标注 · 中文输入零跳动",
                        fontSize: 15.0,
                        isBold: true,
                        color: .yellow,
                        hasPillBackground: true
                    )
                )
            ],
            watermark: nil,
            serialNextNumber: 13
        )

        let session = AnnotationSessionController(
            baseImage: baseCG,
            dpiScale: dpiScale,
            document: showcaseDoc,
            showCaptureActions: true
        )
        session.activeTool = .autoMosaic
        return AnnotationShowcaseContext(
            canvasLogical: canvasLogical,
            dpiScale: dpiScale,
            baseCG: baseCG,
            showcaseDoc: showcaseDoc,
            session: session
        )
    }

    private static func renderAnnotationShowcasePNGs(
        into outputDir: URL,
        context: AnnotationShowcaseContext?,
        completion: @escaping ([String]) -> Void
    ) {
        var written: [String] = []
        let dpiScale = context?.dpiScale ?? 2.0
        let canvasLogical = context?.canvasLogical ?? CGSize(width: 720, height: 420)

        guard let ctx = context ?? prepareAnnotationShowcaseContext() else {
            if let magneticURL = renderMagneticAlignmentGuidesShowcasePNG(
                into: outputDir,
                logicalSize: canvasLogical,
                dpiScale: dpiScale
            ) {
                written.append(magneticURL)
            }
            completion(written)
            return
        }

        // 1. Render full vector primitives showcase (`annotation_vectors_showcase.png`)
        let renderer = AnnotationRenderer()
        let composite = renderer.renderCompositeCGImage(
            baseImage: ctx.baseCG,
            dpiScale: dpiScale,
            document: ctx.showcaseDoc
        )
        let vectorURL = outputDir.appendingPathComponent("annotation_vectors_showcase.png")
        if let pngData = ImageCodec.encodePNGData(from: composite, dpiScale: dpiScale),
           (try? pngData.write(to: vectorURL, options: .atomic)) != nil {
            written.append(vectorURL.path)
        }

        // 2. Yield to top-level `NSApp.run()` in 0.05s increments (up to 5.0s) so `DispatchQueue.main.async`
        //    drains cleanly and `autoMosaicStatusText` settles before capturing all 4 two-tier toolbars!
        let session = ctx.session
        session.activeTool = .autoMosaic

        var waited: TimeInterval = 0
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { timer in
            MainActor.assumeIsolated {
                waited += 0.05
                if waited < 5.0 && viewContainsAutoMosaicPendingLabel(session.toolbarView) {
                    return
                }
                timer.invalidate()

                let toolbarVariants: [(baseName: String, tool: AnnotationToolKind)] = [
                    ("annotation_toolbar", .arrow),
                    ("annotation_toolbar_text", .text),
                    ("annotation_toolbar_mosaic", .autoMosaic),
                    ("annotation_toolbar_watermark", .watermark)
                ]

                for variant in toolbarVariants {
                    NSApp.appearance = NSAppearance(named: .aqua)
                    session.activeTool = variant.tool
                    pumpRunLoop(seconds: 0.06)

                    let toolbarView = session.toolbarView
                    invalidateViewHierarchy(toolbarView)
                    toolbarView.layoutSubtreeIfNeeded()
                    let intrinsic = toolbarView.intrinsicContentSize
                    let tbSize = (intrinsic.width > 20 && intrinsic.height > 20)
                        ? intrinsic
                        : NSSize(
                            width: max(toolbarView.bounds.size.width, intrinsic.width),
                            height: max(toolbarView.bounds.size.height, intrinsic.height)
                        )
                    guard tbSize.width > 20, tbSize.height > 20 else { continue }

                    let pad: CGFloat = 10
                    let hostSize = NSSize(width: tbSize.width + pad * 2, height: tbSize.height + pad * 2)
                    let hostWindow = NSPanel(
                        contentRect: NSRect(origin: .zero, size: hostSize),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered,
                        defer: false
                    )
                    hostWindow.isOpaque = false
                    hostWindow.backgroundColor = .clear
                    hostWindow.hasShadow = false
                    let hostView = NSView(frame: NSRect(origin: .zero, size: hostSize))
                    hostView.wantsLayer = true
                    toolbarView.removeFromSuperview()
                    toolbarView.frame = NSRect(x: pad, y: pad, width: tbSize.width, height: tbSize.height)
                    toolbarView.layoutSubtreeIfNeeded()
                    hostView.addSubview(toolbarView)
                    hostWindow.contentView = hostView
                    centerWindowOnMainScreen(hostWindow)
                    hostWindow.orderFrontRegardless()
                    hostWindow.makeFirstResponder(nil)

                    for (suffix, appName) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                        guard let appearance = NSAppearance(named: appName) else { continue }
                        NSApp.appearance = appearance
                        hostWindow.appearance = appearance
                        hostView.appearance = appearance
                        toolbarView.appearance = appearance
                        invalidateViewHierarchy(hostView)
                        pumpRunLoop(seconds: 0.06)

                        let pxW = max(1, Int((hostSize.width * dpiScale).rounded()))
                        let pxH = max(1, Int((hostSize.height * dpiScale).rounded()))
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
                        ) else { continue }
                        rep.size = hostSize

                        appearance.performAsCurrentDrawingAppearance {
                            hostView.cacheDisplay(in: hostView.bounds, to: rep)
                        }

                        let outURL = outputDir.appendingPathComponent("\(variant.baseName)_\(suffix).png")
                        if let cg = rep.cgImage,
                           let data = ImageCodec.encodePNGData(from: cg, dpiScale: dpiScale),
                           (try? data.write(to: outURL, options: .atomic)) != nil {
                            written.append(outURL.path)
                        }
                    }
                    toolbarView.removeFromSuperview()
                    hostWindow.orderOut(nil)
                }

                // 3. Render live Smart Magnetic Alignment Guides showcase (`annotation_magnetic_guides_showcase.png`)
                if let magneticURL = renderMagneticAlignmentGuidesShowcasePNG(
                    into: outputDir,
                    logicalSize: canvasLogical,
                    dpiScale: dpiScale
                ) {
                    written.append(magneticURL)
                }

                completion(written)
            }
        }
    }

    private static func renderMagneticAlignmentGuidesShowcasePNG(
        into outputDir: URL,
        logicalSize: CGSize,
        dpiScale: CGFloat
    ) -> String? {
        guard let splitBackdropCG = renderMagneticGuidesShowcaseBackdrop(
            logicalSize: logicalSize,
            dpiScale: dpiScale
        ) else {
            return nil
        }

        let magneticDoc = AnnotationDocument(
            items: [
                // Reference item A on the bright white card (`minY = 0.22`, `height = 0.34`)
                AnnotationItem(
                    payload: .shape(
                        kind: .rectangle,
                        rect: NormalizedRect(x: 0.06, y: 0.22, width: 0.28, height: 0.34),
                        color: .red,
                        lineWidth: 3.0,
                        isFilled: false,
                        isRounded: true
                    )
                ),
                // Reference serial badge centered horizontally on canvas (`midX = 0.50`)
                AnnotationItem(
                    payload: .serial(
                        center: NormalizedPoint(x: 0.50, y: 0.115),
                        number: 1,
                        radiusPoints: 14.0,
                        color: .red,
                        isFilled: true
                    )
                ),
                // Reference callout arrow pointing cleanly below the rectangles
                AnnotationItem(
                    payload: .arrow(
                        start: NormalizedPoint(x: 0.20, y: 0.68),
                        end: NormalizedPoint(x: 0.36, y: 0.52),
                        color: .red,
                        lineWidth: 3.5,
                        hasArrowhead: true
                    )
                ),
                // Explanatory caption pill at bottom
                AnnotationItem(
                    payload: .text(
                        origin: NormalizedPoint(x: 0.06, y: 0.82),
                        text: "智能磁吸参考线 · 4pt 自动对齐边缘与画布中心（按住 ⌃ 临时禁用）",
                        fontSize: 13.5,
                        isBold: true,
                        color: .yellow,
                        hasPillBackground: true
                    )
                ),
                // Actively dragged blue rounded rectangle (`width = 0.26`, `height = 0.26`, distinct height so `minY = 0.22` top-edge guide is unique!)
                AnnotationItem(
                    payload: .shape(
                        kind: .rectangle,
                        rect: NormalizedRect(x: 0.62, y: 0.36, width: 0.26, height: 0.26),
                        color: .blue,
                        lineWidth: 3.0,
                        isFilled: false,
                        isRounded: true
                    )
                )
            ],
            watermark: nil,
            serialNextNumber: 2
        )

        let session = AnnotationSessionController(
            baseImage: splitBackdropCG,
            dpiScale: dpiScale,
            document: magneticDoc,
            showCaptureActions: false
        )
        session.activeTool = .select

        let hostPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: logicalSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hostPanel.isOpaque = true
        hostPanel.hasShadow = false

        let canvasView = session.canvasView
        canvasView.removeFromSuperview()
        canvasView.frame = NSRect(origin: .zero, size: logicalSize)
        hostPanel.contentView = canvasView
        centerWindowOnMainScreen(hostPanel)
        hostPanel.orderFrontRegardless()
        hostPanel.makeFirstResponder(canvasView)
        invalidateViewHierarchy(canvasView)
        pumpRunLoop(seconds: 0.04)

        // Grab top-edge midpoint of dragged blue rectangle `(0.75, 0.36)` (far from corner resize handles, right on stroke)
        // and drag within `+1.8pt` horizontally of canvas/serial center `x = 0.50` (`rect.x = 0.37`) and `+1.5pt` vertically
        // of reference red rectangle's top edge `y = 0.22` (`rect.y = 0.22`), lighting up dual-axis dashed cyan/halo guides!
        let downViewPt = NSPoint(x: 0.75 * logicalSize.width, y: 0.36 * logicalSize.height)
        let dragViewPt = NSPoint(
            x: 0.50 * logicalSize.width + 1.8,
            y: 0.22 * logicalSize.height + 1.5
        )
        let downWinPt = canvasView.convert(downViewPt, to: nil)
        let dragWinPt = canvasView.convert(dragViewPt, to: nil)
        let uptime = ProcessInfo.processInfo.systemUptime

        if let downEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: downWinPt,
            modifierFlags: [],
            timestamp: uptime,
            windowNumber: hostPanel.windowNumber,
            context: nil,
            eventNumber: 9001,
            clickCount: 1,
            pressure: 1.0
        ) {
            canvasView.mouseDown(with: downEvent)
        }

        if let dragEvent = NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: dragWinPt,
            modifierFlags: [],
            timestamp: uptime + 0.016,
            windowNumber: hostPanel.windowNumber,
            context: nil,
            eventNumber: 9002,
            clickCount: 1,
            pressure: 1.0
        ) {
            canvasView.mouseDragged(with: dragEvent)
        }

        canvasView.needsDisplay = true
        canvasView.displayIfNeeded()

        let pxW = max(1, Int((logicalSize.width * dpiScale).rounded()))
        let pxH = max(1, Int((logicalSize.height * dpiScale).rounded()))
        var writtenPath: String?
        if let rep = NSBitmapImageRep(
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
        ) {
            rep.size = logicalSize
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
                canvasView.cacheDisplay(in: canvasView.bounds, to: rep)
            }
            let outURL = outputDir.appendingPathComponent("annotation_magnetic_guides_showcase.png")
            if let cg = rep.cgImage,
               let pngData = ImageCodec.encodePNGData(from: cg, dpiScale: dpiScale),
               (try? pngData.write(to: outURL, options: .atomic)) != nil {
                writtenPath = outURL.path
            }
        }

        if let upEvent = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: dragWinPt,
            modifierFlags: [],
            timestamp: uptime + 0.032,
            windowNumber: hostPanel.windowNumber,
            context: nil,
            eventNumber: 9003,
            clickCount: 1,
            pressure: 0.0
        ) {
            canvasView.mouseUp(with: upEvent)
        }

        canvasView.removeFromSuperview()
        hostPanel.orderOut(nil)
        return writtenPath
    }

    private static func renderMagneticGuidesShowcaseBackdrop(
        logicalSize: CGSize,
        dpiScale: CGFloat
    ) -> CGImage? {
        let pxW = Int(logicalSize.width * dpiScale)
        let pxH = Int(logicalSize.height * dpiScale)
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

        // Right/base dark slate backdrop (`#141822` -> `#1B283D`) so guides prove dark-surface glow
        let darkColors = [
            CGColor(srgbRed: 0.08, green: 0.095, blue: 0.135, alpha: 1.0),
            CGColor(srgbRed: 0.11, green: 0.16, blue: 0.25, alpha: 1.0)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: darkColors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: logicalSize.height),
                end: CGPoint(x: logicalSize.width, y: 0),
                options: []
            )
        }

        // Subtle dark grid
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.05)
        ctx.setLineWidth(1)
        for x in stride(from: 24, to: logicalSize.width, by: 24) {
            ctx.move(to: CGPoint(x: x, y: 0))
            ctx.addLine(to: CGPoint(x: x, y: logicalSize.height))
        }
        for y in stride(from: 24, to: logicalSize.height, by: 24) {
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: logicalSize.width, y: y))
        }
        ctx.strokePath()

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)

        // Left pure-white macOS document card (`#FFFFFF`) so the horizontal guide rail clearly demonstrates
        // its dual-contrast dark halo over pure white AND bright cyan dashes over dark slate!
        let whiteCardRect = NSRect(x: 24, y: 112, width: 320, height: 280)
        let whiteCardPath = NSBezierPath(roundedRect: whiteCardRect, xRadius: 10, yRadius: 10)
        NSColor.white.setFill()
        whiteCardPath.fill()
        NSColor(white: 0.0, alpha: 0.10).setStroke()
        whiteCardPath.lineWidth = 1
        whiteCardPath.stroke()

        let lightTitleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .bold),
            .foregroundColor: NSColor(white: 0.10, alpha: 1.0)
        ]
        ("Light Card (#FFFFFF)" as NSString).draw(
            at: NSPoint(x: 44, y: logicalSize.height - 62),
            withAttributes: lightTitleAttrs
        )
        // Positioned cleanly inside red rectangle (`x: 43..245`, `y_bottom: 185..328`) with generous margins
        let lightBodyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.0, weight: .semibold),
            .foregroundColor: NSColor(white: 0.24, alpha: 1.0)
        ]
        ("4pt Magnetic Snap" as NSString).draw(
            at: NSPoint(x: 62, y: logicalSize.height - 144),
            withAttributes: lightBodyAttrs
        )
        ("Dual-Contrast Halo Rail" as NSString).draw(
            at: NSPoint(x: 62, y: logicalSize.height - 168),
            withAttributes: lightBodyAttrs
        )

        let darkTitleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .bold),
            .foregroundColor: NSColor(srgbRed: 0.62, green: 0.86, blue: 1.0, alpha: 0.94)
        ]
        ("Dark Canvas (#141822)" as NSString).draw(
            at: NSPoint(x: 472, y: logicalSize.height - 62),
            withAttributes: darkTitleAttrs
        )
        // Positioned cleanly below dragged blue rectangle (`y_bottom < 200`) with zero stroke overlap
        let darkBodyAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.0, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.76)
        ]
        ("x = 0.50 画布中心吸附 · y = 0.22 顶边对齐" as NSString).draw(
            at: NSPoint(x: 404, y: logicalSize.height - 266),
            withAttributes: darkBodyAttrs
        )

        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    private static func renderVectorShowcaseBackdrop(logicalSize: CGSize, dpiScale: CGFloat) -> CGImage? {
        let pxW = Int(logicalSize.width * dpiScale)
        let pxH = Int(logicalSize.height * dpiScale)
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

        let colors = [
            CGColor(srgbRed: 0.11, green: 0.15, blue: 0.25, alpha: 1.0),
            CGColor(srgbRed: 0.14, green: 0.22, blue: 0.34, alpha: 1.0)
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: logicalSize.height),
                end: CGPoint(x: logicalSize.width, y: 0),
                options: []
            )
        }

        // Subtle grid lines and mock UI card inside spotlight zone so magnifier loupe clearly shows 2.2x zoom!
        ctx.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.06)
        ctx.setLineWidth(1)
        for x in stride(from: 24, to: logicalSize.width, by: 24) {
            ctx.move(to: CGPoint(x: x, y: 0))
            ctx.addLine(to: CGPoint(x: x, y: logicalSize.height))
        }
        for y in stride(from: 24, to: logicalSize.height, by: 24) {
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: logicalSize.width, y: y))
        }
        ctx.strokePath()

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .bold),
            .foregroundColor: NSColor(srgbRed: 0.56, green: 0.84, blue: 1.0, alpha: 0.95)
        ]
        ("ScreenCaptureKit @2x" as NSString).draw(
            at: NSPoint(x: 92, y: logicalSize.height - 152),
            withAttributes: titleAttrs
        )
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.82)
        ]
        ("144 DPI · Vision OCR · SQLite WAL" as NSString).draw(
            at: NSPoint(x: 92, y: logicalSize.height - 178),
            withAttributes: subAttrs
        )
        NSGraphicsContext.restoreGraphicsState()

        return ctx.makeImage()
    }

    // MARK: - Menu Bar Status Item Showcase (`menubar_status_light.png` & `menubar_status_dark.png`)

    private static func renderMenuBarStatusShowcasePNGs(into outputDir: URL) -> [String] {
        var written: [String] = []
        let dpiScale: CGFloat = 2.0
        let stripSize = NSSize(width: 484, height: 48)
        let barHeight: CGFloat = 28

        for (suffix, isDark) in [("light", false), ("dark", true)] {
            let pxW = Int((stripSize.width * dpiScale).rounded())
            let pxH = Int((stripSize.height * dpiScale).rounded())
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
            ) else { continue }
            rep.size = stripSize

            let appearanceName: NSAppearance.Name = isDark ? .darkAqua : .aqua
            let appearance = NSAppearance(named: appearanceName)

            let hostView = NSView(frame: NSRect(origin: .zero, size: stripSize))
            hostView.wantsLayer = true
            hostView.appearance = appearance

            // Custom backdrop view drawing realistic wallpaper sliver + translucent macOS Menu Bar
            let backdrop = MenuBarShowcaseStripView(frame: NSRect(origin: .zero, size: stripSize), isDarkMenuBar: isDark, barHeight: barHeight)
            hostView.addSubview(backdrop)

            let barMinY = stripSize.height - barHeight
            let inkColor: NSColor = isDark
                ? NSColor(white: 1.0, alpha: 0.94)
                : NSColor(white: 0.08, alpha: 0.92)

            // 1. Normal template ClipPin status button (isTemplate = true tinted via contentTintColor)
            let normalIcon = AppBrandIcon.renderStatusBarIcon(showConflictBadge: false)
            let normalButton = makeMenuBarMockStatusButton(
                frame: NSRect(x: 84, y: barMinY + 3, width: 26, height: 22),
                templateImage: normalIcon,
                tintColor: inkColor,
                includeConflictDot: false
            )
            hostView.addSubview(normalButton)

            // 2. Conflict-badged template ClipPin status button (isTemplate = true + hit-transparent systemOrange dot subview)
            let conflictIcon = AppBrandIcon.renderStatusBarIcon(showConflictBadge: true)
            let conflictButton = makeMenuBarMockStatusButton(
                frame: NSRect(x: 194, y: barMinY + 3, width: 26, height: 22),
                templateImage: conflictIcon,
                tintColor: inkColor,
                includeConflictDot: true
            )
            hostView.addSubview(conflictButton)

            // 3. Neighboring standard macOS status bar SF Symbols (`wifi`, `magnifyingglass`, `battery.100`)
            let systemSymbols: [(name: String, x: CGFloat, pointSize: CGFloat)] = [
                ("wifi", 284, 13.5),
                ("magnifyingglass", 320, 13.0),
                ("battery.100", 356, 14.5)
            ]
            for sym in systemSymbols {
                if let raw = NSImage(systemSymbolName: sym.name, accessibilityDescription: nil) {
                    let cfg = NSImage.SymbolConfiguration(pointSize: sym.pointSize, weight: .medium)
                    let img = raw.withSymbolConfiguration(cfg) ?? raw
                    img.isTemplate = true
                    let btn = makeMenuBarMockStatusButton(
                        frame: NSRect(x: sym.x, y: barMinY + 3, width: 28, height: 22),
                        templateImage: img,
                        tintColor: inkColor,
                        includeConflictDot: false
                    )
                    hostView.addSubview(btn)
                }
            }

            invalidateViewHierarchy(hostView)

            if let appearance {
                appearance.performAsCurrentDrawingAppearance {
                    hostView.cacheDisplay(in: hostView.bounds, to: rep)
                }
            } else {
                hostView.cacheDisplay(in: hostView.bounds, to: rep)
            }

            let outURL = outputDir.appendingPathComponent("menubar_status_\(suffix).png")
            if let cg = rep.cgImage,
               let data = ImageCodec.encodePNGData(from: cg, dpiScale: dpiScale),
               (try? data.write(to: outURL, options: .atomic)) != nil {
                written.append(outURL.path)
            }
        }

        return written
    }

    private static func makeMenuBarMockStatusButton(
        frame: NSRect,
        templateImage: NSImage,
        tintColor: NSColor,
        includeConflictDot: Bool
    ) -> NSButton {
        let button = NSButton(frame: frame)
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        button.image = templateImage
        button.contentTintColor = tintColor
        if includeConflictDot {
            let dotView = StatusItemConflictDotView(frame: button.bounds)
            dotView.autoresizingMask = [.width, .height]
            button.addSubview(dotView)
        }
        return button
    }
}

private final class MenuBarShowcaseStripView: NSView {
    let isDarkMenuBar: Bool
    let barHeight: CGFloat

    init(frame frameRect: NSRect, isDarkMenuBar: Bool, barHeight: CGFloat) {
        self.isDarkMenuBar = isDarkMenuBar
        self.barHeight = barHeight
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        // 1. Desktop wallpaper backdrop
        let wallStart = isDarkMenuBar
            ? NSColor(srgbRed: 0.08, green: 0.12, blue: 0.24, alpha: 1.0)
            : NSColor(srgbRed: 0.78, green: 0.87, blue: 0.98, alpha: 1.0)
        let wallEnd = isDarkMenuBar
            ? NSColor(srgbRed: 0.12, green: 0.22, blue: 0.36, alpha: 1.0)
            : NSColor(srgbRed: 0.88, green: 0.93, blue: 0.99, alpha: 1.0)
        NSGradient(starting: wallStart, ending: wallEnd)?.draw(in: bounds, angle: 0)

        // 2. Translucent macOS Menu Bar strip at top
        let barRect = NSRect(x: 0, y: bounds.height - barHeight, width: bounds.width, height: barHeight)
        let barFill = isDarkMenuBar
            ? NSColor(srgbRed: 0.12, green: 0.14, blue: 0.20, alpha: 0.86)
            : NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.88)
        barFill.setFill()
        barRect.fill()

        // Bottom menu bar hairline
        let sepColor = isDarkMenuBar
            ? NSColor(white: 1.0, alpha: 0.12)
            : NSColor(white: 0.0, alpha: 0.10)
        sepColor.setFill()
        NSRect(x: 0, y: barRect.minY, width: bounds.width, height: 0.5).fill()

        // Highlight pill behind the two ClipPin icon slots so their bounds are easy to read
        let pillFill = isDarkMenuBar
            ? NSColor(white: 1.0, alpha: 0.10)
            : NSColor(white: 0.0, alpha: 0.055)
        for slotX in [CGFloat(84), CGFloat(194)] {
            let slotRect = NSRect(x: slotX - 2, y: barRect.minY + 3, width: 30, height: 22)
            pillFill.setFill()
            NSBezierPath(roundedRect: slotRect, xRadius: 5, yRadius: 5).fill()
        }

        let labelColor = isDarkMenuBar
            ? NSColor(white: 1.0, alpha: 0.82)
            : NSColor(white: 0.12, alpha: 0.78)
        let captionAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
            .foregroundColor: labelColor
        ]
        ("正常模板" as NSString).draw(at: NSPoint(x: 36, y: barRect.minY + 7.5), withAttributes: captionAttrs)
        ("冲突角标" as NSString).draw(at: NSPoint(x: 146, y: barRect.minY + 7.5), withAttributes: captionAttrs)

        // Subtle divider between ClipPin showcase and system status icons
        let vDiv = isDarkMenuBar ? NSColor(white: 1.0, alpha: 0.16) : NSColor(white: 0.0, alpha: 0.14)
        vDiv.setFill()
        NSRect(x: 264, y: barRect.minY + 6, width: 1, height: 16).fill()

        // Clock readout at right edge matching macOS Menu Bar
        let clockColor = isDarkMenuBar
            ? NSColor(white: 1.0, alpha: 0.94)
            : NSColor(white: 0.08, alpha: 0.92)
        let clockAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium),
            .foregroundColor: clockColor
        ]
        ("周日 14:30" as NSString).draw(at: NSPoint(x: 398, y: barRect.minY + 6.5), withAttributes: clockAttrs)

        // Bottom caption strip on wallpaper sliver
        let subColor = isDarkMenuBar
            ? NSColor(white: 1.0, alpha: 0.65)
            : NSColor(white: 0.15, alpha: 0.68)
        let subAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9.5, weight: .medium),
            .foregroundColor: subColor
        ]
        ("isTemplate = true 原生着色 · 镂空橙点零遮挡" as NSString).draw(at: NSPoint(x: 36, y: 4), withAttributes: subAttrs)
    }
}
