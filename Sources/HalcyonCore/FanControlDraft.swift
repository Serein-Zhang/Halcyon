import Foundation
import MistCore

/// Custom fixed-RPM drafts and saved presets. Editing never changes fan speed; only selecting a
/// mode does. Shared by every view so drafts survive navigation.
@MainActor
package final class FanControlDraft: ObservableObject {
    @Published private(set) var draftRPM: [Int: String] = [:]
    @Published private(set) var presets: [FixedRPMPreset] = []
    @Published private(set) var presetReadFailed = false
    @Published private(set) var presetWriteFailed = false
    @Published private(set) var syncAllFans = false
    /// The curve open in the editor, saved or not; nil while the editor is closed.
    @Published var curveDraft: FanCurve?

    private let store: FixedRPMPresetStore

    init(store: FixedRPMPresetStore = FixedRPMPresetStore()) {
        self.store = store
        loadPresets()
    }

    func text(for fan: FanReading) -> String { draftRPM[fan.id] ?? "" }

    func validatedRPM(for fan: FanReading) -> Int? {
        guard let text = draftRPM[fan.id],
            let rpm = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
            let range = FixedRPMPresetEditing.range(for: fan), range.contains(rpm)
        else { return nil }
        return rpm
    }

    func isInvalid(_ fan: FanReading) -> Bool {
        !text(for: fan).isEmpty && FixedRPMPresetEditing.range(for: fan) != nil
            && validatedRPM(for: fan) == nil
    }

    func validatedTargets(for fans: [FanReading]) -> [Int: Int]? {
        guard !fans.isEmpty else { return nil }
        var targets: [Int: Int] = [:]
        targets.reserveCapacity(fans.count)
        for fan in fans {
            guard let rpm = validatedRPM(for: fan), targets.updateValue(rpm, forKey: fan.id) == nil
            else { return nil }
        }
        return targets
    }

    /// Edits one fan's draft; with sync on, a valid value is mirrored to every other fan.
    func setText(_ text: String, for fan: FanReading, among fans: [FanReading]) {
        draftRPM[fan.id] = text
        guard syncAllFans, let value = validatedRPM(for: fan),
            let range = FixedRPMPresetEditing.range(for: fan)
        else { return }
        propagate(value, from: fan.id, range: range, to: fans)
    }

    func setSyncAllFans(_ enabled: Bool, among fans: [FanReading]) {
        syncAllFans = enabled
        guard enabled, let lead = fans.first(where: { validatedRPM(for: $0) != nil }),
            let value = validatedRPM(for: lead), let range = FixedRPMPresetEditing.range(for: lead)
        else { return }
        propagate(value, from: lead.id, range: range, to: fans)
    }

    /// Replaces the draft with exact targets, e.g. the custom mode in use.
    func loadDraft(from targets: [Int: Int]) {
        draftRPM = targets.mapValues { String($0) }
    }

    /// Saves the current draft as a new preset and returns its id.
    func savePreset(named name: String, fans: [FanReading]) -> UUID? {
        let id = UUID()
        guard let targets = validatedTargets(for: fans),
            let updated = FixedRPMPresetEditing.adding(
                id: id, name: name, targets: targets, fans: fans, to: presets),
            writePresets(updated)
        else { return nil }
        return id
    }

    func renamePreset(id: UUID, to name: String) -> Bool {
        guard let updated = FixedRPMPresetEditing.renaming(id: id, to: name, in: presets) else {
            return false
        }
        return writePresets(updated)
    }

    /// Replaces a preset's targets with the current draft.
    @discardableResult
    func updatePreset(id: UUID, fans: [FanReading]) -> Bool {
        guard let targets = validatedTargets(for: fans),
            let updated = FixedRPMPresetEditing.updating(
                id: id, targets: targets, fans: fans, in: presets)
        else { return false }
        return writePresets(updated)
    }

    @discardableResult
    func deletePreset(id: UUID) -> Bool {
        guard presets.contains(where: { $0.id == id }) else { return false }
        return writePresets(presets.filter { $0.id != id })
    }

    func loadPresets() {
        do {
            presets = try store.load()
            presetReadFailed = false
            presetWriteFailed = false
        } catch {
            presetReadFailed = true
        }
    }

    private func writePresets(_ updated: [FixedRPMPreset]) -> Bool {
        guard !presetReadFailed else { return false }
        do {
            try store.write(updated)
            presets = updated
            presetWriteFailed = false
            return true
        } catch SavedListError.unreadable {
            presetReadFailed = true
            return false
        } catch {
            presetWriteFailed = true
            return false
        }
    }

    private func propagate(
        _ value: Int, from sourceID: Int, range: ClosedRange<Int>, to fans: [FanReading]
    ) {
        for other in fans where other.id != sourceID {
            guard let destination = FixedRPMPresetEditing.range(for: other) else { continue }
            draftRPM[other.id] = String(FanTargetMath.mapped(value, from: range, to: destination))
        }
    }
}
