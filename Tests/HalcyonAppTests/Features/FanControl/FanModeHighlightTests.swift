import Testing

@testable import HalcyonApp
@testable import HalcyonCore

/// The fan-mode segments in the page and the menu bar panel highlight only what the helper
/// confirms; a requested mode that was handed back, failed or cannot be confirmed is not shown as
/// in effect.
@Test func onlyAModeTheHelperAppliesOrHoldsHighlightsASegment() {
    #expect(ControlStatus.automatic.highlightedSegment == .automatic)
    #expect(ControlStatus.applying(.boost(.full)).highlightedSegment == .boost(.full))
    #expect(
        ControlStatus.controlling(.boost(.strong), targets: [0: 4400]).highlightedSegment
            == .boost(.strong))
    #expect(
        ControlStatus.controlling(.custom([0: 3000]), targets: [0: 3000]).highlightedSegment == nil)
    #expect(ControlStatus.fallback("handed back").highlightedSegment == nil)
    #expect(ControlStatus.failed("not confirmed").highlightedSegment == nil)
    #expect(ControlStatus.unavailable("unreachable").highlightedSegment == nil)
}
