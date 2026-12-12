import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonApp

@Suite struct SweepJunkLocalizationTests {
    @Test func summaryAndItemDatesFollowAlternatingDisplayLanguages() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let chinese = try #require(Bundle(url: root.appendingPathComponent(
            "Resources/App/Localization/zh-Hans.lproj", isDirectory: true)))
        let english = try #require(Bundle(url: root.appendingPathComponent(
            "Resources/App/Localization/en.lproj", isDirectory: true)))
        let date = Date().addingTimeInterval(-4.25 * 60 * 60)
        let item = SweepJunkItem(
            url: URL(fileURLWithPath: "/Library/Caches/Halcyon Test"),
            name: "Halcyon Test", ruleID: "test.cache", category: .userCaches,
            group: .applicationCaches, risk: .safe, disposition: .trash,
            usage: nil, itemCount: 1, modified: date, owner: nil,
            detail: "Cache detail", availability: .ready)

        // The app language can differ from the region used for number and date formatting.
        // Switch back as well as forward in the same process to catch cached language choices.
        let passes: [(bundle: Bundle, formatting: Locale, expected: String, unexpected: String)] = [
            (chinese, Locale(identifier: "en_US"), "小时", "hour"),
            (english, Locale(identifier: "zh_Hans_CN"), "hour", "小时"),
            (chinese, Locale(identifier: "en_US"), "小时", "hour"),
            (english, Locale(identifier: "zh_Hans_CN"), "hour", "小时"),
        ]
        for pass in passes {
            let locale = SweepFormat.pluralLocale(for: pass.bundle, formattingLocale: pass.formatting)
            let summaryDate = try #require(SweepJunkFormat.relativeDate(date, locale: locale))
            let metadata = SweepJunkFormat.itemMetadata(for: item, locale: locale)

            #expect(summaryDate.contains(pass.expected))
            #expect(!summaryDate.contains(pass.unexpected))
            #expect(metadata == "/Library/Caches/Halcyon Test · Cache detail · \(summaryDate)")
        }
    }

    @Test func missingItemDateDoesNotAddAPlaceholder() {
        let locale = Locale(identifier: "zh-Hans")
        let item = SweepJunkItem(
            url: URL(fileURLWithPath: "/Library/Caches/Halcyon Test"),
            name: "Halcyon Test", ruleID: "test.cache", category: .userCaches,
            group: .applicationCaches, risk: .safe, disposition: .trash,
            usage: nil, itemCount: 1, modified: nil, owner: nil,
            detail: nil, availability: .ready)

        #expect(SweepJunkFormat.relativeDate(nil, locale: locale) == nil)
        #expect(SweepJunkFormat.itemMetadata(for: item, locale: locale) == "/Library/Caches/Halcyon Test")
    }
}
