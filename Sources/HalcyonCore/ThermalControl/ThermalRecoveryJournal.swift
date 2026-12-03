import Foundation
import HalcyonPlatform

package struct ThermalBrightnessRecord: Codable, Equatable {
    package let displayUUID: UUID
    package let original: Float
    package let applied: Float

    package init(displayUUID: UUID, original: Float, applied: Float) {
        self.displayUUID = displayUUID
        self.original = original
        self.applied = applied
    }

    /// A change made by the user or macOS takes precedence over our rollback.
    package func shouldRestore(displayUUID: UUID, current: Float) -> Bool {
        self.displayUUID == displayUUID && (0...1).contains(current) && abs(current - applied) <= 0.01
    }
}

package struct ThermalRecoveryJournal: Codable, Equatable {
    private let version: Int
    package var processes: [ThermalProcessIdentity]
    package var brightness: ThermalBrightnessRecord?

    package init(processes: [ThermalProcessIdentity] = [], brightness: ThermalBrightnessRecord? = nil) {
        version = 1
        self.processes = processes
        self.brightness = brightness
    }

    package var isEmpty: Bool { processes.isEmpty && brightness == nil }

    /// A successful or obsolete adjustment leaves the journal; unreadable or failed ones stay
    /// available for a later retry. Selective recovery never touches an unchecked target.
    package mutating func resolve(
        workloads: Bool, display: Bool, onlyPID: Int32?,
        restoreProcess: (ThermalProcessIdentity) -> Bool, restoreBrightness: (ThermalBrightnessRecord) -> Bool
    ) {
        if workloads {
            processes.removeAll {
                (onlyPID == nil || $0.pid == onlyPID) && restoreProcess($0)
            }
        }
        if display, let brightness, restoreBrightness(brightness) { self.brightness = nil }
    }

    package static func decode(_ data: Data) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: data)
        guard value.version == 1, value.processes.count <= 256,
            Set(value.processes.map(\.pid)).count == value.processes.count,
            value.processes.allSatisfy({
                $0.pid > 1 && $0.uid > 0 && $0.seconds > 0 && $0.microseconds < 1_000_000
            }), value.brightness.map({
                (0...1).contains($0.original) && (0...1).contains($0.applied)
                    && $0.applied < $0.original
            }) ?? true
        else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
}
