import HalcyonCore
import SwiftUI

package struct InfoPopoverButton<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content
    @State private var isPresented = false

    package init(label: String, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.content = content
        self._isPresented = State(initialValue: false)
    }

    package var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(QuietButtonStyle())
        .help(label)
        .accessibilityLabel(label)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            content()
                .padding(16)
                .frame(width: 390, alignment: .leading)
        }
    }
}

/// A fan symbol turning at a speed that tracks RPM. Purely decorative: the rotation runs as a
/// Core Animation animation, so it costs no per-frame layout, and it stops while the surface is
/// hidden or Reduce Motion is on.
package struct FanGlyph: View {
    let rpm: Double?
    var tint: Color = DesignTokens.Colors.fan1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    /// Visual speed only: a real fan at 3,600 RPM turns 60 times a second.
    static func degreesPerSecond(_ rpm: Double?) -> Double {
        guard let rpm, rpm.isFinite, rpm > 0 else { return 0 }
        // Coarse steps keep small RPM jitter from restarting the animation every sample.
        return min(360, (min(rpm, 12_000) * 0.1 / 10).rounded() * 10)
    }

    package init(rpm: Double?, tint: Color = DesignTokens.Colors.fan1) {
        self.rpm = rpm
        self.tint = tint
    }

    package var body: some View {
        SpinningSymbol(
            symbol: "fanblades", pointSize: 18, tint: NSColor(tint),
            degreesPerSecond: surfaceIsActive && !reduceMotion ? Self.degreesPerSecond(rpm) : 0
        )
        .frame(width: 18, height: 18)
        .accessibilityHidden(true)
    }
}

private struct SpinningSymbol: NSViewRepresentable {
    let symbol: String
    let pointSize: CGFloat
    let tint: NSColor
    let degreesPerSecond: Double

    func makeNSView(context: Context) -> SpinningSymbolView { SpinningSymbolView() }

    func updateNSView(_ view: SpinningSymbolView, context: Context) {
        view.configure(symbol: symbol, pointSize: pointSize, tint: tint)
        view.setSpeed(degreesPerSecond)
    }
}

@MainActor
private final class SpinningSymbolView: NSView {
    private static let animationKey = "spin"
    private let symbolLayer = CALayer()
    private var symbol: String?
    private var pointSize: CGFloat = 0
    private var tint: NSColor?
    private var speed = 0.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        symbolLayer.contentsGravity = .center
        layer?.addSublayer(symbolLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(frame:)")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        symbolLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        symbolLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateContents()
    }

    func configure(symbol: String, pointSize: CGFloat, tint: NSColor) {
        guard symbol != self.symbol || pointSize != self.pointSize || tint != self.tint else {
            return
        }
        self.symbol = symbol
        self.pointSize = pointSize
        self.tint = tint
        updateContents()
    }

    func setSpeed(_ degreesPerSecond: Double) {
        guard degreesPerSecond != speed else { return }
        speed = degreesPerSecond
        let angle =
            (symbolLayer.presentation() ?? symbolLayer).value(forKeyPath: "transform.rotation.z")
            as? CGFloat ?? 0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        symbolLayer.removeAnimation(forKey: Self.animationKey)
        symbolLayer.setValue(angle, forKeyPath: "transform.rotation.z")
        CATransaction.commit()
        guard degreesPerSecond > 0 else { return }
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        animation.fromValue = angle
        // Negative is clockwise in AppKit's bottom-left layer geometry.
        animation.toValue = angle - 2 * .pi
        animation.duration = 360 / degreesPerSecond
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        symbolLayer.add(animation, forKey: Self.animationKey)
    }

    private func updateContents() {
        guard let symbol, let tint else { return }
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
        guard
            let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
        else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        symbolLayer.contentsScale = scale
        symbolLayer.contents = image.layerContents(forContentsScale: scale)
        CATransaction.commit()
    }
}


/// A gap-aware monotone mini chart. Hidden surfaces retain their last rendered sample.
package struct Sparkline: View {
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    var tint: Color
    var minimumSpan: Double = 0
    var lineWidth: CGFloat = 1.5
    var fitsDataSpan: Bool = false
    var scale: LiveChartScale?

    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.readingInterval) private var readingInterval
    @Environment(\.chartRendersFinalSample) private var rendersFinalSample
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.halcyonTheme) private var halcyonTheme
    @State private var snapshot: SparklineSnapshot?

    package init(
        points: [SeriesPoint], domain: ClosedRange<Date>, tint: Color,
        minimumSpan: Double = 0, lineWidth: CGFloat = 1.5, fitsDataSpan: Bool = false,
        scale: LiveChartScale? = nil
    ) {
        self.points = points
        self.domain = domain
        self.tint = tint
        self.minimumSpan = minimumSpan
        self.lineWidth = lineWidth
        self.fitsDataSpan = fitsDataSpan
        self.scale = scale
    }

    package var body: some View {
        let displayed = snapshot ?? makeSnapshot()
        let input = SparklineInput(
            points: points, domain: domain, minimumSpan: minimumSpan,
            fitsDataSpan: fitsDataSpan, scale: scale)
        ChartPlaybackSurface(
            lines: [ChartPlaybackLine(
                id: "sparkline", samples: displayed.points.map {
                    .init(time: $0.date.timeIntervalSinceReferenceDate,
                          value: $0.value, segment: $0.segmentKey)
                }, color: resolvedTint, dashed: false)],
            domain: displayed.domain, range: displayed.range,
            interval: readingInterval, active: surfaceIsActive,
            reduceMotion: reduceMotion, finalSample: rendersFinalSample,
            fitsDataSpan: fitsDataSpan, lineWidth: lineWidth)
        .accessibilityHidden(true)
        .onAppear { if snapshot == nil { snapshot = displayed } }
        .onChange(of: input) { _ in refresh() }
        .onChange(of: colorScheme) { _ in snapshot = makeSnapshot() }
        .onChange(of: halcyonTheme.id) { _ in snapshot = makeSnapshot() }
        .onChange(of: surfaceIsActive) { active in if active { refresh() } }
    }

    private func makeSnapshot() -> SparklineSnapshot {
        let line = RenderedChartSeries.prepare(
            [.init(id: "sparkline", name: "", color: tint, points: points)],
            domain: domain)[0]
        var low = Double.infinity
        var high = -Double.infinity
        for point in line.points {
            low = min(low, point.value)
            high = max(high, point.value)
        }
        if !low.isFinite { low = 0; high = 1 } // Empty domain only; never emitted as a data value.
        let span = max(minimumSpan.isFinite ? minimumSpan : 0, high - low, 1e-9)
        let middle = low / 2 + high / 2
        let axis = scale.map {
            YAxisDomainCalculator.update(
                values: [low, high], now: domain.upperBound,
                previous: snapshot?.scale == scale ? snapshot?.axis : nil, scale: $0)
        }
        return SparklineSnapshot(
            points: line.points,
            domain: ChartTimeDomain.fitted(domain, firstSample: line.points.first?.date, enabled: fitsDataSpan),
            range: axis?.range ?? ((middle - span / 2)...(middle + span / 2)),
            scale: scale, axis: axis)
    }

    private func refresh() {
        guard surfaceIsActive else { return }
        snapshot = makeSnapshot()
    }
    private var resolvedTint: NSColor {
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua)!
        var resolved = NSColor(tint)
        appearance.performAsCurrentDrawingAppearance {
            resolved = resolved.usingColorSpace(.sRGB) ?? resolved
        }
        return resolved
    }
}


private struct SparklineInput: Equatable {
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    let minimumSpan: Double
    let fitsDataSpan: Bool
    let scale: LiveChartScale?
}

private struct SparklineSnapshot {
    let points: [RenderedChartPoint]
    let domain: ClosedRange<Date>
    let range: ClosedRange<Double>
    let scale: LiveChartScale?
    let axis: YAxisDomainState?
}
