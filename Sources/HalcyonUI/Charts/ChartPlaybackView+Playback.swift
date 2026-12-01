import AppKit
import QuartzCore
import SwiftUI

extension ChartPlaybackView {

    func rebuild(animate: Bool, reanchor: Bool, axisChanged: Bool = false) {
        guard bounds.width > 12, bounds.height > 12 else { return }
        if isSurfaceVisible { wasPresented = true }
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
        if reanchor { scheduler.suspend() }
        let sampleEvent = newest != lastSubmittedSample || reanchor
        let plan: ChartPlaybackPlan
        if sampleEvent || scheduler.plan == nil || !animate {
            guard let next = scheduler.submit(now: now, lastSample: newest, interval: interval,
                                               reduceMotion: !animate || singleSample,
                                               finalSample: finalSample) else { return }
            plan = next
        } else if let current = scheduler.plan {
            plan = current
        } else { return }
        lastSubmittedSample = newest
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
            let changed = trace.input != line.samples
            if changed { trace.geometry.update(line.samples); trace.input = line.samples }
            let segments = trace.geometry.segments[...]
            let history = segments.dropLast(2)
            let settling = segments.suffix(2).dropLast()
            let reveal = segments.suffix(1)
            let oldRange = animate && axisChanged ? drawnRange : nil
            let reshaping: CurveReshape?
            if animate, changed, let reshaped = trace.geometry.reshaped, let index = settling.indices.first,
               settling[index].curve == reshaped.after, !axisChanged, !plan.reanchors {
                reshaping = (index, reshaped.before)
            } else {
                reshaping = nil
            }
            setFill(trace, segments: segments, morphFrom: oldRange, reshaping: reshaping)
            setBand(trace.history, segments: history, dashed: line.dashed, morphFrom: oldRange)
            setBand(trace.settling, segments: settling, dashed: line.dashed,
                    morphFrom: oldRange, reshaping: reshaping)
            setBand(trace.reveal, segments: reveal, dashed: line.dashed, morphFrom: oldRange)
            if inserted && animate {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.2
                trace.root.add(fade, forKey: "seriesFade")
            }
            setEndpoint(trace, plan: plan, animate: animate, now: now, axisRange: oldRange)
        }
        updatePalette()
        func transformAtWall(_ wall: Double) -> CATransform3D {
            let right = plan.time(at: wall)
            return transform(right: right, pixelsPerSecond: pixelsPerSecond(at: right))
        }
        let endsAt = plan.endsAt
        let target = transformAtWall(endsAt)
        scroll.transform = target
        scroll.removeAnimation(forKey: "timePlayback")
        if animate && now < endsAt {
            var wallTimes = [now]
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
            for wall in wallTimes where uniqueWallTimes.last != wall {
                uniqueWallTimes.append(wall)
            }
            let duration = endsAt - now
            let fps = ChartPlaybackPlan.frameRate(
                pixelsPerSecond: pixelsPerSecond(at: plan.time(at: now)))
            let motion = CAKeyframeAnimation(keyPath: "transform")
            motion.values = uniqueWallTimes.map { NSValue(caTransform3D: transformAtWall($0)) }
            motion.keyTimes = uniqueWallTimes.map { NSNumber(value: ($0 - now) / duration) }
            motion.calculationMode = .linear
            motion.duration = duration
            motion.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: fps, preferred: fps)
            scroll.add(motion, forKey: "timePlayback")
        }
        CATransaction.commit()
        drawnRange = range
        if !retiring.isEmpty { retireAfterFade() }
        updateScan()
        if sampleEvent { notifyHover() }
    }

    private func retireAfterFade() {
        pendingRetirement?.cancel()
        // One finite cleanup per series switch, never a repeating/frame callback.
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                for trace in self.retiring { trace.root.removeFromSuperlayer(); trace.endpoint.removeFromSuperlayer() }
                self.retiring = []
            }
        }
        pendingRetirement = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.21, execute: work)
    }

    private func transform(right: Double, pixelsPerSecond: Double) -> CATransform3D {
        var value = CATransform3DIdentity
        value.m11 = pixelsPerSecond / baseScale
        value.m41 = bounds.width - 6 - (right - (epoch ?? right)) * pixelsPerSecond
        return value
    }

    func presentationTime() -> Double? {
        guard let epoch, bounds.width > 12 else { return nil }
        if scroll.presentation() == nil, scheduler.plan?.animates == true {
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
