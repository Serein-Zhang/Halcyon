import AppKit
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Suite struct FanCurveKeyboardTests {
    private let points = [
        FanCurvePoint(celsius: 20, percent: 0),
        FanCurvePoint(celsius: 60, percent: 50),
        FanCurvePoint(celsius: 110, percent: 100),
    ]

    @Test(arguments: [false, true])
    func arrowsChangeTheMatchingAxis(shift: Bool) {
        let step = shift ? 5.0 : 1.0
        let cases: [(FanCurveKeyboard.Key, FanCurvePoint)] = [
            (.left, .init(celsius: 60 - step, percent: 50)),
            (.right, .init(celsius: 60 + step, percent: 50)),
            (.up, .init(celsius: 60, percent: 50 + step)),
            (.down, .init(celsius: 60, percent: 50 - step)),
        ]
        for (key, expected) in cases {
            let result = FanCurveKeyboard.apply(key, shift: shift, points: points, selection: 1)
            #expect(result.points == [points[0], expected, points[2]])
            #expect(result.selection == 1)
        }
    }

    @Test func movementRespectsNeighborsAndDomainEndpoints() {
        let close = [
            points[0],
            FanCurvePoint(celsius: 50, percent: 45),
            FanCurvePoint(celsius: 52, percent: 47),
            FanCurvePoint(celsius: 54, percent: 50),
            points[2],
        ]
        let cases: [(FanCurveKeyboard.Key, FanCurvePoint)] = [
            (.left, .init(celsius: 51, percent: 47)),
            (.right, .init(celsius: 53, percent: 47)),
            (.up, .init(celsius: 52, percent: 50)),
            (.down, .init(celsius: 52, percent: 45)),
        ]
        for (key, expected) in cases {
            let result = FanCurveKeyboard.apply(key, shift: true, points: close, selection: 2)
            #expect(result.points == [close[0], close[1], expected, close[3], close[4]])
        }
        #expect(FanCurveKeyboard.apply(.left, points: close, selection: 0).points == close)
        #expect(FanCurveKeyboard.apply(.down, points: close, selection: 0).points == close)
        #expect(FanCurveKeyboard.apply(.right, points: close, selection: 4).points == close)
        #expect(FanCurveKeyboard.apply(.up, points: close, selection: 4).points == close)
    }

    @Test func optionArrowsSelectOnePointWithoutWrappingOrEditing() {
        let cases: [(FanCurveKeyboard.Key, Int, Int)] = [
            (.previous, 0, 0), (.previous, 2, 1), (.next, 0, 1), (.next, 2, 2),
        ]
        for (key, start, expected) in cases {
            let result = FanCurveKeyboard.apply(key, shift: true, points: points, selection: start)
            #expect(result.points == points)
            #expect(result.selection == expected)
        }
    }

    @Test func deleteRemovesTheSelectedPointButKeepsAtLeastTwo() {
        let deleted = FanCurveKeyboard.apply(.delete, points: points, selection: 1)
        #expect(deleted.points == [points[0], points[2]])
        #expect(deleted.selection == nil)
        let refused = FanCurveKeyboard.apply(.delete, points: deleted.points, selection: 1)
        #expect(refused.points == deleted.points)
        #expect(refused.selection == 1)
    }

    @Test func escapeClearsSelectionAndTheNextArrowOnlySelects() {
        let cleared = FanCurveKeyboard.apply(.escape, points: points, selection: 1)
        #expect(cleared.points == points)
        #expect(cleared.selection == nil)
        let selected = FanCurveKeyboard.apply(.up, shift: true, points: points, selection: cleared.selection)
        #expect(selected.points == points)
        #expect(selected.selection == 0)
        let next = FanCurveKeyboard.apply(.next, points: points, selection: nil)
        #expect(next.points == points && next.selection == 0)
        let previous = FanCurveKeyboard.apply(.previous, points: points, selection: nil)
        #expect(previous.points == points && previous.selection == 2)
        let deleted = FanCurveKeyboard.apply(.delete, points: points, selection: nil)
        #expect(deleted.points == points && deleted.selection == nil)
    }

    @Test func pointerFocusDoesNotDrawARingUntilKeyboardEditingOrReturningByTab() {
        var focus = FanCurveFocus()
        #expect(focus.showsRing(isFocused: true))
        focus.pointerDidFocus()
        #expect(!focus.showsRing(isFocused: true))
        focus.keyboardDidEdit()
        #expect(focus.showsRing(isFocused: true))
        focus.pointerDidFocus()
        focus.didChange(isFocused: false)
        #expect(!focus.showsRing(isFocused: false))
        #expect(focus.showsRing(isFocused: true))
    }

    @Test(arguments: [280.0, 560.0, 1200.0], TemperatureUnit.allCases)
    @MainActor func axisTicksKeepBothEndpointsEvenSpacingAndClearGaps(width: Double, unit: TemperatureUnit) {
        let ticks = FanCurveTemperatureTicks.celsius(forPlotWidth: CGFloat(width), unit: unit)
        #expect(ticks.first == 20 && ticks.last == 110)
        let steps = Set(zip(ticks, ticks.dropFirst()).map { $1 - $0 })
        #expect(steps.count == 1, "ticks are evenly spaced")
        if width == 1200 { #expect(steps == [10], "the densest step that fits is chosen") }

        let labels = ticks.map {
            FanCurveTemperatureTicks.label(displayValue: unit.value(fromCelsius: $0), unit: unit)
        }
        let Celsius = [20, 30, 40, 50, 60, 70, 80, 90, 100, 110]
        let Fahrenheit = [68, 86, 104, 122, 140, 158, 176, 194, 212, 230]
        let expected = unit == .celsius ? Celsius : Fahrenheit
        let symbol = unit == .celsius ? "°C" : "°F"
        #expect(labels == ticks.map { "\(expected[Int($0 - 20) / 10])\(symbol)" })

        // Placed as the chart places them: inward at both ends, centered between.
        let rectangles = zip(ticks, labels).map { degrees, label in
            let x = CGFloat((degrees - 20) / 90 * width)
            let labelWidth = FanCurveTemperatureTicks.width(of: label)
            let left = degrees == 20 ? x : x - labelWidth * (degrees == 110 ? 1 : 0.5)
            return left...(left + labelWidth)
        }
        for (left, right) in zip(rectangles, rectangles.dropFirst()) {
            #expect(right.lowerBound - left.upperBound >= 12)
        }
    }
}
