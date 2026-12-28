import AppKit
import ClipPinCapture
import ClipPinClipboard
import ClipPinPinning
import Combine
import Sparkle

/// Pins (including hidden pins) and in-progress captures live only in memory.
struct UpdateActivity {
    let pinCount: Int
    let capturing: Bool
    let panelOpen: Bool
    let idleSeconds: TimeInterval

    var hasUnfinishedWork: Bool { pinCount > 0 || capturing }
    var canRestartAutomatically: Bool {
        !hasUnfinishedWork && !panelOpen && idleSeconds >= 30
    }
}

@MainActor
final class AppUpdater: NSObject, ObservableObject, SPUUpdaterDelegate, @preconcurrency SPUStandardUserDriverDelegate {
    static let shared = AppUpdater()

    enum Mode: String, CaseIterable {
        case automatic = "自动检查并安装"
        case notify = "仅自动检查"
        case manual = "手动检查"
    }

    @Published private(set) var mode = Mode.automatic
    @Published private(set) var canCheck = false
    @Published private(set) var readyVersion: String?
    @Published private(set) var offeredVersion: String?
    private var controller: SPUStandardUpdaterController?
    private var restartTimer: Timer?
    private var isMenuOpen = false

    var isAvailable: Bool { controller != nil }

    func start() {
        // A bare SwiftPM executable is not an installable application.
        guard controller == nil, Bundle.main.bundleURL.pathExtension == "app",
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }

        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: self
        )
        self.controller = controller
        let updater = controller.updater
        controller.startUpdater()
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .combineLatest(updater.publisher(for: \.automaticallyDownloadsUpdates))
            .map { checks, downloads in checks ? (downloads ? Mode.automatic : .notify) : .manual }
            .removeDuplicates()
            .assign(to: &$mode)
    }

    func setMode(_ mode: Mode) {
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates = mode != .manual
        updater.automaticallyDownloadsUpdates = mode == .automatic
    }

    func setMenuOpen(_ open: Bool) {
        isMenuOpen = open
    }

    var menuTitle: String {
        if let readyVersion { return "已下载 v\(readyVersion)，等待重启" }
        if let offeredVersion { return "查看 v\(offeredVersion) 更新…" }
        return "检查更新…"
    }

    func checkForUpdates() {
        guard canCheck else { return }
        controller?.checkForUpdates(nil)
    }

    // Surface Sparkle's non-activating scheduled reminders in the status menu.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        offeredVersion = update.displayVersionString
    }

    func standardUserDriverWillFinishUpdateSession() {
        offeredVersion = nil
    }

    private var activity: UpdateActivity {
        UpdateActivity(
            pinCount: PinWindowManager.shared.activePinCount,
            capturing: ScreenCaptureCoordinator.shared.hasActiveSession,
            panelOpen: isMenuOpen || ClipboardPanelController.shared.isVisible || NSApp.modalWindow != nil
                || NSApp.windows.contains { $0.isVisible && ($0.canBecomeKey || $0 is NSSavePanel) },
            // kCGAnyInputEventType is a C macro unavailable to Swift.
            idleSeconds: CGEventSource.secondsSinceLastEventType(
                .combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!
            )
        )
    }

    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock install: @escaping () -> Void
    ) -> Bool {
        // Keep Sparkle's install-on-quit behavior. Also restart idle menu-bar apps
        // that may otherwise run for days without quitting.
        waitToInstall(item, automatic: true, install: install)
        return true
    }

    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock install: @escaping () -> Void
    ) -> Bool {
        // Recheck immediately before relaunch, including user-initiated updates.
        guard activity.hasUnfinishedWork else { return false }
        waitToInstall(item, automatic: false, install: install)
        return true
    }

    private func waitToInstall(_ item: SUAppcastItem, automatic: Bool, install: @escaping () -> Void) {
        restartTimer?.invalidate()
        readyVersion = item.displayVersionString
        let timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                let activity = self.activity
                if automatic {
                    guard self.mode == .automatic, activity.canRestartAutomatically else { return }
                } else if activity.hasUnfinishedWork {
                    return
                }
                self.clearPendingInstall()
                install()
            }
        }
        timer.tolerance = 2
        restartTimer = timer
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        clearPendingInstall()
    }

    private func clearPendingInstall() {
        restartTimer?.invalidate()
        restartTimer = nil
        readyVersion = nil
    }
}
