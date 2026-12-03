import AppKit
import QuartzCore
import SwiftUI
import Testing

@testable import HalcyonCore
@testable import HalcyonUI

@MainActor
private final class TailContinuityFeed: ObservableObject {
    @Published var points: [SeriesPoint] = []
    @Published var end = Date()
}

private struct TailContinuityChart: View {
    @ObservedObject var feed: TailContinuityFeed

    var body: some View {
        Sparkline(
            points: feed.points, domain: feed.end.addingTimeInterval(-60)...feed.end,
            tint: .orange, minimumSpan: 6, fitsDataSpan: true)
            .frame(width: 340, height: 48)
            .environment(\.surfaceIsActive, true)
            .environment(\.readingInterval, 1)
    }
}

private struct TailContinuityFrame {
    let wall: Double
    let displayedTime: Double
    let pixelsPerSecond: Double
    let revealEnd: CGPoint
    let endpoint: CGPoint
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_CHART_TAIL_CONTINUITY_TESTS"] == "1"))
@MainActor func tailRemainsContinuousAcrossOneSecondSampleArrivals() throws {
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.accessory)
    app.finishLaunching()

    let feed = TailContinuityFeed()
    let start = Date().addingTimeInterval(-8)
    feed.points = (0..<9).map { index in
        SeriesPoint(date: start.addingTimeInterval(Double(index)), value: 50 + Double(index) * 0.2, segment: 0)
    }
    feed.end = feed.points.last!.date

    let host = NSHostingView(rootView: TailContinuityChart(feed: feed))
    host.sizingOptions = []
    let window = NSWindow(
        contentRect: NSRect(x: 40, y: 40, width: 360, height: 60),
        styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.level = .floating
    window.contentView = host
    defer { window.orderOut(nil); window.contentView = nil; window.close() }
    window.orderFront(nil)
    host.frame = NSRect(x: 0, y: 0, width: 360, height: 60)
    host.layoutSubtreeIfNeeded()

    func findPlaybackView(in view: NSView) -> ChartPlaybackView? {
        if let chart = view as? ChartPlaybackView { return chart }
        for child in view.subviews {
            if let chart = findPlaybackView(in: child) { return chart }
        }
        return nil
    }

    func lastPoint(_ path: CGPath?) -> CGPoint? {
        guard let path else { return nil }
        var result: CGPoint?
        path.applyWithBlock { element in
            let element = element.pointee
            switch element.type {
            case .moveToPoint, .addLineToPoint:
                result = element.points[0]
            case .addQuadCurveToPoint:
                result = element.points[1]
            case .addCurveToPoint:
                result = element.points[2]
            case .closeSubpath:
                break
            @unknown default:
                break
            }
        }
        return result
    }

    var frames: [TailContinuityFrame] = []
    var samplesFed = 0
    var nextIndex = 9
    let record = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in
        MainActor.assumeIsolated {
            guard let chart = findPlaybackView(in: host),
                  let trace = chart.traces["sparkline"],
                  let right = chart.presentationTime(),
                  let end = lastPoint(trace.reveal.presentation()?.path ?? trace.reveal.path)
            else { return }
            let endpoint = trace.endpoint.presentation()?.position ?? trace.endpoint.position
            let transform = chart.scroll.presentation()?.transform ?? chart.scroll.transform
            let rootTransform = trace.root.presentation()?.transform ?? trace.root.transform
            let localEnd = CGPoint(
                x: end.x * rootTransform.m11 + rootTransform.m41,
                y: end.y * rootTransform.m22 + rootTransform.m42)
            let revealEnd = CGPoint(
                x: localEnd.x * transform.m11 + transform.m41,
                y: localEnd.y * transform.m22 + transform.m42)
            frames.append(.init(
                wall: Date.timeIntervalSinceReferenceDate,
                displayedTime: right,
                pixelsPerSecond: abs(chart.baseScale * Double(transform.m11)),
                revealEnd: revealEnd,
                endpoint: endpoint))
        }
    }
    let publish = Timer(timeInterval: 1, repeats: true) { _ in
        MainActor.assumeIsolated {
            let date = start.addingTimeInterval(Double(nextIndex))
            feed.points.append(SeriesPoint(
                date: date, value: 50 + Double(nextIndex) * 0.2, segment: 0))
            feed.end = date
            nextIndex += 1
            samplesFed += 1
        }
    }
    let stop = Timer(timeInterval: 5.25, repeats: false) { _ in
        MainActor.assumeIsolated {
            app.stop(nil)
            app.postEvent(NSEvent.otherEvent(
                with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: true)
        }
    }
    for timer in [record, publish, stop] { RunLoop.main.add(timer, forMode: .common) }
    app.run()
    for timer in [record, publish, stop] { timer.invalidate() }

    #expect(samplesFed >= 4)
    #expect(frames.count > 30)
    for (previous, current) in zip(frames, frames.dropFirst()) {
        let elapsed = current.wall - previous.wall
        guard elapsed > 0 else { continue }
        let expected = max(previous.pixelsPerSecond, current.pixelsPerSecond) * elapsed
        let limit = expected * 1.5 + 1
        let revealDistance = hypot(
            Double(current.revealEnd.x - previous.revealEnd.x),
            Double(current.revealEnd.y - previous.revealEnd.y))
        let endpointDistance = hypot(
            Double(current.endpoint.x - previous.endpoint.x),
            Double(current.endpoint.y - previous.endpoint.y))
        #expect(revealDistance <= limit, "Reveal-tail jump: \(revealDistance) px; limit \(limit) px")
        #expect(endpointDistance <= limit, "Endpoint jump: \(endpointDistance) px; limit \(limit) px")
        #expect(current.displayedTime >= previous.displayedTime - 0.05)
        #expect(current.displayedTime - previous.displayedTime <= elapsed * 1.5 + 0.05)
    }
}
