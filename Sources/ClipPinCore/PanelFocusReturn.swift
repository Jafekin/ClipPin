import AppKit

/// When a key panel closes, AppKit makes another visible panel of this app key, even though a
/// different app is frontmost. A pin would then receive the user's typing and the ⌘V that
/// history paste sends to the frontmost app. Main thread only.
public enum PanelFocusReturn {
    private static var isClosing = false
    private static weak var allowedWindow: NSWindow?

    /// Long-lived panels such as pins check this in `canBecomeKey`.
    public static func allowsKey(_ window: NSWindow) -> Bool {
        !isClosing || window === allowedWindow
    }

    /// Whether the user is typing into this window.
    public static func isEditingText(in window: NSWindow?) -> Bool {
        (window?.firstResponder as? NSTextView)?.isEditable == true
    }

    /// Runs `close` while only `window` may take over the keyboard. With nil, it goes back to the
    /// frontmost app.
    public static func returning(to window: NSWindow?, _ close: () -> Void) {
        let previous = (isClosing, allowedWindow)
        isClosing = true
        allowedWindow = window
        defer { (isClosing, allowedWindow) = previous }
        close()
    }
}
