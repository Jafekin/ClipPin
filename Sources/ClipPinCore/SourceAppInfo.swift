import AppKit
import CoreGraphics
import Foundation

/// Immutable, value-typed representation of the application that originated a clipboard item,
/// screenshot, or pin window. Unlike `NSRunningApplication`, it can be persisted in SQLite,
/// carried across long-lived annotation/pin sessions, and constructed deterministically in tests.
public struct SourceAppInfo: Equatable, Hashable, Codable, Sendable {
    public var bundleID: String?
    public var name: String?

    public init(bundleID: String? = nil, name: String? = nil) {
        let trimmedID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bundleID = (trimmedID?.isEmpty == false) ? trimmedID : nil
        self.name = (trimmedName?.isEmpty == false) ? trimmedName : nil
    }

    public init?(runningApplication: NSRunningApplication?) {
        guard let app = runningApplication else { return nil }
        let info = SourceAppInfo(bundleID: app.bundleIdentifier, name: app.localizedName)
        guard !info.isEmpty else { return nil }
        self = info
    }

    public var isEmpty: Bool {
        bundleID == nil && name == nil
    }

    public static func isSelfApp(
        bundleID: String?,
        pid: pid_t? = nil,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        currentBundleID: String? = Bundle.main.bundleIdentifier
    ) -> Bool {
        if let pid, pid == currentPID {
            return true
        }
        if let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleID.isEmpty,
           let currentBundleID = currentBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !currentBundleID.isEmpty,
           bundleID == currentBundleID {
            return true
        }
        return false
    }

    public func isSelfApp(currentBundleID: String? = Bundle.main.bundleIdentifier) -> Bool {
        Self.isSelfApp(bundleID: bundleID, pid: nil, currentBundleID: currentBundleID)
    }

    public func excludingSelf(currentBundleID: String? = Bundle.main.bundleIdentifier) -> SourceAppInfo? {
        guard !isEmpty, !isSelfApp(currentBundleID: currentBundleID) else {
            return nil
        }
        return self
    }
}

/// Lightweight descriptor of a visible ClipPin floating pin window and its original source app,
/// used by screen capture source-app resolution when the user captures a region over a pin.
public struct PinWindowSource: Equatable, Sendable {
    public let windowID: CGWindowID
    public let appKitFrame: CGRect
    public let sourceApp: SourceAppInfo?

    public init(windowID: CGWindowID, appKitFrame: CGRect, sourceApp: SourceAppInfo?) {
        self.windowID = windowID
        self.appKitFrame = appKitFrame
        self.sourceApp = sourceApp
    }
}

/// Tracks the most recently active external (non-ClipPin) application so screenshot triggers
/// invoked while ClipPin is frontmost (e.g. from menu bar, settings, or a pin window) still
/// have a reliable fallback source application.
public final class FrontmostAppTracker {
    public static let shared = FrontmostAppTracker()

    public typealias FrontmostAppProvider = () -> (pid: pid_t, sourceApp: SourceAppInfo)?

    private let lock = NSLock()
    private let currentPID: pid_t
    private let currentBundleID: String?
    private let frontmostProvider: FrontmostAppProvider
    private var lastExternalApp: SourceAppInfo?
    private var workspaceObserver: NSObjectProtocol?

    public init(
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        currentBundleID: String? = Bundle.main.bundleIdentifier,
        frontmostProvider: @escaping FrontmostAppProvider = {
            guard let app = NSWorkspace.shared.frontmostApplication,
                  let info = SourceAppInfo(runningApplication: app) else {
                return nil
            }
            return (app.processIdentifier, info)
        }
    ) {
        self.currentPID = currentPID
        self.currentBundleID = currentBundleID
        self.frontmostProvider = frontmostProvider
    }

    deinit {
        stopObserving()
    }

    public func startObserving() {
        _ = snapshotCurrentExternalApp()
        lock.lock()
        guard workspaceObserver == nil else {
            lock.unlock()
            return
        }
        let observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            self.recordActivatedApplication(
                pid: app.processIdentifier,
                sourceApp: SourceAppInfo(runningApplication: app)
            )
        }
        workspaceObserver = observer
        lock.unlock()
    }

    public func stopObserving() {
        lock.lock()
        let observer = workspaceObserver
        workspaceObserver = nil
        lock.unlock()
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    public func recordActivatedApplication(pid: pid_t, sourceApp: SourceAppInfo?) {
        guard let sourceApp,
              !sourceApp.isEmpty,
              !SourceAppInfo.isSelfApp(
                bundleID: sourceApp.bundleID,
                pid: pid,
                currentPID: currentPID,
                currentBundleID: currentBundleID
              ) else {
            return
        }
        lock.lock()
        lastExternalApp = sourceApp
        lock.unlock()
    }

    public func snapshotCurrentExternalApp() -> SourceAppInfo? {
        if let live = frontmostProvider(),
           !live.sourceApp.isEmpty,
           !SourceAppInfo.isSelfApp(
            bundleID: live.sourceApp.bundleID,
            pid: live.pid,
            currentPID: currentPID,
            currentBundleID: currentBundleID
           ) {
            lock.lock()
            lastExternalApp = live.sourceApp
            lock.unlock()
            return live.sourceApp
        }

        lock.lock()
        let cached = lastExternalApp
        lock.unlock()
        return cached?.excludingSelf(currentBundleID: currentBundleID)
    }

    public func reset() {
        lock.lock()
        lastExternalApp = nil
        lock.unlock()
    }
}
