import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

struct DisplayCaptureSnapshot {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let frame: CGRect
    let scaleFactor: CGFloat
    let image: CGImage
}

enum ScreenSnapshotService {
    static func checkOrRequestPermission() -> Bool {
        if CGPreflightScreenCaptureAccess() {
            return true
        }
        _ = CGRequestScreenCaptureAccess()
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "需要录屏权限"
            alert.informativeText = "请在「系统设置 → 隐私与安全性 → 录屏与系统录音」中勾选 ClipPin，然后重新发起截图。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "好")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
        return false
    }

    static func captureVisibleWindows(excludingPID: pid_t = ProcessInfo.processInfo.processIdentifier) -> [WindowSnapshot] {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let primaryHeight = CaptureGeometry.primaryDisplayHeight()
        var results: [WindowSnapshot] = []
        results.reserveCapacity(rawList.count)

        for info in rawList {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0.01 else { continue }
            guard let pidNum = info[kCGWindowOwnerPID as String] as? NSNumber else { continue }
            let pid = pid_t(pidNum.int32Value)
            if pid == excludingPID { continue }
            guard let idNum = info[kCGWindowNumber as String] as? NSNumber else { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let quartzRect = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            guard quartzRect.width >= 10, quartzRect.height >= 10 else { continue }

            let ownerName = (info[kCGWindowOwnerName as String] as? String) ?? ""
            let title = (info[kCGWindowName as String] as? String) ?? ""
            // Skip tiny utility/status overlays owned by WindowServer if any slip onto layer 0.
            if ownerName == "Window Server" && title.isEmpty && quartzRect.width < 40 && quartzRect.height < 40 {
                continue
            }

            let appKitRect = CaptureGeometry.quartzToAppKit(rect: quartzRect, primaryHeight: primaryHeight)
            results.append(WindowSnapshot(
                windowID: CGWindowID(idNum.uint32Value),
                ownerPID: pid,
                ownerName: ownerName,
                title: title,
                appKitFrame: appKitRect
            ))
        }
        return results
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
            DispatchQueue.main.async {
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
