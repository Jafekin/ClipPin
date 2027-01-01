import AppKit
import CoreGraphics
import Foundation
import SQLite3

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class ClipPinStorage {
    /// The folder of `shared`. Only the app names it, when it starts. There is no default, so that other
    /// code, such as a test, cannot open the history of the user by mistake.
    public static var sharedDirectoryURL: URL?

    public static let shared: ClipPinStorage = {
        guard let sharedDirectoryURL else {
            fatalError("""
            ClipPinStorage.shared has no folder. In a test, pass a ClipPinStorage in a temporary folder, \
            or set sharedDirectoryURL to one in an exit test.
            """)
        }
        return ClipPinStorage(baseDirectoryURL: sharedDirectoryURL)
    }()

    /// Where the app keeps the history of the user.
    public static var userDirectoryURL: URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("ClipPin", isDirectory: true)
    }

    public static let itemsDidChangeNotification = Notification.Name("ClipPin.StorageItemsDidChange")
    public static let maxClosedPins = 20

    public let baseDirectoryURL: URL
    public let imagesDirectoryURL: URL
    public let thumbsDirectoryURL: URL

    /// When enabled (e.g. `--demo-preview` or `--snapshot-suite`), prevents any writes or deletions
    /// against the backing SQLite database and storage directory while still allowing temporary
    /// preview images (such as `/tmp/...` paths) to load cleanly.
    public var isIsolatedPreviewMode: Bool = false

    private let databaseURL: URL
    private let settings: AppSettings
    private let queue = DispatchQueue(label: "com.clippin.storage", qos: .userInitiated)
    private let thumbnailCache = NSCache<NSString, NSImage>()
    private var db: OpaquePointer?

    public init(baseDirectoryURL: URL, settings: AppSettings = .shared) {
        self.baseDirectoryURL = baseDirectoryURL
        self.imagesDirectoryURL = baseDirectoryURL.appendingPathComponent("Images", isDirectory: true)
        self.thumbsDirectoryURL = baseDirectoryURL.appendingPathComponent("Thumbs", isDirectory: true)
        self.databaseURL = baseDirectoryURL.appendingPathComponent("db.sqlite3", isDirectory: false)
        self.settings = settings

        self.thumbnailCache.countLimit = 80
        self.thumbnailCache.totalCostLimit = 24 * 1024 * 1024

        let fm = FileManager.default
        try? fm.createDirectory(at: baseDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: imagesDirectoryURL, withIntermediateDirectories: true)
        try? fm.createDirectory(at: thumbsDirectoryURL, withIntermediateDirectories: true)

        queue.sync {
            self.openDatabaseAndCreateSchema()
        }
    }

    deinit {
        queue.sync {
            if let db {
                sqlite3_close_v2(db)
                self.db = nil
            }
        }
    }

    // MARK: - Public Clipboard Item API

    public func fetchItems(query: String = "", limit: Int = 200) -> [ClipboardItemRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let clampedLimit = max(1, limit)
        return queue.sync {
            guard let db else { return [] }
            let sql: String
            let hasQuery = !trimmed.isEmpty
            if hasQuery {
                sql = """
                SELECT id, content_type, text_content, ocr_text, content_hash,
                       image_rel_path, thumb_rel_path, image_width, image_height,
                       byte_size, dpi_scale, source_app_bundle_id, source_app_name,
                       first_copied_at, last_copied_at, copy_count, is_pinned
                FROM clipboard_items
                WHERE COALESCE(text_content, '') LIKE ? ESCAPE '\\'
                   OR COALESCE(source_app_name, '') LIKE ? ESCAPE '\\'
                   OR COALESCE(ocr_text, '') LIKE ? ESCAPE '\\'
                ORDER BY is_pinned DESC, last_copied_at DESC, id DESC
                LIMIT ?;
                """
            } else {
                sql = """
                SELECT id, content_type, text_content, ocr_text, content_hash,
                       image_rel_path, thumb_rel_path, image_width, image_height,
                       byte_size, dpi_scale, source_app_bundle_id, source_app_name,
                       first_copied_at, last_copied_at, copy_count, is_pinned
                FROM clipboard_items
                ORDER BY is_pinned DESC, last_copied_at DESC, id DESC
                LIMIT ?;
                """
            }

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return []
            }
            defer { sqlite3_finalize(stmt) }

            if hasQuery {
                let pattern = "%\(escapeLikePattern(trimmed))%"
                bindText(stmt, index: 1, value: pattern)
                bindText(stmt, index: 2, value: pattern)
                bindText(stmt, index: 3, value: pattern)
                sqlite3_bind_int(stmt, 4, Int32(clampedLimit))
            } else {
                sqlite3_bind_int(stmt, 1, Int32(clampedLimit))
            }

            var results: [ClipboardItemRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                results.append(readClipboardItem(from: stmt))
            }
            return results
        }
    }

    @discardableResult
    public func upsertText(
        _ text: String,
        contentType: ClipboardContentType = .text,
        sourceApp: NSRunningApplication? = nil
    ) -> ClipboardItemRecord? {
        upsertText(
            text,
            contentType: contentType,
            sourceAppInfo: SourceAppInfo(runningApplication: sourceApp)
        )
    }

    @discardableResult
    public func upsertText(
        _ text: String,
        contentType: ClipboardContentType = .text,
        sourceAppInfo: SourceAppInfo?
    ) -> ClipboardItemRecord? {
        guard !isIsolatedPreviewMode else { return nil }
        guard !text.isEmpty else { return nil }
        let normalizedSource = (sourceAppInfo?.isEmpty == false) ? sourceAppInfo : nil
        let bundleID = normalizedSource?.bundleID
        let appName = normalizedSource?.name
        let utf8Data = Data(text.utf8)
        let hash = ImageCodec.sha256Hex(of: Data("\(contentType.rawValue):".utf8) + utf8Data)
        let now = Date().timeIntervalSince1970

        return queue.sync {
            guard let db else { return nil }
            if let existing = fetchClipboardItemByHash(hash, db: db) {
                let updateSQL: String
                if normalizedSource != nil {
                    updateSQL = """
                    UPDATE clipboard_items
                    SET last_copied_at = ?,
                        copy_count = copy_count + 1,
                        source_app_bundle_id = ?,
                        source_app_name = ?
                    WHERE id = ?;
                    """
                } else {
                    updateSQL = """
                    UPDATE clipboard_items
                    SET last_copied_at = ?,
                        copy_count = copy_count + 1
                    WHERE id = ?;
                    """
                }
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, updateSQL, -1, &stmt, nil) == SQLITE_OK, let stmt {
                    sqlite3_bind_double(stmt, 1, now)
                    if normalizedSource != nil {
                        bindOptionalText(stmt, index: 2, value: bundleID)
                        bindOptionalText(stmt, index: 3, value: appName)
                        sqlite3_bind_int64(stmt, 4, existing.id)
                    } else {
                        sqlite3_bind_int64(stmt, 2, existing.id)
                    }
                    sqlite3_step(stmt)
                    sqlite3_finalize(stmt)
                }
                return fetchClipboardItemByID(existing.id, db: db)
            }

            let insertSQL = """
            INSERT INTO clipboard_items (
                content_type, text_content, ocr_text, content_hash,
                image_rel_path, thumb_rel_path, image_width, image_height,
                byte_size, dpi_scale, source_app_bundle_id, source_app_name,
                first_copied_at, last_copied_at, copy_count, is_pinned
            ) VALUES (?, ?, NULL, ?, NULL, NULL, 0, 0, ?, 1.0, ?, ?, ?, ?, 1, 0);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return nil
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: contentType.rawValue)
            bindText(stmt, index: 2, value: text)
            bindText(stmt, index: 3, value: hash)
            sqlite3_bind_int64(stmt, 4, Int64(utf8Data.count))
            bindOptionalText(stmt, index: 5, value: bundleID)
            bindOptionalText(stmt, index: 6, value: appName)
            sqlite3_bind_double(stmt, 7, now)
            sqlite3_bind_double(stmt, 8, now)

            guard sqlite3_step(stmt) == SQLITE_DONE else { return nil }
            let rowID = sqlite3_last_insert_rowid(db)
            pruneExcessUnpinnedLocked(db: db)
            return fetchClipboardItemByID(rowID, db: db)
        }
    }

    @discardableResult
    public func storeImage(
        _ cgImage: CGImage,
        dpiScale: CGFloat = 2.0,
        sourceApp: NSRunningApplication? = nil,
        triggerAutoOCR: Bool = true
    ) -> ClipboardItemRecord? {
        storeImage(
            cgImage,
            dpiScale: dpiScale,
            sourceAppInfo: SourceAppInfo(runningApplication: sourceApp),
            triggerAutoOCR: triggerAutoOCR
        )
    }

    @discardableResult
    public func storeImage(
        _ cgImage: CGImage,
        dpiScale: CGFloat = 2.0,
        sourceAppInfo: SourceAppInfo?,
        triggerAutoOCR: Bool = true
    ) -> ClipboardItemRecord? {
        guard !isIsolatedPreviewMode else { return nil }
        let safeScale = ImageCodec.sanitizedDPIScale(dpiScale)
        let normalizedSource = (sourceAppInfo?.isEmpty == false) ? sourceAppInfo : nil
        let bundleID = normalizedSource?.bundleID
        let appName = normalizedSource?.name

        let encoded: (hash: String, pngData: Data, thumbData: Data?)? = autoreleasepool {
            guard let pngData = ImageCodec.encodePNGData(from: cgImage, dpiScale: safeScale) else {
                return nil
            }
            let hash = ImageCodec.sha256Hex(of: pngData)
            let thumbData = ImageCodec.encodeJPEGThumbnailData(from: pngData, maxPixelSize: 360)
            return (hash, pngData, thumbData)
        }
        guard let encoded else { return nil }

        let imageRelPath = "Images/\(encoded.hash).png"
        let thumbRelPath = encoded.thumbData != nil ? "Thumbs/\(encoded.hash).jpg" : nil
        let imageFileURL = baseDirectoryURL.appendingPathComponent(imageRelPath)
        let thumbFileURL = thumbRelPath.map { baseDirectoryURL.appendingPathComponent($0) }
        let now = Date().timeIntervalSince1970

        let (record, shouldRunOCR): (ClipboardItemRecord?, Bool) = queue.sync {
            guard let db else { return (nil, false) }

            ensureFileWritten(encoded.pngData, to: imageFileURL)
            if let thumbData = encoded.thumbData, let thumbFileURL {
                ensureFileWritten(thumbData, to: thumbFileURL)
            }

            if let existing = fetchClipboardItemByHash(encoded.hash, db: db) {
                let updateSQL: String
                if normalizedSource != nil {
                    updateSQL = """
                    UPDATE clipboard_items
                    SET last_copied_at = ?,
                        copy_count = copy_count + 1,
                        image_rel_path = ?,
                        thumb_rel_path = COALESCE(?, thumb_rel_path),
                        source_app_bundle_id = ?,
                        source_app_name = ?
                    WHERE id = ?;
                    """
                } else {
                    updateSQL = """
                    UPDATE clipboard_items
                    SET last_copied_at = ?,
                        copy_count = copy_count + 1,
                        image_rel_path = ?,
                        thumb_rel_path = COALESCE(?, thumb_rel_path)
                    WHERE id = ?;
                    """
                }
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, updateSQL, -1, &stmt, nil) == SQLITE_OK, let stmt {
                    sqlite3_bind_double(stmt, 1, now)
                    bindText(stmt, index: 2, value: imageRelPath)
                    bindOptionalText(stmt, index: 3, value: thumbRelPath)
                    if normalizedSource != nil {
                        bindOptionalText(stmt, index: 4, value: bundleID)
                        bindOptionalText(stmt, index: 5, value: appName)
                        sqlite3_bind_int64(stmt, 6, existing.id)
                    } else {
                        sqlite3_bind_int64(stmt, 4, existing.id)
                    }
                    sqlite3_step(stmt)
                    sqlite3_finalize(stmt)
                }
                let updated = fetchClipboardItemByID(existing.id, db: db)
                let needsOCR = (existing.ocrText == nil || existing.ocrText?.isEmpty == true)
                return (updated, needsOCR)
            }

            let insertSQL = """
            INSERT INTO clipboard_items (
                content_type, text_content, ocr_text, content_hash,
                image_rel_path, thumb_rel_path, image_width, image_height,
                byte_size, dpi_scale, source_app_bundle_id, source_app_name,
                first_copied_at, last_copied_at, copy_count, is_pinned
            ) VALUES (?, NULL, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, 0);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return (nil, false)
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: ClipboardContentType.image.rawValue)
            bindText(stmt, index: 2, value: encoded.hash)
            bindText(stmt, index: 3, value: imageRelPath)
            bindOptionalText(stmt, index: 4, value: thumbRelPath)
            sqlite3_bind_int(stmt, 5, Int32(cgImage.width))
            sqlite3_bind_int(stmt, 6, Int32(cgImage.height))
            sqlite3_bind_int64(stmt, 7, Int64(encoded.pngData.count))
            sqlite3_bind_double(stmt, 8, Double(safeScale))
            bindOptionalText(stmt, index: 9, value: bundleID)
            bindOptionalText(stmt, index: 10, value: appName)
            sqlite3_bind_double(stmt, 11, now)
            sqlite3_bind_double(stmt, 12, now)

            guard sqlite3_step(stmt) == SQLITE_DONE else { return (nil, false) }
            let rowID = sqlite3_last_insert_rowid(db)
            pruneExcessUnpinnedLocked(db: db)
            return (fetchClipboardItemByID(rowID, db: db), true)
        }

        if let record, shouldRunOCR, triggerAutoOCR, settings.autoOCRClipboardImages {
            let itemID = record.id
            VisionService.analyzeImageAsync(cgImage) { [weak self] result in
                guard let self else { return }
                let text = result.fullText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    self.updateOCRText(text, forItemID: itemID)
                }
            }
        }

        return record
    }

    public func fetchSourceAppForContent(image cgImage: CGImage, dpiScale: CGFloat = 2.0) -> SourceAppInfo? {
        let safeScale = ImageCodec.sanitizedDPIScale(dpiScale)
        guard let pngData = ImageCodec.encodePNGData(from: cgImage, dpiScale: safeScale) else {
            return nil
        }
        let hash = ImageCodec.sha256Hex(of: pngData)
        return queue.sync {
            guard let db else { return nil }
            return fetchClipboardItemByHash(hash, db: db)?.sourceApp
        }
    }

    public func fetchSourceAppForContent(
        text: String,
        contentType: ClipboardContentType = .text
    ) -> SourceAppInfo? {
        guard !text.isEmpty else { return nil }
        let utf8Data = Data(text.utf8)
        let hash = ImageCodec.sha256Hex(of: Data("\(contentType.rawValue):".utf8) + utf8Data)
        return queue.sync {
            guard let db else { return nil }
            return fetchClipboardItemByHash(hash, db: db)?.sourceApp
        }
    }

    public func updateOCRText(_ text: String, forItemID itemID: Int64) {
        guard !isIsolatedPreviewMode else { return }
        queue.sync {
            guard let db else { return }
            let sql = "UPDATE clipboard_items SET ocr_text = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return
            }
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: text)
            sqlite3_bind_int64(stmt, 2, itemID)
            sqlite3_step(stmt)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.itemsDidChangeNotification, object: self)
        }
    }

    @discardableResult
    public func storeImageFileForPin(cgImage: CGImage, dpiScale: CGFloat = 2.0) -> String? {
        guard !isIsolatedPreviewMode else { return nil }
        let safeScale = ImageCodec.sanitizedDPIScale(dpiScale)
        return autoreleasepool {
            guard let pngData = ImageCodec.encodePNGData(from: cgImage, dpiScale: safeScale) else {
                return nil
            }
            let hash = ImageCodec.sha256Hex(of: pngData)
            let relPath = "Images/\(hash).png"
            let url = baseDirectoryURL.appendingPathComponent(relPath)
            queue.sync {
                ensureFileWritten(pngData, to: url)
            }
            return relPath
        }
    }

    @discardableResult
    public func saveImageCopyToDirectory(
        _ cgImage: CGImage,
        dpiScale: CGFloat = 2.0,
        directory: String? = nil
    ) -> URL? {
        ImageCodec.savePNGCopy(
            cgImage: cgImage,
            dpiScale: dpiScale,
            directoryPath: directory ?? settings.autoSaveDirectoryPath
        )
    }

    public func loadThumbnail(for record: ClipboardItemRecord) -> NSImage? {
        guard let cacheKey = record.thumbRelPath ?? record.imageRelPath else { return nil }
        let nsKey = cacheKey as NSString
        if let cached = thumbnailCache.object(forKey: nsKey) {
            return cached
        }

        return autoreleasepool {
            if let thumbRel = record.thumbRelPath {
                let thumbURL = resolveStorageFileURL(for: thumbRel)
                if let thumbCG = ImageCodec.loadCGImage(at: thumbURL) {
                    let img = ImageCodec.makeNSImage(from: thumbCG, dpiScale: 1.0)
                    let cost = max(1, thumbCG.bytesPerRow * thumbCG.height)
                    thumbnailCache.setObject(img, forKey: nsKey, cost: cost)
                    return img
                }
            }
            if let imgRel = record.imageRelPath {
                let fullURL = resolveStorageFileURL(for: imgRel)
                if let data = try? Data(contentsOf: fullURL),
                   let thumbData = ImageCodec.encodeJPEGThumbnailData(from: data, maxPixelSize: 360),
                   let decoded = ImageCodec.decodeCGImageAndDPIScale(from: thumbData) {
                    let img = ImageCodec.makeNSImage(from: decoded.image, dpiScale: 1.0)
                    let cost = max(1, decoded.image.bytesPerRow * decoded.image.height)
                    thumbnailCache.setObject(img, forKey: nsKey, cost: cost)
                    return img
                }
            }
            return nil
        }
    }

    public func loadFullImage(for record: ClipboardItemRecord) -> NSImage? {
        guard let cgImage = loadCGImage(for: record) else { return nil }
        return ImageCodec.makeNSImage(from: cgImage, dpiScale: CGFloat(record.dpiScale))
    }

    public func loadCGImage(for record: ClipboardItemRecord) -> CGImage? {
        guard let relPath = record.imageRelPath else { return nil }
        let url = resolveStorageFileURL(for: relPath)
        return ImageCodec.loadCGImage(at: url)
    }

    private func resolveStorageFileURL(for pathOrRelPath: String) -> URL {
        if pathOrRelPath.hasPrefix("/") {
            return URL(fileURLWithPath: pathOrRelPath)
        }
        return baseDirectoryURL.appendingPathComponent(pathOrRelPath)
    }

    public func purgeThumbnailMemoryCache() {
        thumbnailCache.removeAllObjects()
    }

    public func setPinned(_ isPinned: Bool, itemID: Int64) {
        guard !isIsolatedPreviewMode else { return }
        queue.sync {
            guard let db else { return }
            let sql = "UPDATE clipboard_items SET is_pinned = ? WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, isPinned ? 1 : 0)
            sqlite3_bind_int64(stmt, 2, itemID)
            sqlite3_step(stmt)
        }
    }

    public func deleteItem(id: Int64) {
        guard !isIsolatedPreviewMode else { return }
        let removedThumbs: [String] = queue.sync {
            guard let db else { return [] }
            guard let existing = fetchClipboardItemByID(id, db: db) else { return [] }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM clipboard_items WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK,
               let stmt {
                sqlite3_bind_int64(stmt, 1, id)
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
            let candidates = [existing.imageRelPath, existing.thumbRelPath].compactMap { $0 }
            cleanupOrphanFilesLocked(candidates: candidates, db: db)
            return [existing.thumbRelPath, existing.imageRelPath].compactMap { $0 }
        }
        for key in removedThumbs {
            thumbnailCache.removeObject(forKey: key as NSString)
        }
    }

    public func clearUnpinnedHistory() {
        guard !isIsolatedPreviewMode else { return }
        queue.sync {
            guard let db else { return }
            let candidates = collectFilePaths(
                sql: "SELECT image_rel_path, thumb_rel_path FROM clipboard_items WHERE is_pinned = 0;",
                db: db
            )
            execSQL("DELETE FROM clipboard_items WHERE is_pinned = 0;", db: db)
            cleanupOrphanFilesLocked(candidates: candidates, db: db)
        }
        thumbnailCache.removeAllObjects()
    }

    public func unpinnedItemsCount() -> Int {
        queue.sync {
            guard let db else { return 0 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(
                db,
                "SELECT COUNT(*) FROM clipboard_items WHERE is_pinned = 0;",
                -1,
                &stmt,
                nil
            ) == SQLITE_OK, let stmt else {
                return 0
            }
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                return Int(sqlite3_column_int64(stmt, 0))
            }
            return 0
        }
    }

    public func totalDiskUsageBytes() -> Int64 {
        queue.sync {
            let fm = FileManager.default
            guard let enumerator = fm.enumerator(
                at: baseDirectoryURL,
                includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else {
                return 0
            }
            var total: Int64 = 0
            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      values.isRegularFile == true,
                      let size = values.fileSize else {
                    continue
                }
                total += Int64(size)
            }
            return total
        }
    }

    /// Runs `PRAGMA optimize;` and performs a `SQLITE_CHECKPOINT_TRUNCATE` WAL checkpoint on the
    /// serial storage queue so statistics stay fresh and `db.sqlite3-wal` resets cleanly on app exit.
    /// Strict no-op when `isIsolatedPreviewMode` is enabled.
    public func checkpointAndOptimize() {
        guard !isIsolatedPreviewMode else { return }
        queue.sync {
            guard let db else { return }
            execSQL("PRAGMA optimize;", db: db)
            _ = sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
        }
    }

    // MARK: - Closed Pins Stack (Max 20)

    public func pushClosedPin(_ record: ClosedPinRecord) {
        guard !isIsolatedPreviewMode else { return }
        queue.sync {
            guard let db else { return }
            let sql = """
            INSERT INTO closed_pins (
                is_text_pin, text_content, image_rel_path, annotation_json,
                frame_origin_x, frame_origin_y, frame_width, frame_height,
                zoom_scale, opacity, closed_at,
                source_app_bundle_id, source_app_name
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return
            }
            sqlite3_bind_int(stmt, 1, record.isTextPin ? 1 : 0)
            bindOptionalText(stmt, index: 2, value: record.textContent)
            bindOptionalText(stmt, index: 3, value: record.imageRelPath)
            bindOptionalBlob(stmt, index: 4, value: record.annotationJSON)
            sqlite3_bind_double(stmt, 5, record.frameOriginX)
            sqlite3_bind_double(stmt, 6, record.frameOriginY)
            sqlite3_bind_double(stmt, 7, record.frameWidth)
            sqlite3_bind_double(stmt, 8, record.frameHeight)
            sqlite3_bind_double(stmt, 9, record.zoomScale)
            sqlite3_bind_double(stmt, 10, record.opacity)
            sqlite3_bind_double(stmt, 11, record.closedAt.timeIntervalSince1970)
            bindOptionalText(stmt, index: 12, value: record.sourceAppBundleID)
            bindOptionalText(stmt, index: 13, value: record.sourceAppName)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)

            pruneExcessClosedPinsLocked(db: db)
        }
    }

    public func popLastClosedPin() -> ClosedPinRecord? {
        guard !isIsolatedPreviewMode else { return nil }
        return queue.sync {
            guard let db else { return nil }
            let selectSQL = """
            SELECT id, is_text_pin, text_content, image_rel_path, annotation_json,
                   frame_origin_x, frame_origin_y, frame_width, frame_height,
                   zoom_scale, opacity, closed_at,
                   source_app_bundle_id, source_app_name
            FROM closed_pins
            ORDER BY closed_at DESC, id DESC
            LIMIT 1;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, selectSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return nil
            }
            guard sqlite3_step(stmt) == SQLITE_ROW else {
                sqlite3_finalize(stmt)
                return nil
            }
            let record = readClosedPin(from: stmt)
            sqlite3_finalize(stmt)

            var delStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "DELETE FROM closed_pins WHERE id = ?;", -1, &delStmt, nil) == SQLITE_OK,
               let delStmt {
                sqlite3_bind_int64(delStmt, 1, record.id)
                sqlite3_step(delStmt)
                sqlite3_finalize(delStmt)
            }
            // Leave image file intact so caller can load it right after popping.
            return record
        }
    }

    public func closedPinsCount() -> Int {
        queue.sync {
            guard let db else { return 0 }
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM closed_pins;", -1, &stmt, nil) == SQLITE_OK,
                  let stmt else {
                return 0
            }
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                return Int(sqlite3_column_int64(stmt, 0))
            }
            return 0
        }
    }

    public func fetchClosedPins(limit: Int = 10) -> [ClosedPinRecord] {
        guard limit > 0 else { return [] }
        let clampedLimit = min(limit, Int(Int32.max))
        return queue.sync {
            guard let db else { return [] }
            let sql = """
            SELECT id, is_text_pin, text_content, image_rel_path, annotation_json,
                   frame_origin_x, frame_origin_y, frame_width, frame_height,
                   zoom_scale, opacity, closed_at,
                   source_app_bundle_id, source_app_name
            FROM closed_pins
            ORDER BY closed_at DESC, id DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                return []
            }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(clampedLimit))

            var results: [ClosedPinRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                results.append(readClosedPin(from: stmt))
            }
            return results
        }
    }

    @discardableResult
    public func promoteClosedPinToMostRecent(id: Int64) -> Bool {
        guard !isIsolatedPreviewMode else { return false }
        return queue.sync {
            guard let db else { return false }

            var existsStmt: OpaquePointer?
            guard sqlite3_prepare_v2(
                db,
                "SELECT 1 FROM closed_pins WHERE id = ? LIMIT 1;",
                -1,
                &existsStmt,
                nil
            ) == SQLITE_OK, let existsStmt else {
                return false
            }
            sqlite3_bind_int64(existsStmt, 1, id)
            let exists = (sqlite3_step(existsStmt) == SQLITE_ROW)
            sqlite3_finalize(existsStmt)
            guard exists else { return false }

            var maxClosedAt: Double = 0
            var maxStmt: OpaquePointer?
            if sqlite3_prepare_v2(
                db,
                "SELECT COALESCE(MAX(closed_at), 0) FROM closed_pins;",
                -1,
                &maxStmt,
                nil
            ) == SQLITE_OK, let maxStmt {
                if sqlite3_step(maxStmt) == SQLITE_ROW {
                    maxClosedAt = sqlite3_column_double(maxStmt, 0)
                }
                sqlite3_finalize(maxStmt)
            }

            let promotedTimestamp = max(Date().timeIntervalSince1970, maxClosedAt + 0.001)
            var updateStmt: OpaquePointer?
            guard sqlite3_prepare_v2(
                db,
                "UPDATE closed_pins SET closed_at = ? WHERE id = ?;",
                -1,
                &updateStmt,
                nil
            ) == SQLITE_OK, let updateStmt else {
                return false
            }
            defer { sqlite3_finalize(updateStmt) }
            sqlite3_bind_double(updateStmt, 1, promotedTimestamp)
            sqlite3_bind_int64(updateStmt, 2, id)
            guard sqlite3_step(updateStmt) == SQLITE_DONE else { return false }
            return sqlite3_changes(db) > 0
        }
    }

    public func clearClosedPins() {
        guard !isIsolatedPreviewMode else { return }
        queue.sync {
            guard let db else { return }
            var candidates: [String] = []
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(
                db,
                "SELECT image_rel_path FROM closed_pins WHERE image_rel_path IS NOT NULL;",
                -1,
                &stmt,
                nil
            ) == SQLITE_OK, let stmt {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    if let relPath = columnText(stmt, index: 0), !relPath.isEmpty {
                        candidates.append(relPath)
                    }
                }
                sqlite3_finalize(stmt)
            }

            execSQL("DELETE FROM closed_pins;", db: db)
            cleanupOrphanFilesLocked(candidates: candidates, db: db)
        }
    }

    public func closedPinImagePixelSize(_ record: ClosedPinRecord) -> (width: Int, height: Int)? {
        guard !record.isTextPin, let relPath = record.imageRelPath, !relPath.isEmpty else {
            return nil
        }
        let url = resolveStorageFileURL(for: relPath)
        return ImageCodec.imagePixelSize(at: url)
    }

    // MARK: - SQLite Internals

    private func openDatabaseAndCreateSchema() {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(databaseURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle {
                sqlite3_close_v2(handle)
            }
            return
        }
        self.db = handle

        execSQL("PRAGMA journal_mode=WAL;", db: handle)
        execSQL("PRAGMA synchronous=NORMAL;", db: handle)
        execSQL("PRAGMA busy_timeout=5000;", db: handle)

        execSQL("""
        CREATE TABLE IF NOT EXISTS clipboard_items (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            content_type TEXT NOT NULL,
            text_content TEXT,
            ocr_text TEXT,
            content_hash TEXT NOT NULL UNIQUE,
            image_rel_path TEXT,
            thumb_rel_path TEXT,
            image_width INTEGER NOT NULL DEFAULT 0,
            image_height INTEGER NOT NULL DEFAULT 0,
            byte_size INTEGER NOT NULL DEFAULT 0,
            dpi_scale REAL NOT NULL DEFAULT 1.0,
            source_app_bundle_id TEXT,
            source_app_name TEXT,
            first_copied_at REAL NOT NULL,
            last_copied_at REAL NOT NULL,
            copy_count INTEGER NOT NULL DEFAULT 1,
            is_pinned INTEGER NOT NULL DEFAULT 0
        );
        """, db: handle)

        execSQL("CREATE INDEX IF NOT EXISTS idx_clipboard_order ON clipboard_items(is_pinned DESC, last_copied_at DESC, id DESC);", db: handle)
        execSQL("CREATE INDEX IF NOT EXISTS idx_clipboard_hash ON clipboard_items(content_hash);", db: handle)

        execSQL("""
        CREATE TABLE IF NOT EXISTS closed_pins (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            is_text_pin INTEGER NOT NULL DEFAULT 0,
            text_content TEXT,
            image_rel_path TEXT,
            annotation_json BLOB,
            frame_origin_x REAL NOT NULL DEFAULT 0,
            frame_origin_y REAL NOT NULL DEFAULT 0,
            frame_width REAL NOT NULL DEFAULT 0,
            frame_height REAL NOT NULL DEFAULT 0,
            zoom_scale REAL NOT NULL DEFAULT 1.0,
            opacity REAL NOT NULL DEFAULT 1.0,
            closed_at REAL NOT NULL,
            source_app_bundle_id TEXT,
            source_app_name TEXT
        );
        """, db: handle)

        ensureColumnExists(table: "closed_pins", column: "source_app_bundle_id", type: "TEXT", db: handle)
        ensureColumnExists(table: "closed_pins", column: "source_app_name", type: "TEXT", db: handle)

        execSQL("CREATE INDEX IF NOT EXISTS idx_closed_pins_order ON closed_pins(closed_at DESC, id DESC);", db: handle)
    }

    private func ensureColumnExists(table: String, column: String, type: String, db: OpaquePointer) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            return
        }
        var exists = false
        while sqlite3_step(stmt) == SQLITE_ROW {
            if columnText(stmt, index: 1) == column {
                exists = true
                break
            }
        }
        sqlite3_finalize(stmt)
        if !exists {
            execSQL("ALTER TABLE \(table) ADD COLUMN \(column) \(type);", db: db)
        }
    }

    private func pruneExcessUnpinnedLocked(db: OpaquePointer) {
        let keepCount = max(1, settings.maxHistoryItems)
        let selectSQL = """
        SELECT id, image_rel_path, thumb_rel_path
        FROM clipboard_items
        WHERE is_pinned = 0
        ORDER BY last_copied_at DESC, id DESC
        LIMIT -1 OFFSET ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, selectSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return
        }
        sqlite3_bind_int(stmt, 1, Int32(keepCount))

        var idsToDelete: [Int64] = []
        var candidates: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            idsToDelete.append(sqlite3_column_int64(stmt, 0))
            if let img = columnText(stmt, index: 1) { candidates.append(img) }
            if let thumb = columnText(stmt, index: 2) { candidates.append(thumb) }
        }
        sqlite3_finalize(stmt)

        guard !idsToDelete.isEmpty else { return }
        var delStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM clipboard_items WHERE id = ?;", -1, &delStmt, nil) == SQLITE_OK,
           let delStmt {
            for id in idsToDelete {
                sqlite3_reset(delStmt)
                sqlite3_bind_int64(delStmt, 1, id)
                sqlite3_step(delStmt)
            }
            sqlite3_finalize(delStmt)
        }
        cleanupOrphanFilesLocked(candidates: candidates, db: db)
    }

    private func pruneExcessClosedPinsLocked(db: OpaquePointer) {
        let selectSQL = """
        SELECT id, image_rel_path
        FROM closed_pins
        ORDER BY closed_at DESC, id DESC
        LIMIT -1 OFFSET ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, selectSQL, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return
        }
        sqlite3_bind_int(stmt, 1, Int32(Self.maxClosedPins))

        var idsToDelete: [Int64] = []
        var candidates: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            idsToDelete.append(sqlite3_column_int64(stmt, 0))
            if let img = columnText(stmt, index: 1) { candidates.append(img) }
        }
        sqlite3_finalize(stmt)

        guard !idsToDelete.isEmpty else { return }
        var delStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM closed_pins WHERE id = ?;", -1, &delStmt, nil) == SQLITE_OK,
           let delStmt {
            for id in idsToDelete {
                sqlite3_reset(delStmt)
                sqlite3_bind_int64(delStmt, 1, id)
                sqlite3_step(delStmt)
            }
            sqlite3_finalize(delStmt)
        }
        cleanupOrphanFilesLocked(candidates: candidates, db: db)
    }

    private func cleanupOrphanFilesLocked(candidates: [String], db: OpaquePointer) {
        let uniqueCandidates = Set(candidates)
        guard !uniqueCandidates.isEmpty else { return }
        let fm = FileManager.default
        for relPath in uniqueCandidates {
            if isPathReferencedLocked(relPath, db: db) {
                continue
            }
            let url = baseDirectoryURL.appendingPathComponent(relPath)
            if fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
            }
            thumbnailCache.removeObject(forKey: relPath as NSString)
        }
    }

    private func isPathReferencedLocked(_ relPath: String, db: OpaquePointer) -> Bool {
        let sql = """
        SELECT 1 FROM clipboard_items WHERE image_rel_path = ? OR thumb_rel_path = ?
        UNION ALL
        SELECT 1 FROM closed_pins WHERE image_rel_path = ?
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return true
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: relPath)
        bindText(stmt, index: 2, value: relPath)
        bindText(stmt, index: 3, value: relPath)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func fetchClipboardItemByHash(_ hash: String, db: OpaquePointer) -> ClipboardItemRecord? {
        let sql = """
        SELECT id, content_type, text_content, ocr_text, content_hash,
               image_rel_path, thumb_rel_path, image_width, image_height,
               byte_size, dpi_scale, source_app_bundle_id, source_app_name,
               first_copied_at, last_copied_at, copy_count, is_pinned
        FROM clipboard_items
        WHERE content_hash = ?
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: hash)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readClipboardItem(from: stmt)
    }

    private func fetchClipboardItemByID(_ id: Int64, db: OpaquePointer) -> ClipboardItemRecord? {
        let sql = """
        SELECT id, content_type, text_content, ocr_text, content_hash,
               image_rel_path, thumb_rel_path, image_width, image_height,
               byte_size, dpi_scale, source_app_bundle_id, source_app_name,
               first_copied_at, last_copied_at, copy_count, is_pinned
        FROM clipboard_items
        WHERE id = ?
        LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, id)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readClipboardItem(from: stmt)
    }

    private func collectFilePaths(sql: String, db: OpaquePointer) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }
        var paths: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let img = columnText(stmt, index: 0) { paths.append(img) }
            if let thumb = columnText(stmt, index: 1) { paths.append(thumb) }
        }
        return paths
    }

    private func readClipboardItem(from stmt: OpaquePointer) -> ClipboardItemRecord {
        let rawType = columnText(stmt, index: 1) ?? ClipboardContentType.text.rawValue
        let contentType = ClipboardContentType(rawValue: rawType) ?? .text
        return ClipboardItemRecord(
            id: sqlite3_column_int64(stmt, 0),
            contentType: contentType,
            textContent: columnText(stmt, index: 2),
            ocrText: columnText(stmt, index: 3),
            contentHash: columnText(stmt, index: 4) ?? "",
            imageRelPath: columnText(stmt, index: 5),
            thumbRelPath: columnText(stmt, index: 6),
            imageWidth: Int(sqlite3_column_int(stmt, 7)),
            imageHeight: Int(sqlite3_column_int(stmt, 8)),
            byteSize: Int(sqlite3_column_int64(stmt, 9)),
            dpiScale: sqlite3_column_double(stmt, 10),
            sourceAppBundleID: columnText(stmt, index: 11),
            sourceAppName: columnText(stmt, index: 12),
            firstCopiedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 13)),
            lastCopiedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 14)),
            copyCount: Int(sqlite3_column_int(stmt, 15)),
            isPinned: sqlite3_column_int(stmt, 16) != 0
        )
    }

    private func readClosedPin(from stmt: OpaquePointer) -> ClosedPinRecord {
        ClosedPinRecord(
            id: sqlite3_column_int64(stmt, 0),
            isTextPin: sqlite3_column_int(stmt, 1) != 0,
            textContent: columnText(stmt, index: 2),
            imageRelPath: columnText(stmt, index: 3),
            annotationJSON: columnBlob(stmt, index: 4),
            frameOriginX: sqlite3_column_double(stmt, 5),
            frameOriginY: sqlite3_column_double(stmt, 6),
            frameWidth: sqlite3_column_double(stmt, 7),
            frameHeight: sqlite3_column_double(stmt, 8),
            zoomScale: sqlite3_column_double(stmt, 9),
            opacity: sqlite3_column_double(stmt, 10),
            closedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 11)),
            sourceAppBundleID: columnText(stmt, index: 12),
            sourceAppName: columnText(stmt, index: 13)
        )
    }

    private func ensureFileWritten(_ data: Data, to url: URL) {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            return
        }
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private func execSQL(_ sql: String, db: OpaquePointer) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func bindText(_ stmt: OpaquePointer, index: Int32, value: String) {
        _ = value.withCString { cStr in
            sqlite3_bind_text(stmt, index, cStr, -1, sqliteTransient)
        }
    }

    private func bindOptionalText(_ stmt: OpaquePointer, index: Int32, value: String?) {
        if let value {
            bindText(stmt, index: index, value: value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindOptionalBlob(_ stmt: OpaquePointer, index: Int32, value: Data?) {
        guard let value else {
            sqlite3_bind_null(stmt, index)
            return
        }
        if value.isEmpty {
            sqlite3_bind_zeroblob(stmt, index, 0)
            return
        }
        _ = value.withUnsafeBytes { rawBuffer in
            sqlite3_bind_blob(stmt, index, rawBuffer.baseAddress, Int32(value.count), sqliteTransient)
        }
    }

    private func columnText(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cPtr = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cPtr)
    }

    private func columnBlob(_ stmt: OpaquePointer, index: Int32) -> Data? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else {
            return nil
        }
        let byteCount = Int(sqlite3_column_bytes(stmt, index))
        guard byteCount > 0, let ptr = sqlite3_column_blob(stmt, index) else {
            return Data()
        }
        return Data(bytes: ptr, count: byteCount)
    }

    private func escapeLikePattern(_ input: String) -> String {
        input
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
