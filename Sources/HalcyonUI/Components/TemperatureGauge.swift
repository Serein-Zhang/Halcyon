import HalcyonCore
import SwiftUI

/// Absolute-temperature arc. Unknown readings leave the track empty and show an em dash.
///
/// The arc moves to each sample without a spring. Readings arrive every few seconds and move
/// the arc by a few degrees; a SwiftUI spring re-rasterized the surrounding drawing layer on the
/// main thread for every frame of its second-long settle (measured offscreen: ~19 ms of every
/// 30 ms on the overview). A Core Animation `strokeEnd` arc could bring motion back for free.
package struct TemperatureGauge: View {
    let celsius: Double?
    let range: ClosedRange<Double>
    let lineWidth: CGFloat
    let unit: TemperatureUnit
    let fractionDigits: Int

    @Environment(\.colorScheme) private var colorScheme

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
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(localized: "温度"))
    }
}

