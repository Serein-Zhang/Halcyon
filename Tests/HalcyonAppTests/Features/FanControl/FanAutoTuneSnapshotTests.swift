import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore
@testable import HalcyonUI

@Suite(.serialized)
struct FanAutoTuneSnapshots {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil))
    @MainActor
    func renderAutoTuneStates() async throws {
        let directory = try fanMenuBarSnapshotDirectory()
        let language = try SnapshotLanguage.requested()
        try await language.rendering {
            let fixture = try await FanMenuBarFixture(.readyAuto)
            defer { withExtendedLifetime(fixture) {} }
            for appearance in FanMenuBarAppearance.allCases {
                try appearance.render(
                    fixture.hosted(FanAutoTuneCard(locked: false)).padding(24),
                    size: NSSize(width: 720, height: 360),
                    to: directory.appendingPathComponent("autotune-entry-\(appearance.rawValue).png"))
            }

            let hardware = snapshotHardware
            let calibration = completedCalibration
            let samples = historySamples(count: 720)
            let outcome = FanAutoTuner.propose(
                hardware: hardware, samples: samples, calibration: calibration,
                preference: .balanced)
            let proposal = try requireProposal(outcome)
            #expect(proposal.evidence.span >= FanAutoTuner.minimumSpan)
            #expect(proposal.evidence.sampleCount >= FanAutoTuner.minimumSamples)
            #expect(proposal.evidence.observedCurve.count >= 2)

            let comparison = FanAutoTuneComparison(
                title: String(localized: "过去实测转速"),
                points: proposal.evidence.observedCurve, isMeasured: true)
            let running = FanCalibrationProgress(
                stepIndex: 1, stepCount: 4, fraction: 0.6, elapsed: 105,
                timeLimit: 480, celsius: 66.8, maxCelsius: 90, overall: 0.35,
                isSettling: true)
            let insufficient = FanAutoTuner.propose(
                hardware: hardware, samples: historySamples(count: 6), calibration: nil,
                preference: .balanced)
            try expectInsufficientEvidence(insufficient)

            let states: [(String, FanAutoTuneContent)] = [
                (
                    "preview",
                    content(
                        hardware: hardware, outcome: .proposal(proposal), comparison: comparison,
                        calibration: .idle)
                ),
                (
                    "running",
                    content(
                        hardware: hardware, outcome: .proposal(proposal), comparison: comparison,
                        calibration: .running(running))
                ),
                (
                    "finished",
                    content(
                        hardware: hardware, outcome: .proposal(proposal), comparison: comparison,
                        calibration: .finished(calibration))
                ),
                (
                    "insufficient",
                    content(
                        hardware: hardware, outcome: insufficient, comparison: nil,
                        calibration: .idle)
                ),
            ]
            for appearance in FanMenuBarAppearance.allCases {
                for (state, view) in states {
                    try appearance.render(
                        view.padding(24), size: NSSize(width: 780, height: 2300),
                        to: directory.appendingPathComponent(
                            "autotune-\(state)-\(appearance.rawValue).png"))
                }
            }
        }
    }

    private var snapshotHardware: FanAutoTuneHardware {
        FanAutoTuneHardware(
            model: "MacBookPro18,3",
            fans: [
                FanAutoTuneFan(id: 0, range: 1_200...6_000),
                FanAutoTuneFan(id: 1, range: 1_300...6_200),
            ])
    }

    private var completedCalibration: FanCalibrationResult {
        FanCalibrationResult(
            measurements: [
                FanCalibrationMeasurement(fraction: 1, celsius: 56.4, readingCount: 15),
                FanCalibrationMeasurement(fraction: 0.6, celsius: 60.8, readingCount: 15),
                FanCalibrationMeasurement(fraction: 0.3, celsius: 63.5, readingCount: 15),
                FanCalibrationMeasurement(fraction: 0, celsius: 68.1, readingCount: 15),
            ], startedAt: Date(timeIntervalSince1970: 1_799_999_700), duration: 300)
    }

    private func historySamples(count: Int) -> [FanAutoTuneSample] {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return (0..<count).map { index in
            let temperature = 65 + 20 * sin(Double(index) * 2 * .pi / 180)
            let fanFraction = min(
                max(0.12 + 0.68 * (temperature - 45) / 40
                    + 0.02 * sin(Double(index) * 0.31), 0.1), 0.9)
            return FanAutoTuneSample(
                date: start.addingTimeInterval(Double(index) * 10), duration: 10,
                celsius: temperature, fanFraction: fanFraction,
                watts: 18 + (temperature - 45) * 1.5)
        }
    }

    @MainActor
    private func content(
        hardware: FanAutoTuneHardware?, outcome: FanAutoTuneOutcome?,
        comparison: FanAutoTuneComparison?, calibration: FanCalibrationStatus
    ) -> FanAutoTuneContent {
        FanAutoTuneContent(
            preference: .constant(.balanced), hardware: hardware, outcome: outcome,
            comparison: comparison, usedArchive: false, calibration: calibration,
            calibrationRefusal: nil, curves: [], unit: .celsius,
            actions: FanAutoTuneActions(
                startCalibration: {}, stopCalibration: {}, save: { _ in false }, close: {}, quit: {}))
    }

    private func requireProposal(_ outcome: FanAutoTuneOutcome) throws -> FanAutoTuneProposal {
        guard case let .proposal(proposal) = outcome else {
            throw FanAutoTuneSnapshotError.expectedProposal
        }
        return proposal
    }

    private func expectInsufficientEvidence(_ outcome: FanAutoTuneOutcome) throws {
        guard case let .insufficient(reasons, evidence) = outcome else {
            throw FanAutoTuneSnapshotError.expectedInsufficientEvidence
        }
        #expect(reasons.contains { if case .historyTooShort = $0 { true } else { false } })
        #expect(reasons.contains { if case .tooFewSamples = $0 { true } else { false } })
        #expect(evidence?.sampleCount == 6)
        #expect(evidence?.span == 60)
    }
}

private enum FanAutoTuneSnapshotError: Error {
    case expectedProposal
    case expectedInsufficientEvidence
}
