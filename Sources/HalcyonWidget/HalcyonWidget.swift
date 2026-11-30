import AppKit
import Charts
import SwiftUI
import WidgetKit

private struct HalcyonWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?

    var isStale: Bool {
        guard let snapshot else { return true }
        return date.timeIntervalSince(snapshot.sampledAt) >= 180
    }
}

private struct HalcyonWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> HalcyonWidgetEntry {
        HalcyonWidgetEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (HalcyonWidgetEntry) -> Void) {
        completion(HalcyonWidgetEntry(date: Date(), snapshot: WidgetSharedStorage.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HalcyonWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSharedStorage.load()
        var entries = [HalcyonWidgetEntry(date: now, snapshot: snapshot)]
        if let snapshot {
            let expires = snapshot.sampledAt.addingTimeInterval(180)
            if expires > now { entries.append(HalcyonWidgetEntry(date: expires, snapshot: snapshot)) }
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(900))))
    }
}

private struct HalcyonWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: HalcyonWidgetEntry

    private var palette: WidgetPalette { WidgetPalette(scheme: colorScheme) }
    private var usable: WidgetSnapshot? { entry.isStale ? nil : entry.snapshot }
    private var temperatureColor: Color {
        palette.temperature(usable?.temperature) ?? palette.tertiary
    }
    private var status: String {
        if entry.isStale {
            return entry.snapshot == nil ? String(localized: "等待数据") : String(localized: "数据已过期")
        }
        return usable?.mode ?? "—"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemMedium ? 8 : 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("清晏", systemImage: "fanblades")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.primary)
                Spacer(minLength: 0)
                if family == .systemMedium { statusLabel }
            }
            if family == .systemMedium {
                mediumReadings
                TemperatureChart(
                    points: usable?.temperatureHistory ?? [], color: signal(temperatureColor))
                    .frame(height: 24)
                    .widgetAccentable()
                    .accessibilityLabel("温度历史")
            } else {
                metric("芯片温度", value: formatted(usable?.temperature, digits: 0),
                       unit: "°C", size: 32, color: temperatureColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("风扇转速")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.secondary)
                    fanValue(size: 16)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 2) {
                if family != .systemMedium { statusLabel }
                if let snapshot = entry.snapshot {
                    HStack(spacing: 3) {
                        Text("更新于")
                        Text(snapshot.sampledAt, style: .relative)
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(renderingMode == .accented ? palette.secondary : palette.tertiary)
                    .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { palette.surface }
    }

    private var statusLabel: some View {
        Text(status)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(entry.isStale && entry.snapshot != nil ? signal(palette.attention) : palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var mediumReadings: some View {
        HStack(alignment: .top, spacing: 16) {
            metric("芯片温度", value: formatted(usable?.temperature, digits: 0),
                   unit: "°C", size: 40, color: temperatureColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("风扇转速")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.secondary)
                    fanValue(size: 20)
                }
                .accessibilityElement(children: .combine)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("系统功耗")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.secondary)
                    value(formatted(usable?.systemWatts, digits: 1), unit: "W",
                          size: 17, color: palette.power)
                }
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func fanValue(size: CGFloat) -> some View {
        let summary = usable
        let fans = summary?.fans.sorted { $0.id < $1.id } ?? []
        let hasReading = summary?.fanState == .available && fans.contains { $0.rpm?.isFinite == true }
        if summary?.fanState == .fanless {
            value(String(localized: "无风扇"), unit: "", size: size, color: palette.secondary)
        } else if hasReading {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                ForEach(fans, id: \.id) { fan in
                    if fan.id != fans.first?.id {
                        Text("/").foregroundStyle(palette.tertiary)
                    }
                    Text(formatted(fan.rpm, digits: 0) ?? "—")
                        .foregroundStyle(fan.rpm?.isFinite == true ? signal(palette.fan) : palette.tertiary)
                        .widgetAccentable(fan.rpm?.isFinite == true)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .layoutPriority(1)
                }
                Text("RPM")
                    .font(.system(size: max(size * 0.5, 10), weight: .medium))
                    .foregroundStyle(palette.secondary)
                    .fixedSize()
            }
            .font(.system(size: size, weight: .semibold))
            .monospacedDigit()
        } else {
            value(nil, unit: "", size: size, color: palette.tertiary)
        }
    }

    private func metric(_ label: LocalizedStringKey, value text: String?, unit: String,
                        size: CGFloat, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.secondary)
            value(text, unit: unit, size: size, color: color)
        }
        .accessibilityElement(children: .combine)
    }

    private func value(_ text: String?, unit: String, size: CGFloat, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(text ?? "—")
                .font(.system(size: size, weight: .semibold))
                .tracking(size >= 36 ? -0.5 : 0)
                .monospacedDigit()
                .foregroundStyle(text == nil ? palette.tertiary : signal(color))
                .widgetAccentable(text != nil)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
            if text != nil, !unit.isEmpty {
                Text(unit)
                    .font(.system(size: max(size * 0.5, 10), weight: .medium))
                    .foregroundStyle(palette.secondary)
                    .fixedSize()
            }
        }
    }

    private func signal(_ color: Color) -> Color {
        renderingMode == .accented ? .primary : color
    }

    private func formatted(_ value: Double?, digits: Int) -> String? {
        guard let value, value.isFinite else { return nil }
        return value.formatted(.number.precision(.fractionLength(digits)))
    }
}

/// This extension is built without HalcyonUI. Keep this small palette in sync with DESIGN §3
/// and HalcyonUI's TemperatureRamp (absolute °C anchors, perceptual OKLab interpolation).
private struct WidgetPalette {
    let scheme: ColorScheme

    var surface: Color { color(dark: 0x15181D, light: 0xFFFFFF) }
    var primary: Color { color(dark: 0xECEFF3, light: 0x0F1115) }
    var secondary: Color { color(dark: 0x9BA3AF, light: 0x5B6270) }
    var tertiary: Color { color(dark: 0x6B7280, light: 0x8A909C) }
    var fan: Color { color(dark: 0x5EEAD4, light: 0x0F9488) }
    var power: Color { color(dark: 0xD9B26A, light: 0xA57F2E) }
    var attention: Color { color(dark: 0xF5A524, light: 0xC77700) }

    private static let anchors: [(celsius: Double, dark: UInt32, light: UInt32)] = [
        (45, 0x38BDF8, 0x32AADF), (60, 0x2DD4BF, 0x29BFAC),
        (75, 0xFBBF24, 0xE2AC20), (88, 0xFB923C, 0xE28336),
        (98, 0xF43F5E, 0xDC3955),
    ]

    private func color(dark: UInt32, light: UInt32) -> Color {
        Color(nsColor: Self.nsColor(scheme == .dark ? dark : light))
    }

    private static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255,
                green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    func temperature(_ celsius: Double?) -> Color? {
        guard let celsius, celsius.isFinite else { return nil }
        let anchors = Self.anchors
        if celsius <= anchors[0].celsius {
            return color(dark: anchors[0].dark, light: anchors[0].light)
        }
        for index in 1..<anchors.count where celsius <= anchors[index].celsius {
            let lower = anchors[index - 1]
            let upper = anchors[index]
            let start = Self.lab(Self.nsColor(scheme == .dark ? lower.dark : lower.light))
            let end = Self.lab(Self.nsColor(scheme == .dark ? upper.dark : upper.light))
            let fraction = (celsius - lower.celsius) / (upper.celsius - lower.celsius)
            return Color(nsColor: Self.rgb(start + (end - start) * fraction))
        }
        let last = anchors[anchors.count - 1]
        return color(dark: last.dark, light: last.light)
    }

    private static func lab(_ color: NSColor) -> SIMD3<Double> {
        func linear(_ value: CGFloat) -> Double {
            let value = Double(value)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(color.redComponent), g = linear(color.greenComponent), b = linear(color.blueComponent)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private static func rgb(_ lab: SIMD3<Double>) -> NSColor {
        let l = pow(lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z, 3)
        let m = pow(lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z, 3)
        let s = pow(lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z, 3)
        func encoded(_ value: Double) -> CGFloat {
            let value = min(max(value, 0), 1)
            return CGFloat(value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055)
        }
        return NSColor(
            srgbRed: encoded(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            green: encoded(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            blue: encoded(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s), alpha: 1)
    }
}

private struct TemperatureChart: View {
    let points: [WidgetSnapshot.TemperaturePoint]
    let color: Color

    private struct Sample: Identifiable {
        let id: Int
        let segment: Int
        let date: Date
        let celsius: Double
    }

    private var samples: [Sample] {
        let intervals = zip(points, points.dropFirst()).compactMap { first, second -> TimeInterval? in
            let delta = second.date.timeIntervalSince(first.date)
            return delta > 0 ? delta : nil
        }.sorted()
        let maximumGap = intervals.isEmpty ? TimeInterval.infinity : intervals[intervals.count / 2] * 2
        var result: [Sample] = []
        result.reserveCapacity(points.count)
        var segment = 0
        var previous: Date?
        for (index, point) in points.enumerated() {
            guard let celsius = point.celsius, celsius.isFinite else {
                segment += 1
                previous = nil
                continue
            }
            if let previous, point.date.timeIntervalSince(previous) > maximumGap { segment += 1 }
            result.append(Sample(id: index, segment: segment, date: point.date, celsius: celsius))
            previous = point.date
        }
        return result
    }

    var body: some View {
        let samples = samples
        Chart {
            ForEach(samples) { point in
                LineMark(x: .value("Time", point.date), y: .value("°C", point.celsius),
                         series: .value("Segment", point.segment))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(color)
            }
            if let latest = samples.last, latest.id == points.count - 1 {
                PointMark(x: .value("Time", latest.date), y: .value("°C", latest.celsius))
                    .symbolSize(40)
                    .foregroundStyle(color.opacity(0.3))
                PointMark(x: .value("Time", latest.date), y: .value("°C", latest.celsius))
                    .symbolSize(10)
                    .foregroundStyle(color)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: domain(samples))
        .chartLegend(.hidden)
        .padding(.vertical, 4)
        .transaction { $0.animation = nil }
    }

    private func domain(_ samples: [Sample]) -> ClosedRange<Double> {
        // A widget has no persistent view state for scale hysteresis. Use the stable physical
        // range instead of magnifying every small fluctuation; only out-of-range data expands it.
        var lower = 20.0
        var upper = 110.0
        for sample in samples {
            lower = min(lower, (sample.celsius / 10).rounded(.down) * 10)
            upper = max(upper, (sample.celsius / 10).rounded(.up) * 10)
        }
        return lower...upper
    }
}

@main
struct HalcyonWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HalcyonOverview", provider: HalcyonWidgetProvider()) { entry in
            HalcyonWidgetView(entry: entry)
        }
        .configurationDisplayName("清晏监测")
        .description("查看芯片温度、风扇转速和当前模式。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
