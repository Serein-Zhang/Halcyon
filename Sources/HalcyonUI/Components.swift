import HalcyonCore
import MistCore
import SwiftUI

/// Shared instrument surface, lit from above: a soft shadow in light mode and a highlight along
/// the top edge in both. `highlighted` is the pointer-over state of a card that acts; `selected`
/// rings it in the accent. Callers choose their own content padding.
private struct InstrumentCard: ViewModifier {
    var selected = false
    var highlighted = false
    var tint: Color = Theme.accent
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
        content
            .background {
                shape.fill(Theme.cardFill)
                    .shadow(
                        color: Theme.cardShadow, radius: highlighted ? 14 : 8,
                        y: highlighted ? 5 : 2
                    )
                    .shadow(color: Theme.cardShadow, radius: 0.5, y: 0.5)
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Theme.cardHighlight, Theme.cardStroke],
                        startPoint: .top, endPoint: .center),
                    lineWidth: 1)
            }
            .overlay {
                if selected || highlighted {
                    shape.strokeBorder(
                        selected ? Theme.accent : tint.opacity(0.45),
                        lineWidth: selected ? 1.5 : 1)
                }
            }
            .overlay {
                shape.strokeBorder(Theme.cardStroke, lineWidth: 1 / displayScale)
            }
    }
}

extension View {
    package func instrumentCard(
        selected: Bool = false, highlighted: Bool = false, tint: Color = Theme.accent
    )
        -> some View
    {
        modifier(InstrumentCard(selected: selected, highlighted: highlighted, tint: tint))
    }
}

/// A rounded-square symbol tile, filled with its tint like the icons of System Settings. Used for
/// the sidebar, page headers and anything that stands for a whole module.
package struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat

    package init(_ symbol: String, tint: Color, size: CGFloat = 22) {
        self.symbol = symbol
        self.tint = tint
        self.size = size
    }

    package var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .symbolVariant(.fill)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(shape.fill(tint.gradient))
            .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
            .shadow(color: tint.opacity(0.28), radius: size * 0.08, y: size * 0.03)
            .accessibilityHidden(true)
    }
}

/// A tinted symbol on a soft tinted ground: the module mark inside cards.
package struct SymbolBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat

    package init(_ symbol: String, tint: Color, size: CGFloat = 26) {
        self.symbol = symbol
        self.tint = tint
        self.size = size
    }

    package var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .fill(tint.opacity(0.14))
            )
            .accessibilityHidden(true)
    }
}

package struct CardHeader<Trailing: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let trailing: Trailing

    package init(
        _ title: String, symbol: String, tint: Color = .secondary,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.trailing = trailing()
    }

    package var body: some View {
        HStack(alignment: .center, spacing: 10) {
            SymbolBadge(symbol, tint: tint == .secondary ? Theme.ink : tint)
            Text(title)
                .font(.app(.headline).weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
                .font(.app(.caption))
                .foregroundStyle(.secondary)
        }
    }
}

extension CardHeader where Trailing == EmptyView {
    package init(_ title: String, symbol: String, tint: Color = .secondary) {
        self.init(title, symbol: symbol, tint: tint) { EmptyView() }
    }
}

/// A state in a word or two, led by a colored dot. The ground carries a trace of the color, so
/// the pill reads at a glance without relying on color alone.
package struct StatusPill: View {
    let title: String
    let color: Color

    package init(title: String, color: Color) {
        self.title = title
        self.color = color
    }

    package var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .background(Circle().fill(color.opacity(0.25)).frame(width: 13, height: 13))
            Text(title).font(.app(.caption).weight(.medium))
        }
        .foregroundStyle(.primary.opacity(0.8))
        .padding(.leading, 9)
        .padding(.trailing, 11)
        .padding(.vertical, 5)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().strokeBorder(color.opacity(0.22), lineWidth: 0.5))
    }
}

/// A 270-degree temperature scale. Unknown values leave the track empty.
package struct RingGauge<Content: View>: View {
    let fraction: Double?
    let style: TemperatureGaugeStyle?
    @ViewBuilder var content: () -> Content
    @Environment(\.animatesReadings) private var animatesReadings
    @Environment(\.readingInterval) private var readingInterval

    package init(
        fraction: Double?, style: TemperatureGaugeStyle? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.fraction = fraction
        self.style = style
        self.content = content
    }

    package var body: some View {
        ZStack {
            RingGaugeLayer(
                fraction: fraction, style: style, animated: animatesReadings,
                readingInterval: readingInterval
            )
            content()
        }
        .padding(8)
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Actual RPM fills the fan-colored track; the separate target remains visible as a tick.
package struct FanProgressBar: View {
    let fraction: Double?
    let target: Double?
    var controlling = false
    var tint: Color = Theme.fanColor(0)
    @Environment(\.animatesReadings) private var animatesReadings
    @Environment(\.readingInterval) private var readingInterval

    package init(
        fraction: Double?, target: Double?, controlling: Bool = false,
        tint: Color = Theme.fanColor(0)
    ) {
        self.fraction = fraction
        self.target = target
        self.controlling = controlling
        self.tint = tint
    }

    package var body: some View {
        ReadingProgressBar(
            fraction: fraction, target: target, tint: NSColor(tint), barHeight: 7,
            style: .fan(controlling: controlling), animated: animatesReadings,
            readingInterval: readingInterval
        )
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

package struct SectionHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    package init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    package var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 13 + Theme.fontIncrease, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
                .font(.app(.caption))
                .foregroundStyle(.secondary)
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    package init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

/// The top of a main-window page: the module's tile, its title and one line of context, with
/// page-wide controls or status trailing.
package struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    let symbol: String?
    let tint: Color
    let trailing: Trailing

    package init(
        _ title: String, subtitle: String? = nil, symbol: String? = nil, tint: Color = Theme.accent,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
        self.trailing = trailing()
    }

    package var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let symbol {
                IconTile(symbol, tint: tint, size: 40)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 24 + Theme.fontIncrease, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.app(.callout))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    package init(
        _ title: String, subtitle: String? = nil, symbol: String? = nil, tint: Color = Theme.accent
    ) {
        self.init(title, subtitle: subtitle, symbol: symbol, tint: tint) { EmptyView() }
    }
}

/// A filled level from 0 to 1 on a capsule track. Unknown values leave the track empty.
package struct MeterBar: View {
    let fraction: Double?
    let tint: Color
    var height: CGFloat
    var temperature = false
    @Environment(\.animatesReadings) private var animatesReadings
    @Environment(\.readingInterval) private var readingInterval

    package init(fraction: Double?, tint: Color, height: CGFloat = 6, temperature: Bool = false) {
        self.fraction = fraction
        self.tint = tint
        self.height = height
        self.temperature = temperature
    }

    package var body: some View {
        ReadingProgressBar(
            fraction: fraction, target: nil, tint: NSColor(tint), barHeight: height,
            style: .meter(temperature: temperature), animated: animatesReadings,
            readingInterval: readingInterval
        )
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A choice among a few options, drawn as a track with a thumb that slides to the selection.
/// Assistive technologies see a native segmented picker with the same title and options, so
/// automation and VoiceOver address it as a radio group. A nil selection shows no thumb.
package struct SegmentedChoice<Value: Hashable>: View {
    package struct Option: Identifiable {
        package let value: Value
        let title: String
        /// Shown but not selectable, for an option that does not apply right now.
        let disabled: Bool
        package var id: Value { value }

        package init(_ value: Value, title: String, disabled: Bool = false) {
            self.value = value
            self.title = title
            self.disabled = disabled
        }
    }

    let title: String
    let options: [Option]
    @Binding var selection: Value?
    var fills: Bool

    @Namespace private var thumb
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlSize) private var controlSize

    /// `fills` stretches the options to share the available width.
    package init(_ title: String, options: [Option], selection: Binding<Value?>, fills: Bool = true)
    {
        self.title = title
        self.options = options
        self._selection = selection
        self.fills = fills
    }

    package var body: some View {
        let small = controlSize == .small || controlSize == .mini
        SegmentsLayout(spacing: 2, fills: fills) {
            ForEach(options) { option in
                let selected = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    Text(verbatim: option.title)
                        .font(
                            .app(small ? .caption : .callout).weight(
                                selected ? .semibold : .regular)
                        )
                        .lineLimit(1)
                        .foregroundStyle(
                            selected
                                ? Color.primary : option.disabled ? Theme.faint : Color.secondary
                        )
                        .padding(.horizontal, small ? 10 : 12)
                        .padding(.vertical, small ? 4 : 6)
                        .frame(maxWidth: .infinity)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Theme.thumbFill)
                                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: thumb)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(SegmentButtonStyle(selected: selected))
                .disabled(option.disabled)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.controlFill)
        )
        .opacity(isEnabled ? 1 : 0.5)
        .animation(reduceMotion ? nil : Motion.thumb, value: selection)
        .accessibilityRepresentation {
            // A disabled option stays unselectable here too: the binding drops it, and macOS 14
            // also marks it disabled for assistive technologies.
            Picker(title, selection: enabledSelection) {
                ForEach(options) { option in
                    Text(verbatim: option.title)
                        .tag(Optional(option.value))
                        .modifier(SelectionDisabled(option.disabled))
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var enabledSelection: Binding<Value?> {
        Binding(
            get: { selection },
            set: { value in
                guard let value, options.contains(where: { $0.value == value && !$0.disabled })
                else { return }
                selection = value
            })
    }
}

private struct SelectionDisabled: ViewModifier {
    let disabled: Bool

    init(_ disabled: Bool) {
        self.disabled = disabled
    }

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.selectionDisabled(disabled)
        } else {
            content
        }
    }
}

/// Lays segments out in a row. Filling segments share the width equally when every label fits,
/// otherwise each keeps its label's width and the rest is shared, so a long label (as in
/// English) is not cut while a short neighbor has room to spare.
private struct SegmentsLayout: Layout {
    let spacing: CGFloat
    let fills: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified) }
        let natural = ideals.reduce(0) { $0 + $1.width } + gaps(subviews.count)
        let height = ideals.map(\.height).max() ?? 0
        guard fills, let width = proposal.width, width.isFinite else {
            return CGSize(width: natural, height: height)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let widths = self.widths(for: bounds.width, subviews: subviews)
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            subview.place(
                at: CGPoint(x: x, y: bounds.minY),
                proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }

    private func gaps(_ count: Int) -> CGFloat {
        spacing * CGFloat(max(count - 1, 0))
    }

    private func widths(for available: CGFloat, subviews: Subviews) -> [CGFloat] {
        let ideals = subviews.map { $0.sizeThatFits(.unspecified).width }
        guard !ideals.isEmpty else { return [] }
        let room = max(available - gaps(ideals.count), 0)
        let total = ideals.reduce(0, +)
        guard fills else {
            // Narrower than natural: shrink in proportion and let labels truncate.
            return total > room && total > 0 ? ideals.map { $0 * room / total } : ideals
        }
        let equal = room / CGFloat(ideals.count)
        if ideals.allSatisfy({ $0 <= equal }) {
            return Array(repeating: equal, count: ideals.count)
        }
        if total <= room {
            let extra = (room - total) / CGFloat(ideals.count)
            return ideals.map { $0 + extra }
        }
        return total > 0 ? ideals.map { $0 * room / total } : ideals
    }
}

// MARK: - Indicators

package struct PressureLabel: View {
    let pressure: ThermalPressure?

    private var color: Color {
        switch pressure {
        case .nominal: Theme.normalTemperature
        case .fair: Theme.power
        case .serious, .critical: Theme.alarm
        case .unknown, nil: Theme.faint
        }
    }

    package init(pressure: ThermalPressure?) {
        self.pressure = pressure
    }

    package var body: some View {
        let title = pressure?.title ?? String(localized: "等待读取")
        StatusPill(title: String(localized: "系统热压力 \(title)"), color: color)
            .motion(Motion.status, value: pressure, moves: false)
            .help("macOS 报告的系统热压力（thermalState），与温度、风扇转速是不同的量。")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("系统热压力")
            .accessibilityValue(title)
    }
}

package struct Readout: View {
    let label: String
    let value: String
    var unit: String? = nil
    var size: CGFloat = 22
    var color: Color = .primary
    var help: String? = nil

    package init(
        label: String, value: String, unit: String? = nil, size: CGFloat = 22,
        color: Color = .primary, help: String? = nil
    ) {
        self.label = label
        self.value = value
        self.unit = unit
        self.size = size
        self.color = color
        self.help = help
    }

    package var body: some View {
        let weight: NSFont.Weight = size >= 30 ? .light : .regular
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            RollingReadout(
                text: value,
                font: .instrumentDigits(size: size, weight: weight),
                color: NSColor(color),
                unit: value == DisplayFormat.unavailable ? nil : unit,
                unitFont: .instrumentDigits(size: max(11, size * 0.45), weight: weight))
        }
        .help(help ?? "")
        .accessibilityElement(children: .combine)
    }
}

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
    var tint: Color = Theme.fanColor(0)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    /// Visual speed only: a real fan at 3,600 RPM turns 60 times a second.
    static func degreesPerSecond(_ rpm: Double?) -> Double {
        guard let rpm, rpm.isFinite, rpm > 0 else { return 0 }
        // Coarse steps keep small RPM jitter from restarting the animation every sample.
        return (min(rpm, 12_000) * 0.1 / 10).rounded() * 10
    }

    package init(rpm: Double?, tint: Color = Theme.fanColor(0)) {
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

/// A track with a moving value marker and optional range and target markers.
package struct ScaleBar: View {
    package enum Ticks {
        case none
        case temperature(TemperatureUnit)
        case endpoints(String, String)
    }

    let fraction: Double?
    let color: Color
    var range: ClosedRange<Double>? = nil
    var secondary: Double? = nil
    var target: Double? = nil
    var ticks: Ticks = .none
    var height: CGFloat = 4
    var temperature = false

    package nonisolated static func fanRange(_ fan: FanReading) -> ClosedRange<Double>? {
        guard let minimum = fan.minimumRPM, let maximum = fan.maximumRPM, minimum.isFinite,
            maximum.isFinite, minimum >= 0, maximum > minimum
        else { return nil }
        return minimum...maximum
    }

    package nonisolated static func fraction(_ value: Double?, in range: ClosedRange<Double>?)
        -> Double?
    {
        guard let value, value.isFinite, value >= 0, let range else { return nil }
        return min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
    }

    package init(
        fraction: Double?, color: Color, range: ClosedRange<Double>? = nil,
        secondary: Double? = nil, target: Double? = nil, ticks: Ticks = .none,
        height: CGFloat = 4, temperature: Bool = false
    ) {
        self.fraction = fraction
        self.color = color
        self.range = range
        self.secondary = secondary
        self.target = target
        self.ticks = ticks
        self.height = height
        self.temperature =
            temperature
            || {
                if case .temperature = ticks { return true }
                return false
            }()
    }

    package var body: some View {
        VStack(spacing: 0) {
            GaugeBar(
                fraction: fraction, range: range, secondary: secondary, target: target,
                tint: NSColor(color), barHeight: height, temperature: temperature
            )
            .frame(height: 12)
            switch ticks {
            case .none:
                EmptyView()
            case .temperature(let unit):
                GeometryReader { geometry in
                    ForEach(Array(stride(from: 20, through: 110, by: 10)), id: \.self) { celsius in
                        let x =
                            geometry.size.width * TemperatureScale.gaugeFraction(Double(celsius))
                        Rectangle()
                            .fill(Theme.faint)
                            .frame(width: 1, height: 4)
                            .position(x: x, y: 2)
                        if [40, 60, 80, 100].contains(celsius) {
                            Text(
                                DisplayFormat.number(
                                    unit.value(fromCelsius: Double(celsius)), fractionDigits: 0)
                            )
                            .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                            .foregroundStyle(Theme.faint)
                            .position(x: x, y: 14)
                        }
                    }
                }
                .frame(height: 22)
            case .endpoints(let minimum, let maximum):
                HStack {
                    Text(minimum)
                    Spacer()
                    Text(maximum)
                }
                .font(.system(size: 11 + Theme.fontIncrease, design: .monospaced))
                .foregroundStyle(Theme.faint)
                .padding(.top, 3)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Sparkline

import Charts

/// A gap-aware monotone mini chart. Hidden surfaces retain their last rendered sample.
package struct Sparkline: View {
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    var tint: Color
    var minimumSpan: Double = 0
    var lineWidth: CGFloat = 1.5

    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.readingInterval) private var readingInterval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var snapshot: SparklineSnapshot?

    package init(
        points: [SeriesPoint], domain: ClosedRange<Date>, tint: Color,
        minimumSpan: Double = 0, lineWidth: CGFloat = 1.5
    ) {
        self.points = points
        self.domain = domain
        self.tint = tint
        self.minimumSpan = minimumSpan
        self.lineWidth = lineWidth
    }

    package var body: some View {
        let displayed = snapshot ?? makeSnapshot()
        let input = SparklineInput(points: points, domain: domain, minimumSpan: minimumSpan, interval: readingInterval)
        Chart {
            ForEach(displayed.points) { point in
                AreaMark(
                    x: .value("time", point.date),
                    yStart: .value("baseline", displayed.range.lowerBound),
                    yEnd: .value("value", point.value),
                    series: .value("segment", point.segmentKey))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(
                        colors: [tint.opacity(0.22), tint.opacity(0)],
                        startPoint: .top, endPoint: .bottom))
                LineMark(
                    x: .value("time", point.date), y: .value("value", point.value),
                    series: .value("segment", point.segmentKey))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
            }
        }
        .chartXScale(domain: displayed.domain, range: .plotDimension(padding: 5))
        .chartYScale(domain: displayed.range, range: .plotDimension(padding: 5))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .transaction { $0.animation = nil }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let point = displayed.points.last,
                    let x = proxy.position(forX: point.date), let y = proxy.position(forY: point.value)
                {
                    let frame = geometry[proxy.plotAreaFrame]
                    ZStack {
                        Circle().fill(tint.opacity(0.30)).frame(width: 8, height: 8)
                        Circle().fill(tint).frame(width: 3, height: 3)
                    }
                    .position(x: frame.minX + x, y: frame.minY + y)
                    .animation(surfaceIsActive && !reduceMotion ? DesignTokens.Motion.standard : nil,
                               value: point.date)
                }
            }
            .allowsHitTesting(false)
        }
        .accessibilityHidden(true)
        .onAppear { if snapshot == nil { snapshot = displayed } }
        .onChange(of: input) { _ in refresh() }
        .onChange(of: surfaceIsActive) { active in if active { refresh() } }
    }

    private func makeSnapshot() -> SparklineSnapshot {
        let line = RenderedChartSeries.prepare(
            [.init(id: "sparkline", name: "", color: tint, points: points)],
            domain: domain, interval: readingInterval)[0]
        var low = Double.infinity
        var high = -Double.infinity
        for point in line.points {
            low = min(low, point.value)
            high = max(high, point.value)
        }
        if !low.isFinite { low = 0; high = 1 } // Empty domain only; never emitted as a data value.
        let span = max(minimumSpan.isFinite ? minimumSpan : 0, high - low, 1e-9)
        let middle = low / 2 + high / 2
        return SparklineSnapshot(
            points: line.points, domain: domain, range: (middle - span / 2)...(middle + span / 2))
    }

    private func refresh() {
        guard surfaceIsActive else { return }
        snapshot = makeSnapshot()
    }
}

private struct SparklineInput: Equatable {
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    let minimumSpan: Double
    let interval: TimeInterval
}

private struct SparklineSnapshot {
    let points: [RenderedChartPoint]
    let domain: ClosedRange<Date>
    let range: ClosedRange<Double>
}
