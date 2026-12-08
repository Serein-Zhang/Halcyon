import Foundation
import HalcyonPlatform

/// Cards on the Performance page's metrics view, in the order the user arranged them.
package enum PerformanceModuleKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case cpu
    case memory
    case gpu
    case disk
    case network

    package static let defaults: [Self] = [.cpu, .memory, .gpu, .disk, .network]

    package var id: Self { self }

    package var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: String(localized: "内存")
        case .gpu: "GPU"
        case .disk: String(localized: "磁盘")
        case .network: String(localized: "网络")
        }
    }

    /// The CPU card holds per-core bars and always takes a full row; the others share columns.
    package var spansFullWidth: Bool { self == .cpu }
}

/// The Performance card order, persisted as JSON in UserDefaults like the Overview layout.
/// Every kind appears exactly once: unknown stored names are dropped, missing kinds are appended
/// in their default order, so a newer card never disappears from an older saved order.
package struct PerformanceLayoutConfiguration: Equatable, Sendable {
    package static let defaultsKey = "halcyon.performance.layout.v1"
    package static let standard = Self(order: PerformanceModuleKind.defaults)

    package private(set) var order: [PerformanceModuleKind]

    package init(order: [PerformanceModuleKind]) {
        var seen = Set<PerformanceModuleKind>()
        var normalized = order.filter { seen.insert($0).inserted }
        normalized += PerformanceModuleKind.defaults.filter { !seen.contains($0) }
        self.order = normalized
    }

    package var isStandard: Bool { order == PerformanceModuleKind.defaults }

    private struct Stored: Codable {
        var order: [String]
    }

    package static func decode(_ raw: String) -> Self? {
        guard !raw.isEmpty, let data = raw.data(using: .utf8),
            let stored = try? JSONDecoder().decode(Stored.self, from: data)
        else { return nil }
        return Self(order: stored.order.compactMap(PerformanceModuleKind.init(rawValue:)))
    }

    package func encode() -> String {
        guard let data = try? JSONEncoder().encode(Stored(order: order.map(\.rawValue))),
            let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }

    package func canMove(_ kind: PerformanceModuleKind, by offset: Int) -> Bool {
        guard offset != 0, let index = order.firstIndex(of: kind) else { return false }
        let (destination, overflow) = index.addingReportingOverflow(offset)
        return !overflow && order.indices.contains(destination)
    }

    /// Moves one place earlier (negative) or later (positive), swapping with the neighbour.
    package mutating func move(_ kind: PerformanceModuleKind, by offset: Int) {
        guard canMove(kind, by: offset), let index = order.firstIndex(of: kind) else { return }
        order.insert(order.remove(at: index), at: index + offset)
    }

    /// Inserts `kind` immediately before `target`; a nil target moves it to the end.
    package mutating func move(_ kind: PerformanceModuleKind, before target: PerformanceModuleKind?) {
        guard kind != target, let from = order.firstIndex(of: kind) else { return }
        order.remove(at: from)
        if let target, let to = order.firstIndex(of: target) {
            order.insert(kind, at: to)
        } else {
            order.append(kind)
        }
    }

    package mutating func moveToStart(_ kind: PerformanceModuleKind) {
        guard let index = order.firstIndex(of: kind), index > 0 else { return }
        order.insert(order.remove(at: index), at: 0)
    }

    package mutating func moveToEnd(_ kind: PerformanceModuleKind) {
        move(kind, before: nil)
    }
}

extension NetworkInterfaceSelection {
    /// UserDefaults key read by the sampling loop and the Performance network card.
    package static let defaultsKey = "halcyon.performance.networkSelection"

    package static func stored(in defaults: UserDefaults = .standard) -> Self {
        Self(storageValue: defaults.string(forKey: defaultsKey))
    }
}
