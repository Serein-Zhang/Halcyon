import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct MenuBarExtensionRows: View {
    let records: [ExtensionRecord]
    let onOpen: () -> Void

    var body: some View {
        PanelScrollingList(rowCount: records.count) {
            VStack(spacing: 0) {
                ForEach(records) { record in
                    MenuBarExtensionRow(
                        record: record,
                        showsDivider: record.id != records.first?.id,
                        onOpen: onOpen)
                }
            }
        }
    }
}

struct MenuBarExtensionsSection: View {
    @EnvironmentObject private var extensionsModel: ExtensionsModel
    @Environment(\.appActions) private var actions

    var body: some View {
        let records = extensionsModel.panelExtensions
        if !records.isEmpty {
            VStack(spacing: 0) {
                PanelSectionDivider()
                MenuBarExtensionRows(records: records) {
                    actions.showMainWindow(.extensions)
                }
            }
        }
    }
}

private struct MenuBarExtensionRow: View {
    let record: ExtensionRecord
    let showsDivider: Bool
    let onOpen: () -> Void

    var body: some View {
        let name = ExtensionPresentation.displayName(of: record.candidate)
        let reading = displayReading
        let row = Button(action: onOpen) {
            HStack(alignment: .center, spacing: 8) {
                Image(
                    systemName: ExtensionPresentation.symbol(
                        named: record.candidate.definition?.manifest.symbol))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .frame(width: 14)
                    .accessibilityHidden(true)
                Text(verbatim: name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(Text(verbatim: name))
                Spacer(minLength: 0)
                Text(verbatim: reading.text ?? DisplayFormat.unavailable)
                    .foregroundStyle(reading.color)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 140, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .help(Text(verbatim: reading.text ?? ""))
                if reading.failureReason != nil {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(DesignTokens.Colors.statusCritical)
                        .accessibilityHidden(true)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .frame(maxWidth: .infinity)
            .frame(height: PanelListLayout.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelRowButtonStyle())
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(Text(verbatim: reading.text ?? String(localized: "暂无读数")))
        .accessibilityHint("在主窗口打开扩展页")

        return VStack(spacing: 0) {
            if showsDivider { HairlineDivider() }
            if let failureReason = reading.failureReason {
                row.help(Text(verbatim: failureReason))
            } else {
                row
            }
        }
    }

    private var displayReading: (text: String?, color: Color, failureReason: String?) {
        switch record.state {
        case .enabled(.succeeded(let output, _, _)):
            let summary = output.summary
            let color = summary == nil
                ? DesignTokens.Colors.textTertiary
                : ExtensionPresentation.valueColor(for: output.status)
            return (summary, color, nil)
        case .enabled(.failed(let reason, _)):
            return (nil, DesignTokens.Colors.textTertiary, reason)
        default:
            return (nil, DesignTokens.Colors.textTertiary, nil)
        }
    }
}
