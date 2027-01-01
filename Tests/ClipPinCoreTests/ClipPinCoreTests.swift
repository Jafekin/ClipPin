import AppKit
import Carbon.HIToolbox
import CoreGraphics
import CoreText
import ImageIO
import SQLite3
import Testing
@testable import ClipPinCore

final class ClipPinCoreTests {
    private let tempDir: URL
    private let defaultsSuiteName: String
    private let testDefaults: UserDefaults
    private let settings: AppSettings
    private var storage: ClipPinStorage!

    init() {
        let uuid = UUID().uuidString
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipPinCoreTests-\(uuid)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        defaultsSuiteName = "com.clippin.tests.\(uuid)"
        testDefaults = UserDefaults(suiteName: defaultsSuiteName)!
        settings = AppSettings(userDefaults: testDefaults)
        storage = ClipPinStorage(baseDirectoryURL: tempDir, settings: settings)
    }

    deinit {
        storage = nil
        testDefaults.removePersistentDomain(forName: defaultsSuiteName)
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - Helpers

    private func makeSolidImage(width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(red: 1.0 - r, green: 1.0 - g, blue: b, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: min(20, width), height: min(20, height)))
        return ctx.makeImage()!
    }

    private func makeTextImage(text: String, width: Int = 800, height: Int = 200) -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 56, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.0, alpha: 1.0)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        ctx.textPosition = CGPoint(x: 36, y: 70)
        CTLineDraw(line, ctx)
        return ctx.makeImage()!
    }

    private func readJournalMode(at dbURL: URL) -> String? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return nil
        }
        defer { sqlite3_close_v2(db) }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA journal_mode;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_text(stmt, 0) else {
            return nil
        }
        return String(cString: ptr)
    }

    // MARK: - Tests

    @Test func sqliteWALAndCRUD() throws {
        let dbURL = tempDir.appendingPathComponent("db.sqlite3")
        #expect(FileManager.default.fileExists(atPath: dbURL.path))
        #expect(readJournalMode(at: dbURL)?.lowercased() == "wal")

        let t1 = try #require(storage.upsertText("first snippet", contentType: .text))
        let t2 = try #require(storage.upsertText("/Users/demo/report.pdf", contentType: .file))
        let t3 = try #require(storage.upsertText("third snippet", contentType: .text))

        var items = storage.fetchItems(query: "", limit: 50)
        #expect(items.count == 3)
        #expect(items.map(\.id) == [t3.id, t2.id, t1.id])
        #expect(items[1].contentType == .file)

        storage.setPinned(true, itemID: t1.id)
        items = storage.fetchItems(query: "", limit: 50)
        #expect(items.first?.id == t1.id)
        #expect(items.first?.isPinned == true)

        storage.deleteItem(id: t2.id)
        items = storage.fetchItems(query: "", limit: 50)
        #expect(items.count == 2)

        storage.clearUnpinnedHistory()
        items = storage.fetchItems(query: "", limit: 50)
        #expect(items.count == 1)
        #expect(items.first?.id == t1.id)
    }

    @Test func sha256DeduplicationAndCopyCount() throws {
        let first = try #require(storage.upsertText("duplicate-me", contentType: .text))
        #expect(first.copyCount == 1)
        #expect(first.contentHash.count == 64)

        usleep(15_000)
        let second = try #require(storage.upsertText("duplicate-me", contentType: .text))
        #expect(second.id == first.id)
        #expect(second.contentHash == first.contentHash)
        #expect(second.copyCount == 2)
        #expect(second.lastCopiedAt >= first.lastCopiedAt)
        #expect(storage.fetchItems(query: "", limit: 50).count == 1)

        let img = makeSolidImage(width: 120, height: 80, r: 0.2, g: 0.6, b: 0.9)
        let img1 = try #require(storage.storeImage(img, dpiScale: 2.0, triggerAutoOCR: false))
        let img2 = try #require(storage.storeImage(img, dpiScale: 2.0, triggerAutoOCR: false))
        #expect(img1.id == img2.id)
        #expect(img1.contentHash == img2.contentHash)
        #expect(img2.copyCount == 2)
        #expect(storage.fetchItems(query: "", limit: 50).count == 2)
    }

    @Test func ocrTextSearchIndexing() throws {
        let img = makeSolidImage(width: 200, height: 100, r: 0.8, g: 0.3, b: 0.2)
        let rec = try #require(storage.storeImage(img, dpiScale: 2.0, triggerAutoOCR: false))
        storage.updateOCRText("发票总额 1280.50 元 ClipPin_100%", forItemID: rec.id)

        #expect(storage.fetchItems(query: "发票", limit: 10).map(\.id) == [rec.id])
        #expect(storage.fetchItems(query: "clippin_100%", limit: 10).map(\.id) == [rec.id])
        #expect(storage.fetchItems(query: "不存在的内容", limit: 10).isEmpty)

        storage.upsertText("plain text abcdef", contentType: .text)
        #expect(storage.fetchItems(query: "100%", limit: 10).map(\.id) == [rec.id])
        #expect(storage.fetchItems(query: "a_c", limit: 10).isEmpty)
    }

    @Test func retentionPruningAndOrphanCleanup() throws {
        settings.maxHistoryItems = 200

        let pinnedImg = makeSolidImage(width: 100, height: 100, r: 0.99, g: 0.01, b: 0.5)
        let pinnedRecord = try #require(storage.storeImage(pinnedImg, dpiScale: 2.0, triggerAutoOCR: false))
        storage.setPinned(true, itemID: pinnedRecord.id)

        let oldestImg = makeSolidImage(width: 100, height: 100, r: 0.01, g: 0.99, b: 0.5)
        let oldestRecord = try #require(storage.storeImage(oldestImg, dpiScale: 2.0, triggerAutoOCR: false))
        let oldestImageURL = tempDir.appendingPathComponent(try #require(oldestRecord.imageRelPath))
        let oldestThumbURL = tempDir.appendingPathComponent(try #require(oldestRecord.thumbRelPath))
        #expect(FileManager.default.fileExists(atPath: oldestImageURL.path))
        #expect(FileManager.default.fileExists(atPath: oldestThumbURL.path))

        for i in 0..<204 {
            storage.upsertText("item-\(i)", contentType: .text)
        }

        let remaining = storage.fetchItems(query: "", limit: 300)
        #expect(remaining.count == 201) // 200 unpinned + 1 pinned
        #expect(remaining.contains(where: { $0.id == pinnedRecord.id }))
        #expect(!remaining.contains(where: { $0.id == oldestRecord.id }))

        #expect(!FileManager.default.fileExists(atPath: oldestImageURL.path))
        #expect(!FileManager.default.fileExists(atPath: oldestThumbURL.path))
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent(try #require(pinnedRecord.imageRelPath)).path))
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent(try #require(pinnedRecord.thumbRelPath)).path))

        #expect(storage.totalDiskUsageBytes() > 0)
    }

    @Test func closedPinsStackMax20AndImageRetentionProtection() throws {
        let img = makeSolidImage(width: 160, height: 120, r: 0.3, g: 0.4, b: 0.8)
        let clipRecord = try #require(storage.storeImage(img, dpiScale: 2.0, triggerAutoOCR: false))
        let relPath = try #require(clipRecord.imageRelPath)
        let imageURL = tempDir.appendingPathComponent(relPath)
        let thumbURL = tempDir.appendingPathComponent(try #require(clipRecord.thumbRelPath))
        let annotationPayload = Data("{\"version\":1,\"items\":[1,2]}".utf8)

        let closedImagePin = ClosedPinRecord(
            isTextPin: false,
            imageRelPath: relPath,
            annotationJSON: annotationPayload,
            frameOriginX: 100,
            frameOriginY: 200,
            frameWidth: 320,
            frameHeight: 240,
            zoomScale: 1.5,
            opacity: 0.85,
            closedAt: Date(timeIntervalSince1970: 1000)
        )
        storage.pushClosedPin(closedImagePin)

        // Delete clipboard record; image file must remain protected by closed_pins reference.
        storage.deleteItem(id: clipRecord.id)
        #expect(FileManager.default.fileExists(atPath: imageURL.path))
        #expect(!FileManager.default.fileExists(atPath: thumbURL.path))

        // Push 24 more closed pins so the stack caps at 20 and evicts closedImagePin.
        for i in 1...24 {
            storage.pushClosedPin(
                ClosedPinRecord(
                    isTextPin: true,
                    textContent: "pin-\(i)",
                    frameOriginX: Double(i * 10),
                    frameOriginY: 50,
                    frameWidth: 200,
                    frameHeight: 100,
                    zoomScale: 1.0,
                    opacity: 1.0,
                    closedAt: Date(timeIntervalSince1970: Double(1000 + i))
                )
            )
        }

        #expect(storage.closedPinsCount() == 20)
        #expect(!FileManager.default.fileExists(atPath: imageURL.path))

        let popped = storage.popLastClosedPin()
        #expect(popped?.textContent == "pin-24")
        #expect(popped?.frameOriginX == 240)
        #expect(storage.closedPinsCount() == 19)

        let img2 = makeSolidImage(width: 90, height: 90, r: 0.1, g: 0.8, b: 0.2)
        let relPath2 = try #require(storage.storeImageFileForPin(cgImage: img2, dpiScale: 2.0))
        storage.pushClosedPin(
            ClosedPinRecord(
                isTextPin: false,
                imageRelPath: relPath2,
                annotationJSON: annotationPayload,
                frameOriginX: 12,
                frameOriginY: 34,
                frameWidth: 180,
                frameHeight: 180,
                zoomScale: 2.0,
                opacity: 0.7
            )
        )
        let restored = try #require(storage.popLastClosedPin())
        #expect(!restored.isTextPin)
        #expect(restored.imageRelPath == relPath2)
        #expect(restored.annotationJSON == annotationPayload)
        #expect(restored.zoomScale == 2.0)
        #expect(restored.opacity == 0.7)
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent(relPath2).path))

        for _ in 0..<20 {
            _ = storage.popLastClosedPin()
        }
        #expect(storage.closedPinsCount() == 0)
        #expect(storage.popLastClosedPin() == nil)
    }

    @Test func png144DPIRoundTripAndJPEGThumbnailSizing() throws {
        let sourceImage = makeSolidImage(width: 800, height: 600, r: 0.4, g: 0.7, b: 0.2)
        let pngData = try #require(ImageCodec.encodePNGData(from: sourceImage, dpiScale: 2.0))
        let src = try #require(CGImageSourceCreateWithData(pngData as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        let dpiW = try #require((props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue)
        let dpiH = try #require((props[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue)
        #expect(abs(dpiW - 144.0) < 0.5)
        #expect(abs(dpiH - 144.0) < 0.5)

        let record = try #require(storage.storeImage(sourceImage, dpiScale: 2.0, triggerAutoOCR: false))
        #expect(record.imageWidth == 800)
        #expect(record.imageHeight == 600)
        #expect(abs(record.dpiScale - 2.0) < 0.01)

        let thumbURL = tempDir.appendingPathComponent(try #require(record.thumbRelPath))
        let thumbData = try Data(contentsOf: thumbURL)
        let thumbSrc = try #require(CGImageSourceCreateWithData(thumbData as CFData, nil))
        let thumbProps = try #require(CGImageSourceCopyPropertiesAtIndex(thumbSrc, 0, nil) as? [CFString: Any])
        let thumbW = try #require((thumbProps[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue)
        let thumbH = try #require((thumbProps[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue)
        #expect(max(thumbW, thumbH) == 360)

        let loadedCG = try #require(storage.loadCGImage(for: record))
        #expect(loadedCG.width == 800)
        #expect(loadedCG.height == 600)

        let loadedNS = try #require(storage.loadFullImage(for: record))
        #expect(abs(loadedNS.size.width - 400) < 0.1)
        #expect(abs(loadedNS.size.height - 300) < 0.1)

        let thumb1 = try #require(storage.loadThumbnail(for: record))
        storage.purgeThumbnailMemoryCache()
        let thumb2 = try #require(storage.loadThumbnail(for: record))
        #expect(thumb1 !== thumb2)
    }

    @Test func clipboardMousePlacementIsOptInAndPersists() {
        #expect(!settings.clipboardOpensAtMouse)
        settings.clipboardOpensAtMouse = true
        let reloaded = AppSettings(userDefaults: testDefaults)
        #expect(reloaded.clipboardOpensAtMouse)
        reloaded.clipboardOpensAtMouse = false
        #expect(!AppSettings(userDefaults: testDefaults).clipboardOpensAtMouse)
    }

    @Test func caretPlacementIsIndependentOfPointerPreference() {
        #expect(!settings.clipboardPanelFollowsCaret)
        settings.clipboardOpensAtMouse = true
        settings.clipboardPanelFollowsCaret = true
        let reloaded = AppSettings(userDefaults: testDefaults)
        #expect(reloaded.clipboardPanelFollowsCaret)
        #expect(reloaded.clipboardOpensAtMouse)
        reloaded.clipboardOpensAtMouse = false
        #expect(AppSettings(userDefaults: testDefaults).clipboardPanelFollowsCaret)
    }

    @Test func localShortcutDefaultsCustomizationAndDisable() {
        let expected = ["↩", "⌥↩", "⌘S", "⌥D", "⌥P", "⌘A", "Space", "⌘D", "⌘T", "⌘0", "⌘R", "⌘E", "⌘"]
        let actions = LocalShortcutScope.allCases.flatMap(\.actions)
        #expect(actions.map { settings.localShortcut(for: $0).displayString } == expected)
        for action in actions {
            #expect(settings.localShortcutError(action.defaultCombo, for: action) == nil)
        }
        let custom = KeyCombo(keyCode: UInt32(kVK_ANSI_K), carbonModifiers: UInt32(optionKey | cmdKey))
        settings.setLocalShortcut(custom, for: .clipboardPaste)
        settings.setLocalShortcut(.disabled(), for: .capturePin)
        settings.setLocalShortcut(.modifiersOnly([.option, .shift]), for: .pinDragExport)
        let reloaded = AppSettings(userDefaults: testDefaults)
        #expect(reloaded.localShortcut(for: .clipboardPaste) == custom)
        #expect(reloaded.localShortcut(for: .capturePin).isDisabled)
        #expect(reloaded.localShortcut(for: .capturePin).tooltip("贴到桌面") == "贴到桌面")
        #expect(reloaded.localShortcut(for: .pinDragExport).displayString == "⌥⇧")
        #expect(reloaded.hotkey(for: .toggleClipboard) == AppSettings.defaultHotkey(for: .toggleClipboard))
        for action in actions { reloaded.setLocalShortcut(action.defaultCombo, for: action) }
        #expect(testDefaults.object(forKey: "ClipPin.localShortcuts") == nil)
    }

    @Test func localShortcutValidationRespectsSharedCanvasAndTyping() {
        let fixed = KeyCombo(keyCode: UInt32(kVK_ANSI_R), carbonModifiers: UInt32(cmdKey | shiftKey))
        let letter = KeyCombo(keyCode: UInt32(kVK_ANSI_K), carbonModifiers: 0)
        #expect(settings.localShortcutError(fixed, for: .pinRotate) != nil)
        #expect(settings.localShortcutError(letter, for: .clipboardPaste) != nil)
        #expect(settings.localShortcutError(letter, for: .captureMoveSelection) == nil)
        #expect(settings.localShortcutError(.modifiersOnly(.option), for: .pinDragExport) == nil)
        #expect(settings.localShortcutError(.modifiersOnly(.control), for: .pinDragExport) != nil)
        #expect(settings.localShortcutError(.modifiersOnly(.shift), for: .clipboardPaste) != nil)
        #expect(settings.localShortcutError(settings.hotkey(for: .toggleClipboard), for: .capturePin) != nil)
        let duplicate = settings.localShortcut(for: .duplicateAnnotation)
        #expect(settings.localShortcutError(duplicate, for: .clipboardTogglePin) == nil)
        #expect(settings.localShortcutError(duplicate, for: .capturePin) != nil)
        #expect(settings.localShortcutError(duplicate, for: .pinRotate) != nil)
        #expect(settings.localShortcutError(.disabled(), for: .capturePin) == nil)
        settings.setLocalShortcut(.disabled(), for: .duplicateAnnotation)
        #expect(settings.localShortcutError(duplicate, for: .pinRotate) == nil)
    }

    @Test func keyComboDisplayStringAndSettingsPersistence() {
        #expect(settings.maxHistoryItems == 200)
        #expect(settings.hotkey(for: .screenshotEdit).displayString == "⌃⇧A")
        #expect(settings.hotkey(for: .screenshotCopy).displayString == "⌃⇧S")
        #expect(settings.hotkey(for: .pinFromClipboard).displayString == "⌃⇧D")
        #expect(settings.hotkey(for: .toggleClipboard).displayString == "⇧⌘C")
        #expect(settings.hotkey(for: .toggleAllPins).displayString == "⌃⇧H")

        let custom = KeyCombo(
            keyCode: UInt32(kVK_ANSI_K),
            carbonModifiers: UInt32(optionKey | cmdKey)
        )
        #expect(custom.displayString == "⌥⌘K")
        settings.setHotkey(custom, for: .toggleClipboard)
        settings.maxHistoryItems = 150
        settings.autoSaveScreenshots = true
        settings.clipboardPreviewExpanded = true
        settings.colorFormatIsRGB = true

        let reloaded = AppSettings(userDefaults: testDefaults)
        #expect(reloaded.hotkey(for: .toggleClipboard) == custom)
        #expect(reloaded.maxHistoryItems == 150)
        #expect(reloaded.autoSaveScreenshots)
        #expect(reloaded.clipboardPreviewExpanded)
        #expect(reloaded.colorFormatIsRGB)
    }

    @Test func privacyFilterAndConflictDetection() {
        #expect(
            PasteboardService.shouldIgnorePasteboard(
                types: [NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")],
                sourceBundleID: "com.example.app",
                settings: settings
            )
        )
        #expect(
            PasteboardService.shouldIgnorePasteboard(
                types: [NSPasteboard.PasteboardType("org.nspasteboard.TransientType")],
                sourceBundleID: "com.example.app",
                settings: settings
            )
        )
        #expect(
            PasteboardService.shouldIgnorePasteboard(
                types: [NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")],
                sourceBundleID: "com.example.app",
                settings: settings
            )
        )
        #expect(
            PasteboardService.shouldIgnorePasteboard(
                types: [.string],
                sourceBundleID: "com.1password.1password",
                settings: settings
            )
        )
        #expect(
            !PasteboardService.shouldIgnorePasteboard(
                types: [.string],
                sourceBundleID: "com.apple.TextEdit",
                settings: settings
            )
        )

        settings.ignoredPasteboardTypes = ["com.custom.secret"]
        #expect(
            PasteboardService.shouldIgnorePasteboard(
                types: [NSPasteboard.PasteboardType("com.custom.secret")],
                sourceBundleID: "com.apple.TextEdit",
                settings: settings
            )
        )

        settings.filterConcealedPasswords = false
        #expect(
            !PasteboardService.shouldIgnorePasteboard(
                types: [NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")],
                sourceBundleID: "com.apple.TextEdit",
                settings: settings
            )
        )

        let running: Set<String> = ["com.depthpicture.PixPin", "org.p0deje.Maccy"]
        #expect(
            HotkeyManager.detectRunningAppConflict(
                for: AppSettings.defaultHotkey(for: .screenshotEdit),
                runningBundleIDs: running
            ) != nil
        )
        #expect(
            HotkeyManager.detectRunningAppConflict(
                for: AppSettings.defaultHotkey(for: .screenshotCopy),
                runningBundleIDs: running
            ) != nil
        )
        #expect(
            HotkeyManager.detectRunningAppConflict(
                for: AppSettings.defaultHotkey(for: .pinFromClipboard),
                runningBundleIDs: running
            ) != nil
        )
        #expect(
            HotkeyManager.detectRunningAppConflict(
                for: AppSettings.defaultHotkey(for: .toggleClipboard),
                runningBundleIDs: running
            ) != nil
        )
        #expect(
            HotkeyManager.detectRunningAppConflict(
                for: AppSettings.defaultHotkey(for: .toggleAllPins),
                runningBundleIDs: running
            ) == nil
        )
    }

    @Test func autoSaveCopyCollisionSuffix() throws {
        let dir = tempDir.appendingPathComponent("exports", isDirectory: true)
        let img = makeSolidImage(width: 120, height: 80, r: 0.5, g: 0.5, b: 0.9)
        let url1 = try #require(storage.saveImageCopyToDirectory(img, dpiScale: 2.0, directory: dir.path))
        let url2 = try #require(storage.saveImageCopyToDirectory(img, dpiScale: 2.0, directory: dir.path))
        #expect(url1.lastPathComponent.hasPrefix("ClipPin_"))
        #expect(url1 != url2)
        #expect(FileManager.default.fileExists(atPath: url1.path))
        #expect(FileManager.default.fileExists(atPath: url2.path))
    }

    @Test func visionServiceRecognizesText() {
        let img = makeTextImage(text: "你好 ClipPin 2026")
        let result = VisionService.analyzeImage(img)
        let upper = result.fullText.uppercased()
        #expect(!result.blocks.isEmpty)
        #expect(upper.contains("你好") || upper.contains("CLIPPIN") || upper.contains("2026"))
    }

    @Test func processMetricsReportsValidPhysFootprint() {
        let footprint = ProcessMetrics.currentPhysFootprintBytes()
        let resident = ProcessMetrics.currentResidentBytes()
        #expect(footprint > 1024 * 1024)
        #expect(footprint < 512 * 1024 * 1024)
        #expect(resident > 1024 * 1024)
        let formatted = ProcessMetrics.formattedMegabytes(footprint)
        #expect(formatted.hasSuffix(" MB"))
    }

    @Test func isolatedPreviewModeBlocksMutationsAndLoadsAbsolutePaths() throws {
        let seeded = try #require(storage.upsertText("persisted-before-preview", contentType: .text))
        storage.isIsolatedPreviewMode = true

        // Mutations must be ignored while isolated preview mode is active.
        #expect(storage.upsertText("should-not-write", contentType: .text) == nil)
        let sampleCG = makeSolidImage(width: 240, height: 140, r: 0.15, g: 0.55, b: 0.85)
        #expect(storage.storeImage(sampleCG, dpiScale: 2.0, triggerAutoOCR: false) == nil)
        storage.setPinned(true, itemID: seeded.id)
        storage.deleteItem(id: seeded.id)
        storage.clearUnpinnedHistory()
        storage.pushClosedPin(ClosedPinRecord(isTextPin: true, textContent: "preview-pin"))

        let items = storage.fetchItems(query: "", limit: 20)
        #expect(items.count == 1)
        #expect(items.first?.id == seeded.id)
        #expect(items.first?.isPinned == false)
        #expect(storage.closedPinsCount() == 0)

        // Absolute temporary image & thumbnail paths must still resolve cleanly for demo preview.
        let extImageURL = tempDir.appendingPathComponent("external_demo.png")
        let extThumbURL = tempDir.appendingPathComponent("external_demo_thumb.jpg")
        let pngData = try #require(ImageCodec.encodePNGData(from: sampleCG, dpiScale: 2.0))
        try pngData.write(to: extImageURL)
        let thumbData = try #require(ImageCodec.encodeJPEGThumbnailData(from: pngData, maxPixelSize: 180))
        try thumbData.write(to: extThumbURL)

        let demoRecord = ClipboardItemRecord(
            id: 999,
            contentType: .image,
            contentHash: "demo-ext",
            imageRelPath: extImageURL.path,
            thumbRelPath: extThumbURL.path,
            imageWidth: 240,
            imageHeight: 140,
            byteSize: pngData.count,
            dpiScale: 2.0
        )
        #expect(storage.loadThumbnail(for: demoRecord) != nil)
        #expect(storage.loadFullImage(for: demoRecord) != nil)
        #expect(storage.loadCGImage(for: demoRecord)?.width == 240)
    }

    @Test func transientPasteboardMarkerCoexistenceAndUnpinnedCount() throws {
        let isolatedPB = NSPasteboard.withUniqueName()
        defer { isolatedPB.releaseGlobally() }

        let service = PasteboardService(
            pasteboard: isolatedPB,
            storage: storage,
            settings: settings
        )

        // 1. Transient internal copy (`recordInHistory == false`) stamps TransientType & AutoGeneratedType
        // and does NOT insert into ClipPinStorage.
        service.copyTextToClipboard("#0A84FF", recordInHistory: false)
        #expect(isolatedPB.string(forType: .string) == "#0A84FF")
        let transientTypes = Set((isolatedPB.types ?? []).map(\.rawValue))
        #expect(transientTypes.contains("org.nspasteboard.TransientType"))
        #expect(transientTypes.contains("org.nspasteboard.AutoGeneratedType"))
        #expect(
            PasteboardService.shouldIgnorePasteboard(
                types: isolatedPB.types ?? [],
                sourceBundleID: "com.jafekin.ClipPin",
                settings: settings
            )
        )
        #expect(storage.unpinnedItemsCount() == 0)

        // 2. Normal copy (`recordInHistory == true`) omits transient markers and records history.
        service.copyTextToClipboard("persistent-entry-1", recordInHistory: true)
        let normalTypes = Set((isolatedPB.types ?? []).map(\.rawValue))
        #expect(!normalTypes.contains("org.nspasteboard.TransientType"))
        #expect(!normalTypes.contains("org.nspasteboard.AutoGeneratedType"))
        #expect(storage.unpinnedItemsCount() == 1)

        let pinnedItem = try #require(storage.upsertText("pinned-entry", contentType: .text))
        storage.setPinned(true, itemID: pinnedItem.id)
        #expect(storage.unpinnedItemsCount() == 1)

        storage.upsertText("persistent-entry-2", contentType: .text)
        #expect(storage.unpinnedItemsCount() == 2)

        storage.clearUnpinnedHistory()
        #expect(storage.unpinnedItemsCount() == 0)
        #expect(storage.fetchItems(query: "", limit: 10).count == 1)
    }

    @Test func targetFocusReadinessPollingAndTerminationGuard() async {
        // Case 1: The target becomes active on the third poll. Allow for other AppKit
        // suites occupying the main queue on CI. Case 3 tests the timeout separately.
        let readyAfterPolls: Bool = await withCheckedContinuation { continuation in
            var polls = 0
            PasteboardService.waitForTargetReadiness(
                pollInterval: 0.010,
                maxWait: 60.0,
                settleDelay: 0.010,
                isTerminated: { false },
                isReady: {
                    polls += 1
                    return polls >= 3
                },
                completion: { shouldFire in
                    continuation.resume(returning: shouldFire && polls >= 3)
                }
            )
        }
        #expect(readyAfterPolls)

        // Case 2: Terminated target app cancels immediately (`false`).
        let cancelledOnTerminate: Bool = await withCheckedContinuation { continuation in
            PasteboardService.waitForTargetReadiness(
                pollInterval: 0.010,
                maxWait: 0.150,
                settleDelay: 0.010,
                isTerminated: { true },
                isReady: { true },
                completion: { shouldFire in
                    continuation.resume(returning: !shouldFire)
                }
            )
        }
        #expect(cancelledOnTerminate)

        // Case 3: Non-terminated target reaching timeout falls back cleanly (`true`).
        let fallbackOnTimeout: Bool = await withCheckedContinuation { continuation in
            PasteboardService.waitForTargetReadiness(
                pollInterval: 0.010,
                maxWait: 0.035,
                settleDelay: 0.010,
                isTerminated: { false },
                isReady: { false },
                completion: { shouldFire in
                    continuation.resume(returning: shouldFire)
                }
            )
        }
        #expect(fallbackOnTimeout)
    }

    @Test func closedPinsSelectiveFetchPromoteAndClearOrphanCleanup() throws {
        // 1. Create an orphan-candidate pin-only image AND a clipboard-referenced image.
        let orphanCG = makeSolidImage(width: 240, height: 150, r: 0.85, g: 0.25, b: 0.35)
        let orphanRelPath = try #require(storage.storeImageFileForPin(cgImage: orphanCG, dpiScale: 2.0))
        let orphanFileURL = tempDir.appendingPathComponent(orphanRelPath)
        #expect(FileManager.default.fileExists(atPath: orphanFileURL.path))

        let sharedCG = makeSolidImage(width: 180, height: 120, r: 0.15, g: 0.70, b: 0.45)
        let sharedClipItem = try #require(storage.storeImage(sharedCG, dpiScale: 2.0, triggerAutoOCR: false))
        let sharedRelPath = try #require(sharedClipItem.imageRelPath)
        let sharedFileURL = tempDir.appendingPathComponent(sharedRelPath)
        #expect(FileManager.default.fileExists(atPath: sharedFileURL.path))

        // 2. Push 3 closed pins in chronological order (oldest -> newest).
        storage.pushClosedPin(
            ClosedPinRecord(
                isTextPin: false,
                imageRelPath: orphanRelPath,
                annotationJSON: Data("{\"items\":[1]}".utf8),
                frameOriginX: 20,
                frameOriginY: 40,
                frameWidth: 120,
                frameHeight: 75,
                zoomScale: 1.0,
                opacity: 1.0,
                closedAt: Date(timeIntervalSince1970: 2_000)
            )
        )
        storage.pushClosedPin(
            ClosedPinRecord(
                isTextPin: true,
                textContent: "second-archived-text-pin",
                frameOriginX: 60,
                frameOriginY: 80,
                frameWidth: 260,
                frameHeight: 110,
                zoomScale: 1.0,
                opacity: 0.9,
                closedAt: Date(timeIntervalSince1970: 2_010)
            )
        )
        storage.pushClosedPin(
            ClosedPinRecord(
                isTextPin: false,
                imageRelPath: sharedRelPath,
                frameOriginX: 100,
                frameOriginY: 120,
                frameWidth: 180,
                frameHeight: 120,
                zoomScale: 1.25,
                opacity: 0.95,
                closedAt: Date(timeIntervalSince1970: 2_020)
            )
        )

        // 3. Verify fetchClosedPins ordering (newest first), limit clamping, and header pixel dimensions.
        #expect(storage.fetchClosedPins(limit: 0).isEmpty)
        let topTwo = storage.fetchClosedPins(limit: 2)
        #expect(topTwo.count == 2)
        #expect(topTwo[0].imageRelPath == sharedRelPath)
        #expect(topTwo[1].textContent == "second-archived-text-pin")

        let allThree = storage.fetchClosedPins(limit: 10)
        #expect(allThree.count == 3)
        let oldestPin = allThree[2]
        let middleTextPin = allThree[1]
        let newestSharedPin = allThree[0]
        #expect(oldestPin.imageRelPath == orphanRelPath)

        let orphanPixelSize = try #require(storage.closedPinImagePixelSize(oldestPin))
        #expect(orphanPixelSize.width == 240)
        #expect(orphanPixelSize.height == 150)
        #expect(storage.closedPinImagePixelSize(middleTextPin) == nil)

        // 4. Promote middle archived pin (`middleTextPin`) to most recent and verify popLastClosedPin pops it!
        #expect(!storage.promoteClosedPinToMostRecent(id: 999_999))
        #expect(storage.promoteClosedPinToMostRecent(id: middleTextPin.id))

        let reordered = storage.fetchClosedPins(limit: 10)
        #expect(reordered.map(\.id) == [middleTextPin.id, newestSharedPin.id, oldestPin.id])

        let selectivelyPopped = try #require(storage.popLastClosedPin())
        #expect(selectivelyPopped.id == middleTextPin.id)
        #expect(selectivelyPopped.textContent == "second-archived-text-pin")
        #expect(storage.closedPinsCount() == 2)

        // 5. Verify isolated preview mode blocks promoteClosedPinToMostRecent & clearClosedPins.
        storage.isIsolatedPreviewMode = true
        #expect(!storage.promoteClosedPinToMostRecent(id: oldestPin.id))
        storage.clearClosedPins()
        #expect(storage.closedPinsCount() == 2)
        storage.isIsolatedPreviewMode = false

        // 6. Verify clearClosedPins empties closed_pins, deletes unreferenced orphan image file,
        //    and preserves image file still referenced by clipboard_items!
        storage.clearClosedPins()
        #expect(storage.closedPinsCount() == 0)
        #expect(storage.fetchClosedPins().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: orphanFileURL.path))
        #expect(FileManager.default.fileExists(atPath: sharedFileURL.path))
    }

    @Test func sqliteWALCheckpointTruncateAndPragmaOptimize() throws {
        let walURL = tempDir.appendingPathComponent("db.sqlite3-wal")
        for idx in 0..<12 {
            _ = try #require(storage.upsertText("wal-checkpoint-payload-\(idx)", contentType: .text))
        }

        let walSizeBefore = ((try? FileManager.default.attributesOfItem(atPath: walURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
        #expect(walSizeBefore > 0, "Expected non-empty WAL frames before truncate checkpoint")

        // Isolated preview mode must leave WAL untouched (strict no-op).
        storage.isIsolatedPreviewMode = true
        storage.checkpointAndOptimize()
        let walSizeIsolated = ((try? FileManager.default.attributesOfItem(atPath: walURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
        #expect(walSizeIsolated == walSizeBefore)

        // Normal mode runs PRAGMA optimize + SQLITE_CHECKPOINT_TRUNCATE, truncating db.sqlite3-wal to 0 bytes
        // while keeping all 12 rows persisted in db.sqlite3.
        storage.isIsolatedPreviewMode = false
        storage.checkpointAndOptimize()

        let walSizeAfter = ((try? FileManager.default.attributesOfItem(atPath: walURL.path))?[.size] as? NSNumber)?.int64Value ?? 0
        #expect(walSizeAfter == 0, "Expected SQLITE_CHECKPOINT_TRUNCATE to reset db.sqlite3-wal to 0 bytes, got \(walSizeAfter)")
        #expect(storage.fetchItems(query: "wal-checkpoint-payload-", limit: 50).count == 12)
    }
}
