import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClipPinClipboard
@testable import ClipPinCore

/// Drags rows out of the history panel and reads them the way the app they are dropped on does.
///
/// Each test runs on the main thread of its own process, with a history and a pasteboard of its own.
struct DragOutTests {
    @Test("An image is dragged as one file, which is a copy of the stored picture")
    func image() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                try withTemporaryFolder { folder in
                    // These characters are escaped in the address of a file.
                    ClipPinStorage.sharedDirectoryURL = folder.appendingPathComponent("历史 #1 100%?")
                    let storage = ClipPinStorage.shared
                    let record = try #require(storage.storeImage(
                        try solidImage(width: 60, height: 40), sourceAppInfo: nil, triggerAutoOCR: false
                    ))
                    let stored = storage.baseDirectoryURL.appendingPathComponent(try #require(record.imageRelPath))

                    try drag(record) { pasteboard in
                        let files = existingFiles(on: pasteboard)
                        try #require(files.count == 1)
                        defer { try? FileManager.default.removeItem(at: files[0].deletingLastPathComponent()) }
                        #expect(try Data(contentsOf: files[0]) == Data(contentsOf: stored))
                        #expect(files[0].path != stored.path, "An app could change the history")
                        #expect(pasteboard.data(forType: .png) == (try Data(contentsOf: stored)))
                        let either = pasteboard.readObjects(forClasses: [NSURL.self, NSImage.self])
                        #expect(either?.count == 1, "An app that takes files and images must not get both")
                    }
                }
            }
        }
    }

    @Test("Files are dragged as themselves, once")
    func files() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                try withTemporaryFolder { folder in
                    let png = NSMutableData()
                    let destination = try #require(
                        CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
                    )
                    CGImageDestinationAddImage(destination, try solidImage(width: 60, height: 40), nil)
                    try #require(CGImageDestinationFinalize(destination))
                    let paths = try [
                        "报名表 第 2 版.pdf": Data("Text".utf8), "海报 #1 100%?.png": png as Data
                    ].map { name, data in
                        let file = folder.appendingPathComponent(name)
                        try data.write(to: file)
                        return file.path
                    }
                    // A row is a single item, which can only hold one file.
                    let several = paths.joined(separator: "\n")
                    for (id, text, file) in [(1, paths[0], paths[0]), (2, paths[1], paths[1]), (3, several, paths[0])] {
                        try drag(ClipboardItemRecord(id: Int64(id), contentType: .file, textContent: text)) {
                            #expect(existingFiles(on: $0).map(\.path) == [file])
                        }
                    }
                }
            }
        }
    }
}

@MainActor
private func drag(_ record: ClipboardItemRecord, onto check: (NSPasteboard) throws -> Void) throws {
    _ = NSApplication.shared
    let panel = ClipboardPanelController.shared
    _ = panel.preparePanel(withRecordsOverride: [record], forcePreviewExpanded: false)
    let item = try #require(panel.tableView(NSTableView(), pasteboardWriterForRow: 0))
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    pasteboard.clearContents()
    #expect(pasteboard.writeObjects([item]))
    #expect(pasteboard.pasteboardItems?.count == 1)
    try check(pasteboard)
}

private func existingFiles(on pasteboard: NSPasteboard) -> [URL] {
    let files = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    return (files ?? []).filter { FileManager.default.fileExists(atPath: $0.path) }
}

private func withTemporaryFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipPinTests-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

private func solidImage(width: Int, height: Int) throws -> CGImage {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try #require(context.makeImage())
}
