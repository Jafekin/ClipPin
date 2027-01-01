import AppKit

/// Apps cannot request this permission. They can only send the user to System Settings.
public enum FullDiskAccess {
    /// From macOS 27.3, users can allow single folders instead, under Files & Folders.
    public static var canAllowSingleFolders: Bool {
        if #available(macOS 27.3, *) { return true }
        return false
    }

    /// There is no API to ask for the status. Only apps with this permission can open the
    /// system's privacy database, and trying never prompts the user.
    public static var isGranted: Bool {
        let descriptor = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }

    public static func openSettings() {
        // The link to Full Disk Access stopped working in macOS 27.3.
        let pane = canAllowSingleFolders ? "Privacy_FilesAndFolders" : "Privacy_AllFiles"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
