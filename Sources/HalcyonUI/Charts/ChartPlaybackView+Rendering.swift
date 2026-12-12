import AppKit
import QuartzCore
import SwiftUI

extension ChartPlaybackView {

    func setBand(_ stroke: CAShapeLayer, segments: ArraySlice<ChartPlaybackSegment>, dashed: Bool,
                 morphFrom oldRange: ClosedRange<Double>?, reshaping: CurveReshape? = nil,
                 updatePath: Bool = true, reusePresentation: Bool = true) {
        stroke.lineWidth = lineWidth
        stroke.lineDashPattern = dashed ? [4, 3] : nil
        if updatePath {
            setPath(stroke, segments: segments, area: false, morphFrom: oldRange,
                    reshaping: reshaping, reusePresentation: reusePresentation)
        }
    }

    /// The moving band ends at playback time, not at the newest (usually offscreen) sample.
    /// Every keyframe has the same path topology, including collapsed future segments.
    func setReveal(
        _ layer: CAShapeLayer, segments: ArraySlice<ChartPlaybackSegment>, dashed: Bool,
        plan: ChartPlaybackPlan, now: Double, startTime: Double,
        axisRange: ClosedRange<Double>?, reshaping: CurveReshape?, animate: Bool
    ) {
        layer.lineWidth = lineWidth
        layer.lineDashPattern = dashed ? [4, 3] : nil
        layer.removeAnimation(forKey: "geometry")
        layer.removeAnimation(forKey: "revealPlayback")

        func revealPath(at wall: Double, time: Double) -> CGPath {
            let axisProgress = min(1, max(0, (wall - now) / 0.25))
            let axisEase = 1 - (1 - axisProgress) * (1 - axisProgress)
            let shapeProgress = min(1, max(0, (wall - now) / 0.35))
            let shapeEase = 1 - (1 - shapeProgress) * (1 - shapeProgress)
            func project(_ time: Double, _ value: Double) -> CGPoint {
                let target = point(time: time, value: value)
                guard let axisRange else { return target }
                let old = point(time: time, value: value, in: axisRange)
                return CGPoint(x: target.x, y: old.y + (target.y - old.y) * axisEase)
            }
            func interpolate(_ a: CGPoint, _ b: CGPoint, _ fraction: CGFloat) -> CGPoint {
                CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
            }

            let result = CGMutablePath()
            var previous: ChartPlaybackSegment?
            var tail: CGPoint?
            for index in segments.indices {
                let segment = segments[index]
                var curve = segment.curve
                if let reshaping, index == reshaping.index {
                    let old = reshaping.curve
                    curve = MonotoneHermite(
                        start: curve.start, end: curve.end, y0: curve.y0, y1: curve.y1,
                        left: curve.left, right: old.right + (curve.right - old.right) * shapeEase)
                }
                let start = project(curve.start, curve.y0)
                let future = time < curve.start
                let currentStart = future ? (tail ?? start) : start
                if previous?.segment != segment.segment || previous?.curve.end != curve.start {
                    result.move(to: currentStart)
                }
                if future {
                    let end = tail ?? start
                    result.addCurve(to: end, control1: end, control2: end)
                    tail = end
                } else {
                    let fraction = CGFloat(min(1, max(0, (time - curve.start) / curve.duration)))
                    let control1 = project(curve.start + curve.duration / 3,
                                           curve.y0 + curve.left * curve.duration / 3)
                    let control2 = project(curve.end - curve.duration / 3,
                                           curve.y1 - curve.right * curve.duration / 3)
                    let end = project(curve.end, curve.y1)
                    let first = interpolate(start, control1, fraction)
                    let second = interpolate(control1, control2, fraction)
                    let third = interpolate(control2, end, fraction)
                    let left = interpolate(first, second, fraction)
                    let right = interpolate(second, third, fraction)
                    let visibleEnd = interpolate(left, right, fraction)
                    result.addCurve(to: visibleEnd, control1: first, control2: left)
                    tail = visibleEnd
                }
                previous = segment
            }
            return result
        }

        guard animate, plan.animates, !segments.isEmpty, plan.endsAt > now else {
            layer.path = revealPath(at: now + 0.35, time: plan.revealedTime(at: now))
            return
        }
        let lastTime = segments.last!.curve.end
        let convergenceTime = plan.time(at: plan.convergedAt)
        let lastWall: Double
        if lastTime <= plan.start {
            lastWall = now
        } else if lastTime <= convergenceTime {
            lastWall = plan.submittedAt + (lastTime - plan.start) / plan.speed
        } else {
            lastWall = plan.convergedAt + (lastTime - convergenceTime)
        }
        let transitionEnd = max(axisRange == nil ? now : now + 0.25,
                                reshaping == nil ? now : now + 0.35)
        let endWall = max(now, min(plan.endsAt, max(lastWall, transitionEnd)))
        let duration = endWall - now
        guard duration > 0 else {
            layer.path = revealPath(at: endWall, time: plan.revealedTime(at: endWall))
            return
        }
        let step = max(1 / 20, duration / 128)
        let count = max(1, Int(ceil(duration / step)))
        var paths: [CGPath] = []
        var times: [NSNumber] = []
        paths.reserveCapacity(count + 1)
        times.reserveCapacity(count + 1)
        for index in 0...count {
            let fraction = Double(index) / Double(count)
            let wall = now + duration * fraction
            let time = index == 0 ? startTime : plan.revealedTime(at: wall)
            paths.append(revealPath(at: wall, time: time))
            times.append(NSNumber(value: fraction))
        }
        layer.path = paths.last
        let animation = CAKeyframeAnimation(keyPath: "path")
        animation.values = paths
        animation.keyTimes = times
        animation.duration = duration
        animation.calculationMode = .linear
        let fps = ChartPlaybackPlan.frameRate(
            pixelsPerSecond: pixelsPerSecond(at: plan.time(at: now)),
            isKeyWindow: window?.isKeyWindow == true)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: fps, preferred: fps)
        layer.add(animation, forKey: "revealPlayback")
    }
    func setColorMask(
        _ trace: Trace, segments: ArraySlice<ChartPlaybackSegment>, dashed: Bool,
        morphFrom oldRange: ClosedRange<Double>?, reshaping: CurveReshape?,
        updatePath: Bool = true
    ) {
        let xStart = segments.first.map { point(time: $0.curve.start, value: 0).x } ?? 0
        let xEnd = segments.last.map { point(time: $0.curve.end, value: 0).x } ?? 0
        trace.colorGradient.frame = CGRect(x: xStart, y: 0, width: max(1, xEnd - xStart), height: bounds.height)
        trace.colorMask.position = CGPoint(x: -xStart, y: 0)
        trace.colorMask.lineWidth = lineWidth
        trace.colorMask.lineDashPattern = dashed ? [4, 3] : nil
        if updatePath {
            setPath(trace.colorMask, segments: segments, area: false,
                    morphFrom: oldRange, reshaping: reshaping)
        }
    }

    func setFill(_ trace: Trace, segments: ArraySlice<ChartPlaybackSegment>,
                 morphFrom oldRange: ClosedRange<Double>?, reshaping: CurveReshape?,
                 updatePath: Bool = true) {
        let xStart = segments.first.map { point(time: $0.curve.start, value: 0).x } ?? 0
        let xEnd = segments.last.map { point(time: $0.curve.end, value: 0).x } ?? 0
        // One mask spans the whole trace; adjacent playback bands never form fill edges.
        trace.gradient.frame = CGRect(x: xStart, y: 0, width: max(1, xEnd - xStart), height: bounds.height)
        trace.mask.position = CGPoint(x: -xStart, y: 0)
        if updatePath {
            setPath(trace.mask, segments: segments, area: true, morphFrom: oldRange, reshaping: reshaping)
        }
    }

    private func setPath(_ layer: CAShapeLayer, segments: ArraySlice<ChartPlaybackSegment>, area: Bool,
                         morphFrom oldRange: ClosedRange<Double>?, reshaping: CurveReshape?,
                         reusePresentation: Bool = true) {
        let target = path(segments, area: area)
        let presented = reusePresentation ? (layer.presentation()?.path ?? layer.path) : nil
        let presentationPath = presented.flatMap {
            elementTypes($0) == elementTypes(target) ? $0 : nil
        }
        layer.removeAnimation(forKey: "geometry")
        layer.path = target
        if let oldRange {
            animatePath(
                layer, from: presentationPath ?? path(segments, area: area, in: oldRange),
                to: target, duration: 0.25)
        } else if let reshaping {
            animatePath(
                layer, from: presentationPath ?? path(segments, area: area, reshaping: reshaping),
                to: target, duration: 0.35)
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

    func setEndpoint(
        _ trace: Trace, plan: ChartPlaybackPlan, animate: Bool,
        now: Double, axisRange: ClosedRange<Double>?, priorPosition: CGPoint? = nil,
        coloring: ChartThresholdColoring?, fallbackColor: NSColor
    ) {
        func sampleValue(at wall: Double) -> Double? {
            let visibleTime = min(plan.time(at: wall), plan.lastSample)
            guard let sample = trace.geometry.samples.last(where: { $0.time <= visibleTime })
                ?? (trace.geometry.samples.count == 1 ? trace.geometry.samples.first : nil) else { return nil }
            return trace.geometry.value(at: visibleTime) ?? sample.value
        }
        func location(at wall: Double) -> CGPoint? {
            let right = plan.time(at: wall)
            let visibleTime = min(right, plan.lastSample)
            guard let value = sampleValue(at: wall) else { return nil }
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
        func color(at wall: Double) -> NSColor {
            guard let value = sampleValue(at: wall), let coloring else { return resolved(fallbackColor) }
            return coloring.resolvedColor(at: value, appearance: effectiveAppearance)
        }

        let presentedDotColor = trace.dot.presentation()?.fillColor
        let presentedHaloColor = trace.halo.presentation()?.fillColor
        trace.endpoint.removeAnimation(forKey: "endpointPlayback")
        trace.dot.removeAnimation(forKey: "endpointColorPlayback")
        trace.halo.removeAnimation(forKey: "endpointColorPlayback")
        let finalWall = animate && plan.animates ? plan.endsAt : now
        guard let final = location(at: finalWall) else { trace.endpoint.opacity = 0; return }
        let finalColor = color(at: finalWall)
        trace.halo.fillColor = finalColor.withAlphaComponent(finalColor.alphaComponent * 0.30).cgColor
        trace.dot.fillColor = finalColor.cgColor
        trace.endpoint.opacity = 1
        trace.endpoint.position = final
        guard animate && plan.animates && plan.endsAt > now else { return }
        let duration = plan.endsAt - now
        let step = max(1 / 20, duration / 128)
        let count = max(1, Int(ceil(duration / step)))
        var positions: [NSValue] = []
        var keyTimes: [NSNumber] = []
        var dotColors: [CGColor] = []
        var haloColors: [CGColor] = []
        positions.reserveCapacity(count + 1)
        keyTimes.reserveCapacity(count + 1)
        if coloring != nil {
            dotColors.reserveCapacity(count + 1)
            haloColors.reserveCapacity(count + 1)
        }
        let startColor = color(at: now)
        let startDotColor = presentedDotColor ?? startColor.cgColor
        let startHaloColor = presentedHaloColor
            ?? startColor.withAlphaComponent(startColor.alphaComponent * 0.30).cgColor
        for index in 0...count {
            let fraction = Double(index) / Double(count)
            let wall = now + duration * fraction
            let prior = index == 0 ? priorPosition : nil
            positions.append(NSValue(point: prior ?? location(at: wall) ?? final))
            keyTimes.append(NSNumber(value: fraction))
            if coloring != nil {
                let sampleColor = color(at: wall)
                dotColors.append(index == 0 ? startDotColor : sampleColor.cgColor)
                haloColors.append(index == 0
                    ? startHaloColor
                    : sampleColor.withAlphaComponent(sampleColor.alphaComponent * 0.30).cgColor)
            }
        }
        let fps = ChartPlaybackPlan.frameRate(
            pixelsPerSecond: pixelsPerSecond(at: plan.time(at: now)),
            isKeyWindow: window?.isKeyWindow == true)
        let animation = CAKeyframeAnimation(keyPath: "position")
        animation.values = positions
        animation.keyTimes = keyTimes
        animation.duration = duration
        animation.calculationMode = .linear
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: fps, preferred: fps)
        trace.endpoint.add(animation, forKey: "endpointPlayback")
        if coloring != nil {
            let dotAnimation = CAKeyframeAnimation(keyPath: "fillColor")
            dotAnimation.values = dotColors
            dotAnimation.keyTimes = keyTimes
            dotAnimation.duration = duration
            dotAnimation.calculationMode = .linear
            dotAnimation.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: fps, preferred: fps)
            trace.dot.add(dotAnimation, forKey: "endpointColorPlayback")
            let haloAnimation = CAKeyframeAnimation(keyPath: "fillColor")
            haloAnimation.values = haloColors
            haloAnimation.keyTimes = keyTimes
            haloAnimation.duration = duration
            haloAnimation.calculationMode = .linear
            haloAnimation.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: fps, preferred: fps)
            trace.halo.add(haloAnimation, forKey: "endpointColorPlayback")
        }
    }

    func updatePalette(
        morphFrom oldRange: ClosedRange<Double>? = nil, animating: Bool = false
    ) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for line in lines {
            guard let trace = traces[line.id] else { continue }
            let color = resolved(line.color)
            let cgColor = color.cgColor
            setStrokeColor(trace.history, to: cgColor)
            setStrokeColor(trace.settling, to: cgColor)
            setStrokeColor(trace.reveal, to: cgColor)
            if let coloring = line.coloring {
                setHidden(trace.history, true)
                setHidden(trace.settling, true)
                setHidden(trace.reveal, true)
                setHidden(trace.colorGradient, false)
                let lineStops = gradientStops(for: coloring, area: false)
                setGradient(
                    trace.colorGradient, stops: lineStops, morphFrom: oldRange, animating: animating)
                let fillStops = gradientStops(for: coloring, area: true)
                setGradient(
                    trace.gradient, stops: fillStops, morphFrom: oldRange, animating: animating)
                let displayedTime = playbackDisplayTime ?? line.samples.last?.time
                let visibleTime = displayedTime.map { min($0, line.samples.last?.time ?? $0) }
                let currentValue = visibleTime.flatMap { time in
                    trace.geometry.value(at: time)
                        ?? line.samples.last(where: { $0.time <= time })?.value
                        ?? line.samples.last?.value
                }
                let current = currentValue.map {
                    coloring.resolvedColor(at: $0, appearance: effectiveAppearance)
                } ?? color
                if trace.dot.animation(forKey: "endpointColorPlayback") == nil {
                    let haloColor = current.withAlphaComponent(current.alphaComponent * 0.30).cgColor
                    setFillColor(trace.halo, to: haloColor)
                    setFillColor(trace.dot, to: current.cgColor)
                }
            } else {
                setHidden(trace.history, false)
                setHidden(trace.settling, false)
                setHidden(trace.reveal, false)
                setHidden(trace.colorGradient, true)
                setGradientColors(
                    trace.gradient,
                    to: [
                        color.withAlphaComponent(0.22).cgColor,
                        color.withAlphaComponent(0).cgColor,
                    ])
                if trace.gradient.locations != nil {
                    trace.gradient.locations = nil
                }
                if trace.dot.animation(forKey: "endpointColorPlayback") == nil {
                    let haloColor = color.withAlphaComponent(color.alphaComponent * 0.30).cgColor
                    setFillColor(trace.halo, to: haloColor)
                    setFillColor(trace.dot, to: cgColor)
                }
            }
        }
        CATransaction.commit()
    }

    private func resolved(_ color: NSColor) -> NSColor {
        ChartPlaybackResolvedColorCache.shared.resolved(color, appearance: effectiveAppearance)
    }

    private func gradientStops(
        for coloring: ChartThresholdColoring, area: Bool
    ) -> (colors: [CGColor], locations: [NSNumber]) {
        let currentRange = range
        let height = max(1, bounds.height)
        let appearance = effectiveAppearance
        let key = ChartGradientStopsKey(
            coloring: coloring,
            range: currentRange,
            height: height,
            area: area,
            appearance: ChartAppearanceCacheKey(appearance))

        return ChartGradientStopsCache.shared.stops(for: key) {
            let plotHeight = max(1, height - 12)
            let span = max(1e-12, currentRange.upperBound - currentRange.lowerBound)
            let threshold = coloring.threshold.isFinite ? coloring.threshold : currentRange.lowerBound
            let transition = coloring.transition.isFinite ? max(0, coloring.transition) : 0
            let halfWidth = transition > 0 ? transition : span / Double(plotHeight)

            func value(at y: CGFloat) -> Double {
                let plotY = min(max(y - 6, 0), plotHeight)
                return currentRange.upperBound - Double(plotY / plotHeight) * span
            }

            var colors: [CGColor] = []
            var locations: [NSNumber] = []
            colors.reserveCapacity(coloring.ramp == nil ? 34 : 98)
            locations.reserveCapacity(coloring.ramp == nil ? 34 : 98)

            func appendStop(at y: CGFloat) {
                let boundedY = min(max(y, 0), height)
                let color = coloring.resolvedColor(
                    at: value(at: boundedY), appearance: appearance)
                let opacity = area
                    ? 0.22 * max(0, 1 - max(0, boundedY - 6) / plotHeight)
                    : color.alphaComponent
                colors.append(color.withAlphaComponent(opacity).cgColor)
                locations.append(NSNumber(value: Double(boundedY / height)))
            }

            if coloring.ramp == nil {
                appendStop(at: 0)
                for index in 0...31 {
                    let fraction = Double(index) / 31
                    let sample = threshold + halfWidth - 2 * halfWidth * fraction
                    let y = 6 + CGFloat((currentRange.upperBound - sample) / span) * plotHeight
                    appendStop(at: y)
                }
                appendStop(at: height)
            } else {
                var sampleYs: [CGFloat] = [0, height]
                sampleYs.reserveCapacity(98)

                for index in 0...31 {
                    let fraction = Double(index) / 31
                    let sample = threshold + halfWidth - 2 * halfWidth * fraction
                    let y = 6 + CGFloat((currentRange.upperBound - sample) / span) * plotHeight
                    sampleYs.append(min(max(y, 0), height))
                }

                let rampSampleCount = min(64, max(2, Int(ceil(plotHeight / 4)) + 1))
                for index in 0..<rampSampleCount {
                    let fraction = CGFloat(index) / CGFloat(rampSampleCount - 1)
                    sampleYs.append(6 + fraction * plotHeight)
                }

                sampleYs.sort()
                var previousY: CGFloat?
                for y in sampleYs {
                    if let previousY, y == previousY { continue }
                    appendStop(at: y)
                    previousY = y
                }
            }
            return (colors, locations)
        }
    }

    private func setGradient(
        _ layer: CAGradientLayer,
        stops: (colors: [CGColor], locations: [NSNumber]),
        morphFrom oldRange: ClosedRange<Double>?,
        animating: Bool
    ) {
        let previous = layer.presentation()?.locations ?? layer.locations
        layer.removeAnimation(forKey: "thresholdLocationMorph")
        if !gradientColorsEqual(layer.colors, to: stops.colors) {
            layer.colors = stops.colors
        }
        if layer.locations != stops.locations {
            layer.locations = stops.locations
        }
        guard animating, oldRange != nil, let previous, previous.count == stops.locations.count else { return }
        let animation = CABasicAnimation(keyPath: "locations")
        animation.fromValue = previous
        animation.toValue = stops.locations
        animation.duration = 0.25
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "thresholdLocationMorph")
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
private func setStrokeColor(_ layer: CAShapeLayer, to color: CGColor) {
    guard let current = layer.strokeColor, current == color else {
        layer.strokeColor = color
        return
    }
}

private func setFillColor(_ layer: CAShapeLayer, to color: CGColor) {
    guard let current = layer.fillColor, current == color else {
        layer.fillColor = color
        return
    }
}

private func setHidden(_ layer: CALayer, _ hidden: Bool) {
    if layer.isHidden != hidden {
        layer.isHidden = hidden
    }
}

private func gradientColorsEqual(_ current: [Any]?, to expected: [CGColor]) -> Bool {
    guard let current, current.count == expected.count else { return false }
    for (candidate, color) in zip(current, expected) {
        guard CFGetTypeID(candidate as CFTypeRef) == CGColor.typeID, (candidate as! CGColor) == color else { return false }
    }
    return true
}

private func setGradientColors(_ layer: CAGradientLayer, to colors: [CGColor]) {
    if !gradientColorsEqual(layer.colors, to: colors) {
        layer.colors = colors
    }
}

private typealias ChartGradientStops = (colors: [CGColor], locations: [NSNumber])

private struct ChartGradientStopsKey: Equatable {
    let coloring: ChartThresholdColoring
    let range: ClosedRange<Double>
    let height: CGFloat
    let area: Bool
    let appearance: ChartAppearanceCacheKey
}

private final class ChartGradientStopsCache: @unchecked Sendable {
    static let shared = ChartGradientStopsCache()

    private struct Entry {
        let key: ChartGradientStopsKey
        let stops: ChartGradientStops
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func stops(for key: ChartGradientStopsKey, build: () -> ChartGradientStops) -> ChartGradientStops {
        if let cached = cachedEntry(for: key) {
            return cached.stops
        }
        let stops = build()
        store(Entry(key: key, stops: stops))
        return stops
    }

    private func cachedEntry(for key: ChartGradientStopsKey) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: 0)
        return entry
    }

    private func store(_ entry: Entry) {
        lock.lock()
        defer { lock.unlock() }
        if let index = entries.firstIndex(where: { $0.key == entry.key }) {
            let existing = entries.remove(at: index)
            entries.insert(existing, at: 0)
            return
        }
        entries.insert(entry, at: 0)
        if entries.count > 12 {
            entries.removeLast()
        }
    }
}

private final class ChartPlaybackResolvedColorCache: @unchecked Sendable {
    static let shared = ChartPlaybackResolvedColorCache()

    private struct Entry {
        let source: NSColor
        let appearance: ChartAppearanceCacheKey
        let resolved: NSColor
    }

    private let lock = NSLock()
    private var entries: [Entry] = []

    func resolved(_ color: NSColor, appearance: NSAppearance) -> NSColor {
        let appearanceKey = ChartAppearanceCacheKey(appearance)
        if let cached = cachedEntry(for: color, appearance: appearanceKey) {
            return cached.resolved
        }

        var resolved = color
        appearance.performAsCurrentDrawingAppearance {
            resolved = resolved.usingColorSpace(.sRGB) ?? resolved
        }
        store(Entry(source: color, appearance: appearanceKey, resolved: resolved))
        return resolved
    }

    private func cachedEntry(
        for color: NSColor, appearance: ChartAppearanceCacheKey
    ) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard let index = entries.firstIndex(where: {
            $0.source === color && $0.appearance == appearance
        }) else { return nil }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: 0)
        return entry
    }

    private func store(_ entry: Entry) {
        lock.lock()
        defer { lock.unlock() }
        if let index = entries.firstIndex(where: {
            $0.source === entry.source && $0.appearance == entry.appearance
        }) {
            let existing = entries.remove(at: index)
            entries.insert(existing, at: 0)
            return
        }
        entries.insert(entry, at: 0)
        if entries.count > 16 {
            entries.removeLast()
        }
    }
}
