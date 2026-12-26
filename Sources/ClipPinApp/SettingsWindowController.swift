import AppKit
import SwiftUI

final class SettingsWindowController: NSWindowController {
    let viewModel: SettingsViewModel
    private var activeObserver: NSObjectProtocol?

    init(isDemoPreview: Bool) {
        self.viewModel = SettingsViewModel(isDemoPreview: isDemoPreview)

        let rootView = SettingsView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "ClipPin 设置"
        window.titlebarAppearsTransparent = true
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 680, height: 520))
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)

        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.window?.isVisible == true else { return }
            self.viewModel.refreshPermissions()
            self.viewModel.refreshLaunchAtLoginStatus()
            if self.viewModel.selectedTab == .clipboard {
                self.viewModel.refreshDiskUsage()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    func showWindow(tab: SettingsTab? = nil, origin: NSPoint? = nil) {
        if let tab {
            viewModel.selectedTab = tab
        }
        viewModel.refreshAll()

        guard let window else { return }
        if let origin {
            window.setFrameOrigin(origin)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
