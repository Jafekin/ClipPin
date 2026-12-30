import Carbon.HIToolbox
import CoreGraphics
import Foundation

public enum ClipboardContentType: String, Codable, Sendable {
    case text
    case image
    case file
}

public struct ClipboardItemRecord: Identifiable, Equatable, Codable, Sendable {
    public var id: Int64
    public var contentType: ClipboardContentType
    public var textContent: String?
    public var ocrText: String?
    public var contentHash: String
    public var imageRelPath: String?
    public var thumbRelPath: String?
    public var imageWidth: Int
    public var imageHeight: Int
    public var byteSize: Int
    public var dpiScale: Double
    public var sourceAppBundleID: String?
    public var sourceAppName: String?
    public var firstCopiedAt: Date
    public var lastCopiedAt: Date
    public var copyCount: Int
    public var isPinned: Bool

    public var sourceApp: SourceAppInfo? {
        let info = SourceAppInfo(bundleID: sourceAppBundleID, name: sourceAppName)
        return info.isEmpty ? nil : info
    }

    public init(
        id: Int64 = 0,
        contentType: ClipboardContentType = .text,
        textContent: String? = nil,
        ocrText: String? = nil,
        contentHash: String = "",
        imageRelPath: String? = nil,
        thumbRelPath: String? = nil,
        imageWidth: Int = 0,
        imageHeight: Int = 0,
        byteSize: Int = 0,
        dpiScale: Double = 1.0,
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil,
        firstCopiedAt: Date = Date(),
        lastCopiedAt: Date = Date(),
        copyCount: Int = 1,
        isPinned: Bool = false
    ) {
        self.id = id
        self.contentType = contentType
        self.textContent = textContent
        self.ocrText = ocrText
        self.contentHash = contentHash
        self.imageRelPath = imageRelPath
        self.thumbRelPath = thumbRelPath
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.byteSize = byteSize
        self.dpiScale = dpiScale
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
        self.firstCopiedAt = firstCopiedAt
        self.lastCopiedAt = lastCopiedAt
        self.copyCount = copyCount
        self.isPinned = isPinned
    }
}

public struct ClosedPinRecord: Identifiable, Equatable, Codable, Sendable {
    public var id: Int64
    public var isTextPin: Bool
    public var textContent: String?
    public var imageRelPath: String?
    public var annotationJSON: Data?
    public var frameOriginX: Double
    public var frameOriginY: Double
    public var frameWidth: Double
    public var frameHeight: Double
    public var zoomScale: Double
    public var opacity: Double
    public var closedAt: Date
    public var sourceAppBundleID: String?
    public var sourceAppName: String?

    public var sourceApp: SourceAppInfo? {
        let info = SourceAppInfo(bundleID: sourceAppBundleID, name: sourceAppName)
        return info.isEmpty ? nil : info
    }

    public init(
        id: Int64 = 0,
        isTextPin: Bool = false,
        textContent: String? = nil,
        imageRelPath: String? = nil,
        annotationJSON: Data? = nil,
        frameOriginX: Double = 0,
        frameOriginY: Double = 0,
        frameWidth: Double = 0,
        frameHeight: Double = 0,
        zoomScale: Double = 1.0,
        opacity: Double = 1.0,
        closedAt: Date = Date(),
        sourceAppBundleID: String? = nil,
        sourceAppName: String? = nil
    ) {
        self.id = id
        self.isTextPin = isTextPin
        self.textContent = textContent
        self.imageRelPath = imageRelPath
        self.annotationJSON = annotationJSON
        self.frameOriginX = frameOriginX
        self.frameOriginY = frameOriginY
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.zoomScale = zoomScale
        self.opacity = opacity
        self.closedAt = closedAt
        self.sourceAppBundleID = sourceAppBundleID
        self.sourceAppName = sourceAppName
    }
}

public struct RecognizedTextBlock: Equatable, Codable, Sendable {
    public var text: String
    /// Normalized Vision bounding box with origin at bottom-left in 0...1.
    public var normalizedRect: CGRect

    public init(text: String, normalizedRect: CGRect) {
        self.text = text
        self.normalizedRect = normalizedRect
    }
}

public struct OCRAnalysisResult: Equatable, Sendable {
    public var blocks: [RecognizedTextBlock]
    public var qrPayloads: [String]
    public var fullText: String

    public init(
        blocks: [RecognizedTextBlock] = [],
        qrPayloads: [String] = [],
        fullText: String = ""
    ) {
        self.blocks = blocks
        self.qrPayloads = qrPayloads
        self.fullText = fullText
    }
}

public enum HotkeyAction: String, CaseIterable, Codable, Sendable {
    case screenshotEdit
    case screenshotCopy
    case pinFromClipboard
    case toggleClipboard
    case toggleAllPins

    public var localizedTitle: String {
        switch self {
        case .screenshotEdit:
            return "截图并编辑"
        case .screenshotCopy:
            return "截图并复制"
        case .pinFromClipboard:
            return "从剪贴板贴图"
        case .toggleClipboard:
            return "呼出剪贴板历史"
        case .toggleAllPins:
            return "显示/隐藏全部贴图"
        }
    }
}

public struct KeyCombo: Equatable, Codable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32
    public var displayString: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, displayString: String? = nil) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayString = displayString ?? KeyCombo.formatDisplayString(
            keyCode: keyCode,
            carbonModifiers: carbonModifiers
        )
    }

    public static func formatDisplayString(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        var result = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { result.append("⌃") }
        if (carbonModifiers & UInt32(optionKey)) != 0 { result.append("⌥") }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { result.append("⇧") }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { result.append("⌘") }
        if keyCode != modifiersOnlyCode {
            result.append(keyName(for: keyCode))
        }
        return result
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key\(keyCode)"
        }
    }
}

public enum HotkeyRegistrationState: Equatable, Sendable {
    case registered
    case conflict(reason: String)
    case disabled
}
