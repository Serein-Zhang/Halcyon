import AppKit
import HalcyonPlatform

enum SweepBoostQuitter {
    nonisolated static func state(
        expected: ProcessIdentity,
        metadata: ProcessMetadata?,
        systemListsApplication: Bool
    ) -> SweepBoostProcessState {
        guard let metadata else {
            return systemListsApplication ? .unreadable : .gone
        }
        return metadata.identity == expected ? .sameProcess : .replaced
    }

    nonisolated static func outcome(
        request: SweepBoostRequest,
        state: SweepBoostProcessState
    ) -> SweepBoostQuitOutcome {
        switch (request, state) {
        case (.notSent, _):
            .notSent
        case (_, .gone), (_, .replaced):
            .exited
        case (.delivered, .sameProcess):
            .stillRunning
        case (.refused, .sameProcess):
            .failed
        case (.unconfirmed, .sameProcess), (_, .unreadable):
            .unknown
        }
    }

    nonisolated static func requests(
        for apps: [SweepBoostApp],
        verified: Set<ProcessIdentity>,
        results: [DailyApplicationQuitResult]?
    ) -> [ProcessIdentity: SweepBoostRequest] {
        let outcomesByPID: [Int32: DailyApplicationQuitResult.Outcome]? = results.map { results in
            Dictionary(
                results.map { ($0.id, $0.outcome) },
                uniquingKeysWith: { first, _ in first })
        }

        var requests: [ProcessIdentity: SweepBoostRequest] = [:]
        requests.reserveCapacity(apps.count)
        var seenPIDs: Set<Int32> = []
        seenPIDs.reserveCapacity(apps.count)

        for app in apps {
            let identity = app.identity
            guard seenPIDs.insert(identity.pid).inserted else {
                requests[identity] = .notSent
                continue
            }
            guard verified.contains(identity) else {
                requests[identity] = .notSent
                continue
            }
            guard let outcomesByPID else {
                requests[identity] = .unconfirmed
                continue
            }
            guard let result = outcomesByPID[identity.pid] else {
                requests[identity] = .notSent
                continue
            }

            switch result {
            case .quit, .stillRunning:
                requests[identity] = .delivered
            case .refused:
                requests[identity] = .refused
            }
        }
        return requests
    }

    @MainActor
    static func quit(_ apps: [SweepBoostApp]) async -> [SweepBoostQuitReport] {
        var verifiedApps: [DailyQuittableApplication] = []
        verifiedApps.reserveCapacity(apps.count)
        var verified: Set<ProcessIdentity> = []
        verified.reserveCapacity(apps.count)

        for app in apps {
            guard let confirmation = ProcessListActions.confirmation(for: app.sample),
                confirmation.application == app.application,
                confirmation.id == app.identity
            else { continue }
            verifiedApps.append(app.application)
            verified.insert(app.identity)
        }

        var results: [DailyApplicationQuitResult]?
        if !verifiedApps.isEmpty {
            do {
                results = try await ApplicationQuitter.quitApplications(verifiedApps)
            } catch {
                results = nil
            }
        }

        let requestsByIdentity = requests(for: apps, verified: verified, results: results)
        return apps.map { app in
            let request = requestsByIdentity[app.identity] ?? .notSent
            guard request != .notSent else {
                return SweepBoostQuitReport(id: app.identity, name: app.name, outcome: .notSent)
            }

            let metadata = DarwinProcessReader.metadata(for: app.identity.pid)
            let systemListsApplication = NSRunningApplication(processIdentifier: app.identity.pid)
                .map { !$0.isTerminated } ?? false
            let processState = state(
                expected: app.identity,
                metadata: metadata,
                systemListsApplication: systemListsApplication)
            return SweepBoostQuitReport(
                id: app.identity,
                name: app.name,
                outcome: outcome(request: request, state: processState))
        }
    }
}
