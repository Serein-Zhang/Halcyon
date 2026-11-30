import Foundation
import HalcyonPlatform

package struct FixedRPMPreset: Codable, Identifiable, Equatable {
    static let storageKey = "halcyon.fixedRPMPresets.v1"
    package let id: UUID
    package let name: String
    package let targets: [Int: Int]
}

package enum FixedRPMPresetEditing {
    package static func normalizedName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    package static func hasName(_ name: String, in presets: [FixedRPMPreset], excluding id: UUID? = nil) -> Bool {
        presets.contains { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    package static func range(for fan: FanReading) -> ClosedRange<Int>? {
        guard let minimum = fan.minimumRPM, let maximum = fan.maximumRPM,
            minimum >= 0,
            let lower = Int(exactly: minimum.rounded(.up)),
            let upper = Int(exactly: maximum.rounded(.down)), lower <= upper
        else { return nil }
        return lower...upper
    }

    package static func matchesFans(_ preset: FixedRPMPreset, fans: [FanReading]) -> Bool {
        guard preset.targets.count == fans.count else { return false }
        var seen: Set<Int> = []
        return fans.allSatisfy { preset.targets[$0.id] != nil && seen.insert($0.id).inserted }
    }

    static func validTargets(_ targets: [Int: Int], fans: [FanReading]) -> Bool {
        guard !fans.isEmpty, targets.count == fans.count else { return false }
        var seen: Set<Int> = []
        for fan in fans {
            guard seen.insert(fan.id).inserted, let target = targets[fan.id],
                let range = range(for: fan), range.contains(target)
            else { return false }
        }
        return true
    }

    static func adding(
        id: UUID, name: String, targets: [Int: Int], fans: [FanReading], to presets: [FixedRPMPreset]
    ) -> [FixedRPMPreset]? {
        let name = normalizedName(name)
        guard !name.isEmpty, !hasName(name, in: presets),
            !presets.contains(where: { $0.id == id }), validTargets(targets, fans: fans)
        else { return nil }
        return presets + [FixedRPMPreset(id: id, name: name, targets: targets)]
    }

    static func renaming(
        id: UUID, to name: String, in presets: [FixedRPMPreset]
    ) -> [FixedRPMPreset]? {
        let name = normalizedName(name)
        guard let index = presets.firstIndex(where: { $0.id == id }),
            !name.isEmpty, !hasName(name, in: presets, excluding: id)
        else { return nil }
        var updated = presets
        updated[index] = FixedRPMPreset(id: id, name: name, targets: presets[index].targets)
        return updated
    }

    static func updating(
        id: UUID, targets: [Int: Int], fans: [FanReading], in presets: [FixedRPMPreset]
    ) -> [FixedRPMPreset]? {
        guard let index = presets.firstIndex(where: { $0.id == id }),
            matchesFans(presets[index], fans: fans), validTargets(targets, fans: fans)
        else { return nil }
        var updated = presets
        updated[index] = FixedRPMPreset(id: id, name: presets[index].name, targets: targets)
        return updated
    }
}

/// Why a saved list (presets or curves) was not loaded or replaced.
enum SavedListError: Error {
    case unreadable
    case writeNotAccepted
}

package struct FixedRPMPresetStore {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() throws -> [FixedRPMPreset] {
        guard let stored = defaults.object(forKey: FixedRPMPreset.storageKey) else { return [] }
        guard let data = stored as? Data,
            let presets = try? JSONDecoder().decode([FixedRPMPreset].self, from: data),
            Set(presets.map(\.id)).count == presets.count
        else { throw SavedListError.unreadable }
        return presets
    }

    func write(_ presets: [FixedRPMPreset]) throws {
        // Refuse to replace data that has become unreadable since the last load.
        _ = try load()
        let data = try JSONEncoder().encode(presets)
        defaults.set(data, forKey: FixedRPMPreset.storageKey)
        guard defaults.data(forKey: FixedRPMPreset.storageKey) == data else {
            throw SavedListError.writeNotAccepted
        }
    }
}
