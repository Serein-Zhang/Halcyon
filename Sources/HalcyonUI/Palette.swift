import AppKit
import HalcyonCore
import SwiftUI
import os

/// A color the user can give a palette role: one of the system hues, which adapt to light and
/// dark appearance, or a fixed sRGB color from the color picker.
package enum PaletteColor: Hashable, Sendable {
    case system(SystemHue)
    case custom(red: Double, green: Double, blue: Double)

    package enum SystemHue: String, CaseIterable, Identifiable, Sendable {
        case red, orange, yellow, green, mint, teal, cyan, blue, indigo, purple, pink, brown,
            graphite

        package var id: Self { self }

        package var title: String {
            switch self {
            case .red: String(localized: "红色")
            case .orange: String(localized: "橙色")
            case .yellow: String(localized: "黄色")
            case .green: String(localized: "绿色")
            case .mint: String(localized: "薄荷绿")
            case .teal: String(localized: "青绿色")
            case .cyan: String(localized: "青色")
            case .blue: String(localized: "蓝色")
            case .indigo: String(localized: "靛蓝色")
            case .purple: String(localized: "紫色")
            case .pink: String(localized: "粉色")
            case .brown: String(localized: "棕色")
            case .graphite: String(localized: "石墨色")
            }
        }

        var nsColor: NSColor {
            switch self {
            case .red: .systemRed
            case .orange: .systemOrange
            // Deeper yellow and green in light mode keep small text legible on white cards.
            case .yellow:
                Theme.dynamic(
                    light: NSColor(srgbRed: 0.678, green: 0.471, blue: 0, alpha: 1),
                    dark: .systemYellow)
            case .green:
                Theme.dynamic(
                    light: NSColor(srgbRed: 0.157, green: 0.576, blue: 0.267, alpha: 1),
                    dark: .systemGreen)
            case .mint: .systemMint
            case .teal: .systemTeal
            case .cyan: .systemCyan
            case .blue: .systemBlue
            case .indigo: .systemIndigo
            case .purple: .systemPurple
            case .pink: .systemPink
            case .brown: .systemBrown
            case .graphite:
                Theme.dynamic(
                    light: NSColor(srgbRed: 0.322, green: 0.353, blue: 0.392, alpha: 1),
                    dark: NSColor(srgbRed: 0.557, green: 0.588, blue: 0.627, alpha: 1))
            }
        }
    }

    /// A fixed color from any SwiftUI color, converted to sRGB; nil when it has no sRGB form.
    package init?(custom color: Color) {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        self = .custom(
            red: Double(rgb.redComponent), green: Double(rgb.greenComponent),
            blue: Double(rgb.blueComponent))
    }

    /// `"blue"` for a system hue, `"#RRGGBB"` for a custom color.
    package init?(storage: String) {
        if let hue = SystemHue(rawValue: storage) {
            self = .system(hue)
            return
        }
        guard storage.count == 7, storage.first == "#",
            let value = UInt32(storage.dropFirst(), radix: 16)
        else { return nil }
        self = .custom(
            red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }

    package var storage: String {
        switch self {
        case .system(let hue): return hue.rawValue
        case .custom(let red, let green, let blue):
            func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
            return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        }
    }

    package var nsColor: NSColor {
        switch self {
        case .system(let hue): hue.nsColor
        case .custom(let red, let green, let blue):
            NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        }
    }

    package var color: Color { Color(nsColor: nsColor) }
}

/// What a user-chosen color means. Module roles color charts, meters and the module's tiles;
/// status roles color values by state (temperature bands, load, low battery).
package enum PaletteRole: String, CaseIterable, Identifiable, Sendable {
    case cpu, memory, gpu, disk, networkDownload, networkUpload
    case sensors
    case battery, power
    case fan1, fan2
    case statusNormal, statusWarning, statusCritical

    package var id: Self { self }

    package enum Group: CaseIterable, Identifiable, Sendable {
        case performance, sensors, batteryPower, fanControl, status

        package var id: Self { self }

        package var title: String {
            switch self {
            case .performance: String(localized: "性能")
            case .sensors: String(localized: "传感器")
            case .batteryPower: String(localized: "电池与电源")
            case .fanControl: String(localized: "风扇")
            case .status: String(localized: "状态色")
            }
        }

        package var roles: [PaletteRole] { PaletteRole.allCases.filter { $0.group == self } }
    }

    package var group: Group {
        switch self {
        case .cpu, .memory, .gpu, .disk, .networkDownload, .networkUpload: .performance
        case .sensors: .sensors
        case .battery, .power: .batteryPower
        case .fan1, .fan2: .fanControl
        case .statusNormal, .statusWarning, .statusCritical: .status
        }
    }

    package var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: String(localized: "内存")
        case .gpu: "GPU"
        case .disk: String(localized: "磁盘")
        case .networkDownload: String(localized: "网络下载")
        case .networkUpload: String(localized: "网络上传")
        case .sensors: String(localized: "传感器")
        case .battery: String(localized: "电池")
        case .power: String(localized: "功耗")
        case .fan1: String(localized: "风扇 1")
        case .fan2: String(localized: "风扇 2")
        case .statusNormal: String(localized: "正常")
        case .statusWarning: String(localized: "偏高")
        case .statusCritical: String(localized: "严重")
        }
    }

    package var defaultColor: PaletteColor {
        switch self {
        case .cpu: .system(.purple)
        case .memory: .system(.pink)
        case .gpu: .system(.teal)
        case .disk: .system(.indigo)
        case .networkDownload: .system(.blue)
        case .networkUpload: .system(.orange)
        case .sensors: .system(.orange)
        case .battery: .system(.green)
        case .power: .system(.yellow)
        case .fan1: .system(.blue)
        case .fan2: .system(.cyan)
        case .statusNormal: .system(.green)
        case .statusWarning: .system(.yellow)
        case .statusCritical: .system(.red)
        }
    }
}

/// How temperature rings and bars color the 20–110 °C scale.
package enum TemperatureGaugeStyle: String, CaseIterable, Identifiable, Sendable {
    /// Color the live reading by its current status; full-scale previews still show all bands.
    case current
    /// Green blends into yellow from 50 °C and into red by 95 °C.
    case gradient
    /// Flat bands that switch at 80 °C and 95 °C.
    case bands

    package var id: Self { self }

    package var title: String {
        switch self {
        case .current: String(localized: "单色")
        case .gradient: String(localized: "渐变")
        case .bands: String(localized: "分段")
        }
    }
}

/// The user's colors. `Palette` reads a lock-protected snapshot from any thread, so `Theme` keeps
/// plain static accessors; `PaletteStore` is the only writer and publishes `revision` so roots can
/// redraw after a change.
package enum Palette {
    struct Snapshot: @unchecked Sendable {
        var choices: [PaletteRole: PaletteColor] = [:]
        var colors: [PaletteRole: Color] = [:]
        var nsColors: [PaletteRole: NSColor] = [:]
        var gaugeStyle = TemperatureGaugeStyle.current
        var loadColors = true

        init(defaults: UserDefaults) {
            for role in PaletteRole.allCases {
                let choice =
                    defaults.string(forKey: SettingsKey.paletteColor(role.rawValue))
                    .flatMap(PaletteColor.init(storage:)) ?? role.defaultColor
                set(choice, for: role)
            }
            if let raw = defaults.string(forKey: SettingsKey.temperatureGaugeStyle),
                let style = TemperatureGaugeStyle(rawValue: raw)
            {
                gaugeStyle = style
            }
            loadColors = defaults.object(forKey: SettingsKey.loadStatusColors) as? Bool ?? true
        }

        mutating func set(_ choice: PaletteColor, for role: PaletteRole) {
            let nsColor = choice.nsColor
            choices[role] = choice
            nsColors[role] = nsColor
            colors[role] = Color(nsColor: nsColor)
        }
    }

    static let state = OSAllocatedUnfairLock(initialState: Snapshot(defaults: .standard))

    package static func color(_ role: PaletteRole) -> Color {
        state.withLock { $0.colors[role] } ?? role.defaultColor.color
    }

    package static func nsColor(_ role: PaletteRole) -> NSColor {
        state.withLock { $0.nsColors[role] } ?? role.defaultColor.nsColor
    }

    package static func choice(_ role: PaletteRole) -> PaletteColor {
        state.withLock { $0.choices[role] } ?? role.defaultColor
    }

    package static var temperatureGaugeStyle: TemperatureGaugeStyle {
        state.withLock { $0.gaugeStyle }
    }

    /// Whether load meters (CPU, GPU, disk, battery) switch to status colors past their thresholds.
    package static var loadColorsEnabled: Bool { state.withLock { $0.loadColors } }

    /// A dynamic color `fraction` of the way from `start` to `end`, resolved per appearance.
    package static func blend(_ start: NSColor, _ end: NSColor, fraction: Double) -> NSColor {
        let t = CGFloat(min(max(fraction, 0), 1))
        if t == 0 { return start }
        if t == 1 { return end }
        return NSColor(name: nil) { appearance in
            var from = start
            var to = end
            appearance.performAsCurrentDrawingAppearance {
                from = start.usingColorSpace(.sRGB) ?? start
                to = end.usingColorSpace(.sRGB) ?? end
            }
            return from.blended(withFraction: t, of: to) ?? from
        }
    }
}

/// Writes the palette to user defaults and bumps `revision`, which root views observe to redraw.
@MainActor
package final class PaletteStore: ObservableObject {
    package static let shared = PaletteStore()

    @Published package private(set) var revision = 0
    private let defaults = UserDefaults.standard

    private init() {}

    package func choice(for role: PaletteRole) -> PaletteColor { Palette.choice(role) }

    package func isDefault(_ role: PaletteRole) -> Bool {
        Palette.choice(role) == role.defaultColor
    }

    /// Nil restores the role's default.
    package func set(_ color: PaletteColor?, for role: PaletteRole) {
        let choice = color ?? role.defaultColor
        guard choice != Palette.choice(role) else { return }
        if let color, color != role.defaultColor {
            defaults.set(color.storage, forKey: SettingsKey.paletteColor(role.rawValue))
        } else {
            defaults.removeObject(forKey: SettingsKey.paletteColor(role.rawValue))
        }
        Palette.state.withLock { $0.set(choice, for: role) }
        revision += 1
    }

    package var temperatureGaugeStyle: TemperatureGaugeStyle {
        get { Palette.temperatureGaugeStyle }
        set {
            guard newValue != Palette.temperatureGaugeStyle else { return }
            defaults.set(newValue.rawValue, forKey: SettingsKey.temperatureGaugeStyle)
            Palette.state.withLock { $0.gaugeStyle = newValue }
            revision += 1
        }
    }

    package var loadColorsEnabled: Bool {
        get { Palette.loadColorsEnabled }
        set {
            guard newValue != Palette.loadColorsEnabled else { return }
            defaults.set(newValue, forKey: SettingsKey.loadStatusColors)
            Palette.state.withLock { $0.loadColors = newValue }
            revision += 1
        }
    }

    /// Restores every color, the gauge style and load coloring.
    package func resetAll() {
        for role in PaletteRole.allCases {
            defaults.removeObject(forKey: SettingsKey.paletteColor(role.rawValue))
        }
        defaults.removeObject(forKey: SettingsKey.temperatureGaugeStyle)
        defaults.removeObject(forKey: SettingsKey.loadStatusColors)
        let fresh = Palette.Snapshot(defaults: defaults)
        Palette.state.withLock { $0 = fresh }
        revision += 1
    }
}

/// Rebuilds `content` whenever the palette changes, so views that read `Theme` colors redraw.
/// Use only where losing transient view state (scroll position, hover) is harmless.
package struct PaletteScope<Content: View>: View {
    @ObservedObject private var store = PaletteStore.shared
    let content: Content

    package init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    package var body: some View {
        content.id(store.revision)
    }
}
