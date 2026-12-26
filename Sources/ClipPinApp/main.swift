import AppKit

let app = NSApplication.shared
if CommandLine.arguments.contains("--snapshot-suite") {
    app.setActivationPolicy(.regular)
} else {
    app.setActivationPolicy(.accessory)
}

let delegate = AppDelegate()
app.delegate = delegate

withExtendedLifetime(delegate) {
    app.run()
}
