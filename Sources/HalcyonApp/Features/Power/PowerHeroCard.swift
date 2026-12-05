import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct PowerHeroCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>

    init(snapshotUpdates: SampledValue<HardwareSnapshot?>) {
        self.snapshotUpdates = snapshotUpdates
    }

    var body: some View {
        SampledProjection(source: snapshotUpdates, project: PowerHeroPresentation.init) { presentation in
            if let battery = presentation.battery {
                batteryCard(
                    battery,
                    statusSentence: presentation.statusSentence ?? "",
                    flow: presentation.flow)
            } else {
                desktopCard(presentation.flow)
            }
        }
    }

    private func batteryCard(
        _ battery: BatteryPresentation,
        statusSentence: String,
        flow: PowerFlowPresentation
    ) -> some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(
                String(localized: "电池"),
                symbol: batterySymbol(for: battery),
                tint: battery.percent == nil
                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.power
            ) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        batteryBadges(battery)
                    }
                    VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                        batteryBadges(battery)
                    }
                }
            }
        } content: {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x6) {
                    batteryBlock(battery, statusSentence: statusSentence)
                        .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
                    Rectangle()
                        .fill(DesignTokens.Colors.hairline)
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                        .accessibilityHidden(true)
                    PowerFlowStrip(flow: flow)
                        .frame(minWidth: 380, maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                    batteryBlock(battery, statusSentence: statusSentence)
                    HairlineDivider()
                    PowerFlowStrip(flow: flow)
                }
            }
        }
    }

    private func batteryBlock(
        _ battery: BatteryPresentation,
        statusSentence: String
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            DesignReadout(
                label: String(localized: "电量"),
                value: PowerFormat.number(battery.percent, digits: 0),
                numericValue: battery.percent,
                unit: "%",
                size: DesignTokens.TypeSize.primaryReadout,
                color: battery.severity.readoutColor)
            Text(statusSentence)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(
                    battery.chargeStatus == .unknown
                        ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            LoadIntensityBar(
                fraction: battery.fraction,
                tint: battery.severity == .normal || battery.severity == .unknown
                    ? DesignTokens.Colors.power : battery.severity.readoutColor,
                height: 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func batteryBadges(_ battery: BatteryPresentation) -> some View {
        if let warning = battery.severity.warningTitle {
            StatusCapsule(title: warning, color: battery.severity.readoutColor)
        }
        if battery.chargeStatus != .unknown {
            StatusCapsule(
                title: battery.chargeStatus.title,
                color: battery.chargeStatus.color)
                .accessibilityHidden(true)
        }
    }

    private func batterySymbol(for battery: BatteryPresentation) -> String {
        if battery.chargeStatus == .charging { return "battery.100percent.bolt" }
        guard let percent = battery.percent else { return "battery.100percent" }
        switch percent {
        case 87.5...:
            return "battery.100percent"
        case 62.5..<87.5:
            return "battery.75percent"
        case 37.5..<62.5:
            return "battery.50percent"
        case 12.5..<37.5:
            return "battery.25percent"
        default:
            return "battery.0percent"
        }
    }

    private func desktopCard(_ flow: PowerFlowPresentation) -> some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(
                String(localized: "电源"),
                symbol: "powerplug",
                tint: DesignTokens.Colors.power)
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x6) {
                        systemPowerReadout(flow.systemWatts)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if case let .watts(inputWatts) = flow.adapter {
                            adapterPowerReadout(inputWatts)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                        systemPowerReadout(flow.systemWatts)
                        if case let .watts(inputWatts) = flow.adapter {
                            adapterPowerReadout(inputWatts)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(String(localized: "未读取到内置电池（此 Mac 可能没有电池，或暂时无法读取），这里只显示整机功耗。"))
                    if flow.systemWatts == nil {
                        Text(String(localized: "整机功耗暂不可读。"))
                    }
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func systemPowerReadout(_ watts: Double?) -> some View {
        DesignReadout(
            label: String(localized: "整机功耗"),
            value: PowerFormat.number(watts),
            numericValue: watts,
            unit: "W",
            size: DesignTokens.TypeSize.primaryReadout)
            .help(String(localized: "SMC PSTR · 整机功耗"))
    }

    private func adapterPowerReadout(_ watts: Double) -> some View {
        DesignReadout(
            label: String(localized: "电源输入"),
            value: PowerFormat.number(watts),
            numericValue: watts,
            unit: "W",
            size: DesignTokens.TypeSize.cardReadout)
            .help(String(localized: "SMC PDTR · 外接电源输入功率"))
    }
}
