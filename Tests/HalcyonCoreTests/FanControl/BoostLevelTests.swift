import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore

private func fan(
    _ id: Int, rpm: Double? = 3000, minimum: Double? = 2317, maximum: Double? = 7826
) -> FanReading {
    FanReading(id: id, rpm: rpm, minimumRPM: minimum, maximumRPM: maximum)
}

@Test func boostTargetsRoundToHundredsAndClampIntoRange() {
    let range = 2317...7826
    #expect(FanTargetMath.target(fraction: 0.5, in: range) == 5100)
    #expect(FanTargetMath.target(fraction: 0.75, in: range) == 6400)
    #expect(FanTargetMath.target(fraction: 1, in: range) == 7800)
    #expect(FanTargetMath.target(fraction: 0, in: range) == 2317)
    #expect(FanTargetMath.target(fraction: 1, in: 1000...7860) == 7860)
    #expect(FanTargetMath.rounded(Double.nan, in: range) == 2317)
    #expect(FanTargetMath.rounded(4049, in: range) == 4000)
    #expect(FanTargetMath.rounded(4050, in: range) == 4100)
}

@Test func boostLevelsTakeTheirShareOfEachFansOwnRange() {
    let fans = [fan(0), fan(1)]
    #expect(BoostLevel.balanced.targets(for: fans) == [0: 5100, 1: 5100])
    #expect(BoostLevel.strong.targets(for: fans) == [0: 6400, 1: 6400])
    #expect(BoostLevel.full.targets(for: fans) == [0: 7800, 1: 7800])
    // The current speed does not matter: a target below it is allowed.
    #expect(BoostLevel.balanced.targets(for: [fan(0, rpm: 5600)]) == [0: 5100])
    #expect(BoostLevel.full.targets(for: [fan(0), fan(1, maximum: 6000)]) == [0: 7800, 1: 6000])
}

@Test func boostLevelsNeedEveryFansRange() {
    #expect(BoostLevel.full.targets(for: []) == nil)
    #expect(BoostLevel.full.targets(for: [fan(0, minimum: nil)]) == nil)
    #expect(BoostLevel.full.targets(for: [fan(0), fan(1, maximum: nil)]) == nil)
}

@Test func fanModeTargetsNeedKnownRangesAndMatchingPresets() {
    let fans = [fan(0), fan(1)]
    let quiet = FixedRPMPreset(id: UUID(), name: "安静", targets: [0: 3000, 1: 3100])
    let single = FixedRPMPreset(id: UUID(), name: "单风扇", targets: [0: 3000])
    let presets = [quiet, single]
    #expect(FanMode.automatic.targets(for: fans, presets: presets) == nil)
    #expect(FanMode.boost(.full).targets(for: fans, presets: presets) == [0: 7800, 1: 7800])
    #expect(FanMode.preset(quiet.id).targets(for: fans, presets: presets) == quiet.targets)
    #expect(FanMode.preset(single.id).targets(for: fans, presets: presets) == nil)
    #expect(FanMode.preset(UUID()).targets(for: fans, presets: presets) == nil)
    #expect(FanMode.custom([0: 2400, 1: 7826]).targets(for: fans, presets: []) == [0: 2400, 1: 7826])
    #expect(FanMode.custom([0: 2400, 1: 9000]).targets(for: fans, presets: []) == nil)
    #expect(FanMode.custom([0: 2400]).targets(for: fans, presets: []) == nil)
    #expect(FanMode.custom([0: 2400]).targets(for: [], presets: []) == nil)
    #expect(FanMode.boost(.full).targets(for: [fan(0), fan(1, minimum: nil)], presets: []) == nil)

    #expect(FanMode.automatic.title(presets: presets) == String(localized: "系统自动"))
    #expect(FanMode.boost(.strong).title(presets: presets) == String(localized: "强劲"))
    #expect(FanMode.preset(quiet.id).title(presets: presets) == "安静")
    #expect(FanMode.preset(UUID()).title(presets: presets) == String(localized: "预设"))
    #expect(FanMode.custom([0: 2400]).title(presets: presets) == String(localized: "自定义"))
    // A curve's targets come from its sensor, never from the mode alone.
    let curve = FanCurve.template(name: "夜间")
    #expect(FanMode.curve(curve.id).targets(for: fans, presets: presets) == nil)
    #expect(FanMode.curve(curve.id).title(presets: presets, curves: [curve]) == "夜间")
    #expect(FanMode.curve(UUID()).title(presets: presets, curves: [curve]) == String(localized: "曲线"))
}

@Test func fanModesSurviveAJSONRoundTrip() throws {
    let modes: [FanMode] = [
        .automatic, .boost(.balanced), .preset(UUID()), .custom([0: 4100, 1: 4701]), .curve(UUID()),
    ]
    for mode in modes {
        let data = try JSONEncoder().encode(mode)
        #expect(try JSONDecoder().decode(FanMode.self, from: data) == mode)
    }
}

@Test func syncedTargetsKeepTheirPositionWithinEachRange() {
    #expect(FanTargetMath.mapped(5050, from: 2317...7826, to: 2317...7826) == 5050)
    #expect(FanTargetMath.mapped(4000, from: 2000...6000, to: 1000...5000) == 3000)
    #expect(FanTargetMath.mapped(9000, from: 2000...6000, to: 1000...5000) == 5000)
    #expect(FanTargetMath.mapped(3000, from: 3000...3000, to: 1000...5000) == 5000)
}

@Test @MainActor
func syncedDraftsMirrorOnlyValidTargets() throws {
    let suite = "halcyon.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let draft = FanControlDraft(store: FixedRPMPresetStore(defaults: defaults))
    let fans = [
        FanReading(id: 0, rpm: 3000, minimumRPM: 2000, maximumRPM: 6000),
        FanReading(id: 1, rpm: 3000, minimumRPM: 1000, maximumRPM: 5000),
    ]
    draft.setText("4000", for: fans[0], among: fans)
    #expect(draft.text(for: fans[1]) == "")
    draft.setSyncAllFans(true, among: fans)
    #expect(draft.text(for: fans[1]) == "3000")
    draft.setText("99", for: fans[0], among: fans)
    #expect(draft.text(for: fans[1]) == "3000")
    #expect(draft.isInvalid(fans[0]))
    draft.setText("5000", for: fans[1], among: fans)
    #expect(draft.text(for: fans[0]) == "6000")
    #expect(draft.validatedTargets(for: fans) == [0: 6000, 1: 5000])

    let id = try #require(draft.savePreset(named: "  安静 ", fans: fans))
    #expect(draft.presets.map(\.name) == ["安静"])
    #expect(draft.presets.first?.targets == [0: 6000, 1: 5000])
    #expect(try FixedRPMPresetStore(defaults: defaults).load() == draft.presets)
    #expect(draft.deletePreset(id: id))
    #expect(draft.presets.isEmpty)
    #expect(!draft.deletePreset(id: id))
}

@Test @MainActor
func presetsAreRenamedUpdatedAndRejectedById() throws {
    let suite = "halcyon.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let draft = FanControlDraft(store: FixedRPMPresetStore(defaults: defaults))
    let fans = [
        FanReading(id: 0, rpm: 3000, minimumRPM: 2000, maximumRPM: 6000),
        FanReading(id: 1, rpm: 3000, minimumRPM: 1000, maximumRPM: 5000),
    ]
    draft.loadDraft(from: [0: 3000, 1: 2000])
    #expect(draft.validatedTargets(for: fans) == [0: 3000, 1: 2000])
    let quiet = try #require(draft.savePreset(named: "安静", fans: fans))
    let work = try #require(draft.savePreset(named: "工作", fans: fans))
    #expect(draft.savePreset(named: " 安静 ", fans: fans) == nil)

    #expect(!draft.renamePreset(id: work, to: "安静"))
    #expect(!draft.renamePreset(id: work, to: "  "))
    #expect(draft.renamePreset(id: work, to: "专注"))

    draft.loadDraft(from: [0: 5000, 1: 4000])
    #expect(draft.updatePreset(id: quiet, fans: fans))
    #expect(draft.presets.map(\.name) == ["安静", "专注"])
    #expect(draft.presets.map(\.targets) == [[0: 5000, 1: 4000], [0: 3000, 1: 2000]])

    draft.loadDraft(from: [0: 9000, 1: 4000])
    #expect(!draft.updatePreset(id: quiet, fans: fans))
    #expect(draft.savePreset(named: "无效", fans: fans) == nil)
    #expect(try FixedRPMPresetStore(defaults: defaults).load() == draft.presets)
}
