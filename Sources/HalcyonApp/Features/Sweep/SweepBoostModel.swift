import Combine
import Foundation
import HalcyonPlatform

@MainActor
final class SweepBoostModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case measuring
        case ready
        case unavailable
    }

    typealias Measure = @MainActor (SweepBoostSort) async -> SweepBoostSnapshot?
    typealias Quit = @MainActor ([SweepBoostApp]) async -> [SweepBoostQuitReport]

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var snapshot: SweepBoostSnapshot?
    @Published var sort: SweepBoostSort = .cpu {
        didSet {
            guard let snapshot else { return }
            self.snapshot = SweepBoostSnapshot(
                apps: SweepBoostCatalog.sorted(snapshot.apps, by: sort),
                excludedApplicationCount: snapshot.excludedApplicationCount,
                measuredAt: snapshot.measuredAt)
        }
    }
    @Published private(set) var selection: Set<ProcessIdentity> = []
    @Published private(set) var isQuitting = false
    @Published private(set) var reports: [SweepBoostQuitReport]?

    private let measure: Measure
    private let quit: Quit
    private var measurementTask: Task<Void, Never>?
    private var measurementGeneration: UInt64 = 0
    private var isPageActive = false

    init(
        measure: @escaping Measure = { await SweepBoostMeasurement.measure(sort: $0) },
        quit: @escaping Quit = { await SweepBoostQuitter.quit($0) }
    ) {
        self.measure = measure
        self.quit = quit
    }

    var apps: [SweepBoostApp] { snapshot?.apps ?? [] }

    var selectedApps: [SweepBoostApp] {
        apps.filter { selection.contains($0.identity) }
    }

    var canQuitSelection: Bool {
        !isQuitting && phase != .measuring && !selectedApps.isEmpty
    }

    func isSelected(_ app: SweepBoostApp) -> Bool {
        selection.contains(app.identity)
    }

    func setSelected(_ selected: Bool, for app: SweepBoostApp) {
        guard !isQuitting else { return }
        if selected {
            guard apps.contains(where: { $0.identity == app.identity }) else { return }
            selection.insert(app.identity)
        } else {
            selection.remove(app.identity)
        }
    }

    func clearSelection() {
        selection.removeAll()
    }

    @discardableResult
    func refresh() -> Task<Void, Never>? {
        isPageActive = true
        guard !isQuitting else { return nil }

        measurementTask?.cancel()
        measurementGeneration &+= 1
        let generation = measurementGeneration
        let requestedSort = sort
        let measure = self.measure
        phase = .measuring

        let task = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await measure(requestedSort)
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.restoreAfterCancelledMeasurement(generation: generation)
                }
            }
            guard let self, self.measurementGeneration == generation else { return }
            guard !Task.isCancelled else {
                self.restoreAfterCancelledMeasurement(generation: generation)
                return
            }

            self.measurementTask = nil
            guard let result else {
                self.snapshot = nil
                self.phase = .unavailable
                self.selection.removeAll()
                return
            }

            let orderedApps = requestedSort == self.sort
                ? result.apps
                : SweepBoostCatalog.sorted(result.apps, by: self.sort)
            self.snapshot = SweepBoostSnapshot(
                apps: orderedApps,
                excludedApplicationCount: result.excludedApplicationCount,
                measuredAt: result.measuredAt)
            let currentIdentities = Set(orderedApps.map(\.identity))
            self.selection.formIntersection(currentIdentities)
            self.phase = .ready
        }
        measurementTask = task
        return task
    }

    func refreshIfStale(maximumAge: TimeInterval = 30, now: Date = Date()) {
        isPageActive = true
        guard phase != .measuring else { return }
        if let snapshot,
            snapshot.measuredAt >= now.addingTimeInterval(-maximumAge)
        {
            return
        }
        refresh()
    }

    func stopMeasuring() {
        isPageActive = false
        cancelMeasurement()
        if phase == .measuring {
            phase = snapshot == nil ? .idle : .ready
        }
    }

    func quitSelected(confirmed: Set<ProcessIdentity>) async {
        guard canQuitSelection else { return }
        let selectedApps = selectedApps.filter { confirmed.contains($0.identity) }
        guard !selectedApps.isEmpty else { return }

        isQuitting = true
        cancelMeasurement()
        reports = await quit(selectedApps)
        selection.removeAll()
        isQuitting = false
        if isPageActive { refresh() }
    }

    private func cancelMeasurement() {
        measurementGeneration &+= 1
        measurementTask?.cancel()
        measurementTask = nil
    }

    private func restoreAfterCancelledMeasurement(generation: UInt64) {
        guard measurementGeneration == generation else { return }
        measurementTask = nil
        if phase == .measuring {
            phase = snapshot == nil ? .idle : .ready
        }
    }

    func dismissReports() {
        reports = nil
    }

    deinit {
        measurementTask?.cancel()
    }
}
