import Foundation

struct NetworkCounterSnapshot {
    let interfaces: [NetworkInterfaceInfo]
    let counters: [NetworkInterfaceIdentity: ByteCounters]
}

struct NetworkSelectionRateResolution {
    let downloadBytesPerSecond: Double?
    let uploadBytesPerSecond: Double?
    let interfaceName: String?
    let connected: Bool?

    static var unknown: Self {
        Self(downloadBytesPerSecond: nil, uploadBytesPerSecond: nil, interfaceName: nil, connected: nil)
    }
    static var disconnected: Self {
        Self(downloadBytesPerSecond: nil, uploadBytesPerSecond: nil, interfaceName: nil, connected: false)
    }
}

enum NetworkSelectionRates {
    static func resolve(
        selection: NetworkInterfaceSelection,
        primary: String?,
        previous: NetworkCounterSnapshot?,
        current: NetworkCounterSnapshot?,
        seconds: Double
    ) -> NetworkSelectionRateResolution {
        guard let current else { return .unknown }

        switch selection {
        case .automatic:
            guard let primary else { return .disconnected }
            return resolveSingle(name: primary, current: current, previous: previous, seconds: seconds)
        case .interface(let name):
            return resolveSingle(name: name, current: current, previous: previous, seconds: seconds)
        case .allPhysical:
            return resolvePhysicalInterfaces(current: current, previous: previous, seconds: seconds)
        }
    }

    private static func resolveSingle(
        name: String,
        current: NetworkCounterSnapshot,
        previous: NetworkCounterSnapshot?,
        seconds: Double
    ) -> NetworkSelectionRateResolution {
        guard let interface = current.interfaces.first(where: { $0.name == name }), interface.isConnected else {
            return .disconnected
        }
        guard let currentCounter = counter(named: name, in: current) else { return .unknown }
        guard let previous,
              let previousInterface = previous.interfaces.first(where: { $0.name == name }), previousInterface.isConnected,
              let previousCounter = previous.counters[currentCounter.identity],
              let rates = rates(previous: previousCounter, current: currentCounter.value, seconds: seconds) else {
            return NetworkSelectionRateResolution(
                downloadBytesPerSecond: nil,
                uploadBytesPerSecond: nil,
                interfaceName: name,
                connected: true
            )
        }
        return NetworkSelectionRateResolution(
            downloadBytesPerSecond: rates.read,
            uploadBytesPerSecond: rates.written,
            interfaceName: name,
            connected: true
        )
    }

    private static func resolvePhysicalInterfaces(
        current: NetworkCounterSnapshot,
        previous: NetworkCounterSnapshot?,
        seconds: Double
    ) -> NetworkSelectionRateResolution {
        var selectedCount = 0
        var previousSelectedCount = 0
        var downloadRate = 0.0
        var uploadRate = 0.0
        var allRatesAvailable = previous != nil

        if let previous {
            for interface in previous.interfaces where interface.kind.isPhysical && interface.isConnected {
                previousSelectedCount += 1
            }
        }

        for interface in current.interfaces where interface.kind.isPhysical && interface.isConnected {
            selectedCount += 1
            guard let currentCounter = counter(named: interface.name, in: current) else { return .unknown }
            guard let previous,
                  let previousInterface = previous.interfaces.first(where: { $0.name == interface.name }),
                  previousInterface.kind.isPhysical, previousInterface.isConnected,
                  let previousCounter = previous.counters[currentCounter.identity],
                  let rates = rates(previous: previousCounter, current: currentCounter.value, seconds: seconds) else {
                allRatesAvailable = false
                continue
            }
            downloadRate += rates.read
            uploadRate += rates.written
        }

        guard selectedCount > 0 else { return .disconnected }
        guard let previous else {
            return NetworkSelectionRateResolution(
                downloadBytesPerSecond: nil,
                uploadBytesPerSecond: nil,
                interfaceName: nil,
                connected: true
            )
        }
        if previousSelectedCount != selectedCount { allRatesAvailable = false }
        guard allRatesAvailable, downloadRate.isFinite, uploadRate.isFinite else {
            return NetworkSelectionRateResolution(
                downloadBytesPerSecond: nil,
                uploadBytesPerSecond: nil,
                interfaceName: nil,
                connected: true
            )
        }
        return NetworkSelectionRateResolution(
            downloadBytesPerSecond: downloadRate,
            uploadBytesPerSecond: uploadRate,
            interfaceName: nil,
            connected: true
        )
    }

    private static func counter(
        named name: String,
        in snapshot: NetworkCounterSnapshot
    ) -> (identity: NetworkInterfaceIdentity, value: ByteCounters)? {
        for (identity, value) in snapshot.counters where identity.name == name {
            return (identity, value)
        }
        return nil
    }

    private static func rates(previous: ByteCounters, current: ByteCounters, seconds: Double) -> (read: Double, written: Double)? {
        guard let read = CounterRates.rate(previous: previous.read, current: current.read, seconds: seconds, wraps32Bit: true),
              let written = CounterRates.rate(previous: previous.written, current: current.written, seconds: seconds, wraps32Bit: true) else {
            return nil
        }
        return (read, written)
    }
}
