import AppKit
import Testing
@testable import ClipPinAnnotation
@testable import ClipPinPinning

struct PinDragOutTests {
    // In a process of its own, because AppKit can hang when several threads use pasteboards at once.
    @Test("An image pin is dragged out as one file")
    func imagePin() async {
        await #expect(processExitsWith: .success) {
            try await MainActor.run {
                _ = NSApplication.shared
                let image = try #require(CGContext(
                    data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )?.makeImage())
                let pin = PinPanelController(
                    payload: .image(
                        baseImage: image, dpiScale: 1, document: AnnotationDocument(), storedImageRelPath: nil
                    ),
                    initialFrame: CGRect(x: 100, y: 100, width: 60, height: 40), initialZoom: 1, initialOpacity: 1,
                    onClose: { _, _ in }, onStateChanged: {}, onToggleAllVisibility: {}
                )
                let item = try #require(pin.dragOutItem(for: image))
                let pasteboard = NSPasteboard.withUniqueName()
                defer { pasteboard.releaseGlobally() }
                pasteboard.clearContents()
                #expect(pasteboard.writeObjects([item]))

                let png = try #require(pasteboard.data(forType: .png))
                // An app that takes files and images must not get both.
                let found = pasteboard.readObjects(forClasses: [NSURL.self, NSImage.self]) ?? []
                #expect(found.count == 1)
                let file = try #require(found.first as? URL)
                defer { try? FileManager.default.removeItem(at: file) }
                #expect(try Data(contentsOf: file) == png)
            }
        }
    }
}
