// Off-screen renders of the desktop widget. The widget extension is not a SwiftPM target, so
// render.sh compiles this file together with the widget sources (-D HALCYON_WIDGET_RENDER drops its
// @main) into a throwaway host app bundle that carries the widget's localization tables.
import AppKit
import SwiftUI
import WidgetKit

@MainActor
enum WidgetSnapshotRender {
    static let families: [(WidgetFamily, CGSize, String)] = [
        (.systemSmall, CGSize(width: 170, height: 170), "small"),
        (.systemMedium, CGSize(width: 364, height: 170), "medium"),
        (.systemLarge, CGSize(width: 364, height: 382), "large"),
        (.systemExtraLarge, CGSize(width: 776, height: 382), "extraLarge"),
    ]
    static let margin: CGFloat = 16
    static let gap: CGFloat = 24

    static func main() throws {
        let arguments = CommandLine.arguments
        let directory = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : ".", isDirectory: true)
        let language = arguments.count > 2 ? arguments[2] : "zh"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let now = Date()

        for (name, snapshot) in states(now: now) {
            let readings = WidgetReadings(snapshot, at: now)
            let rows = [ColorScheme.light, .dark].map { scheme in
                row(readings: readings, now: now, scheme: scheme, mode: .fullColor)
            }
            try write(VStack(alignment: .leading, spacing: gap) { ForEach(0..<rows.count, id: \.self) { rows[$0] } },
                      to: directory.appendingPathComponent("\(language)-\(name).png"))
        }
        // Tinted desktop (accented) and the desaturated desktop treatment (vibrant), on a live reading.
        let live = WidgetReadings(states(now: now)[1].1, at: now)
        for (mode, label) in [(WidgetRenderingMode.accented, "accented"), (.vibrant, "vibrant")] {
            let rows = [ColorScheme.light, .dark].map { scheme in
                row(readings: live, now: now, scheme: scheme, mode: mode)
            }
            try write(VStack(alignment: .leading, spacing: gap) { ForEach(0..<rows.count, id: \.self) { rows[$0] } },
                      to: directory.appendingPathComponent("\(language)-mode-\(label).png"))
        }
    }

    private static func row(readings: WidgetReadings, now: Date, scheme: ColorScheme, mode: WidgetRenderingMode)
        -> AnyView
    {
        let palette = WidgetPalette(scheme: scheme, renderingMode: mode)
        let surface = WidgetPalette(scheme: scheme, renderingMode: .fullColor).surface
        let tile: Color = switch mode {
        case .accented: scheme == .dark ? Color(white: 0.18) : Color(red: 0.80, green: 0.86, blue: 0.93)
        case .vibrant: scheme == .dark ? Color(white: 0.22).opacity(0.85) : Color(white: 0.92).opacity(0.85)
        default: surface
        }
        let accent: Color = scheme == .dark ? Color(red: 0.55, green: 0.75, blue: 1) : Color(red: 0.1, green: 0.35, blue: 0.75)
        return AnyView(
            HStack(alignment: .top, spacing: gap) {
                ForEach(families, id: \.2) { family, size, _ in
                    HalcyonWidgetContent(readings: readings, now: now, family: family, palette: palette)
                        .padding(margin)
                        .frame(width: size.width, height: size.height)
                        .background(tile, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .foregroundStyle(mode == .accented ? AnyShapeStyle(accent) : AnyShapeStyle(.primary))
                }
            }
            .padding(gap)
            .background(scheme == .dark ? Color(white: 0.08) : Color(white: 0.86))
            .environment(\.colorScheme, scheme))
    }

    private static func write(_ view: some View, to url: URL) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url)
        print(url.path)
    }

    /// Every data state the widget must express. Reasons are the app's localized strings, so they
    /// are passed through as written by the app.
    private static func states(now: Date) -> [(String, WidgetSnapshot?)] {
        let english = Locale.preferredLanguages.first?.hasPrefix("en") == true
        let history = (0..<60).map { minute -> WidgetSnapshot.TemperaturePoint in
            let date = now.addingTimeInterval(TimeInterval(minute - 59) * 60)
            // A gap of five unreadable minutes (sleep) in the middle.
            let celsius: Double? = (28..<33).contains(minute) ? nil : 56 + 9 * sin(Double(minute) / 7) + Double(minute) / 6
            return .init(date: date, celsius: celsius)
        }
        func live(
            _ level: WidgetSnapshot.StatusLevel?, reason: String?, celsius: Double?, fans: [Double?],
            pressure: WidgetSnapshot.Pressure?, fanState: WidgetSnapshot.FanState = .available,
            unit: WidgetSnapshot.TemperatureUnit = .celsius, mode: String? = nil, watts: Double? = 9.4,
            history: [WidgetSnapshot.TemperaturePoint]
        ) -> WidgetSnapshot {
            WidgetSnapshot(
                sampledAt: now.addingTimeInterval(-8), temperature: celsius,
                fans: fans.enumerated().map { .init(id: $0.offset, rpm: $0.element) }, fanState: fanState,
                mode: mode ?? (english ? "System Auto" : "系统自动"), systemWatts: watts,
                temperatureHistory: history, statusLevel: level, statusReason: reason, pressure: pressure,
                temperatureUnit: unit)
        }
        let normal = live(.clear, reason: english ? "All readings are normal" : "各项读数正常",
                          celsius: 58.4, fans: [2412, 2380], pressure: .nominal, history: history)
        var stale = normal
        stale.sampledAt = now.addingTimeInterval(-25 * 60)
        var stopped = normal
        stopped.stoppedAt = now.addingTimeInterval(-3 * 3600)
        return [
            ("1-waiting", nil),
            ("2-clear", normal),
            ("3-attention", live(
                .attention, reason: english ? "Memory pressure has been high for 5 minutes" : "内存压力持续 5 分钟偏高",
                celsius: 76.2, fans: [3650], pressure: .fair,
                mode: english ? "Fixed 3,600 RPM" : "固定 3,600 RPM", history: history)),
            ("4-elevated", live(
                .critical, reason: english ? "Chip temperature has stayed above 95 °C" : "芯片温度持续高于 95 °C",
                celsius: 97.6, fans: [6200, 6180], pressure: .serious, unit: .fahrenheit, history: history)),
            ("5-fanless-warming", live(
                .clear, reason: english ? "All readings are normal" : "各项读数正常", celsius: 49.0, fans: [],
                pressure: .nominal, fanState: .fanless, watts: 4.1, history: Array(history.suffix(1)))),
            ("6-unreadable", live(
                nil, reason: nil, celsius: nil, fans: [nil, 2210], pressure: nil, fanState: .available,
                watts: nil, history: [])),
            ("7-stale", stale),
            ("8-stopped", stopped),
        ]
    }
}

try MainActor.assumeIsolated { try WidgetSnapshotRender.main() }
