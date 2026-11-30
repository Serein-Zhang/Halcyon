import Foundation
import HalcyonPlatform

/// Which sensor groups on the Sensors page list every row and which are folded into their
/// overview. Stored as text through `@AppStorage`, so it follows the view's defaults store.
///
/// Only explicit choices are kept. A group the user never folded or unfolded follows its
/// default: labeled groups longer than `collapseThreshold` start folded, because their
/// overview still shows every reading; the unlabeled SMC keys always start folded.
package struct SensorGroupDisclosure: RawRepresentable, Equatable, Sendable {
    package static let storageKey = "halcyon.sensors.groupDisclosure"
    /// Labeled groups with more sensors than this start folded.
    package static let collapseThreshold = 6

    package private(set) var choices: [TemperatureSensorGroup: Bool]

    package init() {
        choices = [:]
    }

    /// Accepts `group=1;group=0`. Unknown groups and malformed entries are dropped rather than
    /// failing, so a stored value from another version never discards the user's other choices.
    package init(rawValue: String) {
        var choices: [TemperatureSensorGroup: Bool] = [:]
        for entry in rawValue.split(separator: ";") {
            let parts = entry.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, let group = TemperatureSensorGroup(rawValue: String(parts[0]))
            else { continue }
            switch parts[1] {
            case "1": choices[group] = true
            case "0": choices[group] = false
            default: continue
            }
        }
        self.choices = choices
    }

    package var rawValue: String {
        TemperatureSensorGroup.allCases.compactMap { group in
            choices[group].map { "\(group.rawValue)=\($0 ? 1 : 0)" }
        }
        .joined(separator: ";")
    }

    package func isExpanded(_ group: TemperatureSensorGroup, count: Int) -> Bool {
        if let choice = choices[group] { return choice }
        return group != .smcRaw && count <= Self.collapseThreshold
    }

    package mutating func setExpanded(_ expanded: Bool, for group: TemperatureSensorGroup) {
        choices[group] = expanded
    }
}
