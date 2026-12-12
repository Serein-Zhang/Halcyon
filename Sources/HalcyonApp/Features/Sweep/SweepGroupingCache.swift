import Combine
import Foundation
import HalcyonCore

@MainActor
final class SweepGroupingCache: ObservableObject {
    struct Key: Hashable, Sendable {
        let scanID: UUID
        let revision: Int
        let mode: SweepGroupingMode
    }
    struct MapLayoutKey: Hashable, Sendable {
        let groupingKey: Key
        let width: Double
        let height: Double

        init(groupingKey: Key, size: CGSize) {
            self.groupingKey = groupingKey
            width = Double(size.width)
            height = Double(size.height)
        }

        var size: CGSize {
            CGSize(width: width, height: height)
        }
    }

    private struct TreeKey: Equatable {
        let scanID: UUID
        let revision: Int
    }

    @Published private(set) var currentKey: Key?
    @Published private(set) var currentResult: SweepGroupingResult?
    @Published private(set) var isComputing = false

    private var results: [Key: SweepGroupingResult] = [:]
    private var latestTreeKey: TreeKey?
    private var desiredKey: Key?
    private var activeKey: Key?
    private var activeToken: UUID?
    private var worker: Task<SweepGroupingResult?, Never>?
    private var completion: Task<Void, Never>?
    @Published private(set) var currentMapLayoutKey: MapLayoutKey?
    @Published private(set) var currentMapLayout: [CGRect]?
    @Published private(set) var isComputingMapLayout = false

    private var mapLayouts: [MapLayoutKey: [CGRect]] = [:]
    private var activeMapLayoutKey: MapLayoutKey?
    private var activeMapLayoutToken: UUID?
    private var mapLayoutWorker: Task<[CGRect]?, Never>?
    private var mapLayoutCompletion: Task<Void, Never>?

    func result(for key: Key) -> SweepGroupingResult? {
        results[key]
    }

    @discardableResult
    func request(
        root: SweepNode, scanID: UUID, revision: Int, mode: SweepGroupingMode
    ) -> Task<Void, Never>? {
        let key = Key(scanID: scanID, revision: revision, mode: mode)
        guard select(key) else { return nil }
        retainOnlyCurrentTree(scanID: scanID, revision: revision)
        if let result = results[key] {
            cancelActive()
            show(result, for: key)
            return nil
        }
        if activeKey == key, let completion { return completion }

        cancelActive()
        currentKey = key
        currentResult = nil
        isComputing = true
        return start(root: root, key: key)
    }

    /// Await before constructing a synchronous `ImageRenderer`; the result is installed in this cache.
    func prewarm(
        root: SweepNode, scanID: UUID, revision: Int, mode: SweepGroupingMode
    ) async throws -> SweepGroupingResult {
        let key = Key(scanID: scanID, revision: revision, mode: mode)
        guard select(key) else { throw CancellationError() }
        retainOnlyCurrentTree(scanID: scanID, revision: revision)
        if let result = results[key] {
            cancelActive()
            show(result, for: key)
            return result
        }

        let work: Task<SweepGroupingResult?, Never>
        let token: UUID
        if activeKey == key, let worker, let activeToken {
            work = worker
            token = activeToken
        } else {
            cancelActive()
            currentKey = key
            currentResult = nil
            isComputing = true
            _ = start(root: root, key: key)
            guard let worker, let activeToken else { throw CancellationError() }
            work = worker
            token = activeToken
        }

        let result = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        try Task.checkCancellation()
        if let cached = results[key], activeToken != token {
            guard isCurrent(key) else { throw CancellationError() }
            return cached
        }
        guard isCurrent(key), activeKey == key, activeToken == token, let result else {
            throw CancellationError()
        }
        finish(result, for: key, token: token)
        return result
    }
    func mapLayout(for key: Key, size: CGSize) -> [CGRect]? {
        guard size.width > 0, size.height > 0 else { return nil }
        return mapLayouts[MapLayoutKey(groupingKey: key, size: size)]
    }

    @discardableResult
    func requestMapLayout(
        weights: [Double], for key: Key, size: CGSize
    ) -> Task<Void, Never>? {
        guard size.width > 0, size.height > 0 else { return nil }
        let layoutKey = MapLayoutKey(groupingKey: key, size: size)
        if let layout = mapLayouts[layoutKey] {
            cancelMapLayout()
            showMapLayout(layout, for: layoutKey)
            return nil
        }
        if activeMapLayoutKey == layoutKey, let mapLayoutCompletion {
            return mapLayoutCompletion
        }
        cancelMapLayout()
        currentMapLayoutKey = layoutKey
        currentMapLayout = nil
        isComputingMapLayout = true
        return startMapLayout(weights: weights, key: layoutKey)
    }

    private func startMapLayout(weights: [Double], key: MapLayoutKey) -> Task<Void, Never> {
        let token = UUID()
        let size = key.size
        let worker = Task<[CGRect]?, Never>.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return nil }
            let layout = SweepTreemapLayout.squarify(weights, in: CGRect(origin: .zero, size: size))
            return Task.isCancelled ? nil : layout
        }
        mapLayoutWorker = worker
        activeMapLayoutKey = key
        activeMapLayoutToken = token
        let completion = Task { [weak self] in
            let layout = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self,
                  self.activeMapLayoutKey == key,
                  self.activeMapLayoutToken == token
            else { return }
            if let layout, !Task.isCancelled {
                self.finishMapLayout(layout, for: key, token: token)
            } else {
                self.mapLayoutWorker = nil
                self.mapLayoutCompletion = nil
                self.activeMapLayoutKey = nil
                self.activeMapLayoutToken = nil
                self.isComputingMapLayout = false
            }
        }
        mapLayoutCompletion = completion
        return completion
    }

    private func finishMapLayout(_ layout: [CGRect], for key: MapLayoutKey, token: UUID) {
        guard activeMapLayoutKey == key, activeMapLayoutToken == token else { return }
        mapLayouts[key] = layout
        showMapLayout(layout, for: key)
        mapLayoutWorker = nil
        mapLayoutCompletion?.cancel()
        mapLayoutCompletion = nil
        activeMapLayoutKey = nil
        activeMapLayoutToken = nil
        isComputingMapLayout = false
    }

    private func showMapLayout(_ layout: [CGRect], for key: MapLayoutKey) {
        guard currentMapLayoutKey != key || isComputingMapLayout else { return }
        currentMapLayoutKey = key
        currentMapLayout = layout
        isComputingMapLayout = false
    }

    private func cancelMapLayout() {
        mapLayoutWorker?.cancel()
        mapLayoutCompletion?.cancel()
        mapLayoutWorker = nil
        mapLayoutCompletion = nil
        activeMapLayoutKey = nil
        activeMapLayoutToken = nil
    }



    func invalidate() {
        cancelActive()
        cancelMapLayout()
        results.removeAll(keepingCapacity: false)
        mapLayouts.removeAll(keepingCapacity: false)
        desiredKey = nil
        currentKey = nil
        currentResult = nil
        currentMapLayoutKey = nil
        currentMapLayout = nil
        isComputing = false
        isComputingMapLayout = false
    }

    private func start(root: SweepNode, key: Key) -> Task<Void, Never> {
        let token = UUID()
        let worker = Task.detached(priority: .userInitiated) {
            SweepGrouping.compute(root: root, mode: key.mode, isCancelled: { Task.isCancelled })
        }
        self.worker = worker
        activeKey = key
        activeToken = token
        let completion = Task { [weak self] in
            let result = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard let self, self.activeKey == key, self.activeToken == token else { return }
            if let result, !Task.isCancelled {
                self.finish(result, for: key, token: token)
            } else {
                self.worker = nil
                self.completion = nil
                self.activeKey = nil
                self.activeToken = nil
                self.isComputing = false
            }
        }
        self.completion = completion
        return completion
    }

    private func finish(_ result: SweepGroupingResult, for key: Key, token: UUID) {
        guard isCurrent(key), activeKey == key, activeToken == token else { return }
        results[key] = result
        currentKey = key
        currentResult = result
        worker = nil
        completion?.cancel()
        completion = nil
        activeKey = nil
        activeToken = nil
        isComputing = false
    }

    private func show(_ result: SweepGroupingResult, for key: Key) {
        guard currentKey != key || isComputing else { return }
        currentKey = key
        currentResult = result
        isComputing = false
    }

    private func retainOnlyCurrentTree(scanID: UUID, revision: Int) {
        let hasOldGroups = results.keys.contains { $0.scanID != scanID || $0.revision != revision }
        let hasOldLayouts = mapLayouts.keys.contains {
            $0.groupingKey.scanID != scanID || $0.groupingKey.revision != revision
        }
        let hasOldActiveLayout = activeMapLayoutKey.map {
            $0.groupingKey.scanID != scanID || $0.groupingKey.revision != revision
        } ?? false
        let hasOldCurrentLayout = currentMapLayoutKey.map {
            $0.groupingKey.scanID != scanID || $0.groupingKey.revision != revision
        } ?? false
        guard hasOldGroups || hasOldLayouts || hasOldActiveLayout || hasOldCurrentLayout else { return }
        cancelMapLayout()
        results.removeAll(keepingCapacity: true)
        mapLayouts.removeAll(keepingCapacity: true)
        currentMapLayoutKey = nil
        currentMapLayout = nil
        isComputingMapLayout = false
    }

    private func select(_ key: Key) -> Bool {
        let treeKey = TreeKey(scanID: key.scanID, revision: key.revision)
        if let latestTreeKey {
            guard key.revision >= latestTreeKey.revision else { return false }
            guard key.revision != latestTreeKey.revision || key.scanID == latestTreeKey.scanID else {
                return false
            }
        }
        latestTreeKey = treeKey
        desiredKey = key
        return true
    }

    private func isCurrent(_ key: Key) -> Bool {
        desiredKey == key
            && latestTreeKey == TreeKey(scanID: key.scanID, revision: key.revision)
    }

    private func cancelActive() {
        worker?.cancel()
        completion?.cancel()
        worker = nil
        completion = nil
        activeKey = nil
        activeToken = nil
    }
}