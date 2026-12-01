import AppKit
import QuartzCore
import SwiftUI

extension ChartPlaybackView {

    func setBand(_ stroke: CAShapeLayer, segments: ArraySlice<ChartPlaybackSegment>, dashed: Bool,
                 morphFrom oldRange: ClosedRange<Double>?, reshaping: CurveReshape? = nil) {
        stroke.lineWidth = lineWidth
        stroke.lineDashPattern = dashed ? [4, 3] : nil
        setPath(stroke, segments: segments, area: false, morphFrom: oldRange, reshaping: reshaping)
    }

    func setFill(_ trace: Trace, segments: ArraySlice<ChartPlaybackSegment>,
                 morphFrom oldRange: ClosedRange<Double>?, reshaping: CurveReshape?) {
        let xStart = segments.first.map { point(time: $0.curve.start, value: 0).x } ?? 0
        let xEnd = segments.last.map { point(time: $0.curve.end, value: 0).x } ?? 0
        // One mask spans the whole trace; adjacent playback bands never form fill edges.
        trace.gradient.frame = CGRect(x: xStart, y: 0, width: max(1, xEnd - xStart), height: bounds.height)
        trace.mask.position = CGPoint(x: -xStart, y: 0)
        setPath(trace.mask, segments: segments, area: true, morphFrom: oldRange, reshaping: reshaping)
    }

    private func setPath(_ layer: CAShapeLayer, segments: ArraySlice<ChartPlaybackSegment>, area: Bool,
                         morphFrom oldRange: ClosedRange<Double>?, reshaping: CurveReshape?) {
        let target = path(segments, area: area)
        layer.path = target
        if let oldRange {
            animatePath(layer, from: path(segments, area: area, in: oldRange), to: target, duration: 0.25)
        } else if let reshaping {
            animatePath(layer, from: path(segments, area: area, reshaping: reshaping), to: target, duration: 0.35)
        }
    }

    private func animatePath(_ layer: CAShapeLayer, from: CGPath, to: CGPath, duration: Double) {
        guard !to.isEmpty, elementTypes(from) == elementTypes(to) else { return }
        let animation = CABasicAnimation(keyPath: "path")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "geometry")
    }

    private func elementTypes(_ path: CGPath) -> [CGPathElementType] {
        var result: [CGPathElementType] = []
        path.applyWithBlock { result.append($0.pointee.type) }
        return result
    }

    func setEndpoint(_ trace: Trace, plan: ChartPlaybackPlan, animate: Bool,
                     now: Double, axisRange: ClosedRange<Double>?) {
        func location(at wall: Double) -> CGPoint? {
            let right = plan.time(at: wall)
            let visibleTime = min(right, plan.lastSample)
            guard let sample = trace.geometry.samples.last(where: { $0.time <= visibleTime })
                ?? (trace.geometry.samples.count == 1 ? trace.geometry.samples.first : nil) else { return nil }
            let value = trace.geometry.value(at: visibleTime) ?? sample.value
            let currentY = point(time: visibleTime, value: value).y
            let y: CGFloat
            if let axisRange {
                let oldY = point(time: visibleTime, value: value, in: axisRange).y
                let progress = min(1, max(0, (wall - now) / 0.25))
                let eased = 1 - (1 - progress) * (1 - progress)
                y = oldY + (currentY - oldY) * CGFloat(eased)
            } else {
                y = currentY
            }
            let x = bounds.width - 6
                - CGFloat((right - visibleTime) * pixelsPerSecond(at: right))
            return CGPoint(x: x, y: y)
        }

        trace.endpoint.removeAnimation(forKey: "endpointPlayback")
        guard let final = location(at: plan.endsAt) else { trace.endpoint.opacity = 0; return }
        trace.endpoint.opacity = 1
        trace.endpoint.position = final
        guard animate && plan.animates && plan.endsAt > now else { return }
        let duration = plan.endsAt - now
        let step = max(1 / 20, duration / 128)
        let count = max(1, Int(ceil(duration / step)))
        var positions: [NSValue] = []
        var keyTimes: [NSNumber] = []
        for index in 0...count {
            let fraction = Double(index) / Double(count)
            let wall = now + duration * fraction
            positions.append(NSValue(point: location(at: wall) ?? final))
            keyTimes.append(NSNumber(value: fraction))
        }
        let fps = ChartPlaybackPlan.frameRate(
            pixelsPerSecond: pixelsPerSecond(at: plan.time(at: now)))
        let animation = CAKeyframeAnimation(keyPath: "position")
        animation.values = positions
        animation.keyTimes = keyTimes
        animation.duration = duration
        animation.calculationMode = .linear
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: fps, preferred: fps)
        trace.endpoint.add(animation, forKey: "endpointPlayback")
    }

    func updatePalette() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for line in lines {
            guard let trace = traces[line.id] else { continue }
            let color = line.color.cgColor
            trace.history.strokeColor = color
            trace.settling.strokeColor = color
            trace.reveal.strokeColor = color
            trace.gradient.colors = [
                line.color.withAlphaComponent(0.22).cgColor, line.color.withAlphaComponent(0).cgColor,
            ]
            trace.halo.fillColor = line.color.withAlphaComponent(0.30).cgColor
            trace.dot.fillColor = color
        }
        CATransaction.commit()
    }

    func updateScan() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        if let hoverX, active {
            path.move(to: CGPoint(x: hoverX, y: 0))
            path.addLine(to: CGPoint(x: hoverX, y: bounds.height))
        }
        scan.path = path
        CATransaction.commit()
    }

    func notifyHover() {
        guard !notifyingHover, let hoverHandler else { return }
        let date: Date?
        if let x = hoverX, let right = playbackDisplayTime {
            let transform = scroll.presentation()?.transform ?? scroll.transform
            let scale = baseScale * transform.m11
            date = Date(timeIntervalSinceReferenceDate: right - (bounds.width - 6 - x) / max(1e-12, scale))
        } else { date = nil }
        // AppKit mouse events are already outside a SwiftUI update; sample submissions may not be.
        notifyingHover = true
        let x = hoverX
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.notifyingHover = false
            guard self.active else { return }
            hoverHandler(x, date)
        }
    }
}
