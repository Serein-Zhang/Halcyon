import Foundation
import CoreFoundation
import Testing

@testable import HalcyonCore

private func parseOutput(_ json: String) throws -> ExtensionOutput {
    try ExtensionOutput.parse(Data(json.utf8))
}

private func encodedObject(_ output: ExtensionOutput) throws -> [String: Any] {
    let data = try JSONEncoder().encode(output)
    let object = try JSONSerialization.jsonObject(with: data)
    return try #require(object as? [String: Any])
}

private func encodedItems(_ object: [String: Any]) throws -> [[String: Any]] {
    try #require(object["items"] as? [[String: Any]])
}

@Test func preservesUnknownNullAndNumericZeroInTheEncodedOutput() throws {
    let output = try parseOutput(#"{"schema":1,"items":[{"type":"value","label":"unknown","value":null},{"type":"value","label":"zero","value":0},{"type":"meter","label":"unknown meter","value":null},{"type":"meter","label":"zero meter","value":0}]}"#)

    #expect(output.status.rawValue == "unknown")
    #expect(output.summary == nil)
    #expect(output.items.count == 4)
    #expect(output.skippedItemCount == 0)

    let object = try encodedObject(output)
    #expect(object["schema"] as? Int == 1)
    #expect(object["status"] as? String == "unknown")
    #expect(object["skippedItemCount"] as? Int == 0)

    let items = try encodedItems(object)
    let unknownValue = try #require(items[0]["value"])
    let zeroValue = try #require(items[1]["value"] as? NSNumber)
    let unknownMeter = try #require(items[2]["value"])
    let zeroMeter = try #require(items[3]["value"] as? NSNumber)
    #expect(unknownValue is NSNull)
    #expect(unknownMeter is NSNull)
    #expect(CFGetTypeID(zeroValue) != CFBooleanGetTypeID())
    #expect(CFGetTypeID(zeroMeter) != CFBooleanGetTypeID())
    #expect(zeroValue.doubleValue == 0)
    #expect(zeroMeter.doubleValue == 0)
}

@Test func encodesExplicitStatusAsItsWireValue() throws {
    let output = try parseOutput(#"{"schema":1,"status":"warn"}"#)
    #expect(output.status.rawValue == "warn")

    let object = try encodedObject(output)
    #expect(object["status"] as? String == "warn")
}

@Test(arguments: [0.0, 1.0])
func acceptsMeterEndpoints(_ value: Double) throws {
    let output = try parseOutput(#"{"schema":1,"items":[{"type":"meter","label":"meter","value":\#(value)}]}"#)
    #expect(output.items.count == 1)
    #expect(output.skippedItemCount == 0)

    let items = try encodedItems(encodedObject(output))
    let encodedValue = try #require(items[0]["value"] as? NSNumber)
    #expect(encodedValue.doubleValue == value)
}

@Test(arguments: [-0.001, 1.001])
func skipsMetersOutsideTheInclusiveRange(_ value: Double) throws {
    let output = try parseOutput(#"{"schema":1,"items":[{"type":"meter","label":"meter","value":\#(value)}]}"#)
    #expect(output.items.isEmpty)
    #expect(output.skippedItemCount == 1)
}

@Test(arguments: [
    #"{"type":"value","label":"boolean","value":true}"#,
    #"{"type":"meter","label":"boolean","value":false}"#,
    #"{"type":"list","rows":[{"label":"boolean","value":true}]}"#,
])
func rejectsJSONBooleansWhereNumbersAreExpected(_ itemJSON: String) throws {
    let output = try parseOutput(#"{"schema":1,"items":[{"type":"text","text":"kept"},\#(itemJSON)]}"#)

    #expect(output.items.count == 1)
    #expect(output.skippedItemCount == 1)
    let items = try encodedItems(encodedObject(output))
    #expect(items[0]["text"] as? String == "kept")
}

@Test(arguments: [
    #"{"type":"other","value":1}"#,
    #"{"type":"value","value":1}"#,
    #"{"type":"meter","value":0.5}"#,
    #"{"type":"text"}"#,
    #"{"type":"list","rows":[{"value":"missing label"}]}"#,
    #"{"type":"action","id":"not valid","title":"Bad action"}"#,
])
func skipsUnknownOrMalformedItemsAndCountsEachOne(_ itemJSON: String) throws {
    let output = try parseOutput(#"{"schema":1,"items":[{"type":"text","text":"kept"},\#(itemJSON)]}"#)

    #expect(output.items.count == 1)
    #expect(output.skippedItemCount == 1)
    let items = try encodedItems(encodedObject(output))
    #expect(items[0]["text"] as? String == "kept")
}

@Test func skipsLaterActionsWithDuplicateIds() throws {
    let output = try parseOutput(#"{"schema":1,"items":[{"type":"action","id":"clear-cache","title":"First"},{"type":"action","id":"clear-cache","title":"Second"}]}"#)

    #expect(output.items.count == 1)
    #expect(output.skippedItemCount == 1)
    let items = try encodedItems(encodedObject(output))
    #expect(items[0]["id"] as? String == "clear-cache")
    #expect(items[0]["title"] as? String == "First")
}

@Test(arguments: [
    "not json",
    #"[]"#,
    #"{}"#,
    #"{"schema":2}"#,
    #"{"schema":true}"#,
    #"{"schema":1,"status":"invalid"}"#,
    #"{"schema":1,"items":{}}"#,
])
func rejectsInvalidTopLevelOutput(_ json: String) {
    #expect(throws: (any Error).self) {
        try ExtensionOutput.parse(Data(json.utf8))
    }
}

@Test func truncatesLongSummaryAndTextWhenEncoding() throws {
    let longSummary = String(repeating: "s", count: 41)
    let longText = String(repeating: "t", count: 2_001)
    let output = try parseOutput(#"{"schema":1,"summary":"\#(longSummary)","items":[{"type":"text","text":"\#(longText)"}]}"#)

    #expect(output.summary?.count == 40)
    #expect(output.items.count == 1)
    #expect(output.skippedItemCount == 0)

    let object = try encodedObject(output)
    #expect(object["summary"] as? String == String(repeating: "s", count: 40))
    let items = try encodedItems(object)
    #expect(items[0]["text"] as? String == String(repeating: "t", count: 2_000))
}

@Test func capsItemsAtFiftyAndCountsTheRemainderAsSkipped() throws {
    let itemJSON = (0..<51)
        .map { #"{"type":"text","text":"item-\#($0)"}"# }
        .joined(separator: ",")
    let output = try parseOutput(#"{"schema":1,"items":[\#(itemJSON)]}"#)

    #expect(output.items.count == 50)
    #expect(output.skippedItemCount == 1)
    let object = try encodedObject(output)
    #expect(try encodedItems(object).count == 50)
    #expect(object["skippedItemCount"] as? Int == 1)
}

@Test func capsListRowsAtFiftyWithoutCountingTruncatedRowsAsSkipped() throws {
    let rows = (0..<51)
        .map { #"{"label":"row-\#($0)","value":null}"# }
        .joined(separator: ",")
    let output = try parseOutput(#"{"schema":1,"items":[{"type":"list","rows":[\#(rows)]}]}"#)

    #expect(output.items.count == 1)
    #expect(output.skippedItemCount == 0)
    let object = try encodedObject(output)
    #expect(object["skippedItemCount"] as? Int == 0)
    let items = try encodedItems(object)
    let encodedRows = try #require(items[0]["rows"] as? [[String: Any]])
    #expect(encodedRows.count == 50)
}
