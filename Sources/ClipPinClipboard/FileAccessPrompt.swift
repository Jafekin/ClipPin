import AppKit
import ClipPinCore

/// What to do with a record whose files are about to be pasted or copied.
enum FileHandover: Equatable {
    /// Go ahead, then show the notice, if any.
    case proceed(notice: String?)
    /// ClipPin may not read a file in this folder, and the user has not been asked about it yet.
    case askForAccess(folder: String)
    case allFilesMissing

    init(_ files: PastedFiles, accessDeclined: Bool) {
        let missing = files.files.filter { $0.state == .missing }.count
        if missing > 0, missing == files.files.count {
            self = .allFilesMissing
        } else if let blocked = files.files.first(where: { $0.state == .blocked }) {
            self = accessDeclined
                ? .proceed(notice: "ClipPin 无法读取这个文件，可能粘贴失败。可在设置中授权")
                : .askForAccess(folder: blocked.appFolder ?? blocked.path)
        } else if files.files.contains(where: { $0.state == .unreadable }) {
            self = .proceed(notice: "没有读取这个文件的权限，可能粘贴失败")
        } else {
            self = .proceed(notice: missing > 0 ? "\(missing) 个文件已不存在，已跳过" : nil)
        }
    }

    /// Runs `action` with the notice to show, after asking the user if necessary.
    func resolve(settings: AppSettings = .shared, then action: @escaping (_ notice: String?) -> Void) {
        switch self {
        case .allFilesMissing:
            break
        case .proceed(let notice):
            action(notice)
        case .askForAccess(let folder):
            // Let the key press that started this finish first.
            DispatchQueue.main.async {
                if FileAccessPrompt.userOpensSettings(folder: folder) {
                    FullDiskAccess.openSettings()
                } else {
                    settings.fileAccessDeclined = true
                    action(nil)
                }
            }
        }
    }
}

enum FileAccessPrompt {
    static func userOpensSettings(folder: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "ClipPin 无法读取这个文件"
        alert.informativeText = explanation(folder: folder, singleFolders: FullDiskAccess.canAllowSingleFolders)
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "不授权，继续")
        alert.window.level = .floating
        NSApp.activate(ignoringOtherApps: true)
        var response = NSApplication.ModalResponse.alertSecondButtonReturn
        // Closing the alert must not give the keyboard to a pin.
        PanelFocusReturn.returning(to: nil) {
            response = alert.runModal()
        }
        return response == .alertFirstButtonReturn
    }

    static func explanation(folder: String, singleFolders: Bool) -> String {
        let reason = "文件在其他 App 的目录里，macOS 不允许 ClipPin 读取，粘贴可能失败。"
        let optional = "不授权不影响其他功能。"
        guard singleFolders else {
            return """
            \(reason)

            要允许读取，请在「完全磁盘访问」中打开 ClipPin。列表里没有时，点「+」添加。打开后，ClipPin 能读取你的所有文件。

            \(optional)
            """
        }
        let parent = ((folder as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let name = FileManager.default.displayName(atPath: folder)
        let location = (parent == "Library" ? ["资源库", name] : ["资源库", parent, name]).joined(separator: " → ")
        return """
        \(reason)

        要允许读取，请在「文件与文件夹」中找到 ClipPin，点 ⓘ 添加文件夹「\(location)」。列表里没有 ClipPin 时，先点「+」添加。

        也可以改为打开「完全磁盘访问」，不用逐个添加文件夹，但 ClipPin 能读取你的所有文件。

        \(optional)
        """
    }
}
