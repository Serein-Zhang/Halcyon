import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepSmartCleanPlanTests {
    @Test func defaultsToSelectingOnlyCleanableSafeNodes() {
        let safe = makeNode("/tmp/safe", allocated: 10)
        let review = makeNode("/tmp/review", allocated: 20)
        let confirm = makeNode("/tmp/confirm", allocated: 30)
        let plan = SweepSmartCleanPlan(suggestions: [
            makeSuggestion(.applicationCache, nodes: [safe], risk: .automaticallyRecreated),
            makeSuggestion(.xcodeDerivedData, nodes: [review], risk: .redownloadOrRecompile),
            makeSuggestion(.logs, nodes: [confirm], risk: .confirmFirst)
        ])

        #expect(plan.isSelected(safe.url!))
        #expect(!plan.isSelected(review.url!))
        #expect(!plan.isSelected(confirm.url!))
        #expect(plan.suggestions(in: .safe).map(\.category) == [.applicationCache])
        #expect(plan.suggestions(in: .review).map(\.category) == [.xcodeDerivedData])
        #expect(plan.suggestions(in: .confirm).map(\.category) == [.logs])
    }

    @Test func uncleanableNodesCannotBeSelectedForCleaning() {
        let cleanable = makeNode("/tmp/cleanable", allocated: 10)
        let incomplete = makeNode("/tmp/incomplete", allocated: 20, isComplete: false)
        let protected = makeNode("/tmp/protected", allocated: 30, safety: .protectedReadOnly)
        var plan = SweepSmartCleanPlan(suggestions: [
            makeSuggestion(.applicationCache, nodes: [cleanable, incomplete, protected], risk: .automaticallyRecreated)
        ])

        plan.setSelected(true, url: incomplete.url!)
        plan.setSelected(true, url: protected.url!)

        #expect(!plan.isSelected(incomplete.url!))
        #expect(!plan.isSelected(protected.url!))
        #expect(plan.nodesToClean(isRemoved: { _ in false }).map(\.url) == [cleanable.url])
    }

    @Test func cancellingOneNodeMakesItsCategoryPartiallyMarked() {
        let first = makeNode("/tmp/first", allocated: 10)
        let second = makeNode("/tmp/second", allocated: 20)
        var plan = SweepSmartCleanPlan(suggestions: [
            makeSuggestion(.applicationCache, nodes: [first, second], risk: .automaticallyRecreated)
        ])

        plan.setSelected(false, url: first.url!)

        #expect(plan.mark(for: .applicationCache, isRemoved: { _ in false }) == .some)
        #expect(plan.mark(for: .safe, isRemoved: { _ in false }) == .some)
    }

    @Test func removedNodesAreExcludedFromTotals() {
        let removed = makeNode("/tmp/removed", allocated: 10)
        let remaining = makeNode("/tmp/remaining", allocated: 30)
        let plan = SweepSmartCleanPlan(suggestions: [
            makeSuggestion(.applicationCache, nodes: [removed, remaining], risk: .automaticallyRecreated)
        ])
        let wasRemoved: (URL) -> Bool = { $0 == removed.url }

        let selected = plan.selectedTotals(isRemoved: wasRemoved)
        let tier = plan.totals(for: .safe, isRemoved: wasRemoved)
        let category = plan.totals(for: .applicationCache, isRemoved: wasRemoved)

        #expect(selected.count == 1)
        #expect(selected.allocated == 30)
        #expect(tier.count == 1)
        #expect(tier.allocated == 30)
        #expect(category.count == 1)
        #expect(category.allocated == 30)
    }

    @Test func unknownSizesAreOmittedAndMakeTotalsALowerBound() {
        let known = makeNode("/tmp/known", allocated: 17)
        let unknown = makeNode("/tmp/unknown", allocated: nil)
        let plan = SweepSmartCleanPlan(suggestions: [
            makeSuggestion(.applicationCache, nodes: [known, unknown], risk: .automaticallyRecreated)
        ])

        let totals = plan.selectedTotals(isRemoved: { _ in false })

        #expect(totals.count == 2)
        #expect(totals.allocated == 17)
        #expect(totals.isLowerBound)
    }

    @Test func preservingSelectionKeepsReviewChecksAndSafeCancellations() {
        let safe = makeNode("/tmp/safe", allocated: 10)
        let review = makeNode("/tmp/review", allocated: 20)
        let removedFromPlan = makeNode("/tmp/removed-from-plan", allocated: 30)
        var previous = SweepSmartCleanPlan(suggestions: [
            makeSuggestion(.applicationCache, nodes: [safe, removedFromPlan], risk: .automaticallyRecreated),
            makeSuggestion(.xcodeDerivedData, nodes: [review], risk: .redownloadOrRecompile)
        ])
        previous.setSelected(false, url: safe.url!)
        previous.setSelected(true, url: review.url!)

        let current = SweepSmartCleanPlan(suggestions: [
            makeSuggestion(.applicationCache, nodes: [safe], risk: .automaticallyRecreated),
            makeSuggestion(.xcodeDerivedData, nodes: [review], risk: .redownloadOrRecompile)
        ], preserving: previous)

        #expect(!current.isSelected(safe.url!))
        #expect(current.isSelected(review.url!))
        #expect(!current.isSelected(removedFromPlan.url!))
    }
}

private func makeSuggestion(
    _ category: SweepCleanupSuggestion.Category,
    nodes: [SweepNode],
    risk: SweepCleanupSuggestion.Risk
) -> SweepCleanupSuggestion {
    SweepCleanupSuggestion(
        category: category,
        nodes: nodes,
        risk: risk,
        reason: "测试建议",
        expectedFreedBytes: nil)
}

private func makeNode(
    _ path: String,
    allocated: Int64?,
    isComplete: Bool = true,
    safety: SweepSafety = .safe
) -> SweepNode {
    let url = URL(fileURLWithPath: path)
    let usage = allocated.map { SweepUsage(allocated: $0, logical: $0) }
    return SweepNode(
        id: .item(url),
        name: url.lastPathComponent,
        kind: .file,
        usage: usage,
        isComplete: isComplete,
        category: .cache,
        safety: safety)
}
