import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClipPinCore

/// Copies files from history to a pasteboard of their own, never to the one the user works with.
///
/// Each test runs on the main thread of its own process, like the app does. AppKit can hang when
/// several threads use pasteboards at once, as tests that run in parallel would.
struct PastedImageTests {
    @Test("An image file is pasted as one item: the file first, then its picture")
    func imageFile() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                let data = try encodedImage(.png, width: 60, height: 40)
                // Chat apps may store a picture without an extension.
                try copyFile("09d42d12", data) { pasteboard, file in
                    #expect(content(of: pasteboard) == [[.fileURL, .png]])
                    #expect(pasteboard.data(forType: .png) == data)
                    let files = pasteboard.readObjects(forClasses: [NSURL.self, NSImage.self]) as? [URL]
                    #expect(files?.map(\.path) == [file])
                    let pictures = pasteboard.readObjects(forClasses: [NSImage.self, NSURL.self]) as? [NSImage]
                    #expect(pictures?.map(\.size) == [NSSize(width: 60, height: 40)])
                }
            }
        }
    }

    @Test("A photo is pasted upright, in full size and with its resolution")
    func rotatedPhoto() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                let photo = try encodedImage(.jpeg, width: 60, height: 40, properties: [
                    kCGImagePropertyOrientation: 6, kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300
                ])
                try copyFile("photo.png", photo) { pasteboard, _ in
                    #expect(content(of: pasteboard) == [[.fileURL, .png]])
                    let changeCount = pasteboard.changeCount
                    let picture = try properties(of: pasteboard.data(forType: .png))
                    #expect(picture[kCGImagePropertyPixelWidth] as? Int == 40)
                    #expect(picture[kCGImagePropertyPixelHeight] as? Int == 60)
                    #expect(picture[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
                    #expect(abs((picture[kCGImagePropertyDPIWidth] as? Double ?? 0) - 300) < 1)
                    #expect(pasteboard.changeCount == changeCount, "History must not see a new copy")
                }
            }
        }
    }

    @Test("A converted picture stays transparent")
    func transparency() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                try copyFile("sticker.tiff", encodedImage(.tiff, width: 60, height: 40)) { pasteboard, _ in
                    let data = pasteboard.data(forType: .png)
                    #expect(try properties(of: data)[kCGImagePropertyHasAlpha] as? Bool == true)
                    let image = try #require(data.flatMap(NSBitmapImageRep.init(data:)))
                    #expect(image.colorAt(x: 5, y: 20)?.alphaComponent == 1)
                    #expect(image.colorAt(x: 55, y: 20)?.alphaComponent == 0)
                }
            }
        }
    }

    @Test("An animation is pasted as a file only, so that no app gets a still picture")
    func animation() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                try copyFile("sticker.gif", encodedImage(.gif, width: 60, height: 40, frames: 3)) { pasteboard, _ in
                    #expect(content(of: pasteboard) == [[.fileURL]])
                    #expect(pasteboard.availableType(from: [.png, .tiff]) == nil)
                }
            }
        }
    }

    @Test("Several files are pasted as files only")
    func severalFiles() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                let image = try encodedImage(.png, width: 60, height: 40)
                try copyFile("first.png", image, and: "second.png") { pasteboard, _ in
                    #expect(content(of: pasteboard) == [[.fileURL], [.fileURL]])
                }
            }
        }
    }

    @Test("A file that is not a readable image is pasted as a file only")
    func otherFile() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                let damaged = try encodedImage(.png, width: 60, height: 40).prefix(40)
                for data in [Data("Only the name says picture".utf8), damaged, Data()] {
                    try copyFile("photo.png", data) { pasteboard, _ in
                        #expect(content(of: pasteboard) == [[.fileURL]])
                    }
                }
            }
        }
    }

    @Test("Pasting an image file again changes neither its type nor its source in history")
    func historyStaysTheSame() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                try withTemporaryFolder { folder in
                    let pasteboard = NSPasteboard.withUniqueName()
                    defer { pasteboard.releaseGlobally() }
                    let storage = ClipPinStorage(baseDirectoryURL: folder.appendingPathComponent("History"))
                    let service = PasteboardService(
                        pasteboard: pasteboard, storage: storage,
                        frontmostAppProvider: { SourceAppInfo(bundleID: "com.example.editor", name: "Editor") }
                    )
                    let file = folder.appendingPathComponent("photo.jpg")
                    try encodedImage(.jpeg, width: 60, height: 40).write(to: file)
                    let chat = SourceAppInfo(bundleID: "com.example.chat", name: "Chat")
                    let record = try #require(storage.upsertText(file.path, contentType: .file, sourceAppInfo: chat))

                    service.copyFilesWithoutRecording(file.path)
                    #expect(pasteboard.data(forType: .png) != nil)
                    service.pollPasteboardNowForTesting()

                    let items = storage.fetchItems()
                    #expect(items.map(\.id) == [record.id])
                    #expect(items.first?.contentType == .file)
                    #expect(items.first?.sourceAppBundleID == "com.example.chat")
                    #expect(items.first?.copyCount == 1)
                }
            }
        }
    }
}

private func withTemporaryFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipPinTests-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

/// Copies a history record of one file, or of two with the same content.
private func copyFile(
    _ name: String, _ data: Data, and other: String? = nil,
    check: (_ pasteboard: NSPasteboard, _ path: String) throws -> Void
) throws {
    try withTemporaryFolder { folder in
        let paths = try [name, other].compactMap { $0 }.map { name in
            let file = folder.appendingPathComponent(name)
            try data.write(to: file)
            return file.path
        }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let storage = ClipPinStorage(baseDirectoryURL: folder.appendingPathComponent("History"))
        let service = PasteboardService(pasteboard: pasteboard, storage: storage)
        #expect(service.copyFilesWithoutRecording(paths.joined(separator: "\n")))
        try check(pasteboard, paths[0])
    }
}

/// The types of each item, without the markers for clipboard managers.
private func content(of pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType]] {
    let markers = [PasteboardService.transientPasteboardType, PasteboardService.autoGeneratedPasteboardType]
    return (pasteboard.pasteboardItems ?? []).map { $0.types.filter { !markers.contains($0) } }
}

private func properties(of data: Data?) throws -> [CFString: Any] {
    let source = try #require(data.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) })
    return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
}

/// The left half is red, the right half is transparent.
private func encodedImage(
    _ type: UTType, width: Int, height: Int, frames: Int = 1, properties: [CFString: Any] = [:]
) throws -> Data {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil))
    for _ in 0..<frames { CGImageDestinationAddImage(destination, image, properties as CFDictionary) }
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}
