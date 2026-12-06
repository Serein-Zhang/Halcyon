import Darwin
import Foundation
import HalcyonCore
import HalcyonPlatform

extension SweepFeaturesModel {
    func smartCleanSource(for model: SweepViewModel) -> SweepWorkspaceSource? {
        guard let result = model.scanResult else { return nil }
        return SweepWorkspaceSource(resultID: result.id, revision: model.resultTreeRevision)
    }

    func refreshSmartClean(model: SweepViewModel) {
        guard let source = smartCleanSource(for: model) else {
            smartCleanTask?.cancel()
            smartCleanTask = nil
            smartCleanPlan = nil
            smartCleanSource = nil
            smartCleanOutcome = nil
            smartCleanPhase = .idle
            return
        }

        if source == smartCleanSource,
           smartCleanPlan != nil || smartCleanPhase == .analyzing || smartCleanPhase == .cleaning
        {
            return
        }

        smartCleanTask?.cancel()
        let previousPlan = smartCleanSource?.resultID == source.resultID ? smartCleanPlan : nil
        if smartCleanSource?.resultID != source.resultID {
            smartCleanPlan = nil
        }
        smartCleanSource = source
        smartCleanOutcome = nil
        smartCleanPhase = .analyzing

        guard let result = model.scanResult else { return }
        let root = result.root
        let home = FileManager.default.homeDirectoryForCurrentUser
        let now = Date()
        smartCleanTask = Task { [weak self, weak model] in
            let worker = Task.detached(priority: .utility) {
                SweepCleanupAdvisor.suggestions(
                    in: root,
                    home: home,
                    now: now,
                    fileDates: { url in Self.modificationDate(at: url) },
                    isDataless: { url in Self.datalessStatus(at: url) },
                    isCancelled: { Task.isCancelled })
            }
            let suggestions = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }

            guard let self, let model, !Task.isCancelled,
                  self.smartCleanSource == source
            else { return }
            guard self.smartCleanSource(for: model) == source else {
                self.smartCleanTask = nil
                self.smartCleanPlan = nil
                self.smartCleanSource = nil
                self.smartCleanOutcome = nil
                self.smartCleanPhase = .idle
                return
            }

            self.smartCleanPlan = SweepSmartCleanPlan(
                suggestions: suggestions, preserving: previousPlan)
            self.smartCleanSource = source
            self.smartCleanOutcome = nil
            self.smartCleanPhase = .ready
            self.smartCleanTask = nil
        }
    }

    func setSmartCleanSelected(_ selected: Bool, url: URL) {
        guard smartCleanPhase == .ready, var plan = smartCleanPlan else { return }
        plan.setSelected(selected, url: url)
        smartCleanPlan = plan
    }

    func setSmartCleanSelected(_ selected: Bool, category: SweepCleanupSuggestion.Category) {
        guard smartCleanPhase == .ready, var plan = smartCleanPlan else { return }
        plan.setSelected(selected, category: category)
        smartCleanPlan = plan
    }

    func setSmartCleanSelected(_ selected: Bool, tier: SweepSmartCleanTier) {
        guard smartCleanPhase == .ready, var plan = smartCleanPlan else { return }
        plan.setSelected(selected, tier: tier)
        smartCleanPlan = plan
    }

    func runSmartClean(model: SweepViewModel, service: any SweepService) async {
        guard smartCleanPhase == .ready,
              let plan = smartCleanPlan,
              let source = smartCleanSource(for: model),
              smartCleanSource == source,
              !model.isBusy
        else { return }

        let nodes = plan.nodesToClean { url in model.isRemoved(url) }
        guard !nodes.isEmpty else { return }

        smartCleanPhase = .cleaning
        smartCleanOutcome = nil
        let outcome = await moveToTrash(nodes, model: model, service: service)

        guard smartCleanSource == source else { return }
        guard smartCleanSource(for: model) == source else {
            smartCleanPlan = nil
            smartCleanSource = nil
            smartCleanOutcome = nil
            smartCleanPhase = .idle
            return
        }
        smartCleanOutcome = outcome
        smartCleanPhase = .ready
    }

    func undoSmartClean(model: SweepViewModel, service: any SweepService) async {
        guard let source = smartCleanSource(for: model), smartCleanSource == source,
              let outcome = smartCleanOutcome
        else { return }

        let updatedOutcome = await undo(outcome, model: model, service: service)
        guard smartCleanSource == source,
              smartCleanSource(for: model) == source
        else { return }
        smartCleanOutcome = updatedOutcome
    }

    nonisolated private static func modificationDate(at url: URL) -> Date? {
        var information = stat()
        let status = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return lstat(path, &information)
        }
        guard status == 0 else { return nil }
        return Date(
            timeIntervalSince1970: TimeInterval(information.st_mtimespec.tv_sec)
                + TimeInterval(information.st_mtimespec.tv_nsec) / 1_000_000_000)
    }

    nonisolated private static func datalessStatus(at url: URL) -> Bool? {
        var information = stat()
        let status = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return lstat(path, &information)
        }
        guard status == 0 else { return nil }
        return UInt32(information.st_flags) & UInt32(SF_DATALESS) != 0
    }
}
