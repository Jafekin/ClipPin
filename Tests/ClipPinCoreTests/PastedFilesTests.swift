import AppKit
import Testing
@testable import ClipPinCore

/// Uses temporary folders laid out like `~/Library`. No other app's files are read.
struct PastedFilesTests {
    @Test("A file macOS blocks is told apart from one that is gone")
    func blockedFile() async {
        // The child process gives up its access to the file, so the kernel refuses to open it just
        // as it does for a file in another app's folder.
        await #expect(processExitsWith: .success) {
            let library = try TemporaryLibrary()
            defer { library.remove() }
            let file = try library.add("Containers/com.example.chat/Data/photo.png")
            let gone = library.url.path + "/Containers/com.example.chat/Data/gone.png"
            try #require(PastedFiles(text: file, library: library.url).files[0].state == .readable)

            try denyReading(file)
            let files = PastedFiles(text: "\(file)\n\(gone)", library: library.url).files
            #expect(files.map(\.state) == [.blocked, .missing])
            #expect(files[0].appFolder == library.url.path + "/Containers/com.example.chat")
        }
    }

    @Test("A file without read permission is not reported as blocked by macOS")
    func unreadableFile() throws {
        let library = try TemporaryLibrary()
        defer { library.remove() }
        let file = try library.add("Group Containers/group.example/photo.png")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        #expect(PastedFiles(text: file, library: library.url).files.map(\.state) == [.unreadable])
    }

    @Test("Only other apps' private folders are opened to check access")
    func ordinaryFileIsNotOpened() throws {
        let library = try TemporaryLibrary()
        defer { library.remove() }
        let file = try library.add("Application Support/Example/notes.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        let files = PastedFiles(text: "\(file)\n\(file).gone", library: library.url)
        #expect(files.files.map(\.state) == [.readable, .missing])
        #expect(files.files[0].appFolder == nil)
        #expect(files.urlsToPaste().map(\.path) == [file])
    }

    @Test("A file from another app's folder is pasted once, as a copy any app can open")
    func privateFileIsPastedAsCopy() throws {
        let library = try TemporaryLibrary()
        defer { library.remove() }
        let photo = try library.add("Containers/com.example.chat/Data/photo.png")
        let document = try library.add("Documents/report.pdf")
        let gone = library.url.path + "/Documents/gone.pdf"

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let storage = ClipPinStorage(baseDirectoryURL: library.url.appendingPathComponent("History"))
        let service = PasteboardService(pasteboard: pasteboard, storage: storage, library: library.url)
        #expect(service.copyFilesWithoutRecording([photo, document, gone].joined(separator: "\n")))

        let urls = try #require(pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL])
        try #require(urls.count == 2)
        defer { try? FileManager.default.removeItem(at: urls[0].deletingLastPathComponent()) }
        #expect(urls[0].path != photo)
        #expect(urls[0].lastPathComponent == "photo.png")
        #expect(try Data(contentsOf: urls[0]) == Data(contentsOf: URL(fileURLWithPath: photo)))
        #expect(PastedFiles(text: urls[0].path).files[0].appFolder == nil)
        #expect(urls[1].path == document)

        // Only a single image file also gets its picture.
        let types = Set((pasteboard.pasteboardItems ?? []).flatMap(\.types))
        #expect(types.isDisjoint(with: [.png, .tiff]))
    }

    @Test("Pasted copies are removed after a day")
    func oldCopiesAreRemoved() throws {
        let library = try TemporaryLibrary()
        defer { library.remove() }
        let files = PastedFiles(text: try library.add("Containers/com.example.chat/photo.png"), library: library.url)
        let recent = try #require(files.urlsToPaste().first).deletingLastPathComponent()
        let old = try #require(files.urlsToPaste().first).deletingLastPathComponent()
        try FileManager.default.setAttributes(
            [.creationDate: Date(timeIntervalSinceNow: -90_000)], ofItemAtPath: old.path
        )
        let latest = try #require(files.urlsToPaste().first).deletingLastPathComponent()
        defer { [recent, latest].forEach { try? FileManager.default.removeItem(at: $0) } }
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: recent.path))
    }
}

private struct TemporaryLibrary {
    let url: URL

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipPinTests-\(UUID())/Library")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The sandbox only understands the real path, without the /var link.
        let path = try #require(realpath(folder.path, nil))
        defer { free(path) }
        url = URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    func add(_ relativePath: String) throws -> String {
        let file = url.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(relativePath.utf8).write(to: file)
        return file.path
    }

    func remove() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

/// Call it only in an exit test: it lasts until the process ends.
private func denyReading(_ path: String) throws {
    typealias SandboxInit = @convention(c) (
        UnsafePointer<CChar>, UInt64, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
    ) -> Int32
    // Swift does not expose sandbox_init.
    let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_init"))
    let sandboxInit = unsafeBitCast(symbol, to: SandboxInit.self)
    let profile = "(version 1)(allow default)(deny file-read-data (literal \"\(path)\"))"
    try #require(sandboxInit(profile, 0, nil) == 0)
}
