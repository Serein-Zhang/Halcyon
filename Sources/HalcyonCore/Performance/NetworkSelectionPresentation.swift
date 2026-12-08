import Foundation
import HalcyonPlatform

package enum NetworkSelectionPresentation {
    package struct MenuEntry: Hashable {
        package let title: String
        package let detail: String?
        package let selection: NetworkInterfaceSelection

        package init(title: String, detail: String?, selection: NetworkInterfaceSelection) {
            self.title = title
            self.detail = detail
            self.selection = selection
        }
    }

    package struct MenuSection: Hashable {
        package let title: String?
        package let entries: [MenuEntry]

        package init(title: String?, entries: [MenuEntry]) {
            self.title = title
            self.entries = entries
        }
    }

    package static func interfaceLabel(_ info: NetworkInterfaceInfo) -> String {
        let title = info.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? categoryLabel(info.kind)
        return String(localized: "\(title)（\(info.name)）")
    }

    package static func interfaceLabel(name: String, interfaces: [NetworkInterfaceInfo]?) -> String {
        guard let info = interfaces?.first(where: { $0.name == name }) else { return name }
        return interfaceLabel(info)
    }

    package static func selectionLabel(
        _ selection: NetworkInterfaceSelection,
        metrics: SystemMetrics?) -> String
    {
        switch selection {
        case .automatic:
            guard let name = metrics?.networkPrimaryInterfaceName ?? metrics?.networkInterfaceName else {
                return String(localized: "自动选择")
            }
            let label = interfaceLabel(name: name, interfaces: metrics?.networkInterfaces)
            return String(localized: "自动 · \(label)")
        case .allPhysical:
            return String(localized: "全部物理接口合计")
        case .interface(let name):
            return interfaceLabel(name: name, interfaces: metrics?.networkInterfaces)
        }
    }

    package static func disconnectedText(_ metrics: SystemMetrics?) -> String? {
        guard metrics?.networkConnected == false else { return nil }
        return String(localized: "未连接")
    }

    package static func menuSections(
        interfaces: [NetworkInterfaceInfo]?,
        selection: NetworkInterfaceSelection,
        primaryName: String?) -> [MenuSection]
    {
        let selectedName: String? = if case .interface(let name) = selection { name } else { nil }
        let primaryDetail = primaryName.map { interfaceLabel(name: $0, interfaces: interfaces) }
            ?? String(localized: "未连接")
        let connectedPhysicalCount = interfaces?.reduce(into: 0) { count, info in
            if info.kind.isPhysical && info.isConnected { count += 1 }
        } ?? 0
        let physicalSummaryDetail = connectedPhysicalCount == 0
            ? String(localized: "未连接")
            : String(localized: "\(connectedPhysicalCount) 个已连接")

        var sections = [MenuSection(title: nil, entries: [
            MenuEntry(
                title: String(localized: "自动选择"),
                detail: primaryDetail,
                selection: .automatic),
            MenuEntry(
                title: String(localized: "全部物理接口合计"),
                detail: physicalSummaryDetail,
                selection: .allPhysical),
        ])]

        var physicalEntries = (interfaces ?? [])
            .filter { $0.kind.isPhysical }
            .map { info in
                MenuEntry(
                    title: interfaceLabel(info),
                    detail: info.isConnected ? nil : String(localized: "未连接"),
                    selection: .interface(info.name))
            }
        if let selectedName, interfaces?.contains(where: { $0.name == selectedName }) != true {
            physicalEntries.append(MenuEntry(
                title: interfaceLabel(name: selectedName, interfaces: interfaces),
                detail: String(localized: "未连接"),
                selection: .interface(selectedName)))
        }
        if !physicalEntries.isEmpty {
            sections.append(MenuSection(title: String(localized: "网络接口"), entries: physicalEntries))
        }

        let secondaryEntries = (interfaces ?? [])
            .filter { info in
                (info.kind == .vpn || info.kind == .virtual)
                    && (info.isConnected || info.name == selectedName)
            }
            .map { info in
                MenuEntry(
                    title: interfaceLabel(info),
                    detail: info.isConnected ? nil : String(localized: "未连接"),
                    selection: .interface(info.name))
            }
        if !secondaryEntries.isEmpty {
            sections.append(MenuSection(
                title: String(localized: "VPN 与虚拟接口"),
                entries: secondaryEntries))
        }

        return sections
    }

    private static func categoryLabel(_ kind: NetworkInterfaceKind) -> String {
        switch kind {
        case .wifi:
            String(localized: "Wi‑Fi")
        case .ethernet:
            String(localized: "以太网")
        case .vpn:
            String(localized: "VPN")
        case .virtual:
            String(localized: "虚拟接口")
        }
    }
}
