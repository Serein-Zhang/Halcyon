import HalcyonTestSupport
import AppKit
import Darwin
import HalcyonPlatform
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Suite
struct SamplingRefreshProbeTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_REFRESH_PROBE"] == "1"))
    @MainActor
    func countsOffscreenBodiesAndMainThreadCPU() throws {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.sampling-refresh")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults
        let model = AppModel(settings: AppSettings(defaults: defaults))
        let state = PanelState(defaults: defaults)
        let counts = RefreshCounts()
        _ = NSApplication.shared
        let hosting = NSHostingView(rootView: VStack {
            RefreshPane(kind: .shell, counts: counts)
            RefreshPane(kind: .word, counts: counts)
            RefreshPane(kind: .history, counts: counts)
            RefreshPane(kind: .snapshot, counts: counts)
        }.environmentObject(model).environmentObject(state))
        hosting.frame = NSRect(x: 0, y: 0, width: 400, height: 150)

        func layout() {
            // Drain already-ready invalidations before forcing the offscreen host to lay out.
            _ = RunLoop.main.run(mode: .default, before: .now)
            hosting.layoutSubtreeIfNeeded()
            _ = hosting.fittingSize
        }
        func sample(_ tick: Int, pressure: ThermalPressure = .nominal) {
            let snapshot = HardwareSnapshot(
                model: "Mac", pressure: pressure,
                temperature: .init(label: "PMU", celsius: 40 + Double(tick % 10)),
                fans: .notSampled,
                sampledAt: Date(timeIntervalSinceReferenceDate: Double(tick * 2)))
            state.snapshot = snapshot
            model.record(snapshot)
            layout()
        }

        for tick in 0..<16 { sample(tick) }
        let ticksPerGroup = 48
        for group in 0..<5 {
            counts.reset()
            let lower = 16 + group * ticksPerGroup
            let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            for tick in lower..<(lower + ticksPerGroup) { sample(tick) }
            let cpu = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
                / Double(ticksPerGroup) / 1_000
            print("refresh-probe[\(group)] n=\(ticksPerGroup) shell=\(counts[.shell]) word=\(counts[.word]) history=\(counts[.history]) snapshot=\(counts[.snapshot]) mainCPUus=\(cpu)")
            if #available(macOS 14, *) {
                #expect(counts[.shell] == 0)
                #expect(counts[.word] == 0)
            }
            #expect(counts[.history] == ticksPerGroup)
            #expect(counts[.snapshot] == ticksPerGroup)
        }
        counts.reset()
        sample(16 + 5 * ticksPerGroup, pressure: .fair)
        #expect(counts[.word] == 1)
    }
}

private enum RefreshKind: Int {
    case shell, word, history, snapshot
}

@MainActor
private final class RefreshCounts {
    private var values = [0, 0, 0, 0]
    subscript(_ kind: RefreshKind) -> Int { values[kind.rawValue] }
    func bump(_ kind: RefreshKind) { values[kind.rawValue] += 1 }
    func reset() { values = [0, 0, 0, 0] }
}

private struct RefreshPane: View {
    let kind: RefreshKind
    let counts: RefreshCounts
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState

    var body: some View {
        let _ = counts.bump(kind)
        switch kind {
        case .shell:
            Text(verbatim: model.selection.rawValue + state.status.title(presets: []))
        case .word:
            Text(verbatim: model.statusAssessment?.reason ?? "")
        case .history:
            Text(verbatim: model.history.latest?.temperature.map { String($0) } ?? "")
        case .snapshot:
            Text(verbatim: state.snapshot?.temperature.map { String($0.celsius) } ?? "")
        }
    }
}
