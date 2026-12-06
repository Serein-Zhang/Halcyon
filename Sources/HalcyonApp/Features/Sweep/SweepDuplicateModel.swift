import Foundation
import HalcyonCore
import HalcyonPlatform
import os

/// 后台扫描只保留最新进度；主线程每 100 ms 取一次，不为扫描器的每次回调创建任务。
private final class SweepDuplicateProgressMailbox: @unchecked Sendable {
    private struct State: Sendable {
        var latest: SweepDuplicateProgress?
        var isFinished = false
        var isCancelled = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State(latest: nil))

    func report(_ progress: SweepDuplicateProgress) {
        state.withLock { $0.latest = progress }
    }

    func takeLatest() -> SweepDuplicateProgress? {
        state.withLock { state in
            let progress = state.latest
            state.latest = nil
            return progress
        }
    }

    /// 哈希器在 Dispatch 工作线程上检查取消，那里没有当前 Task，只能读这个标志。
    func cancel() {
        state.withLock { $0.isCancelled = true }
    }

    var isCancelled: Bool {
        state.withLock { $0.isCancelled }
    }

    func finish() {
        state.withLock { $0.isFinished = true }
    }

    var isFinished: Bool {
        state.withLock { $0.isFinished }
    }
}

extension SweepFeaturesModel {
    /// 新结果会使旧扫描及其报告失效。
    func syncDuplicates(with result: SweepScanResult) {
        guard duplicateResultID != result.id else { return }
        duplicateGeneration += 1
        duplicateTask?.cancel()
        duplicateTask = nil
        duplicateReport = nil
        duplicateSelection = nil
        duplicateOutcome = nil
        duplicatePhase = .idle
        duplicateResultID = result.id
    }

    /// 在 utility 任务里遍历与哈希；主线程任务以固定频率读取合并后的最新进度。
    func startDuplicateScan(result: SweepScanResult) {
        syncDuplicates(with: result)
        switch duplicatePhase {
        case .scanning, .cleaning:
            return
        case .idle, .finished, .cancelled, .failed:
            break
        }

        duplicateTask?.cancel()
        duplicateTask = nil
        duplicateGeneration += 1
        let generation = duplicateGeneration
        duplicateReport = nil
        duplicateSelection = nil
        duplicateOutcome = nil
        guard let root = result.root.url else {
            duplicatePhase = .failed(String(localized: "无法读取扫描位置"))
            return
        }

        let options = duplicateOptions
        let home = FileManager.default.homeDirectoryForCurrentUser
        let mailbox = SweepDuplicateProgressMailbox()
        duplicatePhase = .scanning(SweepDuplicateProgress(stage: .enumerating))

        let scanTask = Task.detached(priority: .utility) { () -> (SweepDuplicateReport, SweepDuplicateSelection)? in
            defer { mailbox.finish() }
            guard let report = SweepDuplicateScanner.scan(
                root: root,
                home: home,
                options: options,
                progress: { progress in mailbox.report(progress) },
                isCancelled: { mailbox.isCancelled }
            ), !mailbox.isCancelled else { return nil }
            return (report, SweepDuplicateSelection(report: report))
        }

        duplicateTask = Task { @MainActor [weak self] in
            let output = await withTaskCancellationHandler {
                while !Task.isCancelled && !mailbox.isFinished {
                    do {
                        try await Task.sleep(nanoseconds: 100_000_000)
                    } catch {
                        break
                    }
                    guard !Task.isCancelled else { break }
                    guard let progress = mailbox.takeLatest() else { continue }
                    if let self,
                       self.duplicateGeneration == generation,
                       self.duplicateResultID == result.id {
                        self.duplicatePhase = .scanning(progress)
                    }
                }

                if !Task.isCancelled,
                   let progress = mailbox.takeLatest(),
                   let self,
                   self.duplicateGeneration == generation,
                   self.duplicateResultID == result.id {
                    self.duplicatePhase = .scanning(progress)
                }
                return await scanTask.value
            } onCancel: {
                mailbox.cancel()
                scanTask.cancel()
            }

            guard let self,
                  self.duplicateGeneration == generation,
                  self.duplicateResultID == result.id else { return }
            guard !Task.isCancelled, let (report, selection) = output else {
                self.duplicatePhase = .cancelled
                return
            }
            self.duplicateReport = report
            self.duplicateSelection = selection
            self.duplicateOutcome = nil
            self.duplicatePhase = .finished
        }
    }

    func cancelDuplicateScan() {
        guard case .scanning = duplicatePhase else { return }
        duplicateGeneration += 1
        duplicateTask?.cancel()
        duplicateTask = nil
        duplicatePhase = .cancelled
    }

    /// 只允许在没有扫描或清理时调整下次扫描的大小门槛。
    func setDuplicateMinimumSize(_ bytes: Int64) {
        switch duplicatePhase {
        case .scanning, .cleaning:
            return
        case .idle, .finished, .cancelled, .failed:
            break
        }
        let minimumSize = max(1, bytes)
        guard duplicateOptions.minimumSize != minimumSize else { return }
        var options = duplicateOptions
        options.minimumSize = minimumSize
        duplicateOptions = options
    }

    func setDuplicateKeeper(_ url: URL, in groupID: String) {
        guard case .finished = duplicatePhase, var selection = duplicateSelection else { return }
        selection.setKeeper(url, in: groupID)
        duplicateSelection = selection
    }

    func setDuplicateMarkedForRemoval(_ marked: Bool, url: URL, in groupID: String) {
        guard case .finished = duplicatePhase, var selection = duplicateSelection else { return }
        selection.setMarkedForRemoval(marked, url: url, in: groupID)
        duplicateSelection = selection
    }

    func duplicateRemovalBatch(model: SweepViewModel) -> SweepDuplicateRemovalBatch? {
        duplicateSelection?.removalBatch(limit: Self.batchLimit, isRemoved: model.isRemoved)
    }

    /// 仅将复核并注册接受的重复文件节点交给清理服务；每批最多使用清理服务的注册上限。
    func runDuplicateCleanup(model: SweepViewModel, service: any SweepService) async {
        guard !Task.isCancelled else { return }
        guard case .finished = duplicatePhase,
              let scanID = duplicateResultID,
              model.scanResult?.id == scanID else { return }
        guard let operationID = model.beginWorkspaceOperation() else { return }
        defer { model.endWorkspaceOperation(operationID) }
        guard let batch = duplicateRemovalBatch(model: model) else { return }

        let initialSkipped = batch.unavailableCount
        let plannedCount = batch.fileCount
        duplicatePhase = .cleaning

        guard !batch.groups.isEmpty else {
            duplicateOutcome = SweepWorkspaceOutcome(
                trashedCount: 0, failedCount: 0, skippedCount: initialSkipped,
                reclaimedBytes: 0, errorMessage: nil, undoReceipt: nil)
            duplicatePhase = .finished
            return
        }

        let options = duplicateOptions
        let mailbox = SweepDuplicateProgressMailbox()
        let verificationTask = Task.detached(priority: .userInitiated) {
            SweepDuplicateVerifier.verify(
                batch.groups, options: options, isCancelled: { mailbox.isCancelled })
        }
        let verified = await withTaskCancellationHandler {
            await verificationTask.value
        } onCancel: {
            mailbox.cancel()
            verificationTask.cancel()
        }
        guard !Task.isCancelled else {
            duplicatePhase = .finished
            return
        }
        guard duplicateResultID == scanID, model.scanResult?.id == scanID else { return }
        guard let verified else {
            duplicatePhase = .finished
            return
        }

        let changedCount = plannedCount - verified.count
        let changedMessage = changedCount > 0
            ? String(localized: "有 \(changedCount) 个文件在查找后发生了变化，已跳过。可以重新查找后再清理。", locale: SweepFormat.pluralLocale())
            : nil
        let skippedBeforeRegistration = initialSkipped + changedCount
        guard !verified.isEmpty else {
            duplicateOutcome = SweepWorkspaceOutcome(
                trashedCount: 0, failedCount: 0, skippedCount: skippedBeforeRegistration,
                reclaimedBytes: 0, errorMessage: changedMessage, undoReceipt: nil)
            duplicatePhase = .finished
            return
        }

        do {
            let accepted = try await service.registerDuplicateCandidates(scanID: scanID, files: verified)
            guard !Task.isCancelled else {
                duplicatePhase = .finished
                return
            }
            guard duplicateResultID == scanID, model.scanResult?.id == scanID else { return }
            let acceptedFiles = verified.filter { accepted.contains($0.url) }
            let skippedBeforeKeeperCheck = skippedBeforeRegistration + verified.count - acceptedFiles.count
            guard !acceptedFiles.isEmpty else {
                duplicateOutcome = SweepWorkspaceOutcome(
                    trashedCount: 0, failedCount: 0, skippedCount: skippedBeforeKeeperCheck,
                    reclaimedBytes: 0, errorMessage: changedMessage, undoReceipt: nil)
                duplicatePhase = .finished
                return
            }

            let acceptedURLs = Set(acceptedFiles.map(\.url))
            let acceptedGroups = batch.groups.compactMap { group -> (
                groupID: String, keeper: SweepDuplicateFile, files: [SweepDuplicateFile]
            )? in
                let files = group.files.filter { acceptedURLs.contains($0.url) }
                return files.isEmpty ? nil : (groupID: group.groupID, keeper: group.keeper, files: files)
            }
            let keeperTask = Task.detached(priority: .userInitiated) {
                SweepDuplicateVerifier.verifyKeepers(
                    acceptedGroups, options: options, isCancelled: { mailbox.isCancelled })
            }
            let readyFiles = await withTaskCancellationHandler {
                await keeperTask.value
            } onCancel: {
                mailbox.cancel()
                keeperTask.cancel()
            }
            guard !Task.isCancelled else {
                duplicatePhase = .finished
                return
            }
            guard duplicateResultID == scanID, model.scanResult?.id == scanID else { return }
            guard let readyFiles else {
                duplicatePhase = .finished
                return
            }
            let skippedKeepers = acceptedFiles.count - readyFiles.count
            let skippedBeforeCleanup = skippedBeforeKeeperCheck + skippedKeepers
            let latestChangedMessage = skippedKeepers > 0
                ? String(localized: "部分保留项已改变或无法读取，相关文件已跳过。可以重新查找后再清理。")
                : changedMessage
            guard !readyFiles.isEmpty else {
                duplicateOutcome = SweepWorkspaceOutcome(
                    trashedCount: 0, failedCount: 0, skippedCount: skippedBeforeCleanup,
                    reclaimedBytes: 0, errorMessage: latestChangedMessage, undoReceipt: nil)
                duplicatePhase = .finished
                return
            }

            let cleanupResult = await model.cleanWorkspaceNodes(
                readyFiles.map(\.node), using: service, operationID: operationID)
            guard !Task.isCancelled else {
                duplicatePhase = .finished
                return
            }
            guard duplicateResultID == scanID, model.scanResult?.id == scanID else { return }
            if let cleanupResult {
                let sizes = Dictionary(
                    readyFiles.compactMap { item in
                        item.node.url.map { ($0, item.node.usage?.allocated ?? 0) }
                    },
                    uniquingKeysWith: { first, _ in first })
                let selectedURLs = Set(sizes.keys)
                var trashedCount = 0
                var failedCount = 0
                var reclaimedBytes: Int64 = 0
                var seenFailureMessages: Set<String> = []
                var failureMessages: [String] = []
                for item in cleanupResult.items where selectedURLs.contains(item.url) {
                    switch item.outcome {
                    case .trashed, .deleted:
                        trashedCount += 1
                        let (sum, overflow) = reclaimedBytes.addingReportingOverflow(sizes[item.url] ?? 0)
                        reclaimedBytes = overflow ? .max : sum
                    case .failed(let failure):
                        failedCount += 1
                        if seenFailureMessages.insert(failure.userMessage).inserted {
                            failureMessages.append(failure.userMessage)
                        }
                    case .notStarted:
                        failedCount += 1
                    case .restored:
                        break
                    }
                }
                var errorMessages = failureMessages
                if let actionError = model.actionError, !errorMessages.contains(actionError) {
                    errorMessages.insert(actionError, at: 0)
                }
                let cleanup = SweepWorkspaceOutcome(
                    trashedCount: trashedCount, failedCount: failedCount, skippedCount: 0,
                    reclaimedBytes: reclaimedBytes,
                    errorMessage: errorMessages.isEmpty ? nil : errorMessages.joined(separator: "\n"),
                    undoReceipt: cleanupResult.undoReceipt)
                duplicateOutcome = SweepWorkspaceOutcome(
                    trashedCount: cleanup.trashedCount,
                    failedCount: cleanup.failedCount,
                    skippedCount: skippedBeforeCleanup + cleanup.skippedCount,
                    reclaimedBytes: cleanup.reclaimedBytes,
                    errorMessage: cleanup.errorMessage ?? latestChangedMessage,
                    undoReceipt: cleanup.undoReceipt)
            } else {
                duplicateOutcome = SweepWorkspaceOutcome(
                    trashedCount: 0, failedCount: 0,
                    skippedCount: skippedBeforeCleanup + (model.actionError == nil ? readyFiles.count : 0),
                    reclaimedBytes: 0, errorMessage: model.actionError ?? latestChangedMessage,
                    undoReceipt: nil)
            }
            duplicatePhase = .finished
        } catch {
            guard duplicateResultID == scanID, model.scanResult?.id == scanID else { return }
            duplicateOutcome = SweepWorkspaceOutcome(
                trashedCount: 0, failedCount: 0, skippedCount: initialSkipped + plannedCount,
                reclaimedBytes: 0,
                errorMessage: (error as? SweepFailure)?.userMessage ?? error.localizedDescription,
                undoReceipt: nil)
            duplicatePhase = .finished
        }
    }

    func undoDuplicateCleanup(model: SweepViewModel, service: any SweepService) async {
        guard let resultID = duplicateResultID, canUndo(duplicateOutcome, model: model) else { return }
        let updatedOutcome = await undo(duplicateOutcome, model: model, service: service)
        guard duplicateResultID == resultID else { return }
        duplicateOutcome = updatedOutcome
    }
}
