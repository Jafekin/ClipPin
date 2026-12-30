import AppKit
import CoreGraphics
import Foundation
import Testing
import ClipPinCore
@testable import ClipPinAnnotation
@testable import ClipPinPinning

@MainActor
@Suite(.serialized)
struct PinSourceAppTests {
    private func makeSolidImage(width: Int, height: Int, r: CGFloat, g: CGFloat, b: CGFloat) throws -> CGImage {
        let ctx = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: r, green: g, blue: b, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(ctx.makeImage())
    }

    @Test("Copying an image pin back to clipboard preserves its original sourceApp and never overwrites with ClipPin")
    func imagePinCopyPreservesOriginalSourceApp() throws {
        _ = NSApplication.shared
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipPinPinSourceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suite = "ClipPinPinSource.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(userDefaults: defaults)
        let storage = ClipPinStorage(baseDirectoryURL: tempDir, settings: settings)

        let isolatedPB = NSPasteboard.withUniqueName()
        defer { isolatedPB.releaseGlobally() }
        let pbService = PasteboardService(
            pasteboard: isolatedPB,
            storage: storage,
            settings: settings,
            frontmostAppProvider: { SourceAppInfo(bundleID: "com.jafekin.ClipPin", name: "ClipPin") },
            currentBundleID: "com.jafekin.ClipPin"
        )

        let safari = SourceAppInfo(bundleID: "com.apple.Safari", name: "Safari")
        let img = try makeSolidImage(width: 240, height: 160, r: 0.25, g: 0.55, b: 0.85)
        let pin = PinPanelController(
            payload: .image(baseImage: img, dpiScale: 2.0, document: AnnotationDocument(), storedImageRelPath: nil),
            initialFrame: CGRect(x: 100, y: 100, width: 240, height: 160),
            initialZoom: 1.0,
            initialOpacity: 1.0,
            sourceApp: safari,
            pasteboardService: pbService,
            onClose: { _, _ in },
            onStateChanged: {},
            onToggleAllVisibility: {}
        )
        defer { pin.hideTemporarily() }

        pin.copyPrimaryContentForTesting()

        let items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 1)
        #expect(items[0].sourceApp == safari)

        // Secondary annotation commit+copy (Cmd+C) on the pin also preserves Safari!
        pin.toggleAnnotationMode()
        #expect(pin.isAnnotating)
        let cmdCEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
            windowNumber: pin.panel.windowNumber, context: nil, characters: "c",
            charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8
        ))
        _ = pin.panel.performKeyEquivalent(with: cmdCEvent)
        #expect(!pin.isAnnotating)

        let afterAnnotate = storage.fetchItems(query: "", limit: 10)
        #expect(!afterAnnotate.isEmpty)
        #expect(afterAnnotate.allSatisfy { $0.sourceApp == safari })
        #expect(afterAnnotate.reduce(0) { $0 + $1.copyCount } == 2)

        // Closing the pin records its source app in ClosedPinRecord for later restoration.
        let closed = pin.buildClosedPinRecord()
        #expect(closed.sourceApp == safari)
        storage.pushClosedPin(closed)

        let popped = try #require(storage.popLastClosedPin())
        #expect(popped.sourceApp == safari)
    }

    @Test("Pin created without a sourceApp records nil rather than ClipPin when copied")
    func unattributedPinNeverRecordsClipPin() throws {
        _ = NSApplication.shared
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipPinPinUnattributedTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suite = "ClipPinPinUnattributed.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(userDefaults: defaults)
        let storage = ClipPinStorage(baseDirectoryURL: tempDir, settings: settings)

        let isolatedPB = NSPasteboard.withUniqueName()
        defer { isolatedPB.releaseGlobally() }
        let pbService = PasteboardService(
            pasteboard: isolatedPB,
            storage: storage,
            settings: settings,
            frontmostAppProvider: { SourceAppInfo(bundleID: "com.jafekin.ClipPin", name: "ClipPin") },
            currentBundleID: "com.jafekin.ClipPin"
        )

        let img = try makeSolidImage(width: 180, height: 120, r: 0.8, g: 0.4, b: 0.2)
        let pin = PinPanelController(
            payload: .image(baseImage: img, dpiScale: 2.0, document: AnnotationDocument(), storedImageRelPath: nil),
            initialFrame: CGRect(x: 100, y: 100, width: 180, height: 120),
            initialZoom: 1.0,
            initialOpacity: 1.0,
            sourceApp: nil,
            pasteboardService: pbService,
            onClose: { _, _ in },
            onStateChanged: {},
            onToggleAllVisibility: {}
        )
        defer { pin.hideTemporarily() }

        pin.copyPrimaryContentForTesting()

        let items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 1)
        #expect(items[0].sourceAppBundleID == nil)
        #expect(items[0].sourceAppName == nil)
    }
}
