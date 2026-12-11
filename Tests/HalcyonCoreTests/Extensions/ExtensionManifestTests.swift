import Foundation
import HalcyonCore
import Testing

private struct InvalidManifestValue: Sendable {
    let field: String
    let json: String
}

private struct StringLimitCase: Sendable {
    let field: String
    let limit: Int
}

private struct LocaleSelectionCase: Sendable {
    let locale: ExtensionLocale
    let expectedName: String
    let expectedDescription: String
}

private enum ManifestFixtureError: Error {
    case invalidJSONValue
}

private func manifestData(
    overrides: [String: Any] = [:],
    removing fieldsToRemove: [String] = []
) throws -> Data {
    var fields: [String: Any] = [
        "schema": 1,
        "id": "sample.extension",
        "name": "Sample",
        "version": "1",
        "entry": "main.sh",
    ]
    for field in fieldsToRemove {
        fields.removeValue(forKey: field)
    }
    for (field, value) in overrides {
        fields[field] = value
    }
    return try JSONSerialization.data(withJSONObject: fields)
}

private func jsonValue(_ source: String) throws -> Any {
    guard let values = try JSONSerialization.jsonObject(with: Data("[\(source)]".utf8)) as? [Any],
        let value = values.first
    else {
        throw ManifestFixtureError.invalidJSONValue
    }
    return value
}

private func issueFields(
    from data: Data,
    locale: ExtensionLocale = .english
) -> [String]? {
    do {
        _ = try ExtensionManifest.decode(data, locale: locale)
        return nil
    } catch let error as ExtensionValidationError {
        return error.issues.map(\.field)
    } catch {
        Issue.record("Expected ExtensionValidationError, got \(error)")
        return nil
    }
}

@Test(arguments: ["{", "[]", "null", "42", "\"text\""])
func manifestRequiresAValidJSONObject(_ source: String) {
    let fields = issueFields(from: Data(source.utf8))
    #expect(fields?.contains("manifest.json") == true)
}

@Test func manifestDecodesEveryDeclaredField() throws {
    let manifest = try ExtensionManifest.decode(
        manifestData(overrides: [
            "id": "org.example.tool",
            "name": "Example Tool",
            "version": "1.2.3",
            "description": "A useful extension",
            "author": "Example Author",
            "entry": "bin/run.sh",
            "arguments": ["--once", "two words"],
            "interval": 5,
            "timeout": 60,
            "readings": true,
            "symbol": "thermometer",
            "futureField": ["ignored", 7, NSNull()],
        ]),
        locale: .english
    )

    #expect(manifest.schema == 1)
    #expect(manifest.id == "org.example.tool")
    #expect(manifest.name == "Example Tool")
    #expect(manifest.version == "1.2.3")
    #expect(manifest.description == "A useful extension")
    #expect(manifest.author == "Example Author")
    #expect(manifest.entry == "bin/run.sh")
    #expect(manifest.arguments == ["--once", "two words"])
    #expect(manifest.interval == 5)
    #expect(manifest.timeout == 60)
    #expect(manifest.readings)
    #expect(manifest.symbol == "thermometer")
}

@Test func manifestAppliesOptionalFieldDefaults() throws {
    let manifest = try ExtensionManifest.decode(manifestData(), locale: .english)

    #expect(manifest.description == nil)
    #expect(manifest.author == nil)
    #expect(manifest.arguments.isEmpty)
    #expect(manifest.interval == 60)
    #expect(manifest.timeout == 10)
    #expect(!manifest.readings)
    #expect(manifest.symbol == nil)
}

@Test(arguments: ["schema", "id", "name", "version", "entry"])
func manifestRequiresEveryRequiredField(_ field: String) throws {
    let data = try manifestData(removing: [field])
    #expect(issueFields(from: data)?.contains(field) == true)
}

@Test(arguments: [
    InvalidManifestValue(field: "schema", json: "true"),
    InvalidManifestValue(field: "schema", json: "\"1\""),
    InvalidManifestValue(field: "schema", json: "1.5"),
    InvalidManifestValue(field: "schema", json: "2"),
    InvalidManifestValue(field: "name", json: "null"),
    InvalidManifestValue(field: "name", json: "\"\""),
    InvalidManifestValue(field: "name", json: "[]"),
    InvalidManifestValue(field: "version", json: "7"),
    InvalidManifestValue(field: "version", json: "\"\""),
    InvalidManifestValue(field: "description", json: "7"),
    InvalidManifestValue(field: "description", json: "\"\""),
    InvalidManifestValue(field: "author", json: "7"),
    InvalidManifestValue(field: "entry", json: "7"),
    InvalidManifestValue(field: "arguments", json: "\"--once\""),
    InvalidManifestValue(field: "interval", json: "true"),
    InvalidManifestValue(field: "interval", json: "\"60\""),
    InvalidManifestValue(field: "interval", json: "1.5"),
    InvalidManifestValue(field: "interval", json: "1"),
    InvalidManifestValue(field: "interval", json: "4"),
    InvalidManifestValue(field: "interval", json: "86401"),
    InvalidManifestValue(field: "interval", json: "-1"),
    InvalidManifestValue(field: "timeout", json: "true"),
    InvalidManifestValue(field: "timeout", json: "\"10\""),
    InvalidManifestValue(field: "timeout", json: "1.5"),
    InvalidManifestValue(field: "timeout", json: "0"),
    InvalidManifestValue(field: "timeout", json: "61"),
    InvalidManifestValue(field: "readings", json: "\"true\""),
    InvalidManifestValue(field: "readings", json: "0"),
    InvalidManifestValue(field: "symbol", json: "7"),
])
private func manifestReportsInvalidFieldTypesAndValues(_ testCase: InvalidManifestValue) throws {
    let value = try jsonValue(testCase.json)
    let data = try manifestData(overrides: [testCase.field: value])
    #expect(issueFields(from: data)?.contains(testCase.field) == true)
}

@Test(arguments: ["", "Upper", "with_underscore", "-leading", "trailing-", "a--b", "a..b", "a.-b", "a-.b"])
func extensionIDMustMatchLowercaseSeparatedIdentifierGrammar(_ id: String) throws {
    let data = try manifestData(overrides: ["id": id])
    #expect(issueFields(from: data)?.contains("id") == true)
}

@Test(arguments: ["a", "9", "a-b", "a.b", "alpha-2.beta"])
func extensionIDAcceptsLowercaseAlphanumericComponents(_ id: String) throws {
    let manifest = try ExtensionManifest.decode(manifestData(overrides: ["id": id]), locale: .english)
    #expect(manifest.id == id)
}

@Test func extensionIDAcceptsOneHundredCharactersAndRejectsOneHundredOne() throws {
    let maximum = String(repeating: "a", count: 100)
    let tooLong = String(repeating: "a", count: 101)
    let accepted = try ExtensionManifest.decode(manifestData(overrides: ["id": maximum]), locale: .english)
    let rejected = try manifestData(overrides: ["id": tooLong])

    #expect(accepted.id == maximum)
    #expect(issueFields(from: rejected)?.contains("id") == true)
}

@Test(arguments: ["", "/main.sh", "../main.sh", "scripts/../main.sh"])
func entryMustBeRelativeAndCannotContainParentPathComponents(_ entry: String) throws {
    let data = try manifestData(overrides: ["entry": entry])
    #expect(issueFields(from: data)?.contains("entry") == true)
}

@Test func entryRejectsNULButOnlyRejectsParentComponentsAsWholeComponents() throws {
    let withNUL = try manifestData(overrides: ["entry": "bin/main\u{0}.sh"])
    let withDotsInsideName = try manifestData(overrides: ["entry": "scripts..backup/main.sh"])
    let valid = try ExtensionManifest.decode(withDotsInsideName, locale: .english)

    #expect(issueFields(from: withNUL)?.contains("entry") == true)
    #expect(valid.entry == "scripts..backup/main.sh")
}

@Test(arguments: [
    StringLimitCase(field: "name", limit: 60),
    StringLimitCase(field: "version", limit: 32),
    StringLimitCase(field: "description", limit: 300),
    StringLimitCase(field: "author", limit: 80),
])
private func manifestStringFieldsAcceptTheirMaximumLength(_ testCase: StringLimitCase) throws {
    let value = String(repeating: "x", count: testCase.limit)
    let manifest = try ExtensionManifest.decode(
        manifestData(overrides: [testCase.field: value]),
        locale: .english
    )

    switch testCase.field {
    case "name": #expect(manifest.name == value)
    case "version": #expect(manifest.version == value)
    case "description": #expect(manifest.description == value)
    case "author": #expect(manifest.author == value)
    default: Issue.record("Unexpected string limit case: \(testCase.field)")
    }
}

@Test(arguments: [
    StringLimitCase(field: "name", limit: 60),
    StringLimitCase(field: "version", limit: 32),
    StringLimitCase(field: "description", limit: 300),
    StringLimitCase(field: "author", limit: 80),
])
private func manifestStringFieldsRejectValuesOverTheirMaximumLength(_ testCase: StringLimitCase) throws {
    let value = String(repeating: "x", count: testCase.limit + 1)
    let data = try manifestData(overrides: [testCase.field: value])

    #expect(issueFields(from: data)?.contains(testCase.field) == true)
}

@Test func localizedNameAndDescriptionPreferTheCurrentLanguageThenEnglish() throws {
    let name: [String: String] = [
        "zh-Hans": "\u{540d}\u{79f0}",
        "en": "English Name",
        "de": "Deutsch Name",
    ]
    let description: [String: String] = [
        "zh-Hans": "\u{63cf}\u{8ff0}",
        "en": "English Description",
        "de": "Deutsch Description",
    ]
    let data = try manifestData(overrides: ["name": name, "description": description])
    let cases = [
        LocaleSelectionCase(
            locale: .simplifiedChinese,
            expectedName: "\u{540d}\u{79f0}",
            expectedDescription: "\u{63cf}\u{8ff0}"
        ),
        LocaleSelectionCase(
            locale: .english,
            expectedName: "English Name",
            expectedDescription: "English Description"
        ),
    ]

    for testCase in cases {
        let manifest = try ExtensionManifest.decode(data, locale: testCase.locale)
        #expect(manifest.name == testCase.expectedName)
        #expect(manifest.description == testCase.expectedDescription)
    }
}

@Test func localizedFieldsFallBackToEnglishThenFirstSortedKey() throws {
    let englishFallback = try ExtensionManifest.decode(
        manifestData(overrides: [
            "name": ["en": "English Name", "de": "Deutsch Name"],
            "description": ["en": "English Description", "de": "Deutsch Description"],
        ]),
        locale: .simplifiedChinese
    )
    let sortedKeyFallback = try ExtensionManifest.decode(
        manifestData(overrides: [
            "name": ["fr": "French Name", "de": "Deutsch Name"],
            "description": ["fr": "French Description", "de": "Deutsch Description"],
        ]),
        locale: .simplifiedChinese
    )

    #expect(englishFallback.name == "English Name")
    #expect(englishFallback.description == "English Description")
    #expect(sortedKeyFallback.name == "Deutsch Name")
    #expect(sortedKeyFallback.description == "Deutsch Description")
}

@Test(arguments: ["name", "description"])
func localizedFieldsRejectAnEmptyTranslation(_ field: String) throws {
    let data = try manifestData(overrides: [field: ["en": "Valid", "zh-Hans": ""]])
    #expect(issueFields(from: data)?.contains(field) == true)
}

@Test func argumentsAcceptSixteenEntriesOfTwoHundredFiftySixCharacters() throws {
    let arguments = Array(repeating: String(repeating: "x", count: 256), count: 16)
    let manifest = try ExtensionManifest.decode(manifestData(overrides: ["arguments": arguments]), locale: .english)

    #expect(manifest.arguments.count == 16)
    #expect(manifest.arguments.allSatisfy { $0.count == 256 })
}

@Test func argumentsRejectMoreThanSixteenEntriesOrTwoHundredFiftySixCharacters() throws {
    let tooMany = try manifestData(overrides: ["arguments": Array(repeating: "x", count: 17)])
    let tooLong = try manifestData(overrides: ["arguments": [String(repeating: "x", count: 257)]])
    let nonStringElement = try manifestData(overrides: ["arguments": ["ok", 3]])

    #expect(issueFields(from: tooMany)?.contains("arguments") == true)
    #expect(issueFields(from: tooLong)?.contains("arguments") == true)
    #expect(issueFields(from: nonStringElement)?.contains("arguments") == true)
}

@Test(arguments: [0, 5, 86_400])
func intervalAcceptsZeroAndInclusiveScheduledBounds(_ seconds: Int) throws {
    let manifest = try ExtensionManifest.decode(manifestData(overrides: ["interval": seconds]), locale: .english)
    #expect(manifest.interval == seconds)
}

@Test(arguments: [1, 60])
func timeoutAcceptsInclusiveBounds(_ seconds: Int) throws {
    let manifest = try ExtensionManifest.decode(manifestData(overrides: ["timeout": seconds]), locale: .english)
    #expect(manifest.timeout == seconds)
}

@Test func readingsAcceptsBothBooleanValuesAndOptionalTextMayBeEmpty() throws {
    let enabled = try ExtensionManifest.decode(
        manifestData(overrides: ["readings": true, "author": "", "symbol": ""]),
        locale: .english
    )
    let disabled = try ExtensionManifest.decode(manifestData(overrides: ["readings": false]), locale: .english)

    #expect(enabled.readings)
    #expect(enabled.author == "")
    #expect(enabled.symbol == "")
    #expect(!disabled.readings)
}

@Test func manifestIgnoresUnknownFields() throws {
    let manifest = try ExtensionManifest.decode(
        manifestData(overrides: ["futureField": ["nested": [NSNull(), false, 7]]]),
        locale: .english
    )

    #expect(manifest.id == "sample.extension")
}
