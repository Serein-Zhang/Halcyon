import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct PanelReadoutStrip: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let unit: TemperatureUnit
    @Environment(\.colorScheme) private var colorScheme

    static func fastestRPM(_ snapshot: HardwareSnapshot?) -> Double? {
        snapshot?.fanList.compactMap {
            $0.rpm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        }.max()
    }

    static func fanDescription(_ snapshot: HardwareSnapshot?) -> String {
        switch snapshot?.fans {
        case .available(let fans) where !fans.isEmpty:
            let readings = fans.map { fan in
                let rpm = fan.rpm.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                let reading = rpm.map { DisplayFormat.rpm($0) } ?? String(localized: "暂无读数")
                return String(localized: "风扇 \(fan.id + 1)") + " " + reading
            }.joined(separator: "\n")
            guard fans.count > 1 else { return readings }
            return String(localized: "显示当前可读风扇中的最高转速；各风扇读数：\(readings)")
        case .fanless: return String(localized: "此机型没有风扇")
        case .unsupported: return String(localized: "不支持风扇监测")
        case .available, .unavailable, .notSampled, nil: return String(localized: "暂无读数")
        }
    }

    var body: some View {
        let snapshot = snapshotUpdates.value
        let temperatureTitle = PrimaryTemperatureDisplay.title(snapshot)
        let celsius = PrimaryTemperatureDisplay.celsius(snapshot)
        let cpu = snapshot?.cpuUsage.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
        let rpm = Self.fastestRPM(snapshot)
        let fanDetails = Self.fanDescription(snapshot)
        return HStack(alignment: .center, spacing: 0) {
            PanelReading(
                label: String(localized: "温度"), title: String(localized: "主温度"),
                value: celsius.map {
                    DisplayFormat.temperatureValue($0, unit: unit, fractionDigits: 0)
                },
                unit: unit.symbol,
                color: celsius.flatMap { TemperatureRamp.color(at: $0, scheme: colorScheme) }
                    ?? DesignTokens.Colors.textTertiary,
                page: .sensors
            )
            .help(String(localized: "温度来源：\(temperatureTitle)"))
            HairlineDivider(.vertical).frame(height: 36)
            PanelReading(
                label: String(localized: "CPU 占用"), title: "CPU",
                value: cpu.map { DisplayFormat.percentValue($0) }, unit: "%",
                color: DesignTokens.Colors.textPrimary, page: .performance)
            HairlineDivider(.vertical).frame(height: 36)
            PanelReading(
                label: String(localized: "风扇实际转速"), title: String(localized: "风扇转速"),
                value: rpm.map { DisplayFormat.rpmValue($0) }, unit: "RPM",
                color: DesignTokens.Colors.textPrimary, page: .fanControl,
                spokenValue: fanDetails
            )
            .help(fanDetails)
        }
    }

}

/// A single button column, not a nested card. The full reading is retained for VoiceOver.
struct PanelReading: View {
    let label: String
    let title: String
    let value: String?
    let unit: String
    let color: Color
    let page: SidebarPage
    var spokenValue: String? = nil
    @Environment(\.appActions) private var actions

    var body: some View {
        Button {
            actions.showMainWindow(page)
        } label: {
            DesignReadout(
                label: title, value: value, unit: unit, size: 22, color: color, fit: .compact)
                .padding(.horizontal, DesignTokens.Spacing.x1)
                .padding(.vertical, DesignTokens.Spacing.x2)
                .frame(minWidth: 0, maxWidth: .infinity)
        }
        .buttonStyle(PanelRowButtonStyle(horizontalBleed: 0))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(
            Text(
                verbatim: spokenValue ?? value.map { "\($0) \(unit)" }
                    ?? String(localized: "暂无读数"))
        )
        .accessibilityHint("打开「\(page.title)」")
    }
}
