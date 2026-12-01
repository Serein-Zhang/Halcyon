import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - Fans

struct FanColumn: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    var body: some View {
        let snapshot = snapshotUpdates.value
        switch snapshot?.fans {
        case .available(let fans) where !fans.isEmpty:
            EqualColumns(counts: [2, 1], minWidth: 260) {
                ForEach(fans) { fan in
                    FanOverview(fan: fan)
                }
            }
        case .available, .unavailable:
            unavailable(
                "exclamationmark.triangle", String(localized: "风扇读数不可用"),
                String(localized: "风扇接口存在，但没有读到可信的风扇数量。"))
        case .fanless:
            unavailable(
                "wind", String(localized: "此机型没有风扇"),
                String(localized: "无风扇机型依靠被动散热；清晏只显示温度与功耗。"))
        case .unsupported:
            unavailable(
                "questionmark.circle", String(localized: "不支持风扇监测"),
                String(localized: "没有找到此机型受支持的风扇接口。"))
        case .notSampled, nil:
            unavailable(
                "hourglass", String(localized: "正在读取风扇"),
                String(localized: "首次采样完成后显示。"))
        }
    }

    private func unavailable(_ symbol: String, _ title: String, _ message: String) -> some View {
        DesignCard(hoverable: false) {
            EmptyStateView(symbol: symbol, title: title, message: message)
        }
    }
}

/// Marks for the modes, shared by the mode cards, list headers and the status card.
enum ModeSymbol {
    static let automatic = "a.circle"
    static let preset = "bookmark"
    static let custom = "slider.horizontal.3"
    static let curve = "chart.xyaxis.line"
}

extension FanMode {
    var customTargets: [Int: Int]? {
        guard case .custom(let targets) = self else { return nil }
        return targets
    }

    var symbol: String {
        switch self {
        case .automatic: ModeSymbol.automatic
        case .boost(let level): level.symbol
        case .preset: ModeSymbol.preset
        case .custom: ModeSymbol.custom
        case .curve: ModeSymbol.curve
        }
    }
}

private extension BoostLevel {
    /// The needle sits where the level puts the fans in their range.
    var symbol: String {
        switch self {
        case .balanced: "gauge.with.dots.needle.50percent"
        case .strong: "gauge.with.dots.needle.67percent"
        case .full: "gauge.with.dots.needle.100percent"
        }
    }
}

/// Actual RPM is the primary signal; the controller's target is never presented as a reading.
private struct FanOverview: View {
    @EnvironmentObject private var state: PanelState
    let fan: FanReading

    var body: some View {
        let rpm = fan.rpm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let target = fan.targetRPM.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let range: ClosedRange<Double>? = {
            guard let lower = fan.minimumRPM, let upper = fan.maximumRPM,
                lower.isFinite, upper.isFinite, lower >= 0, upper > lower
            else { return nil }
            return lower...upper
        }()
        let actualFraction = rpm.flatMap { value -> Double? in
            guard let range else { return nil }
            return min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
        }
        let targetFraction = target.flatMap { value -> Double? in
            guard let range else { return nil }
            return min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
        }
        let tint = DesignTokens.Colors.fan(fan.id)
        let targetTint = state.status.isHalcyonControlling && target != nil
            ? DesignTokens.Colors.accent : DesignTokens.Colors.textSecondary
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "风扇 \(fan.id + 1)")) {
                FanRotor(rpm: rpm, tint: tint)
                    .frame(width: 24, height: 24)
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    DesignReadout(
                        label: String(localized: "实际转速"),
                        value: rpm.map { DisplayFormat.rpmValue($0) }, numericValue: rpm,
                        unit: "RPM", size: DesignTokens.TypeSize.primaryReadout)
                    Spacer(minLength: 0)
                    if rpm == 0 {
                        Text("已停转")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text("控制器目标")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                    Spacer(minLength: 0)
                    DesignReadout(
                        value: target.map { DisplayFormat.rpmValue($0) }, numericValue: target,
                        unit: "RPM", size: 18)
                }
                .help("风扇控制器当前追随的目标转速（SMC F\(fan.id)Tg）")
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        Text("实际转速范围")
                        Spacer(minLength: 0)
                        if targetFraction != nil {
                            HStack(spacing: DesignTokens.Spacing.x1) {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(targetTint)
                                    .frame(width: 2, height: 10)
                                Text("目标刻线")
                            }
                        }
                    }
                    LoadIntensityBar(fraction: actualFraction, tint: tint)
                        .overlay {
                            if let targetFraction {
                                GeometryReader { geometry in
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(targetTint)
                                        .frame(width: 2, height: 12)
                                        .position(
                                            x: 1 + (geometry.size.width - 2) * targetFraction,
                                            y: geometry.size.height / 2)
                                }
                                .accessibilityHidden(true)
                            }
                        }
                        .help("刻度为风扇报告的最低至最高转速，标记表示控制器当前的目标转速。")
                    if let range {
                        HStack {
                            Text("最低 \(DisplayFormat.rpm(range.lowerBound))")
                            Spacer(minLength: DesignTokens.Spacing.x2)
                            Text("最高 \(DisplayFormat.rpm(range.upperBound))")
                        }
                    } else {
                        Text("范围不可用")
                    }
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .monospacedDigit()
                .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Integrates speed only when RPM changes; drawing never mutates view state.
private struct FanRotor: View {
    let rpm: Double?
    let tint: Color
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var anchorDate = Date()
    @State private var anchorTurns = 0.0
    @State private var turnsPerSecond = 0.0

    private var requestedSpeed: Double {
        guard surfaceIsActive, !reduceMotion, let rpm, rpm.isFinite, rpm > 0 else { return 0 }
        // 6000 RPM is the animation calibration, not an inferred hardware range.
        return min(rpm / 6000, 1)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: turnsPerSecond == 0)) { context in
            let turns = anchorTurns + max(0, context.date.timeIntervalSince(anchorDate)) * turnsPerSecond
            Image(systemName: "fanblades")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(tint)
                .rotationEffect(.degrees(turns.truncatingRemainder(dividingBy: 1) * 360))
        }
        .onAppear { setSpeed(requestedSpeed) }
        .onChange(of: requestedSpeed) { setSpeed($0) }
        .onDisappear { setSpeed(0) }
        .accessibilityHidden(true)
    }

    private func setSpeed(_ speed: Double) {
        let now = Date()
        anchorTurns = (anchorTurns + max(0, now.timeIntervalSince(anchorDate)) * turnsPerSecond)
            .truncatingRemainder(dividingBy: 1)
        anchorDate = now
        turnsPerSecond = speed
    }
}

