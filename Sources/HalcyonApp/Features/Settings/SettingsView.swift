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
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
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
                    .frame(maxWidth: DesignTokens.Layout.formMaxWidth, alignment: .leading)
                    .transition(DesignTokens.Motion.pageTransition(reduceMotion: reduceMotion))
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

    private var general: some View {
        SettingsCard(
            String(localized: "通用"), symbol: "slider.horizontal.3"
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
                Picker("温度单位", selection: $unit) {
                    ForEach(TemperatureUnit.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 160)
            }
        }
    }

    private var modules: some View {
        SettingsCard(
            String(localized: "模块"), symbol: "square.grid.2x2",
            note: String(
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
            note: String(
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
        VStack(alignment: .leading, spacing: 6) {
            Text("已设置的传感器提醒")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .padding(.bottom, 2)
            ForEach(sensorPreferences.sensorThresholds.keys.sorted(), id: \.self) { id in
                let name = state.snapshot?.sensors.first { $0.id == id }?.name ?? id
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name)
                            .font(DesignTokens.TypeSize.bodyFont)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(
                            DisplayFormat.temperature(
                                sensorPreferences.sensorThresholds[id], unit: unit)
                        )
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                    Spacer(minLength: 8)
                    RemoveButton(label: Text("删除 \(name)")) {
                        sensorPreferences.setThreshold(nil, for: id)
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .padding(.vertical, 7)
                .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(.vertical, 12)
    }

    private var sampling: some View {
        SettingsCard(
            String(localized: "采样与历史"), symbol: "clock.arrow.circlepath",
            note: String(
                localized:
                    "应用内历史与统计保存在内存中，退出后清除；小组件共享容器可能保留最近的读数摘要。原始 SMC 温度键只在打开「散热」页时全部读取；菜单栏、提醒、风扇曲线和自动规则引用的键，以及散热模块开启时收藏的键会持续读取。"
            )
        ) {
            SettingsRow(String(localized: "采样间隔")) {
                Picker("采样间隔", selection: $samplingInterval) {
                    ForEach(SamplingInterval.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 160)
            }
            SettingsDivider()
            SettingsRow(String(localized: "历史长度")) {
                Picker("历史长度", selection: $historyLength) {
                    ForEach(HistoryLength.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 160)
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


