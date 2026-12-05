import Foundation
import HalcyonUI
import SwiftUI

/// Volume figures use the important-usage availability reported by the system, not a scan estimate.
struct SweepVolumeCapacity: View {
    struct Measurement: Sendable {
        let name: String?
        let total: Int64
        let available: Int64

        var used: Int64 { total - available }
    }

    let measurement: Measurement
    var selection: SweepViewModel.SelectionSummary? = nil

    @Environment(\.colorSchemeContrast) private var contrast

    private var detailColor: Color {
        contrast == .increased ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            if selection == nil {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    Text(volumeTitle)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    Text(String(localized: "总容量 \(SweepFormat.bytes(measurement.total))"))
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(detailColor)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            capacityBar

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                    usedAndSelectedLabel
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    availableLabel
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    usedAndSelectedLabel
                    availableLabel
                }
            }
            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
            .foregroundStyle(detailColor)

            if selection == nil {
                Text(String(localized: "可用空间按重要用途估算，可能包含可清除空间。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(detailColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var volumeTitle: String {
        guard let name = measurement.name, !name.isEmpty else { return String(localized: "启动卷") }
        return String(localized: "启动卷 · \(name)")
    }

    @ViewBuilder
    private var usedAndSelectedLabel: some View {
        let used = SweepFormat.bytes(measurement.used)
        if let selection, selection.count > 0 {
            HStack(spacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "已用 \(used)"))
                Circle()
                    .fill(DesignTokens.Colors.accentFill)
                    .frame(width: 4, height: 4)
                    .accessibilityHidden(true)
                Text(String(localized: "已选 \(selectedSizeLabel)"))
            }
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "已用 \(used)，已选 \(selectedSizeAccessibility)"))
        } else {
            Text(String(localized: "已用 \(used)"))
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var selectedSizeLabel: String {
        guard let selection, selection.allocated >= 0,
              !(selection.isLowerBound && selection.allocated == 0) else { return "—" }
        let size = SweepFormat.bytes(selection.allocated)
        return selection.isLowerBound ? "≥ \(size)" : size
    }

    private var selectedSizeAccessibility: String {
        guard let selection, selection.allocated >= 0,
              !(selection.isLowerBound && selection.allocated == 0) else {
            return String(localized: "未知大小")
        }
        let size = SweepFormat.bytes(selection.allocated)
        return selection.isLowerBound ? String(localized: "至少 \(size)") : size
    }

    private var availableLabel: some View {
        Text(String(localized: "可用 \(SweepFormat.bytes(measurement.available))"))
            .fixedSize(horizontal: true, vertical: false)
    }

    private var selectedAmount: Int64? {
        guard let selection, selection.count > 0, selection.allocated >= 0,
              !(selection.isLowerBound && selection.allocated == 0) else { return nil }
        return min(measurement.used, selection.allocated)
    }

    private var capacityBar: some View {
        GeometryReader { geometry in
            let total = Double(measurement.total)
            let usedWidth = geometry.size.width * CGFloat(Double(measurement.used) / total)
            let selectedWidth = geometry.size.width * CGFloat(
                Double(selectedAmount ?? 0) / total)
            ZStack(alignment: .leading) {
                Capsule().fill(DesignTokens.Colors.hoverFill)
                Rectangle()
                    .fill(DesignTokens.Colors.disk)
                    .frame(width: usedWidth)
                if selectedWidth > 0 {
                    Rectangle()
                        .fill(DesignTokens.Colors.accentFill)
                        .frame(width: selectedWidth)
                        .offset(x: usedWidth - selectedWidth)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    static func load() async -> Measurement? {
        await Task.detached(priority: .utility) { readMeasurement() }.value
    }

    nonisolated private static func readMeasurement() -> Measurement? {
        let dataPath = "/System/Volumes/Data"
        let path = FileManager.default.fileExists(atPath: dataPath) ? dataPath : "/"
        let url = URL(fileURLWithPath: path, isDirectory: true)
        guard let values = try? url.resourceValues(forKeys: [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey
        ]),
        let total = values.volumeTotalCapacity.map({ Int64($0) }),
        let available = values.volumeAvailableCapacityForImportantUsage,
        total > 0, available >= 0, available <= total else { return nil }
        return Measurement(name: values.volumeName, total: total, available: available)
    }
}
