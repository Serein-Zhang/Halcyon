import SwiftUI
import WidgetKit

private struct FanfoldEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?

    var isStale: Bool {
        guard let snapshot else { return true }
        return date.timeIntervalSince(snapshot.sampledAt) >= 180
    }
}

private struct FanfoldProvider: TimelineProvider {
    func placeholder(in context: Context) -> FanfoldEntry {
        FanfoldEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (FanfoldEntry) -> Void) {
        completion(FanfoldEntry(date: Date(), snapshot: WidgetSharedStorage.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FanfoldEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSharedStorage.load()
        var entries = [FanfoldEntry(date: now, snapshot: snapshot)]
        if let snapshot {
            let expires = snapshot.sampledAt.addingTimeInterval(180)
            if expires > now { entries.append(FanfoldEntry(date: expires, snapshot: snapshot)) }
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(900))))
    }
}

private struct FanfoldWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    let entry: FanfoldEntry

    private var amber: Color {
        colorScheme == .dark ? Color(red: 0.941, green: 0.627, blue: 0.294)
            : Color(red: 0.761, green: 0.384, blue: 0.106)
    }

    private var usable: WidgetSnapshot? { entry.isStale ? nil : entry.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("折扇", systemImage: "fanblades")
                    .font(.caption.weight(.semibold))
                Spacer(minLength: 0)
                if entry.isStale {
                    Text(LocalizedStringKey(entry.snapshot == nil ? "等待数据" : "数据已过期"))
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text(usable?.mode ?? "—")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if family == .systemMedium {
                HStack(alignment: .top, spacing: 18) {
                    temperature
                    VStack(alignment: .leading, spacing: 8) {
                        fanReading
                        metric("系统功耗", value: formatted(usable?.systemWatts, digits: 1), unit: "W")
                    }
                    Spacer(minLength: 0)
                    TemperatureChart(points: usable?.temperatureHistory ?? [], color: amber)
                        .frame(width: 76, height: 50)
                        .accessibilityLabel("温度历史")
                }
            } else {
                temperature
                fanReading
            }
            Spacer(minLength: 0)
            if let snapshot = entry.snapshot {
                HStack(spacing: 3) {
                    Text("更新于")
                    Text(snapshot.sampledAt, style: .relative)
                }
                .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) {
            colorScheme == .dark ? Color(nsColor: .windowBackgroundColor) : Color.white
        }
    }

    private var temperature: some View {
        let celsius = usable?.temperature
        return metric("芯片温度", value: formatted(celsius, digits: 0), unit: "°C",
                      color: celsius.map { $0 >= 95 ? Color.red : ($0 >= 80 ? amber : .primary) } ?? .secondary)
    }

    private var fanReading: some View {
        let text: String = {
            guard let summary = usable else { return "—" }
            switch summary.fanState {
            case .available:
                guard !summary.fans.isEmpty else { return "—" }
                return summary.fans.sorted { $0.id < $1.id }
                    .map { formatted($0.rpm, digits: 0) }.joined(separator: " / ")
            case .fanless: return String(localized: "无风扇")
            case .unavailable, .unsupported: return "—"
            }
        }()
        return metric("风扇转速", value: text,
                      unit: usable?.fanState == .available ? "RPM" : "")
    }

    private func metric(_ label: LocalizedStringKey, value: String, unit: String,
                        color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(size: 19, weight: .medium, design: .rounded))
                    .monospacedDigit().foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.65)
                if !unit.isEmpty { Text(unit).font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    private func formatted(_ value: Double?, digits: Int) -> String {
        guard let value, value.isFinite else { return "—" }
        return value.formatted(.number.precision(.fractionLength(digits)))
    }
}

private struct TemperatureChart: View {
    let points: [WidgetSnapshot.TemperaturePoint]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let values = points.compactMap(\.celsius).filter(\.isFinite)
            guard points.count > 1, let minimum = values.min(), let maximum = values.max() else { return }
            let span = max(maximum - minimum, 1)
            var path = Path()
            var connected = false
            for (index, point) in points.enumerated() {
                guard let value = point.celsius, value.isFinite else { connected = false; continue }
                let x = size.width * CGFloat(index) / CGFloat(points.count - 1)
                let y = size.height * (1 - CGFloat((value - minimum) / span))
                if connected { path.addLine(to: CGPoint(x: x, y: y)) }
                else { path.move(to: CGPoint(x: x, y: y)) }
                connected = true
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
        }
    }
}

@main
struct FanfoldWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "FanfoldOverview", provider: FanfoldProvider()) { entry in
            FanfoldWidgetView(entry: entry)
        }
        .configurationDisplayName("折扇监测")
        .description("查看芯片温度、风扇转速和当前模式。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
