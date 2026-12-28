import ApplicationServices
import Foundation

package enum ClipboardCaret {
    private static let timeout: Float = 0.05
    private static let markerRange = "AXSelectedTextMarkerRange"
    private static let attributes = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXSelectedTextRangeAttribute, kAXEnabledAttribute,
        kAXIsEditableAttribute, "AXEditable", "AXEditableAncestor", kAXNumberOfCharactersAttribute,
        kAXPositionAttribute, kAXSizeAttribute, markerRange
    ]

    /// Electron may take time to expose the focused editor. Request it on activation,
    /// off the hotkey path. Repeated writes can restart Electron's delay.
    package static func prepareEditor(in process: pid_t) {
        guard AXIsProcessTrusted() else { return }
        let app = AXUIElementCreateApplication(process)
        let manual = "AXManualAccessibility" as CFString
        var writable = DarwinBoolean(false)
        guard AXUIElementSetMessagingTimeout(app, timeout) == .success,
              AXUIElementIsAttributeSettable(app, manual, &writable) == .success, writable.boolValue else { return }
        var enabled: CFTypeRef?
        AXUIElementCopyAttributeValue(app, manual, &enabled)
        if enabled as? Bool != true {
            AXUIElementSetAttributeValue(app, manual, kCFBooleanTrue)
        }
    }

    /// Read only the insertion range and its geometry, never the field's text.
    static func bounds(in process: pid_t) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }

        // Keep all requests on a short budget, including the rich-text fallbacks.
        let deadline = ProcessInfo.processInfo.systemUptime + 0.1
        let app = AXUIElementCreateApplication(process)
        var focus: CFTypeRef?
        guard AXUIElementSetMessagingTimeout(app, timeout) == .success,
              AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focus) == .success,
              let focus, CFGetTypeID(focus) == AXUIElementGetTypeID() else { return nil }
        let field = focus as! AXUIElement
        var results: CFArray?
        guard AXUIElementSetMessagingTimeout(field, timeout) == .success,
              AXUIElementCopyMultipleAttributeValues(field, attributes as CFArray, [], &results) == .success,
              let values = results as? [AnyObject], values.count == attributes.count else { return nil }
        // Unsupported individual attributes arrive as AXError values in an otherwise successful batch.
        let metadata = Dictionary(uniqueKeysWithValues: zip(attributes, values)).filter { _, value in
            !(value is NSNull) && (CFGetTypeID(value) != AXValueGetTypeID() || AXValueGetType(value as! AXValue) != .axError)
        }
        return resolve(in: metadata, valueIsWritable: canSetValue(field)) { name, parameter in
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            var result: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(
                field, name as CFString, parameter, &result
            ) == .success else { return nil }
            return result
        }
    }

    private static func canSetValue(_ field: AXUIElement) -> Bool {
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &writable) == .success
            && writable.boolValue
    }

    private static func isEditable(_ metadata: [String: AnyObject], valueIsWritable: () -> Bool) -> Bool {
        guard metadata[kAXSubroleAttribute] as? String != kAXSecureTextFieldSubrole,
              metadata[kAXEnabledAttribute] as? Bool != false else { return false }

        // A web editor may expose editability without allowing its entire value to be replaced.
        let editable = [kAXIsEditableAttribute, "AXEditable"].compactMap { metadata[$0] as? Bool }
        let hasEditableAncestor = metadata["AXEditableAncestor"].map { CFGetTypeID($0) == AXUIElementGetTypeID() } ?? false
        return !editable.contains(false) && (editable.contains(true) || hasEditableAncestor || valueIsWritable())
    }

    private static func decode<T>(_ value: AnyObject?, as type: AXValueType, into result: inout T) -> Bool {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        let axValue = value as! AXValue
        guard AXValueGetType(axValue) == type else { return false }
        return withUnsafeMutablePointer(to: &result) { AXValueGetValue(axValue, type, $0) }
    }

    private static func editorFrame(in metadata: [String: AnyObject]) -> CGRect? {
        var position = CGPoint.zero
        var size = CGSize.zero
        guard decode(metadata[kAXPositionAttribute], as: .cgPoint, into: &position),
              decode(metadata[kAXSizeAttribute], as: .cgSize, into: &size),
              position.x.isFinite, position.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: position, size: size)
    }

    static func resolve(
        in metadata: [String: AnyObject],
        valueIsWritable: @autoclosure () -> Bool,
        parameterized: (String, AnyObject) -> AnyObject?
    ) -> CGRect? {
        let selection = metadata[kAXSelectedTextRangeAttribute]
        var range = CFRange()
        if let selection {
            guard decode(selection, as: .cfRange, into: &range), range.location >= 0,
                  range.location != NSNotFound, range.length == 0 else { return nil }
        }
        let count = (metadata[kAXNumberOfCharactersAttribute] as? NSNumber)?.intValue
        let markers = metadata[markerRange]
        guard selection != nil || markers != nil || count == 0,
              isEditable(metadata, valueIsWritable: valueIsWritable) else { return nil }

        let frame = editorFrame(in: metadata)
        func bounds(_ name: String, _ parameter: AnyObject) -> CGRect? {
            var rect = CGRect.zero
            guard decode(parameterized(name, parameter), as: .cgRect, into: &rect),
                  rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.height.isFinite,
                  rect.size.height > 0, rect.size.width >= 0, rect.width <= max(4, rect.height) else { return nil }
            // NSTextView can report the first line one line-height above the editor.
            if let frame {
                let area = frame.insetBy(dx: -4, dy: -4)
                guard rect.size != frame.size, rect.midX >= area.minX, rect.midX <= area.maxX,
                      rect.maxY >= area.minY, rect.minY <= area.maxY else { return nil }
            }
            return rect
        }

        if let selection, let exact = bounds(kAXBoundsForRangeParameterizedAttribute, selection) {
            return exact
        }

        // A Chromium contenteditable can have a valid selection but no ordinary range bounds.
        if let markers {
            let length = parameterized("AXLengthForTextMarkerRange", markers) as? NSNumber
            if let length, length.intValue != 0 { return nil }
            if length != nil || selection != nil,
               let exact = bounds("AXBoundsForTextMarkerRange", markers) { return exact }
        }

        // Some editors only report bounds for non-empty ranges. Use the leading
        // edge of the next glyph, or the trailing edge of the last glyph at EOF.
        if selection != nil, range.location > 0 || (count ?? 0) > 0 {
            let usePrevious = range.location > 0 && (count == nil || range.location == count)
            var adjacent = CFRange(location: range.location - (usePrevious ? 1 : 0), length: 1)
            if let value = AXValueCreate(.cfRange, &adjacent),
               let glyph = bounds(kAXBoundsForRangeParameterizedAttribute, value) {
                return CGRect(x: usePrevious ? glyph.maxX : glyph.minX, y: glyph.minY, width: 0, height: glyph.height)
            }
        }

        // An empty chat composer can have no glyphs or marker geometry. Only
        // approximate the start of a known editable text control on its first line.
        guard let frame, range.location == 0, selection != nil || count == 0,
              let role = metadata[kAXRoleAttribute] as? String,
              role == kAXTextAreaRole || role == kAXTextFieldRole else { return nil }
        let inset = min(8, frame.width / 2)
        return CGRect(x: frame.minX + inset, y: frame.minY, width: 0, height: min(24, frame.height))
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
