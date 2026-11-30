import HalcyonCore
import HalcyonUI
import SwiftUI

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, appearance, modules, menuBar, hotkeys, notifications, system, about

    var id: Self { self }
    var title: String {
        switch self {
        case .general: String(localized: "通用")
        case .appearance: String(localized: "外观")
        case .modules: String(localized: "模块")
        case .menuBar: String(localized: "菜单栏")
        case .hotkeys: String(localized: "快捷键")
        case .notifications: String(localized: "通知")
        case .system: String(localized: "助手")
        case .about: String(localized: "关于")
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @EnvironmentObject private var alerts: TemperatureAlertController
    @EnvironmentObject private var sensorPreferences: SensorPreferences

    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.samplingInterval) private var samplingInterval = AppSettings.standard
        .samplingInterval
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard
        .historyLength
    @AppStorage(SettingsKey.highTemperatureAlertEnabled) private var alertEnabled = false
    @AppStorage(SettingsKey.highTemperatureThreshold) private var threshold = TemperatureAlertPolicy
        .defaultThresholdCelsius
    @AppStorage(SettingsKey.fanAnomalyEnabled) private var fanAnomalyEnabled = false
    /// Why Fan Control stayed on: the fans could not be confirmed back under System Auto.
    @State private var moduleError: String?
    @State private var category: SettingsCategory
    @State private var wideLayout = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(category: SettingsCategory = .general) {
        _category = State(initialValue: category)
    }

    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "设置"),
                subtitle: String(localized: "为这台 Mac 调整清晏的工作方式")
            ) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sectionGap) {
                    CategoryTabs(
                        String(localized: "设置分类"),
                        options: SettingsCategory.allCases.map { .init($0.title, value: $0) },
                        selection: $category
                    )
                    VStack(alignment: .leading, spacing: 28) {
                        switch category {
                        case .general:
                            general
                            sampling
                        case .appearance: AppearanceSection()
                        case .modules: modules
                        case .menuBar: MenuBarItemsSection()
                        case .hotkeys: HotkeysSection()
                        case .notifications: notifications
                        case .system: HelperSection()
                        case .about:
                            ProSection()
                            UpdateSection()
                            AboutCard()
                        }
                    }
                    .id(category)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.settingsWideLayout, wideLayout)
                    .transition(DesignTokens.Motion.pageTransition(reduceMotion: reduceMotion))
                }
                .background {
                    GeometryReader { geometry in
                        Color.clear
                            .onAppear { updateLayout(geometry.size.width) }
                            .onChange(of: geometry.size.width) { updateLayout($0) }
                    }
                }
                .animation(
                    DesignTokens.Motion.animation(for: .page, reduceMotion: reduceMotion),
                    value: category)
            }
        }
        .tint(DesignTokens.Colors.accent)
        .background(DesignTokens.Colors.canvas)
        .onAppear { launchAtLogin.refresh() }
    }

    private func updateLayout(_ width: CGFloat) {
        let wide = width >= SettingsLayout.wideThreshold
        if wide != wideLayout { wideLayout = wide }
    }

    /// Segmented choices share a width, so their edges and segments line up from row to row.
    static let choiceWidth: CGFloat = 220

    private var general: some View {
        SettingsCard(
            String(localized: "通用"), symbol: "slider.horizontal.3",
            note: String(localized: "清晏何时启动，以及温度用哪种单位显示。")
        ) {
            SettingsRow(String(localized: "登录时启动"), detail: launchAtLogin.statusText) {
                Toggle(
                    "登录时启动",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) })
                )
                .settingsSwitch()
            }
            if launchAtLogin.status == .requiresApproval {
                Button("打开登录项设置…") { launchAtLogin.openLoginItemsSettings() }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
                    .padding(.bottom, 12)
            }
            if let error = launchAtLogin.errorMessage {
                SettingsMessage(error)
            }
            SettingsDivider()
            SettingsRow(String(localized: "温度单位")) {
                SegmentedControl(
                    String(localized: "温度单位"),
                    options: TemperatureUnit.allCases.map { .init($0.title, value: $0) },
                    selection: $unit
                )
                .controlSize(.small)
                .frame(width: Self.choiceWidth)
            }
        }
    }

    private var modules: some View {
        SettingsCard(
            String(localized: "模块"), symbol: "square.grid.2x2",
            note: String(localized: "只打开需要的功能；关闭的模块不再显示，也不再为它读取数据。"),
            details: String(
                localized:
                    "关闭的模块会从侧栏、概览、菜单栏面板和「视图」菜单中隐藏，并停止只为它读取的数据；菜单栏显示项、提醒、风扇曲线和自动规则仍在使用的数据照常读取。关闭折扇前会先把风扇交回系统自动，之后风扇快捷键和设置风扇模式的快捷指令不再生效。"
            )
        ) {
            ForEach(Array(AppModule.allCases.enumerated()), id: \.element) { index, module in
                if index > 0 {
                    SettingsDivider(inset: ModuleRow.textInset)
                }
                ModuleRow(module: module, isOn: moduleBinding(module))
                    .disabled(module == .fanControl && state.isBusy)
            }
            if let moduleError {
                SettingsMessage(moduleError)
            }
        }
    }

    private var notifications: some View {
        SettingsCard(
            String(localized: "通知"), symbol: "bell.badge",
            note: String(localized: "温度过高或风扇异常时提醒你；提醒不会改变风扇行为。"),
            details: String(
                localized:
                    "高温提醒使用主温度；传感器提醒分别设置，10 分钟内每个传感器最多提醒一次。风扇转速过低或不可读持续 30 秒时提醒。提醒不改变风扇行为，开启时才请求通知权限。"
            )
        ) {
            SettingsRow(String(localized: "高温提醒")) {
                Toggle(
                    "高温提醒",
                    isOn: Binding(
                        get: { alertEnabled },
                        set: { enabled in
                            if enabled {
                                Task { await alerts.enable() }
                            } else {
                                alerts.disable()
                            }
                        })
                )
                .settingsSwitch()
                .disabled(alerts.isRequestingAuthorization)
            }
            SettingsDivider()
            SettingsRow(String(localized: "提醒阈值")) {
                HStack(spacing: 8) {
                    Text(DisplayFormat.temperature(threshold, unit: unit, fractionDigits: 0))
                        .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Stepper(
                        "提醒阈值", value: $threshold, in: TemperatureAlertPolicy.thresholdRange,
                        step: 1
                    )
                    .labelsHidden()
                    .accessibilityValue(
                        DisplayFormat.temperature(threshold, unit: unit, fractionDigits: 0))
                }
            }
            .disabled(!alertEnabled)
            SettingsDivider()
            SettingsRow(String(localized: "风扇异常提醒")) {
                Toggle(
                    "风扇异常提醒",
                    isOn: Binding(
                        get: { fanAnomalyEnabled },
                        set: { enabled in
                            if enabled {
                                Task {
                                    if await alerts.requestPermission() { fanAnomalyEnabled = true }
                                }
                            } else {
                                fanAnomalyEnabled = false
                            }
                        })
                )
                .settingsSwitch()
                .disabled(alerts.isRequestingAuthorization)
            }
            if !sensorPreferences.sensorThresholds.isEmpty {
                SettingsDivider()
                sensorAlerts
            }
            if let message = alerts.message {
                SettingsMessage(message, tint: DesignTokens.Colors.statusAttention)
            }
        }
    }

    /// Per-sensor thresholds set on the Sensors page, each removable here.
    private var sensorAlerts: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("已设置的传感器提醒")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.top, 12)
                .padding(.bottom, 4)
            ForEach(sensorPreferences.sensorThresholds.keys.sorted(), id: \.self) { id in
                let name = state.snapshot?.sensors.first { $0.id == id }?.name ?? id
                SensorAlertRow(
                    name: name,
                    threshold: DisplayFormat.temperature(
                        sensorPreferences.sensorThresholds[id], unit: unit)
                ) {
                    sensorPreferences.setThreshold(nil, for: id)
                }
            }
        }
        .padding(.bottom, 6)
    }

    private var sampling: some View {
        SettingsCard(
            String(localized: "采样与历史"), symbol: "clock.arrow.circlepath",
            note: String(localized: "间隔越短，读数越及时，后台开销也越大。"),
            details: String(
                localized:
                    "应用内历史与统计保存在内存中，退出后清除；小组件共享容器可能保留最近的读数摘要。原始 SMC 温度键只在打开「散热」页时全部读取；菜单栏、提醒、风扇曲线和自动规则引用的键，以及散热模块开启时收藏的键会持续读取。"
            )
        ) {
            SettingsRow(String(localized: "采样间隔")) {
                SegmentedControl(
                    String(localized: "采样间隔"),
                    options: SamplingInterval.allCases.map { .init($0.title, value: $0) },
                    selection: $samplingInterval
                )
                .controlSize(.small)
                .frame(width: Self.choiceWidth)
            }
            SettingsDivider()
            SettingsRow(String(localized: "历史长度")) {
                SegmentedControl(
                    String(localized: "历史长度"),
                    options: HistoryLength.allCases.map { .init($0.title, value: $0) },
                    selection: $historyLength
                )
                .controlSize(.small)
                .frame(width: Self.choiceWidth)
            }
        }
    }

    /// Turning Fan Control off first hands the fans back to System Auto; while that is not
    /// confirmed the module stays on and the reason is shown.
    private func moduleBinding(_ module: AppModule) -> Binding<Bool> {
        Binding(
            get: { model.isEnabled(module) },
            set: { enabled in
                if module == .fanControl && !enabled {
                    Task {
                        if let reason = await state.prepareForModuleOff(presets: draft.presets) {
                            moduleError = reason
                        } else {
                            moduleError = nil
                            model.setModuleEnabled(.fanControl, false)
                        }
                    }
                } else {
                    moduleError = nil
                    model.setModuleEnabled(module, enabled)
                }
            })
    }
}


/// A module with its tile, name and scope, and its switch. The tile turns to ink while the
/// module is off, so the list shows at a glance what is on.
private struct ModuleRow: View {
    static let tileSize: CGFloat = 28
    static let textInset: CGFloat = tileSize + 12

    let module: AppModule
    let isOn: Binding<Bool>

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let on = isOn.wrappedValue
        HStack(spacing: 12) {
            Image(systemName: module.symbol)
                .font(.system(size: 15))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: Self.tileSize, height: Self.tileSize)
                .opacity(on ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 2) {
                Text(module.title)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(on ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                Text(module.settingsDetail)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                switch module {
                case .spaceLens: SpaceLensBackendBadge()
                case .dailyTools: DailyToolsBackendBadge()
                default: EmptyView()
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The switch keeps the name and scope as its label for assistive technologies.
            .accessibilityHidden(true)
            Toggle(isOn: isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(module.title, systemImage: module.symbol)
                    Text(module.settingsDetail)
                }
            }
            .settingsSwitch()
        }
        .padding(.vertical, 9)
        .animation(DesignTokens.Motion.quick, value: on)
    }
}



/// One per-sensor alert: the sensor and its threshold, with removal that appears under the
/// pointer (and is always available to VoiceOver and as a named action).
private struct SensorAlertRow: View {
    let name: String
    let threshold: String
    let remove: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "thermometer.medium")
                .font(.system(size: 12))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(name)
                .font(DesignTokens.TypeSize.bodyFont)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(threshold)
                .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            RemoveButton(label: Text("删除 \(name)"), visible: isHovered, action: remove)
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(minHeight: 34)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(DesignTokens.Colors.hoverFill)
                .opacity(isHovered ? 1 : 0))
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("删除 \(name)"), remove)
    }
}
