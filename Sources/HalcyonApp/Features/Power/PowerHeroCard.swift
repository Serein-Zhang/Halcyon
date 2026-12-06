import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct PowerHeroCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let lowPowerMode: Bool

    init(snapshotUpdates: SampledValue<HardwareSnapshot?>, lowPowerMode: Bool) {
        self.snapshotUpdates = snapshotUpdates
        self.lowPowerMode = lowPowerMode
    }

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            key: lowPowerMode,
            project: PowerHeroPresentation.init
        ) { presentation in
            if let battery = presentation.battery {
                batteryCard(
                    battery,
                    statusSentence: presentation.statusSentence ?? "",
                    pauseHint: presentation.pauseHint,
                    flow: presentation.flow,
                    lowPowerMode: lowPowerMode)
            } else {
                desktopCard(presentation, lowPowerMode: lowPowerMode)
            }
        }
    }

    private func batteryCard(
        _ battery: BatteryPresentation,
        statusSentence: String,
        pauseHint: String?,
        flow: PowerFlowPresentation,
        lowPowerMode: Bool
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
                        batteryBadges(battery, lowPowerMode: lowPowerMode)
                    }
                    VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                        batteryBadges(battery, lowPowerMode: lowPowerMode)
                    }
                }
            }
        } content: {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x6) {
                    batteryBlock(
                        battery,
                        statusSentence: statusSentence,
                        pauseHint: pauseHint)
                        // Ideal width pinned to the minimum: the layout choice depends on the
                        // flow alone, so a long status sentence wraps instead of stacking the card.
                        .frame(minWidth: 220, idealWidth: 220, maxWidth: .infinity, alignment: .leading)
                    Rectangle()
                        .fill(DesignTokens.Colors.hairline)
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                        .accessibilityHidden(true)
                    // Fixed at its ideal width: the flexible battery block would otherwise take
                    // a share of the row and squeeze the flow's fixed-size nodes past the card.
                    PowerFlowStrip(
                        flow: flow,
                        arrangement: .horizontal,
                        batterySymbol: batterySymbol(for: battery))
                        .frame(minWidth: 380)
                        .fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                    batteryBlock(
                        battery,
                        statusSentence: statusSentence,
                        pauseHint: pauseHint)
                        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                    HairlineDivider()
                    PowerFlowStrip(
                        flow: flow,
                        arrangement: .horizontal,
                        batterySymbol: batterySymbol(for: battery))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                    batteryBlock(
                        battery,
                        statusSentence: statusSentence,
                        pauseHint: pauseHint)
                        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                    HairlineDivider()
                    PowerFlowStrip(
                        flow: flow,
                        arrangement: .vertical,
                        batterySymbol: batterySymbol(for: battery))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func batteryBlock(
        _ battery: BatteryPresentation,
        statusSentence: String,
        pauseHint: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            DesignReadout(
                label: String(localized: "电量"),
                value: PowerFormat.number(battery.percent, digits: 0),
                numericValue: battery.percent,
                unit: "%",
                size: DesignTokens.TypeSize.primaryReadout,
                color: battery.severity.readoutColor)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(statusSentence)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let pauseHint {
                    Text(pauseHint)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let fraction = battery.fraction {
                LoadIntensityBar(
                    fraction: fraction,
                    tint: battery.severity == .normal || battery.severity == .unknown
                        ? DesignTokens.Colors.power : battery.severity.readoutColor,
                    height: 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func batteryBadges(_ battery: BatteryPresentation, lowPowerMode: Bool) -> some View {
        if let warning = battery.severity.warningTitle {
            StatusCapsule(title: warning, color: battery.severity.readoutColor)
        }
        if battery.chargeStatus != .unknown {
            StatusCapsule(
                title: battery.chargeStatus.badgeTitle,
                color: battery.chargeStatus.color)
                .accessibilityLabel(battery.chargeStatus.badgeTitle)
        }
        if lowPowerMode {
            StatusCapsule(
                title: String(localized: "低电量模式"),
                color: DesignTokens.Colors.textSecondary)
                .accessibilityLabel(String(localized: "低电量模式"))
        }
    }

    private func batterySymbol(for battery: BatteryPresentation) -> String {
        if battery.chargeStatus == .charging { return "battery.100percent.bolt" }
        guard let percent = battery.percent else { return "battery.0percent" }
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

    private func desktopCard(
        _ presentation: PowerHeroPresentation,
        lowPowerMode: Bool
    ) -> some View {
        let isBatteryAbsent = presentation.sourceNote == .noBattery
        let isBatteryUnreadable = presentation.sourceNote == .batteryUnreadable
            || presentation.sourceNote == .batteryNotSampled
        return DesignCard(hoverable: false) {
            CardHeaderRow(
                isBatteryAbsent ? String(localized: "电源") : String(localized: "电池"),
                symbol: isBatteryAbsent ? "powerplug" : "battery.0percent",
                tint: isBatteryUnreadable
                    ? DesignTokens.Colors.textTertiary : DesignTokens.Colors.power
            ) {
                if lowPowerMode {
                    StatusCapsule(
                        title: String(localized: "低电量模式"),
                        color: DesignTokens.Colors.textSecondary)
                        .accessibilityLabel(String(localized: "低电量模式"))
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x6) {
                        systemPowerReadout(presentation.flow.systemWatts)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if case let .watts(inputWatts) = presentation.flow.adapter {
                            adapterPowerReadout(inputWatts)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                        systemPowerReadout(presentation.flow.systemWatts)
                        if case let .watts(inputWatts) = presentation.flow.adapter {
                            adapterPowerReadout(inputWatts)
                        }
                    }
                }
                if let sourceNote = presentation.sourceNote {
                    Text(sourceNote.text)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
            .help(String(localized: "整机当前总功耗"))
    }

    private func adapterPowerReadout(_ watts: Double) -> some View {
        DesignReadout(
            label: String(localized: "输入功率"),
            value: PowerFormat.number(watts),
            numericValue: watts,
            unit: "W",
            size: DesignTokens.TypeSize.cardReadout)
            .help(String(localized: "外接电源的实时输入功率"))
    }
}
