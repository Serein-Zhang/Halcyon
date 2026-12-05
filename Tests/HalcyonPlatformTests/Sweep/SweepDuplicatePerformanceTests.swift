import Darwin
import Foundation
import Testing
@testable import HalcyonPlatform

@Suite(.serialized)
struct SweepDuplicatePerformanceTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_SWEEP_DUP_BENCH"] == "1"))
    func scansDeterministicTenThousandFileFixture() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("HalcyonSweepDuplicateBench-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }

        let clock = ContinuousClock()
        let fixtureStart = clock.now
        let fixture = try SweepDuplicateBenchmarkFixture.create(at: root)
        let fixtureCreationMilliseconds = Self.milliseconds(fixtureStart.duration(to: clock.now))
        #expect(fixture.fileCount == 10_000)

        var runs: [SweepDuplicateBenchmarkRun] = []
        runs.append(try runScan(label: "cold-cache", fixture: fixture, clock: clock))
        runs.append(try runScan(label: "warm-cache", fixture: fixture, clock: clock))

        let output = SweepDuplicateBenchmarkOutput(
            fixtureFileCount: fixture.fileCount,
            fixtureCreationMilliseconds: fixtureCreationMilliseconds,
            runs: runs)
        Self.print(output)

        if let outputPath = ProcessInfo.processInfo.environment["HALCYON_SWEEP_DUP_BENCH_OUT"],
           !outputPath.isEmpty
        {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(output).write(to: URL(fileURLWithPath: outputPath), options: .atomic)
        }
    }

    private func runScan(
        label: String, fixture: SweepDuplicateBenchmarkFixture, clock: ContinuousClock
    ) throws -> SweepDuplicateBenchmarkRun {
        let baseline = Self.physicalFootprint()
        let sampler = SweepDuplicateFootprintSampler(baseline: baseline)
        sampler.start()
        defer { _ = sampler.stopAndReadPeak() }

        let start = clock.now
        let scanned = SweepDuplicateScanner.scan(
            root: fixture.root,
            home: FileManager.default.homeDirectoryForCurrentUser,
            options: SweepDuplicateOptions(),
            progress: { _ in },
            isCancelled: { false })
        let report = try #require(scanned)
        let elapsedMilliseconds = Self.milliseconds(start.duration(to: clock.now))
        let peakFootprint = sampler.stopAndReadPeak()

        let reportedGroups = Set(report.groups.map { Self.signature($0.files.map(\.url)) })
        let expectedGroups = Set(fixture.expectedGroups.map(Self.signature))
        #expect(report.candidateFiles == 901)
        #expect(report.groups.count == 8)
        #expect(reportedGroups == expectedGroups)

        let groupedURLs = Set(report.groups.flatMap { $0.files.map(\.url) })
        #expect(groupedURLs.isDisjoint(with: Set(fixture.decoyURLs)))
        #expect(groupedURLs.isDisjoint(with: Set(fixture.hardLinkURLs)))
        #expect(!groupedURLs.contains(fixture.packageFileURL))

        let increment: UInt64? = if let baseline, let peakFootprint {
            peakFootprint >= baseline ? peakFootprint - baseline : 0
        } else {
            nil
        }
        return SweepDuplicateBenchmarkRun(
            label: label,
            candidateCount: report.candidateFiles,
            groupCount: report.groups.count,
            reclaimableBytes: report.reclaimableBytes,
            elapsedMilliseconds: elapsedMilliseconds,
            peakMemoryIncrementBytes: increment)
    }

    private static func signature(_ urls: [URL]) -> String {
        urls.map(\.path).sorted().joined(separator: "\n")
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
    }

    fileprivate static func physicalFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return info.phys_footprint
    }

    private static func print(_ output: SweepDuplicateBenchmarkOutput) {
        for run in output.runs {
            let peak = run.peakMemoryIncrementBytes.map { String($0) } ?? "unknown"
            Swift.print(
                "[SweepDuplicateBench] phase=\(run.label) files=\(output.fixtureFileCount) " +
                "candidates=\(run.candidateCount) groups=\(run.groupCount) " +
                "reclaimableBytes=\(run.reclaimableBytes) elapsedMs=\(run.elapsedMilliseconds) " +
                "peakMemoryIncrementBytes=\(peak) " +
                "fixtureCreationMs=\(output.fixtureCreationMilliseconds)")
        }
    }
}

private struct SweepDuplicateBenchmarkFixture {
    let root: URL
    let fileCount: Int
    let expectedGroups: [[URL]]
    let decoyURLs: [URL]
    let hardLinkURLs: [URL]
    let packageFileURL: URL

    static func create(at root: URL) throws -> Self {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        for level in 0..<10 {
            for branch in 0..<10 {
                let directory = root
                    .appendingPathComponent(String(format: "level-%02d", level), isDirectory: true)
                    .appendingPathComponent(String(format: "branch-%02d", branch), isDirectory: true)
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
        }

        var fileSlot = 0
        func nextURL(named name: String) -> URL {
            let directoryIndex = fileSlot % 100
            fileSlot += 1
            let directory = root
                .appendingPathComponent(String(format: "level-%02d", directoryIndex / 10), isDirectory: true)
                .appendingPathComponent(String(format: "branch-%02d", directoryIndex % 10), isDirectory: true)
            return directory.appendingPathComponent(name, isDirectory: false)
        }

        for index in 0..<9_095 {
            let size = (8 + index % 57) * 1_024
            let url = nextURL(named: String(format: "small-%05d.bin", index))
            try writePatternFile(to: url, size: size, seed: 0x1000_0000_0000_0000 &+ UInt64(index))
        }

        var mediumCount = 0
        func createMedium(
            label: String, size: Int, seed: UInt64, mutations: [SweepDuplicateBenchmarkMutation] = []
        ) throws -> URL {
            let url = nextURL(named: String(format: "medium-%04d-%@.bin", mediumCount, label))
            mediumCount += 1
            try writePatternFile(to: url, size: size, seed: seed, mutations: mutations)
            return url
        }

        var expectedGroups: [[URL]] = []
        var decoyURLs: [URL] = []
        let duplicateCounts = [2, 2, 2, 2, 3, 3, 3]
        for groupIndex in duplicateCounts.indices {
            let size = 1_060_000 + groupIndex * 5_000
            let seed = 0x2000_0000_0000_0000 &+ UInt64(groupIndex)
            var members: [URL] = []
            for copyIndex in 0..<duplicateCounts[groupIndex] {
                members.append(try createMedium(
                    label: "duplicate-g\(groupIndex)-c\(copyIndex)", size: size, seed: seed))
            }
            expectedGroups.append(members)

            if groupIndex == 0 {
                let tailOffset = size - 1
                let middleOffset = size / 2
                decoyURLs.append(try createMedium(
                    label: "same-size-tail-decoy", size: size, seed: seed,
                    mutations: [SweepDuplicateBenchmarkMutation(offset: tailOffset, xorMask: 0xFF)]))
                decoyURLs.append(try createMedium(
                    label: "same-size-middle-decoy", size: size, seed: seed,
                    mutations: [SweepDuplicateBenchmarkMutation(offset: middleOffset, xorMask: 0xFF)]))
            }
        }

        let hardLinkSource = try createMedium(
            label: "hardlink-source", size: 1_150_000, seed: 0x3000_0000_0000_0000)
        var hardLinkURLs = [hardLinkSource]
        for aliasIndex in 0..<3 {
            let alias = nextURL(named: String(format: "hardlink-alias-%02d.bin", aliasIndex))
            try fileManager.linkItem(at: hardLinkSource, to: alias)
            mediumCount += 1
            hardLinkURLs.append(alias)
        }

        var uniqueIndex = 0
        while mediumCount < 900 {
            let size = 1_120_000 + uniqueIndex
            _ = try createMedium(
                label: String(format: "unique-%04d", uniqueIndex), size: size,
                seed: 0x4000_0000_0000_0000 &+ UInt64(uniqueIndex))
            uniqueIndex += 1
        }

        let packageDirectory = root
            .appendingPathComponent("Packages", isDirectory: true)
            .appendingPathComponent("DuplicateFixture.app", isDirectory: true)
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Resources", isDirectory: true)
        try fileManager.createDirectory(at: packageDirectory, withIntermediateDirectories: true)
        let packageFileURL = packageDirectory.appendingPathComponent("duplicate-content.bin")
        try writePatternFile(
            to: packageFileURL, size: 1_060_000, seed: 0x2000_0000_0000_0000)

        let largeSize = 128 * 1_024 * 1_024
        let largeSeed: UInt64 = 0x5000_0000_0000_0000
        let largeFirst = nextURL(named: "large-identical-a.bin")
        let largeSecond = nextURL(named: "large-identical-b.bin")
        let largeMiddleDifference = nextURL(named: "large-middle-difference.bin")
        let largeUnique = nextURL(named: "large-unique.bin")
        try writePatternFile(to: largeFirst, size: largeSize, seed: largeSeed)
        try writePatternFile(to: largeSecond, size: largeSize, seed: largeSeed)
        try writePatternFile(
            to: largeMiddleDifference, size: largeSize, seed: largeSeed,
            mutations: [SweepDuplicateBenchmarkMutation(offset: largeSize / 2, xorMask: 0xFF)])
        try writePatternFile(to: largeUnique, size: largeSize, seed: 0x6000_0000_0000_0000)
        expectedGroups.append([largeFirst, largeSecond])

        return Self(
            root: root,
            fileCount: 9_095 + mediumCount + 4 + 1,
            expectedGroups: expectedGroups,
            decoyURLs: decoyURLs,
            hardLinkURLs: hardLinkURLs,
            packageFileURL: packageFileURL)
    }
}

private struct SweepDuplicateBenchmarkMutation {
    let offset: Int
    let xorMask: UInt8
}

private func writePatternFile(
    to url: URL, size: Int, seed: UInt64, mutations: [SweepDuplicateBenchmarkMutation] = []
) throws {
    let fileManager = FileManager.default
    guard fileManager.createFile(atPath: url.path, contents: nil) else {
        throw CocoaError(.fileWriteUnknown)
    }

    let blockSize = 64 * 1_024
    let patternSize = min(size, blockSize)
    var pattern = [UInt8](repeating: 0, count: patternSize)
    var state = seed
    var offset = 0
    while offset < pattern.count {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        value ^= value >> 31
        for byteIndex in 0..<8 where offset + byteIndex < pattern.count {
            pattern[offset + byteIndex] = UInt8(truncatingIfNeeded: value >> (byteIndex * 8))
        }
        offset += 8
    }
    for byteIndex in 0..<min(8, pattern.count) {
        pattern[byteIndex] = UInt8(truncatingIfNeeded: seed >> (byteIndex * 8))
    }

    let patternData = Data(pattern)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }

    var fileOffset = 0
    while fileOffset < size {
        let chunkLength = min(pattern.count, size - fileOffset)
        let matchingMutations = mutations.filter {
            $0.offset >= fileOffset && $0.offset < fileOffset + chunkLength
        }
        if matchingMutations.isEmpty {
            if chunkLength == patternData.count {
                try handle.write(contentsOf: patternData)
            } else {
                try handle.write(contentsOf: Data(patternData.prefix(chunkLength)))
            }
        } else {
            var chunk = Array(patternData.prefix(chunkLength))
            for mutation in matchingMutations {
                chunk[mutation.offset - fileOffset] ^= mutation.xorMask
            }
            try handle.write(contentsOf: Data(chunk))
        }
        fileOffset += chunkLength
    }
}

private final class SweepDuplicateFootprintSampler: @unchecked Sendable {
    private let lock = NSLock()
    private let finished = DispatchGroup()
    private var shouldRun = true
    private var peakFootprint: UInt64?

    init(baseline: UInt64?) {
        peakFootprint = baseline
        finished.enter()
    }

    func start() {
        DispatchQueue.global(qos: .utility).async { [self] in
            defer { finished.leave() }
            while true {
                recordSample()
                let keepRunning = lock.withLock { shouldRun }
                guard keepRunning else { return }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
    }

    func stopAndReadPeak() -> UInt64? {
        lock.withLock { shouldRun = false }
        finished.wait()
        recordSample()
        return lock.withLock { peakFootprint }
    }

    private func recordSample() {
        guard let sample = SweepDuplicatePerformanceTests.physicalFootprint() else { return }
        lock.withLock {
            peakFootprint = max(peakFootprint ?? sample, sample)
        }
    }
}

private struct SweepDuplicateBenchmarkRun: Encodable {
    let label: String
    let candidateCount: Int
    let groupCount: Int
    let reclaimableBytes: Int64
    let elapsedMilliseconds: Double
    let peakMemoryIncrementBytes: UInt64?
}

private struct SweepDuplicateBenchmarkOutput: Encodable {
    let fixtureFileCount: Int
    let fixtureCreationMilliseconds: Double
    let runs: [SweepDuplicateBenchmarkRun]
}
