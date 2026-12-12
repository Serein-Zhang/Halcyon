import Foundation
import HalcyonCore
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp

@Suite @MainActor
struct MenuBarPanelLayoutTests {
    @Test func entranceMotionResetsAndClampsStaggeredDelays() {
        #expect(PanelEntranceMotion.offset(revealed: true, reduceMotion: true) == 0)
        #expect(PanelEntranceMotion.offset(revealed: false, reduceMotion: true) == 0)
        #expect(PanelEntranceMotion.offset(revealed: false, reduceMotion: false) == PanelEntranceMotion.rise)

        #expect(PanelEntranceMotion.animation(order: 2, revealed: false, reduceMotion: false) == nil)
        #expect(PanelEntranceMotion.animation(order: 2, revealed: true, reduceMotion: false) != nil)
        #expect(PanelEntranceMotion.animation(order: 2, revealed: true, reduceMotion: true) != nil)

        #expect(PanelEntranceMotion.delay(order: -1) == 0)
        #expect(
            PanelEntranceMotion.delay(order: PanelEntranceMotion.maximumOrder + 1)
                == Double(PanelEntranceMotion.maximumOrder) * PanelEntranceMotion.stagger)
        let delays = (0...PanelEntranceMotion.maximumOrder).map(PanelEntranceMotion.delay(order:))
        #expect(zip(delays, delays.dropFirst()).allSatisfy { $0.0 < $0.1 })
    }

    @Test func interactionAppearanceReflectsEnabledHoverAndPressState() {
        let disabled = PanelInteraction(
            hovering: true, pressed: true, enabled: false, reduceMotion: false)
        #expect(disabled.hoverFillOpacity == 0)
        #expect(disabled.pressFillOpacity == 0)
        #expect(disabled.scale == 1)
        #expect(!disabled.brightens)

        let pressed = PanelInteraction(
            hovering: true, pressed: true, enabled: true, reduceMotion: false)
        #expect(pressed.hoverFillOpacity == 0)
        #expect(pressed.pressFillOpacity == 1)
        #expect(pressed.scale == 0.985)

        let pressedWithReducedMotion = PanelInteraction(
            hovering: false, pressed: true, enabled: true, reduceMotion: true)
        #expect(pressedWithReducedMotion.pressFillOpacity == 1)
        #expect(pressedWithReducedMotion.scale == 1)
        #expect(pressedWithReducedMotion.brightens)

        let hovered = PanelInteraction(
            hovering: true, pressed: false, enabled: true, reduceMotion: false)
        #expect(hovered.hoverFillOpacity == 1)
        #expect(hovered.pressFillOpacity == 0)
        #expect(hovered.brightens)
    }

    @Test func listLayoutCapsVisibleHeightAndScrollsOnlyBeyondFiveRows() {
        #expect(PanelListLayout.height(forRowCount: 0) == 0)
        #expect(!PanelListLayout.scrolls(rowCount: 0))
        #expect(PanelListLayout.height(forRowCount: -2) == 0)
        #expect(!PanelListLayout.scrolls(rowCount: -2))

        #expect(PanelListLayout.height(forRowCount: 1) == PanelListLayout.rowHeight)
        let fiveRowsHeight = 5 * PanelListLayout.rowHeight + 4
        #expect(PanelListLayout.height(forRowCount: 5) == fiveRowsHeight)
        #expect(!PanelListLayout.scrolls(rowCount: 5))

        #expect(PanelListLayout.height(forRowCount: 6) == fiveRowsHeight)
        #expect(PanelListLayout.scrolls(rowCount: 6))
        #expect(PanelListLayout.height(forRowCount: 40) == fiveRowsHeight)
        // On a 2× display the hairline is 0.5 pt; the viewport must not reveal part of row 6.
        #expect(
            PanelListLayout.height(forRowCount: 6, dividerThickness: 0.5)
                == 5 * PanelListLayout.rowHeight + 2)
        #expect(PanelListLayout.scrolls(rowCount: 40))
    }

    @Test func fastestRPMUsesOnlyFiniteNonnegativeFanReadings() {
        #expect(PanelReadoutStrip.fastestRPM(nil) == nil)
        #expect(PanelReadoutStrip.fastestRPM(FanMenuBarFixture.sample(fanCount: 0)) == nil)

        let mixedReadings = FanMenuBarFixture.sample(fanReadings: .available([
            FanReading(id: 0, rpm: Double.nan, minimumRPM: 0, maximumRPM: 6_000),
            FanReading(id: 1, rpm: -1, minimumRPM: 0, maximumRPM: 6_000),
            FanReading(id: 2, rpm: Double.infinity, minimumRPM: 0, maximumRPM: 6_000),
            FanReading(id: 3, rpm: 2_400, minimumRPM: 0, maximumRPM: 6_000),
            FanReading(id: 4, rpm: 1_800, minimumRPM: 0, maximumRPM: 6_000),
        ]))
        #expect(PanelReadoutStrip.fastestRPM(mixedReadings) == 2_400)

        let invalidReadings = FanMenuBarFixture.sample(fanReadings: .available([
            FanReading(id: 0, rpm: Double.nan, minimumRPM: nil, maximumRPM: nil),
            FanReading(id: 1, rpm: -1, minimumRPM: nil, maximumRPM: nil),
            FanReading(id: 2, rpm: Double.infinity, minimumRPM: nil, maximumRPM: nil),
            FanReading(id: 3, rpm: -Double.infinity, minimumRPM: nil, maximumRPM: nil),
        ]))
        #expect(PanelReadoutStrip.fastestRPM(invalidReadings) == nil)

        let zeroRPM = FanMenuBarFixture.sample(fanReadings: .available([
            FanReading(id: 0, rpm: 0, minimumRPM: 0, maximumRPM: 6_000),
        ]))
        #expect(PanelReadoutStrip.fastestRPM(zeroRPM) == 0)
    }

    @Test func fanDescriptionHandlesFanlessUnavailableAndMultipleFans() {
        #expect(
            PanelReadoutStrip.fanDescription(FanMenuBarFixture.sample(fanCount: 0))
                == String(localized: "此机型没有风扇"))
        #expect(PanelReadoutStrip.fanDescription(nil) == String(localized: "暂无读数"))

        let description = PanelReadoutStrip.fanDescription(FanMenuBarFixture.sample(fanCount: 2))
        #expect(description.contains(String(localized: "风扇 \(1)")))
        #expect(description.contains(String(localized: "风扇 \(2)")))
    }

    @Test func headerReasonUsesAssessmentStateOrWaitingText() {
        #expect(PanelHeaderText.reason(for: nil) == String(localized: "等待读取"))

        let clear = StatusWordAssessment(word: .clear(reason: "不应显示的原因"))
        #expect(
            PanelHeaderText.reason(for: clear) == String(localized: "温度与风扇正常，无需处理"))

        let attention = StatusWordAssessment(word: .attention(reason: "温度持续偏高"))
        #expect(PanelHeaderText.reason(for: attention) == "温度持续偏高")
    }
}
