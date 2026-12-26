import AppKit
import Combine
import SwiftUI

enum SettingsTab: String, CaseIterable, Hashable {
    case hotkeys
    case clipboard
    case general
    case about

    var localizedTitle: String {
        switch self {
        case .hotkeys:
            return "快捷键"
        case .clipboard:
            return "剪贴板与存储"
        case .general:
            return "截图与通用"
        case .about:
            return "关于"
        }
    }

    var symbolName: String {
        switch self {
        case .hotkeys:
            return "keyboard"
        case .clipboard:
            return "doc.on.clipboard"
        case .general:
            return "camera.viewfinder"
        case .about:
            return "info.circle"
        }
    }

    var toolbarItemIdentifier: NSToolbarItem.Identifier {
        NSToolbarItem.Identifier("com.jafekin.ClipPin.settings.\(rawValue)")
    }

    var preferredContentHeight: CGFloat {
        switch self {
        case .hotkeys:
            return 450
        case .clipboard:
            return 566
        case .general:
            return 442
        case .about:
            return 392
        }
    }

    static func from(toolbarIdentifier: NSToolbarItem.Identifier) -> SettingsTab? {
        allCases.first { $0.toolbarItemIdentifier == toolbarIdentifier }
    }
}

private final class PreferencesWindow: NSWindow {
    weak var viewModel: SettingsViewModel?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // When a shortcut recorder is actively capturing keys, let it handle key equivalents first.
        if viewModel?.recordingAction != nil {
            return super.performKeyEquivalent(with: event)
        }

        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == [.command], let chars = event.charactersIgnoringModifiers {
            switch chars {
            case "1":
                viewModel?.selectedTab = .hotkeys
                return true
            case "2":
                viewModel?.selectedTab = .clipboard
                return true
            case "3":
                viewModel?.selectedTab = .general
                return true
            case "4":
                viewModel?.selectedTab = .about
                return true
            case "w":
                performClose(nil)
                return true
            default:
                break
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class SettingsWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate {
    static let contentWidth: CGFloat = 660

    let viewModel: SettingsViewModel
    private let toolbar = NSToolbar(identifier: NSToolbar.Identifier("ClipPinPreferencesToolbar"))
    private var activeObserver: NSObjectProtocol?
    private var tabCancellable: AnyCancellable?
    private var animateTabHeightChanges = true

    init(isDemoPreview: Bool) {
        let vm = SettingsViewModel(isDemoPreview: isDemoPreview)
        self.viewModel = vm

        let rootView = SettingsView(viewModel: vm)
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = []

        let initialSize = NSSize(
            width: Self.contentWidth,
            height: vm.selectedTab.preferredContentHeight
        )
        let window = PreferencesWindow(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.viewModel = vm
        window.contentViewController = hostingController
        window.title = vm.selectedTab.localizedTitle
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]

        super.init(window: window)

        window.delegate = self
        vm.hostWindow = window

        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.autosavesConfiguration = false
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = vm.selectedTab.toolbarItemIdentifier
        window.toolbar = toolbar

        resizeWindow(for: vm.selectedTab, animated: false)
        window.center()

        tabCancellable = vm.$selectedTab
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] newTab in
                self?.applySelectedTab(newTab)
            }

        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.window?.isVisible == true else { return }
            self.viewModel.refreshPermissions()
            self.viewModel.refreshLaunchAtLoginStatus()
            self.viewModel.refreshRuntimeMetrics()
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

    func showWindow(tab: SettingsTab? = nil, origin: NSPoint? = nil, animated: Bool = false) {
        let previousAnimate = animateTabHeightChanges
        animateTabHeightChanges = animated
        if let tab, viewModel.selectedTab != tab {
            viewModel.selectedTab = tab
        }
        applySelectedTab(viewModel.selectedTab, forceAnimated: animated)
        animateTabHeightChanges = previousAnimate

        viewModel.refreshAll()

        guard let window else { return }
        if let origin {
            window.setFrameOrigin(origin)
        }
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.applicationIconImage = AppBrandIcon.appIcon
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        if window.canBecomeMain {
            window.makeMain()
        }
        window.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.recordingAction = nil
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func closeAndRestoreAccessoryPolicy() {
        viewModel.recordingAction = nil
        window?.orderOut(nil)
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    // MARK: - Tab Selection & Smooth Top-Left Anchored Resize

    private func applySelectedTab(_ tab: SettingsTab, forceAnimated: Bool? = nil) {
        if toolbar.selectedItemIdentifier != tab.toolbarItemIdentifier {
            toolbar.selectedItemIdentifier = tab.toolbarItemIdentifier
        }
        window?.title = tab.localizedTitle
        viewModel.recordingAction = nil
        if tab == .clipboard || tab == .about {
            viewModel.refreshRuntimeMetrics()
        }
        let shouldAnimate = forceAnimated ?? (animateTabHeightChanges && (window?.isVisible == true))
        resizeWindow(for: tab, animated: shouldAnimate)
    }

    private func resizeWindow(for tab: SettingsTab, animated: Bool) {
        guard let window else { return }
        let targetContentRect = NSRect(
            x: 0,
            y: 0,
            width: Self.contentWidth,
            height: tab.preferredContentHeight
        )
        let targetFrameSize = window.frameRect(forContentRect: targetContentRect).size
        var frame = window.frame

        guard abs(frame.width - targetFrameSize.width) > 0.5
            || abs(frame.height - targetFrameSize.height) > 0.5 else {
            return
        }

        // Keep top-left Y anchored on screen just like native macOS Preferences windows.
        let anchoredTopY = frame.maxY
        frame.size = targetFrameSize
        frame.origin.y = round(anchoredTopY - targetFrameSize.height)

        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
            if frame.minY < visible.minY + 8 {
                frame.origin.y = visible.minY + 8
            }
            if frame.maxY > visible.maxY - 4 {
                frame.origin.y = visible.maxY - frame.height - 4
            }
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated && !reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.toolbarItemIdentifier)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = SettingsTab.from(toolbarIdentifier: itemIdentifier) else {
            return nil
        }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.localizedTitle
        item.paletteLabel = tab.localizedTitle
        item.toolTip = tab.localizedTitle
        if let image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.localizedTitle) {
            let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            item.image = image.withSymbolConfiguration(config) ?? image
        }
        item.target = self
        item.action = #selector(handleToolbarItemClicked(_:))
        return item
    }

    @objc private func handleToolbarItemClicked(_ sender: NSToolbarItem) {
        guard let tab = SettingsTab.from(toolbarIdentifier: sender.itemIdentifier) else { return }
        if viewModel.selectedTab != tab {
            viewModel.selectedTab = tab
        }
    }
}
