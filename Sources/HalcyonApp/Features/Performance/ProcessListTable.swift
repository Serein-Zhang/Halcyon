import AppKit
import Foundation
import HalcyonPlatform
import HalcyonUI
import SwiftUI

/// A virtualized process table whose viewport is supplied by its parent panel.
struct ProcessListTable: View {
    private static let cpuColumnWidth: CGFloat = 84
    private static let memoryColumnWidth: CGFloat = 112
    private static let gpuColumnWidth: CGFloat = 56
    private static let actionsColumnWidth: CGFloat = 52
    private static let rowHeight: CGFloat = 48

    let rows: [ProcessListRow]
    @Binding var sorting: ProcessListSort
    let icon: (ProcessListRow) -> NSImage?
    let canPerformActions: (ProcessListRow) -> Bool
    let reveal: (ProcessListRow) -> Void
    let viewInActivityMonitor: (ProcessListRow) -> Void
    let prepareQuit: (ProcessListRow) -> Void

    init(
        rows: [ProcessListRow],
        sorting: Binding<ProcessListSort>,
        icon: @escaping (ProcessListRow) -> NSImage?,
        canPerformActions: @escaping (ProcessListRow) -> Bool,
        reveal: @escaping (ProcessListRow) -> Void,
        viewInActivityMonitor: @escaping (ProcessListRow) -> Void,
        prepareQuit: @escaping (ProcessListRow) -> Void
    ) {
        self.rows = rows
        _sorting = sorting
        self.icon = icon
        self.canPerformActions = canPerformActions
        self.reveal = reveal
        self.viewInActivityMonitor = viewInActivityMonitor
        self.prepareQuit = prepareQuit
    }

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(rows) { row in
                        processRow(row)
                    }
                } header: {
                    VStack(spacing: 0) {
                        columnHeadings
                        Rectangle()
                            .fill(DesignTokens.Colors.hairline)
                            .frame(height: 0.5)
                            .accessibilityHidden(true)
                    }
                    .background(DesignTokens.Colors.surface)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .transaction { transaction in
            transaction.animation = nil
        }
    }

    private var columnHeadings: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            sortableHeading(String(localized: "进程"), column: .name, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            sortableHeading("CPU", column: .cpu)
                .frame(width: Self.cpuColumnWidth, alignment: .trailing)
            sortableHeading(String(localized: "内存"), column: .memory)
                .frame(width: Self.memoryColumnWidth, alignment: .trailing)
            Text(verbatim: "GPU")
                .frame(width: Self.gpuColumnWidth, alignment: .trailing)
                .accessibilityAddTraits(.isHeader)
            Text(String(localized: "操作"))
                .lineLimit(1)
                .frame(width: Self.actionsColumnWidth, alignment: .trailing)
                .accessibilityAddTraits(.isHeader)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.textTertiary)
        .padding(.horizontal, DesignTokens.Spacing.x3)
        .frame(height: 34)
    }

    private func sortableHeading(
        _ title: String, column: ProcessSortColumn, alignment: Alignment = .trailing
    ) -> some View {
        Button {
            var updatedSort = sorting
            updatedSort.select(column)
            sorting = updatedSort
        } label: {
            HStack(spacing: DesignTokens.Spacing.x1) {
                Text(verbatim: title)
                if isSelected(column) {
                    Image(systemName: sorting.ascending ? "arrow.up" : "arrow.down")
                        .font(DesignTokens.TypeSize.disclosureFont)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: sortDirection(for: column)))
        .accessibilityAddTraits(.isHeader)
    }

    private func sortDirection(for column: ProcessSortColumn) -> String {
        guard isSelected(column) else { return "" }
        return sorting.ascending ? String(localized: "升序") : String(localized: "降序")
    }

    private func isSelected(_ column: ProcessSortColumn) -> Bool {
        switch (sorting.column, column) {
        case (.name, .name), (.cpu, .cpu), (.memory, .memory):
            true
        default:
            false
        }
    }

    private func processRow(_ row: ProcessListRow) -> some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            processIdentity(row)
                .frame(maxWidth: .infinity, alignment: .leading)
            cpuCell(row.sample.cpuPercent)
                .frame(width: Self.cpuColumnWidth, alignment: .trailing)
            memoryCell(row.sample.memoryBytes)
                .frame(width: Self.memoryColumnWidth, alignment: .trailing)
            unavailableReading(accessibilityLabel: String(localized: "不可用"))
                .frame(width: Self.gpuColumnWidth, alignment: .trailing)
            if canPerformActions(row) {
                actionsMenu(row)
                    .frame(width: Self.actionsColumnWidth, alignment: .trailing)
            } else {
                Color.clear
                    .frame(width: Self.actionsColumnWidth, height: 28)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.x3)
        .padding(.vertical, DesignTokens.Spacing.x1)
        .frame(minHeight: Self.rowHeight)
        .contentShape(Rectangle())
        .contextMenu {
            processActions(row)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(DesignTokens.Colors.hairline)
                .frame(height: 0.5)
                .accessibilityHidden(true)
        }
    }

    private func processIdentity(_ row: ProcessListRow) -> some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            if let processIcon = icon(row) {
                Image(nsImage: processIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: fallbackSymbol(for: row.kind))
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(row.name)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(row.name)

                HStack(spacing: DesignTokens.Spacing.x1) {
                    Text(kindLabel(for: row.kind))
                    Text(verbatim: "·")
                        .accessibilityHidden(true)
                    Text(String(localized: "PID \(String(row.sample.pid))"))
                        .monospacedDigit()
                    if let availability = availabilityLabel(for: row.sample.availability) {
                        Text(verbatim: "·")
                            .accessibilityHidden(true)
                        Text(availability)
                    }
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func cpuCell(_ value: Double?) -> some View {
        if let value, value.isFinite, value >= 0 {
            let formatted = value.formatted(.number.precision(.fractionLength(0...1)))
            readingCell("\(formatted)%")
        } else {
            unavailableReading()
        }
    }

    @ViewBuilder
    private func memoryCell(_ bytes: UInt64?) -> some View {
        if let bytes {
            let formatted = ByteCountFormatter.string(
                fromByteCount: Int64(clamping: bytes), countStyle: .memory)
            readingCell(formatted)
        } else {
            unavailableReading()
        }
    }

    private func readingCell(_ value: String) -> some View {
        Text(verbatim: value)
            .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(DesignTokens.Colors.textPrimary)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func unavailableReading(accessibilityLabel: String = String(localized: "暂无读数")) -> some View {
        Text(verbatim: "—")
            .font(DesignTokens.TypeSize.bodyFont)
            .monospacedDigit()
            .foregroundStyle(DesignTokens.Colors.textTertiary)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel(Text(verbatim: accessibilityLabel))
    }

    private func actionsMenu(_ row: ProcessListRow) -> some View {
        Menu {
            processActions(row)
        } label: {
            Image(systemName: "ellipsis")
                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .buttonStyle(QuietButtonStyle())
        .help(String(localized: "进程操作：\(row.name)"))
        .accessibilityLabel(Text(verbatim: String(localized: "进程操作：\(row.name)")))
        .accessibilityHint(Text(String(localized: "显示此进程的可用操作")))
    }

    @ViewBuilder
    private func processActions(_ row: ProcessListRow) -> some View {
        if canPerformActions(row) {
            Button {
                reveal(row)
            } label: {
                Label(String(localized: "在访达中显示"), systemImage: "folder")
            }
            Button {
                viewInActivityMonitor(row)
            } label: {
                Label(String(localized: "在活动监视器中查看"), systemImage: "chart.bar")
            }
            Divider()
            Button(role: .destructive) {
                prepareQuit(row)
            } label: {
                Label(String(localized: "请求正常退出…"), systemImage: "xmark.circle")
            }
        }
    }

    private func kindLabel(for kind: ProcessListKind) -> String {
        switch kind {
        case .application:
            String(localized: "普通应用")
        case .background:
            String(localized: "后台进程")
        case .system:
            String(localized: "系统进程")
        case .otherUser:
            String(localized: "其他用户")
        case .unknown:
            String(localized: "来源未知")
        }
    }

    private func availabilityLabel(for availability: ProcessReadingAvailability) -> String? {
        switch availability {
        case .readable:
            nil
        case .permissionDenied:
            String(localized: "权限不足")
        case .unavailable:
            String(localized: "不可读取")
        }
    }

    private func fallbackSymbol(for kind: ProcessListKind) -> String {
        switch kind {
        case .application:
            "app.dashed"
        case .background:
            "gearshape"
        case .system:
            "gearshape.2"
        case .otherUser:
            "person.crop.circle"
        case .unknown:
            "questionmark.app"
        }
    }
}
