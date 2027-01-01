import AppKit
import Testing
@testable import ClipPinCore

struct FilePasteboardItemTests {
    // In a process of its own, because AppKit can hang when several threads use pasteboards at once.
    @Test("Another app finds the file, whatever its name")
    func otherAppsFindTheFile() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ClipPinTests-\(UUID())")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                for name in ["plain.png", "放映会 海报.png", "#1 50%.png", "a%20b?c&d+e;f.png", "cafe\u{301} 🎬.png"] {
                    let file = folder.appendingPathComponent(name)
                    try Data(name.utf8).write(to: file)
                    let item = NSPasteboardItem()
                    item.setFileURL(file)
                    let pasteboard = NSPasteboard.withUniqueName()
                    defer { pasteboard.releaseGlobally() }
                    pasteboard.clearContents()
                    #expect(pasteboard.writeObjects([item]))

                    let found = pasteboard.readObjects(
                        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
                    ) as? [URL] ?? []
                    #expect(found.count == 1, "\(name)")
                    #expect(try found.map { try Data(contentsOf: $0) } == [Data(name.utf8)], "\(name)")
                }
            }
        }
    }
}
