import Testing

@testable import HalcyonUI

@MainActor
@Test func fanGlyphStopsForUnknownInvalidAndStoppedReadings() {
    for rpm: Double? in [nil, .nan, .infinity, -1, 0] {
        #expect(FanGlyph.degreesPerSecond(rpm) == 0)
    }
}

@MainActor
@Test func fanGlyphSpeedTracksRPMAndNeverExceedsOneTurnPerSecond() {
    #expect(FanGlyph.degreesPerSecond(1_000) == 100)
    #expect(FanGlyph.degreesPerSecond(2_000) == 200)
    #expect(FanGlyph.degreesPerSecond(3_600) == 360)
    #expect(FanGlyph.degreesPerSecond(12_000) == 360)
}
