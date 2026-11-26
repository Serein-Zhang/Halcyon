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
    /// Total throughput across physical Ethernet/Wi-Fi interfaces, excluding loopback and virtual interfaces.
    package var networkDownloadBytesPerSecond: Double?
    package var networkUploadBytesPerSecond: Double?
    /// The system's primary IPv4 or IPv6 interface, when it is a physical interface.
    package var networkInterfaceName: String?
    package var gpuUsagePercent: Double?

    package init() {}
}
