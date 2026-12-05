import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct FanAutoTuneActions {
    var startCalibration: () -> Void
    var stopCalibration: () -> Void
    var save: (String) -> Bool
    var close: () -> Void
    var quit: () -> Void
}

/// Value-driven content so each state can be rendered without constructing the controller.
struct FanAutoTuneContent: View {
    @Binding private var preference: FanAutoTunePreference
    let hardware: FanAutoTuneHardware?
    let outcome: FanAutoTuneOutcome?
    let comparison: FanAutoTuneComparison?
    let usedArchive: Bool
    let calibration: FanCalibrationStatus
    let calibrationRefusal: String?
    let curves: [FanCurve]
    let unit: TemperatureUnit
    let actions: FanAutoTuneActions

    @State private var name: String
    @State private var saveFailed = false

    init(
        preference: Binding<FanAutoTunePreference>,
        hardware: FanAutoTuneHardware?,
        outcome: FanAutoTuneOutcome?,
        comparison: FanAutoTuneComparison?,
        usedArchive: Bool,
        calibration: FanCalibrationStatus,
        calibrationRefusal: String?,
        curves: [FanCurve],
        unit: TemperatureUnit,
        actions: FanAutoTuneActions
    ) {
        self._preference = preference
        self.hardware = hardware
        self.outcome = outcome
        self.comparison = comparison
        self.usedArchive = usedArchive
        self.calibration = calibration
        self.calibrationRefusal = calibrationRefusal
        self.curves = curves
        self.unit = unit
        self.actions = actions
        self._name = State(initialValue: FanCurveEditing.newName(in: curves))
    }

    private var normalizedName: String {
        FixedRPMPresetEditing.normalizedName(name)
    }

    private var nameProblem: String? {
        guard !normalizedName.isEmpty else { return String(localized: "请输入曲线名称。") }
        guard !FanCurveEditing.hasName(normalizedName, in: curves) else {
            return String(localized: "已有同名曲线。")
        }
        return nil
    }

    private var hasProposal: Bool {
        guard let outcome else { return false }
        if case .proposal(_) = outcome { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            HairlineDivider()
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    hardwareCard
                    preferenceCard
                    outcomeContent
                    FanAutoTuneCalibrationPanel(
                        status: calibration,
                        refusal: calibrationRefusal,
                        unit: unit,
                        start: actions.startCalibration,
                        stop: actions.stopCalibration)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HairlineDivider()
            saveFooter
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
        }
        .frame(minWidth: 660, idealWidth: 780, maxWidth: 920, minHeight: 520, idealHeight: 760)
        .font(DesignTokens.TypeSize.bodyFont)
        .foregroundStyle(DesignTokens.Colors.textPrimary)
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accentFill)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "自动调优"))
                .font(DesignTokens.TypeSize.pageTitleFont)
                .fixedSize(horizontal: false, vertical: true)
            Text(String(localized: "只生成建议；确认保存后才会出现在曲线列表，不会自动应用。"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hardwareCard: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "本机信息"), symbol: "laptopcomputer")
        } content: {
            if let hardware {
                VStack(alignment: .leading, spacing: 10) {
                    Text(hardware.model)
                        .font(DesignTokens.TypeSize.bodyFont.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(String(localized: "共检测到 \(hardware.fans.count + hardware.fansWithoutRange.count) 个风扇"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(hardware.fans, id: \.id) { fan in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(String(localized: "风扇 \(fan.id + 1)"))
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                            Spacer(minLength: 8)
                            Text(String(localized: "\(DisplayFormat.rpm(fan.range.lowerBound))–\(DisplayFormat.rpm(fan.range.upperBound)) RPM"))
                                .monospacedDigit()
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    ForEach(hardware.fansWithoutRange, id: \.self) { id in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(String(localized: "风扇 \(id + 1)"))
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                            Spacer(minLength: 8)
                            Text(String(localized: "转速范围不可读取"))
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                                .multilineTextAlignment(.trailing)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    BusyIndicator(size: 14)
                        .accessibilityHidden(true)
                    Text(String(localized: "正在读取本机风扇信息…"))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var preferenceCard: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "调优偏好"), symbol: "slider.horizontal.3")
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                SegmentedControl(
                    String(localized: "调优偏好"),
                    options: FanAutoTunePreference.allCases.map {
                        SegmentedControl<FanAutoTunePreference>.Option($0.title, value: $0)
                    },
                    selection: $preference)
                Text(preference.detail)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var outcomeContent: some View {
        switch outcome {
        case nil:
            DesignCard(hoverable: false) {
                CardHeaderRow(String(localized: "正在分析历史"), symbol: "waveform.path.ecg")
            } content: {
                HStack(alignment: .top, spacing: 10) {
                    BusyIndicator(size: 14)
                        .accessibilityHidden(true)
                    Text(String(localized: "正在读取温度、功耗和风扇历史，以生成适合本机的曲线建议。"))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .some(.insufficient(let reasons, let evidence)):
            insufficientCard(reasons: reasons, evidence: evidence)
        case .some(.proposal(let proposal)):
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                DesignCard(hoverable: false) {
                    CardHeaderRow(String(localized: "曲线对比"), symbol: "chart.xyaxis.line")
                } content: {
                    FanAutoTuneComparisonChart(
                        proposal: proposal.points,
                        keyPoints: proposal.keyPoints,
                        comparison: comparison,
                        unit: unit)
                }
                evidenceCard(proposal)
                keyPointsCard(proposal.keyPoints)
            }
        }
    }

    private func insufficientCard(
        reasons: [FanAutoTuneInsufficiency], evidence: FanAutoTuneEvidence?
    ) -> some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "暂时无法生成建议"), symbol: "info.circle")
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if let evidence {
                    detailRow(
                        String(localized: "已有数据"),
                        String(localized: "\(duration(evidence.span)) · \(evidence.sampleCount) 个有效温度样本"))
                } else {
                    Text(String(localized: "尚无可用历史数据。"))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(reasons.enumerated()), id: \.offset) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                            .accessibilityHidden(true)
                        Text(reasonText(item.element))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HairlineDivider()
                Label(
                    String(localized: "保持清晏运行以积累更多数据；也可在设置中开启长期历史，或在下方进行一次校准。"),
                    systemImage: "lightbulb")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func reasonText(_ reason: FanAutoTuneInsufficiency) -> String {
        switch reason {
        case .noFans:
            return String(localized: "未检测到可调速风扇。")
        case .fanRangeUnknown(let ids):
            let fans = ids.map { String(localized: "风扇 \($0 + 1)") }.joined(separator: "、")
            return String(localized: "无法读取 \(fans) 的转速范围，暂不能为其生成曲线。")
        case .noTemperatureReadings:
            return String(localized: "没有可读取的温度样本。")
        case .historyTooShort(let have, let need):
            return String(localized: "温度历史为 \(duration(have))，至少需要 \(duration(need))。")
        case .tooFewSamples(let have, let need):
            return String(localized: "有效温度样本为 \(have) 个，至少需要 \(need) 个。")
        }
    }

    private func evidenceCard(_ proposal: FanAutoTuneProposal) -> some View {
        let evidence = proposal.evidence
        return DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "建议依据"), symbol: "checkmark.seal")
        } content: {
            VStack(alignment: .leading, spacing: 9) {
                detailRow(String(localized: "观测时长"), duration(evidence.span))
                detailRow(
                    String(localized: "有效温度样本"),
                    String(localized: "\(evidence.sampleCount) 个"))
                detailRow(
                    String(localized: "长期历史"),
                    usedArchive
                        ? String(localized: "已纳入长期历史")
                        : String(localized: "未使用长期历史"))
                detailRow(String(localized: "待机温度"), temperature(evidence.idleCelsius))
                detailRow(String(localized: "常见温度"), temperature(evidence.typicalCelsius))
                detailRow(String(localized: "负载温度"), temperature(evidence.loadCelsius))
                detailRow(String(localized: "最高温度"), temperature(evidence.peakCelsius))
                detailRow(String(localized: "负载功耗"), DisplayFormat.watts(evidence.loadWatts))
                detailRow(
                    String(localized: "负载时实测风扇转速（区间占比）"),
                    percentage(evidence.fanPercentAtLoad))
                if let calibration = proposal.calibration {
                    if let coolingSpan = calibration.recommendationCoolingSpan {
                        detailRow(
                            String(localized: "已纳入的校准温差"),
                            calibrationDifference(coolingSpan))
                    } else {
                        detailRow(
                            String(localized: "校准结果"),
                            calibrationRecommendationStatus(for: calibration))
                    }
                }
            }
        }
    }

    private func calibrationRecommendationStatus(for result: FanCalibrationResult) -> String {
        guard let coolingSpan = result.coolingSpan, coolingSpan.isFinite else {
            return String(localized: "无法比较高速档与低速档的均温差，未纳入曲线建议；继续使用历史建议。")
        }
        return String(localized: "未测得高速档比低速档更凉，未纳入曲线建议；继续使用历史建议。")
    }
    private func keyPointsCard(_ keyPoints: [FanAutoTuneKeyPoint]) -> some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "曲线关键点"), symbol: "point.topleft.down.to.point.bottomright.curvepath")
        } content: {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(keyPoints.enumerated()), id: \.offset) { item in
                    detailRow(
                        keyPointTitle(item.element.role),
                        String(localized: "\(temperature(item.element.celsius)) · \(percentage(item.element.percent))"))
                }
            }
        }
    }

    private func keyPointTitle(_ role: FanAutoTuneKeyPointRole) -> String {
        switch role {
        case .start: String(localized: "起转")
        case .load: String(localized: "负载")
        case .hot: String(localized: "高温")
        case .full: String(localized: "满速")
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(value)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func temperature(_ celsius: Double?) -> String {
        DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
    }

    private func percentage(_ value: Double?) -> String {
        guard let value, value.isFinite else { return DisplayFormat.unavailable }
        return "\(DisplayFormat.number(value, fractionDigits: 0))%"
    }

    /// Whole minutes below 90 minutes, then hours to one decimal.
    private func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, seconds) / 60
        guard minutes >= 90 else { return String(localized: "\(Int(minutes.rounded())) 分钟") }
        let hours = minutes / 60
        if hours == hours.rounded() { return String(localized: "\(Int(hours)) 小时") }
        return String(localized: "\(DisplayFormat.number(hours, fractionDigits: 1)) 小时")
    }

    private func calibrationDifference(_ celsius: Double) -> String {
        let difference = unit == .celsius ? celsius : celsius * 9 / 5
        let amount = "\(DisplayFormat.number(abs(difference), fractionDigits: 1)) \(unit.symbol)"
        return String(
            localized: "低速档与高速档的均温相差约 \(amount)；高速档测得更凉。")
    }

    private var saveFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                AccessibleDraftTextField(
                    placeholder: String(localized: "曲线名称"),
                    text: $name,
                    accessibilityLabel: String(localized: "曲线名称"),
                    accessibilityHint: String(localized: "保存后只加入曲线列表，不会自动应用。"),
                    takesInitialFocus: false)
                    .frame(minWidth: 160, maxWidth: .infinity)
                HStack(spacing: 8) {
                    Button(String(localized: "保存为曲线")) {
                        saveFailed = !actions.save(normalizedName)
                        if !saveFailed { actions.close() }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!hasProposal || nameProblem != nil)
                    Button(String(localized: "关闭"), action: actions.close)
                        .buttonStyle(SoftButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    if calibration.isRunning {
                        Button(String(localized: "退出清晏"), action: actions.quit)
                            .buttonStyle(SoftButtonStyle())
                    }
                }
            }
            if let nameProblem {
                Text(nameProblem)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !hasProposal {
                Text(String(localized: "生成建议后即可保存。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if saveFailed {
                Text(String(localized: "曲线保存失败，请稍后重试。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct FanAutoTuneSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @StateObject private var controller: FanAutoTuneController
    @State private var quitting = false
    private let onQuit: () -> Void

    init(
        makeController: @autoclosure @escaping () -> FanAutoTuneController, onQuit: @escaping () -> Void
    ) {
        self._controller = StateObject(wrappedValue: makeController())
        self.onQuit = onQuit
    }

    var body: some View {
        FanAutoTuneContent(
            preference: $controller.preference,
            hardware: controller.hardware,
            outcome: controller.outcome,
            comparison: controller.comparison,
            usedArchive: controller.usedArchive,
            calibration: controller.calibration,
            calibrationRefusal: controller.startRefusal ?? controller.calibrationRefusal,
            curves: controller.curves,
            unit: unit,
            actions: FanAutoTuneActions(
                startCalibration: { controller.startCalibration() },
                stopCalibration: { controller.stopCalibration() },
                save: { controller.save(named: $0) },
                close: { dismiss() },
                quit: {
                    quitting = true
                    onQuit()
                }))
            .frame(maxHeight: 900)
            .task { await controller.reload() }
            .onDisappear {
                // Quit uses the app's normal shutdown hand-back rather than restoring the old mode.
                if !quitting { controller.stopCalibration() }
            }
            .interactiveDismissDisabled(controller.calibration.isRunning)
    }
}
