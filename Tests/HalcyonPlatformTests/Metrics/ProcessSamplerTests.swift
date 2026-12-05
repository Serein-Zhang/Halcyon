import Testing

@testable import HalcyonPlatform

private func processIdentity(
    _ pid: Int32,
    startSeconds: UInt64 = 100,
    startMicroseconds: UInt64 = 0
) -> ProcessIdentity {
    ProcessIdentity(pid: pid, startSeconds: startSeconds, startMicroseconds: startMicroseconds)
}

private func processReading(
    pid: Int32,
    identity: ProcessIdentity? = nil,
    name: String? = "Test Process",
    ownerUID: UInt32? = 501,
    cpuNanoseconds: UInt64? = nil,
    memoryBytes: UInt64? = nil,
    availability: ProcessReadingAvailability = .readable
) -> ProcessRawReading {
    ProcessRawReading(pid: pid, identity: identity, name: name, ownerUID: ownerUID,
                      cpuNanoseconds: cpuNanoseconds, memoryBytes: memoryBytes,
                      availability: availability)
}

@Test func processCPUTimeConvertsAppleSiliconTicksBeforeComparingElapsedTime() {
    let oneSecond = DarwinProcessReader.nanoseconds(
        fromMachTicks: 24_000_000, numerator: 125, denominator: 3)
    let twoSeconds = DarwinProcessReader.nanoseconds(
        fromMachTicks: 48_000_000, numerator: 125, denominator: 3)
    let identity = processIdentity(42)
    var delta = ProcessCPUDelta()
    _ = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: oneSecond)], at: 1_000_000_000)
    let second = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: twoSeconds)], at: 2_000_000_000)
    #expect(second[0].cpuPercent == 100)
}

@Test func processCPUTimeDoesNotWrapMachTimebaseConversion() {
    #expect(DarwinProcessReader.nanoseconds(fromMachTicks: .max, numerator: 2, denominator: 3)
        == 12_297_829_382_473_034_410)
    #expect(DarwinProcessReader.nanoseconds(fromMachTicks: .max, numerator: 125, denominator: 3) == nil)
}

@Test func processCPUDeltaStartsWithoutAReading() {
    var delta = ProcessCPUDelta()
    let identity = processIdentity(42)

    let samples = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 2_000_000_000,
                        memoryBytes: 128_000)],
        at: 5_000_000_000
    )

    #expect(samples.count == 1)
    #expect(samples[0].pid == 42)
    #expect(samples[0].cpuPercent == nil)
    #expect(samples[0].memoryBytes == 128_000)
}

@Test func processCPUDeltaReportsAnIdleProcessAsZero() {
    var delta = ProcessCPUDelta()
    let identity = processIdentity(42)
    _ = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 700_000_000)],
        at: 2_000_000_000
    )

    let samples = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 700_000_000)],
        at: 4_000_000_000
    )

    #expect(samples.count == 1)
    #expect(samples[0].cpuPercent == 0)
}

@Test func processCPUDeltaCanExceedOneHundredPercentAcrossCores() {
    var delta = ProcessCPUDelta()
    let identity = processIdentity(42)
    _ = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 100_000_000)],
        at: 1_000_000_000
    )

    let samples = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 2_600_000_000)],
        at: 2_000_000_000
    )

    #expect(samples[0].cpuPercent == 250)
}

@Test func processCPUDeltaRebaselinesWhenTheCPUCounterMovesBackwards() {
    var delta = ProcessCPUDelta()
    let identity = processIdentity(42)
    _ = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 900_000_000)],
        at: 1_000_000_000
    )

    let reset = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 10_000_000)],
        at: 2_000_000_000
    )
    let afterReset = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 210_000_000)],
        at: 3_000_000_000
    )

    #expect(reset[0].cpuPercent == nil)
    #expect(afterReset[0].cpuPercent == 20)
}

@Test func processCPUDeltaDoesNotCarryCPUAcrossPIDReuse() {
    var delta = ProcessCPUDelta()
    let firstIdentity = processIdentity(42, startSeconds: 100)
    let reusedIdentity = processIdentity(42, startSeconds: 101)
    _ = delta.project(
        [processReading(pid: 42, identity: firstIdentity, cpuNanoseconds: 500_000_000)],
        at: 1_000_000_000
    )

    let reused = delta.project(
        [processReading(pid: 42, identity: reusedIdentity, cpuNanoseconds: 1_500_000_000)],
        at: 2_000_000_000
    )
    let subsequent = delta.project(
        [processReading(pid: 42, identity: reusedIdentity, cpuNanoseconds: 1_750_000_000)],
        at: 3_000_000_000
    )

    #expect(reused[0].cpuPercent == nil)
    #expect(subsequent[0].cpuPercent == 25)
}

@Test func processCPUDeltaKeepsMissingReadingsAndPermissionDenialsUnavailable() {
    var delta = ProcessCPUDelta()
    let identity = processIdentity(42)
    _ = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 100_000_000)],
        at: 1_000_000_000
    )

    let missingCPU = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: nil, memoryBytes: nil)],
        at: 2_000_000_000
    )
    let denied = delta.project(
        [processReading(pid: 43, identity: nil, name: nil, ownerUID: nil,
                        cpuNanoseconds: nil, memoryBytes: nil, availability: .permissionDenied)],
        at: 3_000_000_000
    )

    #expect(missingCPU[0].cpuPercent == nil)
    #expect(missingCPU[0].memoryBytes == nil)
    #expect(missingCPU[0].availability == .readable)
    #expect(denied.count == 1)
    #expect(denied[0].pid == 43)
    #expect(denied[0].cpuPercent == nil)
    #expect(denied[0].memoryBytes == nil)
    #expect(denied[0].availability == .permissionDenied)
}

@Test func processCPUDeltaRequiresAnewBaselineAfterAProcessDisappears() {
    var delta = ProcessCPUDelta()
    let identity = processIdentity(42)
    _ = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 300_000_000)],
        at: 1_000_000_000
    )
    _ = delta.project([], at: 2_000_000_000)

    let returned = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 900_000_000)],
        at: 3_000_000_000
    )

    #expect(returned.count == 1)
    #expect(returned[0].cpuPercent == nil)
}

@Test func processCPUDeltaRejectsNonIncreasingTimestampsAndRebaselines() {
    var delta = ProcessCPUDelta()
    let identity = processIdentity(42)
    _ = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 100_000_000)],
        at: 2_000_000_000
    )

    let nonIncreasing = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 300_000_000)],
        at: 1_000_000_000
    )
    let afterRebaseline = delta.project(
        [processReading(pid: 42, identity: identity, cpuNanoseconds: 500_000_000)],
        at: 3_000_000_000
    )

    #expect(nonIncreasing[0].cpuPercent == nil)
    #expect(afterRebaseline[0].cpuPercent == 10)
}
