import Foundation
import Testing
@testable import HalcyonPlatform

@Test func dailyQuittableApplicationsFilterAndSortCandidates() {
    let candidates = [
        candidate(id: 10, name: "Zulu", bundleIdentifier: "com.example.zulu"),
        candidate(id: 11, name: "Finder", bundleIdentifier: "com.apple.finder"),
        candidate(id: 12, name: "Background", bundleIdentifier: "com.example.background", isRegular: false),
        candidate(id: 13, name: "Terminated", bundleIdentifier: "com.example.terminated", isTerminated: true),
        candidate(id: 14, name: "Current", bundleIdentifier: currentBundleIdentifier, isCurrentProcess: true),
        candidate(id: 15, name: "Alpha", bundleIdentifier: "com.example.alpha"),
        candidate(id: 16, name: "No Bundle ID", bundleIdentifier: nil),
        candidate(id: 17, name: "System", bundleIdentifier: "com.example.system",
            bundleURL: URL(fileURLWithPath: "/System/Applications/System.app", isDirectory: true)),
        candidate(id: 18, name: "Second Halcyon", bundleIdentifier: currentBundleIdentifier),
        candidate(id: 19, name: "No Launch Date", bundleIdentifier: "com.example.no-date", launchDate: nil),
        candidate(id: 1, name: "System Process", bundleIdentifier: "com.example.system-process"),
        candidate(id: 20, name: "Unknown Bundle URL", bundleIdentifier: "com.example.unknown-url", bundleURL: nil),
        candidate(id: 21, name: "Applications System", bundleIdentifier: "com.example.applications-system",
            bundleURL: URL(fileURLWithPath: "/Applications/System/Utility.app", isDirectory: true)),
        candidate(id: 22, name: "Duplicate One", bundleIdentifier: "com.example.duplicate"),
        candidate(id: 22, name: "Duplicate Two", bundleIdentifier: "com.example.duplicate"),
    ]

    #expect(DailyQuittableApplications.filteredCandidates(
        candidates, currentBundleIdentifier: currentBundleIdentifier) == [
            DailyQuittableApplication(
                id: 15, name: "Alpha", bundleIdentifier: "com.example.alpha", launchDate: launchDate),
            DailyQuittableApplication(
                id: 21, name: "Applications System", bundleIdentifier: "com.example.applications-system",
                launchDate: launchDate),
            DailyQuittableApplication(
                id: 10, name: "Zulu", bundleIdentifier: "com.example.zulu", launchDate: launchDate),
        ])
}

@Test func confirmationOnlyMatchesTheSameStillEligibleApplicationInstance() {
    let confirmed = [
        application(id: 31, bundleIdentifier: "com.example.editor"),
        application(id: 32, bundleIdentifier: "com.example.reused"),
        application(id: 33, bundleIdentifier: "com.example.duplicate"),
        application(id: 33, bundleIdentifier: "com.example.duplicate"),
        application(id: 34, bundleIdentifier: "com.example.before"),
        application(id: 99, bundleIdentifier: "com.example.missing"),
    ]
    let liveCandidates = [
        candidate(id: 31, name: "Editor", bundleIdentifier: "com.example.editor"),
        candidate(id: 32, name: "Reused PID", bundleIdentifier: "com.example.reused",
            launchDate: launchDate.addingTimeInterval(1)),
        candidate(id: 33, name: "Duplicate One", bundleIdentifier: "com.example.duplicate"),
        candidate(id: 33, name: "Duplicate Two", bundleIdentifier: "com.example.duplicate"),
        candidate(id: 34, name: "Reused PID, Different Bundle", bundleIdentifier: "com.example.after"),
        candidate(id: 40, name: "Arrived After Confirmation", bundleIdentifier: "com.example.new"),
    ]

    #expect(DailyQuittableApplications.matchingConfirmedApplications(
        confirmed, liveCandidates: liveCandidates,
        currentBundleIdentifier: currentBundleIdentifier) == [confirmed[0]])
}

private let currentBundleIdentifier = "com.example.halcyon"
private let launchDate = Date(timeIntervalSince1970: 1_800_000_000)

private func candidate(
    id: Int32,
    name: String,
    bundleIdentifier: String?,
    launchDate: Date? = launchDate,
    bundleURL: URL? = URL(fileURLWithPath: "/Applications/Test.app", isDirectory: true),
    isRegular: Bool = true,
    isTerminated: Bool = false,
    isCurrentProcess: Bool = false
) -> DailyQuittableApplicationCandidate {
    DailyQuittableApplicationCandidate(
        id: id, name: name, bundleIdentifier: bundleIdentifier, launchDate: launchDate,
        bundleURL: bundleURL, isRegular: isRegular, isTerminated: isTerminated,
        isCurrentProcess: isCurrentProcess)
}

private func application(id: Int32, bundleIdentifier: String) -> DailyQuittableApplication {
    DailyQuittableApplication(
        id: id, name: "App \(id)", bundleIdentifier: bundleIdentifier, launchDate: launchDate)
}
