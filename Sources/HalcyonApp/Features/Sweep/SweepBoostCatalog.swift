import AppKit
import Darwin
import Foundation
import HalcyonPlatform

enum SweepBoostCatalog {
    nonisolated static let launchDateTolerance: TimeInterval = 1

    nonisolated static func snapshot(
        samples: [ProcessSample],
        candidates: [DailyQuittableApplicationCandidate],
        currentUID: UInt32,
        currentBundleIdentifier: String?,
        sort: SweepBoostSort,
        measuredAt: Date
    ) -> SweepBoostSnapshot {
        let eligibleApplications = DailyQuittableApplications.filteredCandidates(
            candidates, currentBundleIdentifier: currentBundleIdentifier)
        var apps: [SweepBoostApp] = []
        var listedPIDs = Set<Int32>()

        if currentUID != 0 {
            var samplesByPID: [Int32: ProcessSample] = [:]
            var duplicateSamplePIDs = Set<Int32>()
            samplesByPID.reserveCapacity(samples.count)

            for sample in samples {
                if samplesByPID.updateValue(sample, forKey: sample.pid) != nil {
                    duplicateSamplePIDs.insert(sample.pid)
                }
            }

            apps.reserveCapacity(eligibleApplications.count)
            listedPIDs.reserveCapacity(eligibleApplications.count)
            for application in eligibleApplications {
                let pid = application.id
                guard !duplicateSamplePIDs.contains(pid),
                    let sample = samplesByPID[pid],
                    sample.availability == .readable,
                    let identity = sample.identity,
                    identity.pid == pid,
                    sample.ownerUID == currentUID,
                    abs(application.launchDate.timeIntervalSince1970 -
                        (Double(identity.startSeconds) + Double(identity.startMicroseconds) / 1_000_000))
                        <= launchDateTolerance
                else { continue }

                apps.append(SweepBoostApp(identity: identity, sample: sample, application: application))
                listedPIDs.insert(pid)
            }
        }

        let excludedApplicationCount = candidates.reduce(into: 0) { count, candidate in
            if candidate.isRegular && !candidate.isTerminated && !listedPIDs.contains(candidate.id) {
                count += 1
            }
        }

        return SweepBoostSnapshot(
            apps: sorted(apps, by: sort),
            excludedApplicationCount: excludedApplicationCount,
            measuredAt: measuredAt)
    }

    nonisolated static func sorted(_ apps: [SweepBoostApp], by sort: SweepBoostSort) -> [SweepBoostApp] {
        apps.sorted { lhs, rhs in
            let firstOrder: ComparisonResult
            let secondOrder: ComparisonResult
            switch sort {
            case .cpu:
                firstOrder = descendingComparison(lhs.cpuPercent, rhs.cpuPercent)
                secondOrder = descendingComparison(lhs.memoryBytes, rhs.memoryBytes)
            case .memory:
                firstOrder = descendingComparison(lhs.memoryBytes, rhs.memoryBytes)
                secondOrder = descendingComparison(lhs.cpuPercent, rhs.cpuPercent)
            }

            if firstOrder != .orderedSame { return firstOrder == .orderedAscending }
            if secondOrder != .orderedSame { return secondOrder == .orderedAscending }

            let nameOrder = lhs.name.localizedStandardCompare(rhs.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.identity.pid < rhs.identity.pid
        }
    }

    private nonisolated static func descendingComparison<Value: Comparable>(
        _ lhs: Value?, _ rhs: Value?
    ) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (.some(lhs), .some(rhs)):
            if lhs > rhs { return .orderedAscending }
            if lhs < rhs { return .orderedDescending }
            return .orderedSame
        case (.some(_), .none):
            return .orderedAscending
        case (.none, .some(_)):
            return .orderedDescending
        case (.none, .none):
            return .orderedSame
        }
    }
}

@MainActor
enum SweepBoostMeasurement {
    static func measure(sort: SweepBoostSort) async -> SweepBoostSnapshot? {
        let sampler = ProcessSampler()
        guard await sampler.sample() != nil else { return nil }

        do {
            try await Task.sleep(for: .seconds(1))
        } catch {
            return nil
        }
        guard !Task.isCancelled,
            let samples = await sampler.sample()
        else { return nil }

        let candidates = NSWorkspace.shared.runningApplications.map {
            DailyQuittableApplications.candidate(for: $0)
        }
        return SweepBoostCatalog.snapshot(
            samples: samples,
            candidates: candidates,
            currentUID: UInt32(getuid()),
            currentBundleIdentifier: Bundle.main.bundleIdentifier,
            sort: sort,
            measuredAt: Date())
    }
}
