import AppKit
import Foundation
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

/// Types into the real curve chart: Tab focuses it and selects the first point, arrows nudge the
/// selected point (⇧ for five), ⌥←/⌥→ pick a neighbor, the core's neighbor limits hold, ⌫ removes
/// the point and Esc clears the selection. The macOS 13 path (buttons instead of ⌥) is not run
/// here.
extension OffscreenKeyboardTests {
    @Suite
    @MainActor
    struct FanCurveKeyboardInteractionTests {
        @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
        func arrowsNudgeTheSelectedPointWithinItsNeighbors(appearance: NSAppearance.Name) throws {
            let draft = CurveDraft(points: [point(40, 0), point(60, 30), point(80, 70), point(95, 100)])
            let keyboard = OffscreenKeyboard(
                ChartHarness(draft: draft), size: NSSize(width: 720, height: 300),
                appearance: appearance)
            defer { keyboard.close() }

            var tabs = 0
            while draft.selection == nil, tabs < 10 {
                keyboard.press(.tab)
                tabs += 1
            }
            #expect(draft.selection == 0, "Tab never focused the chart")
            guard draft.selection == 0 else { return }

            keyboard.press(.right)
            keyboard.press(.right, shift: true)
            keyboard.press(.left)
            keyboard.press(.up)
            keyboard.press(.up, shift: true)
            #expect(draft.points[0] == point(45, 6))

            keyboard.press(.right, option: true)
            #expect(draft.selection == 1)
            // Held one degree right of the previous point and no lower than its output.
            for _ in 0..<6 { keyboard.press(.down, shift: true) }
            for _ in 0..<4 { keyboard.press(.left, shift: true) }
            #expect(draft.points[1] == point(46, 6))
            keyboard.press(.left, option: true)
            keyboard.press(.left, option: true)
            #expect(draft.selection == 0, "⌥← stops at the first point")
            keyboard.press(.right, option: true)

            // The ring, the allowed rectangle and the selected point's value bubble.
            keyboard.settle(0.4)
            try keyboard.snapshot("fan-curve-keyboard-focused")

            keyboard.press(.delete)
            #expect(draft.points.count == 3)
            #expect(draft.selection == nil)
            keyboard.press(.right)
            #expect(draft.selection == 0, "the next arrow selects a point without moving it")
            #expect(draft.points[0] == point(45, 6))
            keyboard.press(.escape)
            #expect(draft.selection == nil)
        }

        private func point(_ celsius: Double, _ percent: Double) -> FanCurvePoint {
            FanCurvePoint(celsius: celsius, percent: percent)
        }
    }
}

@MainActor
private final class CurveDraft: ObservableObject {
    @Published var points: [FanCurvePoint]
    @Published var selection: Int?

    init(points: [FanCurvePoint]) {
        self.points = points
    }
}

private struct ChartHarness: View {
    @ObservedObject var draft: CurveDraft

    var body: some View {
        FanCurveChart(
            points: $draft.points, selection: $draft.selection, celsius: 62, outputCelsius: 62,
            fans: [
                FanReading(id: 0, rpm: 2000, minimumRPM: 1200, maximumRPM: 6000),
                FanReading(id: 1, rpm: 2000, minimumRPM: 1200, maximumRPM: 6000),
            ],
            unit: .celsius
        )
        .frame(height: 230)
        .padding(24)
    }
}
