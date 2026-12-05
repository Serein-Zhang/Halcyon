import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct FanAutoTuneCalibrationPanel: View {
    let status: FanCalibrationStatus
    let refusal: String?
    let unit: TemperatureUnit
    let start: () -> Void
    let stop: () -> Void

    private var plan: FanCalibrationPlan { .standard }
    private var plannedDuration: TimeInterval { Double(plan.fractions.count) * plan.stepDuration }

    init(
        status: FanCalibrationStatus, refusal: String?, unit: TemperatureUnit,
        start: @escaping () -> Void, stop: @escaping () -> Void
    ) {
        self.status = status
        self.refusal = refusal
        self.unit = unit
        self.start = start
        self.stop = stop
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "本机风扇校准"), symbol: "fanblades.fill") {
                statusCapsule
            }
        } content: {
            stateContent
        }
    }

    @ViewBuilder
    private var stateContent: some View {
        switch status {
        case .idle:
            idleContent
        case .running(let progress):
            runningContent(progress)
        case .finished(let result):
            finishedContent(result)
        case .stopped(let reason):
            stoppedContent(reason)
        }
    }

    @ViewBuilder
    private var statusCapsule: some View {
        switch status {
        case .idle:
            StatusCapsule(title: String(localized: "待开始"), color: DesignTokens.Colors.textTertiary)
        case .running:
            StatusCapsule(title: String(localized: "正在校准"), color: DesignTokens.Colors.accentText)
        case .finished:
            StatusCapsule(title: String(localized: "已完成"), color: DesignTokens.Colors.statusNormal)
        case .stopped(let reason):
            StatusCapsule(title: String(localized: "已停止"), color: stopColor(for: reason))
        }
    }

    private var idleContent: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            detailRow(
                String(
                    localized:
                        "依次测试 \(plan.fractions.count) 档风扇转速，单步约 \(durationText(plan.stepDuration))，预计约 \(durationText(plannedDuration))。"
                ),
                symbol: "speedometer")
            detailRow(
                String(localized: "满速时风扇可能会比较响；请保持平时的使用负载。"),
                symbol: "speaker.wave.2")
            detailRow(
                String(
                    localized:
                        "温度达到 \(temperatureText(plan.maxCelsius)) 或运行超过 \(durationText(plan.timeLimit)) 时会自动停止。"
                ),
                symbol: "thermometer.high", tint: DesignTokens.Colors.statusAttention)
            detailRow(
                String(localized: "结束后会交回原来的风扇模式；测量结果只用于建议，不会自动保存或应用。"),
                symbol: "arrow.uturn.backward")

            if let refusal {
                refusalRow(refusal)
            }

            Button(action: start) {
                Label(String(localized: "开始校准"), systemImage: "play.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(refusal != nil)
            .accessibilityHint(refusal ?? String(localized: "开始本机风扇校准"))
        }
    }

    private func runningContent(_ progress: FanCalibrationProgress) -> some View {
        let overall = min(max(progress.overall, 0), 1)
        let overallPercent = Int((overall * 100).rounded())
        let fanSpeed = DisplayFormat.percent(progress.fraction)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                HStack {
                    Text(String(localized: "整体进度"))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer()
                    Text("\(overallPercent)%")
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                CalibrationProgressBar(progress: overall)
                    .accessibilityElement()
                    .accessibilityLabel(String(localized: "整体校准进度"))
                    .accessibilityValue("\(overallPercent)%")
                Text(
                    String(
                        localized:
                            "第 \(progress.stepIndex + 1) / 共 \(progress.stepCount) 步 · 风扇转速区间 \(fanSpeed)"
                    )
                )
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            }

            HStack(spacing: DesignTokens.Spacing.x2) {
                Circle()
                    .fill(DesignTokens.Colors.accentText)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(
                    progress.isSettling
                        ? String(localized: "风扇已确认，稳定中")
                        : String(localized: "等待风扇确认")
                )
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            }

            HairlineDivider()
            VStack(spacing: DesignTokens.Spacing.x2) {
                metricRow(
                    String(localized: "当前温度"),
                    value: DisplayFormat.temperature(
                        progress.celsius, unit: unit, fractionDigits: 0))
                metricRow(
                    String(localized: "温度上限"),
                    value: temperatureText(progress.maxCelsius))
                metricRow(
                    String(localized: "已用时间"),
                    value: durationText(progress.elapsed))
                metricRow(
                    String(localized: "时间上限"),
                    value: durationText(progress.timeLimit))
            }

            Button(action: stop) {
                Label(String(localized: "停止"), systemImage: "stop.fill")
            }
            .buttonStyle(PrimaryButtonStyle(tint: DesignTokens.Colors.statusCritical))
        }
    }

    private func finishedContent(_ result: FanCalibrationResult) -> some View {
        let recommendationUsed = result.recommendationCoolingSpan != nil
        let recommendationStatus: String
        if recommendationUsed {
            recommendationStatus = String(localized: "本次校准已用于曲线建议，不会自动保存或应用。")
        } else if let coolingSpan = result.coolingSpan, coolingSpan.isFinite {
            recommendationStatus = String(
                localized: "未测得高速档比低速档更凉，未纳入曲线建议；继续使用历史建议。")
        } else {
            recommendationStatus = String(
                localized: "无法比较高速档与低速档的均温差，未纳入曲线建议；继续使用历史建议。")
        }

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            Text(coolingSummary(for: result))
                .font(DesignTokens.TypeSize.cardReadoutFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(String(localized: "各档测量值"))
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)

            VStack(spacing: DesignTokens.Spacing.x2) {
                ForEach(result.measurements.indices, id: \.self) { index in
                    measurementRow(result.measurements[index])
                    if index < result.measurements.count - 1 {
                        HairlineDivider()
                    }
                }
            }

            detailRow(
                String(localized: "已交回校准前的风扇模式。"),
                symbol: "arrow.uturn.backward")
            detailRow(
                recommendationStatus,
                symbol: recommendationUsed ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                tint: recommendationUsed
                    ? DesignTokens.Colors.statusNormal
                    : DesignTokens.Colors.statusAttention)
        }
    }
    private func stoppedContent(_ reason: FanCalibrationStop) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            Text(stopDescription(reason))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            detailRow(
                String(localized: "风扇已交回校准前的模式。"),
                symbol: "arrow.uturn.backward")

            if let refusal {
                refusalRow(refusal)
            }

            Button(action: start) {
                Label(String(localized: "重新校准"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(refusal != nil)
            .accessibilityHint(refusal ?? String(localized: "重新开始本机风扇校准"))
        }
    }

    private func detailRow(
        _ text: String, symbol: String, tint: Color = DesignTokens.Colors.textSecondary
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(text)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refusalRow(_ reason: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.statusAttention)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(reason)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func metricRow(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Spacer(minLength: DesignTokens.Spacing.x2)
            Text(value)
                .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func measurementRow(_ measurement: FanCalibrationMeasurement) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Circle()
                .fill(DesignTokens.Colors.accentText)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text(String(localized: "风扇转速区间 \(DisplayFormat.percent(measurement.fraction))"))
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Spacer(minLength: DesignTokens.Spacing.x2)
            Text(DisplayFormat.temperature(measurement.celsius, unit: unit, fractionDigits: 1))
                .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(String(localized: "\(measurement.readingCount) 次读数"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stopDescription(_ reason: FanCalibrationStop) -> String {
        switch reason {
        case .cancelled:
            String(localized: "校准已取消。")
        case .overTemperature(let celsius):
            String(
                localized:
                    "温度达到 \(temperatureText(celsius))，超过 \(temperatureText(plan.maxCelsius)) 的安全上限，已自动停止。"
            )
        case .timeLimit:
            String(localized: "校准超过 \(durationText(plan.timeLimit)) 的时间上限，已自动停止。")
        case .sensorLost:
            String(localized: "温度传感器读数丢失或不足，无法继续校准。")
        case .controlLost:
            String(localized: "风扇速度未能及时确认，或校准控制已中断，已停止校准。")
        case .startTooHot(let celsius):
            String(
                localized:
                    "起始温度 \(temperatureText(celsius)) 已达到或超过 \(temperatureText(plan.startCeiling)) 的安全界限，未开始校准。"
            )
        }
    }

    private func coolingSummary(for result: FanCalibrationResult) -> String {
        guard let coolingSpan = result.coolingSpan, coolingSpan.isFinite else {
            return String(localized: "无法比较低速档与高速档的均温差。")
        }
        let displayedChange = unit.value(fromCelsius: coolingSpan) - unit.value(fromCelsius: 0)
        let amount =
            "\(DisplayFormat.number(abs(displayedChange), fractionDigits: 1)) \(unit.symbol)"
        if displayedChange > 0 {
            return String(
                localized: "低速档与高速档的均温相差约 \(amount)；高速档测得更凉。")
        }
        if displayedChange < 0 {
            return String(
                localized: "低速档与高速档的均温相差约 \(amount)；高速档测得更热。")
        }
        return String(localized: "低速档与高速档的均温基本持平。")
    }

    private func stopColor(for reason: FanCalibrationStop) -> Color {
        switch reason {
        case .overTemperature, .startTooHot:
            DesignTokens.Colors.statusCritical
        case .cancelled, .timeLimit, .sensorLost, .controlLost:
            DesignTokens.Colors.statusAttention
        }
    }

    private func temperatureText(_ celsius: Double) -> String {
        DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
    }

    private func durationText(_ duration: TimeInterval) -> String {
        let seconds = max(0, Int(duration.rounded(.up)))
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remainder = seconds % 60

        if hours > 0 && minutes > 0 {
            return String(localized: "\(hours) 小时 \(minutes) 分钟")
        }
        if hours > 0 {
            return String(localized: "\(hours) 小时")
        }
        if minutes > 0 && remainder > 0 {
            return String(localized: "\(minutes) 分钟 \(remainder) 秒")
        }
        if minutes > 0 {
            return String(localized: "\(minutes) 分钟")
        }
        return String(localized: "\(remainder) 秒")
    }
}

private struct CalibrationProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(DesignTokens.Colors.hoverFill)
                Capsule(style: .continuous)
                    .fill(DesignTokens.Colors.accentFill)
                    .frame(width: geometry.size.width * min(max(progress, 0), 1))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
