import AppKit
import QuartzCore
import SwiftUI

/// NotificationCenter's registration is thread-safe to remove and must not outlive its view.
private final class ChartWindowVisibilityObservation: @unchecked Sendable {
    let token: NSObjectProtocol
    init(_ token: NSObjectProtocol) { self.token = token }
    deinit { NotificationCenter.default.removeObserver(token) }
}

@MainActor
final class ChartPlaybackView: NSView {
    final class Trace {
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

    final class Band {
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
    let viewport = CALayer()
    let plotClip = CALayer()
    let scroll = CALayer()
    let scan = CAShapeLayer()
    let clip = CAShapeLayer()
    var traces: [String: Trace] = [:]
    var retiring: [Trace] = []
    var scheduler = ChartPlaybackScheduler()
    var lines: [ChartPlaybackLine] = []
    var domain: ClosedRange<Date> = Date.distantPast...Date.distantFuture
    var range: ClosedRange<Double> = 0...1
    var interval = 2.0
    var active = false
    var reduceMotion = false
    var finalSample = false
    var fitsDataSpan = false
    var lineWidth: CGFloat = 1.75
    var epoch: Double?
    var baseScale = 1.0
    var lastLayout = CGSize.zero
    var lastSubmittedSample: Double?
    var drawnRange: ClosedRange<Double>?
    var drawnWidth: CGFloat?
    var wasPresented = false
    private var tracking: NSTrackingArea?
    var hoverX: CGFloat?
    var hoverHandler: ((CGFloat?, Date?) -> Void)?
    var notifyingHover = false
    var pendingRetirement: DispatchWorkItem?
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

    var isSurfaceVisible: Bool {
        active && !isHiddenOrHasHiddenAncestor && window?.isVisible == true
            && window?.occlusionState.contains(.visible) == true
    }

    var mayAnimate: Bool { isSurfaceVisible && !reduceMotion && !finalSample }

    func pixelsPerSecond(at right: Double) -> Double {
        let span = max(1e-6, domain.upperBound.timeIntervalSince(domain.lowerBound))
        let first = domain.lowerBound.timeIntervalSinceReferenceDate
        let visibleSpan = fitsDataSpan ? max(span, right - first) : span
        return Double(bounds.width - 12) / visibleSpan
    }

    /// Narrow inspection API for tests and real-window verification. It visits masks as well as
    /// ordinary sublayers; no debug clock or production polling is installed.
    var playbackAnimationKeys: [String] {
        func keys(_ node: CALayer) -> [String] {
            (node.animationKeys() ?? []) + (node.sublayers ?? []).flatMap(keys)
                + (node.mask.map(keys) ?? [])
        }
        return layer.map(keys) ?? []
    }

    var playbackDisplayTime: Double? {
        scheduler.displayedTime(at: Date.timeIntervalSinceReferenceDate) ?? presentationTime()
    }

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

}
