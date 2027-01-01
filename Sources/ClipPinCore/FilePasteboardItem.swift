import AppKit

extension NSPasteboardItem {
    /// Offers a file the way AppKit does for a URL, for items that also hold other types.
    public func setFileURL(_ url: URL) {
        // Not `setPropertyList`, which wraps the address in a form that no app reads as a file.
        setString(url.absoluteString, forType: .fileURL)
    }
}
