import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct PowerElectricalCard: View {
    let snapshotUpdates: SampledValue<HardwareSnapshot?>

    init(snapshotUpdates: SampledValue<HardwareSnapshot?>) {
        self.snapshotUpdates = snapshotUpdates
    }

    var body: some View {
        SampledProjection(
            source: snapshotUpdates,
            project: { snapshot in PowerElectricalCardProjection(snapshot) }
        ) { projection in
            DesignCard(hoverable: false) {
                CardHeaderRow(
                    String(localized: "电气参数"), symbol: "bolt",
                    tint: DesignTokens.Colors.power)
            } content: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    electricalContent(projection)
                    Text(String(localized: "整机功耗与输入功率来自系统功耗传感器；电池功率 = 电池电压 × 电流。适配器数值是它声明的额定规格，不是实时读数。"))
                        .monitoringFootnote()
                }
                .frame(
                    maxWidth: .infinity, maxHeight: .infinity,
                    alignment: .topLeading)
            }
        }
    }

    @ViewBuilder
    private func electricalContent(_ projection: PowerElectricalCardProjection) -> some View {
        let hasAdapterColumn = projection.hasBattery || projection.electrical.hasAdapterDetails
        let hasBatteryColumn = projection.hasBattery || projection.electrical.hasBatteryDetails

        if hasAdapterColumn && hasBatteryColumn {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x6) {
                    adapterGroup(projection)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    batteryGroup(projection)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    adapterGroup(projection)
                    HairlineDivider()
                    batteryGroup(projection)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else if hasAdapterColumn {
            adapterGroup(projection)
        } else if hasBatteryColumn {
            batteryGroup(projection)
        }
    }

    private func adapterGroup(_ projection: PowerElectricalCardProjection) -> some View {
        let title = String(localized: "电源适配器")
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            groupHeading(title: title, metadata: String(localized: "额定规格"))
            if projection.externalConnected == false {
                Text(String(localized: "未连接"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            } else {
                readingRow(
                    label: String(localized: "额定功率"),
                    value: projection.electrical.adapterRatedWatts,
                    digits: 0, unit: "W")
                readingRow(
                    label: String(localized: "电压"),
                    value: projection.electrical.adapterVoltage,
                    digits: 1, unit: "V")
                readingRow(
                    label: String(localized: "电流"),
                    value: projection.electrical.adapterCurrent,
                    digits: 2, unit: "A")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: title))
    }

    private func batteryGroup(_ projection: PowerElectricalCardProjection) -> some View {
        let title = String(localized: "电池")
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            groupHeading(title: title, metadata: String(localized: "实时"))
            readingRow(
                label: String(localized: "电压"),
                value: projection.electrical.batteryVoltage,
                digits: 2, unit: "V")
            readingRow(
                label: String(localized: "电流"),
                value: projection.electrical.batteryAmperage,
                digits: 2, unit: "A", signed: true, batteryCurrent: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: title))
    }

    private func groupHeading(title: String, metadata: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
            Text(title)
                .font(DesignTokens.TypeSize.cardTitleFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text(metadata)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func readingRow(
        label: String, value: Double?, digits: Int, unit: String,
        signed: Bool = false, batteryCurrent: Bool = false
    ) -> some View {
        let formattedValue = PowerFormat.number(value, digits: digits, signed: signed)
        let spokenValue = batteryCurrent
            ? Self.spokenBatteryCurrent(value, digits: digits)
                ?? Self.spokenReading(formattedValue, unit: unit)
            : Self.spokenReading(formattedValue, unit: unit)
        return FactRow(label: label, value: formattedValue, unit: unit)
            .accessibilityLabel(Text(verbatim: label))
            .accessibilityValue(Text(verbatim: spokenValue))
    }

    private static func spokenBatteryCurrent(_ value: Double?, digits: Int) -> String? {
        guard let value, value != 0,
              let magnitude = PowerFormat.number(abs(value), digits: digits)
        else { return nil }
        if value > 0 { return String(localized: "充电 \(magnitude) 安") }
        return String(localized: "放电 \(magnitude) 安")
    }

    private static func spokenReading(_ value: String?, unit: String) -> String {
        guard let value else { return DesignReadout.unknownSpokenValue }
        return "\(value) \(unit)"
    }
}

private struct PowerElectricalCardProjection: Equatable {
    let electrical: PowerElectricalPresentation
    let hasBattery: Bool
    let externalConnected: Bool?

    init(_ snapshot: HardwareSnapshot?) {
        electrical = PowerElectricalPresentation(snapshot?.power)
        hasBattery = snapshot?.power.battery != nil
        externalConnected = snapshot?.power.battery?.externalConnected
    }
}
