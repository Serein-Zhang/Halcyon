import Foundation
import ObjectiveC
import Testing

/// The language an offscreen snapshot pass renders in.
///
/// Why a plain `swift test` run draws only Chinese: the app looks every string up in
/// `Bundle.main` (SwiftUI `Text` with a `LocalizedStringKey` and `String(localized:)` both
/// default to it). `Halcyon.app` gets its `.lproj` folders from `Scripts/build/build-app.sh`;
/// `Package.swift` declares no resources for any target, and under `swift test` `Bundle.main` is
/// the toolchain's test runner, which has no localizations at all. Every lookup misses and falls
/// back to its key, the Chinese source text, whatever the preferred languages or a `locale`
/// environment value say.
///
/// `.english` answers those lookups from `Resources/App/Localization/en.lproj` while a pass
/// runs, which is what the built app does when English is the preferred language. The switch is
/// process-wide and some text is resolved once and cached (`HelpContent.shared`, `static let`
/// messages), so an English pass runs in a `swift test` process of its own; see
/// `EnglishUISnapshots`. Number and date formats follow the runner's own locale in both
/// languages, as they do in the app.
enum SnapshotLanguage: String, CaseIterable, Sendable {
    /// The source language: lookups fall back to their keys, so nothing is replaced.
    case chinese = "zh-Hans"
    case english = "en"

    static let environmentKey = "HALCYON_UI_SNAPSHOT_LANGUAGE"

    /// `HALCYON_UI_SNAPSHOT_LANGUAGE`, or Chinese when it is unset or empty. Any other value fails
    /// the pass instead of quietly rendering Chinese.
    static func requested(
        from environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> SnapshotLanguage {
        guard let value = environment[environmentKey], !value.isEmpty else { return .chinese }
        return try #require(
            SnapshotLanguage(rawValue: value),
            "\(environmentKey) must be one of: \(allCases.map(\.rawValue).joined(separator: ", "))")
    }

    /// Runs `body` with `Bundle.main` answering string lookups in this language.
    @MainActor
    func rendering<Result>(_ body: () throws -> Result) throws -> Result {
        let restore = try LocalizedMainBundle.answer(in: self)
        defer { restore() }
        return try body()
    }

    /// Runs `body` with `Bundle.main` answering string lookups in this language.
    @MainActor
    func rendering<Result>(_ body: () async throws -> Result) async throws -> Result {
        let restore = try LocalizedMainBundle.answer(in: self)
        defer { restore() }
        return try await body()
    }

    /// This language's table in the repository; nil for the source language.
    fileprivate var table: URL? {
        guard self != .chinese else { return nil }
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/App/Localization/\(rawValue).lproj", isDirectory: true)
    }
}

/// `Bundle.main`'s class while a pass renders in another language. Foundation and SwiftUI reach
/// the strings table through several `NSBundle` entry points, private ones included; each one
/// answers from the language's table, and every other bundle method is inherited unchanged.
private final class LocalizedMainBundle: Bundle, @unchecked Sendable {
    nonisolated(unsafe) private static var table: Bundle?
    nonisolated(unsafe) private static var entryPointsInstalled = false

    override var preferredLocalizations: [String] {
        guard let table = Self.table else { return super.preferredLocalizations }
        return [table.bundleURL.deletingPathExtension().lastPathComponent]
    }

    /// Switches `Bundle.main` to `language` and returns the closure that switches it back.
    /// Nested passes restore whatever class and table the enclosing pass had installed.
    @MainActor
    static func answer(in language: SnapshotLanguage) throws -> () -> Void {
        guard let url = language.table else { return {} }
        let strings = url.appendingPathComponent("Localizable.strings")
        try #require(
            FileManager.default.fileExists(atPath: strings.path), "missing \(strings.path)")
        let bundle: Bundle? = Bundle(url: url)
        let replacement = try #require(bundle)
        installEntryPoints()
        let previousTable = table
        let previousClass: AnyClass = try #require(object_getClass(Bundle.main))
        table = replacement
        object_setClass(Bundle.main, LocalizedMainBundle.self)
        let restore = {
            object_setClass(Bundle.main, previousClass)
            table = previousTable
        }
        // A pass that silently fell back to the Chinese keys would look like a finished
        // walkthrough, so prove both lookup paths the app uses reach the table.
        let probe = replacement.localizedString(forKey: "概览", value: nil, table: nil)
        guard probe != "概览", String(localized: "概览") == probe,
            Bundle.main.localizedString(forKey: "概览", value: nil, table: nil) == probe
        else {
            restore()
            throw SnapshotLanguageError.lookupNotRedirected(language)
        }
        return restore
    }

    private static func lookup(_ key: NSString?, _ value: NSString?, _ tableName: NSString?)
        -> NSString
    {
        guard let key else { return value ?? "" }
        guard let table else { return value ?? key }
        return table.localizedString(
            forKey: key as String, value: value as String?, table: tableName as String?) as NSString
    }

    /// The table bundle's own `-localizedAttributedStringForKey:value:table:` (not imported into
    /// Swift), so Markdown in English values is parsed exactly as the built app parses it.
    private static func attributedLookup(
        _ key: NSString?, _ value: NSString?, _ tableName: NSString?
    ) -> NSAttributedString {
        let selector = NSSelectorFromString("localizedAttributedStringForKey:value:table:")
        guard let key, let table, let implementation = table.method(for: selector) else {
            return NSAttributedString(string: lookup(key, value, tableName) as String)
        }
        typealias Function = @convention(c) (
            AnyObject, Selector, NSString, NSString?, NSString?
        ) -> NSAttributedString
        return unsafeBitCast(implementation, to: Function.self)(
            table, selector, key, value, tableName)
    }

    /// Selectors and signatures as `class_copyMethodList(NSBundle.self)` reports them; the `^@`
    /// out-parameters stay raw pointers so ARC never touches them.
    private static func installEntryPoints() {
        guard !entryPointsInstalled else { return }
        entryPointsInstalled = true
        typealias Plain = @convention(block) (AnyObject, NSString?, NSString?, NSString?) -> NSString
        typealias OneObject = @convention(block) (
            AnyObject, NSString?, NSString?, NSString?, AnyObject?
        ) -> NSString
        typealias Markdown = @convention(block) (
            AnyObject, NSString?, NSString?, NSString?, AnyObject?, UnsafeMutableRawPointer?, ObjCBool
        ) -> NSString
        typealias Uncached = @convention(block) (
            AnyObject, NSString?, NSString?, NSString?, AnyObject?, UnsafeMutableRawPointer?,
            UnsafeMutableRawPointer?
        ) -> NSString
        typealias Attributed = @convention(block) (AnyObject, NSString?, NSString?, NSString?)
            -> NSAttributedString
        typealias AttributedOneObject = @convention(block) (
            AnyObject, NSString?, NSString?, NSString?, AnyObject?
        ) -> NSAttributedString
        let plain: Plain = { _, key, value, table in lookup(key, value, table) }
        let oneObject: OneObject = { _, key, value, table, _ in lookup(key, value, table) }
        let markdown: Markdown = { _, key, value, table, _, _, _ in lookup(key, value, table) }
        let uncached: Uncached = { _, key, value, table, _, _, _ in lookup(key, value, table) }
        let attributed: Attributed = { _, key, value, table in
            attributedLookup(key, value, table)
        }
        let attributedOneObject: AttributedOneObject = { _, key, value, table, _ in
            attributedLookup(key, value, table)
        }
        let entries: [(String, AnyObject)] = [
            ("localizedStringForKey:value:table:", plain as AnyObject),
            ("localizedStringForKey:value:table:localization:", oneObject as AnyObject),
            ("localizedStringForKey:value:table:localizations:", oneObject as AnyObject),
            ("_localizedStringForKey:value:table:localizations:", oneObject as AnyObject),
            (
                "_localizedStringForKey:value:table:bundleLocalizations:localization:preventMarkdownParsing:",
                markdown as AnyObject
            ),
            (
                "_localizedStringNoCacheNoMarkdownParsingForKey:value:table:bundleLocalizations:localization:formatSpecifierConfiguration:",
                uncached as AnyObject
            ),
            ("localizedAttributedStringForKey:value:table:", attributed as AnyObject),
            (
                "localizedAttributedStringForKey:value:table:localization:",
                attributedOneObject as AnyObject
            ),
        ]
        for (name, block) in entries {
            let selector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(Bundle.self, selector) else { continue }
            class_replaceMethod(
                LocalizedMainBundle.self, selector, imp_implementationWithBlock(block),
                method_getTypeEncoding(method))
        }
    }
}

enum SnapshotLanguageError: Error, CustomStringConvertible {
    case lookupNotRedirected(SnapshotLanguage)

    var description: String {
        switch self {
        case .lookupNotRedirected(let language):
            "Bundle.main lookups did not reach the \(language.rawValue) table; the pass would render Chinese."
        }
    }
}
