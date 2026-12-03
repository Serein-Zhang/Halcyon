import Foundation
import Testing
@testable import HalcyonPlatform

@Test func dailyQuittableApplicationsFilterAndSortCandidates() {
    let candidates = [
        DailyQuittableApplicationCandidate(
            id: 10, name: "Zulu", bundleIdentifier: "com.example.zulu",
            isRegular: true, isTerminated: false, isCurrentProcess: false),
        DailyQuittableApplicationCandidate(
            id: 11, name: "Finder", bundleIdentifier: "com.apple.finder",
            isRegular: true, isTerminated: false, isCurrentProcess: false),
        DailyQuittableApplicationCandidate(
            id: 12, name: "Background", bundleIdentifier: "com.example.background",
            isRegular: false, isTerminated: false, isCurrentProcess: false),
        DailyQuittableApplicationCandidate(
            id: 13, name: "Terminated", bundleIdentifier: "com.example.terminated",
            isRegular: true, isTerminated: true, isCurrentProcess: false),
        DailyQuittableApplicationCandidate(
            id: 14, name: "Halcyon", bundleIdentifier: "com.example.halcyon",
            isRegular: true, isTerminated: false, isCurrentProcess: true),
        DailyQuittableApplicationCandidate(
            id: 15, name: "Alpha", bundleIdentifier: "com.example.alpha",
            isRegular: true, isTerminated: false, isCurrentProcess: false),
        DailyQuittableApplicationCandidate(
            id: 16, name: "Beta", bundleIdentifier: nil,
            isRegular: true, isTerminated: false, isCurrentProcess: false),
    ]

    #expect(DailyQuittableApplications.filteredCandidates(candidates) == [
        DailyQuittableApplication(id: 15, name: "Alpha", bundleIdentifier: "com.example.alpha"),
        DailyQuittableApplication(id: 16, name: "Beta", bundleIdentifier: nil),
        DailyQuittableApplication(id: 10, name: "Zulu", bundleIdentifier: "com.example.zulu"),
    ])
}
