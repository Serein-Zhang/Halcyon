import CoreGraphics
import Testing

@testable import HalcyonApp

@Suite
struct PerformanceCardsLayoutTests {
    @Test
    func singleColumnPlacesCardsInOrder() {
        let result = PerformanceCardsLayout.frames(
            heights: [20, 30, 10],
            fullWidth: [false, false, false],
            width: 100,
            columns: 1,
            spacing: 5)

        #expect(result.frames == [
            CGRect(x: 0, y: 0, width: 100, height: 20),
            CGRect(x: 0, y: 25, width: 100, height: 30),
            CGRect(x: 0, y: 60, width: 100, height: 10),
        ])
        #expect(result.height == 70)
    }

    @Test
    func twoColumnsAlternateAndAccumulateIndependentHeights() {
        let result = PerformanceCardsLayout.frames(
            heights: [10, 20, 30, 40, 50],
            fullWidth: [false, false, false, false, false],
            width: 210,
            columns: 2,
            spacing: 10)

        #expect(result.frames == [
            CGRect(x: 0, y: 0, width: 100, height: 10),
            CGRect(x: 110, y: 0, width: 100, height: 20),
            CGRect(x: 0, y: 20, width: 100, height: 30),
            CGRect(x: 110, y: 30, width: 100, height: 40),
            CGRect(x: 0, y: 60, width: 100, height: 50),
        ])
        #expect(result.height == 110)
    }

    @Test
    func fullWidthCardSeparatesAndResetsColumnOrder() {
        let result = PerformanceCardsLayout.frames(
            heights: [20, 30, 40, 10, 15],
            fullWidth: [false, false, true, false, false],
            width: 210,
            columns: 2,
            spacing: 10)

        #expect(result.frames == [
            CGRect(x: 0, y: 0, width: 100, height: 20),
            CGRect(x: 110, y: 0, width: 100, height: 30),
            CGRect(x: 0, y: 40, width: 210, height: 40),
            CGRect(x: 0, y: 90, width: 100, height: 10),
            CGRect(x: 110, y: 90, width: 100, height: 15),
        ])
        #expect(result.height == 105)
    }
}
