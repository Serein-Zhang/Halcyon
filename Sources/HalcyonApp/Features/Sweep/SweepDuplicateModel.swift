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

        let scanTask = Task.detached(priority: .utility) {
            defer { mailbox.finish() }
            return SweepDuplicateScanner.scan(
                root: root,
                home: home,
                options: options,
                progress: { progress in mailbox.report(progress) },
                isCancelled: { mailbox.isCancelled }
            )
        }

        duplicateTask = Task { @MainActor [weak self] in
            let report = await withTaskCancellationHandler {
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
            guard !Task.isCancelled, let report else {
                self.duplicatePhase = .cancelled
                return
            }
            self.duplicateReport = report
            self.duplicateSelection = SweepDuplicateSelection(report: report)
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


    /// 仅将复核并注册接受的重复文件节点交给清理服务；每批最多使用清理服务的注册上限。
    func runDuplicateCleanup(model: SweepViewModel, service: any SweepService) async {
        guard case .finished = duplicatePhase,
              let report = duplicateReport,
              let selection = duplicateSelection,
              let scanID = duplicateResultID,
              model.scanResult?.id == scanID else { return }

        var plan: [(groupID: String, keeper: SweepDuplicateFile, files: [SweepDuplicateFile])] = []
        var initialSkipped = 0
        var plannedCount = 0
        for group in report.groups {
            let candidates = group.files.filter {
                selection.isMarkedForRemoval($0.url, in: group.id) && !model.isRemoved($0.url)
            }
            guard !candidates.isEmpty else { continue }

            let selectedKeeper = selection.keeper(in: group.id).flatMap { keeperURL in
                group.files.first { $0.url.standardizedFileURL == keeperURL.standardizedFileURL }
            }
            let keeper: SweepDuplicateFile?
            if let selectedKeeper, !model.isRemoved(selectedKeeper.url) {
                keeper = selectedKeeper
            } else {
                keeper = group.files.first {
                    !model.isRemoved($0.url) && !selection.isMarkedForRemoval($0.url, in: group.id)
                }
            }
            guard let keeper else {
                initialSkipped += candidates.count
                continue
            }

            let capacity = max(0, Self.batchLimit - plannedCount)
            let batchFiles = Array(candidates.prefix(capacity))
            initialSkipped += candidates.count - batchFiles.count
            guard !batchFiles.isEmpty else { continue }
            plan.append((groupID: group.id, keeper: keeper, files: batchFiles))
            plannedCount += batchFiles.count
        }
        duplicatePhase = .cleaning

        guard !plan.isEmpty else {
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
                plan, options: options, isCancelled: { mailbox.isCancelled })
        }
        let verified = await withTaskCancellationHandler {
            await verificationTask.value
        } onCancel: {
            mailbox.cancel()
            verificationTask.cancel()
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
            guard duplicateResultID == scanID, model.scanResult?.id == scanID else { return }
            let acceptedFiles = verified.filter { accepted.contains($0.url) }
            let skippedBeforeCleanup = skippedBeforeRegistration + verified.count - acceptedFiles.count

            guard !acceptedFiles.isEmpty else {
                duplicateOutcome = SweepWorkspaceOutcome(
                    trashedCount: 0, failedCount: 0, skippedCount: skippedBeforeCleanup,
                    reclaimedBytes: 0, errorMessage: changedMessage, undoReceipt: nil)
                duplicatePhase = .finished
                return
            }

            let cleanup = await moveToTrash(acceptedFiles.map(\.node), model: model, service: service)
            guard duplicateResultID == scanID, model.scanResult?.id == scanID else { return }
            if let cleanup {
                duplicateOutcome = SweepWorkspaceOutcome(
                    trashedCount: cleanup.trashedCount,
                    failedCount: cleanup.failedCount,
                    skippedCount: skippedBeforeCleanup + cleanup.skippedCount,
                    reclaimedBytes: cleanup.reclaimedBytes,
                    errorMessage: cleanup.errorMessage ?? changedMessage,
                    undoReceipt: cleanup.undoReceipt)
            } else {
                duplicateOutcome = SweepWorkspaceOutcome(
                    trashedCount: 0, failedCount: 0,
                    skippedCount: skippedBeforeCleanup + acceptedFiles.count,
                    reclaimedBytes: 0, errorMessage: changedMessage, undoReceipt: nil)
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
