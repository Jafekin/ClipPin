import ApplicationServices
import Foundation
import Testing
@testable import ClipPinClipboard

struct ClipboardCaretTests {
    private let editor = CGRect(x: 574, y: 965, width: 1080, height: 156)

    private func field(at offset: Int, count: Int) throws -> [String: AnyObject] {
        var range = CFRange(location: offset, length: 0)
        var position = editor.origin
        var size = editor.size
        return [
            kAXRoleAttribute: kAXTextAreaRole as NSString,
            kAXSelectedTextRangeAttribute: try #require(AXValueCreate(.cfRange, &range)),
            kAXNumberOfCharactersAttribute: NSNumber(value: count),
            kAXPositionAttribute: try #require(AXValueCreate(.cgPoint, &position)),
            kAXSizeAttribute: try #require(AXValueCreate(.cgSize, &size))
        ]
    }

    private func bounds(_ rect: CGRect) -> AXValue? {
        var copy = rect
        return AXValueCreate(.cgRect, &copy)
    }

    @Test func preferNativeInsertionBounds() throws {
        let caret = CGRect(x: 664, y: 998, width: 0, height: 20)
        var metadata = try field(at: 5, count: 8)
        metadata["AXSelectedTextMarkerRange"] = NSObject()
        let resolved = ClipboardCaret.resolve(in: metadata, valueIsWritable: true) { name, _ in
            #expect(name == kAXBoundsForRangeParameterizedAttribute)
            return bounds(caret)
        }
        #expect(resolved == caret)
    }

    @Test func chromiumRichTextUsesCollapsedMarkerRangeWhenOrdinaryBoundsFail() throws {
        let caret = CGRect(x: 716, y: 1010, width: 1, height: 22)
        let markers = NSObject()
        var metadata = try field(at: 5, count: 8)
        metadata["AXSelectedTextMarkerRange"] = markers
        metadata["AXEditable"] = true as NSNumber
        for direct in [bounds(.zero), bounds(editor), bounds(CGRect(x: 2, y: 9, width: 1, height: 20)), nil] {
            let result = ClipboardCaret.resolve(in: metadata, valueIsWritable: false) { name, parameter in
                switch name {
                case kAXBoundsForRangeParameterizedAttribute: return direct
                case "AXLengthForTextMarkerRange":
                    #expect(parameter === markers)
                    return 0 as NSNumber
                case "AXBoundsForTextMarkerRange":
                    #expect(parameter === markers)
                    return bounds(caret)
                default:
                    Issue.record("Unexpected AX request: \(name)")
                    return nil
                }
            }
            #expect(result == caret)
        }
    }

    @Test func markerOnlyNeedsProofOfAnInsertionPoint() throws {
        var metadata = try field(at: 0, count: 12)
        metadata[kAXSelectedTextRangeAttribute] = nil
        metadata["AXSelectedTextMarkerRange"] = NSObject()
        let caret = CGRect(x: 706, y: 980, width: 0, height: 18)
        for length: Int? in [0, 2, nil] {
            let result = ClipboardCaret.resolve(in: metadata, valueIsWritable: true) { name, _ in
                if name == "AXLengthForTextMarkerRange" { return length as NSNumber? }
                #expect(length == 0)
                return bounds(caret)
            }
            #expect(result == (length == 0 ? caret : nil))
        }
    }

    @Test func emptyChatOpensAtStartOfComposerInsteadOfFarEdge() throws {
        var metadata = try field(at: 0, count: 0)
        for missingRange in [false, true] {
            if missingRange { metadata[kAXSelectedTextRangeAttribute] = nil }
            let result = ClipboardCaret.resolve(in: metadata, valueIsWritable: true) { _, _ in bounds(editor) }
            let anchor = try #require(result)
            #expect(anchor.minX == editor.minX + 8)
            #expect(anchor.minY == editor.minY)
            let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
            let caret = try #require(ClipboardCaret.appKitRect(from: anchor, primaryTop: screen.maxY))
            let panel = try #require(ClipboardPanelPlacement.openingFrame(
                nearCaret: caret, size: CGSize(width: 440, height: 588), visibleFrames: [screen]
            ))
            #expect(panel.minX == anchor.minX + 12)
            #expect(panel.minY == screen.height - editor.minY + 12)
        }
    }

    @Test func inferCaretFromNextCharacterOrEndOfLineWithoutReadingText() throws {
        for offset in [2, 3] {
            let metadata = try field(at: offset, count: 3)
            let glyph = CGRect(x: 610, y: 980, width: 16, height: 20)
            let result = ClipboardCaret.resolve(in: metadata, valueIsWritable: true) { name, value in
                #expect(name == kAXBoundsForRangeParameterizedAttribute)
                var range = CFRange()
                #expect(AXValueGetValue(value as! AXValue, .cfRange, &range))
                if range.length == 0 { return nil }
                #expect(range.location == 2 && range.length == 1)
                return bounds(glyph)
            }
            #expect(result?.minX == (offset == 2 ? glyph.minX : glyph.maxX))
            #expect(result?.width == 0)
        }
    }

    @Test func fallbackDoesNotOverrideProtectedFieldsOrSelectedText() throws {
        var metadata = try field(at: 0, count: 0)
        metadata["AXSelectedTextMarkerRange"] = NSObject()
        var range = CFRange(location: 0, length: 3)
        let cases: [String: AnyObject] = [
            kAXSubroleAttribute: kAXSecureTextFieldSubrole as NSString,
            kAXEnabledAttribute: false as NSNumber,
            kAXIsEditableAttribute: false as NSNumber,
            kAXSelectedTextRangeAttribute: try #require(AXValueCreate(.cfRange, &range))
        ]
        for (key, value) in cases {
            var restricted = metadata
            restricted[key] = value
            let result = ClipboardCaret.resolve(in: restricted, valueIsWritable: true) { _, _ in
                Issue.record("Should reject the field before querying geometry")
                return nil
            }
            #expect(result == nil)
        }
        let readOnly = ClipboardCaret.resolve(in: metadata, valueIsWritable: false) { _, _ in nil }
        #expect(readOnly == nil)
        let unknown = ClipboardCaret.resolve(in: try field(at: 2, count: 3), valueIsWritable: true) { _, _ in nil }
        #expect(unknown == nil)
    }
}
