import Foundation
import HalcyonPlatform

enum ProcessListKind: Equatable {
    case application
    case background
    case system
    case otherUser
    case unknown
}

struct ProcessListRow: Identifiable {
    let sample: ProcessSample
    let name: String
    let kind: ProcessListKind

    var id: Int32 { sample.pid }
}

enum ProcessSortColumn: Equatable {
    case name
    case cpu
    case memory
}

struct ProcessListSort: Equatable {
    var column: ProcessSortColumn
    var ascending: Bool

    static let initial = Self(column: .cpu, ascending: false)

    mutating func select(_ column: ProcessSortColumn) {
        if self.column == column {
            ascending.toggle()
        } else {
            self.column = column
            ascending = Self.defaultAscending(for: column)
        }
    }

    func rows(_ rows: [ProcessListRow], matching query: String) -> [ProcessListRow] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let locale = Locale.current
        var result = rows.filter { row in
            query.isEmpty
                || row.name.range(
                    of: query,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: locale) != nil
                || String(row.sample.pid).range(
                    of: query,
                    options: [.caseInsensitive, .diacriticInsensitive],
                    locale: locale) != nil
        }
        result.sort { precedes($0, $1, locale: locale) }
        return result
    }

    private static func defaultAscending(for column: ProcessSortColumn) -> Bool {
        switch column {
        case .name:
            return true
        case .cpu, .memory:
            return false
        }
    }

    private func precedes(_ lhs: ProcessListRow, _ rhs: ProcessListRow, locale: Locale) -> Bool {
        let primaryOrder: ComparisonResult
        switch column {
        case .name:
            primaryOrder = compareNames(lhs.name, rhs.name, locale: locale)
            if primaryOrder != .orderedSame {
                return ascending
                    ? primaryOrder == .orderedAscending
                    : primaryOrder == .orderedDescending
            }
        case .cpu:
            primaryOrder = compareKnown(
                lhs.sample.cpuPercent.flatMap { $0.isFinite ? $0 : nil },
                rhs.sample.cpuPercent.flatMap { $0.isFinite ? $0 : nil },
                ascending: ascending)
            if primaryOrder != .orderedSame {
                return primaryOrder == .orderedAscending
            }
        case .memory:
            primaryOrder = compareKnown(
                lhs.sample.memoryBytes, rhs.sample.memoryBytes, ascending: ascending)
            if primaryOrder != .orderedSame {
                return primaryOrder == .orderedAscending
            }
        }

        let nameOrder = compareNames(lhs.name, rhs.name, locale: locale)
        if nameOrder != .orderedSame {
            return nameOrder == .orderedAscending
        }
        return lhs.id < rhs.id
    }

    private func compareNames(_ lhs: String, _ rhs: String, locale: Locale) -> ComparisonResult {
        lhs.compare(
            rhs,
            options: [.caseInsensitive, .diacriticInsensitive, .numeric],
            locale: locale)
    }

    private func compareKnown<Value: Comparable>(
        _ lhs: Value?,
        _ rhs: Value?,
        ascending: Bool
    ) -> ComparisonResult {
        switch (lhs, rhs) {
        case (nil, nil):
            return .orderedSame
        case (nil, _):
            return .orderedDescending
        case (_, nil):
            return .orderedAscending
        case let (lhs?, rhs?):
            let order: ComparisonResult
            if lhs < rhs {
                order = .orderedAscending
            } else if lhs > rhs {
                order = .orderedDescending
            } else {
                order = .orderedSame
            }
            return ascending || order == .orderedSame
                ? order
                : (order == .orderedAscending ? .orderedDescending : .orderedAscending)
        }
    }
}
