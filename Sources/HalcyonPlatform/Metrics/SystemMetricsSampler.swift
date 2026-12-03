import Darwin
import Foundation
import IOKit
import SystemConfiguration

/// Arithmetic is kept independent of the kernel calls so missing and reset counters stay missing.
struct ByteCounters: Equatable {
    let read: UInt64
    let written: UInt64
}

enum CounterRates {
    static func rate(previous: UInt64, current: UInt64, seconds: Double, wraps32Bit: Bool) -> Double? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        let delta: UInt64
        if wraps32Bit {
            guard previous <= UInt32.max, current <= UInt32.max else { return nil }
            delta = UInt64(UInt32(current) &- UInt32(previous))
        } else {
            guard current >= previous else { return nil }
            delta = current - previous
        }
        let result = Double(delta) / seconds
        return result.isFinite ? result : nil
    }

    static func rates<Key: Hashable>(
        previous: [Key: ByteCounters], current: [Key: ByteCounters], seconds: Double, wraps32Bit: Bool
    ) -> (read: Double, written: Double)? {
        // Adding/removing a device cannot be reconstructed from two aggregate counters.
        guard !current.isEmpty, current.count == previous.count else { return nil }
        var read = 0.0
        var written = 0.0
        for (key, value) in current {
            guard let old = previous[key],
                  let readRate = rate(previous: old.read, current: value.read, seconds: seconds, wraps32Bit: wraps32Bit),
                  let writeRate = rate(previous: old.written, current: value.written, seconds: seconds, wraps32Bit: wraps32Bit)
            else { return nil }
            read += readRate
            written += writeRate
        }
        return read.isFinite && written.isFinite ? (read, written) : nil
    }
}

enum MemoryCalculations {
    /// Activity Monitor's used-memory approximation: anonymous app pages excluding purgeable
    /// pages, plus wired pages and the physical pages occupied by the compressor. Cached files
    /// are not counted as used; compressed logical pages must not be counted a second time.
    static func usedBytes(
        internalPages: UInt64, purgeablePages: UInt64, wiredPages: UInt64,
        compressedPages: UInt64, pageSize: UInt64
    ) -> UInt64? {
        guard pageSize > 0, internalPages >= purgeablePages else { return nil }
        let (appAndWired, firstOverflow) = (internalPages - purgeablePages).addingReportingOverflow(wiredPages)
        let (total, secondOverflow) = appAndWired.addingReportingOverflow(compressedPages)
        let (bytes, thirdOverflow) = total.multipliedReportingOverflow(by: pageSize)
        return firstOverflow || secondOverflow || thirdOverflow ? nil : bytes
    }

    static func cachedBytes(externalPages: UInt64, purgeablePages: UInt64, pageSize: UInt64) -> UInt64? {
        guard pageSize > 0 else { return nil }
        let (pages, sumOverflow) = externalPages.addingReportingOverflow(purgeablePages)
        let (bytes, productOverflow) = pages.multipliedReportingOverflow(by: pageSize)
        return sumOverflow || productOverflow ? nil : bytes
    }
}

private struct CounterSnapshot<Key: Hashable> {
    let time: TimeInterval
    let counters: [Key: ByteCounters]
}
struct NetworkInterfaceIdentity: Hashable {
    let name: String
    let index: UInt32
    let linkState: UInt32
}

/// Uses only read-only Mach, Darwin and IOKit queries. Unavailable or sandbox-denied sources
/// remain nil. All delta measurements use monotonic uptime and need a previous successful read.
final class SystemMetricsSampler {
    private var cpu = CPUUsageSampler()
    private let hostPort = mach_host_self()
    private let pageSize = getpagesize()
    private var physicalMemoryBytes: UInt64?
    private let levels = SystemMetricsSampler.performanceLevels()
    private lazy var coreCounts = Self.classifyCoreCounts(levels)
    private var previousDisk: CounterSnapshot<UInt64>?
    private var previousNetwork: CounterSnapshot<NetworkInterfaceIdentity>?
    private var diskServices: [io_object_t]?
    private var diskRegistryIDs: [UInt64]?
    private var gpuServices: [io_object_t]?
    private var physicalInterfaces: Set<String>?
    private var registryRefreshTime: TimeInterval?
    private var volumeTotal: UInt64?
    private var volumeAvailable: UInt64?

    deinit {
        mach_port_deallocate(mach_task_self_, hostPort)
        diskServices?.forEach { IOObjectRelease($0) }
        gpuServices?.forEach { IOObjectRelease($0) }
    }

    /// Discard old baselines after sampling resumes so the first rates are nil, not gap averages.
    func resetBaselines() {
        cpu.reset()
        previousDisk = nil
        previousNetwork = nil
    }

    static func classifyCoreCounts(_ levels: [CPUPerformanceLevel]?) -> (performance: Int, efficiency: Int)? {
        guard let levels, !levels.isEmpty else { return nil }
        // On the tested Mac17,9, ioreg logical CPUs 0...9 are M and 10...14 P, while sysctl
        // names the tiers Performance (10) and Super (5), not Efficiency and Performance.
        // Never relabel perflevel1 as efficiency merely because of its index.
        var performance = 0
        var efficiency = 0
        for level in levels {
            guard let name = level.name?.lowercased(), let count = level.logicalCPUCount else { return nil }
            if name.contains("efficien") {
                efficiency += count
            } else if name.contains("performance") {
                performance += count
            } else {
                return nil
            }
        }
        return (performance, efficiency)
    }

    /// XNU's sysctl converts its internal levels to dispatch's 1/2/4 event flags.
    static func memoryPressure(_ value: Int?) -> MemoryPressure? {
        switch value {
        case 1: .normal
        case 2: .warning
        case 4: .critical
        default: nil
        }
    }

    func sample(includeDetails: Bool) -> SystemMetrics {
        let now = ProcessInfo.processInfo.systemUptime
        // Registry traversal and filesystem capacity queries are relatively expensive. Discovery
        // and capacity are cached for 30 s; CPU, VM, device counters and GPU usage remain live.
        if registryRefreshTime.map({ now - $0 >= 30 }) ?? true {
            refreshRegistry()
            readVolume()
            registryRefreshTime = now
        }

        var result = SystemMetrics()
        let usage = cpu.sample(includeCores: includeDetails)
        result.cpuUsage = usage.total
        result.cpuCoreUsage = usage.cores
        result.cpuPerformanceLevels = levels
        result.performanceCoreCount = coreCounts?.performance
        result.efficiencyCoreCount = coreCounts?.efficiency
        if includeDetails {
            withUnsafeTemporaryAllocation(of: Double.self, capacity: 3) { load in
                let loaded = getloadavg(load.baseAddress!, Int32(load.count))
                if loaded >= 1 { result.loadAverage1 = load[0] }
                if loaded >= 2 { result.loadAverage5 = load[1] }
                if loaded >= 3 { result.loadAverage15 = load[2] }
            }
        }

        readMemory(into: &result, includeSwap: includeDetails)
        result.diskTotalBytes = volumeTotal
        result.diskAvailableBytes = volumeAvailable
        let disk = readDiskCounters()
        if let disk, let previousDisk,
           let rates = CounterRates.rates(previous: previousDisk.counters, current: disk,
                                          seconds: now - previousDisk.time, wraps32Bit: false) {
            result.diskReadBytesPerSecond = rates.read
            result.diskWriteBytesPerSecond = rates.written
        }
        previousDisk = disk.map { CounterSnapshot(time: now, counters: $0) }

        let network = readNetworkCounters()
        if let network, let previousNetwork,
           let rates = CounterRates.rates(previous: previousNetwork.counters, current: network,
                                          seconds: now - previousNetwork.time, wraps32Bit: true) {
            result.networkDownloadBytesPerSecond = rates.read
            result.networkUploadBytesPerSecond = rates.written
        }
        previousNetwork = network.map { CounterSnapshot(time: now, counters: $0) }
        if includeDetails, let physicalInterfaces, !physicalInterfaces.isEmpty {
            result.networkInterfaceName = primaryInterface().flatMap {
                physicalInterfaces.contains($0) ? $0 : nil
            }
        }
        result.gpuUsagePercent = readGPUUsage()
        return result
    }

    private static func intSysctl(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0, size == MemoryLayout<Int32>.size, value >= 0 else { return nil }
        return Int(value)
    }

    private static func stringSysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0, size <= 4096 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0, size <= bytes.count else { return nil }
        return String(decoding: bytes.prefix(size).prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func performanceLevels() -> [CPUPerformanceLevel]? {
        guard let count = intSysctl("hw.nperflevels"), count > 0, count <= 32 else { return nil }
        let levels = (0..<count).map { index in
            CPUPerformanceLevel(index: index, name: stringSysctl("hw.perflevel\(index).name"),
                                logicalCPUCount: intSysctl("hw.perflevel\(index).logicalcpu"))
        }
        return levels.contains { $0.name != nil || $0.logicalCPUCount != nil } ? levels : nil
    }

    private func readMemory(into metrics: inout SystemMetrics, includeSwap: Bool) {
        if physicalMemoryBytes == nil {
            var total: UInt64 = 0
            var size = MemoryLayout<UInt64>.size
            if sysctlbyname("hw.memsize", &total, &size, nil, 0) == 0,
               size == MemoryLayout<UInt64>.size, total > 0 {
                physicalMemoryBytes = total
            }
        }
        metrics.memoryTotalBytes = physicalMemoryBytes
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        if status == KERN_SUCCESS, pageSize > 0,
           let lastOffset = MemoryLayout<vm_statistics64>.offset(of: \.internal_page_count),
           Int(count) * MemoryLayout<integer_t>.size >= lastOffset + MemoryLayout<natural_t>.size {
            let page = UInt64(pageSize)
            let internalPages = UInt64(stats.internal_page_count)
            let purgeable = UInt64(stats.purgeable_count)
            let wired = UInt64(stats.wire_count)
            let compressed = UInt64(stats.compressor_page_count)
            metrics.memoryUsedBytes = MemoryCalculations.usedBytes(
                internalPages: internalPages, purgeablePages: purgeable, wiredPages: wired,
                compressedPages: compressed, pageSize: page)
            let wiredBytes = wired.multipliedReportingOverflow(by: page)
            let compressedBytes = compressed.multipliedReportingOverflow(by: page)
            metrics.memoryWiredBytes = wiredBytes.overflow ? nil : wiredBytes.partialValue
            metrics.memoryCompressedBytes = compressedBytes.overflow ? nil : compressedBytes.partialValue
            metrics.memoryCachedBytes = MemoryCalculations.cachedBytes(
                externalPages: UInt64(stats.external_page_count), purgeablePages: purgeable, pageSize: page)
        }
        if includeSwap {
            var swap = xsw_usage()
            var size = MemoryLayout<xsw_usage>.size
            if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0, size == MemoryLayout<xsw_usage>.size {
                metrics.swapUsedBytes = swap.xsu_used
                metrics.swapTotalBytes = swap.xsu_total
            }
        }
        metrics.memoryPressure = Self.memoryPressure(Self.intSysctl("kern.memorystatus_vm_pressure_level"))
    }

    private func readVolume() {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ])
        volumeTotal = values?.volumeTotalCapacity.flatMap { $0 >= 0 ? UInt64($0) : nil }
        volumeAvailable = values?.volumeAvailableCapacityForImportantUsage.flatMap { $0 >= 0 ? UInt64($0) : nil }
    }

    private static func services(matching name: String) -> [io_object_t]? {
        guard let matching = IOServiceMatching(name) else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var result: [io_object_t] = []
        while case let service = IOIteratorNext(iterator), service != 0 { result.append(service) }
        return result
    }

    private func refreshRegistry() {
        let disks = Self.services(matching: "IOBlockStorageDriver")
        let gpus = Self.services(matching: "IOAccelerator")
        let interfaces = Self.services(matching: "IOEthernetInterface")
        let registryIDs: [UInt64]? = disks.flatMap { services in
            var ids: [UInt64] = []
            ids.reserveCapacity(services.count)
            for service in services {
                var id: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS else { return nil }
                ids.append(id)
            }
            return ids
        }
        diskServices?.forEach { IOObjectRelease($0) }
        gpuServices?.forEach { IOObjectRelease($0) }
        diskServices = disks
        diskRegistryIDs = registryIDs
        gpuServices = gpus
        if let interfaces {
            var names = Set<String>()
            for service in interfaces {
                if let name = IORegistryEntryCreateCFProperty(service, "BSD Name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                   name.hasPrefix("en") {
                    names.insert(name)
                }
                IOObjectRelease(service)
            }
            physicalInterfaces = names
        } else {
            physicalInterfaces = nil
        }
    }

    private func readDiskCounters() -> [UInt64: ByteCounters]? {
        guard let diskServices, !diskServices.isEmpty,
              let diskRegistryIDs, diskRegistryIDs.count == diskServices.count else { return nil }
        var counters: [UInt64: ByteCounters] = [:]
        for (service, id) in zip(diskServices, diskRegistryIDs) {
            guard let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSDictionary,
                  let read = stats.object(forKey: "Bytes (Read)") as? NSNumber,
                  let written = stats.object(forKey: "Bytes (Write)") as? NSNumber else { return nil }
            counters[id] = ByteCounters(read: read.uint64Value, written: written.uint64Value)
        }
        return counters
    }

    private func readNetworkCounters() -> [NetworkInterfaceIdentity: ByteCounters]? {
        guard let physicalInterfaces, !physicalInterfaces.isEmpty else { return nil }
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }
        var counters: [NetworkInterfaceIdentity: ByteCounters] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let item = entry.pointee
            guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  item.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  let namePointer = item.ifa_name, let data = item.ifa_data else { continue }
            let name = String(cString: namePointer)
            guard physicalInterfaces.contains(name) else { continue }
            let index = Self.linkInterfaceIndex(from: address, name: name)
            guard index != 0 else { return nil }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            // Rebaseline on observed link-state changes. Some drivers update ifi_lastchange
            // every second, so it is not a stable interface identity. More than one full
            // 4 GiB wrap between samples cannot be inferred from the 32-bit counters.
            let state = item.ifa_flags & (UInt32(IFF_UP) | UInt32(IFF_RUNNING))
            let identity = NetworkInterfaceIdentity(name: name, index: index, linkState: state)
            counters[identity] = ByteCounters(read: UInt64(stats.ifi_ibytes), written: UInt64(stats.ifi_obytes))
        }
        return counters.isEmpty ? nil : counters
    }
    /// Reads the `sockaddr_dl` index when its field is present and aligned; unusual malformed
    /// entries retain the existing name-based lookup as a conservative fallback.
    private static func linkInterfaceIndex(from address: UnsafeMutablePointer<sockaddr>, name: String) -> UInt32 {
        guard let indexOffset = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_index),
              Int(address.pointee.sa_len) >= indexOffset + MemoryLayout<UInt16>.size,
              UInt(bitPattern: UnsafeRawPointer(address)) % UInt(MemoryLayout<sockaddr_dl>.alignment) == 0 else {
            return if_nametoindex(name)
        }
        let index = address.withMemoryRebound(to: sockaddr_dl.self, capacity: 1) {
            UInt32($0.pointee.sdl_index)
        }
        return index == 0 ? if_nametoindex(name) : index
    }

    private func primaryInterface() -> String? {
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let state = SCDynamicStoreCopyValue(nil, key as CFString) as? NSDictionary,
               let name = state.object(forKey: "PrimaryInterface") as? String { return name }
        }
        return nil
    }

    private func readGPUUsage() -> Double? {
        guard let gpuServices else { return nil }
        for service in gpuServices {
            guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSDictionary,
                  let number = stats.object(forKey: "Device Utilization %") as? NSNumber else { continue }
            let value = number.doubleValue
            if value.isFinite, (0...100).contains(value) { return value }
        }
        return nil
    }
}
