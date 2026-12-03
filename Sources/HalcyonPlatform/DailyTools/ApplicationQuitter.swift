import AppKit
import Foundation

package struct DailyQuittableApplicationCandidate: Equatable, Sendable {
    package let id: Int32
    package let name: String
    package let bundleIdentifier: String?
    package let isRegular: Bool
    package let isTerminated: Bool
    package let isCurrentProcess: Bool

    package init(
        id: Int32,
        name: String,
        bundleIdentifier: String?,
        isRegular: Bool,
        isTerminated: Bool,
        isCurrentProcess: Bool
    ) {
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.isRegular = isRegular
        self.isTerminated = isTerminated
        self.isCurrentProcess = isCurrentProcess
    }
}

@MainActor
package enum DailyQuittableApplications {
    package static func current() -> [DailyQuittableApplication] {
        let candidates = NSWorkspace.shared.runningApplications.map { application in
            DailyQuittableApplicationCandidate(
                id: application.processIdentifier,
                name: application.localizedName ?? application.bundleIdentifier ?? String(application.processIdentifier),
                bundleIdentifier: application.bundleIdentifier,
                isRegular: application.activationPolicy == .regular,
                isTerminated: application.isTerminated,
                isCurrentProcess: application.processIdentifier == ProcessInfo.processInfo.processIdentifier)
        }
        return filteredCandidates(candidates)
    }

    package nonisolated static func filteredCandidates(
        _ candidates: [DailyQuittableApplicationCandidate]
    ) -> [DailyQuittableApplication] {
        candidates
            .filter {
                $0.isRegular
                    && !$0.isTerminated
                    && !$0.isCurrentProcess
                    && $0.bundleIdentifier != "com.apple.finder"
            }
            .map {
                DailyQuittableApplication(id: $0.id, name: $0.name, bundleIdentifier: $0.bundleIdentifier)
            }
            .sorted { lhs, rhs in
                let order = lhs.name.localizedStandardCompare(rhs.name)
                if order == .orderedSame { return lhs.id < rhs.id }
                return order == .orderedAscending
            }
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

    package static func quitApplications() async throws -> [DailyApplicationQuitResult] {
        let runningApplications = NSWorkspace.shared.runningApplications
        let candidates = runningApplications.map { application in
            DailyQuittableApplicationCandidate(
                id: application.processIdentifier,
                name: application.localizedName ?? application.bundleIdentifier ?? String(application.processIdentifier),
                bundleIdentifier: application.bundleIdentifier,
                isRegular: application.activationPolicy == .regular,
                isTerminated: application.isTerminated,
                isCurrentProcess: application.processIdentifier == ProcessInfo.processInfo.processIdentifier)
        }
        let selected = DailyQuittableApplications.filteredCandidates(candidates)
        guard !selected.isEmpty else { return [] }
        let applicationsByID = Dictionary(uniqueKeysWithValues: runningApplications.map {
            ($0.processIdentifier, $0)
        })

        var requests: [Request] = []
        requests.reserveCapacity(selected.count)
        for application in selected {
            try Task.checkCancellation()
            guard let runningApplication = applicationsByID[application.id] else { continue }
            requests.append(Request(
                application: runningApplication,
                id: application.id,
                name: application.name,
                accepted: runningApplication.terminate()))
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
