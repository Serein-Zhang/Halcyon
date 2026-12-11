import HalcyonCore
import HalcyonUI
import SwiftUI

struct ExtensionOutputView: View {
    let output: ExtensionOutput
    let actionsDisabled: Bool
    let onAction: (ExtensionOutputAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            if let summary = output.summary {
                Text(verbatim: summary)
                    .font(DesignTokens.TypeSize.cardReadoutFont)
                    .monospacedDigit()
                    .foregroundStyle(ExtensionPresentation.valueColor(for: output.status))
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(groupedItems) { group in
                sectionView(group)
            }

            if output.skippedItemCount > 0 {
                HStack(spacing: DesignTokens.Spacing.x1) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: DesignTokens.TypeSize.metadata))
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .accessibilityHidden(true)
                    Text(verbatim: ExtensionPresentation.skippedText(output.skippedItemCount))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
            }
        }
    }

    private var groupedItems: [ExtensionOutputSection] {
        let items = output.items
        var sections: [ExtensionOutputSection] = []
        var index = 0

        while index < items.count {
            let startIndex = index
            switch items[index] {
            case .value:
                var values: [ExtensionOutputItem] = []
                while index < items.count {
                    guard case .value = items[index] else { break }
                    values.append(items[index])
                    index += 1
                }
                sections.append(.values(id: startIndex, items: values))
            case .actionItem:
                var actions: [ExtensionOutputAction] = []
                while index < items.count {
                    guard case let .actionItem(action) = items[index] else { break }
                    actions.append(action)
                    index += 1
                }
                sections.append(.actions(id: startIndex, actions: actions))
            default:
                sections.append(.item(id: startIndex, item: items[index]))
                index += 1
            }
        }

        return sections
    }

    @ViewBuilder
    private func sectionView(_ section: ExtensionOutputSection) -> some View {
        switch section {
        case .values(_, let items):
            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(minimum: 168), spacing: DesignTokens.Spacing.x4,
                        alignment: .topLeading)
                ],
                alignment: .leading,
                spacing: DesignTokens.Spacing.x3
            ) {
                ForEach(items.indices, id: \.self) { index in
                    if case let .value(label, value, unit, status) = items[index] {
                        valueView(label: label, value: value, unit: unit, status: status)
                    }
                }
            }
        case .actions(_, let actions):
            SweepFlowLayout(
                spacing: DesignTokens.Spacing.x3,
                lineSpacing: DesignTokens.Spacing.x3
            ) {
                ForEach(actions.indices, id: \.self) { index in
                    actionButton(actions[index])
                }
            }
        case .item(_, let item):
            itemView(item)
        }
    }

    @ViewBuilder
    private func itemView(_ item: ExtensionOutputItem) -> some View {
        switch item {
        case let .value(label, value, unit, status):
            valueView(label: label, value: value, unit: unit, status: status)
        case let .meter(label, value, detail, status):
            meterView(label: label, value: value, detail: detail, status: status)
        case let .text(text, secondary):
            Text(verbatim: text)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(
                    secondary == true
                        ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        case let .list(rows):
            listView(rows)
        case let .actionItem(action):
            actionButton(action)
        }
    }

    private func valueView(
        label: String,
        value: ExtensionOutputValue,
        unit: String?,
        status: ExtensionOutputStatus?
    ) -> some View {
        let displayedValue = ExtensionPresentation.valueText(value)
        let valueColor = displayedValue == nil
            ? DesignTokens.Colors.textTertiary
            : ExtensionPresentation.valueColor(for: status)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(verbatim: label)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
                Text(verbatim: displayedValue ?? "—")
                    .font(DesignTokens.TypeSize.cardReadoutFont)
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .accessibilityLabel(
                        Text(verbatim: DesignReadout.spokenValue(displayedValue)))

                if displayedValue != nil, let unit {
                    Text(verbatim: unit)
                        .font(.system(
                            size: DesignReadout.unitSize(for: DesignTokens.TypeSize.cardReadout),
                            weight: .regular))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    private func meterView(
        label: String,
        value: ExtensionOutputValue,
        detail: String?,
        status: ExtensionOutputStatus?
    ) -> some View {
        let fraction = ExtensionPresentation.meterFraction(value)
        let percentage = ExtensionPresentation.percentText(fraction)
        let percentageColor = percentage == nil
            ? DesignTokens.Colors.textTertiary
            : ExtensionPresentation.valueColor(for: status)

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: label)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: DesignTokens.Spacing.x1)

                Text(verbatim: percentage ?? "—")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .monospacedDigit()
                    .foregroundStyle(percentageColor)
                    .accessibilityLabel(Text(verbatim: DesignReadout.spokenValue(percentage)))
            }

            meterTrack(fraction: fraction, status: status)

            if let detail {
                Text(verbatim: detail)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func meterTrack(fraction: Double?, status: ExtensionOutputStatus?) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.Colors.hoverFill)

                if let fraction {
                    Capsule()
                        .fill(meterFillColor(for: status))
                        .frame(width: geometry.size.width * fraction)
                }
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }

    private func meterFillColor(for status: ExtensionOutputStatus?) -> Color {
        if status == .warn { return DesignTokens.Colors.statusAttention }
        if status == .bad { return DesignTokens.Colors.statusCritical }
        return DesignTokens.Colors.textSecondary
    }

    private func listView(_ rows: [ExtensionOutputRow]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                if index > 0 {
                    Rectangle()
                        .fill(DesignTokens.Colors.hairline)
                        .frame(height: 1)
                        .accessibilityHidden(true)
                }
                listRow(rows[index])
                    .padding(.vertical, DesignTokens.Spacing.x2)
            }
        }
    }

    private func listRow(_ row: ExtensionOutputRow) -> some View {
        let displayedValue = ExtensionPresentation.valueText(row.value)
        let valueColor = displayedValue == nil
            ? DesignTokens.Colors.textTertiary
            : ExtensionPresentation.valueColor(for: row.status)

        return HStack(alignment: .firstTextBaseline) {
            Text(verbatim: row.label)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DesignTokens.Spacing.x1)

            HStack(spacing: DesignTokens.Spacing.x1) {
                if let dotColor = ExtensionPresentation.dotColor(for: row.status) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }

                Text(verbatim: displayedValue ?? "—")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .accessibilityLabel(Text(verbatim: DesignReadout.spokenValue(displayedValue)))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func actionButton(_ action: ExtensionOutputAction) -> some View {
        if action.destructive == true {
            Button(role: .destructive) {
                onAction(action)
            } label: {
                Text(verbatim: action.title)
            }
            .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusCritical))
            .controlSize(.small)
            .disabled(actionsDisabled)
        } else {
            Button {
                onAction(action)
            } label: {
                Text(verbatim: action.title)
            }
            .buttonStyle(SoftButtonStyle())
            .controlSize(.small)
            .disabled(actionsDisabled)
        }
    }
}

private enum ExtensionOutputSection: Identifiable {
    case values(id: Int, items: [ExtensionOutputItem])
    case actions(id: Int, actions: [ExtensionOutputAction])
    case item(id: Int, item: ExtensionOutputItem)

    var id: Int {
        switch self {
        case .values(let id, _), .actions(let id, _), .item(let id, _): id
        }
    }
}
