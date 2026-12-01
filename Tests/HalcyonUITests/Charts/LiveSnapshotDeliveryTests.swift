import AppKit
import Foundation
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@Suite struct LiveSnapshotCacheTests {
    @Test @MainActor func unchangedKeyReusesCachedValueWithoutMaking() {
        let cache = LiveSnapshotCache<Int, String>()
        var calls = 0
        let first = cache.value(for: 1, active: true) { _ in
            calls += 1
            return "first"
        }
        let second = cache.value(for: 1, active: true) { _ in
            calls += 1
            return "second"
        }
        #expect(first == "first")
        #expect(second == first)
        #expect(calls == 1)
    }

    @Test @MainActor func changedKeyPassesPreviousValueToMake() {
        let cache = LiveSnapshotCache<Int, String>()
        _ = cache.value(for: 1, active: true) { _ in "previous" }
        var previous: String?
        let result = cache.value(for: 2, active: true) { oldValue in
            previous = oldValue
            return "updated"
        }
        #expect(previous == "previous")
        #expect(result == "updated")
    }

    @Test @MainActor func inactiveKeyChangeKeepsPreviousValue() {
        let cache = LiveSnapshotCache<Int, String>()
        _ = cache.value(for: 1, active: true) { _ in "previous" }
        var called = false
        let result = cache.value(for: 2, active: false) { _ in
            called = true
            return "updated"
        }
        #expect(result == "previous")
        #expect(!called)
    }

    @Test @MainActor func inactiveCacheMakesInitialValue() {
        let cache = LiveSnapshotCache<Int, String>()
        var called = false
        let result = cache.value(for: 1, active: false) { previous in
            called = true
            #expect(previous == nil)
            return "initial"
        }
        #expect(called)
        #expect(result == "initial")
    }
}

@MainActor
private final class DeliveryFeed: ObservableObject {
    @Published var points: [SeriesPoint]
    @Published var end: Date

    init(points: [SeriesPoint]) {
        self.points = points
        self.end = points.last!.date
    }
}

@MainActor
private struct LiveChartDeliveryFixture: View {
    @ObservedObject var feed: DeliveryFeed

    var body: some View {
        LiveChart(
            title: "delivery", series: [.init(id: "series", name: "series", color: .blue, points: feed.points)],
            domain: feed.end.addingTimeInterval(-60)...feed.end,
            format: { "\($0)" }, height: 120)
            .environment(\.surfaceIsActive, true)
            .environment(\.readingInterval, 2)
            .frame(width: 400, height: 180)
    }
}

@MainActor
private struct SparklineDeliveryFixture: View {
    @ObservedObject var feed: DeliveryFeed

    var body: some View {
        Sparkline(
            points: feed.points, domain: feed.end.addingTimeInterval(-60)...feed.end,
            tint: .blue)
            .environment(\.surfaceIsActive, true)
            .environment(\.readingInterval, 2)
            .frame(width: 400, height: 32)
    }
}

@Suite struct LiveSnapshotDeliveryTests {
    @Test @MainActor func liveChartDeliversNewSampleInSameLayout() throws {
        let first = SeriesPoint(date: Date(timeIntervalSinceReferenceDate: 10_000), value: 1, segment: 0)
        let feed = DeliveryFeed(points: [first])
        let host = NSHostingView(rootView: LiveChartDeliveryFixture(feed: feed))
        host.layoutSubtreeIfNeeded()
        var found = findChart(in: host)
        var window: NSWindow?
        if found == nil {
            let attached = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 180),
                                    styleMask: [], backing: .buffered, defer: false)
            attached.contentView = host
            host.layoutSubtreeIfNeeded()
            window = attached
            found = findChart(in: host)
        }
        defer { window?.contentView = nil; window?.close() }
        let chart = try #require(found)

        let latest = SeriesPoint(date: first.date.addingTimeInterval(2), value: 2, segment: 0)
        feed.points.append(latest)
        feed.end = latest.date
        host.layoutSubtreeIfNeeded()

        #expect(chart.lines.first?.samples.last?.time == latest.date.timeIntervalSinceReferenceDate)
    }

    @Test @MainActor func sparklineDeliversNewSampleInSameLayout() throws {
        let first = SeriesPoint(date: Date(timeIntervalSinceReferenceDate: 20_000), value: 1, segment: 0)
        let feed = DeliveryFeed(points: [first])
        let host = NSHostingView(rootView: SparklineDeliveryFixture(feed: feed))
        host.layoutSubtreeIfNeeded()
        var found = findChart(in: host)
        var window: NSWindow?
        if found == nil {
            let attached = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 32),
                                    styleMask: [], backing: .buffered, defer: false)
            attached.contentView = host
            host.layoutSubtreeIfNeeded()
            window = attached
            found = findChart(in: host)
        }
        defer { window?.contentView = nil; window?.close() }
        let chart = try #require(found)

        let latest = SeriesPoint(date: first.date.addingTimeInterval(2), value: 2, segment: 0)
        feed.points.append(latest)
        feed.end = latest.date
        host.layoutSubtreeIfNeeded()

        #expect(chart.lines.first?.samples.last?.time == latest.date.timeIntervalSinceReferenceDate)
    }

    private func findChart(in view: NSView) -> ChartPlaybackView? {
        if let chart = view as? ChartPlaybackView { return chart }
        for child in view.subviews {
            if let chart = findChart(in: child) { return chart }
        }
        return nil
    }
}
