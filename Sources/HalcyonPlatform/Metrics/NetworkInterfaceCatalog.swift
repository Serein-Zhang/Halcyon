import Foundation
import SystemConfiguration

enum NetworkInterfaceCatalog {
    struct Entry {
        let displayName: String?
        let kind: NetworkInterfaceKind
    }

    static func read(physicalInterfaces: Set<String>) -> [String: Entry] {
        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var entries: [String: Entry] = [:]
        entries.reserveCapacity(interfaces.count)
        for interface in interfaces {
            guard let name = SCNetworkInterfaceGetBSDName(interface).map({ $0 as String }) else { continue }
            let localizedName = SCNetworkInterfaceGetLocalizedDisplayName(interface).map { $0 as String }
            let displayName = localizedName.flatMap { $0.isEmpty ? nil : $0 }
            let interfaceType = SCNetworkInterfaceGetInterfaceType(interface).map { $0 as String }
            entries[name] = Entry(
                displayName: displayName,
                kind: kind(name: name, interfaceType: interfaceType, physicalInterfaces: physicalInterfaces)
            )
        }
        return entries
    }

    static func entry(
        for name: String,
        in entries: [String: Entry],
        physicalInterfaces: Set<String>?
    ) -> Entry {
        if let entry = entries[name] { return entry }
        return Entry(
            displayName: nil,
            kind: kind(name: name, interfaceType: nil, physicalInterfaces: physicalInterfaces ?? [])
        )
    }

    static func kind(name: String, interfaceType: String?, physicalInterfaces: Set<String>) -> NetworkInterfaceKind {
        if interfaceType == (kSCNetworkInterfaceTypeIEEE80211 as String) { return .wifi }
        if physicalInterfaces.contains(name) { return .ethernet }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") || name.hasPrefix("ppp")
            || name.hasPrefix("gif") || name.hasPrefix("stf") {
            return .vpn
        }
        return .virtual
    }
}

enum NetworkAddressClassification {
    static func isUsableIPv4(hostOrderAddress: UInt32) -> Bool {
        hostOrderAddress != 0 && (hostOrderAddress & 0xFFFF_0000) != 0xA9FE_0000
    }

    static func isUsableIPv6(firstByte: UInt8, secondByte: UInt8) -> Bool {
        !(firstByte == 0xFE && secondByte & 0xC0 == 0x80)
    }
}
