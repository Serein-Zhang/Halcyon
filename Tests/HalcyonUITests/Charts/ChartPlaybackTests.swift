import AppKit
import QuartzCore
import Testing

@testable import HalcyonUI

@Suite struct ChartPlaybackTests {
    @Test func hermitePassesThroughSamplesWithoutOvershootOrInventedPeaks() {
        for values in [[1.0, 3, 4, 9, 9, 2, -4], [90, 10, 90, 10, 10, 100], [0, 0, 0, 0]] {
            var geometry = ChartPlaybackGeometry()
            let input = values.enumerated().map {
                ChartPlaybackSample(time: Double($0.offset * 2), value: $0.element, segment: "a")
            }
            geometry.update(input)
            for segment in geometry.segments {
                let curve = segment.curve
                #expect(curve.value(at: curve.start) == curve.y0)
                #expect(curve.value(at: curve.end) == curve.y1)
                let low = min(curve.y0, curve.y1)
                let high = max(curve.y0, curve.y1)
                var previous = curve.y0
                for index in 0...128 {
                    let value = curve.value(at: curve.start + curve.duration * Double(index) / 128)
                    #expect(value >= low - 1e-10 && value <= high + 1e-10)
                    if curve.y1 > curve.y0 { #expect(value >= previous - 1e-10) }
                    if curve.y1 < curve.y0 { #expect(value <= previous + 1e-10) }
                    previous = value
                }
            }
        }
    }

    @Test func tangentHandlesExtremaAndProvisionalCirclePreservesFixedLeft() {
        #expect(MonotoneHermite.tangent(incoming: 2, outgoing: -1, before: 2, after: 2) == 0)
        #expect(MonotoneHermite.tangent(incoming: 0, outgoing: 1, before: 2, after: 2) == 0)
        #expect(MonotoneHermite.tangent(incoming: 2, outgoing: 2, before: 2, after: 2) == 2)
        for left in stride(from: 0.0, through: 3, by: 0.25) {
            let right = MonotoneHermite.boundedRight(20, left: left, secant: 1)
            #expect(left * left + right * right <= 9 + 1e-12)
            let curve = MonotoneHermite(start: 0, end: 2, y0: 0, y1: 2, left: left, right: right)
            let final = curve.finalized(outgoing: -10, nextDuration: 3)
            #expect(final.left == left)
            #expect(final.right == 0)
        }
    }

    @Test func onlyNewestExistingSegmentChangesAndDisplacementHasAnalyticBound() throws {
        var geometry = ChartPlaybackGeometry()
        var input: [ChartPlaybackSample] = []
        for index in 0..<40 {
            let old = geometry.segments
            input.append(
                .init(
                    time: Double(index * 2), value: sin(Double(index) * 0.7) * 20 + 50, segment: "a"
                ))
            geometry.update(input)
            let frozen = old.dropLast()
            #expect(
                coefficientBits(frozen) == coefficientBits(geometry.segments.prefix(frozen.count)))
            if let change = geometry.reshaped {
                #expect(change.before.left.bitPattern == change.after.left.bitPattern)
                #expect(change.before.y0 == change.after.y0)
                #expect(change.before.y1 == change.after.y1)
                let bound = change.before.displacementBound(to: change.after)
                for step in 0...256 {
                    let time = change.before.start + change.before.duration * Double(step) / 256
                    #expect(
                        abs(change.before.value(at: time) - change.after.value(at: time)) <= bound
                            + 1e-12)
                }
            }
        }
        let previous = geometry.segments
        geometry.update(Array(input.dropFirst(12)))
        let surviving = previous.filter { $0.curve.end >= input[12].time }
        #expect(coefficientBits(surviving[...]) == coefficientBits(geometry.segments[...]))
        #expect(geometry.reshaped == nil)
    }

    @Test func gapNeverProducesCurveAndHistoricalProjectionChangeResetsGeometry() {
        var geometry = ChartPlaybackGeometry()
        let points: [ChartPlaybackSample] = [
            .init(time: 0, value: 20, segment: "a"), .init(time: 2, value: 30, segment: "a"),
            .init(time: 60, value: 80, segment: "b"), .init(time: 62, value: 70, segment: "b"),
        ]
        geometry.update(points)
        #expect(geometry.segments.count == 2)
        #expect(geometry.value(at: 30) == nil)
        #expect(geometry.value(at: 0) == 20)
        #expect(geometry.value(at: 62) == 70)
        geometry.update([
            .init(time: 0, value: 2, segment: "a"), .init(time: 2, value: 3, segment: "a"),
        ])
        #expect(geometry.segments.count == 1)
        #expect(geometry.value(at: 0) == 2)
    }

    @Test func regularSamplingUsesOneCycleBufferAndLinearFinitePlans() throws {
        var scheduler = ChartPlaybackScheduler()
        for index in 0..<30 {
            let now = Double(index * 2 + 1_000)
            let submitted = scheduler.submit(now: now, lastSample: now, interval: 2)
            let plan = try #require(submitted)
            #expect((1...1.25).contains(plan.speed))
            #expect(plan.end >= plan.start)
            #expect(plan.duration <= 2.5)
            #expect(plan.revealedTime(at: 100) <= now)
            #expect(abs(plan.time(at: plan.duration / 2) - (plan.start + plan.end) / 2) < 1e-9)
        }
        #expect(scheduler.estimatedInterval == 2)
        #expect((2.15...2.6).contains(scheduler.delay))
    }

    @Test func jitterAndEarlyArrivalsNeverReverseOrExtrapolate() throws {
        var scheduler = ChartPlaybackScheduler()
        var previous: ChartPlaybackPlan?
        var previousArrival = 0.0
        for index in 0..<40 {
            let sample = Double(index * 2 + 1_000)
            let arrival = sample + [0.0, 0.3, 0.0, -0.3][index % 4]
            let expectedStart = previous.map { $0.time(at: arrival - previousArrival) }
            let submitted = scheduler.submit(now: arrival, lastSample: sample, interval: 2)
            let plan = try #require(submitted)
            #expect((1...1.25).contains(plan.speed))
            if !plan.reanchors, let expectedStart {
                #expect(abs(plan.start - expectedStart) < 1e-9)
            }
            for elapsed in [0.0, plan.duration / 2, plan.duration, 100] {
                #expect(plan.revealedTime(at: elapsed) <= sample)
            }
            previous = plan
            previousArrival = arrival
        }
        #expect(scheduler.jitterMargin >= 0.29)
        #expect(scheduler.jitterMargin <= 0.6)
    }

    @Test func lateArrivalCatchesUpWithinSpeedCapAndLongDebtReanchors() throws {
        var scheduler = ChartPlaybackScheduler()
        _ = scheduler.submit(now: 1_000, lastSample: 1_000, interval: 2)
        let lateSubmission = scheduler.submit(now: 1_002.3, lastSample: 1_002, interval: 2)
        let slightlyLate = try #require(lateSubmission)
        #expect((1...1.25).contains(slightlyLate.speed))
        #expect(!slightlyLate.reanchors)
        let overdueSubmission = scheduler.submit(now: 1_007.3, lastSample: 1_004, interval: 2)
        let veryLate = try #require(overdueSubmission)
        #expect(veryLate.reanchors)
        #expect(veryLate.start == 1_007.3 - veryLate.delay)
        #expect(veryLate.revealedTime(at: 1_000) == 1_004)
        let wakeSubmission = scheduler.submit(now: 1_067.3, lastSample: 1_067.3, interval: 2)
        let wake = try #require(wakeSubmission)
        #expect(wake.reanchors)
        #expect(wake.duration <= wake.delay + 0.01)
    }

    @Test func intervalChangesReseedAndVisibilityRestoresWithoutCatchup() throws {
        var scheduler = ChartPlaybackScheduler()
        for index in 0..<5 {
            _ = scheduler.submit(now: Double(index * 2), lastSample: Double(index * 2), interval: 2)
        }
        let changedSubmission = scheduler.submit(now: 13, lastSample: 13, interval: 5)
        let changed = try #require(changedSubmission)
        #expect(scheduler.estimatedInterval == 5)
        #expect(changed.delay == 5.5)
        #expect(changed.reanchors)
        let inactiveSubmission = scheduler.submit(
            now: 20, lastSample: 20, interval: 5, active: false)
        #expect(inactiveSubmission == nil)
        #expect(scheduler.plan == nil)
        #expect(scheduler.displayedTime(at: 50) == nil)
        let resumedSubmission = scheduler.submit(now: 100, lastSample: 100, interval: 5)
        let resumed = try #require(resumedSubmission)
        #expect(resumed.reanchors)
        #expect(resumed.start == 100 - resumed.delay)
    }

    @Test func reducedMotionAndStaticCaptureAreAtomicFinalSamples() throws {
        for reduced in [true, false] {
            var scheduler = ChartPlaybackScheduler()
            let submitted = scheduler.submit(
                now: 1_000, lastSample: 999, interval: 2,
                reduceMotion: reduced, finalSample: !reduced)
            let plan = try #require(submitted)
            #expect(!plan.animates)
            #expect(plan.duration == 0)
            #expect(plan.start == 999 && plan.end == 999)
            #expect(plan.revealedTime(at: 0) == 999)
        }
    }

    @Test @MainActor func hiddenSurfaceRemovesAllAnimationsIncludingMasks() throws {
        _ = NSApplication.shared
        let view = ChartPlaybackView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        configure(view, active: true)
        let root = try #require(view.layer)
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = 30
        root.add(animation, forKey: "inspectionRoot")
        let viewport = try #require(root.sublayers?.first)
        let plotClip = try #require(viewport.sublayers?.first)
        let mask = try #require(plotClip.mask)
        mask.add(animation, forKey: "inspectionMask")
        #expect(view.playbackAnimationKeys.contains("inspectionRoot"))
        #expect(view.playbackAnimationKeys.contains("inspectionMask"))
        configure(view, active: false)
        #expect(view.playbackAnimationKeys.isEmpty)
        configure(view, active: false)
        #expect(view.playbackAnimationKeys.isEmpty)
        configure(view, active: true, reduced: true)
        #expect(view.playbackAnimationKeys.isEmpty)
        #expect(view.playbackDisplayTime == 1_002)
    }

    @Test @MainActor func offscreenSurfaceRendersFinalSampleAndFirstPointWithoutAnimation() {
        _ = NSApplication.shared
        let view = ChartPlaybackView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        configure(view, active: true)
        #expect(view.playbackDisplayTime == 1_002)
        #expect(view.playbackAnimationKeys.isEmpty)
        view.stop()
        #expect(view.playbackAnimationKeys.isEmpty)
    }
    /// Opt-in because this deliberately orders a real native window. No app/hardware is launched.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HALCYON_CHART_WINDOW_TESTS"] == "1"))
    @MainActor func nativeWindowRendererStopsWhenInactiveAndReducedMotionNeverSubmits() throws {
        let app = NSApplication.shared
        let previousPolicy = app.activationPolicy()
        try #require(app.setActivationPolicy(.accessory))
        app.finishLaunching()
        defer { _ = app.setActivationPolicy(previousPolicy) }
        let view = ChartPlaybackView(frame: CGRect(x: 0, y: 0, width: 320, height: 120))
        let window = NSWindow(
            contentRect: CGRect(x: 40, y: 40, width: 320, height: 120),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Keep this opt-in probe observable without activating over the user's app.
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = view
        defer {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        window.orderFront(nil)
        window.displayIfNeeded()
        let visibilityDeadline = Date().addingTimeInterval(1)
        while !window.occlusionState.contains(.visible), Date() < visibilityDeadline {
            if let event = app.nextEvent(
                matching: .any, until: Date().addingTimeInterval(0.01),
                inMode: .default, dequeue: true)
            {
                app.sendEvent(event)
            }
            app.updateWindows()
        }
        try #require(
            window.occlusionState.contains(.visible),
            "ordered: \(window.isVisible), active Space: \(window.isOnActiveSpace), app hidden: \(app.isHidden), app running: \(app.isRunning)"
        )
        let end = Date()
        let times = [end.addingTimeInterval(-4), end.addingTimeInterval(-2), end]
        let lines = [
            ChartPlaybackLine(
                id: "native",
                samples: times.enumerated().map {
                    .init(
                        time: $0.element.timeIntervalSinceReferenceDate,
                        value: [30.0, 55, 40][$0.offset], segment: "native")
                }, color: .systemBlue, dashed: false)
        ]
        view.configure(
            lines: lines, domain: end.addingTimeInterval(-60)...end,
            range: 0...100, interval: 2, active: true, reduceMotion: false,
            finalSample: false, fitsDataSpan: false, lineWidth: 1.75,
            scanX: nil, scanColor: .clear, onHover: nil)
        CATransaction.flush()
        #expect(view.playbackAnimationKeys.contains("timePlayback"))
        #expect(view.playbackAnimationKeys.contains("endpointPlayback"))
        view.configure(
            lines: lines, domain: end.addingTimeInterval(-60)...end,
            range: 0...100, interval: 2, active: false, reduceMotion: false,
            finalSample: false, fitsDataSpan: false, lineWidth: 1.75,
            scanX: nil, scanColor: .clear, onHover: nil)
        #expect(view.playbackAnimationKeys.isEmpty)
        view.configure(
            lines: lines, domain: end.addingTimeInterval(-60)...end,
            range: 0...100, interval: 2, active: true, reduceMotion: true,
            finalSample: false, fitsDataSpan: false, lineWidth: 1.75,
            scanX: nil, scanColor: .clear, onHover: nil)
        #expect(view.playbackAnimationKeys.isEmpty)
        window.orderOut(nil)
        NotificationCenter.default.post(
            name: NSWindow.didChangeOcclusionStateNotification, object: window)
        #expect(view.playbackAnimationKeys.isEmpty)
    }

    private func coefficientBits<C: Collection>(_ segments: C) -> [UInt64]
    where C.Element == ChartPlaybackSegment {
        segments.flatMap {
            [$0.curve.start, $0.curve.end, $0.curve.y0, $0.curve.y1, $0.curve.left, $0.curve.right]
                .map(\.bitPattern)
        }
    }

    @MainActor private func configure(
        _ view: ChartPlaybackView, active: Bool, reduced: Bool = false
    ) {
        view.configure(
            lines: [
                .init(
                    id: "a",
                    samples: [
                        .init(time: 1_000, value: 20, segment: "a"),
                        .init(time: 1_002, value: 30, segment: "a"),
                    ], color: .systemBlue, dashed: false)
            ],
            domain: Date(
                timeIntervalSinceReferenceDate: 942)...Date(timeIntervalSinceReferenceDate: 1_002),
            range: 0...100, interval: 2, active: active, reduceMotion: reduced,
            finalSample: false, fitsDataSpan: false, lineWidth: 1.75,
            scanX: nil, scanColor: .clear, onHover: nil)
    }
}
