import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
import ClipPinCore
@testable import ClipPinCapture

@Suite(.serialized)
struct CaptureSourceAppResolverTests {
    private let clipPinPID: pid_t = 9000
    private let clipPinBundleID = "com.jafekin.ClipPin"
    private let safari = SourceAppInfo(bundleID: "com.apple.Safari", name: "Safari")
    private let xcode = SourceAppInfo(bundleID: "com.apple.dt.Xcode", name: "Xcode")
    private let terminal = SourceAppInfo(bundleID: "com.apple.Terminal", name: "Terminal")
    private let finder = SourceAppInfo(bundleID: "com.apple.finder", name: "Finder")
    private let figma = SourceAppInfo(bundleID: "com.figma.Desktop", name: "Figma")

    private func makeCandidate(
        id: CGWindowID,
        pid: pid_t,
        app: SourceAppInfo,
        frame: CGRect
    ) -> CaptureWindowCandidate {
        CaptureWindowCandidate(
            windowID: id,
            ownerPID: pid,
            ownerBundleID: app.bundleID,
            ownerName: app.name ?? "",
            appKitFrame: frame
        )
    }

    private func makeRawWindowDict(
        id: CGWindowID,
        pid: pid_t,
        owner: String,
        title: String = "Document",
        quartzBounds: CGRect,
        layer: Int = 0,
        alpha: Double = 1.0,
        isOnscreen: Bool = true,
        sharingState: Int = 1
    ) -> [String: Any] {
        [
            kCGWindowNumber as String: NSNumber(value: id),
            kCGWindowOwnerPID as String: NSNumber(value: pid),
            kCGWindowOwnerName as String: owner,
            kCGWindowName as String: title,
            kCGWindowBounds as String: quartzBounds.dictionaryRepresentation,
            kCGWindowLayer as String: NSNumber(value: layer),
            kCGWindowAlpha as String: NSNumber(value: alpha),
            kCGWindowIsOnscreen as String: NSNumber(value: isOnscreen),
            kCGWindowSharingState as String: NSNumber(value: sharingState)
        ]
    }

    // MARK: - Raw CGWindowList Filtering & Multi-Display Coordinate Conversion

    @Test func rawWindowFilteringExcludesSelfSystemLayersAndConvertsMultiDisplayCoordinates() {
        // Primary display: (0, 0, 1440, 900); Secondary display to the left: (-1920, 0, 1920, 1080)
        // Secondary display above primary: (0, 900, 1920, 1080)
        let primaryHeight: CGFloat = 900
        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: -1920, y: 0, width: 1920, height: 1080),
            CGRect(x: 0, y: 900, width: 1920, height: 1080)
        ]

        // Quartz coords for a window at AppKit (-1500, 200, 800, 500):
        // quartz.y = primaryHeight - appKit.y - appKit.height = 900 - 200 - 500 = 200
        let leftMonitorQuartz = CGRect(x: -1500, y: 200, width: 800, height: 500)
        // Quartz coords for a window on upper monitor at AppKit (100, 1100, 700, 400):
        // quartz.y = 900 - 1100 - 400 = -600
        let upperMonitorQuartz = CGRect(x: 100, y: -600, width: 700, height: 400)

        let rawList: [[String: Any]] = [
            // 1. ClipPin own overlay (layer 1000 & own PID) -> excluded
            makeRawWindowDict(id: 1, pid: clipPinPID, owner: "ClipPin", quartzBounds: CGRect(x: 0, y: 0, width: 1440, height: 900), layer: 1000),
            // 2. ClipPin own normal window (layer 0, own PID) -> excluded
            makeRawWindowDict(id: 2, pid: clipPinPID, owner: "ClipPin", quartzBounds: CGRect(x: 100, y: 100, width: 600, height: 400)),
            // 3. Another process with ClipPin bundleID -> excluded
            makeRawWindowDict(id: 3, pid: 9001, owner: "ClipPin", quartzBounds: CGRect(x: 100, y: 100, width: 600, height: 400)),
            // 4. Transparent overlay (alpha 0) -> excluded
            makeRawWindowDict(id: 4, pid: 1001, owner: "Safari", quartzBounds: CGRect(x: 0, y: 0, width: 800, height: 600), alpha: 0.0),
            // 5. System WindowServer / Dock / Wallpaper / Control Center -> excluded
            makeRawWindowDict(id: 5, pid: 100, owner: "Window Server", quartzBounds: CGRect(x: 0, y: 0, width: 1440, height: 900)),
            makeRawWindowDict(id: 6, pid: 101, owner: "Dock", quartzBounds: CGRect(x: 0, y: 820, width: 1440, height: 80)),
            makeRawWindowDict(id: 7, pid: 102, owner: "Control Center", title: "", quartzBounds: CGRect(x: 1200, y: 0, width: 240, height: 60)),
            makeRawWindowDict(id: 8, pid: 103, owner: "SystemOverlay", quartzBounds: CGRect(x: 0, y: 0, width: 400, height: 300), layer: 25),
            // 6. Full-display untitled Finder desktop backdrop -> excluded
            makeRawWindowDict(id: 9, pid: 104, owner: "Finder", title: "", quartzBounds: CGRect(x: 0, y: 0, width: 1440, height: 900)),
            // 7. Prohibited background daemon without bundleID -> excluded
            makeRawWindowDict(id: 10, pid: 105, owner: "BackgroundAgent", title: "Helper", quartzBounds: CGRect(x: 200, y: 200, width: 300, height: 200)),
            // 8. Valid Safari window on LEFT secondary monitor -> INCLUDED
            makeRawWindowDict(id: 11, pid: 201, owner: "Safari", title: "GitHub", quartzBounds: leftMonitorQuartz),
            // 9. Valid Xcode window on UPPER secondary monitor -> INCLUDED
            makeRawWindowDict(id: 12, pid: 202, owner: "Xcode", title: "ClipPin.xcodeproj", quartzBounds: upperMonitorQuartz),
            // 10. Valid titled Finder window on primary monitor -> INCLUDED
            makeRawWindowDict(id: 13, pid: 104, owner: "Finder", title: "Downloads", quartzBounds: CGRect(x: 200, y: 100, width: 600, height: 500))
        ]

        let metaByPID: [pid_t: ResolvedProcessMetadata] = [
            clipPinPID: ResolvedProcessMetadata(bundleID: clipPinBundleID, localizedName: "ClipPin", activationPolicy: .accessory),
            9001: ResolvedProcessMetadata(bundleID: clipPinBundleID, localizedName: "ClipPin", activationPolicy: .accessory),
            1001: ResolvedProcessMetadata(bundleID: "com.apple.Safari", localizedName: "Safari", activationPolicy: .regular),
            100: ResolvedProcessMetadata(bundleID: nil, localizedName: nil, activationPolicy: .prohibited),
            101: ResolvedProcessMetadata(bundleID: "com.apple.dock", localizedName: "Dock", activationPolicy: .prohibited),
            102: ResolvedProcessMetadata(bundleID: "com.apple.controlcenter", localizedName: "Control Center", activationPolicy: .accessory),
            103: ResolvedProcessMetadata(bundleID: "com.apple.systemuiserver", localizedName: "SystemUIServer", activationPolicy: .accessory),
            104: ResolvedProcessMetadata(bundleID: "com.apple.finder", localizedName: "Finder", activationPolicy: .regular),
            105: ResolvedProcessMetadata(bundleID: nil, localizedName: "BackgroundAgent", activationPolicy: .prohibited),
            201: ResolvedProcessMetadata(bundleID: "com.apple.Safari", localizedName: "Safari", activationPolicy: .regular),
            202: ResolvedProcessMetadata(bundleID: "com.apple.dt.Xcode", localizedName: "Xcode", activationPolicy: .regular)
        ]

        let candidates = CaptureSourceAppResolver.buildCandidates(
            fromRawWindowList: rawList,
            excludingPID: clipPinPID,
            excludingBundleID: clipPinBundleID,
            screenFrames: screens,
            primaryHeight: primaryHeight,
            appMetaResolver: { metaByPID[$0] ?? ResolvedProcessMetadata(bundleID: nil, localizedName: nil, activationPolicy: nil) }
        )

        #expect(candidates.map(\.windowID) == [11, 12, 13])
        #expect(candidates[0].appKitFrame == CGRect(x: -1500, y: 200, width: 800, height: 500))
        #expect(candidates[0].sourceApp == safari)
        #expect(candidates[1].appKitFrame == CGRect(x: 100, y: 1100, width: 700, height: 400))
        #expect(candidates[1].sourceApp == xcode)
        // Primary display quartz (200, 100, 600, 500) -> AppKit y = 900 - 100 - 500 = 300
        #expect(candidates[2].appKitFrame == CGRect(x: 200, y: 300, width: 600, height: 500))
        #expect(candidates[2].sourceApp == finder)
    }

    // MARK: - Z-Order Occlusion & Region Hit-Testing

    @Test func regionResolutionRespectsZOrderOcclusionAndDoesNotPickHiddenLargeWindow() {
        // Front: Safari (small) at (200, 200, 400, 300)
        // Back: Xcode (huge) at (0, 0, 1440, 900) completely behind Safari
        let windows = [
            makeCandidate(id: 1, pid: 101, app: safari, frame: CGRect(x: 200, y: 200, width: 400, height: 300)),
            makeCandidate(id: 2, pid: 102, app: xcode, frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        ]

        // Selection fully inside Safari -> Xcode is 100% occluded -> Safari wins!
        let insideFront = CaptureSourceAppResolver.resolve(
            selection: .region(appKitRect: CGRect(x: 240, y: 240, width: 320, height: 220)),
            windows: windows,
            preCaptureApp: terminal,
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID
        )
        #expect(insideFront == safari)

        // Selection mostly over Xcode with only a small 40x40 corner overlapping Safari -> Xcode wins!
        let mostlyBack = CaptureSourceAppResolver.resolve(
            selection: .region(appKitRect: CGRect(x: 560, y: 460, width: 500, height: 400)),
            windows: windows,
            preCaptureApp: terminal,
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID
        )
        #expect(mostlyBack == xcode)

        // Selection overlapping Safari (70%) and Xcode margin (30%) -> Safari wins!
        let mostlyFront = CaptureSourceAppResolver.resolve(
            selection: .region(appKitRect: CGRect(x: 180, y: 180, width: 440, height: 340)),
            windows: windows,
            preCaptureApp: terminal,
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID
        )
        #expect(mostlyFront == safari)
    }

    @Test func regionResolutionAggregatesMultipleWindowsOfSameAppAndBreaksTiesCleanly() {
        // Two side-by-side Safari windows (each 100x200 = 20,000, total 40,000) vs one Terminal window (150x200 = 30,000)
        let windows = [
            makeCandidate(id: 1, pid: 101, app: terminal, frame: CGRect(x: 200, y: 100, width: 150, height: 200)),
            makeCandidate(id: 2, pid: 102, app: safari, frame: CGRect(x: 0, y: 100, width: 100, height: 200)),
            makeCandidate(id: 3, pid: 102, app: safari, frame: CGRect(x: 100, y: 100, width: 100, height: 200))
        ]
        let multiWindowWinner = CaptureSourceAppResolver.resolve(
            selection: .region(appKitRect: CGRect(x: 0, y: 100, width: 350, height: 200)),
            windows: windows,
            preCaptureApp: xcode,
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID
        )
        #expect(multiWindowWinner == safari)

        // Exact 50/50 split where front window is Safari and back window is Terminal
        let splitWindows = [
            makeCandidate(id: 10, pid: 201, app: safari, frame: CGRect(x: 0, y: 0, width: 200, height: 200)),
            makeCandidate(id: 11, pid: 202, app: terminal, frame: CGRect(x: 200, y: 0, width: 200, height: 200))
        ]
        // Center shifted 1pt into Safari -> Safari wins
        let centerLeft = CaptureSourceAppResolver.resolve(
            selection: .region(appKitRect: CGRect(x: 0, y: 0, width: 398, height: 200)),
            windows: splitWindows,
            preCaptureApp: xcode,
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID
        )
        #expect(centerLeft == safari)
    }

    @Test func regionResolutionHandlesBlankDesktopTinyEdgeGrazeAndCenteredSmallWindow() {
        let windows = [
            makeCandidate(id: 1, pid: 101, app: safari, frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        ]

        // 1. Blank desktop -> falls back to preCaptureApp.
        let blankDesktop = CaptureSourceAppResolver.resolve(
            selection: .region(appKitRect: CGRect(x: 500, y: 500, width: 400, height: 300)),
            windows: windows,
            preCaptureApp: terminal,
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID
        )
        #expect(blankDesktop == terminal)

        // 2. Blank desktop with no preCaptureApp (or ClipPin preCaptureApp) -> nil, never ClipPin.
        let blankNoFallback = CaptureSourceAppResolver.resolve(
            selection: .region(appKitRect: CGRect(x: 500, y: 500, width: 400, height: 300)),
            windows: windows,
            preCaptureApp: SourceAppInfo(bundleID: clipPinBundleID, name: "ClipPin"),
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID
        )
        #expect(blankNoFallback == nil)

        // 3. 2px accidental edge graze on Safari during huge desktop capture (<5%, center outside) -> falls back to preCaptureApp.
        let edgeGraze = CaptureSourceAppResolver.resolve(
            selection: .region(appKitRect: CGRect(x: 98, y: 0, width: 500, height: 500)),
            windows: windows,
            preCaptureApp: terminal,
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID
        )
        #expect(edgeGraze == terminal)

        // 4. Small 50x50 window directly centered inside a large 500x500 desktop selection -> center hit picks that window!
        let smallCentered = [
            makeCandidate(id: 2, pid: 102, app: figma, frame: CGRect(x: 725, y: 725, width: 50, height: 50))
        ]
        let centeredResult = CaptureSourceAppResolver.resolve(
            selection: .region(appKitRect: CGRect(x: 500, y: 500, width: 500, height: 500)),
            windows: smallCentered,
            preCaptureApp: terminal,
            currentPID: clipPinPID,
            currentBundleID: clipPinBundleID
        )
        #expect(centeredResult == figma)
    }

    // MARK: - Window, FullScreen, Point, and Floating Pin Window Attribution

    @Test func windowFullScreenPointAndPinWindowAttribution() {
        let windows = [
            makeCandidate(id: 10, pid: 101, app: xcode, frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        ]
        let attributedPin = PinWindowSource(
            windowID: 500,
            appKitFrame: CGRect(x: 200, y: 200, width: 300, height: 200),
            sourceApp: figma
        )
        let unattributedPin = PinWindowSource(
            windowID: 501,
            appKitFrame: CGRect(x: 700, y: 200, width: 300, height: 200),
            sourceApp: nil
        )

        // 1. Direct window capture of Xcode
        #expect(
            CaptureSourceAppResolver.resolve(
                selection: .window(windowID: 10, ownerPID: 101, sourceApp: xcode),
                windows: windows,
                pinWindows: [attributedPin, unattributedPin],
                preCaptureApp: terminal,
                currentPID: clipPinPID,
                currentBundleID: clipPinBundleID
            ) == xcode
        )

        // 2. Window capture of an attributed ClipPin pin window -> adopts Figma!
        #expect(
            CaptureSourceAppResolver.resolve(
                selection: .window(
                    windowID: 500,
                    ownerPID: clipPinPID,
                    sourceApp: SourceAppInfo(bundleID: clipPinBundleID, name: "ClipPin")
                ),
                windows: windows,
                pinWindows: [attributedPin, unattributedPin],
                preCaptureApp: terminal,
                currentPID: clipPinPID,
                currentBundleID: clipPinBundleID
            ) == figma
        )

        // 3. Window capture of an unattributed ClipPin pin window -> excludes ClipPin, falls back to Terminal!
        #expect(
            CaptureSourceAppResolver.resolve(
                selection: .window(
                    windowID: 501,
                    ownerPID: clipPinPID,
                    sourceApp: SourceAppInfo(bundleID: clipPinBundleID, name: "ClipPin")
                ),
                windows: windows,
                pinWindows: [attributedPin, unattributedPin],
                preCaptureApp: terminal,
                currentPID: clipPinPID,
                currentBundleID: clipPinBundleID
            ) == terminal
        )

        // 4. Region capture directly over floating attributed Pin (which floats above Xcode) -> Figma!
        #expect(
            CaptureSourceAppResolver.resolve(
                selection: .region(appKitRect: CGRect(x: 210, y: 210, width: 280, height: 180)),
                windows: windows,
                pinWindows: [attributedPin, unattributedPin],
                preCaptureApp: terminal,
                currentPID: clipPinPID,
                currentBundleID: clipPinBundleID
            ) == figma
        )

        // 5. Region capture 100% over floating unattributed Pin -> occludes Xcode behind it, falls back to Terminal (not Xcode or ClipPin)!
        #expect(
            CaptureSourceAppResolver.resolve(
                selection: .region(appKitRect: CGRect(x: 710, y: 210, width: 280, height: 180)),
                windows: windows,
                pinWindows: [attributedPin, unattributedPin],
                preCaptureApp: terminal,
                currentPID: clipPinPID,
                currentBundleID: clipPinBundleID
            ) == terminal
        )

        // 6. Full-screen capture -> always preCaptureApp!
        #expect(
            CaptureSourceAppResolver.resolve(
                selection: .fullScreen,
                windows: windows,
                pinWindows: [attributedPin],
                preCaptureApp: terminal,
                currentPID: clipPinPID,
                currentBundleID: clipPinBundleID
            ) == terminal
        )

        // 7. Color picker point over floating attributed pin -> Figma; over Xcode -> Xcode.
        #expect(
            CaptureSourceAppResolver.resolve(
                selection: .point(appKitPoint: CGPoint(x: 250, y: 250)),
                windows: windows,
                pinWindows: [attributedPin],
                preCaptureApp: terminal,
                currentPID: clipPinPID,
                currentBundleID: clipPinBundleID
            ) == figma
        )
        #expect(
            CaptureSourceAppResolver.resolve(
                selection: .point(appKitPoint: CGPoint(x: 50, y: 50)),
                windows: windows,
                pinWindows: [attributedPin],
                preCaptureApp: terminal,
                currentPID: clipPinPID,
                currentBundleID: clipPinBundleID
            ) == xcode
        )
    }

    // MARK: - End-to-End Coordinator Integration

    @MainActor
    @Test func coordinatorEndToEndFlowsPreserveRealSourceAppAcrossCopyAnnotateFullScreenPinAndColorPicker() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipPinCoordinatorSourceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suite = "ClipPinCoordinatorSource.\(UUID().uuidString)"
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

        let ctx = try #require(CGContext(
            data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(NSColor.systemBlue.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        let image = try #require(ctx.makeImage())
        let snapshot = DisplayCaptureSnapshot(
            screen: screen,
            displayID: CaptureGeometry.screenDisplayID(for: screen),
            frame: CGRect(x: 0, y: 0, width: 1200, height: 800),
            scaleFactor: 1,
            image: image
        )

        let safariWin = WindowSnapshot(
            windowID: 100,
            ownerPID: 501,
            ownerBundleID: safari.bundleID,
            ownerName: safari.name ?? "Safari",
            title: "Docs",
            appIcon: nil,
            appKitFrame: CGRect(x: 100, y: 100, width: 400, height: 300)
        )
        let xcodeWin = WindowSnapshot(
            windowID: 101,
            ownerPID: 502,
            ownerBundleID: xcode.bundleID,
            ownerName: xcode.name ?? "Xcode",
            title: "Editor",
            appIcon: nil,
            appKitFrame: CGRect(x: 0, y: 0, width: 1200, height: 800)
        )

        let coordinator = ScreenCaptureCoordinator.shared
        let prevPB = coordinator.pasteboardService
        let prevPinCB = coordinator.onRequestCreatePin
        coordinator.pasteboardService = pbService
        defer {
            coordinator.cancelCapture()
            coordinator.pasteboardService = prevPB
            coordinator.onRequestCreatePin = prevPinCB
        }

        func sendMouse(_ type: NSEvent.EventType, _ point: CGPoint, in panel: CaptureOverlayPanel) throws {
            let ev = try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            panel.sendEvent(ev)
        }

        func sendKey(_ code: Int, flags: NSEvent.ModifierFlags = [], in panel: CaptureOverlayPanel) throws {
            let ev = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(code)
            ))
            _ = coordinator.processKeyEventForTesting(ev, settings: settings)
        }

        // Flow 1: Immediate-copy region drag over Safari (which sits in front of full-screen Xcode).
        coordinator.startCaptureForTesting(
            snapshots: [snapshot],
            windows: [safariWin, xcodeWin],
            preCaptureApp: terminal,
            immediateCopy: true
        )
        var panel = try #require(coordinator.activeOverlayPanelForTesting)
        try sendMouse(.leftMouseDown, CGPoint(x: 150, y: 150), in: panel)
        try sendMouse(.leftMouseDragged, CGPoint(x: 420, y: 350), in: panel)
        try sendMouse(.leftMouseUp, CGPoint(x: 420, y: 350), in: panel)
        #expect(!coordinator.isCapturing)

        var items = storage.fetchItems(query: "", limit: 10)
        #expect(items.count == 1)
        #expect(items[0].sourceApp == safari)

        // Flow 2: Edit/annotation mode on snapped Safari window, then press Return to finish & copy.
        coordinator.startCaptureForTesting(
            snapshots: [snapshot],
            windows: [safariWin, xcodeWin],
            preCaptureApp: terminal,
            immediateCopy: false
        )
        panel = try #require(coordinator.activeOverlayPanelForTesting)
        panel.overlayView.seedHover(atLocalPoint: CGPoint(x: 250, y: 250))
        try sendKey(kVK_Space, in: panel) // Space confirms hovered Safari window into annotation mode
        #expect(coordinator.activeAnnotationControllerForTesting != nil)
        try sendKey(kVK_Return, in: panel) // Return copies composite
        #expect(!coordinator.isCapturing)

        items = storage.fetchItems(query: "", limit: 10)
        #expect(items.first?.sourceApp == safari)

        // Flow 3: Cmd+A Full-Screen capture in edit mode -> attributes to preCaptureApp (Terminal)!
        coordinator.startCaptureForTesting(
            snapshots: [snapshot],
            windows: [safariWin, xcodeWin],
            preCaptureApp: terminal,
            immediateCopy: false
        )
        panel = try #require(coordinator.activeOverlayPanelForTesting)
        try sendKey(kVK_ANSI_A, flags: .command, in: panel)
        try sendKey(kVK_Return, in: panel)
        #expect(!coordinator.isCapturing)

        items = storage.fetchItems(query: "", limit: 10)
        #expect(items.first?.sourceApp == terminal)

        // Flow 4: Pin creation from region over Xcode -> CapturedPinPayload carries Xcode!
        var capturedPayload: CapturedPinPayload?
        coordinator.onRequestCreatePin = { payload in
            capturedPayload = payload
        }
        coordinator.startCaptureForTesting(
            snapshots: [snapshot],
            windows: [safariWin, xcodeWin],
            preCaptureApp: terminal,
            immediateCopy: false
        )
        panel = try #require(coordinator.activeOverlayPanelForTesting)
        try sendMouse(.leftMouseDown, CGPoint(x: 650, y: 500), in: panel)
        try sendMouse(.leftMouseDragged, CGPoint(x: 1100, y: 750), in: panel)
        try sendMouse(.leftMouseUp, CGPoint(x: 1100, y: 750), in: panel)
        try sendKey(kVK_ANSI_T, flags: .command, in: panel)
        #expect(!coordinator.isCapturing)
        #expect(capturedPayload?.sourceApp == xcode)

        // Flow 5: Color picker ('C' in hover mode over Safari) -> text item records Safari, not ClipPin!
        coordinator.startCaptureForTesting(
            snapshots: [snapshot],
            windows: [safariWin, xcodeWin],
            preCaptureApp: terminal,
            immediateCopy: false
        )
        panel = try #require(coordinator.activeOverlayPanelForTesting)
        panel.overlayView.seedHover(atLocalPoint: CGPoint(x: 200, y: 200))
        try sendKey(kVK_ANSI_C, in: panel)
        #expect(!coordinator.isCapturing)

        items = storage.fetchItems(query: "", limit: 10)
        #expect(items.first?.contentType == .text)
        #expect(items.first?.sourceApp == safari)

        // Flow 6: Immediate-copy single click on hovered Safari window -> records Safari directly!
        coordinator.startCaptureForTesting(
            snapshots: [snapshot],
            windows: [safariWin, xcodeWin],
            preCaptureApp: terminal,
            immediateCopy: true
        )
        panel = try #require(coordinator.activeOverlayPanelForTesting)
        panel.overlayView.seedHover(atLocalPoint: CGPoint(x: 250, y: 250))
        try sendMouse(.leftMouseDown, CGPoint(x: 250, y: 250), in: panel)
        try sendMouse(.leftMouseUp, CGPoint(x: 250, y: 250), in: panel)
        #expect(!coordinator.isCapturing)

        items = storage.fetchItems(query: "", limit: 10)
        #expect(items.first?.contentType == .image)
        #expect(items.first?.sourceApp == safari)

        // Flow 7: Snapped Safari window moved onto Xcode during annotation, followed by delay + copy ->
        // re-evaluates geometry to Xcode and never expires due to a short TTL!
        coordinator.startCaptureForTesting(
            snapshots: [snapshot],
            windows: [safariWin, xcodeWin],
            preCaptureApp: terminal,
            immediateCopy: false
        )
        panel = try #require(coordinator.activeOverlayPanelForTesting)
        panel.overlayView.seedHover(atLocalPoint: CGPoint(x: 250, y: 250))
        try sendKey(kVK_Space, in: panel)
        #expect(coordinator.activeAnnotationControllerForTesting != nil)
        panel.overlayView.applySelectionRect(CGRect(x: 650, y: 450, width: 420, height: 280), notifyFinished: true)
        try sendKey(kVK_ANSI_C, flags: .command, in: panel)
        #expect(!coordinator.isCapturing)

        items = storage.fetchItems(query: "", limit: 10)
        #expect(items.first?.contentType == .image)
        #expect(items.first?.sourceApp == xcode)
    }
}
