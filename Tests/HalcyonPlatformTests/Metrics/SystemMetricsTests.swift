import Testing

@testable import HalcyonPlatform

@Test func byteRatesHandleWrapResetsAndInvalidIntervals() {
    #expect(CounterRates.rate(previous: 1_000, current: 1_600, seconds: 2, wraps32Bit: false) == 300)
    #expect(CounterRates.rate(previous: UInt64(UInt32.max) - 9, current: 10, seconds: 2, wraps32Bit: true) == 10)
    #expect(CounterRates.rate(previous: 100, current: 0, seconds: 1, wraps32Bit: false) == nil)
    #expect(CounterRates.rate(previous: 0, current: 1, seconds: 0, wraps32Bit: false) == nil)
    #expect(CounterRates.rate(previous: 0, current: 1, seconds: .nan, wraps32Bit: false) == nil)
    #expect(CounterRates.rate(previous: UInt64(UInt32.max) + 1, current: 1, seconds: 1, wraps32Bit: true) == nil)
}

@Test func byteRatesCompareMatchingDevicesAndRebaselineAfterHotplug() {
    let en0 = NetworkInterfaceIdentity(name: "en0", index: 4, linkState: 3)
    let en1 = NetworkInterfaceIdentity(name: "en1", index: 5, linkState: 3)
    let oldEn0 = ByteCounters(read: UInt64(UInt32.max) - 9, written: 100)
    let oldEn1 = ByteCounters(read: 200, written: 400)
    let currentEn0 = ByteCounters(read: 10, written: 110)
    let currentEn1 = ByteCounters(read: 240, written: 410)
    let old = [en0: oldEn0, en1: oldEn1]
    let current = [en0: currentEn0, en1: currentEn1]
    let rates = CounterRates.rates(previous: old, current: current, seconds: 2, wraps32Bit: true)
    #expect(rates?.read == 30)
    #expect(rates?.written == 10)
    #expect(CounterRates.rates(previous: old, current: [en0: currentEn0], seconds: 2, wraps32Bit: true) == nil)
    let changedLinkState = NetworkInterfaceIdentity(name: "en0", index: 4, linkState: 1)
    #expect(CounterRates.rates(previous: [en0: oldEn0], current: [changedLinkState: currentEn0],
                               seconds: 2, wraps32Bit: true) == nil)
    #expect(CounterRates.rates(previous: [:] as [NetworkInterfaceIdentity: ByteCounters], current: [:],
                               seconds: 2, wraps32Bit: true) == nil)
}

@Test func memoryAccountingUsesAnonymousLessPurgeablePlusWiredAndCompressor() {
    #expect(MemoryCalculations.usedBytes(internalPages: 100, purgeablePages: 10, wiredPages: 20,
                                         compressedPages: 5, pageSize: 4096) == 115 * 4096)
    #expect(MemoryCalculations.cachedBytes(externalPages: 40, purgeablePages: 10, pageSize: 4096) == 50 * 4096)
    #expect(MemoryCalculations.usedBytes(internalPages: 9, purgeablePages: 10, wiredPages: 20,
                                         compressedPages: 5, pageSize: 4096) == nil)
    #expect(MemoryCalculations.usedBytes(internalPages: .max, purgeablePages: 0, wiredPages: 1,
                                         compressedPages: 0, pageSize: 4096) == nil)
    #expect(MemoryCalculations.cachedBytes(externalPages: .max, purgeablePages: 1, pageSize: 4096) == nil)
    #expect(MemoryCalculations.cachedBytes(externalPages: 1, purgeablePages: 0, pageSize: 0) == nil)
}

@Test func perCoreTicksPreserveMachOrderAndWeightedOverallUsage() {
    let previous: [UInt32] = [100, 50, 800, 0, 10, 10, 900, 0]
    let current: [UInt32] = [130, 60, 850, 10, 30, 10, 960, 0]
    let usage = CPUUsageSampler.busyFractions(previous: previous, current: current)
    #expect(usage.cores == [0.5, 0.25])
    #expect(usage.total == 70.0 / 180.0)
    #expect(CPUUsageSampler.busyFraction(previous: previous, current: current) == 70.0 / 180.0)
    let noSecondCoreDelta = CPUUsageSampler.busyFractions(
        previous: previous, current: [130, 60, 850, 10, 10, 10, 900, 0])
    #expect(noSecondCoreDelta.total == 0.5)
    #expect(noSecondCoreDelta.cores == nil)
}

@Test func cpuUsageSamplerResetDiscardsPreviousBaseline() {
    var sampler = CPUUsageSampler()
    _ = sampler.sample()
    sampler.reset()
    #expect(sampler.sample().total == nil)
}

@Test func samplingGroupsSkipUnrequestedDataAndResetResumedRates() {
    let monitor = HardwareMonitor()
    let initial = monitor.snapshot(groups: [.systemMetrics])
    #expect(initial.system != nil)

    let skipped = monitor.snapshot(groups: [])
    switch skipped.fans {
    case .notSampled: break
    default: Issue.record("Fans should be marked as not sampled")
    }
    #expect(skipped.system == nil)
    #expect(skipped.cpuUsage == nil)
    #expect(skipped.power.systemWatts == nil)
    #expect(skipped.power.adapterInputWatts == nil)
    #expect(skipped.power.battery == nil)
    #expect(skipped.power.adapter == nil)

    let resumed = monitor.snapshot(groups: [.systemMetrics])
    #expect(resumed.system != nil)
    #expect(resumed.cpuUsage == nil)
    #expect(resumed.system?.cpuCoreUsage == nil)
    #expect(resumed.system?.diskReadBytesPerSecond == nil)
    #expect(resumed.system?.diskWriteBytesPerSecond == nil)
    #expect(resumed.system?.networkDownloadBytesPerSecond == nil)
    #expect(resumed.system?.networkUploadBytesPerSecond == nil)
}

@Test func detailDemandSkipsWindowOnlyFields() {
    let monitor = HardwareMonitor()
    let idle = monitor.snapshot(groups: [.systemMetrics], includeSystemDetails: false).system
    #expect(idle?.loadAverage1 == nil)
    #expect(idle?.cpuCoreUsage == nil)
    #expect(idle?.swapTotalBytes == nil)
    #expect(idle?.networkInterfaceName == nil)

    let visible = monitor.snapshot(groups: [.systemMetrics], includeSystemDetails: true).system
    #expect(visible?.loadAverage1 != nil)
}

@Test func coreClassificationUsesNamesRatherThanPerfLevelOrder() {
    let named = [
        CPUPerformanceLevel(index: 0, name: "Performance", logicalCPUCount: 8),
        CPUPerformanceLevel(index: 1, name: "Efficiency", logicalCPUCount: 4),
    ]
    let counts = SystemMetricsSampler.classifyCoreCounts(named)
    #expect(counts?.performance == 8)
    #expect(counts?.efficiency == 4)
    let superAndPerformance = [
        CPUPerformanceLevel(index: 0, name: "Super", logicalCPUCount: 5),
        CPUPerformanceLevel(index: 1, name: "Performance", logicalCPUCount: 10),
    ]
    #expect(SystemMetricsSampler.classifyCoreCounts(superAndPerformance) == nil)
    #expect(SystemMetricsSampler.classifyCoreCounts(nil) == nil)
}

@Test func kernelPressureUsesDispatchEventFlagsAndKeepsUnknownValuesUnavailable() {
    #expect(SystemMetricsSampler.memoryPressure(1) == .normal)
    #expect(SystemMetricsSampler.memoryPressure(2) == .warning)
    #expect(SystemMetricsSampler.memoryPressure(4) == .critical)
    #expect(SystemMetricsSampler.memoryPressure(0) == nil)
    #expect(SystemMetricsSampler.memoryPressure(3) == nil)
    #expect(SystemMetricsSampler.memoryPressure(nil) == nil)
}
