import Foundation

/// The files of a history record, checked right before another app gets them.
///
/// macOS keeps the folders of other apps, such as QQ and WeChat, private. The pasteboard can only
/// pass on access that ClipPin has itself. Without it, the target app cannot open the file and the
/// paste fails without any error.
public struct PastedFiles {
    public enum State: Equatable {
        case readable
        case missing
        /// Blocked by macOS privacy protection, which the user can change in System Settings.
        case blocked
        /// Blocked by the file's own permissions, which no privacy setting changes.
        case unreadable
    }

    public struct File: Equatable {
        public let path: String
        public let state: State
        /// The private folder that holds the file, such as `~/Library/Containers/com.tencent.qq`.
        public let appFolder: String?
    }

    public static let userLibrary = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library", isDirectory: true)

    public let files: [File]

    init(files: [File]) {
        self.files = files
    }

    /// - Parameter text: The paths in a file record, one per line.
    public init(text: String, library: URL = Self.userLibrary) {
        files = text.split(separator: "\n").map { line in
            let path = String(line)
            let appFolder = Self.appFolder(containing: path, library: library.path)
            let state = Self.state(of: path, isPrivate: appFolder != nil)
            if let appFolder, state == .readable { SilentFileAccess.didOpenFile(in: appFolder) }
            return File(path: path, state: state, appFolder: appFolder)
        }
    }

    /// What to put on the pasteboard. Files that no longer exist are left out.
    public func urlsToPaste() -> [URL] {
        files.filter { $0.state != .missing }.map { file in
            let url = URL(fileURLWithPath: file.path)
            // ClipPin's access does not extend to every app it pastes into. A copy outside the
            // private folder is open to all of them.
            guard file.appFolder != nil, file.state == .readable else { return url }
            return Self.temporaryCopy(of: url) ?? url
        }
    }

    /// Whether this is one file that ClipPin can read now without macOS asking the user.
    var isSingleReadableFile: Bool {
        guard files.count == 1, files[0].state == .readable else { return false }
        return files[0].appFolder != nil || SilentFileAccess().allows(files[0].path)
    }

    private static func appFolder(containing path: String, library: String) -> String? {
        for parent in ["Containers", "Group Containers"] {
            let prefix = "\(library)/\(parent)/"
            if path.hasPrefix(prefix), let name = path.dropFirst(prefix.count).split(separator: "/").first {
                return prefix + name
            }
        }
        return ["Messages", "Mail"].map { "\(library)/\($0)" }.first { path.hasPrefix($0 + "/") }
    }

    private static func state(of path: String, isPrivate: Bool) -> State {
        // Opening a file elsewhere, such as on the desktop, could make macOS ask for permission.
        guard isPrivate else {
            return FileManager.default.fileExists(atPath: path) ? .readable : .missing
        }
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        if descriptor >= 0 {
            close(descriptor)
            return .readable
        }
        switch errno {
        case ENOENT, ENOTDIR: return .missing
        case EPERM: return .blocked
        default: return .unreadable
        }
    }

    private static func temporaryCopy(of url: URL) -> URL? {
        temporaryFile(named: url.lastPathComponent) { try FileManager.default.copyItem(at: url, to: $0) }
    }

    /// Writes a file that another app may open, and keeps it for a day at least.
    public static func temporaryFile(named name: String, write: (URL) throws -> Void) -> URL? {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("ClipPin-Pasted", isDirectory: true)
        // Keep recent copies: an app may read a pasted file later, such as when a message is sent.
        let yesterday = Date(timeIntervalSinceNow: -86_400)
        let earlier = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])
        for folder in earlier ?? [] {
            let created = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate
            if let created, created < yesterday {
                try? fileManager.removeItem(at: folder)
            }
        }

        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent(name)
        do {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try write(file)
            return file
        } catch {
            try? fileManager.removeItem(at: folder)
            return nil
        }
    }
}
