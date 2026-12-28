import ApplicationServices
import Foundation

enum ClipboardCaret {
    /// Read only the insertion range and its geometry, never the field's text.
    static func bounds(in process: pid_t) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }

        // The panel opens synchronously. Limit messaging to these two objects
        // so a stalled editor won't leave the hotkey waiting on the default timeout.
        let timeout: Float = 0.05
        let app = AXUIElementCreateApplication(process)
        var focus: CFTypeRef?
        guard AXUIElementSetMessagingTimeout(app, timeout) == .success,
              AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focus) == .success,
              let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() else { return nil }
        let field = focus as! AXUIElement
        var attributes: CFArray?
        let names = [
            kAXSubroleAttribute, kAXSelectedTextRangeAttribute, kAXEnabledAttribute,
            kAXIsEditableAttribute, "AXEditable", "AXEditableAncestor"
        ]
        guard AXUIElementSetMessagingTimeout(field, timeout) == .success,
              AXUIElementCopyMultipleAttributeValues(field, names as CFArray, [], &attributes) == .success,
              let values = attributes as? [AnyObject], values.count == names.count else { return nil }
        let metadata = Dictionary(uniqueKeysWithValues: zip(names, values))
        guard let selection = insertionPoint(in: metadata, valueIsWritable: canSetValue(field)) else { return nil }

        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            field, kAXBoundsForRangeParameterizedAttribute as CFString, selection, &result
        ) == .success, let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var bounds = CGRect.zero
        guard AXValueGetValue(result as! AXValue, .cgRect, &bounds) else { return nil }
        return bounds
    }

    private static func canSetValue(_ field: AXUIElement) -> Bool {
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &writable) == .success
            && writable.boolValue
    }

    static func insertionPoint(in metadata: [String: AnyObject], valueIsWritable: @autoclosure () -> Bool) -> AXValue? {
        guard metadata[kAXSubroleAttribute] as? String != kAXSecureTextFieldSubrole,
              metadata[kAXEnabledAttribute] as? Bool != false,
              let selection = metadata[kAXSelectedTextRangeAttribute],
              CFGetTypeID(selection) == AXValueGetTypeID() else { return nil }
        let value = selection as! AXValue
        var range = CFRange()
        guard AXValueGetValue(value, .cfRange, &range),
              range.location >= 0, range.location != NSNotFound, range.length == 0 else { return nil }

        // A web editor may expose editability without allowing its entire value to be replaced.
        let editable = [kAXIsEditableAttribute, "AXEditable"].compactMap { metadata[$0] as? Bool }
        let hasEditableAncestor = metadata["AXEditableAncestor"].map { CFGetTypeID($0) == AXUIElementGetTypeID() } ?? false
        guard !editable.contains(false), editable.contains(true) || hasEditableAncestor || valueIsWritable() else { return nil }
        return value
    }

    /// AX uses a top-left origin on the primary display, even for secondary displays.
    static func appKitRect(from bounds: CGRect, primaryTop: CGFloat) -> CGRect? {
        // A zero-width insertion point is valid. A zero-height one isn't.
        guard bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              bounds.size.width.isFinite, bounds.size.width >= 0,
              bounds.size.height.isFinite, bounds.size.height > 0 else { return nil }
        return CGRect(x: bounds.minX, y: primaryTop - bounds.maxY, width: bounds.width, height: bounds.height)
    }
}
