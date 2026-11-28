import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.sectionSpacing) {
                PageHeader(
                    String(localized: "设置"),
                    subtitle: String(localized: "显示、采样、登录项、通知与后台助手"),
                    symbol: SidebarPage.settings.symbol, tint: SidebarPage.settings.tint)
                general
                modules
                AppearanceSection()
                MenuBarItemsSection()
                HotkeysSection()
                notifications
                sampling
                HelperSection()
                ProSection()
                UpdateSection()
                AboutCard()
            }
            .frame(maxWidth: SettingsLayout.maxWidth, alignment: .leading)
            .padding(Theme.pagePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { launchAtLogin.refresh() }
    }

    private var general: some View {
        SettingsCard(
            String(localized: "通用"), symbol: "slider.horizontal.3",
            disclosureID: SettingsDisclosureID.general, expandedByDefault: true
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
                SegmentedChoice(
                    String(localized: "温度单位"),
                    options: TemperatureUnit.allCases.map { .init($0, title: $0.title) },
                    selection: Binding(get: { unit }, set: { if let value = $0 { unit = value } }),
                    fills: false)
            }
        }
    }

    private var modules: some View {
        SettingsCard(
            String(localized: "模块"), symbol: "square.grid.2x2",
            disclosureID: SettingsDisclosureID.modules,
            note: String(
                localized:
                    "关闭的模块会从侧栏、总览、菜单栏面板和「视图」菜单中隐藏，并停止只为它读取的数据；菜单栏显示项、提醒、风扇曲线和自动规则仍在使用的数据照常读取。关闭风扇控制前会先把风扇交回系统自动，之后风扇快捷键和设置风扇模式的快捷指令不再生效。"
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
            disclosureID: SettingsDisclosureID.notifications,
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
                        .font(.app(.body).monospacedDigit())
                        .foregroundStyle(alertEnabled ? Color.primary : Color.secondary)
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
                SettingsMessage(message, tint: Theme.warning)
            }
        }
    }

    /// Per-sensor thresholds set on the Sensors page, each removable here.
    private var sensorAlerts: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("已设置的传感器提醒")
                .font(.app(.subheadline).weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            ForEach(sensorPreferences.sensorThresholds.keys.sorted(), id: \.self) { id in
                let name = state.snapshot?.sensors.first { $0.id == id }?.name ?? id
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name)
                            .font(.app(.callout))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(
                            DisplayFormat.temperature(
                                sensorPreferences.sensorThresholds[id], unit: unit)
                        )
                        .font(.app(.caption).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    RemoveButton(label: Text("删除 \(name)")) {
                        sensorPreferences.setThreshold(nil, for: id)
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 8)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.panel))
            }
        }
        .padding(.vertical, 12)
    }

    private var sampling: some View {
        SettingsCard(
            String(localized: "采样与历史"), symbol: "clock.arrow.circlepath",
            disclosureID: SettingsDisclosureID.sampling,
            note: String(
                localized:
                    "应用内历史与统计保存在内存中，退出后清除；小组件共享容器可能保留最近的读数摘要。原始 SMC 温度键只在打开「传感器」页时全部读取；菜单栏、提醒、风扇曲线和自动规则引用的键，以及传感器模块开启时收藏的键会持续读取。"
            )
        ) {
            SettingsRow(String(localized: "采样间隔")) {
                SegmentedChoice(
                    String(localized: "采样间隔"),
                    options: SamplingInterval.allCases.map { .init($0, title: $0.title) },
                    selection: Binding(
                        get: { samplingInterval },
                        set: { if let value = $0 { samplingInterval = value } }),
                    fills: false)
            }
            SettingsDivider()
            SettingsRow(String(localized: "历史长度")) {
                SegmentedChoice(
                    String(localized: "历史长度"),
                    options: HistoryLength.allCases.map { .init($0, title: $0.title) },
                    selection: Binding(
                        get: { historyLength },
                        set: { if let value = $0 { historyLength = value } }),
                    fills: false)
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

// MARK: - Settings layout

enum SettingsDisclosureID {
    static let general = "general"
    static let modules = "modules"
    static let appearance = "appearance"
    static let menuBar = "menu-bar"
    static let hotkeys = "hotkeys"
    static let notifications = "notifications"
    static let sampling = "sampling"
    static let helper = "helper"
    static let pro = "pro"
    static let updates = "updates"
    static let about = "about"
}

enum SettingsLayout {
    /// Settings read as one column; past this width rows only push label and control apart.
    static let maxWidth: CGFloat = 860
}

/// A group of settings on one card: the group's badge and title (with optional status trailing),
/// the rows, and an optional note that closes the card.
struct SettingsCard<Trailing: View, Content: View>: View {
    let title: String
    let symbol: String
    let note: String?
    let trailing: Trailing
    let content: Content
    let disclosureID: String
    @AppStorage private var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        _ title: String, symbol: String, disclosureID: String,
        note: String? = nil, expandedByDefault: Bool = false,
        @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.symbol = symbol
        self.note = note
        self.disclosureID = disclosureID
        self.trailing = trailing()
        self.content = content()
        _isExpanded = AppStorage(
            wrappedValue: expandedByDefault,
            SettingsKey.settingsDisclosureExpanded(disclosureID))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    withAnimation(reduceMotion ? nil : Motion.disclosure) {
                        isExpanded.toggle()
                    }
                } label: {
                    CardHeader(title, symbol: symbol) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10 + Theme.fontIncrease, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityLabel(Text(title))
                .accessibilityValue(
                    Text(isExpanded ? String(localized: "已展开") : String(localized: "已收起"))
                )
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                trailing
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.bottom, 6)
            if isExpanded {
                content
                if let note {
                    Text(note)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 10)
                }
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
    }
}

extension SettingsCard where Trailing == EmptyView {
    init(
        _ title: String, symbol: String, disclosureID: String,
        note: String? = nil, expandedByDefault: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title, symbol: symbol, disclosureID: disclosureID, note: note,
            expandedByDefault: expandedByDefault, trailing: { EmptyView() }, content: content)
    }
}

/// One setting: its name, and an explanation beneath when there is one, on the left; its control
/// on the right. The control carries the same name for assistive technologies (its label is only
/// hidden from view), so the visible name is not read a second time.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    let control: Control

    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.app(.body))
                    .accessibilityHidden(true)
                if let detail {
                    Text(detail)
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.vertical, 10)
        .frame(minHeight: 46)
    }
}

/// The hairline between rows of a card; `inset` lines it up with text that follows an icon.
struct SettingsDivider: View {
    var inset: CGFloat = 0
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(Theme.rule.opacity(0.7))
            .frame(height: 1 / displayScale)
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

/// A problem or notice about the card it sits in: a warning mark in the tint on a trace of it.
struct SettingsMessage: View {
    let text: String
    var tint: Color

    init(_ text: String, tint: Color = Theme.alarm) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Label {
            Text(text)
                .foregroundStyle(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(tint)
        }
        .font(.app(.caption))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.09))
        )
        .padding(.vertical, 8)
    }
}

/// Removes one entry of a list: the white minus on red that macOS uses for removal, with the
/// quiet highlight under the pointer.
struct RemoveButton: View {
    let label: Text
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill")
                .font(.system(size: 13 + Theme.fontIncrease))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, Theme.alarm.opacity(isEnabled ? 0.9 : 0.4))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(QuietButtonStyle())
        .help("删除")
        .accessibilityLabel(label)
    }
}

extension View {
    /// A switch at the trailing edge of a settings row; its label still names it for assistive
    /// technologies.
    func settingsSwitch() -> some View {
        labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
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
            IconTile(
                module.page.symbol, tint: on ? module.page.tint : Theme.ink, size: Self.tileSize
            )
            .opacity(on ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 2) {
                Text(module.title)
                    .font(.app(.body))
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                Text(module.settingsDetail)
                    .font(.app(.caption))
                    .foregroundStyle(.secondary)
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
        .motion(Motion.status, value: on, moves: false)
    }
}

/// Install state of the resident helper, with install, update and uninstall.
private struct HelperSection: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginController
    @State private var confirmingUninstall = false

    var body: some View {
        let helper = state.helper
        let busy = state.isBusy || helper == .installing
        let primaryTitle = installTitle(helper)
        let uninstallable = helper == .outdated || helper == .unreachable || helper == .ready
        SettingsCard(
            String(localized: "后台助手"), symbol: "lock.shield",
            disclosureID: SettingsDisclosureID.helper
        ) {
            HStack(spacing: 8) {
                if helper == .checking || helper == .installing {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                StatusPill(title: statusText(helper), color: statusColor(helper))
            }
            .motion(Motion.status, value: helper, moves: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("状态")
            .accessibilityValue(statusText(helper))
        } content: {
            Text("后台助手以管理员身份运行，只负责切换风扇模式。")
                .font(.app(.callout))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            if primaryTitle != nil || uninstallable {
                HStack(spacing: 8) {
                    if let primaryTitle {
                        installButton(primaryTitle, prominent: helper != .ready)
                            .disabled(busy)
                    }
                    if helper == .unreachable {
                        Button("打开登录项设置") { launchAtLogin.openLoginItemsSettings() }
                            .buttonStyle(SoftButtonStyle())
                    }
                    Spacer(minLength: 8)
                    if uninstallable {
                        Button("卸载…", role: .destructive) { confirmingUninstall = true }
                            .buttonStyle(SoftButtonStyle(tint: Theme.alarm))
                            .disabled(busy)
                    }
                }
                .padding(.top, 14)
            }
            if let message = state.message {
                SettingsMessage(message, tint: .secondary)
            }
        }
        .confirmationDialog("卸载后台助手？", isPresented: $confirmingUninstall) {
            Button("卸载…", role: .destructive) {
                Task { await state.uninstallHelper() }
            }
        } message: {
            Text("风扇会交回系统自动；之后切换到非自动模式需要重新安装并输入密码。")
        }
    }

    /// Installing, updating or repairing is what the card is for; reinstalling a working helper
    /// is not, so it stays secondary.
    @ViewBuilder
    private func installButton(_ title: String, prominent: Bool) -> some View {
        let button = Button(title) { state.installRequest = InstallRequest(mode: state.mode) }
        if prominent {
            button.buttonStyle(PrimaryButtonStyle())
        } else {
            button.buttonStyle(SoftButtonStyle())
        }
    }

    private func statusText(_ helper: HelperAvailability) -> String {
        switch helper {
        case .checking: String(localized: "正在检查…")
        case .notInstalled: String(localized: "未安装")
        case .outdated: String(localized: "需要更新（清晏已更新）")
        case .unreachable: String(localized: "已安装，但无法连接")
        case .ready: String(localized: "已安装，正在运行")
        case .installing: String(localized: "正在安装…")
        }
    }

    private func statusColor(_ helper: HelperAvailability) -> Color {
        switch helper {
        case .checking, .notInstalled: Theme.faint
        case .outdated: Theme.power
        case .unreachable: Theme.alarm
        case .ready: Theme.normalTemperature
        case .installing: Theme.accent
        }
    }

    private func installTitle(_ helper: HelperAvailability) -> String? {
        switch helper {
        case .notInstalled: String(localized: "安装…")
        case .outdated: String(localized: "更新…")
        case .unreachable, .ready: String(localized: "重新安装…")
        case .checking, .installing: nil
        }
    }
}

/// The app's name and version on its brand tile, where the readings come from, and the privacy
/// details.
private struct AboutCard: View {
    @State private var showingPrivacy = false
    @AppStorage(SettingsKey.settingsDisclosureExpanded(SettingsDisclosureID.about))
    private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Button {
                    withAnimation(reduceMotion ? nil : Motion.disclosure) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 14) {
                        BrandPaperTile(size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("清晏 · Halcyon")
                                .font(.app(.headline))
                            Text("版本 \(version)（\(build)）")
                                .font(.app(.caption).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10 + Theme.fontIncrease, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityLabel(Text("清晏 · Halcyon"))
                .accessibilityValue(
                    Text(isExpanded ? String(localized: "已展开") : String(localized: "已收起"))
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("隐私说明…") { showingPrivacy = true }
                    .buttonStyle(SoftButtonStyle())
                    .controlSize(.small)
            }
            .padding(.bottom, isExpanded ? 14 : 0)
            if isExpanded {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 10) {
                    note(
                        "温度：IOHID 温度传感器（芯片 die、NAND、电池等，按自身名称归类）；SMC T*** 原始键按原名显示，不推断含义。",
                        symbol: "thermometer.medium")
                    note(
                        "风扇：SMC 实际转速、最低/最高与控制器目标（F#Ac/F#Mn/F#Mx/F#Tg）。功耗：SMC PSTR 与 PDTR。CPU：主机处理器负载统计。",
                        symbol: "fanblades")
                    note(
                        "系统热压力来自 macOS（thermalState），与温度、风扇转速是不同的量。",
                        symbol: "gauge.with.dots.needle.33percent")
                    note("读不到或不可信的值显示为「—」，不会以 0 代替。", symbol: "minus.circle")
                    note(
                        "风扇控制由后台助手执行；支持的 Apple 芯片 Mac 中，仅 Mac17,9 经验证，其他机型为测试版。Intel Mac 只提供监测。",
                        symbol: "lock.shield")
                }
                .padding(.top, 14)
            }
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .instrumentCard()
        .sheet(isPresented: $showingPrivacy) {
            PrivacyDetailsView()
        }
    }

    private func note(_ text: LocalizedStringKey, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 11 + Theme.fontIncrease, weight: .medium))
                .foregroundStyle(Theme.ink)
                .frame(width: 18)
                .accessibilityHidden(true)
            Text(text)
                .font(.app(.caption))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
