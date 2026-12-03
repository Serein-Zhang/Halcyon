import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct ThermalAssistCard: View {
    @ObservedObject var controller: ThermalAssistController
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsApplications = false

    let snapshot: HardwareSnapshot?
    let showsReadings: Bool
    init(snapshot: HardwareSnapshot?, controller: ThermalAssistController, showsReadings: Bool) {
        self.snapshot = snapshot
        self.controller = controller
        self.showsReadings = showsReadings
    }


    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "高温辅助"), symbol: "thermometer.sun")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                if showsReadings {
                    readings
                    HairlineDivider()
                }

                thresholdControl
                HairlineDivider()
                workloadControls
                HairlineDivider()
                displayControls

                if let issue = controller.issue, !issue.isEmpty {
                    issueRow(issue)
                }

                Text(String(localized: "仅本次运行有效。关闭时恢复；降至恢复温度，或读数未知、过期时也会恢复原状态。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear { controller.refreshOptions() }
    }

    @ViewBuilder
    private var readings: some View {
        let celsius = fixedTemperature
        let pressure = knownPressure
        let temperatureReadout = DesignReadout(
            label: String(localized: "固定芯片温度"),
            value: celsius.map { DisplayFormat.temperatureValue($0, unit: unit) },
            numericValue: celsius,
            unit: celsius == nil ? nil : unit.symbol,
            color: celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                ?? DesignTokens.Colors.textTertiary)
        let pressureReadout = DesignReadout(
            label: String(localized: "系统热压力"), value: pressure?.title,
            color: pressureColor(for: pressure))

        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                temperatureReadout.frame(maxWidth: .infinity, alignment: .leading)
                pressureReadout.frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                temperatureReadout
                pressureReadout
            }
        }
    }

    private var thresholdControl: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Stepper(
                value: Binding(
                    get: { controller.threshold },
                    set: { controller.setThreshold($0) }),
                in: 70...100, step: 1
            ) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text(String(localized: "触发温度"))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    Text(verbatim: displayedTemperature(controller.threshold))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                }
            }
            .accessibilityLabel(Text(String(localized: "高温触发温度")))
            .accessibilityValue(Text(verbatim: displayedTemperature(controller.threshold)))

            let recovery = displayedTemperature(controller.threshold - 5)
            Text(String(localized: "降至 \(recovery) 或更低时恢复。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var workloadControls: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(String(localized: "高温降载"))
                        .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(String(localized: "将所选应用调为后台优先级，不暂停应用，也不设硬性功耗上限。"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(String(localized: "降载期间该应用新开的子进程会继承后台优先级，清晏恢复时不一定能一并恢复，退出并重新打开该应用即可完全恢复。"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                Toggle(
                    isOn: Binding(
                        get: { controller.workloadEnabled },
                        set: { controller.setWorkloadEnabled($0) })
                ) { EmptyView() }
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(DesignTokens.Colors.accentFill)
                .accessibilityLabel(Text(String(localized: "高温降载")))
                .accessibilityValue(Text(controller.workloadEnabled
                    ? String(localized: "已开启") : String(localized: "已关闭")))
                .accessibilityHint(Text(String(localized: "仅调整所选应用的后台优先级。")))
            }

            statusRow(workloadStatus)
            applicationPicker
        }
    }

    private var displayControls: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(String(localized: "高温调暗"))
                        .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(String(localized: "触发时将内置屏调到 45% 或更低；手动和自动亮度调整优先。"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                Toggle(
                    isOn: Binding(
                        get: { controller.displayEnabled },
                        set: { controller.setDisplayEnabled($0) })
                ) { EmptyView() }
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(DesignTokens.Colors.accentFill)
                .accessibilityLabel(Text(String(localized: "高温调暗")))
                .accessibilityValue(Text(controller.displayEnabled
                    ? String(localized: "已开启") : String(localized: "已关闭")))
                .accessibilityHint(Text(String(localized: "仅调整内置屏亮度；手动或自动调节仍由 macOS 管理。")))
                .disabled(!controller.displayAvailable)
            }

            statusRow(displayStatus)
        }
    }

    private var applicationPicker: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Button(action: toggleApplicationList) {
                HStack(spacing: DesignTokens.Spacing.x2) {
                    Text(String(localized: "选择当前用户启动的运行中应用"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: DesignTokens.Spacing.x1)
                    Text(String(localized: "已选应用：\(controller.selected.count)"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize()
                    Image(systemName: showsApplications ? "chevron.up" : "chevron.down")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous))
            }
            .buttonStyle(QuietButtonStyle())
            .accessibilityLabel(Text(String(localized: "选择当前用户启动的运行中应用")))
            .accessibilityValue(Text(String(localized: "已选 \(controller.selected.count) 个；\(applicationListState)")))
            .accessibilityHint(Text(String(localized: "显示或隐藏运行中的应用列表。")))

            if showsApplications {
                if controller.applications.isEmpty {
                    Text(String(localized: "没有可选的运行中应用。启动应用后刷新列表。"))
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, DesignTokens.Spacing.x2)
                } else {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        ForEach(controller.applications) { application in
                            applicationRow(application)
                        }
                    }
                    .padding(.leading, DesignTokens.Spacing.x1)
                }

                Button {
                    controller.refreshOptions()
                } label: {
                    Label(String(localized: "刷新应用列表"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(QuietButtonStyle())
                .accessibilityHint(Text(String(localized: "重新读取当前运行中的应用。")))
            }
        }
    }

    private func applicationRow(_ application: ThermalAssistController.Application) -> some View {
        let isSelected = controller.isSelected(application)
        return Button {
            controller.setSelected(application, !isSelected)
        } label: {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(
                        isSelected ? DesignTokens.Colors.accentFill : DesignTokens.Colors.textTertiary)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(verbatim: application.name)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityLabel(Text(verbatim: application.name))
        .accessibilityValue(Text(isSelected ? String(localized: "已选择") : String(localized: "未选择")))
        .accessibilityHint(Text(String(localized: "选择或取消选择此应用。")))
    }

    private var workloadStatus: ThermalAssistStatus {
        if controller.activeWorkloads > 0 {
            return ThermalAssistStatus(
                text: String(localized: "已生效：\(controller.activeWorkloads) 个应用已调为后台优先级"),
                symbol: "checkmark.circle.fill", color: DesignTokens.Colors.accentText)
        }
        guard controller.workloadEnabled else {
            return ThermalAssistStatus(
                text: String(localized: "已关闭"), symbol: "minus.circle",
                color: DesignTokens.Colors.textTertiary)
        }
        if controller.selected.isEmpty {
            let text = controller.applications.isEmpty
                ? String(localized: "已开启 · 没有可选的运行中应用")
                : String(localized: "已开启 · 选择应用后等待高温触发")
            return ThermalAssistStatus(
                text: text, symbol: "clock", color: DesignTokens.Colors.textSecondary)
        }
        return ThermalAssistStatus(
            text: controller.hot
                ? String(localized: "已开启 · 当前没有降载应用")
                : String(localized: "已开启 · 等待达到触发温度"),
            symbol: "clock", color: DesignTokens.Colors.textSecondary)
    }

    private var displayStatus: ThermalAssistStatus {
        if controller.displayDimmed {
            return ThermalAssistStatus(
                text: String(localized: "已生效：内置屏已调暗至 45%"),
                symbol: "checkmark.circle.fill", color: DesignTokens.Colors.accentText)
        }
        guard controller.displayAvailable else {
            return ThermalAssistStatus(
                text: String(localized: "无法调节内置屏亮度；此项已停用"),
                symbol: "nosign", color: DesignTokens.Colors.textTertiary)
        }
        guard controller.displayEnabled else {
            return ThermalAssistStatus(
                text: String(localized: "已关闭"), symbol: "minus.circle",
                color: DesignTokens.Colors.textTertiary)
        }
        return ThermalAssistStatus(
            text: controller.hot
                ? String(localized: "已开启 · 当前未调暗")
                : String(localized: "已开启 · 等待达到触发温度"),
            symbol: "clock", color: DesignTokens.Colors.textSecondary)
    }

    private var applicationListState: String {
        showsApplications ? String(localized: "已展开") : String(localized: "已收起")
    }

    private var fixedTemperature: Double? {
        guard let value = snapshot?.temperature?.celsius, value.isFinite else { return nil }
        return value
    }

    private var knownPressure: ThermalPressure? {
        guard let pressure = snapshot?.pressure, pressure != .unknown else { return nil }
        return pressure
    }

    private func displayedTemperature(_ celsius: Int) -> String {
        DisplayFormat.temperature(Double(celsius), unit: unit, fractionDigits: 0)
    }

    private func pressureColor(for pressure: ThermalPressure?) -> Color {
        switch pressure {
        case .fair: DesignTokens.Colors.statusAttention
        case .serious: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        case .nominal: DesignTokens.Colors.textSecondary
        case .unknown, nil: DesignTokens.Colors.textTertiary
        }
    }

    private func statusRow(_ status: ThermalAssistStatus) -> some View {
        Label {
            Text(status.text)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: status.symbol)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(status.color)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func issueRow(_ issue: String) -> some View {
        Label {
            Text(String(localized: "部分设置未能应用：\(issue)"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.statusCritical)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(DesignTokens.Colors.statusCritical)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(String(localized: "高温辅助设置错误")))
        .accessibilityValue(Text(verbatim: issue))
    }

    private func toggleApplicationList() {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            showsApplications.toggle()
        }
    }
}

private struct ThermalAssistStatus {
    let text: String
    let symbol: String
    let color: Color
}
