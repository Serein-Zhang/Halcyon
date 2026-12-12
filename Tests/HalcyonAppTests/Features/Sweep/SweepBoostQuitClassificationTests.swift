import Foundation
import Testing

@testable import HalcyonApp
import HalcyonPlatform

@Suite
struct SweepBoostQuitClassificationTests {
    @Test
    func processStateClassifiesMetadataAndApplicationVisibility() {
        let expected = ProcessIdentity(pid: 1101, startSeconds: 20, startMicroseconds: 30)
        let sameProcess = ProcessMetadata(
            identity: expected, name: "Example", ownerUID: 501, effectiveUID: 501)
        let replacedIdentity = ProcessIdentity(pid: 1101, startSeconds: 21, startMicroseconds: 30)
        let replacedProcess = ProcessMetadata(
            identity: replacedIdentity, name: "Replacement", ownerUID: 501, effectiveUID: 501)

        #expect(SweepBoostQuitter.state(
            expected: expected, metadata: sameProcess, systemListsApplication: false) == .sameProcess)
        #expect(SweepBoostQuitter.state(
            expected: expected, metadata: replacedProcess, systemListsApplication: true) == .replaced)
        #expect(SweepBoostQuitter.state(
            expected: expected, metadata: nil, systemListsApplication: true) == .unreadable)
        #expect(SweepBoostQuitter.state(
            expected: expected, metadata: nil, systemListsApplication: false) == .gone)
    }

    @Test
    func outcomeClassificationCoversAllRequestAndStatePairs() {
        let sameProcess = SweepBoostProcessState.sameProcess
        let gone = SweepBoostProcessState.gone
        let replaced = SweepBoostProcessState.replaced
        let unreadable = SweepBoostProcessState.unreadable

        #expect(SweepBoostQuitter.outcome(request: .notSent, state: sameProcess) == .notSent)
        #expect(SweepBoostQuitter.outcome(request: .notSent, state: gone) == .notSent)
        #expect(SweepBoostQuitter.outcome(request: .notSent, state: replaced) == .notSent)
        #expect(SweepBoostQuitter.outcome(request: .notSent, state: unreadable) == .notSent)

        #expect(SweepBoostQuitter.outcome(request: .delivered, state: sameProcess) == .stillRunning)
        #expect(SweepBoostQuitter.outcome(request: .delivered, state: gone) == .exited)
        #expect(SweepBoostQuitter.outcome(request: .delivered, state: replaced) == .exited)
        #expect(SweepBoostQuitter.outcome(request: .delivered, state: unreadable) == .unknown)

        #expect(SweepBoostQuitter.outcome(request: .refused, state: sameProcess) == .failed)
        #expect(SweepBoostQuitter.outcome(request: .refused, state: gone) == .exited)
        #expect(SweepBoostQuitter.outcome(request: .refused, state: replaced) == .exited)
        #expect(SweepBoostQuitter.outcome(request: .refused, state: unreadable) == .unknown)

        #expect(SweepBoostQuitter.outcome(request: .unconfirmed, state: sameProcess) == .unknown)
        #expect(SweepBoostQuitter.outcome(request: .unconfirmed, state: gone) == .exited)
        #expect(SweepBoostQuitter.outcome(request: .unconfirmed, state: replaced) == .exited)
        #expect(SweepBoostQuitter.outcome(request: .unconfirmed, state: unreadable) == .unknown)
    }

    @Test
    func requestsClassifyVerificationResultsAndDuplicatePIDs() {
        let unverified = app(pid: 1201, startSeconds: 1)
        let verifiedWithoutResult = app(pid: 1202, startSeconds: 2)
        let missingResult = app(pid: 1203, startSeconds: 3)
        let quit = app(pid: 1204, startSeconds: 4)
        let stillRunning = app(pid: 1205, startSeconds: 5)
        let refused = app(pid: 1206, startSeconds: 6)
        let duplicateFirst = app(pid: 1207, startSeconds: 7)
        let duplicateLater = app(pid: 1207, startSeconds: 8)

        let nilResults = SweepBoostQuitter.requests(
            for: [unverified, verifiedWithoutResult],
            verified: [verifiedWithoutResult.identity],
            results: nil)
        #expect(nilResults[unverified.identity] == .notSent)
        #expect(nilResults[verifiedWithoutResult.identity] == .unconfirmed)

        let results = [
            DailyApplicationQuitResult(id: quit.identity.pid, name: quit.name, outcome: .quit),
            DailyApplicationQuitResult(
                id: stillRunning.identity.pid, name: stillRunning.name, outcome: .stillRunning),
            DailyApplicationQuitResult(id: refused.identity.pid, name: refused.name, outcome: .refused),
            DailyApplicationQuitResult(
                id: duplicateFirst.identity.pid, name: duplicateFirst.name, outcome: .quit),
        ]
        let requests = SweepBoostQuitter.requests(
            for: [unverified, missingResult, quit, stillRunning, refused, duplicateFirst, duplicateLater],
            verified: [
                missingResult.identity, quit.identity, stillRunning.identity, refused.identity,
                duplicateFirst.identity, duplicateLater.identity,
            ],
            results: results)

        #expect(requests[unverified.identity] == .notSent)
        #expect(requests[missingResult.identity] == .notSent)
        #expect(requests[quit.identity] == .delivered)
        #expect(requests[stillRunning.identity] == .delivered)
        #expect(requests[refused.identity] == .refused)
        #expect(requests[duplicateFirst.identity] == .delivered)
        #expect(requests[duplicateLater.identity] == .notSent)
    }

    private func app(pid: Int32, startSeconds: UInt64) -> SweepBoostApp {
        let identity = ProcessIdentity(pid: pid, startSeconds: startSeconds, startMicroseconds: 0)
        let name = "App \(pid)"
        let sample = ProcessSample(
            pid: pid,
            identity: identity,
            name: name,
            ownerUID: 501,
            cpuPercent: nil,
            memoryBytes: nil,
            availability: .readable)
        let application = DailyQuittableApplication(
            id: pid,
            name: name,
            bundleIdentifier: "test.app.\(pid)",
            launchDate: Date(timeIntervalSince1970: TimeInterval(startSeconds)))
        return SweepBoostApp(identity: identity, sample: sample, application: application)
    }
}
