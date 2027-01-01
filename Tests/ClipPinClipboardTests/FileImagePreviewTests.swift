import AppKit
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClipPinClipboard
@testable import ClipPinCore

/// Fills the real history panel with made-up records, without showing it on screen.
@MainActor
@Suite(.serialized)
struct FileImagePreviewTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipPinTests-\(UUID())")

    init() throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func add(_ name: String, _ data: Data) throws -> String {
        let file = folder.appendingPathComponent(name)
        try data.write(to: file)
        return file.path
    }

    @Test("The row of an image file shows its picture, name, dimensions and size")
    func imageFile() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // The names say nothing about the content, as with files from chat apps.
        let list = try HistoryList(files: [
            try add("09d42d12", try encodedImage(.png, width: 640, height: 480)),
            try add("photo.txt", try encodedImage(.jpeg, width: 640, height: 480, orientation: 6))
        ])
        try await list.waitUntil { list.picture(inRow: 0) != nil && list.picture(inRow: 1) != nil }
        #expect(list.picture(inRow: 0)?.size == NSSize(width: 640, height: 480))
        #expect(list.picture(inRow: 1)?.size == NSSize(width: 480, height: 640))
        #expect(list.height(ofRow: 0) == ClipboardRowCellView.imageMaxHeight + 12)
        #expect(list.texts(inRow: 0).contains("09d42d12"))
        #expect(list.texts(inRow: 0).filter { $0.hasPrefix("640 × 480 · ") }.count == 1)
    }

    @Test("Files without a picture keep their row, and nothing is asked")
    func otherFiles() async {
        await #expect(processExitsWith: .success) {
            try await checkOtherFiles()
        }
    }

    @Test("A file that macOS blocks keeps its row, and nothing is asked")
    func blockedFile() async {
        await #expect(processExitsWith: .success) {
            try await checkBlockedFile()
        }
    }

    @Test("Looking at the history never reads a file that macOS might ask about")
    func protectedFile() async {
        await #expect(processExitsWith: .success) {
            try await checkProtectedFile()
        }
    }

    @Test("The preview of a large picture is small")
    func largeImage() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let list = try HistoryList(files: [try add("large.png", try encodedImage(.png, width: 6000, height: 4000))])
        try await list.waitUntil { list.picture(inRow: 0) != nil && list.picturesInPane.contains { $0.width > 138 } }
        let row = try #require(list.picture(inRow: 0)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(row.width == 138 && row.height == 92)
        let pane = try #require(list.picturesInPane.max { $0.width < $1.width })
        #expect(pane.width <= 960 && pane.height <= 296)
    }

    @Test("Only the previews needed last are loaded")
    func fastScrolling() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = try encodedImage(.png, width: 2000, height: 2000)
        let files = try (0..<60).map { try add("\($0).png", data) }
        let previews = FileImagePreviews(fitting: NSSize(width: 144, height: 46))
        var loaded: [String] = []
        previews.onLoad = { loaded.append($0) }
        for file in files { previews.load([file]) }
        try await waitUntil { previews.preview(at: files[59]) != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(loaded.count < 30, "Rows that were scrolled past are skipped")
    }

    @Test("A file that could not be read gets another chance")
    func retry() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let locked = try add("locked.png", try encodedImage(.png, width: 64, height: 48))
        let other = try add("other.png", try encodedImage(.png, width: 64, height: 48))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        let previews = FileImagePreviews(fitting: NSSize(width: 144, height: 46))
        previews.load([locked, other])
        try await waitUntil { previews.preview(at: other) != nil }
        #expect(previews.preview(at: locked) == nil)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: locked)
        previews.retryFailed()
        previews.load([locked, other])
        try await waitUntil { previews.preview(at: locked) != nil }

        previews.clear()
        #expect(previews.preview(at: locked) == nil, "Nothing stays in memory once the panel is closed")
    }

    @Test("While memory is short, the pictures on screen stay and are read only once")
    func shortMemory() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let onScreen = try ["a.png", "b.png"].map { try add($0, try encodedImage(.png, width: 64, height: 48)) }
        let previews = FileImagePreviews(fitting: NSSize(width: 144, height: 46), cache: ForgetfulCache())
        var loaded: [String] = []
        // The panel builds the row again, which asks for everything on screen.
        previews.onLoad = { [unowned previews] in
            loaded.append($0)
            previews.load(onScreen)
        }
        previews.load(onScreen)
        try await waitUntil { Set(loaded) == Set(onScreen) }
        for file in onScreen { #expect(previews.preview(at: file)?.image != nil) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(loaded.sorted() == onScreen)
    }

    @Test("Pictures that are no longer needed are let go")
    func releasedPictures() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try ["a.png", "b.png"].map { try add($0, try encodedImage(.png, width: 64, height: 48)) }
        let previews = FileImagePreviews(fitting: NSSize(width: 144, height: 46), cache: ForgetfulCache())
        for file in files {
            weak var image: NSImage?
            previews.load([file])
            try await waitUntil { previews.preview(at: file) != nil }
            autoreleasepool { image = previews.preview(at: file)?.image }
            #expect(image != nil)
            if file == files[0] { previews.load([files[1]]) } else { previews.clear() }
            try await waitUntil { image == nil }
        }
    }

    @Test("A picture that was scrolled past while it was read is not kept and starts nothing")
    func scrolledPast() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let large = try add("large.png", try encodedImage(.png, width: 6000, height: 4000))
        let onScreen = try add("small.png", try encodedImage(.png, width: 64, height: 48))
        let previews = FileImagePreviews(fitting: NSSize(width: 144, height: 46), cache: ForgetfulCache())
        var loaded: [String] = []
        var isLargeKept = false
        previews.onLoad = { [unowned previews] in
            loaded.append($0)
            if previews.preview(at: large)?.image != nil { isLargeKept = true }
            previews.load([onScreen])
        }
        var lastTry = Date.distantPast
        try await waitUntil {
            // Reading that has not begun yet is skipped instead, so try again.
            if !loaded.contains(large), lastTry.timeIntervalSinceNow < -0.5 {
                previews.load([large])
                Thread.sleep(forTimeInterval: 0.005)
                previews.load([onScreen])
                lastTry = Date()
            }
            return loaded.contains(large) && previews.preview(at: onScreen)?.image != nil
        }
        #expect(!isLargeKept)
        let before = loaded
        try await Task.sleep(for: .milliseconds(200))
        #expect(loaded == before)
    }
}

/// Keeps nothing, as the system's cache does while memory is short.
private final class ForgetfulCache: NSCache<NSString, NSImage> {
    override func setObject(_ image: NSImage, forKey key: NSString, cost: Int) {}
}

@MainActor
private func checkOtherFiles() async throws {
    _ = NSApplication.shared
    stopWhenDialogOpens()
    try await withRealTemporaryFolder { folder in
        func add(_ name: String, _ data: Data) throws -> String {
            let file = folder.appendingPathComponent(name)
            try data.write(to: file)
            return file.path
        }
        let pipe = folder.appendingPathComponent("pipe.png").path
        try #require(mkfifo(pipe, 0o600) == 0)
        let locked = try add("locked.png", try encodedImage(.png, width: 64, height: 48))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        let image = try add("image.png", try encodedImage(.png, width: 64, height: 48))
        let files = [
            folder.appendingPathComponent("gone.png").path,
            locked,
            try add("text.png", Data("Only the name says picture".utf8)),
            try add("damaged.png", try encodedImage(.png, width: 64, height: 48).prefix(40)),
            pipe,
            folder.path,
            "\(image)\n\(locked)",
            image
        ]
        let list = try HistoryList(files: files)
        // Requests are served in order, so the others are done when the last one is.
        try await list.waitUntil { list.picture(inRow: files.count - 1) != nil }
        for row in 0..<(files.count - 1) {
            #expect(list.picture(inRow: row) == nil, "\(files[row])")
            #expect(list.height(ofRow: row) == ClipboardRowCellView.textRowHeight, "\(files[row])")
        }
        try await checkNothingIsShown()
    }
}

@MainActor
private func checkBlockedFile() async throws {
    _ = NSApplication.shared
    stopWhenDialogOpens()
    try await withRealTemporaryFolder { folder in
        let blocked = folder.appendingPathComponent("blocked.png")
        let image = folder.appendingPathComponent("image.png")
        for file in [blocked, image] { try encodedImage(.png, width: 64, height: 48).write(to: file) }
        // The kernel refuses to open the file, as it does in another app's folder.
        try denyReading(blocked)
        try #require(open(blocked.path, O_RDONLY) == -1 && errno == EPERM)

        let list = try HistoryList(files: [blocked.path, image.path])
        try await list.waitUntil { list.picture(inRow: 1) != nil }
        #expect(list.picture(inRow: 0) == nil)
        #expect(list.height(ofRow: 0) == ClipboardRowCellView.textRowHeight)
        #expect(list.texts(inRow: 0).contains("blocked.png"))
        try await checkNothingIsShown()
    }
}

@MainActor
private func checkProtectedFile() async throws {
    _ = NSApplication.shared
    try await withRealTemporaryFolder { home in
        let file = home.appendingPathComponent("Desktop/photo.png")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encodedImage(.png, width: 64, height: 48).write(to: file)
        // Reading its content or extended attributes ends this process.
        try denyReading(file, otherwise: "(with send-signal SIGKILL)")

        let record = ClipboardItemRecord(contentType: .file, textContent: file.path)
        let access = SilentFileAccess(home: home, hasFullDiskAccess: false)
        guard case .file(let summary) = ClipboardContentClassifier.classify(record, access: access) else {
            Issue.record("Not recognized as a file")
            return
        }
        #expect(summary.primaryEntry.exists)
        #expect(summary.primaryEntry.byteSize ?? 0 > 0)
        #expect(summary.previewImagePath == nil)
        #expect(ClipboardFormatting.fileIcon(for: summary.primaryEntry).size.width == 16)
    }
}

/// Ends the process when a dialog opens, which would otherwise wait for an answer forever.
@MainActor
private func stopWhenDialogOpens() {
    let timer = Timer(timeInterval: 0.01, repeats: true) { _ in
        MainActor.assumeIsolated {
            if NSApp.modalWindow != nil { fatalError("Looking at the history opened a dialog") }
        }
    }
    // The common modes include the one a dialog runs in.
    RunLoop.main.add(timer, forMode: .common)
}

/// Call it only in an exit test: in the process they share, other tests show windows of their own.
@MainActor
private func checkNothingIsShown() async throws {
    // A preview that fails could open something a moment later.
    try await Task.sleep(for: .milliseconds(200))
    #expect(NSApp.windows.filter(\.isVisible).isEmpty)
}

/// The sandbox only understands the real path, without the /var link.
@MainActor
private func withRealTemporaryFolder(_ body: (URL) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipPinTests-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = try #require(realpath(folder.path, nil))
    defer { free(path) }
    try await body(URL(fileURLWithPath: String(cString: path), isDirectory: true))
}

/// Call it only in an exit test: it lasts until the process ends.
private func denyReading(_ file: URL, otherwise action: String = "") throws {
    typealias SandboxInit = @convention(c) (
        UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    ) -> Int32
    // Swift does not expose sandbox_init.
    let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_init"))
    let rule = "(deny file-read-data file-read-xattr (literal \"\(file.path)\") \(action))"
    let sandboxInit = unsafeBitCast(symbol, to: SandboxInit.self)
    try #require(sandboxInit("(version 1)(allow default)\(rule)", 0, nil) == 0)
}

/// The list in the history panel, filled with one file record per entry.
@MainActor
private struct HistoryList {
    /// The panel is shared and remembers records by their ID while it is open.
    private static var lastID: Int64 = 0

    private let content: NSView
    private let table: NSTableView

    init(files: [String]) throws {
        let records = files.map { text in
            Self.lastID += 1
            return ClipboardItemRecord(id: Self.lastID, contentType: .file, textContent: text, contentHash: text)
        }
        let panel = try #require(ClipboardPanelController.shared.preparePanel(
            withRecordsOverride: records, forcePreviewExpanded: true
        ))
        content = try #require(panel.contentView)
        table = try #require(descendants(of: content, as: NSTableView.self).first)
        content.layoutSubtreeIfNeeded()
        #expect(!panel.isVisible)
    }

    private func cell(_ row: Int) -> NSView? {
        table.view(atColumn: 0, row: row, makeIfNecessary: true)
    }

    /// Nil if the row only has icons.
    func picture(inRow row: Int) -> NSImage? {
        cell(row).flatMap { descendants(of: $0, as: NSImageView.self) }?
            .filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap(\.image).first { $0.size.width > 32 }
    }

    func texts(inRow row: Int) -> [String] {
        cell(row).map { descendants(of: $0, as: NSTextField.self) }?
            .filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue) ?? []
    }

    func height(ofRow row: Int) -> CGFloat {
        table.rect(ofRow: row).height - table.intercellSpacing.height
    }

    var picturesInPane: [CGImage] {
        descendants(of: content, as: ClipboardFittedImagePreviewView.self).compactMap {
            $0.image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
    }

    func waitUntil(_ condition: () -> Bool) async throws {
        try await ClipPinClipboardTests.waitUntil(condition)
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    // Only stops a test that never ends. Other suites can keep the main thread busy for seconds.
    let deadline = Date(timeIntervalSinceNow: 60)
    while !condition() {
        try #require(Date() < deadline, "Timed out")
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor
private func descendants<View: NSView>(of view: NSView, as type: View.Type) -> [View] {
    view.subviews.flatMap { ($0 as? View).map { [$0] } ?? [] + descendants(of: $0, as: type) }
}

private func encodedImage(_ type: UTType, width: Int, height: Int, orientation: Int = 1) throws -> Data {
    let context = try #require(CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
}
