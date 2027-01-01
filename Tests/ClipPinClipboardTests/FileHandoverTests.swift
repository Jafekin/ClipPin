import Foundation
import Testing
@testable import ClipPinClipboard
@testable import ClipPinCore

struct FileHandoverTests {
    @Test("Files that are gone are reported without asking for access")
    func missingFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ClipPinTests-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("photo.png")
        try Data("x".utf8).write(to: file)
        let gone = folder.appendingPathComponent("gone.png").path

        #expect(FileHandover(PastedFiles(text: file.path), accessDeclined: false) == .proceed(notice: nil))
        #expect(
            FileHandover(PastedFiles(text: "\(file.path)\n\(gone)"), accessDeclined: false)
                == .proceed(notice: "1 个文件已不存在，已跳过")
        )
        let handover = FileHandover(PastedFiles(text: gone), accessDeclined: false)
        #expect(handover == .allFilesMissing)
        handover.resolve { _ in Issue.record("There is nothing to paste") }
    }

    @Test("A blocked file asks for access until the user declines")
    func blockedFile() {
        let files = PastedFiles(files: [
            .init(path: "/gone", state: .missing, appFolder: nil),
            .init(path: "/Chat/photo.png", state: .blocked, appFolder: "/Chat")
        ])
        #expect(FileHandover(files, accessDeclined: false) == .askForAccess(folder: "/Chat"))

        let declined = FileHandover(files, accessDeclined: true)
        #expect(declined == .proceed(notice: "ClipPin 无法读取这个文件，可能粘贴失败。可在设置中授权"))
        var notices: [String?] = []
        declined.resolve { notices.append($0) }
        #expect(notices.count == 1, "Pasting goes on without asking")
    }

    @Test("A file without read permission does not lead to System Settings")
    func unreadableFile() {
        let files = PastedFiles(files: [.init(path: "/Chat/photo.png", state: .unreadable, appFolder: "/Chat")])
        #expect(FileHandover(files, accessDeclined: false) == .proceed(notice: "没有读取这个文件的权限，可能粘贴失败"))
    }

    @Test("Declining access is remembered")
    func declineIsSaved() throws {
        let suite = "ClipPinFileAccess.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!AppSettings(userDefaults: defaults).fileAccessDeclined)
        AppSettings(userDefaults: defaults).fileAccessDeclined = true
        #expect(AppSettings(userDefaults: defaults).fileAccessDeclined)
    }

    @Test("The explanation says what Full Disk Access allows", arguments: [true, false])
    func explanation(singleFolders: Bool) {
        let text = FileAccessPrompt.explanation(
            folder: "/Users/me/Library/Containers/com.example.chat", singleFolders: singleFolders
        )
        #expect(text.contains("完全磁盘访问"))
        #expect(text.contains("能读取你的所有文件"))
        #expect(text.contains("不授权不影响其他功能"))
        #expect(text.contains("「资源库 → Containers → com.example.chat」") == singleFolders)
    }
}
