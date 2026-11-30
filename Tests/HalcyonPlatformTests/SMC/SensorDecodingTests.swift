import Testing

@testable import HalcyonPlatform

@Test func actualZeroRPMIsDistinctFromAnInvalidPayload() {
    #expect(SMCValue(type: "flt ", bytes: [0, 0, 0, 0], attributes: 0x84).rpm == 0)
    #expect(SMCValue(type: "flt ", bytes: [0, 0, 0xC0, 0x7F], attributes: 0x84).rpm == nil)
    #expect(SMCValue(type: "flt ", bytes: [], attributes: 0x84).rpm == nil)
    #expect(SMCValue(type: "ui32", bytes: [0, 0, 0, 0], attributes: 0x84).rpm == nil)
}

@Test func fanSpeedUsesTheReportedEncoding() {
    #expect(SMCValue(type: "flt ", bytes: [0x00, 0xC0, 0x27, 0x45], attributes: 0x84).rpm == 2684)
    #expect(SMCValue(type: "fpe2", bytes: [0x23, 0x91], attributes: 0x80).rpm == 2276.25)
}
