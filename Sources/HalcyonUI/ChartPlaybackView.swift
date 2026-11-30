import AppKit
import QuartzCore
import SwiftUI

/// NotificationCenter's registration is thread-safe to remove and must not outlive its view.
private final class ChartWindowVisibilityObservation: @unchecked Sendable {
    let token: NSObjectProtocol
    init(_ token: NSObjectProtocol) { self.token = token }
    deinit { NotificationCenter.default.removeObserver(token) }
}

struct ChartPlaybackLine {
    let id: String
    let samples: [ChartPlaybackSample]
    let color: NSColor
    let dashed: Bool
}

/// Shared native drawing surface. Sampling, pointer movement and layout are the only entry points;
/// there is intentionally no display link, timer, animation delegate or per-frame Swift callback.
struct ChartPlaybackSurface: NSViewRepresentable {
    let lines: [ChartPlaybackLine]
    let domain: ClosedRange<Date>
    let range: ClosedRange<Double>
    let interval: Double
    let active: Bool
    let reduceMotion: Bool
    let finalSample: Bool
    let fitsDataSpan: Bool
    let lineWidth: CGFloat
    var scanX: CGFloat? = nil
    var scanColor: NSColor = .clear
    var onHover: ((CGFloat?, Date?) -> Void)? = nil

    func makeNSView(context: Context) -> ChartPlaybackView { ChartPlaybackView() }

    func updateNSView(_ view: ChartPlaybackView, context: Context) {
        view.configure(lines: lines, domain: domain, range: range, interval: interval,
                       active: active, reduceMotion: reduceMotion, finalSample: finalSample,
                       fitsDataSpan: fitsDataSpan, lineWidth: lineWidth,
                       scanX: scanX, scanColor: scanColor, onHover: onHover)
    }

    static func dismantleNSView(_ view: ChartPlaybackView, coordinator: ()) { view.stop() }
}

@MainActor
final class ChartPlaybackView: NSView {
    private final class Trace {
        let root = CALayer()
        let history = Band()
        let settling = Band()
        let reveal = Band()
        let endpoint = CALayer()
        let halo = CAShapeLayer()
        let dot = CAShapeLayer()
        var geometry = ChartPlaybackGeometry()
        var input: [ChartPlaybackSample] = []

        init() {
            for band in [history, settling, reveal] { root.addSublayer(band.root) }
            endpoint.addSublayer(halo)
            endpoint.addSublayer(dot)
            halo.path = CGPath(ellipseIn: CGRect(x: -5, y: -5, width: 10, height: 10), transform: nil)
            dot.path = CGPath(ellipseIn: CGRect(x: -2, y: -2, width: 4, height: 4), transform: nil)
        }
    }

    private final class Band {
        let root = CALayer()
        let stroke = CAShapeLayer()
        let gradient = CAGradientLayer()
        let mask = CAShapeLayer()
        init() {
            stroke.fillColor = nil
            stroke.lineCap = .round
            stroke.lineJoin = .round
            gradient.startPoint = CGPoint(x: 0.5, y: 0)
            gradient.endPoint = CGPoint(x: 0.5, y: 1)
            gradient.mask = mask
            root.addSublayer(gradient)
            root.addSublayer(stroke)
        }
    }

    override var isFlipped: Bool { true }
    private let viewport = CALayer()
    private let plotClip = CALayer()
    private let scroll = CALayer()
    private let scan = CAShapeLayer()
    private let clip = CAShapeLayer()
    private var traces: [String: Trace] = [:]
    private var retiring: [Trace] = []
    private var scheduler = ChartPlaybackScheduler()
    private var lines: [ChartPlaybackLine] = []
    private var domain: ClosedRange<Date> = Date.distantPast...Date.distantFuture
    private var range: ClosedRange<Double> = 0...1
    private var interval = 2.0
    private var active = false
    private var reduceMotion = false
    private var finalSample = false
    private var fitsDataSpan = false
    private var lineWidth: CGFloat = 1.75
    private var epoch: Double?
    private var baseScale = 1.0
    private var lastLayout = CGSize.zero
    private var lastSubmittedSample: Double?
    private var drawnRange: ClosedRange<Double>?
    private var drawnWidth: CGFloat?
    private var wasPresented = false
    private var tracking: NSTrackingArea?
    private var hoverX: CGFloat?
    private var hoverHandler: ((CGFloat?, Date?) -> Void)?
    private var notifyingHover = false
    private var pendingRetirement: DispatchWorkItem?
    private var visibilityObserver: ChartWindowVisibilityObservation?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        scroll.anchorPoint = .zero
        plotClip.mask = clip
        viewport.masksToBounds = true
        layer?.addSublayer(viewport)
        viewport.addSublayer(plotClip)
        plotClip.addSublayer(scroll)
        viewport.addSublayer(scan)
        scan.fillColor = nil
        scan.lineWidth = 1
        scan.lineDashPattern = [3, 3]
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private var isSurfaceVisible: Bool {
        active && !isHiddenOrHasHiddenAncestor && window?.isVisible == true
            && window?.occlusionState.contains(.visible) == true
    }

    private var mayAnimate: Bool { isSurfaceVisible && !reduceMotion && !finalSample }

    /// Narrow inspection API for tests and real-window verification. It visits masks as well as
    /// ordinary sublayers; no debug clock or production polling is installed.
    var playbackAnimationKeys: [String] {
        func keys(_ node: CALayer) -> [String] {
            (node.animationKeys() ?? []) + (node.sublayers ?? []).flatMap(keys)
                + (node.mask.map(keys) ?? [])
        }
        return layer.map(keys) ?? []
    }

    var playbackDisplayTime: Double? { presentationTime() ?? scheduler.displayedTime(at: Date.timeIntervalSinceReferenceDate) }

    func configure(lines: [ChartPlaybackLine], domain: ClosedRange<Date>, range: ClosedRange<Double>,
                   interval: Double, active: Bool, reduceMotion: Bool, finalSample: Bool,
                   fitsDataSpan: Bool, lineWidth: CGFloat, scanX: CGFloat?, scanColor: NSColor,
                   onHover: ((CGFloat?, Date?) -> Void)?) {
        let changedGeometry = self.lines.count != lines.count
            || !zip(self.lines, lines).allSatisfy { pair in
                pair.0.id == pair.1.id && pair.0.samples == pair.1.samples
            }
        let changedDomain = self.domain != domain
        let changedAxis = self.range != range
        let changedInterval = self.interval != interval
        let changedMode = self.reduceMotion != reduceMotion || self.finalSample != finalSample
        let resumed = !self.active && active
        self.lines = lines
        self.domain = domain
        self.range = range
        self.interval = interval
        self.active = active
        self.reduceMotion = reduceMotion
        self.finalSample = finalSample
        self.fitsDataSpan = fitsDataSpan
        self.lineWidth = lineWidth
        hoverHandler = onHover
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scan.strokeColor = scanColor.cgColor
        CATransaction.commit()
        hoverX = scanX
        if changedMode { stop() }
        if !active {
            hoverX = nil
            stop()
            // Offscreen/inactive surfaces still render a deterministic model for image capture.
            if traces.isEmpty { rebuild(animate: false, reanchor: true) }
            else { updatePalette() }
        } else if wasPresented && !isSurfaceVisible {
            stop()
            updatePalette()
        } else if changedGeometry || changedDomain || changedAxis || changedInterval || resumed || changedMode {
            rebuild(animate: mayAnimate, reanchor: resumed || changedMode || changedInterval, axisChanged: changedAxis)
        } else {
            updatePalette()
        }
        updateScan()
    }

    override func layout() {
        super.layout()
        guard bounds.size != lastLayout else { return }
        guard active || traces.isEmpty else { return }
        guard !wasPresented || isSurfaceVisible else { stop(); return }
        lastLayout = bounds.size
        rebuild(animate: mayAnimate, reanchor: false)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        visibilityObserver = nil
        if let window {
            let token = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.isSurfaceVisible { self.rebuild(animate: self.mayAnimate, reanchor: true) }
                    else { self.stop() }
                }
            }
            visibilityObserver = ChartWindowVisibilityObservation(token)
        }
        if isSurfaceVisible { rebuild(animate: mayAnimate, reanchor: true) } else { stop() }
    }

    override func viewDidHide() { super.viewDidHide(); stop() }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        if isSurfaceVisible { rebuild(animate: mayAnimate, reanchor: true) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard active else { return }
        let location = convert(event.locationInWindow, from: nil)
        hoverX = bounds.contains(location) ? location.x : nil
        updateScan()
        notifyHover()
    }

    override func mouseExited(with event: NSEvent) {
        hoverX = nil
        updateScan()
        notifyHover()
    }

    func stop() {
        pendingRetirement?.cancel()
        pendingRetirement = nil
        func clear(_ node: CALayer) {
            node.removeAllAnimations()
            node.sublayers?.forEach(clear)
            if let mask = node.mask { clear(mask) }
        }
        if let layer { clear(layer) }
        for trace in retiring { trace.root.removeFromSuperlayer(); trace.endpoint.removeFromSuperlayer() }
        retiring = []
        scheduler.suspend()
    }

    private func rebuild(animate: Bool, reanchor: Bool, axisChanged: Bool = false) {
        guard bounds.width > 12, bounds.height > 12 else { return }
        let resized = drawnWidth != nil && drawnWidth != bounds.width
        if isSurfaceVisible { wasPresented = true }
        let now = Date.timeIntervalSinceReferenceDate
        let oldTime = reanchor ? nil : presentationTime() ?? scheduler.displayedTime(at: now)
        guard lines.contains(where: { !$0.samples.isEmpty }) else { stop(); return }
        let newest = domain.upperBound.timeIntervalSinceReferenceDate
        let span = max(1e-6, domain.upperBound.timeIntervalSince(domain.lowerBound))
        let pps = Double(bounds.width - 12) / span
        var rebased = false
        if epoch == nil || abs((newest - epoch!) * baseScale) > 100_000 {
            epoch = domain.lowerBound.timeIntervalSinceReferenceDate
            baseScale = pps
            rebased = true
        }
        let previousTransform = scroll.presentation()?.transform ?? scroll.transform
        let singleSample = lines.allSatisfy { $0.samples.count < 2 }
        if reanchor { scheduler.suspend() }
        let sampleEvent = newest != lastSubmittedSample || reanchor
        let plan: ChartPlaybackPlan
        if sampleEvent || scheduler.plan == nil || !animate {
            guard let next = scheduler.submit(now: now, lastSample: newest, interval: interval,
                                               presented: reanchor ? nil : oldTime,
                                               reduceMotion: !animate || singleSample,
                                               finalSample: finalSample) else { return }
            plan = next
        } else if let current = scheduler.plan {
            let end = current.end
            let start = oldTime ?? current.start
            plan = ChartPlaybackPlan(start: start, end: max(start, end),
                                     duration: max(0, (end - start) / max(1, current.speed)),
                                     speed: current.speed, delay: current.delay,
                                     reanchors: false, lastSample: newest)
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
            let segments = trace.geometry.segments
            let history = Array(segments.dropLast(2))
            let settling = segments.count >= 2 ? [segments[segments.count - 2]] : []
            let reveal = segments.last.map { [$0] } ?? []
            setBand(trace.history, segments: history, color: line.color, dashed: line.dashed,
                    morphFrom: animate && axisChanged ? drawnRange : nil)
            setBand(trace.settling, segments: settling, color: line.color, dashed: line.dashed,
                    morphFrom: animate && axisChanged ? drawnRange : nil)
            setBand(trace.reveal, segments: reveal, color: line.color, dashed: line.dashed,
                    morphFrom: animate && axisChanged ? drawnRange : nil)
            if animate, changed, let reshaped = trace.geometry.reshaped, !settling.isEmpty,
               !axisChanged, oldTime != nil {
                let before = [ChartPlaybackSegment(segment: settling[0].segment, curve: reshaped.before)]
                morphBand(trace.settling, from: before, to: settling, duration: 0.35)
            }
            if inserted && animate {
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.2
                trace.root.add(fade, forKey: "seriesFade")
            }
            setEndpoint(trace, plan: plan, animate: animate)
        }
        updatePalette()
        let from = transform(right: plan.start, pixelsPerSecond: pps)
        let targetScale: Double
        if fitsDataSpan && animate {
            let first = domain.lowerBound.timeIntervalSinceReferenceDate
            targetScale = Double(bounds.width - 12) / max(span, plan.end - first)
        } else { targetScale = pps }
        let to = transform(right: plan.end, pixelsPerSecond: targetScale)
        scroll.transform = to
        scroll.removeAnimation(forKey: "timePlayback")
        if animate && plan.animates {
            let motion = CABasicAnimation(keyPath: "transform")
            motion.fromValue = NSValue(caTransform3D: rebased || reanchor || resized ? from : previousTransform)
            motion.toValue = NSValue(caTransform3D: to)
            motion.duration = plan.duration
            motion.timingFunction = CAMediaTimingFunction(name: .linear)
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

    private func presentationTime() -> Double? {
        guard let epoch, bounds.width > 12 else { return nil }
        if scroll.presentation() == nil, scheduler.plan?.animates == true {
            return scheduler.displayedTime(at: Date.timeIntervalSinceReferenceDate)
        }
        let transform = scroll.presentation()?.transform ?? scroll.transform
        let scale = baseScale * transform.m11
        guard scale > 0 else { return nil }
        return epoch + ((drawnWidth ?? bounds.width) - 6 - transform.m41) / scale
    }

    private func point(time: Double, value: Double, in axis: ClosedRange<Double>? = nil) -> CGPoint {
        let range = axis ?? self.range
        let ySpan = max(1e-12, range.upperBound - range.lowerBound)
        return CGPoint(x: (time - (epoch ?? time)) * baseScale,
                       y: 6 + (range.upperBound - value) / ySpan * (bounds.height - 12))
    }

    private func path(_ segments: [ChartPlaybackSegment], area: Bool, in axis: ClosedRange<Double>? = nil) -> CGPath {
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
        for segment in segments {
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

    private func setBand(_ band: Band, segments: [ChartPlaybackSegment], color: NSColor,
                         dashed: Bool, morphFrom oldRange: ClosedRange<Double>?) {
        let stroke = path(segments, area: false)
        let area = path(segments, area: true)
        band.stroke.path = stroke
        band.mask.path = area
        let xStart = segments.first.map { point(time: $0.curve.start, value: 0).x } ?? 0
        let xEnd = segments.last.map { point(time: $0.curve.end, value: 0).x } ?? 0
        // Gradient and mask share sample coordinates; mask compensates for the gradient's frame.
        band.gradient.frame = CGRect(x: xStart, y: 0, width: max(1, xEnd - xStart), height: bounds.height)
        band.mask.position = CGPoint(x: -xStart, y: 0)
        band.stroke.strokeColor = color.cgColor
        band.stroke.lineWidth = lineWidth
        band.stroke.lineDashPattern = dashed ? [4, 3] : nil
        band.gradient.colors = [color.withAlphaComponent(0.22).cgColor, color.withAlphaComponent(0).cgColor]
        if let oldRange {
            animatePath(band.stroke, from: path(segments, area: false, in: oldRange), to: stroke, duration: 0.25)
            animatePath(band.mask, from: path(segments, area: true, in: oldRange), to: area, duration: 0.25)
        }
    }

    private func morphBand(_ band: Band, from: [ChartPlaybackSegment], to: [ChartPlaybackSegment], duration: Double) {
        animatePath(band.stroke, from: path(from, area: false), to: path(to, area: false), duration: duration)
        animatePath(band.mask, from: path(from, area: true), to: path(to, area: true), duration: duration)
    }

    private func animatePath(_ layer: CAShapeLayer, from: CGPath?, to: CGPath, duration: Double) {
        guard let from, elementTypes(from) == elementTypes(to), !to.isEmpty else { return }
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

    private func setEndpoint(_ trace: Trace, plan: ChartPlaybackPlan, animate: Bool) {
        func location(_ right: Double) -> CGPoint? {
            let visibleTime = min(right, plan.lastSample)
            guard let sample = trace.geometry.samples.last(where: { $0.time <= visibleTime })
                ?? (trace.geometry.samples.count == 1 ? trace.geometry.samples.first : nil) else { return nil }
            let time: Double
            let value: Double
            if let interpolated = trace.geometry.value(at: visibleTime) { time = visibleTime; value = interpolated }
            else { time = sample.time; value = sample.value }
            let span = max(1e-6, domain.upperBound.timeIntervalSince(domain.lowerBound))
            let first = domain.lowerBound.timeIntervalSinceReferenceDate
            let scale = Double(bounds.width - 12) / (fitsDataSpan ? max(span, right - first) : span)
            return CGPoint(x: bounds.width - 6 - (right - time) * scale, y: point(time: time, value: value).y)
        }
        trace.endpoint.removeAnimation(forKey: "endpointPlayback")
        guard let final = location(plan.end) else { trace.endpoint.opacity = 0; return }
        trace.endpoint.opacity = 1
        trace.endpoint.position = final
        guard animate && plan.animates else { return }
        let count = max(16, min(128, Int(ceil(plan.duration * 16))))
        var positions: [NSValue] = []
        for index in 0...count {
            let time = plan.start + (plan.end - plan.start) * Double(index) / Double(count)
            positions.append(NSValue(point: location(time) ?? final))
        }
        let animation = CAKeyframeAnimation(keyPath: "position")
        animation.values = positions
        animation.duration = plan.duration
        animation.calculationMode = .linear
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        trace.endpoint.add(animation, forKey: "endpointPlayback")
    }

    private func updatePalette() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for line in lines {
            guard let trace = traces[line.id] else { continue }
            for band in [trace.history, trace.settling, trace.reveal] {
                band.stroke.strokeColor = line.color.cgColor
                band.gradient.colors = [line.color.withAlphaComponent(0.22).cgColor, line.color.withAlphaComponent(0).cgColor]
            }
            trace.halo.fillColor = line.color.withAlphaComponent(0.30).cgColor
            trace.dot.fillColor = line.color.cgColor
        }
        CATransaction.commit()
    }

    private func updateScan() {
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

    private func notifyHover() {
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
