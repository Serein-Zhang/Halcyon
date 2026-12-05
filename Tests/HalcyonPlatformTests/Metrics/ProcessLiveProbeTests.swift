import Darwin
import Foundation
import Testing

@testable import HalcyonPlatform

@Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_PROCESS_LIVE_PROBE"] == "1"))
func processSamplerLiveProbe() async throws {
    let roundCount = 5
    let clock = ContinuousClock()
    let sampler = ProcessSampler()
    let rawTargetPID = ProcessInfo.processInfo.environment["HALCYON_PROCESS_PROBE_PID"]
    let targetPID = rawTargetPID.flatMap { Int32($0) }

    print("[process-live-probe] enabled rounds=\(roundCount) interval_seconds=2 target_pid=\(targetPID.map(String.init) ?? "none")")
    if let rawTargetPID, targetPID == nil {
        print("[process-live-probe] invalid HALCYON_PROCESS_PROBE_PID=\(String(reflecting: rawTargetPID))")
    }

    var rounds: [ProcessLiveProbeRound] = []
    rounds.reserveCapacity(roundCount)

    for index in 0..<roundCount {
        if index > 0 {
            try await clock.sleep(for: .seconds(2))
        }

        let cpuBefore = processCPUTimeNanoseconds()
        let started = clock.now
        let samples = await sampler.sample()
        let wallDuration = started.duration(to: clock.now)
        let cpuAfter = processCPUTimeNanoseconds()
        let round = ProcessLiveProbeRound(
            number: index + 1,
            samples: samples,
            wallMilliseconds: milliseconds(wallDuration),
            processCPUMilliseconds: cpuMilliseconds(from: cpuBefore, to: cpuAfter))
        rounds.append(round)

        print("[process-live-probe] round=\(round.number)/\(roundCount) enumerated=\(samples.map { String($0.count) } ?? "nil") cpu_readings=\(readingCount(samples) { $0.cpuPercent != nil }) memory_readings=\(readingCount(samples) { $0.memoryBytes != nil }) permission_denied=\(availabilityCount(samples, matching: .permissionDenied)) unavailable=\(availabilityCount(samples, matching: .unavailable)) wall_ms=\(format(round.wallMilliseconds)) process_cpu_ms=\(round.processCPUMilliseconds.map(format) ?? "n/a")")

        if let targetPID {
            if let target = samples?.first(where: { $0.pid == targetPID }) {
                print("[process-live-probe] target \(processProbeLine(target))")
            } else {
                print("[process-live-probe] target pid=\(targetPID) not present in round=\(round.number)")
            }
        }
    }

    guard let first = rounds.first else { return }
    print("[process-live-probe] first_round enumerated=\(first.samples.map { String($0.count) } ?? "nil") cpu_readings=\(readingCount(first.samples) { $0.cpuPercent != nil }) memory_readings=\(readingCount(first.samples) { $0.memoryBytes != nil }) permission_denied=\(availabilityCount(first.samples, matching: .permissionDenied)) unavailable=\(availabilityCount(first.samples, matching: .unavailable))")

    let stableRounds = Array(rounds.dropFirst())
    let stableEnumerations = stableRounds.compactMap(\.samples)
    let stableCPUReadings = stableEnumerations.reduce(0) { total, rows in
        total + rows.filter { $0.cpuPercent != nil }.count
    }
    let stableMemoryReadings = stableEnumerations.reduce(0) { total, rows in
        total + rows.filter { $0.memoryBytes != nil }.count
    }
    let stableDenials = stableEnumerations.reduce(0) { total, rows in
        total + rows.filter { $0.availability == .permissionDenied }.count
    }
    let stableUnavailable = stableEnumerations.reduce(0) { total, rows in
        total + rows.filter { $0.availability == .unavailable }.count
    }
    let stableCPUAverage = stableEnumerations.isEmpty
        ? "n/a"
        : format(Double(stableCPUReadings) / Double(stableEnumerations.count))
    let stableMemoryAverage = stableEnumerations.isEmpty
        ? "n/a"
        : format(Double(stableMemoryReadings) / Double(stableEnumerations.count))
    print("[process-live-probe] stable_rounds=\(stableRounds.count) successful_enumerations=\(stableEnumerations.count) cpu_readings_total=\(stableCPUReadings) cpu_readings_avg_per_enumeration=\(stableCPUAverage) memory_readings_total=\(stableMemoryReadings) memory_readings_avg_per_enumeration=\(stableMemoryAverage) permission_denied_rows=\(stableDenials) unavailable_rows=\(stableUnavailable) unavailable_enumerations=\(stableRounds.filter { $0.samples == nil }.count)")

    guard let latest = rounds.last?.samples else {
        print("[process-live-probe] final sample unavailable; no process rows to rank")
        return
    }

    print("[process-live-probe] top_cpu_processes count=\(min(latest.count, 8)) sort=cpu_desc")
    for sample in processesOrderedByCPU(latest).prefix(8) {
        print("[process-live-probe] top_cpu \(processProbeLine(sample))")
    }

    let halcyonProcesses = latest.filter { sample in
        let name = sample.name?.lowercased() ?? ""
        return name.contains("halcyon") || name.contains("清晏")
    }
    if halcyonProcesses.isEmpty {
        print("[process-live-probe] halcyon_process=not_present_in_final_sample")
    } else {
        for sample in halcyonProcesses {
            print("[process-live-probe] halcyon \(processProbeLine(sample))")
        }
    }
}

private struct ProcessLiveProbeRound {
    let number: Int
    let samples: [ProcessSample]?
    let wallMilliseconds: Double
    let processCPUMilliseconds: Double?
}

private func processCPUTimeNanoseconds() -> UInt64? {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }

    let userNanoseconds = UInt64(max(0, Int64(usage.ru_utime.tv_sec))) * 1_000_000_000
        + UInt64(max(0, Int64(usage.ru_utime.tv_usec))) * 1_000
    let systemNanoseconds = UInt64(max(0, Int64(usage.ru_stime.tv_sec))) * 1_000_000_000
        + UInt64(max(0, Int64(usage.ru_stime.tv_usec))) * 1_000
    return userNanoseconds + systemNanoseconds
}

private func cpuMilliseconds(from before: UInt64?, to after: UInt64?) -> Double? {
    guard let before, let after, after >= before else { return nil }
    return Double(after - before) / 1_000_000
}

private func milliseconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1_000_000_000_000_000
}

private func readingCount(_ samples: [ProcessSample]?, matching predicate: (ProcessSample) -> Bool) -> String {
    guard let samples else { return "n/a" }
    return String(samples.filter(predicate).count)
}

private func availabilityCount(_ samples: [ProcessSample]?, matching availability: ProcessReadingAvailability) -> String {
    readingCount(samples) { $0.availability == availability }
}

private func processesOrderedByCPU(_ samples: [ProcessSample]) -> [ProcessSample] {
    samples.sorted { left, right in
        switch (left.cpuPercent, right.cpuPercent) {
        case let (.some(leftCPU), .some(rightCPU)):
            return leftCPU == rightCPU ? left.pid < right.pid : leftCPU > rightCPU
        case (.some, .none):
            return true
        case (.none, .some):
            return false
        case (.none, .none):
            return left.pid < right.pid
        }
    }
}

private func processProbeLine(_ sample: ProcessSample) -> String {
    let cpu = sample.cpuPercent.map { format($0) + "%" } ?? "n/a"
    let memory = sample.memoryBytes.map(String.init) ?? "n/a"
    return "pid=\(sample.pid) name=\(String(reflecting: sample.name ?? "<unknown>")) cpu_percent=\(cpu) memory_bytes=\(memory) availability=\(availabilityLabel(sample.availability))"
}

private func availabilityLabel(_ availability: ProcessReadingAvailability) -> String {
    switch availability {
    case .readable:
        return "readable"
    case .permissionDenied:
        return "permissionDenied"
    case .unavailable:
        return "unavailable"
    }
}

private func format(_ value: Double) -> String {
    String(format: "%.3f", value)
}
