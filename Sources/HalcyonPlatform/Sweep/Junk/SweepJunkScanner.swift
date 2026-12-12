import Foundation

package struct SweepJunkScanner: Sendable {
    private struct IndexedRule: Sendable {
        let index: Int
        let rule: SweepJunkRule
    }

    private struct RootPlan: Sendable {
        let url: URL
        var rules: [IndexedRule]
    }

    private struct FoundItem: Sendable {
        let ruleIndex: Int
        let item: SweepJunkItem
        let candidate: SweepCandidate?
    }

    private struct RootResult: Sendable {
        let locations: [SweepJunkLocationReport]
        let items: [FoundItem]
    }

    private let rules: [SweepJunkRule]
    private let environment: SweepJunkEnvironment

    package init(rules: [SweepJunkRule] = SweepJunkCatalog.rules, environment: SweepJunkEnvironment) {
        self.rules = rules
        self.environment = environment
    }

    package func scan(progress: @escaping @Sendable (SweepJunkProgress) -> Void) async throws -> SweepJunkScanOutput {
        let clock = ContinuousClock()
        let startedAt = clock.now
        let roots = rootPlans()
        var rootResults: [RootResult] = []
        var winnersByURL: [URL: FoundItem] = [:]

        try await withThrowingTaskGroup(of: RootResult.self) { group in
            var nextRoot = 0
            let initialCount = min(4, roots.count)
            while nextRoot < initialCount {
                try Task.checkCancellation()
                let root = roots[nextRoot]
                group.addTask { try await self.scan(root) }
                nextRoot += 1
            }

            var completedLocations = 0
            while let result = try await group.next() {
                try Task.checkCancellation()
                rootResults.append(result)
                for found in result.items {
                    let url = found.item.url.standardizedFileURL
                    if let existing = winnersByURL[url], existing.ruleIndex <= found.ruleIndex {
                        continue
                    }
                    winnersByURL[url] = found
                }

                completedLocations += 1
                let foundBytes = nonOverlapping(winnersByURL).reduce(Int64(0)) { total, found in
                    guard found.item.availability == .ready, let allocated = found.item.usage?.allocated else {
                        return total
                    }
                    let sum = total.addingReportingOverflow(allocated)
                    return sum.overflow ? .max : sum.partialValue
                }
                progress(SweepJunkProgress(
                    completedLocations: completedLocations,
                    totalLocations: roots.count,
                    foundBytes: foundBytes))

                if nextRoot < roots.count {
                    try Task.checkCancellation()
                    let root = roots[nextRoot]
                    group.addTask { try await self.scan(root) }
                    nextRoot += 1
                }
            }
            try Task.checkCancellation()
        }

        let keptItems = nonOverlapping(winnersByURL)
        let sorted = keptItems.sorted(by: itemOrder)
        var candidates: [URL: SweepCandidate] = [:]
        for found in sorted where found.item.isSelectable {
            if let candidate = found.candidate {
                candidates[found.item.url] = candidate
            }
        }

        let locations = rootResults.flatMap(\.locations).sorted { lhs, rhs in
            let leftIndex = rootIndex(for: lhs.root, in: roots)
            let rightIndex = rootIndex(for: rhs.root, in: roots)
            return leftIndex == rightIndex ? locationOrder(lhs, rhs) : leftIndex < rightIndex
        }
        let report = SweepJunkReport(
            items: sorted.map(\.item), locations: locations,
            hasFullDiskAccess: environment.hasFullDiskAccess,
            finishedAt: environment.now,
            duration: clock.now - startedAt)
        return SweepJunkScanOutput(report: report, candidates: candidates)
    }

    private func rootPlans() -> [RootPlan] {
        var roots: [RootPlan] = []
        var indexByURL: [URL: Int] = [:]
        for (index, rule) in rules.enumerated() {
            let url = rule.root.url(home: environment.home).standardizedFileURL
            let indexed = IndexedRule(index: index, rule: rule)
            if let rootIndex = indexByURL[url] {
                roots[rootIndex].rules.append(indexed)
            } else {
                indexByURL[url] = roots.count
                roots.append(RootPlan(url: url, rules: [indexed]))
            }
        }
        return roots
    }

    private func scan(_ root: RootPlan) async throws -> RootResult {
        try Task.checkCancellation()
        let unavailableRules = root.rules.filter {
            $0.rule.requiresFullDiskAccess && !environment.hasFullDiskAccess
        }
        let availableRules = root.rules.filter {
            !($0.rule.requiresFullDiskAccess && !environment.hasFullDiskAccess)
        }
        var locations: [SweepJunkLocationReport] = []
        guard !availableRules.isEmpty else {
            locations.append(contentsOf: locationsNeedingFullDiskAccess(for: root.url, rules: unavailableRules))
            return RootResult(locations: locations, items: [])
        }

        if let unavailableState = unavailableState(for: root.url) {
            locations.append(contentsOf: locationsNeedingFullDiskAccess(for: root.url, rules: unavailableRules))
            locations.append(location(for: root.url, rules: availableRules, state: unavailableState))
            return RootResult(locations: locations, items: [])
        }

        var foundItems: [FoundItem] = []
        let wholeRootRules = availableRules.filter { $0.rule.match == .wholeRoot }
        if !wholeRootRules.isEmpty {
            let usage = environment.measure(root.url)
            if usage?.allocated != 0 {
                let modified = environment.modificationDate(root.url)
                for indexed in wholeRootRules {
                    try Task.checkCancellation()
                    let item = SweepJunkItem(
                        url: root.url,
                        name: root.url.lastPathComponent,
                        ruleID: indexed.rule.id,
                        category: indexed.rule.category,
                        group: indexed.rule.group,
                        risk: indexed.rule.risk,
                        disposition: indexed.rule.disposition,
                        usage: usage,
                        itemCount: 1,
                        modified: modified,
                        owner: nil,
                        detail: nil,
                        availability: .ready)
                    foundItems.append(FoundItem(ruleIndex: indexed.index, item: item, candidate: nil))
                }
            }
        }

        let folderRules = availableRules.filter { $0.rule.match != .wholeRoot }
        guard !folderRules.isEmpty else {
            locations.append(contentsOf: locationsNeedingFullDiskAccess(for: root.url, rules: unavailableRules))
            locations.append(location(for: root.url, rules: wholeRootRules, state: .scanned(unreadable: 0)))
            return RootResult(locations: locations, items: foundItems)
        }

        let inventory: SweepInventory
        do {
            inventory = try await environment.scanFolder(root.url)
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            locations.append(contentsOf: locationsNeedingFullDiskAccess(for: root.url, rules: unavailableRules))
            if !wholeRootRules.isEmpty {
                locations.append(location(for: root.url, rules: wholeRootRules, state: .scanned(unreadable: 0)))
            }
            locations.append(location(
                for: root.url, rules: folderRules,
                state: .failed(shortReason(for: error))))
            return RootResult(locations: locations, items: foundItems)
        }

        let sortedRules = folderRules.sorted { $0.index < $1.index }
        foundItems.append(contentsOf: try findItems(in: inventory, rootRules: sortedRules))
        if Task.isCancelled { throw CancellationError() }
        let unavailableLocations = locationsNeedingFullDiskAccess(
            for: root.url, rules: unavailableRules, inventory: inventory)
        locations.append(contentsOf: unavailableLocations)
        let specificallySkippedCount = inventory.coverage.unreadableExamples.filter { unreadable in
            let unreadablePath = unreadable.standardizedFileURL.path
            return unavailableLocations.contains { location in
                let skippedPath = location.root.standardizedFileURL.path
                let skippedPathPrefix = skippedPath.hasSuffix("/") ? skippedPath : skippedPath + "/"
                return unreadablePath == skippedPath || unreadablePath.hasPrefix(skippedPathPrefix)
            }
        }.count
        let unreadableCount = max(
            0, inventory.coverage.permissionDenied + inventory.coverage.otherUnreadable
                - specificallySkippedCount)
        locations.append(location(
            for: root.url,
            rules: availableRules,
            state: .scanned(unreadable: unreadableCount)))
        return RootResult(locations: locations, items: foundItems)
    }

    private func unavailableState(for root: URL) -> SweepJunkLocationReport.State? {
        let pathComponents = root.standardizedFileURL.pathComponents
        let homeComponents = environment.home.standardizedFileURL.pathComponents
        let firstPathComponent = min(
            pathComponents.starts(with: homeComponents) ? homeComponents.count : 1,
            pathComponents.count - 1)

        for index in firstPathComponent..<pathComponents.count {
            let path = index == 0
                ? "/"
                : "/" + pathComponents[1...index].joined(separator: "/")
            let prefix = URL(fileURLWithPath: path, isDirectory: true)
            switch environment.entryKind(prefix) {
            case .some(.directory):
                continue
            case .some(.symbolicLink):
                return .symbolicLink
            case .none, .some(.file), .some(.other):
                return .absent
            }
        }
        return nil
    }

    private func findItems(in inventory: SweepInventory, rootRules: [IndexedRule]) throws -> [FoundItem] {
        var found: [URL: FoundItem] = [:]
        var stack = inventory.root.children.reversed().map { ($0, 1) }
        while let (node, depth) = stack.popLast() {
            try Task.checkCancellation()
            if node.kind == .symbolicLink || node.kind == .aggregate || node.kind == .unavailable {
                continue
            }
            let isLargeOldTraversal = node.kind != .package
            if let url = node.url, isLargeOldTraversal {
                var cachedModificationDate: Date?
                var didReadModificationDate = false
                func modificationDate() -> Date? {
                    guard !didReadModificationDate else { return cachedModificationDate }
                    didReadModificationDate = true
                    cachedModificationDate = environment.modificationDate(url)
                    return cachedModificationDate
                }

                for indexed in rootRules {
                    let rule = indexed.rule
                    guard rule.match != .wholeRoot else { continue }
                    let isLargeOldRule = rule.match == .largeOldFiles
                    guard (isLargeOldRule || depth == 1) else { continue }
                    if !isLargeOldRule && (node.kind == .aggregate || node.kind == .symbolicLink || node.kind == .unavailable) {
                        continue
                    }
                    guard !isExcluded(node.name, by: rule.excluding) else { continue }
                    let detail = matchDetail(for: node, url: url, match: rule.match)
                    guard let detail else { continue }
                    if let minimumAllocatedBytes = rule.minimumAllocatedBytes {
                        guard let allocated = node.usage?.allocated,
                              allocated >= minimumAllocatedBytes else {
                            continue
                        }
                    }
                    if node.usage?.allocated == 0 { continue }
                    if let minimumAge = rule.minimumAge {
                        guard let modified = modificationDate(),
                              modified < environment.now.addingTimeInterval(-minimumAge) else {
                            continue
                        }
                    }

                    let candidate = inventory.candidates[url]
                    let disposition: SweepJunkDisposition
                    if isLargeOldRule {
                        disposition = candidate == nil ? .revealOnly : .trash
                    } else {
                        disposition = rule.disposition
                    }
                    let availability = availability(
                        for: rule, node: node, url: url, disposition: disposition, candidate: candidate)
                    let item = SweepJunkItem(
                        url: url,
                        name: node.name,
                        ruleID: rule.id,
                        category: rule.category,
                        group: rule.group,
                        risk: rule.risk,
                        disposition: disposition,
                        usage: node.usage,
                        itemCount: node.itemCount,
                        modified: modificationDate(),
                        owner: node.owner,
                        detail: detail,
                        availability: availability)
                    let indexedItem = FoundItem(
                        ruleIndex: indexed.index,
                        item: item,
                        candidate: item.isSelectable ? candidate : nil)
                    let key = url.standardizedFileURL
                    if let existing = found[key], existing.ruleIndex <= indexed.index { continue }
                    found[key] = indexedItem
                    break
                }
            }

            guard node.kind != .package else { continue }
            for child in node.children.reversed() {
                stack.append((child, depth + 1))
            }
        }
        return Array(found.values)
    }

    private func matchDetail(for node: SweepNode, url: URL, match: SweepJunkMatch) -> String? {
        switch match {
        case .children:
            return ""
        case .named(let names):
            return names.contains(where: { namesEqual(node.name, $0) }) ? "" : nil
        case .prefixed(let prefixes):
            let name = normalizedName(node.name)
            return prefixes.contains(where: { name.hasPrefix(normalizedName($0)) }) ? "" : nil
        case .pathExtensions(let extensions):
            guard node.kind == .file else { return nil }
            let pathExtension = normalizedName(url.pathExtension)
            return extensions.contains(where: { pathExtension == normalizedName($0) }) ? "" : nil
        case .leftoverBundleIdentifiers:
            return environment.leftoverBundleIdentifier(node.name)
        case .unavailableSimulatorDevices:
            guard node.kind == .folder else { return nil }
            return environment.unavailableSimulatorDevice(url)
        case .largeOldFiles:
            guard node.kind == .file else { return nil }
            return ""
        case .wholeRoot:
            return nil
        }
    }

    private func availability(
        for rule: SweepJunkRule,
        node: SweepNode,
        url: URL,
        disposition: SweepJunkDisposition,
        candidate: SweepCandidate?
    ) -> SweepJunkItem.Availability {
        for bundleIdentifier in rule.ownerBundleIdentifiers {
            if let applicationName = environment.runningApplications[bundleIdentifier.lowercased()] {
                return .applicationRunning(name: applicationName)
            }
        }
        if let reason = node.protectionReason {
            switch reason {
            case .runningApplication:
                return .applicationRunning(name: node.owner?.name ?? node.name)
            }
        }
        switch node.safety {
        case .protectedReadOnly:
            return .protected
        case .safe, .resetsApplicationState:
            break
        }
        guard node.isComplete else { return .incomplete }
        if disposition == .trash && candidate == nil { return .protected }
        return .ready
    }

    private func location(
        for root: URL, rules: [IndexedRule], state: SweepJunkLocationReport.State
    ) -> SweepJunkLocationReport {
        SweepJunkLocationReport(
            root: root,
            categories: categories(for: rules),
            state: state)
    }

    private func locationsNeedingFullDiskAccess(
        for root: URL,
        rules: [IndexedRule],
        inventory: SweepInventory? = nil
    ) -> [SweepJunkLocationReport] {
        rules.flatMap { indexed in
            guard case .named(let names) = indexed.rule.match, let inventory else {
                return [location(for: root, rules: [indexed], state: .needsFullDiskAccess)]
            }
            return names.compactMap { name in
                guard inventory.root.children.contains(where: { namesEqual($0.name, name) }) else {
                    return nil
                }
                return location(
                    for: root.appendingPathComponent(name, isDirectory: true).standardizedFileURL,
                    rules: [indexed],
                    state: .needsFullDiskAccess)
            }
        }
    }

    private func categories(for rules: [IndexedRule]) -> [SweepJunkCategory] {
        let categories = Set(rules.map(\.rule.category))
        return SweepJunkCategory.allCases.filter(categories.contains)
    }

    private func rootIndex(for url: URL, in roots: [RootPlan]) -> Int {
        roots.firstIndex { $0.url == url } ?? .max
    }

    private func locationOrder(_ lhs: SweepJunkLocationReport, _ rhs: SweepJunkLocationReport) -> Bool {
        let leftRank = stateRank(lhs.state)
        let rightRank = stateRank(rhs.state)
        if leftRank != rightRank { return leftRank < rightRank }
        return lhs.categories.map(\.rawValue).joined(separator: ",")
            < rhs.categories.map(\.rawValue).joined(separator: ",")
    }

    private func stateRank(_ state: SweepJunkLocationReport.State) -> Int {
        switch state {
        case .needsFullDiskAccess: return 0
        case .scanned: return 1
        case .absent: return 2
        case .symbolicLink: return 3
        case .failed: return 4
        }
    }

    private func itemOrder(_ lhs: FoundItem, _ rhs: FoundItem) -> Bool {
        let categories = SweepJunkCategory.allCases
        let leftCategory = categories.firstIndex(of: lhs.item.category) ?? .max
        let rightCategory = categories.firstIndex(of: rhs.item.category) ?? .max
        if leftCategory != rightCategory { return leftCategory < rightCategory }
        if lhs.ruleIndex != rhs.ruleIndex { return lhs.ruleIndex < rhs.ruleIndex }
        switch (lhs.item.usage?.allocated, rhs.item.usage?.allocated) {
        case let (left?, right?) where left != right: return left > right
        case (_?, nil): return true
        case (nil, _?): return false
        default: break
        }
        return lhs.item.url.path < rhs.item.url.path
    }

    private func isExcluded(_ name: String, by exclusions: [String]) -> Bool {
        let normalized = normalizedName(name)
        return exclusions.contains { exclusion in
            let normalizedExclusion = normalizedName(exclusion)
            if normalizedExclusion.hasSuffix("*") {
                return normalized.hasPrefix(String(normalizedExclusion.dropLast()))
            }
            return normalized == normalizedExclusion
        }
    }

    private func namesEqual(_ lhs: String, _ rhs: String) -> Bool {
        normalizedName(lhs) == normalizedName(rhs)
    }

    private func normalizedName(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private func hasContainingAncestor(of path: String, among paths: Set<String>) -> Bool {
        guard path != "/" else { return false }
        guard let separator = path.lastIndex(of: "/") else { return false }
        var ancestorEnd = separator
        while true {
            let ancestor = ancestorEnd == path.startIndex ? "/" : String(path[..<ancestorEnd])
            if paths.contains(ancestor) { return true }
            if ancestor == "/" { break }
            guard let parentSeparator = ancestor.lastIndex(of: "/") else { break }
            ancestorEnd = parentSeparator
        }
        return false
    }

    private func nonOverlapping(_ itemsByURL: [URL: FoundItem]) -> [FoundItem] {
        let paths = Set(itemsByURL.keys.lazy.map { $0.standardizedFileURL.path })
        return itemsByURL.values.filter {
            !hasContainingAncestor(of: $0.item.url.standardizedFileURL.path, among: paths)
        }
    }

    private func shortReason(for error: any Error) -> String {
        let message = String(describing: error).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return "未知错误" }
        return String(message.prefix(160))
    }
}
