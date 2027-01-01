import AppKit
import ClipPinCore

ClipPinStorage.sharedDirectoryURL = ClipPinStorage.userDirectoryURL

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let delegate = AppDelegate()
app.delegate = delegate

withExtendedLifetime(delegate) {
    app.run()
}
