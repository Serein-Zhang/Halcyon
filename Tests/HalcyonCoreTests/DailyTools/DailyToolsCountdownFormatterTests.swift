import Testing

@testable import HalcyonCore

@Suite
struct DailyToolsCountdownFormatterTests {
    @Test
    func omitsZeroMinutesAndSecondsFromWholeHours() {
        #expect(DailyToolsCountdownFormatter.label(seconds: 3_600) == "剩余 1 小时")
    }

    @Test
    func keepsNonzeroMinutesAndOmitsZeroSeconds() {
        #expect(DailyToolsCountdownFormatter.label(seconds: 3_900) == "剩余 1 小时 5 分")
    }

    @Test
    func showsSecondsWhenTheyAreTheOnlyNonzeroUnit() {
        #expect(DailyToolsCountdownFormatter.label(seconds: 45) == "剩余 45 秒")
    }

    @Test
    func usesRestorationStatusWhenNoTimeRemains() {
        #expect(DailyToolsCountdownFormatter.label(seconds: 0) == "正在确认恢复")
    }
}
