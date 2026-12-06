import Darwin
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
        let group = try #require(report.groups.first)
        let keeper = try #require(group.files.first)
        var selection = SweepDuplicateSelection(report: report)
        selection.setKeeper(keeper.url, in: group.id)
        for file in group.files where file.url != keeper.url {
            selection.setMarkedForRemoval(true, url: file.url, in: group.id)
        }
        features.duplicateSelection = selection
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
        let failingURL = try #require(secondPreviewFiles.first?.url)
        service.cleanOutcomes = { url in
            url == failingURL ? .failed(.changedSinceScan) : .trashed
        }

        await features.runDuplicateCleanup(model: model, service: service)

        let registrationCalls = service.duplicateRegistrationCalls
        try #require(registrationCalls.count == 2)
        #expect(registrationCalls[1].0 == scanResult.id)
        #expect(registrationCalls[1].1.map(\.url) == secondPreviewFiles.map(\.url))
        try #require(service.cleanCalls.count == 2)
        #expect(service.cleanCalls[1].0.paths == Set(secondPreviewFiles.map(\.url)))
        #expect(features.duplicateOutcome?.trashedCount == 1)
        #expect(features.duplicateOutcome?.failedCount == 1)
        #expect(features.duplicateOutcome?.errorMessage == SweepFailure.changedSinceScan.userMessage)
        #expect(features.duplicateOutcome?.skippedCount == 0)
        #expect(features.duplicateRemovalBatch(model: model)?.fileCount == 1)
    }


    @Test @MainActor func cleansLiveDuplicateFilesFromPrivateTemporaryAndHomeDirectories() async throws {
        let fileManager = FileManager.default
        let testID = UUID().uuidString
        let prefix = "halcyon-duptrash-\(testID)"
        let roots = [
            URL(fileURLWithPath: "/private/tmp", isDirectory: true),
            fileManager.homeDirectoryForCurrentUser,
        ]

        for (rootIndex, baseURL) in roots.enumerated() {
            let rootURL = baseURL.appendingPathComponent("\(prefix)-\(rootIndex)", isDirectory: true)
            let names = [
                "\(prefix)-\(rootIndex)-group-a-keeper.bin",
                "\(prefix)-\(rootIndex)-group-a-copy.bin",
                "\(prefix)-\(rootIndex)-group-b-keeper.bin",
                "\(prefix)-\(rootIndex)-group-b-copy.bin",
            ]
            let fileURLs = names.map { rootURL.appendingPathComponent($0) }
            try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: false)
            defer {
                try? fileManager.removeItem(at: rootURL)
                let trashURL = fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
                let trashedItems = try? fileManager.contentsOfDirectory(
                    at: trashURL, includingPropertiesForKeys: nil)
                for item in trashedItems ?? [] where item.lastPathComponent.hasPrefix(prefix) {
                    try? fileManager.removeItem(at: item)
                }
            }

            let groupA = Data(repeating: 0x31, count: 16_384)
            let groupB = Data(repeating: 0x42, count: 16_384)
            try groupA.write(to: fileURLs[0])
            try groupA.write(to: fileURLs[1])
            try groupB.write(to: fileURLs[2])
            try groupB.write(to: fileURLs[3])

            let service = LiveSweepService()
            let model = SweepViewModel()
            await model.start(.folder(rootURL), service: service).value
            let scanResult = try #require(model.scanResult)
            let features = model.features
            let options = SweepDuplicateOptions(
                minimumSize: 1, maximumCandidates: fileURLs.count,
                sampleSize: 512, readBufferSize: 4_096)
            features.duplicateOptions = options
            features.startDuplicateScan(result: scanResult)
            await features.duplicateTask?.value

            let report = try #require(features.duplicateReport)
            #expect(report.groups.count == 2)
            var selection = try #require(features.duplicateSelection)
            var removals: [SweepDuplicateFile] = []
            for group in report.groups {
                let keeper = try #require(group.files.first {
                    $0.url.lastPathComponent.contains("keeper")
                })
                let copy = try #require(group.files.first {
                    $0.url.lastPathComponent.contains("copy")
                })
                selection.setKeeper(keeper.url, in: group.id)
                selection.setMarkedForRemoval(true, url: copy.url, in: group.id)
                removals.append(copy)
            }
            features.duplicateSelection = selection

            await features.runDuplicateCleanup(model: model, service: service)
            let outcome = features.duplicateOutcome
            let removedBeforeUndo = removals.map { !fileManager.fileExists(atPath: $0.url.path) }
            if outcome?.undoReceipt != nil {
                await features.undoDuplicateCleanup(model: model, service: service)
            }

            #expect(outcome?.trashedCount == removals.count)
            #expect(outcome?.skippedCount == 0)
            #expect(outcome?.failedCount == 0)
            #expect(outcome?.errorMessage == nil)
            #expect(removedBeforeUndo.allSatisfy { $0 })
            #expect(removals.allSatisfy { fileManager.fileExists(atPath: $0.url.path) })
        }
    }

    @Test(arguments: [false, true])
    @MainActor func skipsOnlyTheGroupWhoseKeeperChangesAfterVerification(
        modifyInPlace: Bool
    ) async throws {
        let fileManager = FileManager.default
        let rootURL = fileManager.temporaryDirectory.appendingPathComponent(
            "SweepDuplicateKeeperRaceTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: rootURL) }

        let urls = ["a.bin", "a copy.bin", "b.bin", "b copy.bin"].map {
            rootURL.appendingPathComponent($0)
        }
        for (index, url) in urls.enumerated() {
            try Data(repeating: index < 2 ? 0x31 : 0x42, count: 4_096).write(to: url)
        }
        let nodes = urls.map { url in
            SweepNode(
                id: .item(url), name: url.lastPathComponent, kind: .file,
                usage: SweepUsage(allocated: 4_096, logical: 4_096),
                category: .other, safety: .safe, isTrashOnly: true)
        }
        let root = SweepNode(
            id: .item(rootURL), name: rootURL.lastPathComponent, kind: .folder,
            usage: SweepUsage(allocated: 16_384, logical: 16_384),
            children: nodes, category: .other, safety: .safe)
        let result = SweepScanResult(id: UUID(), root: root, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.root = root
        service.scanEvents = [.finished(result)]
        let model = SweepViewModel()
        await model.start(.folder(rootURL), service: service).value
        let scanResult = try #require(model.scanResult)
        let options = SweepDuplicateOptions(
            minimumSize: 1, maximumCandidates: 4, sampleSize: 512, readBufferSize: 4_096)
        let scanned = SweepDuplicateScanner.scan(
            root: rootURL, home: fileManager.homeDirectoryForCurrentUser, options: options,
            progress: { _ in }, isCancelled: { false })
        let report = try #require(scanned)
        #expect(report.groups.count == 2)

        var selection = SweepDuplicateSelection(report: report)
        for group in report.groups {
            let keeper = try #require(group.files.first { !$0.url.lastPathComponent.contains(" copy") })
            let copy = try #require(group.files.first { $0.url.lastPathComponent.contains(" copy") })
            selection.setKeeper(keeper.url, in: group.id)
            selection.setMarkedForRemoval(true, url: copy.url, in: group.id)
        }
        let aGroup = try #require(report.groups.first {
            $0.files.contains { $0.url.lastPathComponent == "a.bin" }
        })
        let aKeeper = try #require(aGroup.files.first { $0.url.lastPathComponent == "a.bin" })
        let aCopy = try #require(aGroup.files.first { $0.url.lastPathComponent == "a copy.bin" })
        let bGroup = try #require(report.groups.first {
            $0.files.contains { $0.url.lastPathComponent == "b copy.bin" }
        })
        let bCopy = try #require(bGroup.files.first { $0.url.lastPathComponent == "b copy.bin" })

        let features = model.features
        features.syncDuplicates(with: scanResult)
        features.duplicateOptions = options
        features.duplicateReport = report
        features.duplicateSelection = selection
        features.duplicatePhase = .finished
        service.duplicateRegistration = { _, _, files in
            if modifyInPlace {
                let handle = try FileHandle(forWritingTo: aKeeper.url)
                defer { try? handle.close() }
                try handle.write(contentsOf: Data(repeating: 0x99, count: 4_096))
            } else {
                try fileManager.removeItem(at: aKeeper.url)
            }
            return Set(files.map(\.url))
        }

        await features.runDuplicateCleanup(model: model, service: service)

        #expect(service.duplicateRegistrationCalls.count == 1)
        try #require(service.cleanCalls.count == 1)
        #expect(service.cleanCalls[0].0.paths == Set([bCopy.url]))
        #expect(fileManager.fileExists(atPath: aCopy.url.path))
        #expect(features.duplicateOutcome?.trashedCount == 1)
        #expect(features.duplicateOutcome?.skippedCount == 1)
        #expect(features.duplicateOutcome?.undoReceipt != nil)
    }

    @Test @MainActor func duplicateCleanupBlocksBrowserCleanupUntilBatchCompletes() async throws {
        let fileManager = FileManager.default
        let rootURL = fileManager.temporaryDirectory.appendingPathComponent(
            "SweepDuplicateBusyTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: rootURL) }

        let bytes = Data(repeating: 0x5A, count: 4_096)
        let keeperURL = rootURL.appendingPathComponent("keeper.bin")
        let duplicateURL = rootURL.appendingPathComponent("duplicate.bin")
        let browserURL = rootURL.appendingPathComponent("browser.bin")
        try bytes.write(to: keeperURL)
        try bytes.write(to: duplicateURL)
        try Data(repeating: 0xA5, count: 4_096).write(to: browserURL)

        let fileURLs = [keeperURL, duplicateURL, browserURL]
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
        service.duplicateRegistration = { _, _, files in Set(files.map(\.url)) }
        let model = SweepViewModel()
        await model.start(.folder(rootURL), service: service).value
        let scanResult = try #require(model.scanResult)
        let options = SweepDuplicateOptions(
            minimumSize: 1, maximumCandidates: fileURLs.count, sampleSize: 512, readBufferSize: 4_096)
        let scanned = SweepDuplicateScanner.scan(
            root: rootURL,
            home: fileManager.homeDirectoryForCurrentUser,
            options: options,
            progress: { _ in },
            isCancelled: { false })
        let report = try #require(scanned)
        let group = try #require(report.groups.first)
        let keeper = try #require(group.files.first)
        var selection = SweepDuplicateSelection(report: report)
        selection.setKeeper(keeper.url, in: group.id)
        for file in group.files where file.url != keeper.url {
            selection.setMarkedForRemoval(true, url: file.url, in: group.id)
        }
        let features = model.features
        features.syncDuplicates(with: scanResult)
        features.duplicateOptions = options
        features.duplicateReport = report
        features.duplicateSelection = selection
        features.duplicatePhase = .finished
        let gate = FakeSweepBatchGate()
        service.cleanBatchGate = gate

        let browserNode = try #require(treeFiles.first { $0.url == browserURL })
        model.setSelected(true, node: browserNode)
        #expect(model.selectedPaths == Set([browserURL]))
        let cleanup = Task {
            await features.runDuplicateCleanup(model: model, service: service)
        }

        await gate.waitUntilStarted()
        #expect(model.isBusy)
        #expect(service.cleanCalls.count == 1)
        await model.moveSelectionToTrash(using: service)
        #expect(service.cleanCalls.count == 1)
        #expect(service.prepareCalls.count == 1)
        #expect(model.selectedPaths == Set([browserURL]))

        gate.release()
        await cleanup.value
        #expect(!model.isBusy)
        #expect(features.duplicateOutcome?.trashedCount == 1)
    }

    @Test @MainActor func cancellingDuplicateCleanupDuringVerificationSkipsCleanupAndReleasesBusyState() async throws {
        let fileManager = FileManager.default
        let rootURL = fileManager.temporaryDirectory.appendingPathComponent(
            "SweepDuplicateCancelTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: false)
        defer { try? fileManager.removeItem(at: rootURL) }

        let fileSize: Int64 = 256 * 1_024 * 1_024
        let fileURLs = ["keeper.bin", "copy.bin"].map { rootURL.appendingPathComponent($0) }
        let duplicateFiles = try fileURLs.enumerated().map { _, url in
            #expect(fileManager.createFile(atPath: url.path, contents: nil))
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(fileSize))
            try handle.close()

            var metadata = stat()
            let status: Int32 = url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return -1 }
                return Darwin.lstat(path, &metadata)
            }
            #expect(status == 0)
            return SweepDuplicateFile(
                url: url, size: fileSize, allocated: fileSize,
                device: Int64(metadata.st_dev), inode: Int64(metadata.st_ino), modified: Date())
        }
        let groupID = String(repeating: "0", count: 64)
        let options = SweepDuplicateOptions(
            minimumSize: 1, maximumCandidates: 2, sampleSize: 1_048_576,
            readBufferSize: 1_048_576)
        let group = SweepDuplicateGroup(id: groupID, size: fileSize, files: duplicateFiles)
        let report = SweepDuplicateReport(
            root: rootURL, options: options, groups: [group], filesExamined: 2,
            candidateFiles: 2, unreadableCount: 0, isTruncated: false, duration: .seconds(0))
        let rootNode = SweepNode(
            id: .item(rootURL), name: rootURL.lastPathComponent, kind: .folder,
            usage: nil, children: duplicateFiles.map(\.node), category: .other, safety: .safe)
        let scanResult = SweepScanResult(
            id: UUID(), root: rootNode, coverage: SweepScanCoverage())
        let service = FakeSweepService()
        service.root = rootNode
        service.scanEvents = [.finished(scanResult)]
        let model = SweepViewModel()
        await model.start(.folder(rootURL), service: service).value
        let currentResult = try #require(model.scanResult)
        let features = model.features
        features.syncDuplicates(with: currentResult)
        features.duplicateOptions = options
        features.duplicateReport = report
        var selection = SweepDuplicateSelection(report: report)
        selection.setKeeper(fileURLs[0], in: groupID)
        selection.setMarkedForRemoval(true, url: fileURLs[1], in: groupID)
        features.duplicateSelection = selection
        features.duplicatePhase = .finished

        let cleanupTask = try #require(model.startDuplicateCleanup(using: service))
        var isVerifying = false
        for _ in 0..<10_000 {
            if model.isBusy, model.canCancelBatch,
               case .cleaning = features.duplicatePhase {
                isVerifying = true
                break
            }
            await Task.yield()
        }
        #expect(isVerifying)

        model.cancelBatch()
        await cleanupTask.value

        #expect(!model.isBusy)
        #expect(!model.canCancelBatch)
        if case .finished = features.duplicatePhase {
        } else {
            #expect(Bool(false))
        }
        #expect(features.duplicateOutcome == nil)
        #expect(service.duplicateRegistrationCalls.isEmpty)
        #expect(service.cleanCalls.isEmpty)
        #expect(fileURLs.allSatisfy { fileManager.fileExists(atPath: $0.path) })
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
    let suffix = isKeeper ? "" : " copy"
    let url = root.appendingPathComponent("group-\(index)\(suffix).bin")
    return SweepDuplicateFile(
        url: url, size: 4_096, allocated: 4_096,
        device: 1, inode: Int64(index * 2 + (isKeeper ? 1 : 2)), modified: .distantPast)
}

private func benchmarkMilliseconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1_000_000_000_000_000
}
