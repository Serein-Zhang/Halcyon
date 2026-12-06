import HalcyonUI
import SwiftUI

struct PowerFlowStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let flow: PowerFlowPresentation

    enum Arrangement: Equatable {
        case horizontal
        case vertical
    }

    let arrangement: Arrangement
    let batterySymbol: BatterySymbolChoice

    init(
        flow: PowerFlowPresentation,
        arrangement: Arrangement = .horizontal,
        batterySymbol: BatterySymbolChoice
    ) {
        self.flow = flow
        self.arrangement = arrangement
        self.batterySymbol = batterySymbol
    }

    var body: some View {
        Group {
            switch arrangement {
            case .horizontal:
                horizontalFlow
            case .vertical:
                verticalFlow
            }
        }
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("能量流向"))
    }

    private var horizontalFlow: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            if let adapterNode {
                adapterNode.inColumn.fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: minimumNodeWidth, maxWidth: .infinity)
                adapterConnector
                    .frame(minWidth: Self.connectorMinimumWidth, maxWidth: .infinity)
            }

            systemNode.inColumn.fixedSize(horizontal: true, vertical: false)
                .frame(minWidth: minimumNodeWidth, maxWidth: .infinity)

            if let batteryNode {
                batteryConnector
                    .frame(minWidth: Self.connectorMinimumWidth, maxWidth: .infinity)
                batteryNode.inColumn.fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: minimumNodeWidth, maxWidth: .infinity)
            }
        }
        .frame(minWidth: horizontalMinimumWidth)
    }

    private var verticalFlow: some View {
        VStack(spacing: DesignTokens.Spacing.x2) {
            if let adapterNode {
                adapterNode.inRow
                HairlineDivider()
            }

            systemNode.inRow

            if let batteryNode {
                HairlineDivider()
                batteryNode.inRow
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var adapterNode: PowerFlowNode? {
        let label = String(localized: "电源适配器")
        let help = String(localized: "外接电源的实时输入功率")

        switch flow.adapter {
        case .watts(let watts):
            let value = PowerFormat.number(watts, digits: 1)
            return PowerFlowNode(
                label: label,
                symbol: "powerplug",
                value: value,
                numericValue: value == nil ? nil : watts,
                unit: "W",
                isPhrase: false,
                valueColor: DesignTokens.Colors.textPrimary,
                status: String(localized: "输入功率"),
                statusColor: DesignTokens.Colors.textSecondary,
                symbolColor: isActiveAdapterInput(watts)
                    ? DesignTokens.Colors.power
                    : DesignTokens.Colors.textTertiary,
                help: help)
        case .notConnected:
            return PowerFlowNode(
                label: label,
                symbol: "powerplug",
                value: String(localized: "未接电源"),
                numericValue: nil,
                unit: nil,
                isPhrase: true,
                valueColor: DesignTokens.Colors.textTertiary,
                status: "",
                statusColor: DesignTokens.Colors.textTertiary,
                symbolColor: DesignTokens.Colors.textTertiary,
                help: help)
        case .unknown:
            return PowerFlowNode(
                label: label,
                symbol: "powerplug",
                value: nil,
                numericValue: nil,
                unit: nil,
                isPhrase: false,
                valueColor: DesignTokens.Colors.textTertiary,
                status: String(localized: "读数不可用"),
                statusColor: DesignTokens.Colors.textTertiary,
                symbolColor: DesignTokens.Colors.textTertiary,
                help: help)
        case .notApplicable:
            return nil
        }
    }

    private var systemNode: PowerFlowNode {
        let value = PowerFormat.number(flow.systemWatts, digits: 1)
        let hasReading = value != nil
        return PowerFlowNode(
            label: String(localized: "整机"),
            symbol: "laptopcomputer",
            value: value,
            numericValue: hasReading ? flow.systemWatts : nil,
            unit: "W",
            isPhrase: false,
            valueColor: DesignTokens.Colors.textPrimary,
            status: hasReading ? String(localized: "整机功耗") : String(localized: "读数不可用"),
            statusColor: hasReading
                ? DesignTokens.Colors.textSecondary
                : DesignTokens.Colors.textTertiary,
            symbolColor: hasReading
                ? DesignTokens.Colors.power
                : DesignTokens.Colors.textTertiary,
            help: String(localized: "整机当前总功耗"),
            includesStatusInSpokenValue: false)
    }

    private var batteryNode: PowerFlowNode? {
        let help = String(localized: "电池充放电功率（电压 × 电流）")

        switch flow.battery {
        case .charging(let watts):
            let value = PowerFormat.number(watts, digits: 1)
            return PowerFlowNode(
                label: String(localized: "电池"),
                symbol: batterySymbol.name,
                batterySymbolChoice: batterySymbol,
                value: value,
                numericValue: value == nil ? nil : watts,
                unit: "W",
                isPhrase: false,
                valueColor: DesignTokens.Colors.textPrimary,
                status: String(localized: "正在充电"),
                statusColor: DesignTokens.Colors.statusNormal,
                symbolColor: DesignTokens.Colors.power,
                help: help)
        case .discharging(let watts):
            let value = PowerFormat.number(watts, digits: 1)
            return PowerFlowNode(
                label: String(localized: "电池"),
                symbol: batterySymbol.name,
                batterySymbolChoice: batterySymbol,
                value: value,
                numericValue: value == nil ? nil : watts,
                unit: "W",
                isPhrase: false,
                valueColor: DesignTokens.Colors.textPrimary,
                status: String(localized: "正在放电"),
                statusColor: DesignTokens.Colors.textSecondary,
                symbolColor: DesignTokens.Colors.power,
                help: help)
        case .idle:
            return PowerFlowNode(
                label: String(localized: "电池"),
                symbol: batterySymbol.name,
                batterySymbolChoice: batterySymbol,
                value: String(localized: "未充放电"),
                numericValue: nil,
                unit: nil,
                isPhrase: true,
                valueColor: DesignTokens.Colors.textSecondary,
                status: "",
                statusColor: DesignTokens.Colors.textSecondary,
                symbolColor: DesignTokens.Colors.textTertiary,
                help: help)
        case .unknown:
            return PowerFlowNode(
                label: String(localized: "电池"),
                symbol: batterySymbol.name,
                batterySymbolChoice: batterySymbol,
                value: nil,
                numericValue: nil,
                unit: nil,
                isPhrase: false,
                valueColor: DesignTokens.Colors.textTertiary,
                status: String(localized: "读数不可用"),
                statusColor: DesignTokens.Colors.textTertiary,
                symbolColor: DesignTokens.Colors.textTertiary,
                help: help)
        case .absent:
            return nil
        }
    }

    private var adapterConnector: some View {
        switch flow.adapter {
        case .watts(let watts) where isActiveAdapterInput(watts):
            PowerFlowConnector(tint: DesignTokens.Colors.power, direction: .right)
        case .watts, .notConnected, .unknown, .notApplicable:
            PowerFlowConnector(tint: nil, direction: nil)
        }
    }

    private var batteryConnector: some View {
        switch flow.battery {
        case .charging:
            PowerFlowConnector(tint: DesignTokens.Colors.statusNormal, direction: .right)
        case .discharging:
            PowerFlowConnector(tint: DesignTokens.Colors.power, direction: .left)
        case .idle, .unknown, .absent:
            PowerFlowConnector(tint: nil, direction: nil)
        }
    }

    private var horizontalMinimumWidth: CGFloat {
        let nodeCount = CGFloat(1 + (adapterNode == nil ? 0 : 1) + (batteryNode == nil ? 0 : 1))
        let connectorCount = nodeCount - 1
        let itemCount = nodeCount + connectorCount
        return nodeCount * minimumNodeWidth
            + connectorCount * Self.connectorMinimumWidth
            + max(0, itemCount - 1) * DesignTokens.Spacing.x2
    }

    /// Below this the arrow reads as a glyph rather than a flow; the hero then stacks instead.
    private static let connectorMinimumWidth: CGFloat = 48

    private var minimumNodeWidth: CGFloat {
        DesignTokens.TypeSize.cardReadout * 4
    }

    private func isActiveAdapterInput(_ watts: Double) -> Bool {
        watts.isFinite && watts >= 0.1
    }
}

private struct PowerFlowNode: View {
    enum Layout: Equatable {
        case column
        case row
    }

    let label: String
    let symbol: String
    let batterySymbolChoice: BatterySymbolChoice?
    let value: String?
    let numericValue: Double?
    let unit: String?
    let isPhrase: Bool
    let valueColor: Color
    let status: String
    let statusColor: Color
    let symbolColor: Color
    let help: String?
    let includesStatusInSpokenValue: Bool
    let layout: Layout

    init(
        label: String,
        symbol: String,
        batterySymbolChoice: BatterySymbolChoice? = nil,
        value: String?,
        numericValue: Double?,
        unit: String?,
        isPhrase: Bool,
        valueColor: Color,
        status: String,
        statusColor: Color,
        symbolColor: Color,
        help: String?,
        includesStatusInSpokenValue: Bool = true,
        layout: Layout = .column
    ) {
        self.label = label
        self.symbol = symbol
        self.batterySymbolChoice = batterySymbolChoice
        self.value = value
        self.numericValue = numericValue
        self.unit = unit
        self.isPhrase = isPhrase
        self.valueColor = valueColor
        self.status = status
        self.statusColor = statusColor
        self.symbolColor = symbolColor
        self.help = help
        self.includesStatusInSpokenValue = includesStatusInSpokenValue
        self.layout = layout
    }

    var body: some View {
        Group {
            if layout == .column {
                columnContent
            } else {
                rowContent
            }
        }
        .frame(maxWidth: .infinity)
        .modifier(PowerFlowHelp(help: help))
        .accessibilityHint(Text(""))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: spokenValue))
    }

    var inColumn: PowerFlowNode { withLayout(.column) }
    var inRow: PowerFlowNode { withLayout(.row) }

    private var columnContent: some View {
        VStack(spacing: DesignTokens.Spacing.x1) {
            symbolView
                .frame(height: PowerFlowStripMetrics.iconRowHeight)
            Text(verbatim: label)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: PowerFlowStripMetrics.labelRowHeight)
            readout
            statusView
        }
        .frame(maxWidth: .infinity)
    }

    private var rowContent: some View {
        HStack(spacing: DesignTokens.Spacing.x3) {
            HStack(spacing: DesignTokens.Spacing.x2) {
                symbolView
                Text(verbatim: label)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: DesignTokens.Spacing.x2)

            VStack(alignment: .trailing, spacing: DesignTokens.Spacing.x1) {
                readout
                statusView
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x2)
    }

    @ViewBuilder
    private var symbolView: some View {
        if let batterySymbolChoice {
            BatterySymbolIcon(
                choice: batterySymbolChoice,
                size: DesignTokens.TypeSize.body,
                batteryTint: symbolColor)
        } else {
            Image(systemName: symbol)
                .font(.system(size: DesignTokens.TypeSize.body, weight: .medium))
                .foregroundStyle(symbolColor)
                .accessibilityHidden(true)
        }
    }

    private var readout: some View {
        Group {
            if isPhrase, let value {
                Text(verbatim: value)
                    .font(.system(size: DesignTokens.TypeSize.body, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(
                        maxWidth: .infinity,
                        alignment: layout == .row ? .trailing : .center)
                    .frame(
                        height: PowerFlowStripMetrics.readoutRowHeight,
                        alignment: .center)
            } else {
                DesignReadout(
                    value: value,
                    numericValue: numericValue,
                    unit: unit,
                    size: DesignTokens.TypeSize.cardReadout,
                    // No scaling: a scaling readout measures through a GeometryReader whose ideal
                    // width collapses under fixedSize, so the value overflowed its node. At its
                    // natural width the hero's ViewThatFits stacks the flow when it does not fit.
                    fit: DesignReadout.Fit(alignment: layout == .row ? .trailing : .center))
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(
                        maxWidth: .infinity,
                        alignment: layout == .row ? .trailing : .center)
                    .frame(
                        height: PowerFlowStripMetrics.readoutRowHeight,
                        alignment: .bottom)
            }
        }
    }

    private var statusView: some View {
        Text(verbatim: status)
            .font(DesignTokens.TypeSize.metadataFont)
            .foregroundStyle(statusColor)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: true, vertical: false)
            .frame(
                maxWidth: .infinity,
                alignment: layout == .row ? .trailing : .center)
            .frame(height: PowerFlowStripMetrics.statusRowHeight)
    }

    private var spokenValue: String {
        guard let value else { return DesignReadout.unknownSpokenValue }
        let spokenReadout = unit.map { value + " " + $0 } ?? value
        guard includesStatusInSpokenValue, !status.isEmpty else { return spokenReadout }
        return String(localized: "\(spokenReadout)，\(status)")
    }

    private func withLayout(_ layout: Layout) -> PowerFlowNode {
        PowerFlowNode(
            label: label,
            symbol: symbol,
            batterySymbolChoice: batterySymbolChoice,
            value: value,
            numericValue: numericValue,
            unit: unit,
            isPhrase: isPhrase,
            valueColor: valueColor,
            status: status,
            statusColor: statusColor,
            symbolColor: symbolColor,
            help: help,
            includesStatusInSpokenValue: includesStatusInSpokenValue,
            layout: layout)
    }
}

private struct PowerFlowHelp: ViewModifier {
    let help: String?

    func body(content: Content) -> some View {
        if let help {
            content.help(help)
        } else {
            content
        }
    }
}

private struct PowerFlowConnector: View {
    enum Direction: Equatable {
        case left
        case right
    }

    let tint: Color?
    let direction: Direction?

    var body: some View {
        Group {
            if let tint, let direction {
                HStack(spacing: 0) {
                    if direction == .left {
                        arrow("chevron.left", tint: tint)
                    }
                    Rectangle()
                        .fill(tint)
                        .frame(height: 1.5)
                    if direction == .right {
                        arrow("chevron.right", tint: tint)
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                GeometryReader { geometry in
                    Path { path in
                        let y = geometry.size.height / 2
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geometry.size.width, y: y))
                    }
                    .stroke(
                        DesignTokens.Colors.hairline,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 3]))
                }
                .frame(height: 9)
            }
        }
        .frame(minWidth: 24, maxWidth: .infinity, minHeight: 9)
        .alignmentGuide(.top) { dimensions in
            dimensions[VerticalAlignment.center] - PowerFlowStripMetrics.readoutCenterFromTop
        }
        .accessibilityHidden(true)
    }

    private func arrow(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: DesignTokens.TypeSize.disclosure, weight: .semibold))
            .foregroundStyle(tint)
            .fixedSize()
    }
}

private enum PowerFlowStripMetrics {
    static let iconRowHeight = DesignTokens.TypeSize.cardReadout * 0.75
    static let labelRowHeight = DesignTokens.TypeSize.metadata + 2
    static let readoutRowHeight = DesignTokens.TypeSize.cardReadout + DesignTokens.Spacing.x2
    static let statusRowHeight = DesignTokens.TypeSize.metadata + DesignTokens.Spacing.x1
    static let readoutCenterFromTop =
        iconRowHeight
        + DesignTokens.Spacing.x1
        + labelRowHeight
        + DesignTokens.Spacing.x1
        + readoutRowHeight / 2
}
