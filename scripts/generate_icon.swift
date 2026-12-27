import AppKit

/// Bake the user's last choice into the bundle before signing it.
@main
struct IconGenerator {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else {
            fputs("Usage: generate_icon <output-AppIcon.icns>\n", stderr)
            exit(1)
        }

        let output = URL(fileURLWithPath: CommandLine.arguments[1])
        let settings = UserDefaults(suiteName: "com.jafekin.ClipPin") ?? .standard
        let style = AppIconStyle.preferred(in: settings)
        print("AppIcon.icns (\(style.rawValue))")
        let files = FileManager.default
        let iconset = files.temporaryDirectory.appendingPathComponent("ClipPin-\(UUID().uuidString).iconset")
        try files.createDirectory(at: iconset, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: iconset) }

        for size in [16, 32, 128, 256, 512] {
            for scale in 1...2 {
                let suffix = scale == 2 ? "@2x" : ""
                let filename = "icon_\(size)x\(size)\(suffix).png"
                guard let image = style.render(pixels: size * scale),
                      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: filename])
                }
                try png.write(to: iconset.appendingPathComponent(filename))
            }
        }

        try files.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        process.arguments = ["-c", "icns", iconset.path, "-o", output.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { exit(process.terminationStatus) }
    }
}
