import Foundation
import Testing
@testable import HalcyonPlatform

@Suite struct SweepJunkPlanTests {
    @Test func defaultsToSelectingOnlySafeSelectableItems() {
        let safe = junkItem("safe", category: .userCaches, group: .applicationCaches)
        let review = junkItem("review", category: .userCaches, group: .applicationCaches, risk: .review)
        let confirm = junkItem("confirm", category: .userCaches, group: .applicationCaches, risk: .confirm)
        let running = junkItem(
            "running", category: .userCaches, group: .applicationCaches,
            availability: .applicationRunning(name: "Example"))
        let revealOnly = junkItem(
            "reveal-only", category: .trash, group: .trash, disposition: .revealOnly)
        let protected = junkItem(
            "protected", category: .userCaches, group: .applicationCaches, availability: .protected)
        let incomplete = junkItem(
            "incomplete", category: .userCaches, group: .applicationCaches, availability: .incomplete)
        let plan = junkPlan([safe, review, confirm, running, revealOnly, protected, incomplete])

        #expect(plan.isSelected(safe.url))
        #expect(!plan.isSelected(review.url))
        #expect(!plan.isSelected(confirm.url))
        #expect(!plan.isSelected(running.url))
        #expect(!plan.isSelected(revealOnly.url))
        #expect(!plan.isSelected(protected.url))
        #expect(!plan.isSelected(incomplete.url))
        #expect(plan.itemsToClean(limit: .max, within: allURLs(plan)).map(\.url) == [safe.url])
    }

    @Test func bulkSelectionSkipsConfirmButIndividualSelectionAllowsIt() {
        let safe = junkItem("safe", category: .userCaches, group: .applicationCaches)
        let review = junkItem("review", category: .userCaches, group: .applicationCaches, risk: .review)
        let confirm = junkItem("confirm", category: .userCaches, group: .applicationCaches, risk: .confirm)
        var plan = junkPlan([safe, review, confirm])

        plan.setSelected(true, group: .applicationCaches)
        #expect(plan.isSelected(safe.url))
        #expect(plan.isSelected(review.url))
        #expect(!plan.isSelected(confirm.url))

        plan.setSelected(false, category: .userCaches)
        plan.setSelected(true, category: .userCaches)
        #expect(plan.isSelected(safe.url))
        #expect(plan.isSelected(review.url))
        #expect(!plan.isSelected(confirm.url))

        plan.setSelected(true, url: confirm.url)
        #expect(plan.isSelected(confirm.url))
        plan.setSelected(false, group: .applicationCaches)
        #expect(!plan.isSelected(safe.url))
        #expect(!plan.isSelected(review.url))
        #expect(!plan.isSelected(confirm.url))
    }

    @Test func unavailableAndRevealOnlyItemsCanNeverBeSelected() {
        let running = junkItem(
            "running", category: .userCaches, group: .applicationCaches,
            availability: .applicationRunning(name: "Example"))
        let revealOnly = junkItem(
            "reveal-only", category: .userCaches, group: .applicationCaches, disposition: .revealOnly)
        let protected = junkItem(
            "protected", category: .userCaches, group: .applicationCaches, availability: .protected)
        let incomplete = junkItem(
            "incomplete", category: .userCaches, group: .applicationCaches, availability: .incomplete)
        var plan = junkPlan([running, revealOnly, protected, incomplete])

        for item in [running, revealOnly, protected, incomplete] {
            plan.setSelected(true, url: item.url)
        }
        plan.setSelected(true, group: .applicationCaches)
        plan.setSelected(true, category: .userCaches)

        #expect([running, revealOnly, protected, incomplete].allSatisfy { !plan.isSelected($0.url) })
        #expect(plan.itemsToClean(limit: .max, within: allURLs(plan)).isEmpty)
    }

    @Test func preservingKeepsOnlyOldChecksThatRemainSelectable() {
        let safe = junkItem("safe", category: .userCaches, group: .applicationCaches)
        let review = junkItem("review", category: .userCaches, group: .applicationCaches, risk: .review)
        let confirm = junkItem("confirm", category: .userCaches, group: .applicationCaches, risk: .confirm)
        let becomesRunning = junkItem("becomes-running", category: .userCaches, group: .applicationCaches)
        var previous = junkPlan([safe, review, confirm, becomesRunning])
        previous.setSelected(false, url: safe.url)
        previous.setSelected(true, url: review.url)
        previous.setSelected(true, url: confirm.url)
        previous.setSelected(true, url: becomesRunning.url)

        let newSafe = junkItem("new-safe", category: .userCaches, group: .applicationCaches)
        let unavailable = junkItem(
            "becomes-running", category: .userCaches, group: .applicationCaches,
            availability: .applicationRunning(name: "Example"))
        let current = junkPlan([safe, review, confirm, unavailable, newSafe], preserving: previous)

        #expect(!current.isSelected(safe.url))
        #expect(current.isSelected(review.url))
        #expect(current.isSelected(confirm.url))
        #expect(!current.isSelected(unavailable.url))
        #expect(!current.isSelected(newSafe.url))
    }

    @Test func markReportsNoneSomeAndAllAmongSelectableItems() {
        let first = junkItem("first", category: .userCaches, group: .applicationCaches)
        let second = junkItem("second", category: .userCaches, group: .applicationCaches)
        let running = junkItem(
            "running", category: .userCaches, group: .systemCaches,
            availability: .applicationRunning(name: "Example"))
        let planItems = [first, second, running]
        var plan = junkPlan(planItems)

        #expect(plan.mark(for: .userCaches) == .all)
        #expect(plan.mark(for: .applicationCaches) == .all)
        #expect(plan.mark(for: .systemCaches) == .none)

        plan.setSelected(false, url: first.url)
        #expect(plan.mark(for: .userCaches) == .some)
        #expect(plan.mark(for: .applicationCaches) == .some)

        plan.setSelected(false, url: second.url)
        #expect(plan.mark(for: .userCaches) == .none)
        #expect(plan.mark(for: .applicationCaches) == .none)
    }

    @Test func categoryAndGroupQueriesPreserveReportOrderAndOmitRemovedItems() {
        let diagnostic = junkItem("diagnostic", category: .logs, group: .diagnosticReports)
        let userLog = junkItem("user-log", category: .logs, group: .userLogs)
        let diagnosticLater = junkItem("diagnostic-later", category: .logs, group: .diagnosticReports)
        var plan = junkPlan([diagnostic, userLog, diagnosticLater])

        #expect(plan.items(in: .logs).map(\.url) == [diagnostic.url, userLog.url, diagnosticLater.url])
        #expect(plan.items(in: .diagnosticReports).map(\.url) == [diagnostic.url, diagnosticLater.url])
        #expect(plan.groups(in: .logs) == [.userLogs, .diagnosticReports])

        plan.markRemoved([diagnostic.url, diagnosticLater.url])
        #expect(plan.items(in: .logs).map(\.url) == [userLog.url])
        #expect(plan.groups(in: .logs) == [.userLogs])
    }

    @Test func totalsTrackUnknownSizesAndSaturateOverflow() {
        let maximum = junkItem("maximum", category: .userCaches, group: .applicationCaches, allocated: .max)
        let extra = junkItem("extra", category: .userCaches, group: .applicationCaches, allocated: 1)
        let unknown = junkItem("unknown", category: .userCaches, group: .applicationCaches, allocated: nil)
        let plan = junkPlan([maximum, extra, unknown])

        let categoryTotals = plan.totals(for: .userCaches)
        let groupTotals = plan.totals(for: .applicationCaches)

        #expect(categoryTotals.count == 3)
        #expect(categoryTotals.allocated == .max)
        #expect(categoryTotals.isLowerBound)
        #expect(groupTotals.count == 3)
        #expect(groupTotals.allocated == .max)
        #expect(groupTotals.isLowerBound)
        #expect(plan.totals(for: .logs).isLowerBound == false)
    }

    @Test func incompleteKnownSizeIsIncludedAsLowerBound() {
        let incomplete = junkItem(
            "partial", category: .userCaches, group: .applicationCaches,
            allocated: 50, availability: .incomplete)
        let plan = junkPlan([incomplete])

        let totals = plan.totals(for: .userCaches)
        #expect(totals.count == 1)
        #expect(totals.allocated == 50)
        #expect(totals.isLowerBound)
        #expect(!plan.isSelected(incomplete.url))
    }

    @Test func cleanableTotalsIncludeTemporarilyBlockedButExcludeProtectedAndRevealOnly() {
        let ready = junkItem("ready", category: .userCaches, group: .applicationCaches, allocated: 10)
        let running = junkItem(
            "running", category: .userCaches, group: .applicationCaches,
            allocated: 30, availability: .applicationRunning(name: "Example"))
        let protected = junkItem(
            "protected", category: .userCaches, group: .applicationCaches,
            allocated: 200, availability: .protected)
        let revealOnly = junkItem(
            "reveal-only", category: .trash, group: .trash, disposition: .revealOnly, allocated: 100)
        let plan = junkPlan([ready, running, protected, revealOnly])

        #expect(plan.cleanableTotals.count == 2)
        #expect(plan.cleanableTotals.allocated == 40)
        #expect(!plan.cleanableTotals.isLowerBound)

        let incomplete = junkItem(
            "incomplete-cleanable", category: .userCaches, group: .applicationCaches,
            allocated: 5, availability: .incomplete)
        let planWithIncomplete = junkPlan([ready, running, protected, revealOnly, incomplete])

        #expect(planWithIncomplete.cleanableTotals.count == 3)
        #expect(planWithIncomplete.cleanableTotals.allocated == 45)
        #expect(planWithIncomplete.cleanableTotals.isLowerBound)
    }

    @Test func itemsToCleanKeepsReportOrderAndRespectsLimit() {
        let first = junkItem("first", category: .userCaches, group: .applicationCaches)
        let review = junkItem("review", category: .userCaches, group: .applicationCaches, risk: .review)
        let confirm = junkItem("confirm", category: .userCaches, group: .applicationCaches, risk: .confirm)
        let running = junkItem(
            "running", category: .userCaches, group: .applicationCaches,
            availability: .applicationRunning(name: "Example"))
        let last = junkItem("last", category: .userCaches, group: .applicationCaches)
        var plan = junkPlan([first, review, confirm, running, last])
        plan.setSelected(true, url: review.url)
        plan.setSelected(true, url: confirm.url)
        plan.setSelected(true, url: running.url)

        let scope = allURLs(plan)
        #expect(plan.itemsToClean(limit: 2, within: scope).map(\.url) == [first.url, review.url])
        #expect(plan.itemsToClean(limit: 3, within: scope).map(\.url) == [first.url, review.url, confirm.url])
        #expect(plan.itemsToClean(limit: 0, within: scope).isEmpty)
        #expect(plan.selectedTotals().count == 4)
    }

    @Test func itemsToCleanOnlyTakesSelectedItemsInsideScope() {
        let a = junkItem("scope-a", category: .userCaches, group: .applicationCaches)
        let b = junkItem("scope-b", category: .userCaches, group: .applicationCaches)
        let c = junkItem("scope-c", category: .userCaches, group: .applicationCaches)
        let d = junkItem("scope-d", category: .userCaches, group: .applicationCaches)
        let review = junkItem("scope-review", category: .userCaches, group: .applicationCaches, risk: .review)
        let plan = junkPlan([a, b, c, d, review])
        let missingURL = URL(fileURLWithPath: "/tmp/sweep-junk-plan/not-in-plan")
        let scope: Set<URL> = [b.url, d.url, review.url, missingURL]

        #expect(plan.itemsToClean(limit: .max, within: scope).map(\.url) == [b.url, d.url])
        #expect(plan.itemsToClean(limit: .max, within: []).isEmpty)
        #expect(plan.itemsToClean(limit: 1, within: scope).map(\.url) == [b.url])
        #expect(plan.isSelected(a.url))
        #expect(plan.isSelected(c.url))
    }

    @Test func cleanBatchTotalsMatchItemsToClean() {
        let first = junkItem("batch-first", category: .userCaches, group: .applicationCaches, allocated: 11)
        let unknown = junkItem("batch-unknown", category: .userCaches, group: .applicationCaches, allocated: nil)
        let last = junkItem("batch-last", category: .logs, group: .userLogs, allocated: 37)
        let plan = junkPlan([first, unknown, last])
        let all = allURLs(plan)
        let cases: [(limit: Int, scope: Set<URL>)] = [
            (limit: .max, scope: all),
            (limit: 2, scope: [unknown.url, last.url]),
            (limit: 1, scope: [first.url, unknown.url]),
            (limit: .max, scope: [])
        ]

        for (limit, scope) in cases {
            let items = plan.itemsToClean(limit: limit, within: scope)
            let expectedAllocated = items.reduce(Int64.zero) { $0 + ($1.usage?.allocated ?? 0) }
            let expectedLowerBound = items.contains {
                $0.usage == nil || $0.availability == .incomplete
            }
            let totals = plan.cleanBatchTotals(limit: limit, within: scope)

            #expect(totals.count == items.count)
            #expect(totals.allocated == expectedAllocated)
            #expect(totals.isLowerBound == expectedLowerBound)
        }

        #expect(plan.cleanBatchTotals(limit: 0, within: all) == .zero)
    }

    @Test func itemsToCleanSkipsRemovedItemsInScope() {
        let removed = junkItem("scope-removed", category: .userCaches, group: .applicationCaches)
        let remaining = junkItem("scope-remaining", category: .userCaches, group: .applicationCaches)
        var plan = junkPlan([removed, remaining])
        let scope = allURLs(plan)

        plan.markRemoved([removed.url])
        #expect(plan.itemsToClean(limit: .max, within: scope).map(\.url) == [remaining.url])

        plan.markRestored([removed.url])
        #expect(!plan.isSelected(removed.url))
        #expect(plan.itemsToClean(limit: .max, within: scope).map(\.url) == [remaining.url])
    }

    @Test func removedItemsStopCountingAndRestoredItemsStayUnselected() {
        let removed = junkItem("removed", category: .userCaches, group: .applicationCaches, allocated: 10)
        let remaining = junkItem("remaining", category: .userCaches, group: .applicationCaches, allocated: 20)
        var plan = junkPlan([removed, remaining])

        plan.markRemoved([removed.url])
        #expect(plan.isRemoved(removed.url))
        #expect(!plan.isSelected(removed.url))
        #expect(plan.totals(for: .userCaches).count == 1)
        #expect(plan.totals(for: .userCaches).allocated == 20)
        #expect(plan.selectedTotals().count == 1)
        #expect(plan.cleanableTotals.count == 1)
        #expect(plan.itemsToClean(limit: .max, within: allURLs(plan)).map(\.url) == [remaining.url])

        plan.markRestored([removed.url])
        #expect(!plan.isRemoved(removed.url))
        #expect(!plan.isSelected(removed.url))
        #expect(plan.totals(for: .userCaches).count == 2)
        #expect(plan.selectedTotals().count == 1)

        plan.setSelected(true, url: removed.url)
        #expect(plan.isSelected(removed.url))
        #expect(plan.selectedTotals().count == 2)
    }

    @Test func urlBatchSelectionOnlySelectsBulkEligibleItemsAndClearsOnlyRequestedURLs() {
        let safe = junkItem("url-safe", category: .userCaches, group: .applicationCaches)
        let review = junkItem("url-review", category: .userCaches, group: .applicationCaches, risk: .review)
        let confirm = junkItem("url-confirm", category: .userCaches, group: .applicationCaches, risk: .confirm)
        let running = junkItem(
            "url-running", category: .userCaches, group: .applicationCaches,
            availability: .applicationRunning(name: "Example"))
        let protected = junkItem(
            "url-protected", category: .userCaches, group: .applicationCaches, availability: .protected)
        let incomplete = junkItem(
            "url-incomplete", category: .userCaches, group: .applicationCaches, availability: .incomplete)
        let revealOnly = junkItem(
            "url-reveal-only", category: .userCaches, group: .applicationCaches, disposition: .revealOnly)
        let removed = junkItem("url-removed", category: .userCaches, group: .applicationCaches)
        let unknownURL = URL(fileURLWithPath: "/tmp/sweep-junk-plan/unknown-url")
        var plan = junkPlan([safe, review, confirm, running, protected, incomplete, revealOnly, removed])

        plan.setSelected(false, urls: [safe.url, review.url, confirm.url])
        plan.markRemoved([removed.url])
        plan.setSelected(
            true,
            urls: [
                safe.url, review.url, confirm.url, running.url, protected.url, incomplete.url,
                revealOnly.url, removed.url, unknownURL
            ])

        #expect(plan.isSelected(safe.url))
        #expect(plan.isSelected(review.url))
        #expect(!plan.isSelected(confirm.url))
        #expect(!plan.isSelected(running.url))
        #expect(!plan.isSelected(protected.url))
        #expect(!plan.isSelected(incomplete.url))
        #expect(!plan.isSelected(revealOnly.url))
        #expect(!plan.isSelected(removed.url))
        #expect(!plan.isSelected(unknownURL))
        #expect(plan.selectedCount == 2)

        plan.setSelected(true, url: confirm.url)
        plan.setSelected(false, urls: [review.url, confirm.url, unknownURL])
        #expect(plan.isSelected(safe.url))
        #expect(!plan.isSelected(review.url))
        #expect(!plan.isSelected(confirm.url))
        #expect(plan.selectedCount == 1)
    }

    @Test func selectedTotalsCanBePartitionedAndMarkUnknownSizeAsLowerBound() {
        let userKnown = junkItem("partition-user-known", category: .userCaches, group: .applicationCaches, allocated: 12)
        let userUnknown = junkItem("partition-user-unknown", category: .userCaches, group: .applicationCaches, allocated: nil)
        let logKnown = junkItem("partition-log-known", category: .logs, group: .userLogs, allocated: 30)
        let plan = junkPlan([userKnown, userUnknown, logKnown])

        let total = plan.selectedTotals()
        let user = plan.selectedTotals(where: { $0.category == .userCaches })
        let other = plan.selectedTotals(where: { $0.category != .userCaches })

        #expect(total.count == 3)
        #expect(total.allocated == 42)
        #expect(total.isLowerBound)
        #expect(user.count == 2)
        #expect(user.allocated == 12)
        #expect(user.isLowerBound)
        #expect(other.count == 1)
        #expect(other.allocated == 30)
        #expect(!other.isLowerBound)
        #expect(user.count + other.count == total.count)
        #expect(user.allocated + other.allocated == total.allocated)
    }

    @Test func selectedTotalsSaturateOverflow() {
        let maximum = junkItem("selected-maximum", category: .userCaches, group: .applicationCaches, allocated: .max)
        let extra = junkItem("selected-extra", category: .logs, group: .userLogs, allocated: 1)
        let plan = junkPlan([maximum, extra])

        let total = plan.selectedTotals()
        let filtered = plan.selectedTotals(where: { _ in true })

        #expect(total.count == 2)
        #expect(total.allocated == .max)
        #expect(filtered.count == 2)
        #expect(filtered.allocated == .max)
    }

    @Test func selectedTotalsByCategoryMatchesFilteredTotalsAndOmitsUnselectedCategories() {
        let user = junkItem("category-selected-user", category: .userCaches, group: .applicationCaches, allocated: 17)
        let log = junkItem("category-selected-log", category: .logs, group: .userLogs, allocated: 23)
        let confirm = junkItem(
            "category-unselected-confirm", category: .trash, group: .trash,
            risk: .confirm, allocated: 100)
        let plan = junkPlan([user, log, confirm])

        let byCategory = plan.selectedTotalsByCategory()

        #expect(Set(byCategory.keys) == Set([.userCaches, .logs]))
        #expect(byCategory[.userCaches] == plan.selectedTotals(where: { $0.category == .userCaches }))
        #expect(byCategory[.logs] == plan.selectedTotals(where: { $0.category == .logs }))
        #expect(byCategory[.userCaches]?.count == 1)
        #expect(byCategory[.userCaches]?.allocated == 17)
        #expect(byCategory[.logs]?.count == 1)
        #expect(byCategory[.logs]?.allocated == 23)
        #expect(byCategory[.trash] == nil)
    }

    @Test func bulkMarkForURLsIgnoresUnselectedConfirmAndTracksPartialManualSelection() {
        let safe = junkItem("mark-url-safe", category: .userCaches, group: .applicationCaches)
        let review = junkItem("mark-url-review", category: .userCaches, group: .applicationCaches, risk: .review)
        let confirm = junkItem("mark-url-confirm", category: .userCaches, group: .applicationCaches, risk: .confirm)
        var plan = junkPlan([safe, review, confirm])

        #expect(plan.bulkMark(for: [confirm.url]) == .none)

        plan.setSelected(true, urls: [safe.url, review.url, confirm.url])
        #expect(plan.bulkMark(for: [safe.url, review.url, confirm.url]) == .all)

        plan.setSelected(true, url: confirm.url)
        plan.setSelected(false, urls: [safe.url])
        #expect(plan.bulkMark(for: [safe.url, review.url, confirm.url]) == .some)
        #expect(plan.bulkMark(for: []) == .none)
    }

    @Test func selectedCountDecreasesAfterRemovalAndDoesNotReturnOnRestore() {
        let first = junkItem("selected-count-first", category: .userCaches, group: .applicationCaches)
        let second = junkItem("selected-count-second", category: .logs, group: .userLogs)
        var plan = junkPlan([first, second])

        #expect(plan.selectedCount == 2)
        plan.markRemoved([first.url])
        #expect(plan.selectedCount == 1)
        plan.markRestored([first.url])
        #expect(plan.selectedCount == 1)
        #expect(!plan.isSelected(first.url))
    }

    @Test func itemLookupReturnsFirstReportItemForDuplicateURL() {
        let duplicateURL = URL(fileURLWithPath: "/tmp/sweep-junk-plan/duplicate")
        let first = junkItem(
            "duplicate-first", category: .userCaches, group: .applicationCaches, url: duplicateURL)
        let second = junkItem(
            "duplicate-second", category: .logs, group: .userLogs, url: duplicateURL)
        let distinct = junkItem("distinct", category: .developer, group: .xcodeCaches)
        let plan = junkPlan([first, second, distinct, second])

        #expect(plan.item(for: duplicateURL)?.name == first.name)
        #expect(plan.item(for: distinct.url) == distinct)
        #expect(plan.items.count == 2)
        #expect(plan.items == [first, distinct])
        #expect(plan.itemsToClean(limit: .max, within: allURLs(plan)) == [first, distinct])
        #expect(plan.items(in: .logs).isEmpty)

        let protectedFirst = junkItem(
            "protected-first", category: .userCaches, group: .applicationCaches,
            availability: .protected, url: duplicateURL)
        let protectedPlan = junkPlan([protectedFirst, second])
        #expect(protectedPlan.items == [protectedFirst])
        #expect(!protectedPlan.isSelected(duplicateURL))
        #expect(protectedPlan.itemsToClean(limit: .max, within: allURLs(protectedPlan)).isEmpty)
    }
}

private func junkPlan(_ items: [SweepJunkItem], preserving previous: SweepJunkPlan? = nil) -> SweepJunkPlan {
    SweepJunkPlan(
        report: SweepJunkReport(
            items: items, locations: [], hasFullDiskAccess: true,
            finishedAt: Date(timeIntervalSince1970: 0), duration: .seconds(0)),
        preserving: previous)
}

private func junkItem(
    _ name: String,
    category: SweepJunkCategory,
    group: SweepJunkGroup,
    risk: SweepJunkRisk = .safe,
    disposition: SweepJunkDisposition = .trash,
    allocated: Int64? = 10,
    availability: SweepJunkItem.Availability = .ready,
    url: URL? = nil
) -> SweepJunkItem {
    let itemURL = url ?? URL(fileURLWithPath: "/tmp/sweep-junk-plan/\(name)")
    let usage = allocated.map { SweepUsage(allocated: $0, logical: $0) }
    return SweepJunkItem(
        url: itemURL, name: name, ruleID: "test.\(name)", category: category, group: group,
        risk: risk, disposition: disposition, usage: usage, itemCount: 1,
        modified: nil, owner: nil, detail: nil, availability: availability)
}
private func allURLs(_ plan: SweepJunkPlan) -> Set<URL> {
    Set(plan.items.map(\.url))
}
