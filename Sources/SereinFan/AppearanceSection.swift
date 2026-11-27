import HalcyonUI
import SwiftUI

struct AppearanceSection: View {
    @ObservedObject private var palette = PaletteStore.shared

    var body: some View {
        SettingsCard(
            String(localized: "颜色"), symbol: "paintpalette",
            note: String(
                localized:
                    "模块颜色用于图表、仪表和模块磁贴；状态颜色表示正常、偏高或严重。"
            )
        ) {
            ForEach(Array(PaletteRole.Group.allCases.enumerated()), id: \.element) {
                groupIndex, group in
                if groupIndex > 0 { SettingsDivider() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title)
                        .font(.app(.caption).weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, groupIndex == 0 ? 8 : 12)
                        .padding(.bottom, 2)
                    ForEach(Array(group.roles.enumerated()), id: \.element) { roleIndex, role in
                        if roleIndex > 0 { SettingsDivider() }
                        PaletteRoleRow(role: role, palette: palette)
                    }
                }
            }
            SettingsDivider()
            SettingsRow(String(localized: "温度仪表")) {
                VStack(alignment: .trailing, spacing: 8) {
                    SegmentedChoice(
                        String(localized: "温度仪表"),
                        options: TemperatureGaugeStyle.allCases.map {
                            .init($0, title: $0.title)
                        },
                        selection: Binding(
                            get: { palette.temperatureGaugeStyle },
                            set: { if let value = $0 { palette.temperatureGaugeStyle = value } }),
                        fills: false
                    )
                    Capsule()
                        .fill(TemperatureScale.barGradient)
                        .frame(width: 150, height: 8)
                        .accessibilityHidden(true)
                }
            }
            SettingsDivider()
            SettingsRow(
                String(localized: "按负载着色"),
                detail: String(localized: "CPU、GPU、磁盘与电池超过阈值时改用状态色。")
            ) {
                Toggle(
                    String(localized: "按负载着色"),
                    isOn: Binding(
                        get: { palette.loadColorsEnabled },
                        set: { palette.loadColorsEnabled = $0 })
                )
                .settingsSwitch()
            }
            HStack {
                Spacer()
                Button(String(localized: "全部恢复默认")) { palette.resetAll() }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
                    .accessibilityLabel(String(localized: "全部恢复默认"))
            }
            .padding(.top, 8)
        }
    }
}

private struct PaletteRoleRow: View {
    let role: PaletteRole
    @ObservedObject var palette: PaletteStore

    private var pickerBinding: Binding<Color> {
        Binding(
            get: { palette.choice(for: role).color },
            set: { color in
                if let custom = PaletteColor(custom: color) { palette.set(custom, for: role) }
            })
    }

    var body: some View {
        SettingsRow(role.title) {
            HStack(spacing: 7) {
                PaletteHuePicker(role: role, palette: palette)
                ColorPicker(
                    String(localized: "自定义颜色"), selection: pickerBinding, supportsOpacity: false
                )
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel(Text(role.title + " · " + String(localized: "自定义颜色")))
                if !palette.isDefault(role) {
                    Button {
                        palette.set(nil, for: role)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .buttonStyle(QuietButtonStyle())
                    .help(String(localized: "恢复默认颜色"))
                    .accessibilityLabel(Text(role.title + " · " + String(localized: "恢复默认颜色")))
                }
            }
        }
    }
}

private struct PaletteHuePicker: View {
    let role: PaletteRole
    @ObservedObject var palette: PaletteStore
    @State private var isPresented = false

    private var selectedHue: PaletteColor.SystemHue? {
        guard case .system(let hue) = palette.choice(for: role) else { return nil }
        return hue
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            // The color well beside it already shows the current color.
            Image(systemName: "paintpalette")
        }
        .buttonStyle(QuietButtonStyle())
        .help(String(localized: "选择颜色"))
        .accessibilityLabel(Text(role.title + " · " + String(localized: "选择颜色")))
        .accessibilityValue(Text(selectedHue?.title ?? String(localized: "自定义颜色")))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(30), spacing: 8), count: 4), spacing: 8
            ) {
                ForEach(PaletteColor.SystemHue.allCases) { hue in
                    let selected = selectedHue == hue
                    Button {
                        palette.set(.system(hue), for: role)
                        isPresented = false
                    } label: {
                        Circle()
                            .fill(PaletteColor.system(hue).color)
                            .frame(width: 24, height: 24)
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                        .shadow(color: .black.opacity(0.55), radius: 1)
                                }
                            }
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(QuietButtonStyle())
                    .help(hue.title)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(hue.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(12)
            .frame(width: 176)
        }
    }
}
