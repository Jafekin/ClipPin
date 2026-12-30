import AppKit
import CoreGraphics
import Foundation
import SQLite3
import Testing
@testable import ClipPinCore

final class SourceAppAttributionTests {
    private let tempDir: URL
    private let defaultsSuiteName: String
    private let testDefaults: UserDefaults
    private let settings: AppSettings
    private var storage: ClipPinStorage!

    init() {
        let uuid = UUID().uuidString
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipPinSourceAppTests-\(uuid)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        defaultsSuiteName = "com.clippin.sourceapp.tests.\(uuid)"
        testDefaults = UserDefaults(suiteName: defaultsSuiteName)!
        settings = AppSettings(userDefaults: testDefaults)
        storage = ClipPinStorage(baseDirectoryURL: tempDir, settings: settings)
    }

    deinit {
        storage = nil
        testDefaults.removePersistentDomain(forName: defaultsSuiteName)
        try? FileManager.default.removeItem(at: tempDir)
    }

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
        return ctx.makeImage()!
    }

    // MARK: - FrontmostAppTracker

    @Test func frontmostAppTrackerExcludesSelfAndRetainsLastExternalApp() {
        let clipPinPID: pid_t = 4242
        let clipPinBundleID = "com.jafekin.ClipPin"
        let safari = SourceAppInfo(bundleID: "com.apple.Safari", name: "Safari")
        let xcode = SourceAppInfo(bundleID: "com.apple.dt.Xcode", name: "Xcode")
        let clipPin = SourceAppInfo(bundleID: clipPinBundleID, name: "ClipPin")

        var liveFrontmost: (pid: pid_t, sourceApp: SourceAppInfo)? = (clipPinPID, clipPin)
        let tracker = FrontmostAppTracker(
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID,
            frontmostProvider: { liveFrontmost }
        )

        // When only ClipPin has been active, snapshot must be nil (never ClipPin).
        #expect(tracker.snapshotCurrentExternalApp() == nil)

        // Switching to Safari records Safari.
        liveFrontmost = (1001, safari)
        #expect(tracker.snapshotCurrentExternalApp() == safari)

        // Activating ClipPin (by PID or bundleID) preserves Safari as the last external app.
        liveFrontmost = (clipPinPID, clipPin)
        #expect(tracker.snapshotCurrentExternalApp() == safari)

        liveFrontmost = (9999, clipPin)
        #expect(tracker.snapshotCurrentExternalApp() == safari)

        // Recording another app via workspace notification updates the fallback.
        tracker.recordActivatedApplication(pid: 2002, sourceApp: xcode)
        #expect(tracker.snapshotCurrentExternalApp() == xcode)

        // Recording self via workspace notification is ignored.
        tracker.recordActivatedApplication(pid: clipPinPID, sourceApp: clipPin)
        #expect(tracker.snapshotCurrentExternalApp() == xcode)
    }

    // MARK: - PasteboardService Attribution & Race Safety

    @Test func copyCGImageAttributesRealSourceAppAndNeverClipPin() throws {
        let isolatedPB = NSPasteboard.withUniqueName()
        defer { isolatedPB.releaseGlobally() }

        let clipPinBundleID = "com.jafekin.ClipPin"
        let clipPinApp = SourceAppInfo(bundleID: clipPinBundleID, name: "ClipPin")
        let safari = SourceAppInfo(bundleID: "com.apple.Safari", name: "Safari")
        let chrome = SourceAppInfo(bundleID: "com.google.Chrome", name: "Google Chrome")

        var activeApp: SourceAppInfo? = clipPinApp
        let service = PasteboardService(
            pasteboard: isolatedPB,
            storage: storage,
            settings: settings,
            frontmostAppProvider: { activeApp },
            currentBundleID: clipPinBundleID
        )

        // 1. Screenshot copied while ClipPin overlay is frontmost must record Safari, not ClipPin.
        let img1 = makeSolidImage(width: 120, height: 80, r: 0.2, g: 0.5, b: 0.9)
        service.copyCGImageToClipboard(img1, dpiScale: 2.0, alsoAutoSaveIfEnabled: false, sourceApp: safari)

        // Polling immediately afterward must NOT re-record or overwrite Safari with ClipPin.
        service.pollPasteboardNowForTesting()

        var items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 1)
        #expect(items[0].sourceAppBundleID == safari.bundleID)
        #expect(items[0].sourceAppName == safari.name)
        #expect(items[0].copyCount == 1)

        // 2. Copy with self or nil sourceApp must record nil, never ClipPin.
        let img2 = makeSolidImage(width: 120, height: 80, r: 0.9, g: 0.3, b: 0.2)
        service.copyCGImageToClipboard(img2, dpiScale: 2.0, alsoAutoSaveIfEnabled: false, sourceApp: clipPinApp)
        service.pollPasteboardNowForTesting()

        items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 2)
        let newest = try #require(items.first)
        #expect(newest.sourceAppBundleID == nil)
        #expect(newest.sourceAppName == nil)

        // 3. Subsequent ordinary user copy in Chrome must attribute cleanly to Chrome.
        activeApp = chrome
        isolatedPB.clearContents()
        isolatedPB.setString("ordinary chrome copy", forType: .string)
        service.pollPasteboardNowForTesting()

        items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 3)
        #expect(items[0].textContent == "ordinary chrome copy")
        #expect(items[0].sourceAppBundleID == chrome.bundleID)
        #expect(items[0].sourceAppName == chrome.name)
    }

    @Test func pendingSourceAttributionMatchesExactChangeCountAndConsumesOnce() throws {
        let isolatedPB = NSPasteboard.withUniqueName()
        defer { isolatedPB.releaseGlobally() }

        let clipPinBundleID = "com.jafekin.ClipPin"
        let clipPinApp = SourceAppInfo(bundleID: clipPinBundleID, name: "ClipPin")
        let figma = SourceAppInfo(bundleID: "com.figma.Desktop", name: "Figma")
        let terminal = SourceAppInfo(bundleID: "com.apple.Terminal", name: "Terminal")

        var frontmost: SourceAppInfo? = clipPinApp
        let service = PasteboardService(
            pasteboard: isolatedPB,
            storage: storage,
            settings: settings,
            frontmostAppProvider: { frontmost },
            currentBundleID: clipPinBundleID
        )

        // Write to pasteboard while ClipPin is frontmost and register exact changeCount attribution.
        isolatedPB.clearContents()
        isolatedPB.setString("copied from figma pin", forType: .string)
        service.registerPendingSourceApp(figma, forChangeCount: isolatedPB.changeCount)
        #expect(service.peekPendingSourceAttributionForTesting()?.sourceApp == figma)

        // Poll consumes once and clears immediately.
        service.pollPasteboardNowForTesting()
        #expect(service.peekPendingSourceAttributionForTesting() == nil)

        var items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 1)
        #expect(items[0].sourceAppBundleID == figma.bundleID)
        #expect(items[0].sourceAppName == figma.name)

        // Next user copy in Terminal must NOT inherit Figma.
        frontmost = terminal
        isolatedPB.clearContents()
        isolatedPB.setString("git status", forType: .string)
        service.pollPasteboardNowForTesting()

        items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 2)
        #expect(items[0].textContent == "git status")
        #expect(items[0].sourceAppBundleID == terminal.bundleID)
        #expect(items[0].sourceAppName == terminal.name)
    }

    @Test func pendingSourceAttributionIsDiscardedOnChangeCountMismatch() throws {
        let isolatedPB = NSPasteboard.withUniqueName()
        defer { isolatedPB.releaseGlobally() }

        let figma = SourceAppInfo(bundleID: "com.figma.Desktop", name: "Figma")
        let terminal = SourceAppInfo(bundleID: "com.apple.Terminal", name: "Terminal")

        let service = PasteboardService(
            pasteboard: isolatedPB,
            storage: storage,
            settings: settings,
            frontmostAppProvider: { terminal },
            currentBundleID: "com.jafekin.ClipPin"
        )

        // Register pending for an earlier changeCount, then user copies something else before poll runs.
        isolatedPB.clearContents()
        isolatedPB.setString("first write", forType: .string)
        let staleCount = isolatedPB.changeCount
        service.registerPendingSourceApp(figma, forChangeCount: staleCount)

        isolatedPB.clearContents()
        isolatedPB.setString("newer terminal copy", forType: .string)
        #expect(isolatedPB.changeCount != staleCount)

        service.pollPasteboardNowForTesting()
        #expect(service.peekPendingSourceAttributionForTesting() == nil)

        let items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 1)
        #expect(items[0].textContent == "newer terminal copy")
        #expect(items[0].sourceAppBundleID == terminal.bundleID)
        #expect(items[0].sourceAppName == terminal.name)
    }

    @Test func historyRecopyWithoutRecordingPreservesOriginalSourceAppEvenWhenPasswordFilterOff() throws {
        let isolatedPB = NSPasteboard.withUniqueName()
        defer { isolatedPB.releaseGlobally() }

        settings.filterConcealedPasswords = false
        let clipPinApp = SourceAppInfo(bundleID: "com.jafekin.ClipPin", name: "ClipPin")
        let safari = SourceAppInfo(bundleID: "com.apple.Safari", name: "Safari")

        let service = PasteboardService(
            pasteboard: isolatedPB,
            storage: storage,
            settings: settings,
            frontmostAppProvider: { clipPinApp },
            currentBundleID: "com.jafekin.ClipPin"
        )

        let img = makeSolidImage(width: 100, height: 60, r: 0.1, g: 0.7, b: 0.4)
        let stored = try #require(storage.storeImage(img, dpiScale: 2.0, sourceAppInfo: safari, triggerAutoOCR: false))
        let pngData = try #require(ImageCodec.encodePNGData(from: img, dpiScale: 2.0))

        #expect(service.copyImageDataWithoutRecording(pngData))
        service.pollPasteboardNowForTesting()

        let items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 1)
        #expect(items[0].id == stored.id)
        #expect(items[0].sourceAppBundleID == safari.bundleID)
        #expect(items[0].sourceAppName == safari.name)
        #expect(items[0].copyCount == 1)
    }

    // MARK: - Storage Deduplication & ClosedPin Migration

    @Test func storeImageDeduplicationPreservesSourceOnNilAndUpdatesAtomicallyOnNewSource() throws {
        let img = makeSolidImage(width: 90, height: 90, r: 0.4, g: 0.2, b: 0.8)
        let safari = SourceAppInfo(bundleID: "com.apple.Safari", name: "Safari")
        let unbundledCLI = SourceAppInfo(bundleID: nil, name: "python3")

        let first = try #require(storage.storeImage(img, dpiScale: 2.0, sourceAppInfo: safari, triggerAutoOCR: false))
        #expect(first.sourceApp == safari)

        // Re-storing with nil source preserves Safari.
        let second = try #require(storage.storeImage(img, dpiScale: 2.0, sourceAppInfo: nil, triggerAutoOCR: false))
        #expect(second.id == first.id)
        #expect(second.sourceApp == safari)

        // Re-storing with a new app that has nil bundleID clears old bundleID instead of mixing apps.
        let third = try #require(storage.storeImage(img, dpiScale: 2.0, sourceAppInfo: unbundledCLI, triggerAutoOCR: false))
        #expect(third.id == first.id)
        #expect(third.sourceAppBundleID == nil)
        #expect(third.sourceAppName == "python3")

        // Content lookup recovers stored sourceApp.
        #expect(storage.fetchSourceAppForContent(image: img, dpiScale: 2.0) == unbundledCLI)
    }

    @Test func closedPinsMigrateLegacySchemaAndPreserveSourceApp() throws {
        let legacyDir = tempDir.appendingPathComponent("legacy-db", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        let dbURL = legacyDir.appendingPathComponent("db.sqlite3")

        // Seed a legacy closed_pins table without source_app_bundle_id / source_app_name.
        var db: OpaquePointer?
        #expect(sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
        let createLegacySQL = """
        CREATE TABLE closed_pins (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            is_text_pin INTEGER NOT NULL DEFAULT 0,
            text_content TEXT,
            image_rel_path TEXT,
            annotation_json BLOB,
            frame_origin_x REAL NOT NULL DEFAULT 0,
            frame_origin_y REAL NOT NULL DEFAULT 0,
            frame_width REAL NOT NULL DEFAULT 0,
            frame_height REAL NOT NULL DEFAULT 0,
            zoom_scale REAL NOT NULL DEFAULT 1.0,
            opacity REAL NOT NULL DEFAULT 1.0,
            closed_at REAL NOT NULL
        );
        INSERT INTO closed_pins (is_text_pin, text_content, closed_at) VALUES (1, 'legacy-pin', 1000.0);
        """
        #expect(sqlite3_exec(db, createLegacySQL, nil, nil, nil) == SQLITE_OK)
        sqlite3_close_v2(db)

        // Opening ClipPinStorage must seamlessly migrate columns and preserve legacy rows.
        let migratedStorage = ClipPinStorage(baseDirectoryURL: legacyDir, settings: settings)
        let newPin = ClosedPinRecord(
            isTextPin: true,
            textContent: "attributed-pin",
            closedAt: Date(timeIntervalSince1970: 2000),
            sourceAppBundleID: "com.apple.Notes",
            sourceAppName: "Notes"
        )
        migratedStorage.pushClosedPin(newPin)

        let poppedNew = try #require(migratedStorage.popLastClosedPin())
        #expect(poppedNew.textContent == "attributed-pin")
        #expect(poppedNew.sourceApp == SourceAppInfo(bundleID: "com.apple.Notes", name: "Notes"))

        let poppedLegacy = try #require(migratedStorage.popLastClosedPin())
        #expect(poppedLegacy.textContent == "legacy-pin")
        #expect(poppedLegacy.sourceApp == nil)
    }
}
