import AppKit
import Charts
import SwiftUI
import WidgetKit

struct HalcyonWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?

    var readings: WidgetReadings { WidgetReadings(snapshot, at: date) }
}

struct HalcyonWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> HalcyonWidgetEntry {
        HalcyonWidgetEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (HalcyonWidgetEntry) -> Void) {
        completion(HalcyonWidgetEntry(date: Date(), snapshot: WidgetSharedStorage.load()))
    }

    /// The app reloads timelines after it writes; the second entry turns live readings into「—」once
    /// they are older than `WidgetSnapshot.staleInterval`, even if no reload arrives.
    func getTimeline(in context: Context, completion: @escaping (Timeline<HalcyonWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSharedStorage.load()
        var entries = [HalcyonWidgetEntry(date: now, snapshot: snapshot)]
        if let snapshot, WidgetFreshness(snapshot, at: now) == .live {
            entries.append(HalcyonWidgetEntry(
                date: snapshot.sampledAt.addingTimeInterval(WidgetSnapshot.staleInterval), snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(900))))
    }
}

struct HalcyonWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: HalcyonWidgetEntry

    var body: some View {
        HalcyonWidgetContent(
            readings: entry.readings, now: entry.date, family: family,
            palette: WidgetPalette(scheme: colorScheme, renderingMode: renderingMode))
            .containerBackground(for: .widget) { WidgetPalette(scheme: colorScheme, renderingMode: .fullColor).surface }
    }
}

/// The widget body without WidgetKit environment, so every family and state can be rendered off screen.
struct HalcyonWidgetContent: View {
    let readings: WidgetReadings
    let now: Date
    let family: WidgetFamily
    let palette: WidgetPalette

    var body: some View {
        Group {
            switch family {
            case .systemSmall: small
            case .systemLarge: large
            case .systemExtraLarge: extraLarge
            default: medium
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The status word leads every family, so a tap outside a reading opens the overview.
        .widgetURL(WidgetLink.url(page: "overview"))
    }

    // MARK: Families

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusHeader(size: 13, reasonLines: 0)
            Spacer(minLength: 6)
            temperatureBlock(size: 34)
            Spacer(minLength: 6)
            fanBlock(size: 15)
            Spacer(minLength: 6)
            footer
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                statusHeader(size: 13, reasonLines: readings.freshness == .live ? 1 : 0)
                Spacer(minLength: 4)
                footer.layoutPriority(1)
            }
            Spacer(minLength: 8)
            HStack(alignment: .top, spacing: 16) {
                link("sensors") {
                    temperatureBlock(size: 40)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 8) {
                    link("fanControl") { fanBlock(size: 15) }
                    link("sensors") { pressureBlock(size: 15) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 8)
            if readings.freshness == .live {
                link("sensors") {
                    TemperatureTrend(readings: readings, palette: palette)
                        .frame(height: 28)
                }
            } else if let reason = headline.2 {
                // Without live data the trend slot carries what to do next, in full.
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .bottomLeading)
            }
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 0) {
            statusHeader(size: 18, reasonLines: 2)
            Spacer(minLength: 12)
            link("sensors") { temperatureBlock(size: 52) }
            Spacer(minLength: 12)
            readingGrid
            Spacer(minLength: 12)
            trendSection
            Spacer(minLength: 8)
            footer
        }
    }

    private var extraLarge: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 0) {
                statusHeader(size: 18, reasonLines: 2)
                Spacer(minLength: 12)
                link("sensors") { temperatureBlock(size: 52) }
                Spacer(minLength: 12)
                readingGrid
                Spacer(minLength: 8)
                footer
            }
            .frame(width: 300, alignment: .leading)
            trendSection
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var readingGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            GridRow {
                link("fanControl") { fanBlock(size: 15) }
                link("sensors") { pressureBlock(size: 15) }
            }
            GridRow {
                link("batteryPower") { powerBlock(size: 15) }
                link("fanControl") { modeBlock(size: 15) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var trendSection: some View {
        link("sensors") {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("近 60 分钟")
                    Spacer(minLength: 8)
                    if let peak = TemperatureTrend.peak(readings.history),
                        let text = WidgetFormat.temperature(peak, unit: readings.unit)
                    {
                        Text("最高 \(text) \(WidgetFormat.unitSymbol(readings.unit))")
                            .monospacedDigit()
                    }
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.tertiary)
                .lineLimit(1)
                TemperatureTrend(readings: readings, palette: palette)
                    .frame(maxHeight: .infinity)
            }
        }
    }

    // MARK: Pieces

    /// Status word with its colored dot, or what the widget knows when it has no live data.
    private func statusHeader(size: CGFloat, reasonLines: Int) -> some View {
        let (title, color, reason) = headline
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: size * 0.46, height: size * 0.46)
                    .alignmentGuide(.firstTextBaseline) { _ in size * 0.58 }
                    .widgetAccentable()
                Text(title)
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(readings.freshness == .live && readings.statusLevel != nil ? AnyShapeStyle(color) : palette.primary)
                    .widgetAccentable()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                if reasonLines == 1, let reason {
                    Text(reason)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            if reasonLines > 1, let reason {
                Text(reason)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(reasonLines)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var headline: (String, Color, String?) {
        switch readings.freshness {
        case .waiting:
            return (String(localized: "等待数据"), palette.tertiaryColor, String(localized: "打开清晏后显示读数"))
        case .stale:
            return (String(localized: "数据未更新"), palette.attention, String(localized: "清晏没有按时写出新读数"))
        case .stopped:
            return (String(localized: "清晏未运行"), palette.tertiaryColor, String(localized: "打开清晏后继续更新"))
        case .live:
            guard let level = readings.statusLevel else {
                return ("—", palette.tertiaryColor, nil)
            }
            return (level.title, palette.status(level), readings.statusReason)
        }
    }

    private func temperatureBlock(size: CGFloat) -> some View {
        let text = WidgetFormat.temperature(readings.temperature, unit: readings.unit)
        let title = readings.temperatureSourceTitle
        return VStack(alignment: .leading, spacing: 1) {
            label("主温度", value: title)
            reading(text, unit: WidgetFormat.unitSymbol(readings.unit), size: size,
                    color: palette.temperature(readings.temperature))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.map { Text(verbatim: $0) } ?? Text("主温度"))
        .accessibilityValue(text.map { "\($0) \(WidgetFormat.unitSymbol(readings.unit))" } ?? String(localized: "不可读"))
    }

    private func fanBlock(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            label("风扇实际转速")
            switch readings.fans {
            case .fanless:
                Text("无风扇")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
            case .unknown:
                reading(nil, unit: "", size: size, color: nil)
            case .speeds(let speeds):
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    ForEach(Array(speeds.enumerated()), id: \.offset) { index, rpm in
                        if index > 0 { Text("/").foregroundStyle(palette.tertiary) }
                        Text(WidgetFormat.rpm(rpm) ?? "—")
                            .foregroundStyle(rpm == nil ? palette.tertiary : palette.primary)
                    }
                    Text("RPM")
                        .font(.system(size: unitSize(size), weight: .medium))
                        .foregroundStyle(palette.secondary)
                }
                .font(.system(size: size, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("风扇实际转速")
        .accessibilityValue(fanAccessibilityValue)
    }

    private var fanAccessibilityValue: String {
        switch readings.fans {
        case .fanless: String(localized: "无风扇")
        case .unknown: String(localized: "不可读")
        case .speeds(let speeds):
            speeds.map { WidgetFormat.rpm($0).map { "\($0) RPM" } ?? String(localized: "不可读") }
                .joined(separator: ", ")
        }
    }

    private func pressureBlock(size: CGFloat) -> some View {
        let title = readings.pressure?.title
        return VStack(alignment: .leading, spacing: 1) {
            label("系统热压力")
            Text(title ?? "—")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(title == nil ? palette.tertiary : palette.pressure(readings.pressure))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("系统热压力")
        .accessibilityValue(title ?? String(localized: "不可读"))
    }

    private func powerBlock(size: CGFloat) -> some View {
        let text = WidgetFormat.watts(readings.systemWatts)
        return VStack(alignment: .leading, spacing: 1) {
            label("系统功耗")
            reading(text, unit: "W", size: size, color: nil)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("系统功耗")
        .accessibilityValue(text.map { "\($0) W" } ?? String(localized: "不可读"))
    }

    private func modeBlock(size: CGFloat) -> some View {
        // A fanless Mac has no fan mode to report, whatever title the app wrote.
        let text = readings.fans == .fanless ? String(localized: "不适用") : readings.mode
        return VStack(alignment: .leading, spacing: 1) {
            label("风扇模式")
            Text(text ?? "—")
                .font(.system(size: size, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(readings.mode == nil || readings.fans == .fanless ? palette.tertiary : palette.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("风扇模式")
        .accessibilityValue(text ?? String(localized: "不可读"))
    }

    /// Sample time for live data; last sample or quit time otherwise. Never a relative, ticking clock.
    private var footer: some View {
        Group {
            if let date = readings.updatedAt {
                let time = Self.time(date, now: now)
                switch readings.freshness {
                case .live: Text("更新于 \(time)")
                default: Text("最后更新 \(time)")
                }
            } else {
                Text(verbatim: "")
            }
        }
        .font(.system(size: 10, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(palette.tertiary)
        .lineLimit(1)
        .fixedSize()
    }

    private static func time(_ date: Date, now: Date) -> String {
        Calendar.current.isDate(date, inSameDayAs: now)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }

    private func label(_ key: LocalizedStringKey, value: String? = nil) -> some View {
        (value.map { Text(verbatim: $0) } ?? Text(key))
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(palette.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    /// A number with its unit; unknown shows「—」in the tertiary color with no unit.
    private func reading(_ text: String?, unit: String, size: CGFloat, color: Color?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: size >= 30 ? 3 : 2) {
            Text(text ?? "—")
                .font(.system(size: size, weight: .semibold))
                .tracking(size >= 30 ? -0.5 : 0)
                .monospacedDigit()
                .foregroundStyle(text == nil ? palette.tertiary : AnyShapeStyle(color ?? palette.primaryColor))
                .widgetAccentable(text != nil && color != nil)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
            if text != nil, !unit.isEmpty {
                Text(unit)
                    .font(.system(size: unitSize(size), weight: .medium))
                    .foregroundStyle(palette.secondary)
                    .fixedSize()
            }
        }
    }

    private func unitSize(_ size: CGFloat) -> CGFloat { max((size * 0.5).rounded(), 10) }

    /// A reading that opens its own page. Off-screen renders cannot draw `Link`, so they show the label.
    @ViewBuilder
    private func link<Content: View>(_ page: String, @ViewBuilder _ label: () -> Content) -> some View {
        #if HALCYON_WIDGET_RENDER
        label()
        #else
        Link(destination: WidgetLink.url(page: page), label: label)
        #endif
    }
}

private extension WidgetSnapshot.StatusLevel {
    var title: String {
        switch self {
        case .clear: String(localized: "清晏")
        case .attention: String(localized: "微澜")
        case .elevated, .critical: String(localized: "风起")
        }
    }
}

private extension WidgetSnapshot.Pressure {
    var title: String {
        switch self {
        case .nominal: String(localized: "正常")
        case .fair: String(localized: "轻度")
        case .serious: String(localized: "严重")
        case .critical: String(localized: "危急")
        case .unknown: String(localized: "未知")
        }
    }
}

/// This extension is built without HalcyonUI. Values follow DESIGN.md §3 (default theme; the widget
/// does not follow the app's custom accent) and HalcyonUI's `TemperatureRamp`.
struct WidgetPalette {
    let scheme: ColorScheme
    /// Tinted desktop and vibrant modes render hierarchy, not hue: text uses semantic styles there.
    let renderingMode: WidgetRenderingMode

    private var fullColor: Bool { renderingMode == .fullColor }

    var surface: Color { color(dark: 0x15181D, light: 0xFFFFFF) }
    var primaryColor: Color { fullColor ? color(dark: 0xECEFF3, light: 0x0F1115) : .primary }
    var tertiaryColor: Color { fullColor ? color(dark: 0x858D9B, light: 0x777F8D) : .secondary }
    var hairline: Color { fullColor ? (scheme == .dark ? .white.opacity(0.07) : .black.opacity(0.07)) : .secondary.opacity(0.3) }

    var primary: AnyShapeStyle { AnyShapeStyle(primaryColor) }
    var secondary: AnyShapeStyle {
        fullColor ? AnyShapeStyle(color(dark: 0x9BA3AF, light: 0x5B6270)) : AnyShapeStyle(.secondary)
    }
    /// Tinted and desaturated desktops dim `.tertiary` too far for 10 pt footers; use `.secondary` there.
    var tertiary: AnyShapeStyle {
        fullColor ? AnyShapeStyle(tertiaryColor) : AnyShapeStyle(.secondary)
    }

    var attention: Color { signal(dark: 0xF5A524, light: 0xA35F00) }

    func status(_ level: WidgetSnapshot.StatusLevel) -> Color {
        switch level {
        case .clear: signal(dark: 0x2FB8E0, light: 0x076F91)
        case .attention: attention
        case .elevated: signal(dark: 0xFF7A1A, light: 0xB84608)
        case .critical: signal(dark: 0xFF4D5E, light: 0xC31D34)
        }
    }

    /// Only abnormal thermal pressure is colored.
    func pressure(_ pressure: WidgetSnapshot.Pressure?) -> AnyShapeStyle {
        switch pressure {
        case .fair: AnyShapeStyle(attention)
        case .serious: AnyShapeStyle(signal(dark: 0xFF7A1A, light: 0xB84608))
        case .critical: AnyShapeStyle(signal(dark: 0xFF4D5E, light: 0xC31D34))
        case .nominal, .unknown, nil: primary
        }
    }

    /// Absolute °C anchors, OKLab interpolation with the endpoints' chroma kept.
    func temperature(_ celsius: Double?) -> Color? {
        guard let celsius, celsius.isFinite else { return nil }
        guard fullColor else { return .primary }
        let anchors = Self.anchors
        let pick: ((Double, UInt32, UInt32)) -> UInt32 = { scheme == .dark ? $0.1 : $0.2 }
        if celsius <= anchors[0].0 { return color(pick(anchors[0])) }
        if celsius >= anchors[anchors.count - 1].0 { return color(pick(anchors[anchors.count - 1])) }
        for index in 1..<anchors.count where celsius <= anchors[index].0 {
            let lower = anchors[index - 1], upper = anchors[index]
            let start = Self.lab(pick(lower)), end = Self.lab(pick(upper))
            let t = (celsius - lower.0) / (upper.0 - lower.0)
            var lab = start + (end - start) * t
            let chroma = (lab.y * lab.y + lab.z * lab.z).squareRoot()
            if chroma > 1e-9 {
                let target = Self.mix((start.y * start.y + start.z * start.z).squareRoot(),
                                      (end.y * end.y + end.z * end.z).squareRoot(), t)
                lab.y *= target / chroma
                lab.z *= target / chroma
            }
            return Color(nsColor: Self.rgb(lab))
        }
        return color(pick(anchors[anchors.count - 1]))
    }

    private static let anchors: [(Double, UInt32, UInt32)] = [
        (45, 0x38BDF8, 0x0369A1),
        (60, 0x2DD4BF, 0x0F766E),
        (75, 0xFBBF24, 0xB45309),
        (88, 0xFB923C, 0xC2410C),
        (98, 0xF64261, 0xBE123C),
    ]

    private func signal(dark: UInt32, light: UInt32) -> Color {
        fullColor ? color(dark: dark, light: light) : .primary
    }

    private func color(dark: UInt32, light: UInt32) -> Color {
        color(scheme == .dark ? dark : light)
    }

    private func color(_ hex: UInt32) -> Color {
        Color(nsColor: Self.nsColor(hex))
    }

    private static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
    }

    private static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    private static func lab(_ hex: UInt32) -> SIMD3<Double> {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(Double((hex >> 16) & 255) / 255)
        let g = linear(Double((hex >> 8) & 255) / 255)
        let b = linear(Double(hex & 255) / 255)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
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

/// Per-minute temperature over the last hour. Gaps (sleep, quit, unreadable minutes) break the line.
struct TemperatureTrend: View {
    let readings: WidgetReadings
    let palette: WidgetPalette

    private struct Sample: Identifiable {
        let id: Int
        let segment: Int
        let date: Date
        let celsius: Double
    }

    /// Shown only once there is a line to compare it with, like the trend itself.
    static func peak(_ points: [WidgetSnapshot.TemperaturePoint]) -> Double? {
        let values = points.compactMap { $0.celsius.flatMap { $0.isFinite ? $0 : nil } }
        return values.count >= 2 ? values.max() : nil
    }

    private var samples: [Sample] {
        let points = readings.history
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
            // Points are one minute apart; anything over two minutes is a gap.
            if let previous, point.date.timeIntervalSince(previous) > 150 { segment += 1 }
            result.append(Sample(id: index, segment: segment, date: point.date, celsius: celsius))
            previous = point.date
        }
        return result
    }

    var body: some View {
        let samples = samples
        let color = palette.temperature(readings.temperature) ?? palette.tertiaryColor
        Group {
            if samples.count >= 2 {
                Chart {
                    ForEach(samples) { point in
                        LineMark(x: .value("Time", point.date), y: .value("°C", point.celsius),
                                 series: .value("Segment", point.segment))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(color)
                    }
                    if let latest = samples.last {
                        PointMark(x: .value("Time", latest.date), y: .value("°C", latest.celsius))
                            .symbolSize(18)
                            .foregroundStyle(color)
                    }
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: Self.domain(samples.map(\.celsius)))
                .chartLegend(.hidden)
                .padding(.vertical, 3)
                .widgetAccentable()
            } else if readings.freshness == .live {
                Text("温度走势积累中")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(palette.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("近 60 分钟温度走势")
        .accessibilityValue(accessibilityValue(samples))
    }

    private func accessibilityValue(_ samples: [Sample]) -> String {
        let values = samples.map(\.celsius)
        guard let low = values.min(), let high = values.max(),
            let lowText = WidgetFormat.temperature(low, unit: readings.unit),
            let highText = WidgetFormat.temperature(high, unit: readings.unit)
        else { return String(localized: "暂无数据") }
        let symbol = WidgetFormat.unitSymbol(readings.unit)
        return String(localized: "最低 \(lowText) \(symbol)，最高 \(highText) \(symbol)")
    }

    /// Steady 10 °C steps with at least 20 °C of span, so small wobbles stay small.
    private static func domain(_ values: [Double]) -> ClosedRange<Double> {
        let low = ((values.min() ?? 40) / 10).rounded(.down) * 10
        var high = ((values.max() ?? 60) / 10).rounded(.up) * 10
        if high - low < 20 { high = low + 20 }
        return low...high
    }
}

// Off-screen renders compile this file into a host executable that has its own entry point.
#if !HALCYON_WIDGET_RENDER
@main
#endif
struct HalcyonWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSharedStorage.widgetKind, provider: HalcyonWidgetProvider()) { entry in
            HalcyonWidgetView(entry: entry)
        }
        .configurationDisplayName("清晏监测")
        .description("查看状态词、主温度、风扇实际转速与系统热压力。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}
