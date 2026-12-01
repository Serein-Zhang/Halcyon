import Testing

@testable import HalcyonUI

@Suite struct ChartScrollClockTests {
    @Test func regularArrivalsKeepClockContinuousAndConvergeLag() throws {
        var scheduler = ChartPlaybackScheduler()
        var previous: ChartPlaybackPlan?

        for index in 0..<30 {
            let sample = 1_000 + Double(index * 2)
            let now = sample + 0.02
            let submitted = scheduler.submit(now: now, lastSample: sample, interval: 2)
            let plan = try #require(submitted)
            if let previous {
                #expect(abs(plan.time(at: now) - previous.time(at: now)) < 1e-9)
            }
            if index >= 8 { #expect(abs(plan.speed - 1) < 1e-9) }
            if index < 29 {
                let nextArrival = sample + 2 + 0.02
                #expect(plan.endsAt > nextArrival)
            }
            previous = plan
        }

        #expect(abs(scheduler.lag - 2.12) < 0.05)
    }

    @Test func irregularArrivalsStayContinuousWithoutReanchoring() throws {
        var scheduler = ChartPlaybackScheduler()
        var previous: ChartPlaybackPlan?
        let delays = [0.0, 0.35, 0.7, 1.0]

        for index in 0..<40 {
            let sample = 1_000 + Double(index * 2)
            let now = sample + delays[index % delays.count]
            let submitted = scheduler.submit(now: now, lastSample: sample, interval: 2)
            let plan = try #require(submitted)
            if let previous {
                #expect(!plan.reanchors)
                #expect(abs(plan.time(at: now) - previous.time(at: now)) < 1e-9)
            }
            #expect((0.8...1.25).contains(plan.speed))
            if index < 39 {
                let nextArrival = sample + 2 + delays[(index + 1) % delays.count]
                #expect(plan.endsAt > nextArrival)
            }
            previous = plan
        }

        #expect(scheduler.lag <= 3.2)
    }

    @Test func oneCycleLateArrivalsAdaptLagWithoutPauses() throws {
        var scheduler = ChartPlaybackScheduler()
        var previous: ChartPlaybackPlan?

        for index in 0..<12 {
            let sample = 1_000 + Double(index * 2)
            let now = sample + 2
            let submitted = scheduler.submit(now: now, lastSample: sample, interval: 2)
            let plan = try #require(submitted)
            if let previous {
                #expect(!plan.reanchors)
                #expect(abs(plan.time(at: now) - previous.time(at: now)) < 1e-9)
            }
            if index < 11 { #expect(plan.endsAt > now + 2) }
            previous = plan
        }

        #expect(abs(scheduler.lag - 4.1) < 0.05)
    }

    @Test func planStopsAtTwoEstimatedCyclesAfterTheLastSample() throws {
        var scheduler = ChartPlaybackScheduler()
        var plan: ChartPlaybackPlan?
        for index in 0..<8 {
            let sample = 1_000 + Double(index * 2)
            plan = scheduler.submit(now: sample + 0.02, lastSample: sample, interval: 2)
        }
        let lastPlan = try #require(plan)

        #expect(lastPlan.stop == lastPlan.lastSample + 2 * scheduler.estimatedInterval)
        #expect(lastPlan.time(at: lastPlan.endsAt + 1_000) == lastPlan.stop)
    }

    @Test func longGapReanchorsToTheCurrentLaggedWallClock() throws {
        var scheduler = ChartPlaybackScheduler()
        _ = scheduler.submit(now: 1_000, lastSample: 1_000, interval: 2)

        let now = 1_012.0
        let submitted = scheduler.submit(now: now, lastSample: 1_002, interval: 2)
        let plan = try #require(submitted)

        #expect(plan.reanchors)
        #expect(plan.start == now - scheduler.lag)
    }

    @Test func reducedMotionAndFinalSamplesAreAtomic() throws {
        for (reduceMotion, finalSample) in [(true, false), (false, true)] {
            var scheduler = ChartPlaybackScheduler()
            let sample = 999.0
            let submitted = scheduler.submit(
                now: 1_000, lastSample: sample, interval: 2,
                reduceMotion: reduceMotion, finalSample: finalSample)
            let plan = try #require(submitted)

            #expect(plan.start == sample)
            #expect(plan.stop == sample)
            #expect(!plan.animates)
            #expect(plan.time(at: 0) == sample)
            #expect(plan.time(at: 2_000) == sample)
        }
    }

    @Test func changingSamplingIntervalReseedsLagAndReanchors() throws {
        var scheduler = ChartPlaybackScheduler()
        _ = scheduler.submit(now: 1_000, lastSample: 1_000, interval: 2)

        let now = 1_005.0
        let submitted = scheduler.submit(now: now, lastSample: 1_002, interval: 5)
        let plan = try #require(submitted)

        #expect(scheduler.lag == 5.5)
        #expect(plan.lag == 5.5)
        #expect(plan.reanchors)
        #expect(plan.start == now - scheduler.lag)
    }

    @Test func oneMissedSampleNeitherStretchesLagNorStallsTheClock() throws {
        var scheduler = ChartPlaybackScheduler()
        var previous: ChartPlaybackPlan?
        // Regular 2 s cadence with one dropped sample at 1_010.
        let samples = (0..<16).map { 1_000 + Double($0 * 2) }.filter { $0 != 1_010 }
        for sample in samples {
            let now = sample + 0.02
            let submitted = scheduler.submit(now: now, lastSample: sample, interval: 2)
            let plan = try #require(submitted)
            if let previous {
                #expect(!plan.reanchors)
                #expect(abs(plan.time(at: now) - previous.time(at: now)) < 1e-9)
                #expect(previous.endsAt > now)
            }
            previous = plan
        }
        #expect(abs(scheduler.estimatedInterval - 2) < 1e-9)
        #expect(abs(scheduler.lag - 2.12) < 0.01)
    }

    @Test func frameRateIsCappedAndHasAMinimum() {
        #expect(ChartPlaybackPlan.frameRate(pixelsPerSecond: 2) == 12)
        #expect(ChartPlaybackPlan.frameRate(pixelsPerSecond: 8) == 30)
        #expect(ChartPlaybackPlan.frameRate(pixelsPerSecond: 100) == 30)
    }
}
