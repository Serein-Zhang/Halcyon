import Foundation
import HalcyonPlatform

/// What the user asked the fans to do. Persisted, so the next launch can resume it.
package enum FanMode: Codable, Hashable, Sendable {
    case automatic
    case boost(BoostLevel)
    case preset(UUID)
    case custom([Int: Int])
    /// Follows a saved curve; Halcyon re-targets the fans as the curve's sensor changes.
    case curve(UUID)

    package func title(presets: [FixedRPMPreset], curves: [FanCurve] = []) -> String {
        switch self {
        case .automatic: String(localized: "系统自动")
        case .boost(let level): level.title
        case .preset(let id): presets.first { $0.id == id }?.name ?? String(localized: "预设")
        case .custom: String(localized: "自定义")
        case .curve(let id): curves.first { $0.id == id }?.name ?? String(localized: "曲线")
        }
    }

    package var curveID: UUID? {
        guard case .curve(let id) = self else { return nil }
        return id
    }

    /// Per-fan targets for the current fans; nil when this mode cannot be applied to them. A curve's
    /// targets depend on its sensor's reading, so they come from `FanCurve.targets(at:for:)`.
    func targets(for fans: [FanReading], presets: [FixedRPMPreset]) -> [Int: Int]? {
        guard !fans.isEmpty, fans.allSatisfy({ FixedRPMPresetEditing.range(for: $0) != nil })
        else { return nil }
        switch self {
        case .automatic, .curve:
            return nil
        case .boost(let level):
            return level.targets(for: fans)
        case .preset(let id):
            guard let preset = presets.first(where: { $0.id == id }),
                FixedRPMPresetEditing.matchesFans(preset, fans: fans),
                FixedRPMPresetEditing.validTargets(preset.targets, fans: fans)
            else { return nil }
            return preset.targets
        case .custom(let targets):
            return FixedRPMPresetEditing.validTargets(targets, fans: fans) ? targets : nil
        }
    }
}
