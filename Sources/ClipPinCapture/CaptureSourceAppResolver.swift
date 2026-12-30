import AppKit
import CoreGraphics
import Foundation
import ClipPinCore

enum CaptureSelectionOrigin: Equatable {
    case window(windowID: CGWindowID, ownerPID: pid_t, sourceApp: SourceAppInfo?)
    case region
    case fullScreen
}

enum CaptureSelectionKind: Equatable {
    case window(windowID: CGWindowID, ownerPID: pid_t, sourceApp: SourceAppInfo?)
    case region(appKitRect: CGRect)
    case fullScreen
    case point(appKitPoint: CGPoint)
}

struct CaptureWindowCandidate: Equatable {
    let windowID: CGWindowID
    let ownerPID: pid_t
    let ownerBundleID: String?
    let ownerName: String
    let appKitFrame: CGRect

    var sourceApp: SourceAppInfo? {
        let info = SourceAppInfo(bundleID: ownerBundleID, name: ownerName)
        return info.isEmpty ? nil : info
    }
}

struct ResolvedProcessMetadata {
    let bundleID: String?
    let localizedName: String?
    let activationPolicy: NSApplication.ActivationPolicy?
}

/// Pure, injectable resolver that determines the real business application captured by a
/// window, region, full-screen, or point (color-picker) screenshot while excluding ClipPin
/// itself and non-business system layers, and accounting for front-to-back Z-order occlusion.
enum CaptureSourceAppResolver {
    static let ignoredSystemBundleIDs: Set<String> = [
        "com.apple.dock",
        "com.apple.WindowManager",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.systemuiserver",
        "com.apple.loginwindow",
        "com.apple.Spotlight",
        "com.apple.screencaptureui",
        "com.apple.wallpaper.agent",
        "com.apple.Wallpaper",
        "com.apple.universalcontrol",
        "com.apple.AirPlayUIAgent",
        "com.apple.TextInputMenuAgent",
        "com.apple.TextInputSwitcher",
        "com.apple.CursorUIViewService",
        "com.apple.AccessibilityVisualsAgent"
    ]

    /// Relative visible-area threshold below which a tiny edge overlap on a mostly blank
    /// desktop selection does not claim ownership (unless the selection center lands inside it).
    static let minimumMeaningfulCoverageRatio: CGFloat = 0.05

    /// Relative area tie tolerance (1%) within which center-point hit and frontmost Z-order break ties.
    static let areaTieToleranceRatio: CGFloat = 0.01

    /// Upper bound on intersecting windows evaluated in a single coordinate-compression sweep.
    private static let maxEvaluatedIntersectingWindows = 64

    static func isIgnoredSystemBundleID(_ bundleID: String?) -> Bool {
        guard let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleID.isEmpty else {
            return false
        }
        return ignoredSystemBundleIDs.contains(bundleID)
    }

    /// Converts raw `CGWindowListCopyWindowInfo` dictionaries (ordered front-to-back in Quartz
    /// coordinates) into filtered, AppKit-coordinate business window candidates.
    static func buildCandidates(
        fromRawWindowList rawList: [[String: Any]],
        excludingPID: pid_t,
        excludingBundleID: String?,
        screenFrames: [CGRect],
        primaryHeight: CGFloat,
        appMetaResolver: (pid_t) -> ResolvedProcessMetadata
    ) -> [CaptureWindowCandidate] {
        var results: [CaptureWindowCandidate] = []
        results.reserveCapacity(rawList.count)
        var metaCache: [pid_t: ResolvedProcessMetadata] = [:]

        for info in rawList {
            guard let validated = ScreenSnapshotService.validateWindowInfo(
                info,
                excludingPID: excludingPID,
                screenFrames: screenFrames,
                primaryHeight: primaryHeight
            ) else {
                continue
            }

            let meta: ResolvedProcessMetadata
            if let cached = metaCache[validated.ownerPID] {
                meta = cached
            } else {
                let resolved = appMetaResolver(validated.ownerPID)
                metaCache[validated.ownerPID] = resolved
                meta = resolved
            }

            if SourceAppInfo.isSelfApp(
                bundleID: meta.bundleID,
                pid: validated.ownerPID,
                currentPID: excludingPID,
                currentBundleID: excludingBundleID
            ) {
                continue
            }

            if isIgnoredSystemBundleID(meta.bundleID) {
                continue
            }

            if meta.bundleID == "com.apple.finder" && validated.title.isEmpty && validated.isFullDisplayBackdrop {
                continue
            }

            // Reject background daemon/XPC helper windows that have no user-facing app identity.
            if meta.activationPolicy == .prohibited && (validated.title.isEmpty || meta.bundleID == nil) {
                continue
            }
            if validated.isFullDisplayBackdrop && validated.title.isEmpty
                && meta.activationPolicy != nil && meta.activationPolicy != .regular {
                continue
            }
            if meta.bundleID == nil && meta.activationPolicy != nil && meta.activationPolicy != .regular {
                continue
            }

            let resolvedOwner = (meta.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines))
                .flatMap { $0.isEmpty ? nil : $0 } ?? validated.rawOwner

            if resolvedOwner.isEmpty && meta.bundleID == nil {
                continue
            }

            results.append(CaptureWindowCandidate(
                windowID: validated.windowID,
                ownerPID: validated.ownerPID,
                ownerBundleID: meta.bundleID,
                ownerName: resolvedOwner,
                appKitFrame: validated.appKitFrame
            ))
        }

        return results
    }

    static func resolve(
        selection: CaptureSelectionKind,
        windows: [CaptureWindowCandidate],
        pinWindows: [PinWindowSource] = [],
        preCaptureApp: SourceAppInfo?,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        currentBundleID: String? = Bundle.main.bundleIdentifier
    ) -> SourceAppInfo? {
        let fallback = preCaptureApp?.excludingSelf(currentBundleID: currentBundleID)

        switch selection {
        case .fullScreen:
            return fallback

        case let .window(windowID, ownerPID, directSourceApp):
            if let matchingPin = pinWindows.first(where: { $0.windowID == windowID }) {
                return matchingPin.sourceApp?.excludingSelf(currentBundleID: currentBundleID) ?? fallback
            }
            if SourceAppInfo.isSelfApp(
                bundleID: directSourceApp?.bundleID,
                pid: ownerPID,
                currentPID: currentPID,
                currentBundleID: currentBundleID
            ) {
                return fallback
            }
            if let direct = directSourceApp?.excludingSelf(currentBundleID: currentBundleID),
               !isIgnoredSystemBundleID(direct.bundleID) {
                return direct
            }
            if let matched = windows.first(where: { $0.windowID == windowID }),
               !SourceAppInfo.isSelfApp(
                bundleID: matched.ownerBundleID,
                pid: matched.ownerPID,
                currentPID: currentPID,
                currentBundleID: currentBundleID
               ),
               !isIgnoredSystemBundleID(matched.ownerBundleID),
               let app = matched.sourceApp?.excludingSelf(currentBundleID: currentBundleID) {
                return app
            }
            return fallback

        case let .point(appKitPoint):
            for pin in pinWindows where pin.appKitFrame.contains(appKitPoint) {
                return pin.sourceApp?.excludingSelf(currentBundleID: currentBundleID) ?? fallback
            }
            for win in windows {
                guard win.appKitFrame.contains(appKitPoint) else { continue }
                guard !SourceAppInfo.isSelfApp(
                    bundleID: win.ownerBundleID,
                    pid: win.ownerPID,
                    currentPID: currentPID,
                    currentBundleID: currentBundleID
                ),
                !isIgnoredSystemBundleID(win.ownerBundleID) else {
                    continue
                }
                if let app = win.sourceApp?.excludingSelf(currentBundleID: currentBundleID) {
                    return app
                }
            }
            return fallback

        case let .region(appKitRect):
            return resolveRegion(
                appKitRect: appKitRect,
                windows: windows,
                pinWindows: pinWindows,
                fallback: fallback,
                currentPID: currentPID,
                currentBundleID: currentBundleID
            )
        }
    }

    // MARK: - Exact Z-Order Visible-Area Region Resolution

    private struct OccluderLayer {
        let frame: CGRect
        let sourceApp: SourceAppInfo?
    }

    private static func resolveRegion(
        appKitRect: CGRect,
        windows: [CaptureWindowCandidate],
        pinWindows: [PinWindowSource],
        fallback: SourceAppInfo?,
        currentPID: pid_t,
        currentBundleID: String?
    ) -> SourceAppInfo? {
        let rect = appKitRect.standardized
        let selectionArea = rect.width * rect.height
        guard rect.width > 0, rect.height > 0, selectionArea > 0 else {
            return fallback
        }

        // Build ordered front-to-back occluders:
        // 1. Visible floating ClipPin pin windows sit above regular layer-0 windows.
        //    Attributed pins contribute to their original source app; unattributed pins
        //    occlude windows behind them without claiming ClipPin.
        // 2. Regular business windows in front-to-back Z-order, strictly excluding self & system layers.
        var layers: [OccluderLayer] = []
        layers.reserveCapacity(pinWindows.count + windows.count)

        for pin in pinWindows {
            let inter = pin.appKitFrame.intersection(rect)
            guard !inter.isNull, inter.width > 0, inter.height > 0 else { continue }
            let pinApp = pin.sourceApp?.excludingSelf(currentBundleID: currentBundleID)
            layers.append(OccluderLayer(frame: inter, sourceApp: pinApp))
            if layers.count >= maxEvaluatedIntersectingWindows { break }
        }

        if layers.count < maxEvaluatedIntersectingWindows {
            for win in windows {
                guard !SourceAppInfo.isSelfApp(
                    bundleID: win.ownerBundleID,
                    pid: win.ownerPID,
                    currentPID: currentPID,
                    currentBundleID: currentBundleID
                ),
                !isIgnoredSystemBundleID(win.ownerBundleID) else {
                    continue
                }
                let inter = win.appKitFrame.intersection(rect)
                guard !inter.isNull, inter.width > 0, inter.height > 0 else { continue }
                guard let app = win.sourceApp?.excludingSelf(currentBundleID: currentBundleID) else {
                    continue
                }
                layers.append(OccluderLayer(frame: inter, sourceApp: app))
                if layers.count >= maxEvaluatedIntersectingWindows { break }
            }
        }

        guard !layers.isEmpty else {
            return fallback
        }

        // Topmost layer covering the exact geometric center of the selection.
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let centerHitApp: SourceAppInfo? = layers.first(where: { $0.frame.contains(center) })?.sourceApp

        // Exact 2D coordinate-compression grid over all intersecting layer boundaries inside `rect`.
        var rawXs: [CGFloat] = [rect.minX, rect.maxX]
        var rawYs: [CGFloat] = [rect.minY, rect.maxY]
        rawXs.reserveCapacity(layers.count * 2 + 2)
        rawYs.reserveCapacity(layers.count * 2 + 2)

        for layer in layers {
            rawXs.append(layer.frame.minX)
            rawXs.append(layer.frame.maxX)
            rawYs.append(layer.frame.minY)
            rawYs.append(layer.frame.maxY)
        }

        let xs = deduplicatedSorted(rawXs)
        let ys = deduplicatedSorted(rawYs)

        var visibleAreaByApp: [SourceAppInfo: CGFloat] = [:]
        var topZIndexByApp: [SourceAppInfo: Int] = [:]

        if xs.count >= 2 && ys.count >= 2 {
            for ix in 0..<(xs.count - 1) {
                let x0 = xs[ix]
                let x1 = xs[ix + 1]
                let dx = x1 - x0
                guard dx > 1e-6 else { continue }
                let midX = (x0 + x1) * 0.5

                for iy in 0..<(ys.count - 1) {
                    let y0 = ys[iy]
                    let y1 = ys[iy + 1]
                    let dy = y1 - y0
                    guard dy > 1e-6 else { continue }
                    let midY = (y0 + y1) * 0.5
                    let cellMid = CGPoint(x: midX, y: midY)

                    // First layer in Z-order containing cellMid occludes all layers behind it.
                    for (zIdx, layer) in layers.enumerated() where layer.frame.contains(cellMid) {
                        if let app = layer.sourceApp {
                            visibleAreaByApp[app, default: 0] += dx * dy
                            if let existingZ = topZIndexByApp[app] {
                                if zIdx < existingZ { topZIndexByApp[app] = zIdx }
                            } else {
                                topZIndexByApp[app] = zIdx
                            }
                        }
                        break
                    }
                }
            }
        }

        guard let maxArea = visibleAreaByApp.values.max(), maxArea > 0 else {
            return fallback
        }

        let tieFloor = maxArea * (1.0 - areaTieToleranceRatio)
        let topContenders = visibleAreaByApp.filter { $0.value >= tieFloor }

        let winner: (app: SourceAppInfo, area: CGFloat)? = topContenders
            .sorted { lhs, rhs in
                let lhsIsCenter = (lhs.key == centerHitApp)
                let rhsIsCenter = (rhs.key == centerHitApp)
                if lhsIsCenter != rhsIsCenter {
                    return lhsIsCenter
                }
                let lhsZ = topZIndexByApp[lhs.key] ?? Int.max
                let rhsZ = topZIndexByApp[rhs.key] ?? Int.max
                if lhsZ != rhsZ {
                    return lhsZ < rhsZ
                }
                return lhs.value > rhs.value
            }
            .first
            .map { (app: $0.key, area: $0.value) }

        guard let winner else {
            return fallback
        }

        let meaningfulThreshold = selectionArea * minimumMeaningfulCoverageRatio
        if winner.area >= meaningfulThreshold {
            return winner.app
        }
        if let centerHitApp {
            return centerHitApp
        }
        return fallback
    }

    private static func deduplicatedSorted(_ values: [CGFloat], epsilon: CGFloat = 1e-4) -> [CGFloat] {
        guard !values.isEmpty else { return [] }
        let sorted = values.sorted()
        var unique: [CGFloat] = []
        unique.reserveCapacity(sorted.count)
        for v in sorted {
            if let last = unique.last, abs(v - last) <= epsilon {
                continue
            }
            unique.append(v)
        }
        return unique
    }
}
