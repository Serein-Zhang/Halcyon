import AppKit
import HalcyonUI
import SwiftUI

struct AppearanceSection: View {
    @ObservedObject private var palette = PaletteStore.shared

    var body: some View {
        SettingsCard(
            String(localized: "颜色"), symbol: "paintpalette",
            disclosureID: SettingsDisclosureID.appearance,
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
                Button(String(localized: "全部恢复默认")) {
                    palette.resetAll()
                    PaletteColorPanelController.shared.synchronize()
                }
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
    @State private var isPresented = false

    private var choice: PaletteColor { palette.choice(for: role) }

    private var selectedHue: PaletteColor.SystemHue? {
        guard case .system(let hue) = choice else { return nil }
        return hue
    }

    private var selectionDescription: String {
        switch choice {
        case .system(let hue):
            return hue.title
        case .custom:
            return String(localized: "自定义颜色") + " · " + choice.storage
        }
    }

    var body: some View {
        SettingsRow(role.title) {
            Button {
                isPresented.toggle()
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(choice.color)
                        .overlay(Circle().strokeBorder(Theme.rule, lineWidth: 1))
                        .frame(width: 20, height: 20)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 44, minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle())
            .help(String(localized: "选择颜色"))
            .accessibilityLabel(Text(role.title + " · " + String(localized: "选择颜色")))
            .accessibilityValue(Text(selectionDescription))
            .popover(isPresented: $isPresented, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(32), spacing: 8), count: 4),
                        alignment: .leading,
                        spacing: 8
                    ) {
                        ForEach(PaletteColor.SystemHue.allCases) { hue in
                            let selected = selectedHue == hue
                            Button {
                                palette.set(.system(hue), for: role)
                                PaletteColorPanelController.shared.synchronize(role: role)
                                isPresented = false
                            } label: {
                                ZStack {
                                    if selected {
                                        Circle()
                                            .strokeBorder(Color.primary.opacity(0.72), lineWidth: 1.5)
                                    }
                                    Circle()
                                        .fill(PaletteColor.system(hue).color)
                                        .overlay(Circle().strokeBorder(Theme.rule, lineWidth: 1))
                                        .frame(width: 24, height: 24)
                                }
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(QuietButtonStyle())
                            .help(hue.title)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(hue.title)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    Button {
                        let selectedRole = role
                        let store = palette
                        isPresented = false
                        DispatchQueue.main.async {
                            PaletteColorPanelController.shared.present(
                                for: selectedRole, palette: store)
                        }
                    } label: {
                        Text(String(localized: "自定义颜色"))
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(QuietButtonStyle())
                    .controlSize(.small)
                    .accessibilityLabel(Text(role.title + " · " + String(localized: "自定义颜色")))
                    Button {
                        palette.set(nil, for: role)
                        PaletteColorPanelController.shared.synchronize(role: role)
                        isPresented = false
                    } label: {
                        Text(String(localized: "恢复默认颜色"))
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(QuietButtonStyle())
                    .controlSize(.small)
                    .disabled(palette.isDefault(role))
                    .accessibilityLabel(Text(role.title + " · " + String(localized: "恢复默认颜色")))
                }
                .padding(12)
                .frame(width: 200, alignment: .leading)
            }
        }
    }
}

/// The system panel outlives the popover, so its active role is owned independently of the row.
@MainActor
private final class PaletteColorPanelController: NSObject {
    static let shared = PaletteColorPanelController()

    private weak var panel: NSColorPanel?
    private weak var palette: PaletteStore?
    private var role: PaletteRole?
    private var isConfiguring = false

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(panelWillClose(_:)),
            name: NSWindow.willCloseNotification, object: nil)
    }

    func present(for role: PaletteRole, palette: PaletteStore) {
        let panel = NSColorPanel.shared
        isConfiguring = true
        panel.showsAlpha = false
        panel.isContinuous = true
        panel.color = palette.choice(for: role).nsColor
        self.palette = palette
        self.role = role
        self.panel = panel
        panel.setTarget(self)
        panel.setAction(#selector(colorDidChange(_:)))
        isConfiguring = false
        panel.makeKeyAndOrderFront(nil)
    }

    /// Keep an open panel in sync when its active role is changed by a preset or a reset.
    func synchronize(role changedRole: PaletteRole? = nil) {
        guard let panel, let palette, let role,
            changedRole == nil || changedRole == role
        else { return }
        isConfiguring = true
        panel.color = palette.choice(for: role).nsColor
        isConfiguring = false
    }

    @objc private func colorDidChange(_ sender: NSColorPanel) {
        guard !isConfiguring, sender === panel, let palette, let role,
            let color = PaletteColor(custom: Color(nsColor: sender.color))
        else { return }
        palette.set(color, for: role)
    }

    @objc private func panelWillClose(_ notification: Notification) {
        guard let closingPanel = notification.object as? NSColorPanel,
            closingPanel === panel
        else { return }
        closingPanel.setTarget(nil)
        closingPanel.setAction(nil)
        panel = nil
        palette = nil
        role = nil
    }
}
