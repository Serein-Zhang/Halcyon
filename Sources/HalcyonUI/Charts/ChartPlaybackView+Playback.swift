import AppKit
import QuartzCore
import SwiftUI

extension ChartPlaybackView {

    func rebuild(animate: Bool, reanchor: Bool, axisChanged: Bool = false) {
        guard bounds.width > 12, bounds.height > 12 else { return }
        let visible = isSurfaceVisible
        let firstDisplayedTime: Double?
        if visible, !wasPresented, scheduler.plan?.animates == true,
           let epoch, let drawnWidth {
            let previous = scroll.presentation()?.transform ?? scroll.transform
            let scale = baseScale * previous.m11
            firstDisplayedTime = scale > 0 ? epoch + (drawnWidth - 6 - previous.m41) / scale : nil
        } else {
            firstDisplayedTime = nil
        }
        if visible {
            wasPresented = true
            previouslyVisible = true
        }
        let now = Date.timeIntervalSinceReferenceDate
        guard lines.contains(where: { !$0.samples.isEmpty }) else { stop(); return }
        let newest = domain.upperBound.timeIntervalSinceReferenceDate
        let span = max(1e-6, domain.upperBound.timeIntervalSince(domain.lowerBound))
        let pps = Double(bounds.width - 12) / span
        if epoch == nil || abs((newest - epoch!) * baseScale) > 100_000 {
            epoch = domain.lowerBound.timeIntervalSinceReferenceDate
            baseScale = pps
        }
        let singleSample = lines.allSatisfy { $0.samples.count < 2 }
        // Before a live surface becomes visible, render its lagged starting position rather
        // than briefly showing the newest sample and jumping backwards on first presentation.
        let initializingPlayback = active && window != nil && !wasPresented && !animate
            && !reduceMotion && !finalSample && !singleSample
        if reanchor { scheduler.suspend() }
        let sampleEvent = newest != lastSubmittedSample || reanchor
        let plan: ChartPlaybackPlan
        if sampleEvent || scheduler.plan == nil || !animate {
            guard let next = scheduler.submit(now: now, lastSample: newest, interval: interval,
                                               reduceMotion: (!animate && !initializingPlayback) || singleSample,
                                               finalSample: finalSample, currentTime: firstDisplayedTime) else { return }
            plan = next
        } else if let current = scheduler.plan {
            plan = current
        } else { return }
        lastSubmittedSample = newest
        let oldScrollTransform = scroll.presentation()?.transform
            ?? (firstDisplayedTime == nil ? nil : scroll.transform)
        let presentedTime = plan.reanchors ? nil : (firstDisplayedTime ?? presentationTime())
        let oldRange = animate && axisChanged ? drawnRange : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        viewport.frame = bounds
        plotClip.frame = bounds
        scroll.bounds = bounds
        scroll.position = .zero
        clip.path = CGPath(rect: bounds.insetBy(dx: 6, dy: 0), transform: nil)
        drawnWidth = bounds.width
        let ids = Set(lines.map(\.id))
        let removed = traces.keys.filter { !ids.contains($0) }
        for id in removed {
            guard let trace = traces.removeValue(forKey: id) else { continue }
            if animate {
                retiring.append(trace)
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = trace.root.presentation()?.opacity ?? 1
                fade.toValue = 0
                fade.duration = 0.2
                trace.root.opacity = 0
                trace.endpoint.opacity = 0
                trace.root.add(fade, forKey: "seriesFade")
                trace.endpoint.add(fade, forKey: "seriesFade")
            } else { trace.root.removeFromSuperlayer(); trace.endpoint.removeFromSuperlayer() }
        }
        for line in lines {
            let inserted = traces[line.id] == nil
            let trace = traces[line.id] ?? Trace()
            if inserted {
                traces[line.id] = trace
                scroll.addSublayer(trace.root)
                viewport.insertSublayer(trace.endpoint, below: scan)
            }
            let input = playbackSamples(line.samples)
            let changed = trace.input != input
            if changed { trace.geometry.update(input); trace.input = input }
            let segments = trace.geometry.segments[...]
            let startTime = presentedTime ?? plan.time(at: now)
            let tailStart = segments.lastIndex {
                $0.curve.start <= min(startTime, plan.time(at: now))
            } ?? segments.startIndex
            let tailStartTime = tailStart < segments.endIndex ? segments[tailStart].curve.start : nil
            let needsPathUpdate = changed || trace.drawnRange != range
                || trace.drawnSize != bounds.size || trace.drawnEpoch != epoch
                || trace.drawnScale != baseScale || trace.hasColorMask != (line.coloring != nil)
                || trace.drawnTailStart != tailStartTime
            let prefix = segments[..<tailStart]
            let history = prefix.dropLast()
            let settling = prefix.suffix(1)
            let reveal = segments[tailStart...]
            let reshaping: CurveReshape?
            if animate, changed, let reshaped = trace.geometry.reshaped, segments.count >= 2,
               !axisChanged, !plan.reanchors {
                let index = segments.index(segments.endIndex, offsetBy: -2)
                reshaping = segments[index].curve == reshaped.after ? (index, reshaped.before) : nil
            } else {
                reshaping = nil
            }
            setFill(trace, segments: segments, morphFrom: oldRange,
                    reshaping: reshaping, updatePath: needsPathUpdate)
            setBand(trace.history, segments: history, dashed: line.dashed,
                    morphFrom: oldRange, reshaping: reshaping.flatMap {
                        history.indices.contains($0.index) ? $0 : nil
                    }, updatePath: needsPathUpdate, reusePresentation: trace.drawnTailStart == tailStartTime)
            setBand(trace.settling, segments: settling, dashed: line.dashed,
                    morphFrom: oldRange, reshaping: reshaping.flatMap {
                        settling.indices.contains($0.index) ? $0 : nil
                    }, updatePath: needsPathUpdate, reusePresentation: trace.drawnTailStart == tailStartTime)
            setReveal(trace.reveal, segments: reveal, dashed: line.dashed, plan: plan,
                      now: now, startTime: startTime, axisRange: oldRange,
                      reshaping: reshaping, animate: animate)
            if line.coloring != nil {
                setColorMask(trace, segments: segments, dashed: line.dashed,
                             morphFrom: oldRange, reshaping: reshaping,
                             updatePath: needsPathUpdate)
            }
            trace.drawnRange = range
            trace.drawnSize = bounds.size
            trace.drawnEpoch = epoch
            trace.drawnScale = baseScale
            trace.drawnTailStart = tailStartTime
            trace.hasColorMask = line.coloring != nil
            if inserted && animate {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.2
                trace.root.add(fade, forKey: "seriesFade")
            }
        }
        updatePalette(morphFrom: oldRange, animating: animate && !plan.reanchors)
        for line in lines {
            guard let trace = traces[line.id] else { continue }
            let priorPosition = plan.reanchors ? nil
                : (trace.endpoint.presentation()?.position
                    ?? (firstDisplayedTime == nil ? nil : trace.endpoint.position))
            setEndpoint(
                trace, plan: plan, animate: animate, now: now, axisRange: oldRange,
                priorPosition: priorPosition, coloring: line.coloring,
                fallbackColor: line.color)
        }
        func transformAtWall(_ wall: Double) -> CATransform3D {
            let right = plan.time(at: wall)
            return transform(right: right, pixelsPerSecond: pixelsPerSecond(at: right))
        }
        let endsAt = plan.endsAt
        let target = transformAtWall(animate ? endsAt : now)
        scroll.transform = target
        scroll.removeAnimation(forKey: "timePlayback")
        if animate && now < endsAt {
            var wallTimes = [now]
            if now + 0.25 < endsAt { wallTimes.append(now + 0.25) }
            if plan.convergedAt > now && plan.convergedAt < endsAt {
                wallTimes.append(plan.convergedAt)
            }
            if fitsDataSpan {
                var sampleTime = now + 0.25
                while sampleTime < endsAt {
                    wallTimes.append(sampleTime)
                    sampleTime += 0.25
                }
            }
            wallTimes.append(endsAt)
            var uniqueWallTimes: [Double] = []
            uniqueWallTimes.reserveCapacity(wallTimes.count)
            wallTimes.sort()
            for wall in wallTimes where uniqueWallTimes.last != wall {
                uniqueWallTimes.append(wall)
            }
            let duration = endsAt - now
            let fps = ChartPlaybackPlan.frameRate(
                pixelsPerSecond: pixelsPerSecond(at: plan.time(at: now)),
                isKeyWindow: window?.isKeyWindow == true)
            let motion = CAKeyframeAnimation(keyPath: "transform")
            motion.values = uniqueWallTimes.enumerated().map { index, wall in
                let value = index == 0 && !plan.reanchors
                    ? oldScrollTransform ?? transformAtWall(wall)
                    : transformAtWall(wall)
                return NSValue(caTransform3D: value)
            }
            motion.keyTimes = uniqueWallTimes.map { NSNumber(value: ($0 - now) / duration) }
            motion.calculationMode = .linear
            motion.duration = duration
            motion.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: fps, preferred: fps)
            scroll.add(motion, forKey: "timePlayback")
        }
        CATransaction.commit()
        drawnRange = range
        if !retiring.isEmpty { retireAfterFade() }
        updateScan()
        if sampleEvent { notifyHover() }
    }

    /// Pixel-bucketed min/max sampling that keeps eight left pre-roll samples and segment ends.
    func playbackSamples(_ samples: [ChartPlaybackSample]) -> [ChartPlaybackSample] {
        let bucketCount = max(1, Int(ceil(bounds.width)))
        let lower = domain.lowerBound.timeIntervalSinceReferenceDate
        let prerollEnd = samples.firstIndex { $0.time >= lower } ?? samples.endIndex
        let prerollStart = max(0, prerollEnd - 8)
        guard samples.count > bucketCount * 4 || prerollStart > 0 else { return samples }
        let span = domain.upperBound.timeIntervalSince(domain.lowerBound)
        guard span.isFinite, span > 0 else { return samples }

        func bucket(for sample: ChartPlaybackSample) -> Int {
            let fraction = (sample.time - lower) / span
            return min(bucketCount - 1, max(0, Int(floor(fraction * Double(bucketCount)))))
        }

        var result: [ChartPlaybackSample] = []
        result.reserveCapacity(min(samples.count, bucketCount * 4 + 8))
        result.append(contentsOf: samples[prerollStart..<prerollEnd])
        var start = prerollEnd
        while start < samples.count {
            let segment = samples[start].segment
            let pixel = bucket(for: samples[start])
            var end = start + 1
            var minimum = start
            var maximum = start
            while end < samples.count,
                  samples[end].segment == segment, bucket(for: samples[end]) == pixel {
                if samples[end].value < samples[minimum].value { minimum = end }
                if samples[end].value > samples[maximum].value { maximum = end }
                end += 1
            }
            if end - start <= 4 {
                result.append(contentsOf: samples[start..<end])
            } else {
                var previous = -1
                let firstExtreme = min(minimum, maximum)
                let secondExtreme = max(minimum, maximum)
                if start != previous {
                    result.append(samples[start])
                    previous = start
                }
                if firstExtreme != previous {
                    result.append(samples[firstExtreme])
                    previous = firstExtreme
                }
                if secondExtreme != previous {
                    result.append(samples[secondExtreme])
                    previous = secondExtreme
                }
                if end - 1 != previous { result.append(samples[end - 1]) }
            }
            start = end
        }
        return result
    }

    private func retireAfterFade() {
        for trace in retiring where trace.retirementWork == nil {
            let work = DispatchWorkItem { [weak self, weak trace] in
                MainActor.assumeIsolated {
                    guard let self, let trace else { return }
                    trace.root.removeFromSuperlayer()
                    trace.endpoint.removeFromSuperlayer()
                    trace.retirementWork = nil
                    self.retiring.removeAll { $0 === trace }
                }
            }
            trace.retirementWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.21, execute: work)
        }
    }

    private func transform(right: Double, pixelsPerSecond: Double) -> CATransform3D {
        var value = CATransform3DIdentity
        value.m11 = pixelsPerSecond / baseScale
        value.m41 = bounds.width - 6 - (right - (epoch ?? right)) * pixelsPerSecond
        return value
    }

    func presentationTime() -> Double? {
        guard let epoch, bounds.width > 12 else { return nil }
        if scroll.presentation() == nil, scroll.animation(forKey: "timePlayback") != nil,
           scheduler.plan?.animates == true {
            return scheduler.displayedTime(at: Date.timeIntervalSinceReferenceDate)
        }
        let transform = scroll.presentation()?.transform ?? scroll.transform
        let scale = baseScale * transform.m11
        guard scale > 0 else { return nil }
        return epoch + ((drawnWidth ?? bounds.width) - 6 - transform.m41) / scale
    }

    func point(time: Double, value: Double, in axis: ClosedRange<Double>? = nil) -> CGPoint {
        let range = axis ?? self.range
        let ySpan = max(1e-12, range.upperBound - range.lowerBound)
        return CGPoint(x: (time - (epoch ?? time)) * baseScale,
                       y: 6 + (range.upperBound - value) / ySpan * (bounds.height - 12))
    }

    func path(_ segments: ArraySlice<ChartPlaybackSegment>, area: Bool, in axis: ClosedRange<Double>? = nil,
              reshaping: CurveReshape? = nil) -> CGPath {
        let path = CGMutablePath()
        var previous: ChartPlaybackSegment?
        var areaStart: CGPoint?
        var areaEnd: CGPoint?
        func closeArea() {
            if area, let start = areaStart, let end = areaEnd {
                path.addLine(to: CGPoint(x: end.x, y: bounds.height - 6))
                path.addLine(to: CGPoint(x: start.x, y: bounds.height - 6))
                path.closeSubpath()
            }
        }
        for index in segments.indices {
            var segment = segments[index]
            if let reshaping, index == reshaping.index { segment.curve = reshaping.curve }
            let curve = segment.curve
            let start = point(time: curve.start, value: curve.y0, in: axis)
            let end = point(time: curve.end, value: curve.y1, in: axis)
            if previous?.segment != segment.segment || previous?.curve.end != curve.start {
                closeArea()
                path.move(to: start)
                areaStart = start
            }
            path.addCurve(to: end,
                          control1: point(time: curve.start + curve.duration / 3,
                                          value: curve.y0 + curve.left * curve.duration / 3, in: axis),
                          control2: point(time: curve.end - curve.duration / 3,
                                          value: curve.y1 - curve.right * curve.duration / 3, in: axis))
            areaEnd = end
            previous = segment
        }
        closeArea()
        return path
    }

}
