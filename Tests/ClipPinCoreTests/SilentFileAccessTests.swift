import Foundation
import Testing
@testable import ClipPinCore

/// Uses a temporary folder in place of the user's home.
struct SilentFileAccessTests {
    private let home: URL

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipPinTests-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = try #require(realpath(folder.path, nil))
        defer { free(path) }
        home = URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    private func add(_ relativePath: String) throws -> String {
        let file = home.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
        return file.path
    }

    @Test("Without Full Disk Access, files that macOS might ask about are left alone")
    func protectedPlaces() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let access = SilentFileAccess(home: home, hasFullDiskAccess: false)
        let allowed = SilentFileAccess(home: home, hasFullDiskAccess: true)
        for path in [
            "Desktop/a.png", "Documents/Work/a.png", "Downloads/a.png",
            "Library/Containers/com.example.chat/a.png", "Library/Group Containers/group.example/a.png",
            "Library/Application Support/Example/a.png", "Pictures/Photos Library.photoslibrary/originals/a.png"
        ] {
            let file = try add(path)
            #expect(!access.allows(file), "\(path)")
            #expect(allowed.allows(file), "\(path)")
        }
        #expect(try access.allows(add("Pictures/a.png")))
        #expect(try access.allows(add("Projects/Desktop/a.png")))
    }

    @Test("A link does not hide where a file is")
    func link() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let link = home.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: try add("Desktop/a.png"))
        #expect(!SilentFileAccess(home: home, hasFullDiskAccess: false).allows(link.path))
    }

    @Test("Files in the cloud are never read, as that could download them")
    func cloud() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let access = SilentFileAccess(home: home, hasFullDiskAccess: true)
        #expect(try !access.allows(add("Library/Mobile Documents/com~apple~CloudDocs/a.png")))
        #expect(try !access.allows(add("Library/CloudStorage/Example/a.png")))
    }

    @Test(
        "After a paste from a folder the user allowed, other files in it can be read",
        .enabled(if: FullDiskAccess.canAllowSingleFolders)
    )
    func allowedFolder() throws {
        defer { try? FileManager.default.removeItem(at: home) }
        let access = SilentFileAccess(home: home, hasFullDiskAccess: false)
        let pasted = try add("Library/Containers/com.example.chat/pasted.png")
        let other = try add("Library/Containers/com.example.chat/Data/other.png")
        #expect(!access.allows(other))
        let library = home.appendingPathComponent("Library", isDirectory: true)
        #expect(PastedFiles(text: pasted, library: library).files.map(\.state) == [.readable])
        #expect(access.allows(other))
        #expect(try !access.allows(add("Library/Containers/com.example.notes/a.png")))
    }
}
