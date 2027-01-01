import AppKit
import ClipPinCore

/// Small copies of image files that the history knows only by path. They are made in the background
/// and stay in memory only while the panel is open. Use it on the main thread.
final class FileImagePreviews {
    struct Preview {
        /// Of the picture itself, in pixels.
        let size: NSSize
        /// Nil while a picture that was dropped to save memory is loading again.
        let image: NSImage?
    }

    /// Called with the path when a preview is ready.
    var onLoad: ((String) -> Void)?

    private let box: NSSize
    private let queue = OperationQueue()
    private let images: NSCache<NSString, NSImage>
    /// What the last call of `load` asked for. While memory is short the cache drops even new images,
    /// and the ones on screen would be loaded over and over.
    private var needed: Set<String> = []
    private var neededImages: [String: NSImage] = [:]
    private var sizes: [String: NSSize] = [:]
    private var failed: Set<String> = []
    private var loading: [String: Operation] = [:]

    init(fitting box: NSSize, cache: NSCache<NSString, NSImage> = NSCache()) {
        self.box = box
        images = cache
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        images.totalCostLimit = 24 * 1024 * 1024
    }

    func preview(at path: String) -> Preview? {
        sizes[path].map { Preview(size: $0, image: neededImages[path] ?? images.object(forKey: path as NSString)) }
    }

    /// Loads the previews needed now. Those still waiting from earlier calls are dropped, so that
    /// fast scrolling does not pile up work.
    func load(_ paths: [String]) {
        for (path, operation) in loading where !operation.isExecuting && !paths.contains(path) {
            operation.cancel()
            loading[path] = nil
        }
        needed = Set(paths)
        neededImages = paths.reduce(into: [:]) { $0[$1] = preview(at: $1)?.image }
        for path in paths where loading[path] == nil && !failed.contains(path) && neededImages[path] == nil {
            let operation = BlockOperation()
            operation.addExecutionBlock { [weak self, weak operation, box] in
                let loaded = autoreleasepool { () -> (size: NSSize, image: CGImage)? in
                    guard let file = ImageFile(url: URL(fileURLWithPath: path)) else { return nil }
                    return file.thumbnail(fitting: box).map { (file.size, $0) }
                }
                DispatchQueue.main.async {
                    guard let self, let operation, self.loading[path] === operation else { return }
                    self.finish(path, size: loaded?.size, image: loaded?.image)
                }
            }
            loading[path] = operation
            queue.addOperation(operation)
        }
    }

    /// Gives files that could not be shown another chance.
    func retryFailed() {
        failed.removeAll()
    }

    func clear() {
        queue.cancelAllOperations()
        loading.removeAll()
        failed.removeAll()
        sizes.removeAll()
        images.removeAllObjects()
        needed.removeAll()
        neededImages.removeAll()
    }

    private func finish(_ path: String, size: NSSize?, image: CGImage?) {
        loading[path] = nil
        guard let size, let image else {
            failed.insert(path)
            return
        }
        sizes[path] = size
        let preview = NSImage(cgImage: image, size: size)
        images.setObject(preview, forKey: path as NSString, cost: image.bytesPerRow * image.height)
        if needed.contains(path) { neededImages[path] = preview }
        onLoad?(path)
    }
}
