import AppKit
import Carbon.HIToolbox
import Combine
import Foundation

public final class HotkeyManager: ObservableObject {
    public static let shared = HotkeyManager()
    public static let monitoredConflictBundleIDs: Set<String> = [
        "com.depthpicture.PixPin",
        "org.p0deje.Maccy"
    ]

    private static let hotkeySignature: OSType = 0x434C504E // 'CLPN'

    @Published public private(set) var states: [HotkeyAction: HotkeyRegistrationState] = [:]
    public var onTrigger: ((HotkeyAction) -> Void)?

    public var hasConflicts: Bool {
        states.values.contains { state in
            if case .conflict = state { return true }
            return false
        }
    }

    private let settings: AppSettings
    private var eventHandlerRef: EventHandlerRef?
    private var registeredRefs: [UInt32: EventHotKeyRef] = [:]
    private var actionByHotKeyID: [UInt32: HotkeyAction] = [:]
    private var isMonitoringActiveRegistration = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var pendingConflictRefreshWorkItem: DispatchWorkItem?

    public init(settings: AppSettings = .shared) {
        self.settings = settings
        installWorkspaceConflictObservers()
    }

    deinit {
        pendingConflictRefreshWorkItem?.cancel()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for token in workspaceObservers {
            wsCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
        unregisterAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    public func registerAllFromSettings() {
        installEventHandlerIfNeeded()
        unregisterAll()
        isMonitoringActiveRegistration = true

        let runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        )
        var newStates: [HotkeyAction: HotkeyRegistrationState] = [:]

        for (index, action) in HotkeyAction.allCases.enumerated() {
            let combo = settings.hotkey(for: action)
            if combo.keyCode == UInt32.max {
                newStates[action] = .disabled
                continue
            }

            let hotKeyID = UInt32(index + 1)
            let eventHotKeyID = EventHotKeyID(signature: Self.hotkeySignature, id: hotKeyID)
            var hotKeyRef: EventHotKeyRef?
            let status = RegisterEventHotKey(
                combo.keyCode,
                combo.carbonModifiers,
                eventHotKeyID,
                GetApplicationEventTarget(),
                0,
                &hotKeyRef
            )

            if status != noErr {
                newStates[action] = .conflict(reason: "已被系统或其他应用占用 (OSStatus \(status))")
                continue
            }

            if let hotKeyRef {
                registeredRefs[hotKeyID] = hotKeyRef
                actionByHotKeyID[hotKeyID] = action
            }

            if let knownConflict = Self.detectRunningAppConflict(
                for: combo,
                runningBundleIDs: runningBundleIDs
            ) {
                newStates[action] = .conflict(reason: knownConflict)
            } else {
                newStates[action] = .registered
            }
        }

        if Thread.isMainThread {
            states = newStates
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.states = newStates
            }
        }
    }

    public func unregisterAll() {
        isMonitoringActiveRegistration = false
        for (_, ref) in registeredRefs {
            UnregisterEventHotKey(ref)
        }
        registeredRefs.removeAll()
        actionByHotKeyID.removeAll()
    }

    private func installWorkspaceConflictObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let handler: (Notification) -> Void = { [weak self] note in
            guard let self, self.isMonitoringActiveRegistration else { return }
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if let bid = app?.bundleIdentifier, !Self.monitoredConflictBundleIDs.contains(bid) {
                return
            }
            self.scheduleLiveConflictRefresh()
        }

        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                queue: .main,
                using: handler
            )
        )
        workspaceObservers.append(
            wsCenter.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: .main,
                using: handler
            )
        )
    }

    private func scheduleLiveConflictRefresh() {
        pendingConflictRefreshWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isMonitoringActiveRegistration else { return }
            self.registerAllFromSettings()
        }
        pendingConflictRefreshWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    public static func detectRunningAppConflict(
        for combo: KeyCombo,
        runningBundleIDs: Set<String>
    ) -> String? {
        let ctrlShift = UInt32(controlKey | shiftKey)
        let shiftCmd = UInt32(shiftKey | cmdKey)

        if runningBundleIDs.contains("com.depthpicture.PixPin") {
            let pixPinKeyCodes: Set<UInt32> = [
                UInt32(kVK_ANSI_A),
                UInt32(kVK_ANSI_S),
                UInt32(kVK_ANSI_D)
            ]
            if combo.carbonModifiers == ctrlShift && pixPinKeyCodes.contains(combo.keyCode) {
                return "与正在运行的 PixPin 默认快捷键 \(combo.displayString) 冲突"
            }
        }

        if runningBundleIDs.contains("org.p0deje.Maccy") {
            if combo.carbonModifiers == shiftCmd && combo.keyCode == UInt32(kVK_ANSI_C) {
                return "与正在运行的 Maccy 默认快捷键 \(combo.displayString) 冲突"
            }
        }

        return nil
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData -> OSStatus in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard err == noErr, hotKeyID.signature == HotkeyManager.hotkeySignature else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            manager.handleHotKeyPressed(id: hotKeyID.id)
            return noErr
        }

        var installedRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            userData,
            &installedRef
        )
        if status == noErr {
            eventHandlerRef = installedRef
        }
    }

    private func handleHotKeyPressed(id: UInt32) {
        guard let action = actionByHotKeyID[id] else { return }
        DispatchQueue.main.async { [weak self] in
            self?.onTrigger?(action)
        }
    }
}
