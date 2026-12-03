import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import ServiceManagement
import SwiftUI

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, appearance, modules, menuBar, telemetry, notifications, permissions, hotkeys, fanControl, about

    var id: Self { self }
    var title: String {
        switch self {
        case .general: String(localized: "通用")
        case .appearance: String(localized: "外观")
        case .modules: String(localized: "模块")
        case .menuBar: String(localized: "菜单栏")
        case .telemetry: String(localized: "温度与历史")
        case .notifications: String(localized: "通知")
        case .permissions: String(localized: "权限")
        case .hotkeys: String(localized: "快捷键")
        case .fanControl: String(localized: "折扇")
        case .about: String(localized: "关于")
        }
    }

    var symbol: String? {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .modules: "square.grid.2x2"
        case .menuBar: "menubar.rectangle"
        case .notifications: "bell"
        case .permissions: "lock.shield"
        case .hotkeys: "command"
        case .fanControl: "fanblades"
        case .about: "info.circle"
        default: nil
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @EnvironmentObject private var alerts: TemperatureAlertController
    @Environment(\.turnOffDailyTools) private var turnOffDailyTools

    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @AppStorage(SettingsKey.samplingInterval) private var samplingInterval = AppSettings.standard
        .samplingInterval
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard
        .historyLength
    @AppStorage(SettingsKey.highTemperatureAlertEnabled) private var alertEnabled = false
    @AppStorage(SettingsKey.highTemperatureThreshold) private var threshold = TemperatureAlertPolicy
        .defaultThresholdCelsius
    @AppStorage(SettingsKey.fanAnomalyEnabled) private var fanAnomalyEnabled = false
    @State private var isRestoringDailyTools = false
    @State private var moduleError: String?
    @State private var categoryOverride: SettingsCategory?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    init() {
        _categoryOverride = State(initialValue: nil)
    }

    init(category: SettingsCategory) {
        _categoryOverride = State(initialValue: category)
    }

    private var category: SettingsCategory {
        categoryOverride ?? model.settingsCategory
    }

    private var categorySelection: Binding<SettingsCategory> {
        Binding(
            get: { categoryOverride ?? model.settingsCategory },
            set: { selected in
                if categoryOverride != nil {
                    categoryOverride = selected
                } else {
                    model.selectSettingsCategory(selected)
                }
            })
    }

    var body: some View {
        ScrollView {
            PageScaffold(
                title: String(localized: "设置"),
                subtitle: String(localized: "为这台 Mac 调整清晏的工作方式")
            ) {
                VStack(alignment: .leading, spacing: 20) {
                    CategoryTabs(
                        String(localized: "设置分类"),
                        iconOptions: SettingsCategory.allCases.map { category in
                            CategoryTabs<SettingsCategory>.Option(
                                category.title, value: category, symbol: category.symbol)
                        },
                        selection: categorySelection
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 28) {
                        switch category {
                        case .general:
                            startup
                            readings
                        case .appearance: AppearanceSection()
                        case .telemetry: TelemetrySettingsSections()
                        case .modules: modules
                        case .menuBar: MenuBarItemsSection()
                        case .notifications: notifications
                        case .permissions: PermissionsSection()
                        case .hotkeys: HotkeysSection()
                        case .fanControl:
                            HelperSection()
                            ProSection()
                        case .about:
                            UpdateSection()
                            AboutCard()
                        }
                    }
                    .id(category)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(DesignTokens.Motion.pageTransition(reduceMotion: reduceMotion))
                }
                .animation(
                    DesignTokens.Motion.animation(for: .page, reduceMotion: reduceMotion),
                    value: category)
            }
        }
        .tint(DesignTokens.Colors.accentFill)
        .background(DesignTokens.Colors.canvas)
        .onAppear { launchAtLogin.refresh() }
    }

    /// Segmented choices share a width, so their edges and segments line up from row to row.
    static let choiceWidth: CGFloat = 220

    private var startup: some View {
        SettingsCard(
            String(localized: "启动"), symbol: "power", note: launchAtLoginSummary
        ) {
            SettingsRow(String(localized: "登录时启动")) {
                Toggle(
                    "登录时启动",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) })
                )
                .settingsSwitch()
            }
            if launchAtLogin.status == .requiresApproval {
                SettingsMessage(launchAtLogin.statusText, tint: DesignTokens.Colors.statusAttention) {
                    Button("打开登录项设置") { launchAtLogin.openLoginItemsSettings() }
                        .buttonStyle(SoftButtonStyle())
                        .controlSize(.small)
                        .fixedSize()
                }
            }
            if let error = launchAtLogin.errorMessage {
                SettingsMessage(error)
            }
        }
    }

    /// What happens at the next login, which the switch alone does not say while macOS waits for
    /// the user's approval.
    private var launchAtLoginSummary: String {
        switch launchAtLogin.status {
        case .enabled: String(localized: "登录后会自动在菜单栏打开清晏。")
        case .requiresApproval: String(localized: "登录时启动还没有生效。")
        case .notRegistered, .notFound: String(localized: "登录后不会自动打开清晏。")
        @unknown default: String(localized: "无法读取登录项状态。")
        }
    }

    private var readings: some View {
        SettingsCard(
            String(localized: "读数"), symbol: "gauge.with.dots.needle.50percent",
            note: String(localized: "温度单位、读数刷新频率和图表可回看的时长。"),
            details: String(
                localized:
                    "原始 SMC 温度键只在打开「散热」页时全部读取；菜单栏、提醒、风扇曲线和自动规则用到的键，以及散热模块开启时收藏的键会持续读取。小组件可能保留最近一次读数摘要。"
            )
        ) {
            SettingsRow(
                String(localized: "温度单位"), detail: String(localized: "所有温度读数都按此单位显示。")
            ) {
                SegmentedControl(
                    String(localized: "温度单位"),
                    options: TemperatureUnit.allCases.map { .init($0.title, value: $0) },
                    selection: $unit
                )
                .controlSize(.small)
                .frame(minWidth: 180, idealWidth: Self.choiceWidth, maxWidth: Self.choiceWidth)
            }
            SettingsDivider()
            SettingsRow(
                String(localized: "采样间隔"),
                detail: String(localized: "间隔越短读数越及时，后台开销也越大。")
            ) {
                SegmentedControl(
                    String(localized: "采样间隔"),
                    options: SamplingInterval.allCases.map { .init($0.title, value: $0) },
                    selection: $samplingInterval
                )
                .controlSize(.small)
                .frame(minWidth: 180, idealWidth: Self.choiceWidth, maxWidth: Self.choiceWidth)
            }
            SettingsDivider()
            SettingsRow(
                String(localized: "历史长度"),
                detail: String(localized: "原始采样在内存中保留的时长；退出后清除。")
            ) {
                SegmentedControl(
                    String(localized: "历史长度"),
                    options: HistoryLength.allCases.map { .init($0.title, value: $0) },
                    selection: $historyLength
                )
                .controlSize(.small)
                .frame(minWidth: 180, idealWidth: Self.choiceWidth, maxWidth: Self.choiceWidth)
            }
        }
    }

    private var modules: some View {
        SettingsCard(
            String(localized: "模块"), symbol: "square.grid.2x2",
            note: String(localized: "只打开需要的功能；关闭的模块不再显示，只为它读取的数据也随之停止。"),
            details: String(
                localized:
                    "关闭的模块会从侧栏、概览、菜单栏面板和「视图」菜单中隐藏；菜单栏项目、提醒、风扇曲线和自动规则仍需要的读数会继续读取。关闭折扇前会先把风扇交回系统自动，之后风扇快捷键和设置风扇模式的快捷指令不再生效。"
            )
        ) {
            ForEach(Array(AppModule.allCases.enumerated()), id: \.element) { index, module in
                if index > 0 {
                    SettingsDivider(inset: ModuleRow.textInset)
                }
                let restoringDailyTools = module == .dailyTools && isRestoringDailyTools
                let fanBusy = module == .fanControl && state.isBusy
                let detail = if restoringDailyTools {
                    String(localized: "正在恢复日常工具，确认后才会关闭。")
                } else if fanBusy {
                    String(localized: "风扇控制正在执行操作，完成后才能关闭。")
                } else {
                    module.settingsDetail
                }
                ModuleRow(module: module, isOn: moduleBinding(module), detail: detail)
                    .disabled(restoringDailyTools || fanBusy)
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
            details: String(localized: "首次打开任一提醒时，macOS 会询问是否允许清晏发送通知。")
        ) {
            SettingsRow(
                String(localized: "高温提醒"),
                detail: String(localized: "固定芯片温度达到阈值时通知；与界面显示的主温度可能不同。10 分钟内最多一次。")
            ) {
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
            SettingsRow(
                String(localized: "固定芯片温度阈值"),
                detail: alertEnabled ? nil : String(localized: "先打开高温提醒。")
            ) {
                HStack(spacing: 8) {
                    Text(DisplayFormat.temperature(threshold, unit: unit, fractionDigits: 0))
                        .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                        .foregroundStyle(
                            alertEnabled
                                ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary)
                    Stepper(
                        "固定芯片温度阈值", value: $threshold, in: TemperatureAlertPolicy.thresholdRange,
                        step: 1
                    )
                    .labelsHidden()
                    .accessibilityValue(
                        DisplayFormat.temperature(threshold, unit: unit, fractionDigits: 0))
                }
            }
            .disabled(!alertEnabled)
            SettingsDivider()
            SettingsRow(
                String(localized: "风扇异常提醒"),
                detail: String(localized: "风扇转速过低或读不到持续 30 秒时通知。")
            ) {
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
            SettingsDivider()
            SensorAlertsSection(unit: unit)
            if let message = alerts.message {
                SettingsMessage(message, tint: DesignTokens.Colors.statusAttention) {
                    Button("打开通知设置") {
                        if let url = URL(
                            string: "x-apple.systempreferences:com.apple.preference.notifications")
                        {
                            openURL(url)
                        }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
                    .fixedSize()
                }
            }
        }
    }


    /// Modules with restorable effects stay on until their restoration is confirmed.
    private func moduleBinding(_ module: AppModule) -> Binding<Bool> {
        Binding(
            get: { model.isEnabled(module) },
            set: { enabled in
                if module == .dailyTools && !enabled {
                    guard !isRestoringDailyTools else { return }
                    moduleError = nil
                    isRestoringDailyTools = true
                    Task {
                        defer { isRestoringDailyTools = false }
                        do {
                            try await turnOffDailyTools()
                        } catch {
                            moduleError = error.localizedDescription
                        }
                    }
                } else if module == .fanControl && !enabled {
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

/// Keeps live sensor-name updates scoped to the alert list rather than invalidating all settings.
private struct SensorAlertsSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var sensorPreferences: SensorPreferences
    let unit: TemperatureUnit

    var body: some View {
        let sensorsOn = model.isEnabled(.sensors)
        let thresholds = sensorPreferences.sensorThresholds
        VStack(alignment: .leading, spacing: 0) {
            SettingsGroupHeader(String(localized: "传感器提醒")) {
                if sensorsOn {
                    Button("前往散热") { model.selection = .sensors }
                        .buttonStyle(QuietButtonStyle(isLink: true))
                        .controlSize(.small)
                }
            }
            if thresholds.isEmpty {
                Text(
                    sensorsOn
                        ? String(localized: "在「散热」页打开某个传感器的详情即可设置单独的阈值；每个传感器 10 分钟内最多提醒一次。")
                        : String(localized: "打开「散热」模块后，可为单个传感器设置单独的阈值。")
                )
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .padding(.bottom, 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(thresholds.keys.sorted(), id: \.self) { id in
                        SensorAlertRow(
                            snapshotUpdates: state.snapshotUpdates,
                            sensorID: id,
                            threshold: DisplayFormat.temperature(
                                thresholds[id], unit: unit, fractionDigits: 0)
                        ) {
                            sensorPreferences.setThreshold(nil, for: id)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }
}


/// A module with its tile, name and scope, and its switch. The tile fades while the module is
/// off, so the list shows at a glance what is on. A backend that is not ready is named beside the
/// module; a ready one needs no badge.
private struct ModuleRow: View {
    static let tileSize: CGFloat = 28
    static let textInset: CGFloat = tileSize + 12

    let module: AppModule
    let isOn: Binding<Bool>
    let detail: String

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.sweepService) private var sweepService
    @Environment(\.dailyToolsService) private var dailyToolsService

    var body: some View {
        let on = isOn.wrappedValue
        HStack(spacing: 12) {
            Image(systemName: module.symbol)
                .font(.system(size: 15))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: Self.tileSize, height: Self.tileSize)
                .opacity(on ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(module.title)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(
                            on ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                    switch module {
                    case .sweep where sweepService.availability != .ready:
                        SweepBackendBadge()
                    case .dailyTools where dailyToolsService.availability != .ready:
                        DailyToolsBackendBadge()
                    default:
                        EmptyView()
                    }
                }
                Text(detail)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .opacity(isEnabled ? 1 : 0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The switch keeps the name and scope as its label for assistive technologies.
            .accessibilityHidden(true)
            Toggle(isOn: isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(module.title, systemImage: module.symbol)
                    Text(detail)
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
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let sensorID: String
    let threshold: String
    let remove: () -> Void

    private var name: String {
        snapshotUpdates.value?.sensors.first { $0.id == sensorID }?.name ?? sensorID
    }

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
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .frame(minWidth: 72, alignment: .trailing)
            RemoveButton(label: Text("删除 \(name)"), visible: isHovered, action: remove)
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(minHeight: 34)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .fill(DesignTokens.Colors.hoverFill)
                .opacity(isHovered ? 1 : 0))
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("删除 \(name)"), remove)
    }
}
