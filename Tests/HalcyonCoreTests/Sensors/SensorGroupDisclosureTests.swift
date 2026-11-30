import HalcyonPlatform
import Testing

@testable import HalcyonCore

@Test func untouchedGroupsFoldWhenLongAndRawKeysAlwaysFold() {
    let disclosure = SensorGroupDisclosure()
    let threshold = SensorGroupDisclosure.collapseThreshold
    #expect(disclosure.isExpanded(.soc, count: threshold))
    #expect(!disclosure.isExpanded(.soc, count: threshold + 1))
    #expect(disclosure.isExpanded(.storage, count: 1))
    #expect(!disclosure.isExpanded(.smcRaw, count: 1))
}

@Test func explicitChoicesOverrideTheDefaultAndRoundTrip() {
    var disclosure = SensorGroupDisclosure()
    disclosure.setExpanded(true, for: .soc)
    disclosure.setExpanded(false, for: .battery)
    disclosure.setExpanded(true, for: .smcRaw)
    #expect(disclosure.isExpanded(.soc, count: 14))
    #expect(!disclosure.isExpanded(.battery, count: 1))
    #expect(disclosure.isExpanded(.smcRaw, count: 40))
    #expect(disclosure.rawValue == "soc=1;battery=0;smcRaw=1")
    #expect(SensorGroupDisclosure(rawValue: disclosure.rawValue) == disclosure)
}

@Test func malformedStoredEntriesAreDroppedWithoutLosingTheRest() {
    let disclosure = SensorGroupDisclosure(rawValue: "soc=0;future=1;storage=maybe;;battery")
    #expect(disclosure.choices == [.soc: false])
    #expect(SensorGroupDisclosure(rawValue: "").choices.isEmpty)
}
