import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import ClipPinCore

struct DisplayCaptureSnapshot {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let scaleFactor: CGFloat
    let image: CGImage
}

enum ScreenSnapshotService {
    private static let ignoredSystemOwners: Set<String> = [
        "Window Server",
        "WindowServer",
        "Dock",
        "Wallpaper",
        "WallpaperAgent",
        "WallpaperVideoExtension",
        "loginwindow",
        "talagent",
        "CoreServicesUIAgent",
        "UIKitSystem",
        "TextInputMenuAgent",
        "TextInputSwitcher",
        "IMKLaunchAgent",
        "SCIM",
        "PressAndHold",
        "CursorUIViewService",
        "UniversalControl",
        "AirPlayUIAgent",
        "AutoFillPanelService",
        "AccessibilityVisualsAgent",
        "ScreenCaptureKit",
        "Screenshot",
        "screencapture"
    ]

    private static let backdropOnlySystemOwners: Set<String> = [
        "SystemUIServer",
        "Control Center",
        "控制中心",
        "Notification Center",
        "通知中心",
        "Spotlight",
        "聚焦"
    ]

    struct ValidatedWindowEntry {
        let windowID: CGWindowID
        let ownerPID: pid_t
        let rawOwner: String
        let title: String
        let appKitFrame: CGRect
        let isFullDisplayBackdrop: Bool
    }

    /// Pure filtering predicate for `CGWindowListCopyWindowInfo` dictionaries, rejecting phantom/invisible
    /// helper windows (`kCGWindowAlpha <= 0.01`, `< 36×36pt` micro helper rects, non-layer-0 overlays,
    /// `kCGWindowSharingNone` ghosts, `Window Server` / `Dock` / wallpaper layers, and ClipPin's own `excludingPID`).
    static func validateWindowInfo(
        _ info: [String: Any],
        excludingPID: pid_t,
        screenFrames: [CGRect],
        primaryHeight: CGFloat
    ) -> ValidatedWindowEntry? {
        guard let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue, layer == 0 else {
            return nil
        }
        if let isOnscreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue, !isOnscreen {
            return nil
        }
        let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
        guard alpha > 0.01, alpha > 0.05 else {
            return nil
        }
        if let sharingState = (info[kCGWindowSharingState as String] as? NSNumber)?.intValue, sharingState == 0 {
            return nil
        }
        guard let pidNum = info[kCGWindowOwnerPID as String] as? NSNumber else {
            return nil
        }
        let pid = pid_t(pidNum.int32Value)
        guard pid > 0, pid != excludingPID else {
            return nil
        }
        guard let idNum = info[kCGWindowNumber as String] as? NSNumber else {
            return nil
        }
        guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              let quartzRect = CGRect(dictionaryRepresentation: boundsDict) else {
            return nil
        }
        // Reject `< 36×36pt` micro helper rects (and narrow `< 44×36pt` invisible system utility anchors).
        guard quartzRect.width >= 44, quartzRect.height >= 36 else {
            return nil
        }

        let rawOwner = ((info[kCGWindowOwnerName as String] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = ((info[kCGWindowName as String] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if ignoredSystemOwners.contains(rawOwner) {
            return nil
        }

        let appKitRect = CaptureGeometry.quartzToAppKit(rect: quartzRect, primaryHeight: primaryHeight)

        // Require at least a `36×36pt` visible intersection on an active display (rejects off-screen parked XPC ghosts).
        if !screenFrames.isEmpty {
            let hasVisibleOnScreenRegion = screenFrames.contains { sFrame in
                let inter = appKitRect.intersection(sFrame)
                return !inter.isNull && inter.width >= 36 && inter.height >= 36
            }
            guard hasVisibleOnScreenRegion else {
                return nil
            }
        }

        let isFullDisplayBackdrop = screenFrames.contains { sFrame in
            let inter = appKitRect.intersection(sFrame)
            guard !inter.isNull else { return false }
            let areaRatio = (inter.width * inter.height) / max(1, sFrame.width * sFrame.height)
            return areaRatio >= 0.97
        }

        if backdropOnlySystemOwners.contains(rawOwner) && (title.isEmpty || isFullDisplayBackdrop) {
            return nil
        }
        if (rawOwner == "Finder" || rawOwner == "访达") && title.isEmpty && isFullDisplayBackdrop {
            return nil
        }

        return ValidatedWindowEntry(
            windowID: CGWindowID(idNum.uint32Value),
            ownerPID: pid,
            rawOwner: rawOwner,
            title: title,
            appKitFrame: appKitRect,
            isFullDisplayBackdrop: isFullDisplayBackdrop
        )
    }

    static func checkOrRequestPermission() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        _ = CGRequestScreenCaptureAccess()
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "需要录屏权限"
            alert.informativeText = "请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中勾选 ClipPin，然后重新发起截图。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "好")
            alert.window.level = .floating
            let response = alert.runModal()
            if response == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
        return false
    }

    static func listOnScreenWindows(excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> [WindowSnapshot] {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let primaryHeight = CaptureGeometry.primaryDisplayHeight()
        let screenFrames = NSScreen.screens.map(\.frame)
        var results: [WindowSnapshot] = []
        results.reserveCapacity(rawList.count)

        var appMetaCache: [pid_t: (bundleID: String?, name: String?, icon: NSImage?, policy: NSApplication.ActivationPolicy?)] = [:]
        let currentBundleID = Bundle.main.bundleIdentifier

        for info in rawList {
            guard let validated = validateWindowInfo(
                info,
                excludingPID: excludingPID,
                screenFrames: screenFrames,
                primaryHeight: primaryHeight
            ) else {
                continue
            }
            let pid = validated.ownerPID

            let meta: (bundleID: String?, name: String?, icon: NSImage?, policy: NSApplication.ActivationPolicy?)
            if let cached = appMetaCache[pid] {
                meta = cached
            } else {
                let running = NSRunningApplication(processIdentifier: pid)
                var iconCopy: NSImage?
                if let appIcon = running?.icon {
                    let small = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
                        NSGraphicsContext.current?.imageInterpolation = .high
                        appIcon.draw(
                            in: rect,
                            from: .zero,
                            operation: .sourceOver,
                            fraction: 1.0
                        )
                        return true
                    }
                    iconCopy = small
                }
                let entry = (running?.bundleIdentifier, running?.localizedName, iconCopy, running?.activationPolicy)
                appMetaCache[pid] = entry
                meta = entry
            }

            if SourceAppInfo.isSelfApp(
                bundleID: meta.bundleID,
                pid: pid,
                currentPID: excludingPID,
                currentBundleID: currentBundleID
            ) {
                continue
            }

            if CaptureSourceAppResolver.isIgnoredSystemBundleID(meta.bundleID) {
                continue
            }

            if meta.bundleID == "com.apple.finder" && validated.title.isEmpty && validated.isFullDisplayBackdrop {
                continue
            }

            // Filter out untitled background XPC daemon helper windows (.prohibited) and untitled non-.regular full-screen backdrops.
            if meta.policy == .prohibited && (validated.title.isEmpty || meta.bundleID == nil) {
                continue
            }
            if validated.isFullDisplayBackdrop && validated.title.isEmpty && meta.policy != nil && meta.policy != .regular {
                continue
            }

            let resolvedOwner = (meta.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                $0.isEmpty ? nil : $0
            } ?? validated.rawOwner

            if resolvedOwner.isEmpty && validated.title.isEmpty {
                continue
            }

            results.append(WindowSnapshot(
                windowID: validated.windowID,
                ownerPID: pid,
                ownerBundleID: meta.bundleID,
                ownerName: resolvedOwner,
                title: validated.title,
                appIcon: meta.icon,
                appKitFrame: validated.appKitFrame
            ))
        }
        return results
    }

    static func captureVisibleWindows(excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> [WindowSnapshot] {
        listOnScreenWindows(excludingPID: excludingPID)
    }

    static func captureAllDisplays(
        excludingWindowIDs: Set<CGWindowID> = [],
        completion: @escaping ([DisplayCaptureSnapshot]) -> Void
    ) {
        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            DispatchQueue.main.async { completion([]) }
            return
        }

        Task.detached(priority: .userInitiated) {
            var snapshots: [DisplayCaptureSnapshot] = []
            do {
                let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let excludedSCWindows = shareable.windows.filter { excludingWindowIDs.contains($0.windowID) }

                for screen in screens {
                    let displayID = CaptureGeometry.screenDisplayID(for: screen)
                    guard let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else {
                        continue
                    }
                    let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedSCWindows)
                    let config = SCStreamConfiguration()
                    let scale = max(1.0, screen.backingScaleFactor)
                    config.width = max(1, Int(round(screen.frame.width * scale)))
                    config.height = max(1, Int(round(screen.frame.height * scale)))
                    config.showsCursor = false
                    config.capturesAudio = false
                    config.scalesToFit = false
                    config.pixelFormat = kCVPixelFormatType_32BGRA

                    let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    snapshots.append(DisplayCaptureSnapshot(
                        screen: screen,
                        displayID: displayID,
                        frame: screen.frame,
                        scaleFactor: CGFloat(cgImage.width) / max(1, screen.frame.width),
                        image: cgImage
                    ))
                }
            } catch {
                // Fall back cleanly if ScreenCaptureKit cannot serve on a restricted virtual display.
                snapshots = fallbackCaptureAllDisplays(screens: screens)
            }

            if snapshots.count < screens.count {
                let capturedIDs = Set(snapshots.map(\.displayID))
                let missing = screens.filter { !capturedIDs.contains(CaptureGeometry.screenDisplayID(for: $0)) }
                snapshots.append(contentsOf: fallbackCaptureAllDisplays(screens: missing))
            }

            let finalSnapshots = snapshots
            await MainActor.run {
                completion(finalSnapshots)
            }
        }
    }

    static func captureRegion(
        appKitRect: CGRect,
        screen: NSScreen,
        excludingWindowIDs: Set<CGWindowID>
    ) async -> CGImage? {
        let displayID = CaptureGeometry.screenDisplayID(for: screen)
        let localQuartz = CaptureGeometry.appKitToDisplayLocalQuartz(rect: appKitRect, screenFrame: screen.frame)
        let scale = max(1.0, screen.backingScaleFactor)

        let clampedX = max(0, localQuartz.origin.x)
        let clampedY = max(0, localQuartz.origin.y)
        let clampedW = min(screen.frame.width - clampedX, localQuartz.width)
        let clampedH = min(screen.frame.height - clampedY, localQuartz.height)
        guard clampedW >= 4, clampedH >= 4 else { return nil }
        let sourceRect = CGRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)

        do {
            let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else {
                return nil
            }
            let excludedSCWindows = shareable.windows.filter { excludingWindowIDs.contains($0.windowID) }
            let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedSCWindows)
            let config = SCStreamConfiguration()
            config.sourceRect = sourceRect
            config.width = max(1, Int(round(sourceRect.width * scale)))
            config.height = max(1, Int(round(sourceRect.height * scale)))
            config.showsCursor = false
            config.capturesAudio = false
            config.scalesToFit = false
            config.pixelFormat = kCVPixelFormatType_32BGRA
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            return nil
        }
    }

    /// Reuses a single fetched `SCShareableContent` or caches display filter lookup per long-shot session.
    static func makeDisplayFilter(
        for screen: NSScreen,
        excludingWindowIDs: Set<CGWindowID>
    ) async -> SCContentFilter? {
        let displayID = CaptureGeometry.screenDisplayID(for: screen)
        guard let shareable = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else {
            return nil
        }
        let excludedSCWindows = shareable.windows.filter { excludingWindowIDs.contains($0.windowID) }
        return SCContentFilter(display: scDisplay, excludingWindows: excludedSCWindows)
    }

    static func captureRegion(
        using filter: SCContentFilter,
        appKitRect: CGRect,
        screenFrame: CGRect,
        scaleFactor: CGFloat
    ) async -> CGImage? {
        let localQuartz = CaptureGeometry.appKitToDisplayLocalQuartz(rect: appKitRect, screenFrame: screenFrame)
        let clampedX = max(0, localQuartz.origin.x)
        let clampedY = max(0, localQuartz.origin.y)
        let clampedW = min(screenFrame.width - clampedX, localQuartz.width)
        let clampedH = min(screenFrame.height - clampedY, localQuartz.height)
        guard clampedW >= 4, clampedH >= 4 else { return nil }
        let sourceRect = CGRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH)

        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = max(1, Int(round(sourceRect.width * scaleFactor)))
        config.height = max(1, Int(round(sourceRect.height * scaleFactor)))
        config.showsCursor = false
        config.capturesAudio = false
        config.scalesToFit = false
        config.pixelFormat = kCVPixelFormatType_32BGRA

        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    private static func fallbackCaptureAllDisplays(screens: [NSScreen]) -> [DisplayCaptureSnapshot] {
        var result: [DisplayCaptureSnapshot] = []
        for screen in screens {
            let displayID = CaptureGeometry.screenDisplayID(for: screen)
            guard let img = CGDisplayCreateImage(displayID) else { continue }
            result.append(DisplayCaptureSnapshot(
                screen: screen,
                displayID: displayID,
                frame: screen.frame,
                scaleFactor: CGFloat(img.width) / max(1, screen.frame.width),
                image: img
            ))
        }
        return result
    }
}
