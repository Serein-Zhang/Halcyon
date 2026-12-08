import Testing

@testable import HalcyonPlatform

private func networkInfo(
    _ name: String,
    kind: NetworkInterfaceKind = .ethernet,
    connected: Bool = true
) -> NetworkInterfaceInfo {
    NetworkInterfaceInfo(name: name, displayName: nil, kind: kind, isConnected: connected)
}

private func networkSnapshot(
    interfaces: [NetworkInterfaceInfo],
    counters: [(String, UInt32, UInt32, UInt64, UInt64)]
) -> NetworkCounterSnapshot {
    var values: [NetworkInterfaceIdentity: ByteCounters] = [:]
    for (name, index, linkState, read, written) in counters {
        values[NetworkInterfaceIdentity(name: name, index: index, linkState: linkState)] = ByteCounters(read: read, written: written)
    }
    return NetworkCounterSnapshot(interfaces: interfaces, counters: values)
}

@Test func automaticUsesAndFollowsTheCurrentPrimaryIncludingVpn() {
    let previous = networkSnapshot(
        interfaces: [networkInfo("en0"), networkInfo("utun4", kind: .vpn)],
        counters: [("en0", 4, 3, 100, 300), ("utun4", 14, 3, 200, 500)]
    )
    let current = networkSnapshot(
        interfaces: [networkInfo("en0"), networkInfo("utun4", kind: .vpn)],
        counters: [("en0", 4, 3, 150, 340), ("utun4", 14, 3, 260, 540)]
    )

    let result = NetworkSelectionRates.resolve(
        selection: .automatic, primary: "utun4", previous: previous, current: current, seconds: 2
    )
    #expect(result.connected == true)
    #expect(result.interfaceName == "utun4")
    #expect(result.downloadBytesPerSecond == 30)
    #expect(result.uploadBytesPerSecond == 20)
}

@Test func selectedInterfaceDisappearanceAndRecoveryRebaselineRates() {
    let previous = networkSnapshot(
        interfaces: [networkInfo("en0")], counters: [("en0", 4, 3, 100, 200)]
    )
    let disconnected = networkSnapshot(interfaces: [], counters: [])
    let missing = NetworkSelectionRates.resolve(
        selection: .interface("en0"), primary: nil, previous: previous, current: disconnected, seconds: 1
    )
    #expect(missing.connected == false)
    #expect(missing.downloadBytesPerSecond == nil)
    #expect(missing.uploadBytesPerSecond == nil)

    let restored = networkSnapshot(
        interfaces: [networkInfo("en0")], counters: [("en0", 4, 3, 150, 240)]
    )
    let firstRestoredSample = NetworkSelectionRates.resolve(
        selection: .interface("en0"), primary: nil, previous: disconnected, current: restored, seconds: 1
    )
    #expect(firstRestoredSample.connected == true)
    #expect(firstRestoredSample.downloadBytesPerSecond == nil)

    let next = networkSnapshot(
        interfaces: [networkInfo("en0")], counters: [("en0", 4, 3, 190, 260)]
    )
    let recovered = NetworkSelectionRates.resolve(
        selection: .interface("en0"), primary: nil, previous: restored, current: next, seconds: 2
    )
    #expect(recovered.downloadBytesPerSecond == 20)
    #expect(recovered.uploadBytesPerSecond == 10)
}

@Test func automaticPrimaryChangeUsesTheNewInterfacesSavedCounter() {
    let previous = networkSnapshot(
        interfaces: [networkInfo("en0"), networkInfo("en1")],
        counters: [("en0", 4, 3, 100, 200), ("en1", 5, 3, 500, 700)]
    )
    let current = networkSnapshot(
        interfaces: [networkInfo("en0"), networkInfo("en1")],
        counters: [("en0", 4, 3, 120, 210), ("en1", 5, 3, 560, 740)]
    )

    let result = NetworkSelectionRates.resolve(
        selection: .automatic, primary: "en1", previous: previous, current: current, seconds: 2
    )
    #expect(result.interfaceName == "en1")
    #expect(result.downloadBytesPerSecond == 30)
    #expect(result.uploadBytesPerSecond == 20)
}

@Test func allPhysicalSumsConnectedPhysicalInterfacesOnly() {
    let previous = networkSnapshot(
        interfaces: [
            networkInfo("en0", kind: .wifi),
            networkInfo("en5", kind: .ethernet),
            networkInfo("utun3", kind: .vpn),
            networkInfo("en6", kind: .ethernet, connected: false),
        ],
        counters: [("en0", 4, 3, 100, 200), ("en5", 5, 3, 300, 400),
                   ("utun3", 13, 3, 500, 600), ("en6", 6, 1, 700, 800)]
    )
    let current = networkSnapshot(
        interfaces: [
            networkInfo("en0", kind: .wifi),
            networkInfo("en5", kind: .ethernet),
            networkInfo("utun3", kind: .vpn),
            networkInfo("en6", kind: .ethernet, connected: false),
        ],
        counters: [("en0", 4, 3, 160, 230), ("en5", 5, 3, 360, 440),
                   ("utun3", 13, 3, 900, 1_000), ("en6", 6, 1, 1_000, 1_100)]
    )

    let result = NetworkSelectionRates.resolve(
        selection: .allPhysical, primary: "utun3", previous: previous, current: current, seconds: 2
    )
    #expect(result.connected == true)
    #expect(result.interfaceName == nil)
    #expect(result.downloadBytesPerSecond == 60)
    #expect(result.uploadBytesPerSecond == 35)
}

@Test func selectingAnotherConnectedInterfaceUsesItsExistingBaselineImmediately() {
    let previous = networkSnapshot(
        interfaces: [networkInfo("en0"), networkInfo("en1")],
        counters: [("en0", 4, 3, 100, 100), ("en1", 5, 3, 700, 900)]
    )
    let current = networkSnapshot(
        interfaces: [networkInfo("en0"), networkInfo("en1")],
        counters: [("en0", 4, 3, 120, 130), ("en1", 5, 3, 760, 940)]
    )

    let result = NetworkSelectionRates.resolve(
        selection: .interface("en1"), primary: "en0", previous: previous, current: current, seconds: 2
    )
    #expect(result.downloadBytesPerSecond == 30)
    #expect(result.uploadBytesPerSecond == 20)
}

@Test func networkByteRatesHandle32BitWraparound() {
    let previous = networkSnapshot(
        interfaces: [networkInfo("en0")],
        counters: [("en0", 4, 3, UInt64(UInt32.max) - 9, UInt64(UInt32.max) - 19)]
    )
    let current = networkSnapshot(
        interfaces: [networkInfo("en0")], counters: [("en0", 4, 3, 10, 10)]
    )

    let result = NetworkSelectionRates.resolve(
        selection: .interface("en0"), primary: nil, previous: previous, current: current, seconds: 2
    )
    #expect(result.downloadBytesPerSecond == 10)
    #expect(result.uploadBytesPerSecond == 15)
}

@Test func ipv4LinkLocalAddressesDoNotCountAsNetworkConnectivity() {
    #expect(!NetworkAddressClassification.isUsableIPv4(hostOrderAddress: 0xA9FE_0102))
    #expect(NetworkAddressClassification.isUsableIPv4(hostOrderAddress: 0xC0A8_0102))
}
