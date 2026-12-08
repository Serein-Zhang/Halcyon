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
        #expect(plan.itemsToClean(limit: .max).map(\.url) == [safe.url])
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
        #expect(plan.itemsToClean(limit: .max).isEmpty)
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

    @Test func cleanableTotalsExcludeRevealOnlyItems() {
        let ready = junkItem("ready", category: .userCaches, group: .applicationCaches, allocated: 10)
        let running = junkItem(
            "running", category: .userCaches, group: .applicationCaches,
            allocated: 30, availability: .applicationRunning(name: "Example"))
        let revealOnly = junkItem(
            "reveal-only", category: .trash, group: .trash, disposition: .revealOnly, allocated: 100)
        let plan = junkPlan([ready, running, revealOnly])

        #expect(plan.cleanableTotals.count == 2)
        #expect(plan.cleanableTotals.allocated == 40)
        #expect(!plan.cleanableTotals.isLowerBound)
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

        #expect(plan.itemsToClean(limit: 2).map(\.url) == [first.url, review.url])
        #expect(plan.itemsToClean(limit: 3).map(\.url) == [first.url, review.url, confirm.url])
        #expect(plan.itemsToClean(limit: 0).isEmpty)
        #expect(plan.selectedTotals().count == 4)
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
        #expect(plan.itemsToClean(limit: .max).map(\.url) == [remaining.url])

        plan.markRestored([removed.url])
        #expect(!plan.isRemoved(removed.url))
        #expect(!plan.isSelected(removed.url))
        #expect(plan.totals(for: .userCaches).count == 2)
        #expect(plan.selectedTotals().count == 1)

        plan.setSelected(true, url: removed.url)
        #expect(plan.isSelected(removed.url))
        #expect(plan.selectedTotals().count == 2)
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
    availability: SweepJunkItem.Availability = .ready
) -> SweepJunkItem {
    let url = URL(fileURLWithPath: "/tmp/sweep-junk-plan/\(name)")
    let usage = allocated.map { SweepUsage(allocated: $0, logical: $0) }
    return SweepJunkItem(
        url: url, name: name, ruleID: "test.\(name)", category: category, group: group,
        risk: risk, disposition: disposition, usage: usage, itemCount: 1,
        modified: nil, owner: nil, detail: nil, availability: availability)
}
