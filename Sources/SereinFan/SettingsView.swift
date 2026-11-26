import MistCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: PanelState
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(String(localized: "设置"), subtitle: String(localized: "显示、采样、登录项、通知与后台助手"))
                .padding(.horizontal, Theme.pagePadding)
                .padding(.top, Theme.pagePadding)
            form
        }
        .onAppear { launchAtLogin.refresh() }
    }

    private var form: some View {
        Form {
            Section {
                Picker("温度单位", selection: $unit) {
                    ForEach(TemperatureUnit.allCases) { unit in
                        Text(unit.title).tag(unit)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("显示")
            }

            MenuBarItemsSection()
            HotkeysSection()

            Section {
                Picker("采样间隔", selection: $samplingInterval) {
                    ForEach(SamplingInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                .pickerStyle(.segmented)
                Picker("历史长度", selection: $historyLength) {
                    ForEach(HistoryLength.allCases) { length in
                        Text(length.title).tag(length)
                    }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("采样与历史")
            } footer: {
                Text("应用内历史与统计保存在内存中，退出后清除；小组件共享容器可能保留最近的读数摘要。原始 SMC 温度键仅在传感器页读取；收藏、菜单栏或提醒引用的键会持续读取。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Section {
                Toggle(
                    "登录时启动",
                    isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }))
                Text(launchAtLogin.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if launchAtLogin.status == .requiresApproval {
                    Button("打开登录项设置…") { launchAtLogin.openLoginItemsSettings() }
                }
                if let error = launchAtLogin.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.alarm)
                }
            } header: {
                Text("通用")
            }

            Section {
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
                .disabled(alerts.isRequestingAuthorization)
                LabeledContent("提醒阈值") {
                    HStack(spacing: 6) {
                        Text(DisplayFormat.temperature(threshold, unit: unit, fractionDigits: 0))
                            .monospacedDigit()
                        Stepper(
                            "提醒阈值", value: $threshold, in: TemperatureAlertPolicy.thresholdRange,
                            step: 1
                        )
                        .labelsHidden()
                    }
                }
                .disabled(!alertEnabled)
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
                .disabled(alerts.isRequestingAuthorization)
                if !sensorPreferences.sensorThresholds.isEmpty {
                    Text("已设置的传感器提醒")
                        .font(.subheadline.weight(.medium))
                    ForEach(sensorPreferences.sensorThresholds.keys.sorted(), id: \.self) { id in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(state.snapshot?.sensors.first { $0.id == id }?.name ?? id)
                                Text(DisplayFormat.temperature(sensorPreferences.sensorThresholds[id], unit: unit))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("删除") { sensorPreferences.setThreshold(nil, for: id) }
                        }
                    }
                }
                if let message = alerts.message {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.heat)
                }
            } header: {
                Text("通知")
            } footer: {
                Text("高温提醒使用主温度；传感器提醒分别设置，10 分钟内每个传感器最多提醒一次。风扇转速过低或不可读持续 30 秒时提醒。提醒不改变风扇行为，开启时才请求通知权限。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            #if !APP_STORE
            HelperSection()
            ProSection()
            UpdateSection()
            #endif

            Section {
                AboutView()
            } header: {
                Text("关于")
            }
        }
        .formStyle(.grouped)
    }
}

#if !APP_STORE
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
        Section {
            LabeledContent("状态") {
                Text(statusText(helper))
            }
            if primaryTitle != nil || uninstallable {
                HStack(spacing: 8) {
                    if let primaryTitle {
                        Button(primaryTitle) { state.installRequest = InstallRequest(mode: state.mode) }
                            .disabled(busy)
                    }
                    if helper == .unreachable {
                        Button("打开登录项设置") { launchAtLogin.openLoginItemsSettings() }
                    }
                    Spacer()
                    if uninstallable {
                        Button("卸载…", role: .destructive) { confirmingUninstall = true }
                            .disabled(busy)
                    }
                }
            }
            if let message = state.message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("后台助手")
        } footer: {
            Text("后台助手以管理员身份运行，只负责切换风扇模式。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("卸载后台助手？", isPresented: $confirmingUninstall) {
            Button("卸载…", role: .destructive) {
                Task { await state.uninstallHelper() }
            }
        } message: {
            Text("风扇会交回系统自动；之后切换到非自动模式需要重新安装并输入密码。")
        }
    }

    private func statusText(_ helper: HelperAvailability) -> String {
        switch helper {
        case .checking: String(localized: "正在检查…")
        case .notInstalled: String(localized: "未安装")
        case .outdated: String(localized: "需要更新（折扇已更新）")
        case .unreachable: String(localized: "已安装，但无法连接")
        case .ready: String(localized: "已安装，正在运行")
        case .installing: String(localized: "正在安装…")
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
#endif


private struct AboutView: View {
    @State private var showingPrivacy = false

    var body: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                BrandGlyph()
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 25)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("折扇 · Fanfold").font(.headline)
                    Text("版本 \(version)（\(build)）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                note("温度：IOHID 温度传感器（芯片 die、NAND、电池等，按自身名称归类）；SMC T*** 原始键按原名显示，不推断含义。")
                note("风扇：SMC 实际转速、最低/最高与控制器目标（F#Ac/F#Mn/F#Mx/F#Tg）。功耗：SMC PSTR 与 PDTR。CPU：主机处理器负载统计。")
                note("系统热压力来自 macOS（thermalState），与温度、风扇转速是不同的量。")
                note("读不到或不可信的值显示为「—」，不会以 0 代替。")
                if AppEdition.current.allowsFanControl {
                    note("风扇控制由后台助手执行；支持的 Apple 芯片 Mac 中，仅 Mac17,9 经验证，其他机型为测试版。Intel Mac 只提供监测。")
                } else {
                    note("App Store 版只提供监测；风扇控制仅在官网版提供。")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Button("隐私说明…") { showingPrivacy = true }
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showingPrivacy) {
            PrivacyDetailsView()
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}
