import Testing

@testable import HalcyonCore
import HalcyonPlatform

@Suite
struct NetworkSelectionPresentationTests {
    @Test func interfaceLabelsUseDisplayNamesAndKindFallbacks() {
        #expect(NetworkSelectionPresentation.interfaceLabel(interface(
            "en0", displayName: nil, kind: .wifi, connected: true)) == String(localized: "Wi‑Fi（en0）"))
        #expect(NetworkSelectionPresentation.interfaceLabel(interface(
            "en1", displayName: "USB Wi-Fi", kind: .wifi, connected: true)) == String(localized: "USB Wi-Fi（en1）"))
        #expect(NetworkSelectionPresentation.interfaceLabel(interface(
            "en5", displayName: nil, kind: .ethernet, connected: true)) == String(localized: "以太网（en5）"))
        #expect(NetworkSelectionPresentation.interfaceLabel(interface(
            "utun4", displayName: nil, kind: .vpn, connected: true)) == String(localized: "VPN（utun4）"))
        #expect(NetworkSelectionPresentation.interfaceLabel(interface(
            "bridge100", displayName: nil, kind: .virtual, connected: true)) == String(localized: "虚拟接口（bridge100）"))
    }

    @Test func unknownInterfaceLabelFallsBackToBSDName() {
        let interfaces = [interface("en0", displayName: "Wi-Fi", kind: .wifi, connected: true)]
        #expect(NetworkSelectionPresentation.interfaceLabel(name: "en9", interfaces: interfaces) == "en9")
        #expect(NetworkSelectionPresentation.interfaceLabel(name: "en0", interfaces: nil) == "en0")
    }

    @Test func selectionLabelsResolveAutomaticAndExplicitSelections() {
        var metrics = SystemMetrics()
        metrics.networkPrimaryInterfaceName = "en0"
        metrics.networkInterfaceName = "en5"
        metrics.networkInterfaces = [
            interface("en0", displayName: nil, kind: .wifi, connected: true),
            interface("en5", displayName: nil, kind: .ethernet, connected: true),
        ]

        #expect(NetworkSelectionPresentation.selectionLabel(.automatic, metrics: metrics)
            == String(localized: "自动 · Wi‑Fi（en0）"))
        #expect(NetworkSelectionPresentation.selectionLabel(.allPhysical, metrics: metrics)
            == String(localized: "全部物理接口合计"))
        #expect(NetworkSelectionPresentation.selectionLabel(.interface("en5"), metrics: metrics)
            == String(localized: "以太网（en5）"))
        #expect(NetworkSelectionPresentation.selectionLabel(.interface("en9"), metrics: metrics) == "en9")

        metrics.networkPrimaryInterfaceName = nil
        #expect(NetworkSelectionPresentation.selectionLabel(.automatic, metrics: metrics)
            == String(localized: "自动 · 以太网（en5）"))
        metrics.networkInterfaceName = nil
        #expect(NetworkSelectionPresentation.selectionLabel(.automatic, metrics: metrics) == String(localized: "自动选择"))
        #expect(NetworkSelectionPresentation.selectionLabel(.automatic, metrics: nil) == String(localized: "自动选择"))
    }

    @Test func disconnectedTextOnlyAppearsForExplicitlyDisconnectedMetrics() {
        var metrics = SystemMetrics()
        metrics.networkConnected = false
        #expect(NetworkSelectionPresentation.disconnectedText(metrics) == String(localized: "未连接"))

        metrics.networkConnected = true
        #expect(NetworkSelectionPresentation.disconnectedText(metrics) == nil)
        metrics.networkConnected = nil
        #expect(NetworkSelectionPresentation.disconnectedText(metrics) == nil)
        #expect(NetworkSelectionPresentation.disconnectedText(nil) == nil)
    }

    @Test func menuSectionsGroupInterfacesAndPreserveConnectionState() {
        let interfaces = [
            interface("en0", displayName: nil, kind: .wifi, connected: true),
            interface("en5", displayName: "USB Ethernet", kind: .ethernet, connected: false),
            interface("utun4", displayName: "Work VPN", kind: .vpn, connected: true),
            interface("utun5", displayName: "Old VPN", kind: .vpn, connected: false),
            interface("bridge100", displayName: nil, kind: .virtual, connected: true),
            interface("awdl0", displayName: nil, kind: .virtual, connected: false),
            interface("llw0", displayName: nil, kind: .virtual, connected: false),
        ]
        let sections = NetworkSelectionPresentation.menuSections(
            interfaces: interfaces,
            selection: .interface("awdl0"),
            primaryName: "en0")

        #expect(sections.count == 3)
        #expect(sections[0].title == nil)
        #expect(sections[0].entries.map(\.title) == [String(localized: "自动选择"), String(localized: "全部物理接口合计")])
        #expect(sections[0].entries.map(\.selection) == [.automatic, .allPhysical])
        #expect(sections[0].entries[0].detail == String(localized: "Wi‑Fi（en0）"))
        #expect(sections[0].entries[1].detail == String(localized: "1 个已连接"))

        #expect(sections[1].title == String(localized: "网络接口"))
        #expect(sections[1].entries.map(\.selection) == [.interface("en0"), .interface("en5")])
        #expect(sections[1].entries[0].detail == nil)
        #expect(sections[1].entries[1].detail == String(localized: "未连接"))

        #expect(sections[2].title == String(localized: "VPN 与虚拟接口"))
        #expect(sections[2].entries.map(\.selection) == [.interface("utun4"), .interface("bridge100"), .interface("awdl0")])
        #expect(sections[2].entries.map(\.title) == [
            String(localized: "Work VPN（utun4）"),
            String(localized: "虚拟接口（bridge100）"),
            String(localized: "虚拟接口（awdl0）"),
        ])
        #expect(sections[2].entries[0].detail == nil)
        #expect(sections[2].entries[2].detail == String(localized: "未连接"))
    }

    @Test func missingSelectedInterfaceRemainsInPhysicalSection() {
        let sections = NetworkSelectionPresentation.menuSections(
            interfaces: [interface("en0", displayName: nil, kind: .wifi, connected: true)],
            selection: .interface("en9"),
            primaryName: nil)

        #expect(sections.count == 2)
        #expect(sections[0].entries[0].detail == String(localized: "未连接"))
        #expect(sections[1].title == String(localized: "网络接口"))
        #expect(sections[1].entries.map(\.selection) == [.interface("en0"), .interface("en9")])
        #expect(sections[1].entries[1].title == "en9")
        #expect(sections[1].entries[1].detail == String(localized: "未连接"))
    }

    @Test func emptyInterfaceGroupsAreOmittedAndPhysicalSummaryShowsDisconnected() {
        let sections = NetworkSelectionPresentation.menuSections(
            interfaces: [],
            selection: .automatic,
            primaryName: nil)

        #expect(sections.count == 1)
        #expect(sections[0].title == nil)
        #expect(sections[0].entries[0].detail == String(localized: "未连接"))
        #expect(sections[0].entries[1].detail == String(localized: "未连接"))
    }

    private func interface(
        _ name: String,
        displayName: String?,
        kind: NetworkInterfaceKind,
        connected: Bool) -> NetworkInterfaceInfo
    {
        NetworkInterfaceInfo(name: name, displayName: displayName, kind: kind, isConnected: connected)
    }
}
