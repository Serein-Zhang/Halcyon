import AppKit
import HalcyonCore
import SwiftUI

/// Consistent page title, explanatory line, trailing actions and a centered 1120-point content
/// column. It deliberately does not own scrolling so pages can choose their own scroll behavior.
package struct PageScaffold<Actions: View, Content: View>: View {
    let title: String
    let subtitle: String?
    let actions: Actions
    let content: Content

    package init(
        title: String, subtitle: String? = nil,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.actions = actions()
        self.content = content()
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                    heading
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: DesignTokens.Spacing.x3)
                    actions
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    heading
                    actions
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            content
        }
        .frame(maxWidth: 1120, alignment: .leading)
        .padding(DesignTokens.Spacing.pagePadding)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(title)
                .font(DesignTokens.TypeSize.pageTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension PageScaffold where Actions == EmptyView {
    package init(
        title: String, subtitle: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title: title, subtitle: subtitle, actions: { EmptyView() }, content: content)
    }
}

/// A compact card-header row that keeps the symbol, title and optional trailing control aligned.
package struct CardHeaderRow<Trailing: View>: View {
    let title: String
    let symbol: String?
    let tint: Color
    let trailing: Trailing

    package init(
        _ title: String, symbol: String? = nil, tint: Color = DesignTokens.Colors.textSecondary,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.trailing = trailing()
    }

    package var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DesignTokens.Spacing.x2)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension CardHeaderRow where Trailing == EmptyView {
    package init(
        _ title: String, symbol: String? = nil, tint: Color = DesignTokens.Colors.textSecondary
    ) {
        self.init(title, symbol: symbol, tint: tint) { EmptyView() }
    }
}

/// New card surface. Dark cards use a top edge highlight and hairline; light cards use a soft
/// shadow without an outline. Supplying an action turns the entire card into a keyboard button.
package struct DesignCard<Header: View, Content: View, Footer: View>: View {
    let header: Header
    let content: Content
    let footer: Footer
    let action: (() -> Void)?
    let selected: Bool
    let hoverable: Bool
    let tint: Color

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(
        selected: Bool = false, hoverable: Bool? = nil,
        tint: Color = DesignTokens.Colors.accent, action: (() -> Void)? = nil,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.selected = selected
        self.hoverable = hoverable ?? (action != nil)
        self.tint = tint
        self.action = action
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    @ViewBuilder
    package var body: some View {
        if let action {
            Button(action: action) { surface }
                .buttonStyle(PressScaleButtonStyle())
                .focusable()
        } else {
            surface
        }
    }

    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.card, style: .continuous)
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            header
            content
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DesignTokens.Spacing.cardPadding)
        .clipShape(shape)
        .background {
            shape.fill(DesignTokens.Colors.surface)
                .shadow(
                    color: colorScheme == .light ? DesignTokens.Colors.lightShadow : .clear,
                    radius: 10, x: 0, y: 2
                )
                .overlay {
                    shape.fill(DesignTokens.Colors.hoverFill)
                        .opacity(isHovering && hoverable ? 1 : 0)
                }
                .overlay {
                    if action != nil && hoverable {
                        PointerGlow(tint: tint, cornerRadius: DesignTokens.Corner.card)
                    }
                }
        }
        .overlay(alignment: .top) {
            if colorScheme == .dark {
                Rectangle()
                    .fill(DesignTokens.Colors.edgeHighlight)
                    .frame(height: 1 / max(displayScale, 1))
                    .padding(.horizontal, DesignTokens.Corner.card)
            }
        }
        .overlay {
            if selected {
                shape.strokeBorder(tint, lineWidth: 1.5)
            } else if colorScheme == .dark {
                shape.strokeBorder(
                    DesignTokens.Colors.hairline, lineWidth: 1 / max(displayScale, 1))
            }
        }
        .contentShape(shape)
        .onHover { hovering in
            guard hoverable else { return }
            isHovering = hovering
        }
        .animation(
            DesignTokens.Motion.animation(
                for: isHovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
            value: isHovering)
    }
}
extension DesignCard where Footer == EmptyView {
    package init(
        selected: Bool = false, hoverable: Bool? = nil,
        tint: Color = DesignTokens.Colors.accent, action: (() -> Void)? = nil,
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            selected: selected, hoverable: hoverable, tint: tint, action: action,
            header: header, content: content, footer: { EmptyView() })
    }
}

extension DesignCard where Header == EmptyView, Footer == EmptyView {
    package init(
        selected: Bool = false, hoverable: Bool? = nil,
        tint: Color = DesignTokens.Colors.accent, action: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            selected: selected, hoverable: hoverable, tint: tint, action: action,
            header: { EmptyView() }, content: content, footer: { EmptyView() })
    }
}

/// Text-valued readout to accommodate units chosen by each page; nil means unknown and suppresses
/// both a numeric zero fallback and its unit.
package struct DesignReadout: View {
    let label: String?
    let value: String?
    let numericValue: Double?
    let unit: String?
    let size: CGFloat
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(
        label: String? = nil, value: String?, numericValue: Double? = nil,
        unit: String? = nil, size: CGFloat = DesignTokens.TypeSize.cardReadout,
        color: Color = DesignTokens.Colors.textPrimary
    ) {
        self.label = label
        self.value = value
        self.numericValue = numericValue
        self.unit = unit
        self.size = size
        self.color = color
    }

    package var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            if let label {
                Text(label)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
                readingText
                    .font(.system(size: size, weight: .semibold))
                    .monospacedDigit()
                    .tracking(size >= 40 ? -0.5 : 0)
                    .foregroundStyle(value == nil ? DesignTokens.Colors.textTertiary : color)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if value != nil, let unit {
                    Text(unit)
                        .font(.system(size: max(11, size * 0.52), weight: .regular))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .animation(
            reduceMotion
                ? nil : DesignTokens.Motion.animation(for: .standard, reduceMotion: false),
            value: numericValue
        )
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var readingText: some View {
        let displayed = value ?? String(localized: "—")
        if #available(macOS 14.0, *), let numericValue, !reduceMotion {
            Text(verbatim: displayed)
                .contentTransition(.numericText(value: numericValue))
        } else {
            Text(verbatim: displayed)
        }
    }
}

/// A compact key metric card with a 32-point gap-aware trend line.
package struct KeyReadoutTile: View {
    let title: String
    let value: String?
    let numericValue: Double?
    let unit: String?
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    let tint: Color
    let readoutColor: Color?
    let subtitle: String?
    let scale: LiveChartScale?
    let action: (() -> Void)?

    package init(
        title: String, value: String?, numericValue: Double? = nil, unit: String? = nil,
        points: [SeriesPoint], domain: ClosedRange<Date>, tint: Color,
        readoutColor: Color? = nil, subtitle: String? = nil,
        scale: LiveChartScale? = nil, action: (() -> Void)? = nil
    ) {
        self.title = title
        self.value = value
        self.numericValue = numericValue
        self.unit = unit
        self.points = points
        self.domain = domain
        self.tint = tint
        self.readoutColor = readoutColor
        self.subtitle = subtitle
        self.scale = scale
        self.action = action
    }

    package var body: some View {
        DesignCard(tint: tint, action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(subtitle)
                }
                Spacer(minLength: 0)
                if action != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.textTertiary.opacity(0.75))
                        .accessibilityHidden(true)
                }
            }
            .frame(height: 16, alignment: .leading)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                DesignReadout(
                    value: value, numericValue: numericValue, unit: unit, size: 24,
                    color: readoutColor ?? DesignTokens.Colors.textPrimary)
                Spacer(minLength: DesignTokens.Spacing.x3)
                Sparkline(points: points, domain: domain, tint: tint, scale: scale)
                    .frame(height: 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// Absolute-temperature arc. Unknown readings leave the track empty and show an em dash.
package struct TemperatureGauge: View {
    let celsius: Double?
    let range: ClosedRange<Double>
    let lineWidth: CGFloat
    let unit: TemperatureUnit
    let fractionDigits: Int

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(
        celsius: Double?, range: ClosedRange<Double> = TemperatureRamp.gaugeRange,
        lineWidth: CGFloat = 8, unit: TemperatureUnit = .celsius,
        fractionDigits: Int = 0
    ) {
        self.celsius = celsius
        self.range = range
        self.lineWidth = lineWidth
        self.unit = unit
        self.fractionDigits = max(0, fractionDigits)
    }

    package var body: some View {
        let value = celsius.flatMap { $0.isFinite ? $0 : nil }
        let fraction = value.flatMap { TemperatureRamp.fraction($0, in: range) } ?? 0
        let stops =
            value.map { TemperatureRamp.stops(through: $0, in: range, scheme: colorScheme) } ?? []
        let fallback = Gradient(stops: [
            .init(color: DesignTokens.Colors.textTertiary, location: 0),
            .init(color: DesignTokens.Colors.textTertiary, location: 1),
        ])
        let readoutSize: CGFloat = fractionDigits > 0 ? 30 : 44
        return ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(
                    DesignTokens.Colors.hairline,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: fraction * 0.75)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(stops: stops.isEmpty ? fallback.stops : stops),
                        center: .center, startAngle: .degrees(0),
                        endAngle: .degrees(max(fraction * 270, 0.001))),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(135))
            DesignReadout(
                value: value.map {
                    DisplayFormat.temperatureValue($0, unit: unit, fractionDigits: fractionDigits)
                },
                numericValue: value.map(unit.value(fromCelsius:)),
                unit: unit.symbol, size: readoutSize,
                color: value.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                    ?? DesignTokens.Colors.textTertiary
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(
            surfaceIsActive && !reduceMotion
                ? DesignTokens.Motion.animation(for: .emphasized, reduceMotion: false) : nil,
            value: value
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "温度"))
    }
}

/// A load bar whose opacity carries intensity while hue stays in its data category.
package struct LoadIntensityBar: View {
    let fraction: Double?
    let tint: Color
    let statusColor: Color?
    let height: CGFloat

    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    package init(
        fraction: Double?, tint: Color, statusColor: Color? = nil,
        height: CGFloat = 6
    ) {
        self.fraction = fraction
        self.tint = tint
        self.statusColor = statusColor
        self.height = height
    }

    package var body: some View {
        GeometryReader { geometry in
            let valid = fraction.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil } ?? 0
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.Colors.hairline)
                Capsule()
                    .fill(LoadIntensityGradient.make(tint: tint, statusColor: statusColor))
                    .frame(width: geometry.size.width * valid)
            }
        }
        .frame(height: height)
        .animation(
            surfaceIsActive && !reduceMotion
                ? DesignTokens.Motion.animation(for: .standard, reduceMotion: false) : nil,
            value: fraction
        )
        .accessibilityHidden(true)
    }
}

/// A compact label that pairs a status word with its semantic color.
package struct StatusCapsule: View {
    let title: String
    let color: Color

    package init(title: String, color: Color) {
        self.title = title
        self.color = color
    }

    package var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
        }
        .padding(.horizontal, DesignTokens.Spacing.x3)
        .padding(.vertical, DesignTokens.Spacing.x1)
        .background(
            color.opacity(0.12), in: RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule))
    }
}

/// Quiet explanatory content for an empty data set; callers provide localized copy.
package struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

    package init(symbol: String, title: String, message: String) {
        self.symbol = symbol
        self.title = title
        self.message = message
    }

    package var body: some View {
        VStack(spacing: DesignTokens.Spacing.x3) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(message)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .accessibilityElement(children: .combine)
    }
}

package struct HairlineDivider: View {
    package enum Axis: Equatable { case horizontal, vertical }

    let axis: Axis
    @Environment(\.displayScale) private var displayScale

    package init(_ axis: Axis = .horizontal) { self.axis = axis }

    package var body: some View {
        Rectangle()
            .fill(DesignTokens.Colors.hairline)
            .frame(
                width: axis == .vertical ? 1 / max(displayScale, 1) : nil,
                height: axis == .horizontal ? 1 / max(displayScale, 1) : nil
            )
            .accessibilityHidden(true)
    }
}

/// Focus-visible sidebar row behavior. Selected rows use a restrained 12% accent ground.
package struct SidebarRowButtonStyle: ButtonStyle {
    let selected: Bool

    package init(selected: Bool = false) { self.selected = selected }

    package func makeBody(configuration: Configuration) -> some View {
        SidebarRowButtonAppearance(
            label: configuration.label, selected: selected, pressed: configuration.isPressed)
    }
}

private struct SidebarRowButtonAppearance<Label: View>: View {
    let label: Label
    let selected: Bool
    let pressed: Bool

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let state = InteractionState(
            isHovered: hovering, isPressed: pressed, isEnabled: isEnabled,
            allowsMotion: !reduceMotion)
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        return
            label
            .foregroundStyle(
                selected && !state.pressed
                    ? DesignTokens.Colors.accentText
                    : state.hovered || state.pressed
                        ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary
            )
            .padding(.horizontal, DesignTokens.Spacing.x3)
            .padding(.vertical, DesignTokens.Spacing.x2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    shape.fill(DesignTokens.Colors.accentSurface)
                        .opacity(selected ? 1 : 0)
                    shape.fill(DesignTokens.Colors.hoverFill)
                        .opacity(!selected && state.hovered && !state.pressed ? 1 : 0)
                    shape.fill(DesignTokens.Colors.pressFill)
                        .opacity(state.pressed ? 1 : 0)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                    .strokeBorder(
                        DesignTokens.Colors.accentFill.opacity(focused ? 1 : 0), lineWidth: 2)
            }
            .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control))
            .onHover { hovering = $0 }
            .scaleEffect(state.scale(pressed: 0.985))
            .opacity(isEnabled ? 1 : 0.4)
            .animation(
                DesignTokens.Motion.animation(
                    for: hovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
                value: hovering
            )
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: pressed
            )
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: selected)
    }
}

/// Press feedback shared by icon and text buttons. Reduce Motion retains only a faint opacity cue.
package struct PressScaleButtonStyle: ButtonStyle {
    package init() {}

    package func makeBody(configuration: Configuration) -> some View {
        PressScaleAppearance(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct PressScaleAppearance<Label: View>: View {
    let label: Label
    let pressed: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label
            .scaleEffect(
                DesignTokens.Motion.pressScale(pressed: pressed, reduceMotion: reduceMotion)
            )
            .opacity(pressed && reduceMotion ? 0.78 : 1)
            .animation(
                DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion),
                value: pressed)
    }
}
