import CoreGraphics
import Foundation
import Testing
@testable import ClipPinCore

struct AppIconStyleTests {
    @Test func preferencesSurviveRelaunchAndIgnoreUnknownStyles() throws {
        let name = "ClipPin.IconTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(userDefaults: defaults)
        #expect(settings.appIconStyle == .porcelain)
        #expect(!settings.colorMenuBarIcon)
        for style in AppIconStyle.allCases {
            settings.appIconStyle = style
            settings.colorMenuBarIcon.toggle()
            let reopened = AppSettings(userDefaults: defaults)
            #expect(reopened.appIconStyle == style)
            #expect(reopened.colorMenuBarIcon == settings.colorMenuBarIcon)
        }
        defaults.set("unknown", forKey: AppIconStyle.defaultsKey)
        #expect(AppSettings(userDefaults: defaults).appIconStyle == .porcelain)
    }

    @Test func allIconSizesRenderWithTheSameSilhouette() throws {
        for pixels in [16, 32, 64, 128, 256, 512, 1024] {
            let images = try AppIconStyle.allCases.map { style in
                try #require(style.render(pixels: pixels))
            }
            var colors = Set<[UInt8]>()
            for image in images {
                #expect(image.width == pixels)
                #expect(image.height == pixels)
                let data = try #require(image.dataProvider?.data)
                let bytes = try #require(CFDataGetBytePtr(data))
                #expect(bytes[3] == 0)
                let center = (pixels / 2) * image.bytesPerRow + (pixels / 2) * 4
                #expect(bytes[center + 3] == 255)
                colors.insert([bytes[center], bytes[center + 1], bytes[center + 2]])
            }
            #expect(colors.count == 3)
        }
    }
}
