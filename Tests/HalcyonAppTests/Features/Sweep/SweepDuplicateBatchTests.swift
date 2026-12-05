import Foundation
import Testing
@testable import HalcyonCore
@testable import HalcyonPlatform
@testable import HalcyonApp

@Suite struct SweepDuplicateBatchTests {
    @Test @MainActor func runsTwoDuplicateCleanupBatchesAndSeparatesSkippedFromDeferredFiles() async throws {
        let fileManager = FileManager.default
        let rootURL = fileManager.temporaryDirectory.appendingPathComponent(
            "SweepDuplicateBatchTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: rootURL) }

        let bytes = Data(repeating: 0x5A, count: 4_096)
        let fileCount = SweepViewModel.selectionLimit + 2
        let fileURLs = (0..<fileCount).map { rootURL.appendingPathComponent("duplicate-\($0).bin") }
        for url in fileURLs { try bytes.write(to: url) }

        let fileSize = Int64(bytes.count)
        let treeFiles = fileURLs.map { url in
            SweepNode(
                id: .item(url), name: url.lastPathComponent, kind: .file,
                usage: SweepUsage(allocated: fileSize, logical: fileSize),
                category: .other, safety: .safe, isTrashOnly: true)
        }
        let rootNode = SweepNode(
            id: .item(rootURL), name: rootURL.lastPathComponent, kind: .folder,
            usage: SweepUsage(
                allocated: fileSize * Int64(fileURLs.count), logical: fileSize * Int64(fileURLs.count)),
            children: treeFiles, category: .other, safety: .safe)
        let result = SweepScanResult(id: UUID(), root: rootNode, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.root = rootNode
        service.scanEvents = [.finished(result)]
        let model = SweepViewModel()
        await model.start(.folder(rootURL), service: service).value
        let scanResult = try #require(model.scanResult)

        let options = SweepDuplicateOptions(
            minimumSize: 1, maximumCandidates: fileURLs.count, sampleSize: 512, readBufferSize: 4_096)
        let optionalReport = SweepDuplicateScanner.scan(
            root: rootURL,
            home: fileManager.homeDirectoryForCurrentUser,
            options: options,
            progress: { _ in },
            isCancelled: { false })
        let report = try #require(optionalReport)
        #expect(report.groups.count == 1)
        #expect(report.groups.first?.files.count == fileURLs.count)

        let features = model.features
        features.syncDuplicates(with: scanResult)
        features.duplicateOptions = options
        features.duplicateReport = report
        features.duplicateSelection = SweepDuplicateSelection(report: report)
        features.duplicatePhase = .finished
        service.duplicateRegistration = { callIndex, _, files in
            let acceptedFiles = callIndex == 0 ? Array(files.dropFirst()) : files
            return Set(acceptedFiles.map(\.url))
        }

        let firstPreview = try #require(features.duplicateRemovalBatch(model: model))
        let firstPreviewFiles = firstPreview.groups.flatMap { $0.files }
        #expect(firstPreview.fileCount == SweepViewModel.selectionLimit)
        #expect(firstPreview.remainingCount == 1)
        #expect(firstPreview.unavailableCount == 0)

        await features.runDuplicateCleanup(model: model, service: service)

        let firstOutcome = try #require(features.duplicateOutcome)
        let firstRegistrationCalls = service.duplicateRegistrationCalls
        #expect(firstOutcome.trashedCount == firstPreview.fileCount - 1)
        #expect(firstOutcome.skippedCount == 1)
        try #require(firstRegistrationCalls.count == 1)
        #expect(firstRegistrationCalls[0].0 == scanResult.id)
        #expect(firstRegistrationCalls[0].1.map(\.url) == firstPreviewFiles.map(\.url))
        try #require(service.cleanCalls.count == 1)
        #expect(service.cleanCalls[0].0.paths == Set(firstPreviewFiles.dropFirst().map(\.url)))

        let secondPreview = try #require(features.duplicateRemovalBatch(model: model))
        let secondPreviewFiles = secondPreview.groups.flatMap { $0.files }
        #expect(secondPreview.fileCount == 2)
        #expect(secondPreview.remainingCount == 0)
        #expect(secondPreview.unavailableCount == 0)

        await features.runDuplicateCleanup(model: model, service: service)

        let registrationCalls = service.duplicateRegistrationCalls
        try #require(registrationCalls.count == 2)
        #expect(registrationCalls[1].0 == scanResult.id)
        #expect(registrationCalls[1].1.map(\.url) == secondPreviewFiles.map(\.url))
        try #require(service.cleanCalls.count == 2)
        #expect(service.cleanCalls[1].0.paths == Set(secondPreviewFiles.map(\.url)))
        #expect(features.duplicateOutcome?.trashedCount == secondPreview.fileCount)
        #expect(features.duplicateOutcome?.skippedCount == 0)
        #expect(features.duplicateRemovalBatch(model: model)?.fileCount == 0)
    }

    @Test @MainActor func sweepDuplicateBatchModelBenchmark1641Groups() async throws {
        guard ProcessInfo.processInfo.environment["HALCYON_DUPLICATE_BATCH_BENCHMARK"] == "1" else { return }

        let groupCount = 1_641
        let batchSize = SweepViewModel.selectionLimit
        let rootURL = URL(fileURLWithPath: "/tmp/sweep-duplicate-batch-benchmark", isDirectory: true)
        let options = SweepDuplicateOptions(minimumSize: 1)
        let groups = (0..<groupCount).map { index in
            let groupID = String(format: "%064x", index + 1)
            let keeper = benchmarkDuplicateFile(root: rootURL, index: index, isKeeper: true)
            let duplicate = benchmarkDuplicateFile(root: rootURL, index: index, isKeeper: false)
            return SweepDuplicateGroup(id: groupID, size: 4_096, files: [keeper, duplicate])
        }
        let report = SweepDuplicateReport(
            root: rootURL, options: options, groups: groups,
            filesExamined: groupCount * 2, candidateFiles: groupCount * 2,
            unreadableCount: 0, isTruncated: false, duration: .seconds(0))
        let rootNode = SweepNode(
            id: .item(rootURL), name: rootURL.lastPathComponent, kind: .folder,
            usage: nil, category: .other, safety: .safe)
        let scanResult = SweepScanResult(id: UUID(), root: rootNode, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.scanEvents = [.finished(scanResult)]
        let model = SweepViewModel()
        await model.start(.folder(rootURL), service: service).value
        let features = model.features
        features.syncDuplicates(with: scanResult)
        features.duplicateOptions = options
        features.duplicateReport = report
        features.duplicateSelection = SweepDuplicateSelection(report: report)
        features.duplicatePhase = .finished

        let sampleCount = 30
        let clock = ContinuousClock()
        var initialSamples: [Double] = []
        for index in 0..<sampleCount {
            let group = groups[index]
            let candidate = group.files[1].url
            let start = clock.now
            features.setDuplicateMarkedForRemoval(false, url: candidate, in: group.id)
            _ = features.duplicateRemovalBatch(model: model)
            initialSamples.append(benchmarkMilliseconds(start.duration(to: clock.now)))
            features.setDuplicateMarkedForRemoval(true, url: candidate, in: group.id)
            _ = features.duplicateRemovalBatch(model: model)
        }

        let firstBatch = try #require(features.duplicateRemovalBatch(model: model))
        let fakeNodes = firstBatch.groups.flatMap { group in group.files.map(\.node) }
        model.setSelected(true, nodes: fakeNodes)
        await model.moveSelectionToTrash(using: service)
        #expect(model.removedPaths.count == batchSize)

        var afterBatchSamples: [Double] = []
        for index in batchSize..<(batchSize + sampleCount) {
            let group = groups[index]
            let candidate = group.files[1].url
            let start = clock.now
            features.setDuplicateMarkedForRemoval(false, url: candidate, in: group.id)
            _ = features.duplicateRemovalBatch(model: model)
            afterBatchSamples.append(benchmarkMilliseconds(start.duration(to: clock.now)))
            features.setDuplicateMarkedForRemoval(true, url: candidate, in: group.id)
            _ = features.duplicateRemovalBatch(model: model)
        }

        let initialSorted = initialSamples.sorted()
        let afterBatchSorted = afterBatchSamples.sorted()
        let p50Index = (sampleCount - 1) / 2
        let p95Index = Int(Double(sampleCount - 1) * 0.95)
        print(
            "[SweepDuplicateBatchBenchmark] groups=\(groupCount) samples=\(sampleCount) " +
            "initial_ms_p50=\(initialSorted[p50Index]) initial_ms_p95=\(initialSorted[p95Index]) " +
            "after_batch_ms_p50=\(afterBatchSorted[p50Index]) after_batch_ms_p95=\(afterBatchSorted[p95Index])")
    }
}

private func benchmarkDuplicateFile(root: URL, index: Int, isKeeper: Bool) -> SweepDuplicateFile {
    let suffix = isKeeper ? "keeper" : "copy"
    let url = root.appendingPathComponent("group-\(index)-\(suffix).bin")
    return SweepDuplicateFile(
        url: url, size: 4_096, allocated: 4_096,
        device: 1, inode: Int64(index * 2 + (isKeeper ? 1 : 2)), modified: .distantPast)
}

private func benchmarkMilliseconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1_000_000_000_000_000
}
