import Foundation

/// The operating system's names are retained: newer Macs can have Super and Performance
/// tiers instead of the commonly assumed Performance and Efficiency pair.
package struct CPUPerformanceLevel: Equatable, Sendable {
    package let index: Int
    package let name: String?
    package let logicalCPUCount: Int?
}

package enum MemoryPressure: String, Equatable, Sendable {
    case normal, warning, critical
}

/// Missing or inaccessible measurements remain nil. CPU fractions are 0...1; GPU is 0...100.
package struct SystemMetrics: Equatable, Sendable {
    package var cpuCoreUsage: [Double]?
    package var cpuUsage: Double?
    package var performanceCoreCount: Int?
    package var efficiencyCoreCount: Int?
    package var cpuPerformanceLevels: [CPUPerformanceLevel]?
    package var loadAverage1: Double?
    package var loadAverage5: Double?
    package var loadAverage15: Double?

    package var memoryTotalBytes: UInt64?
    package var memoryUsedBytes: UInt64?
    package var memoryWiredBytes: UInt64?
    package var memoryCompressedBytes: UInt64?
    package var memoryCachedBytes: UInt64?
    package var swapUsedBytes: UInt64?
    package var swapTotalBytes: UInt64?
    package var memoryPressure: MemoryPressure?

    package var diskTotalBytes: UInt64?
    package var diskAvailableBytes: UInt64?
    /// Total throughput across the readable IOBlockStorageDriver devices.
    package var diskReadBytesPerSecond: Double?
    package var diskWriteBytesPerSecond: Double?
    /// Rates for the chosen `NetworkInterfaceSelection`; nil while it is disconnected, on the
    /// first sample after a change of the measured interfaces, or when counters are unreadable.
    package var networkDownloadBytesPerSecond: Double?
    package var networkUploadBytesPerSecond: Double?
    /// BSD name of the single interface measured (the primary for `.automatic`, the chosen one for
    /// `.interface`); nil for `.allPhysical` and when nothing is measured.
    package var networkInterfaceName: String?
    /// The system's current primary interface (IPv4, then IPv6), whatever the selection; nil when
    /// there is none or it cannot be read.
    package var networkPrimaryInterfaceName: String?
    /// The selection these network fields were sampled with.
    package var networkSelection: NetworkInterfaceSelection = .automatic
    /// false when the chosen network is absent or not connected (no primary interface, the chosen
    /// interface is missing or down, or no physical interface is connected); nil when unreadable.
    package var networkConnected: Bool?
    /// Every non-loopback interface, physical first (Wi‑Fi, Ethernet), then VPN, then virtual;
    /// connected before disconnected within a kind, then by BSD name. nil when unreadable.
    package var networkInterfaces: [NetworkInterfaceInfo]?
    package var gpuUsagePercent: Double?

    package init() {}
}
