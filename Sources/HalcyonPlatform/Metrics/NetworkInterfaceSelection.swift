import Foundation

/// Which network the rate readings measure. The same choice drives the Performance page, the
/// Overview network tile, the menu-bar rate items and the recorded history.
package enum NetworkInterfaceSelection: Hashable, Sendable {
    /// Follows the system's current primary interface (IPv4, then IPv6), whatever its kind.
    case automatic
    /// Sum of every connected physical (Wi‑Fi or Ethernet) interface.
    case allPhysical
    /// One interface by BSD name, e.g. `en0`. It keeps being measured after it disconnects and
    /// resumes automatically when an interface with that name returns.
    case interface(String)

    package static let `default`: Self = .automatic

    /// Stored form: `auto`, `all` or `if:<BSD name>`. Unknown or empty values read as `.automatic`.
    package init(storageValue: String?) {
        switch storageValue {
        case "all":
            self = .allPhysical
        case let value? where value.hasPrefix("if:") && value.count > 3:
            self = .interface(String(value.dropFirst(3)))
        default:
            self = .automatic
        }
    }

    package var storageValue: String {
        switch self {
        case .automatic: "auto"
        case .allPhysical: "all"
        case .interface(let name): "if:\(name)"
        }
    }
}

package enum NetworkInterfaceKind: String, Hashable, Sendable {
    case wifi
    case ethernet
    /// Tunnels such as `utun*`, `ipsec*` and `ppp*`.
    case vpn
    /// Bridges, AWDL, low-latency WLAN, Apple internal links and other software interfaces.
    case virtual

    package var isPhysical: Bool { self == .wifi || self == .ethernet }
}

/// An interface the user can choose. Loopback is never listed.
package struct NetworkInterfaceInfo: Hashable, Sendable, Identifiable {
    /// BSD name, e.g. `en0`.
    package let name: String
    /// The system's localized service name, e.g. "Wi‑Fi" or "USB 10/100/1000 LAN"; nil when the
    /// system configuration has no name for it.
    package let displayName: String?
    package let kind: NetworkInterfaceKind
    /// Up, running and holding at least one IPv4 or non-link-local IPv6 address.
    package let isConnected: Bool

    package var id: String { name }

    package init(name: String, displayName: String?, kind: NetworkInterfaceKind, isConnected: Bool) {
        self.name = name
        self.displayName = displayName
        self.kind = kind
        self.isConnected = isConnected
    }
}
