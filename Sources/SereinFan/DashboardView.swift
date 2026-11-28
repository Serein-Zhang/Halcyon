import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var preferences: SensorPreferences
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit

    var body: some View {
        let snapshot = state.snapshot
        let history = model.history
        let end = history.latest?.date ?? Date()
        let domain = end.addingTimeInterval(-60)...end
        let samples = history.samples(since: domain.lowerBound)
        let gap = max(history.intervalSeconds * 3, 6)
        let hasCards = model.isEnabled(.performance) || model.isEnabled(.sensors)
            || model.isEnabled(.fanControl) || model.isEnabled(.batteryPower)
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(
                    String(localized: "总览"), subtitle: subtitle(snapshot),
                    symbol: SidebarPage.overview.symbol, tint: SidebarPage.overview.tint)
                if model.isEnabled(.fanControl), state.status != .automatic {
                    ControlBanner()
                        .transition(.opacity)
                }
                VStack(alignment: .leading, spacing: Theme.gridSpacing) {
                    ThermalNowCard(
                        snapshot: snapshot, unit: unit, statistics: history.temperatureStatistics,
                        points: TelemetryHistory.series(samples, maximumGap: gap, value: \.temperature),
                        domain: domain)
                    if hasCards {
                        ModuleGrid {
                            if model.isEnabled(.performance) {
                                let usage = snapshot?.cpuUsage
                                let cores = snapshot?.system?.cpuCoreUsage?.count ?? 0
                                let value = DisplayFormat.percentValue(usage)
                                let caption: String = {
                                    guard let usage, usage.isFinite, usage >= 0, cores > 0 else {
                                        return String(localized: "整机 CPU 占用")
                                    }
                                    return String(localized: "约等于 \(DisplayFormat.number(usage * Double(cores), fractionDigits: 1)) 个核心满载 · 共 \(cores) 核")
                                }()
                                ModuleCard(
                                    page: .performance,
                                    spokenValue: MetricBody.spoken(value: value, unit: "%", caption: caption)
                                ) {
                                    MetricBody(
                                        value: value, unit: "%", caption: caption,
                                        points: TelemetryHistory.series(samples, maximumGap: gap, value: \.cpuUsage),
                                        domain: domain, tint: SidebarPage.performance.tint, minimumSpan: 0.1,
                                        readoutColor: LoadScale.status(usage))
                                }
                            }
                            if model.isEnabled(.sensors) {
                                let items = Array(
                                    KeySensorSelection.items(
                                        sensors: snapshot?.sensors ?? [],
                                        favoriteIDs: preferences.favoriteSensorIDs,
                                        catalog: history.sensorCatalog
                                    ).prefix(3))
                                ModuleCard(
                                    page: .sensors,
                                    spokenValue: KeySensorRows.spoken(items, unit: unit, waiting: snapshot == nil)
                                ) {
                                    KeySensorRows(
                                        items: items, unit: unit, waiting: snapshot == nil,
                                        favorites: !preferences.favoriteSensorIDs.isEmpty)
                                }
                            }
                            if model.isEnabled(.fanControl) {
                                let fastestRPM = (snapshot?.fanList ?? []).lazy.compactMap(\.rpm)
                                    .filter { $0.isFinite }.max()
                                let value = DisplayFormat.rpmValue(fastestRPM)
                                let caption: String = {
                                    switch snapshot?.fans {
                                    case .available(let fans) where !fans.isEmpty:
                                        return String(localized: "\(state.status.title(presets: draft.presets, curves: state.curves)) · \(fans.count) 台风扇")
                                    case .fanless:
                                        return String(localized: "此机型没有风扇")
                                    case .unsupported:
                                        return String(localized: "不支持风扇监测")
                                    case .available, .unavailable, .notSampled:
                                        return String(localized: "风扇读数不可用")
                                    case nil:
                                        return String(localized: "正在读取风扇")
                                    }
                                }()
                                ModuleCard(
                                    page: .fanControl,
                                    spokenValue: MetricBody.spoken(value: value, unit: "RPM", caption: caption),
                                    help: String(localized: "主数字为转速最高的风扇的实际转速。")
                                ) {
                                    MetricBody(
                                        value: value, unit: "RPM", caption: caption,
                                        points: TelemetryHistory.series(samples, maximumGap: gap) {
                                            $0.fanRPM.values.max()
                                        },
                                        domain: domain, tint: SidebarPage.fanControl.tint, minimumSpan: 400)
                                }
                            }
                            if model.isEnabled(.batteryPower) {
                                let metric = OverviewPowerMetric(
                                    power: snapshot?.power, samples: samples, maximumGap: gap)
                                ModuleCard(
                                    page: .batteryPower,
                                    spokenValue: MetricBody.spoken(
                                        value: metric.value, unit: metric.unit, caption: metric.caption)
                                ) {
                                    MetricBody(
                                        value: metric.value, unit: metric.unit, caption: metric.caption,
                                        points: metric.points,
                                        domain: domain, tint: SidebarPage.batteryPower.tint, minimumSpan: 5,
                                        readoutColor: metric.refilling
                                            ? nil : LoadScale.status(remaining: metric.chargeFraction))
                                }
                            }
                        }
                    } else {
                        FanStateCard(
                            symbol: "square.grid.2x2", title: String(localized: "没有开启的模块"),
                            detail: String(localized: "可在「设置 › 模块」中开启。"))
                    }
                }
            }
            .padding(Theme.pagePadding)
            .motion(Motion.page, value: model.isEnabled(.fanControl) && state.status != .automatic)
        }
    }

    private func subtitle(_ snapshot: HardwareSnapshot?) -> String {
        guard let snapshot else { return String(localized: "正在读取传感器…") }
        return String(
            localized:
                "\(snapshot.model) · 更新于 \(snapshot.sampledAt.formatted(date: .omitted, time: .standard))"
        )
    }
}

/// Keeps the overview's primary power reading, its context and its history on the same metric.
struct OverviewPowerMetric {
    let value: String
    let unit: String
    let caption: String
    let points: [SeriesPoint]
    let chargeFraction: Double?
    let refilling: Bool

    init(power: PowerReadings?, samples: [TelemetrySample], maximumGap: TimeInterval) {
        let battery = power?.battery
        let percent = battery?.chargePercent
        let fraction = percent.flatMap {
            $0.isFinite && (0...100).contains($0) ? $0 / 100 : nil
        }
        chargeFraction = fraction
        // Low charge only matters while the battery is not being refilled.
        refilling = battery?.isCharging == true || battery?.fullyCharged == true

        if let fraction {
            value = DisplayFormat.percentValue(fraction)
            unit = "%"
            caption = String(localized: "整机功耗 \(DisplayFormat.watts(power?.systemWatts))")
            points = TelemetryHistory.series(samples, maximumGap: maximumGap, value: \.batteryPercent)
        } else {
            value = DisplayFormat.wattsValue(power?.systemWatts)
            unit = "W"
            let context = battery == nil
                ? String(localized: "适配器输入 \(DisplayFormat.watts(power?.adapterInputWatts))")
                : String(localized: "电池电量") + " " + DisplayFormat.unavailable
            caption = String(localized: "整机功耗") + " · " + context
            points = TelemetryHistory.series(samples, maximumGap: maximumGap, value: \.systemWatts)
        }
    }
}

/// The thermal state at a glance: the primary temperature on its scale, macOS's own thermal
/// pressure beside it, the session's range and the last minute. It reads only what is always
/// sampled, so it stays when every module is off.
private struct ThermalNowCard: View {
    let snapshot: HardwareSnapshot?
    let unit: TemperatureUnit
    let statistics: SensorStatistics?
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>

    var body: some View {
        let reading = snapshot?.temperature
        let celsius = reading.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 24) {
                gauge(celsius)
                VStack(alignment: .leading, spacing: 16) {
                    header(reading)
                    sessionRange
                    trend(celsius)
                }
                .frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
            }
            .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 16) {
                header(reading)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 24) {
                        gauge(celsius)
                        sessionRange
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        gauge(celsius)
                        sessionRange
                    }
                }
                trend(celsius)
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
        .accessibilityElement(children: .contain)
    }

    private func gauge(_ celsius: Double?) -> some View {
        let style = Palette.temperatureGaugeStyle
        return RingGauge(fraction: celsius.map(TemperatureScale.gaugeFraction), style: style) {
            VStack(spacing: 4) {
                RollingReadout(
                    text: DisplayFormat.temperatureValue(celsius, unit: unit),
                    font: .instrumentDigits(size: 32, weight: .light),
                    color: TemperatureScale.readoutNSColor(celsius, style: style))
                if celsius != nil {
                    Text(verbatim: unit.symbol)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 150, height: 150)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("主温度")
        .accessibilityValue(spokenTemperature(celsius))
        .help("主温度与本次启动以来的最低、最高温度；刻度为 20–110 °C。")
    }
    private func header(_ reading: TemperatureReading?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                title(reading)
                Spacer(minLength: 12)
                PressureLabel(pressure: snapshot?.pressure)
            }
            VStack(alignment: .leading, spacing: 8) {
                title(reading)
                PressureLabel(pressure: snapshot?.pressure)
            }
        }
    }

    private func title(_ reading: TemperatureReading?) -> some View {
        let source = reading?.label
            ?? (snapshot == nil ? String(localized: "等待读取") : String(localized: "不可用"))
        return VStack(alignment: .leading, spacing: 4) {
            Text("主温度")
                .font(.app(.headline).weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: source)
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .help(source)
    }

    private var sessionRange: some View {
        HStack(alignment: .top, spacing: 24) {
            sessionStatistic("会话最低", statistics?.minimum)
            sessionStatistic("会话最高", statistics?.maximum)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sessionStatistic(_ title: LocalizedStringKey, _ celsius: Double?) -> some View {
        let value = DisplayFormat.temperature(celsius, unit: unit)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
            Text(verbatim: value)
                .font(.app(.subheadline))
                .monospacedDigit()
                .foregroundStyle(value == DisplayFormat.unavailable ? Color.secondary : Color.primary)
                .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityElement(children: .combine)
    }

    private func trend(_ celsius: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("近 1 分钟")
                .font(.app(.caption2))
                .foregroundStyle(.secondary)
            Sparkline(
                points: points, domain: domain, tint: TemperatureScale.valueColor(celsius),
                minimumSpan: 3, lineWidth: 2)
            .frame(height: 60)
            .accessibilityLabel("最近 1 分钟温度变化")
        }
    }

    private func spokenTemperature(_ celsius: Double?) -> String {
        let text = DisplayFormat.temperature(celsius, unit: unit)
        return text == DisplayFormat.unavailable ? String(localized: "不可用") : text
    }
}

/// Module cards: all in one row while each keeps `minimumWidth`, otherwise two to a row. Cards
/// in a row share the tallest height, and a lone last card spans its row, so no card is left
/// hanging beside a gap.
private struct ModuleGrid: Layout {
    var spacing = Theme.gridSpacing
    var minimumWidth: CGFloat = 185

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? CGFloat(subviews.count) * (minimumWidth + spacing) - spacing
        let heights = rows(count: subviews.count, width: width).map {
            rowHeight($0, subviews: subviews, width: width)
        }
        return CGSize(
            width: max(width, 0),
            height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var y = bounds.minY
        for row in rows(count: subviews.count, width: bounds.width) {
            let width = itemWidth(row, in: bounds.width)
            let height = rowHeight(row, subviews: subviews, width: bounds.width)
            for (column, index) in row.enumerated() {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + CGFloat(column) * (width + spacing), y: y),
                    anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            }
            y += height + spacing
        }
    }

    private func rows(count: Int, width: CGFloat) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let columns: Int
        if CGFloat(count) * (minimumWidth + spacing) - spacing <= width {
            columns = count
        } else {
            columns = 2 * minimumWidth + spacing <= width ? 2 : 1
        }
        return stride(from: 0, to: count, by: columns).map { $0..<min($0 + columns, count) }
    }

    private func itemWidth(_ row: Range<Int>, in width: CGFloat) -> CGFloat {
        max(0, (width - spacing * CGFloat(row.count - 1)) / CGFloat(row.count))
    }

    private func rowHeight(_ row: Range<Int>, subviews: Subviews, width: CGFloat) -> CGFloat {
        let proposal = ProposedViewSize(width: itemWidth(row, in: width), height: nil)
        return row.map { subviews[$0].sizeThatFits(proposal).height }.max() ?? 0
    }
}

/// A module's way in from the overview: its badge and name over what it reads now. The whole
/// card opens the module; under the pointer the chevron leans toward the module's color.
private struct ModuleCard<Content: View>: View {
    let page: SidebarPage
    let spokenValue: String
    let help: String?
    let content: Content

    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    init(
        page: SidebarPage, spokenValue: String, help: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.page = page
        self.spokenValue = spokenValue
        self.help = help
        self.content = content()
    }

    var body: some View {
        Button {
            model.selection = page
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                CardHeader(page.title, symbol: page.symbol, tint: page.tint) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11 + Theme.fontIncrease, weight: .semibold))
                        .foregroundStyle(isHovered ? page.tint : Color.secondary)
                        .offset(x: isHovered && !reduceMotion ? 2 : 0)
                        .motion(Motion.disclosure, value: isHovered)
                }
                .minimumScaleFactor(0.85)
                content
            }
            .padding(Theme.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardButtonStyle(tint: page.tint))
        .onHover { isHovered = $0 }
        .help(help ?? "")
        .accessibilityLabel(Text(verbatim: page.title))
        .accessibilityValue(Text(verbatim: spokenValue))
        .accessibilityHint("打开「\(page.title)」")
    }
}

/// A reading, a line on what it means, and its last minute. The curve sits at the card's foot,
/// so the curves of one row line up whatever the captions do.
private struct MetricBody: View {
    let value: String
    let unit: String
    let caption: String
    let points: [SeriesPoint]
    let domain: ClosedRange<Date>
    let tint: Color
    let minimumSpan: Double
    var readoutColor: Color? = nil

    static func spoken(value: String, unit: String, caption: String) -> String {
        [value, value == DisplayFormat.unavailable ? nil : unit, caption]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    var body: some View {
        let known = value != DisplayFormat.unavailable
        VStack(alignment: .leading, spacing: 0) {
            RollingReadout(
                text: value, font: .instrumentDigits(size: 30, weight: .light),
                color: known ? NSColor(readoutColor ?? Color(nsColor: .labelColor)) : .secondaryLabelColor, unit: known ? unit : nil,
                unitFont: .instrumentDigits(size: 13, weight: .regular))
            .fixedSize(horizontal: true, vertical: false)
            ViewThatFits(in: .horizontal) {
                captionText(caption)
                captionText(caption.replacingOccurrences(of: " · ", with: "\n"))
            }
            .padding(.top, 5)
            Spacer(minLength: 14)
            Sparkline(points: points, domain: domain, tint: tint, minimumSpan: minimumSpan)
                .frame(height: 44)
        }
    }

    /// One line when it fits; otherwise it breaks at its separators rather than mid-phrase.
    private func captionText(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.app(.caption))
            .foregroundStyle(.secondary)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The favorite sensors, or the hottest of each group, each against the temperature scale, and
/// which of the two the card is showing.
private struct KeySensorRows: View {
    let items: [KeySensorItem]
    let unit: TemperatureUnit
    let waiting: Bool
    let favorites: Bool

    static func spoken(_ items: [KeySensorItem], unit: TemperatureUnit, waiting: Bool) -> String {
        guard !items.isEmpty else {
            return waiting
                ? String(localized: "正在读取传感器…") : String(localized: "没有可用的温度传感器")
        }
        return items.map { item in
            let text = DisplayFormat.temperature(item.sensor?.celsius, unit: unit)
            return "\(item.detail) \(text == DisplayFormat.unavailable ? String(localized: "不可用") : text)"
        }
        .joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if items.isEmpty {
                Group {
                    if waiting {
                        Text("正在读取传感器…")
                    } else {
                        Text("没有可用的温度传感器")
                    }
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(items) { item in
                        let celsius = item.sensor.flatMap { $0.celsius.isFinite ? $0.celsius : nil }
                        let color = TemperatureScale.valueColor(celsius)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(verbatim: favorites ? item.name : (item.sensor?.group.title ?? item.name))
                                    .lineLimit(1)
                                    .help(item.detail)
                                Spacer(minLength: 4)
                                Text(verbatim: DisplayFormat.temperature(celsius, unit: unit))
                                    .monospacedDigit()
                                    .foregroundStyle(color)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .layoutPriority(1)
                            }
                            .font(.app(.subheadline))
                            MeterBar(
                                fraction: celsius.map(TemperatureScale.gaugeFraction), tint: color,
                                height: 4)
                        }
                    }
                }
                Spacer(minLength: 14)
                Group {
                    if favorites {
                        Text("收藏的传感器")
                    } else {
                        Text("各组最热的传感器")
                    }
                }
                .font(.app(.caption))
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// How a control status reads at a glance — a symbol and a color — shared by the banner and the
/// menu-bar panel, matching the sidebar's dot.
struct ControlStatusTone {
    let symbol: String
    let color: Color
    /// True when the status deserves a tinted surface: 清晏 holds the fans, or it had to let go.
    let emphasized: Bool

    init(_ status: ControlStatus) {
        switch status {
        case .automatic:
            (symbol, color, emphasized) = ("fanblades", Theme.normalTemperature, false)
        case .applying, .controlling:
            (symbol, color, emphasized) = ("fanblades.fill", Theme.accent, true)
        case .fallback:
            (symbol, color, emphasized) = ("arrow.uturn.backward", Theme.power, true)
        case .failed:
            (symbol, color, emphasized) = ("exclamationmark.triangle.fill", Theme.alarm, true)
        case .unavailable:
            (symbol, color, emphasized) = ("slash.circle", Theme.ink, false)
        }
    }
}

/// Who holds the fans and why, with the way back to automatic while 清晏 holds them. A switch in
/// progress shows a spinner in place of the badge.
struct ControlBanner: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let status = state.status
        let tone = ControlStatusTone(status)
        let shape = RoundedRectangle(cornerRadius: Theme.panelRadius, style: .continuous)
        HStack(alignment: .center, spacing: Theme.rowSpacing) {
            ZStack {
                if case .applying = status {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    SymbolBadge(tone.symbol, tint: tone.color, size: 32)
                }
            }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(status.title(presets: draft.presets, curves: state.curves))
                    .font(.app(.headline).weight(.semibold))
                    .foregroundStyle(status.isFanfoldControlling ? Theme.accent : Color.primary)
                Text(status.detail(presets: draft.presets, curves: state.curves))
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if status.isFanfoldControlling {
                Button("切回自动") {
                    Task { await state.select(.automatic, presets: draft.presets) }
                }
                .buttonStyle(SoftButtonStyle(tint: Theme.accent))
                .disabled(state.isBusy)
            }
        }
        .padding(.horizontal, Theme.cardPadding)
        .padding(.vertical, 14)
        .background(shape.fill(tone.color.opacity(tone.emphasized ? 0.06 : 0)))
        .instrumentCard()
        .overlay {
            if tone.emphasized {
                shape.strokeBorder(tone.color.opacity(0.3), lineWidth: 1)
            }
        }
        .motion(Motion.status, value: status, moves: false)
    }
}

struct FanStateCard: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .center, spacing: Theme.rowSpacing) {
            SymbolBadge(symbol, tint: Theme.ink, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.app(.subheadline).weight(.semibold))
                Text(detail)
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.cardPadding)
        .instrumentCard()
        .accessibilityElement(children: .combine)
    }
}

/// A favorite remains visible when its current reading is temporarily unavailable.
struct KeySensorItem: Identifiable {
    let id: String
    let sensor: TemperatureSensor?
    let name: String

    var detail: String {
        guard let source = sensor?.source, source != name else { return name }
        return "\(name) (\(source))"
    }
}

enum KeySensorSelection {
    static func items(
        sensors: [TemperatureSensor], favoriteIDs: [String], catalog: [String: TemperatureSensor]
    ) -> [KeySensorItem] {
        if !favoriteIDs.isEmpty {
            return favoriteIDs.map { id in
                let current = sensors.first { $0.id == id }
                return KeySensorItem(
                    id: id, sensor: current, name: current?.name ?? catalog[id]?.name ?? id)
            }
        }
        return TemperatureSensorGroup.allCases.filter { $0 != .smcRaw }.compactMap { group in
            sensors.filter { $0.group == group && $0.celsius.isFinite }
                .max { $0.celsius < $1.celsius }
                .map { KeySensorItem(id: $0.id, sensor: $0, name: $0.name) }
        }
    }
}
