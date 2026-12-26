import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageCodec {
    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        var hex = String()
        hex.reserveCapacity(64)
        for byte in digest {
            hex.append(String(format: "%02x", byte))
        }
        return hex
    }

    public static func encodePNGData(from cgImage: CGImage, dpiScale: CGFloat = 2.0) -> Data? {
        autoreleasepool {
            let safeScale = sanitizedDPIScale(dpiScale)
            let dpi = 72.0 * safeScale
            let mutableData = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                mutableData,
                UTType.png.identifier as CFString,
                1,
                nil
            ) else {
                return nil
            }
            let properties: [CFString: Any] = [
                kCGImagePropertyDPIWidth: dpi,
                kCGImagePropertyDPIHeight: dpi
            ]
            CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                return nil
            }
            return mutableData as Data
        }
    }

    public static func encodeJPEGThumbnailData(
        from imageData: Data,
        maxPixelSize: Int = 360,
        quality: CGFloat = 0.72
    ) -> Data? {
        autoreleasepool {
            let sourceOptions: [CFString: Any] = [
                kCGImageSourceShouldCache: false
            ]
            guard let source = CGImageSourceCreateWithData(
                imageData as CFData,
                sourceOptions as CFDictionary
            ) else {
                return nil
            }
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize),
                kCGImageSourceShouldCache: false
            ]
            guard let thumbCG = CGImageSourceCreateThumbnailAtIndex(
                source,
                0,
                thumbOptions as CFDictionary
            ) else {
                return nil
            }
            return encodeJPEGData(from: thumbCG, quality: quality)
        }
    }

    public static func encodeJPEGData(from cgImage: CGImage, quality: CGFloat = 0.72) -> Data? {
        autoreleasepool {
            let mutableData = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(
                mutableData,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else {
                return nil
            }
            let properties: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: max(0.1, min(quality, 1.0))
            ]
            CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                return nil
            }
            return mutableData as Data
        }
    }

    public static func decodeCGImageAndDPIScale(from data: Data) -> (image: CGImage, dpiScale: CGFloat)? {
        autoreleasepool {
            let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            let scale = extractDPIScale(from: source)
            return (cgImage, scale)
        }
    }

    public static func loadCGImage(at url: URL) -> CGImage? {
        autoreleasepool {
            let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else {
                return nil
            }
            return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary)
        }
    }

    public static func imagePixelSize(at url: URL) -> (width: Int, height: Int)? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, options as CFDictionary) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0,
              height > 0 else {
            return nil
        }
        return (width, height)
    }

    public static func extractDPIScale(from source: CGImageSource) -> CGFloat {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return 1.0
        }
        let dpiWidth = (props[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue
        let dpiHeight = (props[kCGImagePropertyDPIHeight] as? NSNumber)?.doubleValue
        if let dpi = dpiWidth ?? dpiHeight, dpi > 1.0 {
            return sanitizedDPIScale(CGFloat(dpi / 72.0))
        }
        return 1.0
    }

    public static func sanitizedDPIScale(_ raw: CGFloat) -> CGFloat {
        guard raw.isFinite, raw > 0.25 else { return 1.0 }
        if abs(raw - 1.0) < 0.08 { return 1.0 }
        if abs(raw - 2.0) < 0.08 { return 2.0 }
        if abs(raw - 3.0) < 0.08 { return 3.0 }
        return max(1.0, min(raw, 4.0))
    }

    public static func makeNSImage(from cgImage: CGImage, dpiScale: CGFloat) -> NSImage {
        let scale = max(1.0, sanitizedDPIScale(dpiScale))
        let size = NSSize(
            width: CGFloat(cgImage.width) / scale,
            height: CGFloat(cgImage.height) / scale
        )
        return NSImage(cgImage: cgImage, size: size)
    }

    @discardableResult
    public static func savePNGCopy(
        cgImage: CGImage,
        dpiScale: CGFloat = 2.0,
        directoryPath: String
    ) -> URL? {
        guard let pngData = encodePNGData(from: cgImage, dpiScale: dpiScale) else {
            return nil
        }
        let expanded = NSString(string: directoryPath).expandingTildeInPath
        let dirURL = URL(fileURLWithPath: expanded, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let baseName = "ClipPin_\(formatter.string(from: Date()))"

        var targetURL = dirURL.appendingPathComponent("\(baseName).png")
        var suffix = 2
        while FileManager.default.fileExists(atPath: targetURL.path) {
            targetURL = dirURL.appendingPathComponent("\(baseName)-\(suffix).png")
            suffix += 1
        }
        do {
            try pngData.write(to: targetURL, options: .atomic)
            return targetURL
        } catch {
            return nil
        }
    }
}
