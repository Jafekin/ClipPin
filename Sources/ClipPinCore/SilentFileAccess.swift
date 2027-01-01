import Foundation
import os

/// Which files ClipPin may read while the user only looks at the history.
///
/// Reading some places makes macOS ask the user for permission: Desktop, Documents and Downloads,
/// the folders of other apps, and external or network volumes. Looking at the history must never
/// cause that, and no API tells beforehand whether macOS would ask. Without Full Disk Access, files
/// in those places are therefore left alone.
public struct SilentFileAccess {
    /// Folders of other apps in which ClipPin could open a file the user pasted. From macOS 27.3,
    /// users can allow single folders, which no API reports either. Not saved, as access can end.
    private static let openedFolders = OSAllocatedUnfairLock(initialState: Set<String>())

    private let home: String
    private let hasFullDiskAccess: Bool

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        hasFullDiskAccess: Bool = FullDiskAccess.isGranted
    ) {
        self.home = home.path
        self.hasFullDiskAccess = hasFullDiskAccess
    }

    static func didOpenFile(in appFolder: String) {
        // Earlier systems allow access until the app quits and may ask again for another file.
        guard FullDiskAccess.canAllowSingleFolders else { return }
        openedFolders.withLock { _ = $0.insert(appFolder) }
    }

    public func allows(_ path: String) -> Bool {
        // A link may lead to a protected place.
        guard let realPath = realpath(path, nil) else { return false }
        defer { free(realPath) }
        let path = String(cString: realPath)

        // A network volume can stop responding.
        var volume = statfs()
        guard statfs(path, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { return false }

        let isInHome = path.lowercased().hasPrefix(home.lowercased() + "/")
        let inHome = isInHome ? path.dropFirst(home.count + 1).lowercased() + "/" : ""
        // Cloud storage has its own permission, and reading a file can download it.
        if ["library/mobile documents/", "library/cloudstorage/"].contains(where: inHome.hasPrefix) {
            return false
        }
        if hasFullDiskAccess || Self.openedFolders.withLock({ $0.contains { path.hasPrefix($0 + "/") } }) {
            return true
        }
        let protected = ["desktop/", "documents/", "downloads/", "library/", "movies/", "music/"]
        return !path.hasPrefix("/Volumes/")
            && !protected.contains(where: inHome.hasPrefix)
            && !inHome.contains(".photoslibrary/")
    }
}
