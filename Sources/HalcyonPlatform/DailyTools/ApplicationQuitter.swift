import AppKit
import Foundation

package struct DailyQuittableApplicationCandidate: Equatable, Sendable {
    package let id: Int32
    package let name: String
    package let bundleIdentifier: String?
    package let launchDate: Date?
    package let bundleURL: URL?
    package let isRegular: Bool
    package let isTerminated: Bool
    package let isCurrentProcess: Bool

    package init(
        id: Int32,
        name: String,
        bundleIdentifier: String?,
        launchDate: Date?,
        bundleURL: URL?,
        isRegular: Bool,
        isTerminated: Bool,
        isCurrentProcess: Bool
    ) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.launchDate = launchDate
        self.bundleURL = bundleURL
        self.isRegular = isRegular
        self.isTerminated = isTerminated
        self.isCurrentProcess = isCurrentProcess
    }
}

@MainActor
package enum DailyQuittableApplications {
    package static func current() -> [DailyQuittableApplication] {
        let currentProcessIdentifier = ProcessInfo.processInfo.processIdentifier
        let candidates = NSWorkspace.shared.runningApplications.map {
            candidate(for: $0, currentProcessIdentifier: currentProcessIdentifier)
        }
        return filteredCandidates(candidates, currentBundleIdentifier: Bundle.main.bundleIdentifier)
    }

    package static func candidate(
        for application: NSRunningApplication,
        currentProcessIdentifier: Int32 = ProcessInfo.processInfo.processIdentifier
    ) -> DailyQuittableApplicationCandidate {
        DailyQuittableApplicationCandidate(
            id: application.processIdentifier,
            name: application.localizedName ?? application.bundleIdentifier ?? String(application.processIdentifier),
            bundleIdentifier: application.bundleIdentifier,
            launchDate: application.launchDate,
            bundleURL: application.bundleURL,
            isRegular: application.activationPolicy == .regular,
            isTerminated: application.isTerminated,
            isCurrentProcess: application.processIdentifier == currentProcessIdentifier)
    }

    package nonisolated static func filteredCandidates(
        _ candidates: [DailyQuittableApplicationCandidate],
        currentBundleIdentifier: String?
    ) -> [DailyQuittableApplication] {
        let candidatesByID = Dictionary(grouping: candidates, by: \.id)
        return candidates
            .filter {
                candidatesByID[$0.id]?.count == 1
                    && isEligible($0, currentBundleIdentifier: currentBundleIdentifier)
            }
            .compactMap { candidate in
                guard let bundleIdentifier = candidate.bundleIdentifier,
                    let launchDate = candidate.launchDate
                else { return nil }
                return DailyQuittableApplication(
                    id: candidate.id, name: candidate.name,
                    bundleIdentifier: bundleIdentifier, launchDate: launchDate)
            }
            .sorted { lhs, rhs in
                let order = lhs.name.localizedStandardCompare(rhs.name)
                if order == .orderedSame { return lhs.id < rhs.id }
                return order == .orderedAscending
            }
    }

    package nonisolated static func matchingConfirmedApplications(
        _ confirmedApplications: [DailyQuittableApplication],
        liveCandidates: [DailyQuittableApplicationCandidate],
        currentBundleIdentifier: String?
    ) -> [DailyQuittableApplication] {
        let confirmedByID = Dictionary(grouping: confirmedApplications, by: \.id)
        let liveCandidatesByID = Dictionary(grouping: liveCandidates, by: \.id)
        return confirmedApplications.filter { confirmed in
            guard confirmedByID[confirmed.id]?.count == 1,
                let candidates = liveCandidatesByID[confirmed.id],
                candidates.count == 1,
                let candidate = candidates.first
            else { return false }
            return matches(
                confirmed, candidate: candidate,
                currentBundleIdentifier: currentBundleIdentifier)
        }
    }

    package nonisolated static func matches(
        _ confirmed: DailyQuittableApplication,
        candidate: DailyQuittableApplicationCandidate,
        currentBundleIdentifier: String?
    ) -> Bool {
        guard confirmed.bundleIdentifier != nil,
            confirmed.id == candidate.id,
            confirmed.bundleIdentifier == candidate.bundleIdentifier,
            confirmed.launchDate == candidate.launchDate
        else { return false }
        return isEligible(candidate, currentBundleIdentifier: currentBundleIdentifier)
    }

    private nonisolated static func isEligible(
        _ candidate: DailyQuittableApplicationCandidate,
        currentBundleIdentifier: String?
    ) -> Bool {
        guard candidate.id > 1,
            candidate.isRegular,
            !candidate.isTerminated,
            !candidate.isCurrentProcess,
            let bundleIdentifier = candidate.bundleIdentifier,
            !bundleIdentifier.isEmpty,
            bundleIdentifier != "com.apple.finder",
            let currentBundleIdentifier,
            !currentBundleIdentifier.isEmpty,
            bundleIdentifier != currentBundleIdentifier,
            candidate.launchDate != nil,
            let bundleURL = candidate.bundleURL,
            bundleURL.isFileURL
        else { return false }
        let pathComponents = bundleURL.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return !(pathComponents.count > 1 && pathComponents[0] == "/" && pathComponents[1] == "System")
    }
}

@MainActor
package enum ApplicationQuitter {
    private struct Request {
        let application: NSRunningApplication
        let id: Int32
        let name: String
        let accepted: Bool
    }

    package static func quitApplications(
        _ confirmedApplications: [DailyQuittableApplication]
    ) async throws -> [DailyApplicationQuitResult] {
        let runningApplications = NSWorkspace.shared.runningApplications
        let runningApplicationsByID = Dictionary(grouping: runningApplications, by: \.processIdentifier)
        let confirmedApplicationsByID = Dictionary(grouping: confirmedApplications, by: \.id)
        let currentBundleIdentifier = Bundle.main.bundleIdentifier
        let liveCandidates = runningApplications.map {
            DailyQuittableApplications.candidate(for: $0)
        }
        let stillConfirmed = DailyQuittableApplications.matchingConfirmedApplications(
            confirmedApplications, liveCandidates: liveCandidates,
            currentBundleIdentifier: currentBundleIdentifier)
        guard !stillConfirmed.isEmpty else { return [] }

        var requests: [Request] = []
        requests.reserveCapacity(stillConfirmed.count)
        for confirmed in stillConfirmed {
            try Task.checkCancellation()
            guard confirmedApplicationsByID[confirmed.id]?.count == 1,
                let applications = runningApplicationsByID[confirmed.id],
                applications.count == 1,
                let application = applications.first
            else { continue }
            let latestCandidate = DailyQuittableApplications.candidate(for: application)
            guard DailyQuittableApplications.matches(
                confirmed, candidate: latestCandidate,
                currentBundleIdentifier: currentBundleIdentifier)
            else { continue }
            requests.append(Request(
                application: application,
                id: confirmed.id,
                name: confirmed.name,
                accepted: application.terminate()))
        }

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(8)
        while clock.now < deadline {
            try Task.checkCancellation()
            let hasPendingApplications = requests.contains {
                $0.accepted && !$0.application.isTerminated
            }
            guard hasPendingApplications else { break }
            try await clock.sleep(for: .milliseconds(250))
        }

        return requests.map { request in
            let outcome: DailyApplicationQuitResult.Outcome
            if !request.accepted {
                outcome = .refused
            } else if request.application.isTerminated {
                outcome = .quit
            } else {
                outcome = .stillRunning
            }
            return DailyApplicationQuitResult(id: request.id, name: request.name, outcome: outcome)
        }
    }
}
