import AppKit
import ImageIO
import UniformTypeIdentifiers

/// An image file. Its content decides, because files from WeChat or QQ may have the wrong
/// extension or none.
public struct ImageFile {
    /// Larger pictures could take several seconds and hundreds of megabytes to read.
    static let maxPreviewPixels = 120_000_000
    static let maxPastedPixels = 64_000_000

    private static let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary

    /// In pixels, the way the picture is meant to be seen.
    public let size: CGSize

    private let url: URL
    private let source: CGImageSource
    private let type: UTType
    private let properties: [CFString: Any]
    private let isRotated: Bool

    /// Nil if the file is not an image or cannot be read.
    public init?(url: URL) {
        var info = stat()
        // Opening a pipe would wait forever, and reading a file that is only in the cloud downloads it.
        guard stat(url.path, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG,
              info.st_flags & UInt32(SF_DATALESS) == 0,
              let source = CGImageSourceCreateWithURL(url as CFURL, Self.sourceOptions),
              let identifier = CGImageSourceGetType(source) as String?,
              // ImageIO also reads PDF.
              let type = UTType(identifier), type.conforms(to: .image),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, Self.sourceOptions) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0
        else { return nil }

        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        self.url = url
        self.source = source
        self.type = type
        self.properties = properties
        isRotated = orientation != 1
        size = orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    private var pixelCount: Int { Int(size.width) * Int(size.height) }

    /// A small copy for a Retina display that fills `box` at most. Nil if the picture is damaged.
    public func thumbnail(fitting box: CGSize) -> CGImage? {
        guard pixelCount <= Self.maxPreviewPixels else { return nil }
        let scale = min(1, 2 * min(box.width / size.width, box.height / size.height))
        return upright(maxPixelSize: max(1, Int((max(size.width, size.height) * scale).rounded(.up))))
    }

    private func upright(maxPixelSize: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            // The thumbnail stored in a photo may be small or outdated.
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    /// Adds the picture to the item that already holds the file.
    ///
    /// One item with two types means one thing in two forms, so an app takes either. The file comes
    /// first because apps that go by the order of types should keep getting it. PNG is enough:
    /// AppKit offers TIFF to other apps by itself.
    func addPicture(to pasteboard: NSPasteboard) {
        // A still picture, or the TIFF that AppKit derives from a GIF, could replace an animation.
        guard CGImageSourceGetCount(source) == 1, pixelCount <= Self.maxPastedPixels else { return }
        if type == .png, !isRotated {
            guard let data = try? Data(contentsOf: url) else { return }
            pasteboard.setData(data, forType: .png)
        } else {
            // Converting a photo can take a second, and most apps take the file.
            pasteboard.addTypes([.png], owner: PNGProvider(file: self))
        }
    }

    fileprivate func pngData() -> Data? {
        let image = isRotated
            ? upright(maxPixelSize: Int(max(size.width, size.height)))
            : CGImageSourceCreateImageAtIndex(source, 0, Self.sourceOptions)
        let data = NSMutableData()
        guard let image,
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        let resolution = properties.filter { [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight].contains($0.key) }
        CGImageDestinationAddImage(destination, image, resolution as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

/// Converts the picture when an app asks for it. The pasteboard keeps it until its content changes.
private final class PNGProvider: NSObject {
    private let file: ImageFile

    init(file: ImageFile) {
        self.file = file
    }

    @objc func pasteboard(_ pasteboard: NSPasteboard, provideDataForType type: NSPasteboard.PasteboardType) {
        if let data = autoreleasepool(invoking: file.pngData) {
            pasteboard.setData(data, forType: type)
        }
    }
}
