import Foundation
import Testing

@testable import HalcyonApp

@Suite struct SweepLocalizationTests {
    @Test func englishCountMessagesUseSingularAndPluralForms() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try #require(Bundle(url: root.appendingPathComponent(
            "Resources/App/Localization/en.lproj", isDirectory: true)))
        #expect(bundle.url(forResource: "Localizable", withExtension: "stringsdict") != nil)
        let title = "Caches"
        let size = "10 GB"

        for formattingLocale in [Locale(identifier: "en"), Locale(identifier: "zh-Hans")] {
            let locale = SweepFormat.pluralLocale(for: bundle, formattingLocale: formattingLocale)
            for (count, noun) in [(1, "location"), (2, "locations")] {
                #expect(String(localized: "\(count) 处位置", bundle: bundle, locale: locale) == "\(count) \(noun)")
                #expect(String(localized: "\(title)，\(count) 处位置，\(size)", bundle: bundle, locale: locale)
                    == "Caches, \(count) \(noun), 10 GB")
                #expect(String(localized: "\(title) · \(size) · \(count) 处位置", bundle: bundle, locale: locale)
                    == "Caches · 10 GB · \(count) \(noun)")
            }
            for (completed, unfinished, expected) in [
                (1, 2, "Moved 1 item to the Trash; 2 items not completed"),
                (2, 1, "Moved 2 items to the Trash; 1 item not completed"),
            ] {
                #expect(String(localized: "已移入废纸篓 \(completed) 项，\(unfinished) 项未完成", bundle: bundle, locale: locale) == expected)
                let completedNoun = completed == 1 ? "item" : "items"
                let unfinishedNoun = unfinished == 1 ? "item" : "items"
                #expect(String(localized: "直接删除完成 \(completed) 项，\(unfinished) 项未完成", bundle: bundle, locale: locale)
                    == "Permanently deleted \(completed) \(completedNoun); \(unfinished) \(unfinishedNoun) could not be deleted")
                #expect(String(localized: "已恢复 \(completed) 项，\(unfinished) 项未完成", bundle: bundle, locale: locale)
                    == "Restored \(completed) \(completedNoun); \(unfinished) \(unfinishedNoun) not completed")
                #expect(String(localized: "已完成 \(completed) 项，\(unfinished) 项未完成", bundle: bundle, locale: locale)
                    == "Completed \(completed) \(completedNoun); \(unfinished) \(unfinishedNoun) not completed")
            }
            let denied = 1, unreadable = 2, skipped = 3
            #expect(String(localized: "权限拒绝 \(denied) 处 · 其他不可读 \(unreadable) 处 · 跳过挂载点 \(skipped) 处", bundle: bundle, locale: locale)
                == "1 location denied · 2 other unreadable locations · 3 mount points skipped")
            #expect(String(localized: "\(title) \(denied) / \(unreadable)", bundle: bundle, locale: locale)
                == "Caches 1 / 2")
        }
        let formattingLocale = Locale(identifier: "ar_EG")
        let locale = SweepFormat.pluralLocale(for: bundle, formattingLocale: formattingLocale)
        let count = 1_234_567
        let formattedCount = String(format: "%lld", locale: formattingLocale, count)
        #expect(String(localized: "\(count) 处位置", bundle: bundle, locale: locale) == "\(formattedCount) locations")
        let chineseBundle = try #require(Bundle(url: root.appendingPathComponent(
            "Resources/App/Localization/zh-Hans.lproj", isDirectory: true)))
        let chineseLocale = SweepFormat.pluralLocale(
            for: chineseBundle, formattingLocale: Locale(identifier: "en_US"))
        for count in [1, 2] {
            #expect(String(localized: "\(count) 处位置", bundle: chineseBundle, locale: chineseLocale)
                == "\(count) 处位置")
        }
    }

    // Bundle.main is changed process-wide, so run this only in an isolated filtered test process.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_PLURAL_SNAPSHOT_TEST"] == "1"))
    @MainActor func englishSnapshotUsesPluralRules() throws {
        try SnapshotLanguage.english.rendering {
            let locale = SweepFormat.pluralLocale(formattingLocale: Locale(identifier: "zh-Hans"))
            let title = "Caches", size = "10 GB", count = 1, unfinished = 2
            #expect(String(localized: "\(count) 处位置", locale: locale) == "1 location")
            #expect(String(localized: "\(title)，\(count) 处位置，\(size)", locale: locale)
                == "Caches, 1 location, 10 GB")
            #expect(String(localized: "已移入废纸篓 \(count) 项，\(unfinished) 项未完成", locale: locale)
                == "Moved 1 item to the Trash; 2 items not completed")
        }
    }
}
