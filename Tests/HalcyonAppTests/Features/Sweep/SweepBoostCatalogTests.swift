import Foundation
import HalcyonPlatform
import Testing
@testable import HalcyonApp

@Suite
struct SweepBoostCatalogTests {
    private static let currentBundleIdentifier = "com.example.halcyon"
    private static let launchDate = Date(timeIntervalSince1970: 1_000)

    @Test
    func snapshotListsEligibleApplicationWithSampleIdentity() throws {
        let sampleIdentity = ProcessIdentity(pid: 42, startSeconds: 1_000, startMicroseconds: 250_000)
        let sample = Self.sample(pid: 42, identity: sampleIdentity)
        let candidate = Self.candidate(id: 42, launchDate: Date(timeIntervalSince1970: 1_000.75))

        let result = Self.snapshot(samples: [sample], candidates: [candidate])

        let app = try #require(result.apps.first)
        #expect(result.apps.count == 1)
        #expect(app.identity == sampleIdentity)
        #expect(app.sample == sample)
        #expect(app.name == candidate.name)
        #expect(result.excludedApplicationCount == 0)
    }

    @Test
    func snapshotExcludesPIDWhoseLaunchDateDoesNotMatchAndCountsIt() {
        let candidate = Self.candidate(id: 43)
        let sample = Self.sample(
            pid: 43, identity: ProcessIdentity(pid: 43, startSeconds: 1_010, startMicroseconds: 0))

        let result = Self.snapshot(samples: [sample], candidates: [candidate])

        #expect(result.apps.isEmpty)
        #expect(result.excludedApplicationCount == 1)
    }

    @Test
    func snapshotExcludesUnverifiedAndIneligibleRegularApplications() {
        let candidates = [
            Self.candidate(id: 51, name: "Other user"),
            Self.candidate(id: 52, name: "Unreadable"),
            Self.candidate(id: 53, name: "Missing identity"),
            Self.candidate(id: 54, name: "Self", isCurrentProcess: true),
            Self.candidate(id: 55, name: "Finder", bundleIdentifier: "com.apple.finder"),
            Self.candidate(
                id: 56, name: "System app", bundleURL: URL(fileURLWithPath: "/System/Applications/SystemApp.app")),
            Self.candidate(id: 57, name: "No bundle identifier", includeBundleIdentifier: false),
            Self.candidate(id: 58, name: "Nonregular", isRegular: false),
        ]
        let samples = [
            Self.sample(pid: 51, ownerUID: 502),
            Self.sample(pid: 52, availability: .permissionDenied),
            Self.sample(pid: 53, includeIdentity: false),
            Self.sample(pid: 54),
            Self.sample(pid: 55),
            Self.sample(pid: 56),
            Self.sample(pid: 57),
            Self.sample(pid: 58),
        ]

        let result = Self.snapshot(samples: samples, candidates: candidates)

        #expect(result.apps.isEmpty)
        #expect(result.excludedApplicationCount == 7)
    }

    @Test
    func snapshotExcludesPIDWithDuplicateSamplesAndCountsIt() {
        let candidate = Self.candidate(id: 61)
        let first = Self.sample(pid: 61, cpuPercent: 1)
        let second = Self.sample(pid: 61, cpuPercent: 2)

        let result = Self.snapshot(samples: [first, second], candidates: [candidate])

        #expect(result.apps.isEmpty)
        #expect(result.excludedApplicationCount == 1)
    }

    @Test
    func snapshotDoesNotListApplicationsWhenCurrentUIDIsRoot() {
        let candidate = Self.candidate(id: 71)
        let sample = Self.sample(pid: 71)

        let result = Self.snapshot(samples: [sample], candidates: [candidate], currentUID: 0)

        #expect(result.apps.isEmpty)
        #expect(result.excludedApplicationCount == 1)
    }

    @Test
    func cpuSortPlacesNilAfterZero() throws {
        let zero = Self.app(pid: 81, name: "Zero", cpuPercent: 0, memoryBytes: 1)
        let unknown = Self.app(pid: 82, name: "Unknown", cpuPercent: nil, memoryBytes: 100)

        let result = SweepBoostCatalog.sorted([unknown, zero], by: .cpu)
        let first = try #require(result.first)
        let last = try #require(result.last)

        #expect(first.identity.pid == 81)
        #expect(last.identity.pid == 82)
    }

    @Test
    func memorySortUsesDescendingValuesThenNamesAndPIDs() throws {
        let apps = [
            Self.app(pid: 91, name: "Zulu", cpuPercent: 5, memoryBytes: 700),
            Self.app(pid: 92, name: "Cpu low", cpuPercent: 10, memoryBytes: 800),
            Self.app(pid: 93, name: "Top", cpuPercent: 1, memoryBytes: 900),
            Self.app(pid: 96, name: "Alpha", cpuPercent: 5, memoryBytes: 700),
            Self.app(pid: 95, name: "Cpu high", cpuPercent: 20, memoryBytes: 800),
            Self.app(pid: 94, name: "Alpha", cpuPercent: 5, memoryBytes: 700),
        ]

        let result = SweepBoostCatalog.sorted(apps, by: .memory)
        try #require(result.count == 6)

        #expect(result.map(\.identity.pid) == [93, 95, 92, 94, 96, 91])
        let firstAlpha = try #require(result[3])
        let secondAlpha = try #require(result[4])
        #expect(firstAlpha.name == "Alpha")
        #expect(secondAlpha.name == "Alpha")
    }

    @Test
    func snapshotOrderingMatchesSortedForEachSortMode() {
        let candidatesAndSamples: [(DailyQuittableApplicationCandidate, ProcessSample)] = [
            (Self.candidate(id: 101, name: "Zed"), Self.sample(pid: 101, cpuPercent: 0, memoryBytes: 300)),
            (Self.candidate(id: 102, name: "Able"), Self.sample(pid: 102, cpuPercent: 0, memoryBytes: 300)),
            (Self.candidate(id: 103, name: "Nil CPU"), Self.sample(pid: 103, cpuPercent: nil, memoryBytes: 500)),
        ]
        let candidates = candidatesAndSamples.map(\.0)
        let samples = candidatesAndSamples.map(\.1)
        let cpuSnapshot = Self.snapshot(samples: samples, candidates: candidates, sort: .cpu)
        let memorySnapshot = Self.snapshot(samples: samples, candidates: candidates, sort: .memory)
        let expectedCPUOrder = [
            ProcessIdentity(pid: 102, startSeconds: 1_000, startMicroseconds: 0),
            ProcessIdentity(pid: 101, startSeconds: 1_000, startMicroseconds: 0),
            ProcessIdentity(pid: 103, startSeconds: 1_000, startMicroseconds: 0),
        ]
        let expectedMemoryOrder = [
            ProcessIdentity(pid: 103, startSeconds: 1_000, startMicroseconds: 0),
            ProcessIdentity(pid: 102, startSeconds: 1_000, startMicroseconds: 0),
            ProcessIdentity(pid: 101, startSeconds: 1_000, startMicroseconds: 0),
        ]

        #expect(cpuSnapshot.apps.count == 3)
        #expect(cpuSnapshot.apps.map(\.identity) == expectedCPUOrder)
        #expect(memorySnapshot.apps.count == 3)
        #expect(memorySnapshot.apps.map(\.identity) == expectedMemoryOrder)

        let cpuSorted = SweepBoostCatalog.sorted(memorySnapshot.apps, by: .cpu)
        let memorySorted = SweepBoostCatalog.sorted(cpuSnapshot.apps, by: .memory)
        #expect(cpuSorted.count == 3)
        #expect(cpuSorted.map(\.identity) == expectedCPUOrder)
        #expect(memorySorted.count == 3)
        #expect(memorySorted.map(\.identity) == expectedMemoryOrder)
    }

    private static func snapshot(
        samples: [ProcessSample],
        candidates: [DailyQuittableApplicationCandidate],
        currentUID: UInt32 = 501,
        sort: SweepBoostSort = .cpu
    ) -> SweepBoostSnapshot {
        SweepBoostCatalog.snapshot(
            samples: samples,
            candidates: candidates,
            currentUID: currentUID,
            currentBundleIdentifier: currentBundleIdentifier,
            sort: sort,
            measuredAt: launchDate)
    }

    private static func sample(
        pid: Int32,
        identity: ProcessIdentity? = nil,
        includeIdentity: Bool = true,
        ownerUID: UInt32? = 501,
        cpuPercent: Double? = nil,
        memoryBytes: UInt64? = nil,
        availability: ProcessReadingAvailability = .readable
    ) -> ProcessSample {
        ProcessSample(
            pid: pid,
            identity: includeIdentity
                ? (identity ?? ProcessIdentity(pid: pid, startSeconds: 1_000, startMicroseconds: 0))
                : nil,
            name: "Process \(pid)",
            ownerUID: ownerUID,
            cpuPercent: cpuPercent,
            memoryBytes: memoryBytes,
            availability: availability)
    }

    private static func candidate(
        id: Int32,
        name: String? = nil,
        bundleIdentifier: String? = nil,
        includeBundleIdentifier: Bool = true,
        launchDate: Date? = Date(timeIntervalSince1970: 1_000),
        bundleURL: URL? = URL(fileURLWithPath: "/Applications/Test.app"),
        isRegular: Bool = true,
        isTerminated: Bool = false,
        isCurrentProcess: Bool = false
    ) -> DailyQuittableApplicationCandidate {
        DailyQuittableApplicationCandidate(
            id: id,
            name: name ?? "Application \(id)",
            bundleIdentifier: includeBundleIdentifier
                ? (bundleIdentifier ?? "com.example.app.\(id)")
                : nil,
            launchDate: launchDate,
            bundleURL: bundleURL,
            isRegular: isRegular,
            isTerminated: isTerminated,
            isCurrentProcess: isCurrentProcess)
    }

    private static func app(
        pid: Int32,
        name: String,
        cpuPercent: Double?,
        memoryBytes: UInt64?
    ) -> SweepBoostApp {
        let identity = ProcessIdentity(pid: pid, startSeconds: 1_000, startMicroseconds: 0)
        let processSample = sample(
            pid: pid, identity: identity, cpuPercent: cpuPercent, memoryBytes: memoryBytes)
        let application = DailyQuittableApplication(
            id: pid,
            name: name,
            bundleIdentifier: "com.example.app.\(pid)",
            launchDate: launchDate)
        return SweepBoostApp(identity: identity, sample: processSample, application: application)
    }
}
