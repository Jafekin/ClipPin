import AppKit
import ClipPinCore

/// A capture activates ClipPin. This remembers where the user was, so that they can keep typing
/// there afterwards without clicking first.
struct FocusBeforeCapture {
    /// Nil if ClipPin itself was in front.
    private let app: NSRunningApplication?
    /// The ClipPin window that gets the keyboard back. A pin only does while its text is being edited.
    private(set) weak var window: NSWindow?

    init() {
        let front = NSWorkspace.shared.frontmostApplication
        app = front == .current ? nil : front
        let key = NSApp.keyWindow
        window = app == nil || PanelFocusReturn.isEditingText(in: key) ? key : nil
    }

    /// Call once the capture's windows are closed.
    func returnToApp() {
        // If ClipPin is no longer active, the user has already moved on to another app.
        guard let app, !app.isTerminated, NSApp.isActive, window?.isKeyWindow != true else { return }
        app.activate()
    }
}
