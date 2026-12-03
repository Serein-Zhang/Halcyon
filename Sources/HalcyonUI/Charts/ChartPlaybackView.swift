import AppKit
import QuartzCore
import SwiftUI

/// Notification observers are thread-safe to remove and must not outlive their view.
private final class ChartWindowVisibilityObservation: @unchecked Sendable {
    let tokens: [NSObjectProtocol]
    init(_ tokens: [NSObjectProtocol]) { self.tokens = tokens }
    deinit { tokens.forEach { NotificationCenter.default.removeObserver($0) } }
}

@MainActor
final class ChartPlaybackView: NSView {
    typealias CurveReshape = (index: Int, curve: MonotoneHermite)

    final class Trace {
        let root = CALayer()
        let gradient = CAGradientLayer()
        let mask = CAShapeLayer()
        let colorGradient = CAGradientLayer()
        let colorMask = CAShapeLayer()
        let history = CAShapeLayer()
        let settling = CAShapeLayer()
        let reveal = CAShapeLayer()
        let endpoint = CALayer()
        let halo = CAShapeLayer()
        let dot = CAShapeLayer()
        var geometry = ChartPlaybackGeometry()
        var input: [ChartPlaybackSample] = []
        var drawnRange: ClosedRange<Double>?
        var drawnSize: CGSize?
        var drawnEpoch: Double?
        var drawnScale: Double?
        var drawnTailStart: Double?
        var hasColorMask = false
        var retirementWork: DispatchWorkItem?

        init() {
            gradient.startPoint = CGPoint(x: 0.5, y: 0)
            gradient.endPoint = CGPoint(x: 0.5, y: 1)
            gradient.mask = mask
            colorGradient.startPoint = CGPoint(x: 0.5, y: 0)
            colorGradient.endPoint = CGPoint(x: 0.5, y: 1)
            colorGradient.mask = colorMask
            colorGradient.isHidden = true
            colorMask.fillColor = nil
            colorMask.strokeColor = NSColor.white.cgColor
            colorMask.lineCap = .round
            colorMask.lineJoin = .round
            root.addSublayer(gradient)
            for stroke in [history, settling, reveal] {
                stroke.fillColor = nil
                stroke.lineCap = .round
                stroke.lineJoin = .round
                root.addSublayer(stroke)
            }
            root.addSublayer(colorGradient)
            endpoint.addSublayer(halo)
            endpoint.addSublayer(dot)
            halo.path = CGPath(ellipseIn: CGRect(x: -5, y: -5, width: 10, height: 10), transform: nil)
            dot.path = CGPath(ellipseIn: CGRect(x: -2, y: -2, width: 4, height: 4), transform: nil)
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
    private var visibilityObserver: ChartWindowVisibilityObservation?
    var previouslyVisible = false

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
        active && !isHiddenOrHasHiddenAncestor && !visibleRect.isEmpty
            && window?.isVisible == true && window?.occlusionState.contains(.visible) == true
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
                    && pair.0.dashed == pair.1.dashed && pair.0.coloring == pair.1.coloring
            }
        let changedLineColor = self.lines.count != lines.count
            || !zip(self.lines, lines).allSatisfy { pair in
                pair.0.id == pair.1.id && pair.0.color == pair.1.color
            }
        let changedDomain = self.domain != domain
        let changedAxis = self.range != range
        let changedInterval = self.interval != interval
        let changedActivity = self.active != active
        let changedMode = self.reduceMotion != reduceMotion || self.finalSample != finalSample
        let changedFitsDataSpan = self.fitsDataSpan != fitsDataSpan
        let changedLineWidth = self.lineWidth != lineWidth
        let resumed = !self.active && active
        let nextHoverX = active ? scanX : nil
        let changedScanPosition = hoverX != nextHoverX
        let changedScanColor = scan.strokeColor.map {
            $0 != scanColor.cgColor
        } ?? true
        self.lines = lines
        self.domain = domain
        self.range = range
        self.interval = interval
        self.active = active
        if !isSurfaceVisible { previouslyVisible = false }
        self.reduceMotion = reduceMotion
        self.finalSample = finalSample
        self.fitsDataSpan = fitsDataSpan
        self.lineWidth = lineWidth
        hoverHandler = onHover
        if changedScanColor {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            scan.strokeColor = scanColor.cgColor
            CATransaction.commit()
        }
        hoverX = nextHoverX
        if changedScanPosition { updateScan() }
        if changedMode { stop() }
        let changedPlayback = changedGeometry || changedDomain || changedAxis || changedInterval
            || changedActivity || changedMode || changedFitsDataSpan || changedLineWidth
        guard changedPlayback || changedLineColor else {
            updatePalette()
            return
        }
        if !active {
            stop()
            // Offscreen/inactive surfaces still render a deterministic model for image capture.
            if traces.isEmpty { rebuild(animate: false, reanchor: true) }
            else { updatePalette() }
        } else if wasPresented && !isSurfaceVisible {
            stop()
            updatePalette()
        } else if changedGeometry || changedDomain || changedAxis || changedInterval || resumed
                    || changedMode || changedFitsDataSpan || changedLineWidth {
            rebuild(animate: mayAnimate, reanchor: resumed || changedMode || changedInterval, axisChanged: changedAxis)
        } else {
            updatePalette()
        }
    }

    override func layout() {
        super.layout()
        guard bounds.size != lastLayout else { return }
        updateScan()
        guard active || traces.isEmpty else { return }
        guard !wasPresented || isSurfaceVisible else {
            previouslyVisible = false
            stop()
            return
        }
        lastLayout = bounds.size
        rebuild(animate: mayAnimate, reanchor: false)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        previouslyVisible = false
        observeVisibilityChanges()
        reevaluateSurfaceVisibility()
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        observeVisibilityChanges()
        reevaluateSurfaceVisibility()
    }

    private func observeVisibilityChanges() {
        visibilityObserver = nil
        var tokens: [NSObjectProtocol] = []
        if let window {
            tokens.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reevaluateSurfaceVisibility() }
            })
        }
        if let contentView = enclosingScrollView?.contentView {
            contentView.postsBoundsChangedNotifications = true
            tokens.append(NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: contentView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reevaluateSurfaceVisibility() }
            })
        }
        if !tokens.isEmpty { visibilityObserver = ChartWindowVisibilityObservation(tokens) }
    }

    private func reevaluateSurfaceVisibility() {
        let visible = isSurfaceVisible
        let becameVisible = visible && !previouslyVisible
        previouslyVisible = visible
        if becameVisible {
            rebuild(animate: mayAnimate, reanchor: true)
        } else if !visible {
            stop()
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        previouslyVisible = false
        stop()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        reevaluateSurfaceVisibility()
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
        func clear(_ node: CALayer) {
            node.removeAllAnimations()
            node.sublayers?.forEach(clear)
            if let mask = node.mask { clear(mask) }
        }
        if let layer { clear(layer) }
        for trace in retiring {
            trace.retirementWork?.cancel()
            trace.retirementWork = nil
            trace.root.removeFromSuperlayer()
            trace.endpoint.removeFromSuperlayer()
        }
        retiring = []
        scheduler.suspend()
    }

}
