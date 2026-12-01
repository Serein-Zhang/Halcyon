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
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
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
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
                    usedLabel
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    availableLabel
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    usedLabel
                    availableLabel
                }
            }
            .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
            .foregroundStyle(detailColor)

            Text(selection == nil
                ? String(localized: "可用空间按重要用途估算，可能包含可清除空间。")
                : String(localized: "移入废纸篓的项目在清倒废纸篓前仍占用空间。"))
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(detailColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var volumeTitle: String {
        guard let name = measurement.name, !name.isEmpty else { return String(localized: "启动卷") }
        return String(localized: "启动卷 · \(name)")
    }

    private var usedLabel: some View {
        let used = SweepFormat.bytes(measurement.used)
        let text: String
        let spoken: String
        if let selection, selection.allocated > 0 || selection.isLowerBound {
            let selected: String
            let selectedSpoken: String
            if selection.isLowerBound && selection.allocated == 0 {
                selected = "—"
                selectedSpoken = String(localized: "未知大小")
            } else {
                let size = SweepFormat.bytes(selection.allocated)
                selected = selection.isLowerBound ? "≥ \(size)" : size
                selectedSpoken = selection.isLowerBound ? String(localized: "至少 \(size)") : size
            }
            text = String(localized: "已用 \(used) · 已选 \(selected)")
            spoken = String(localized: "已用 \(used)，已选 \(selectedSpoken)")
        } else {
            text = String(localized: "已用 \(used)")
            spoken = text
        }
        return Text(text)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(spoken)
    }

    private var availableLabel: some View {
        Text(String(localized: "可用 \(SweepFormat.bytes(measurement.available))"))
            .fixedSize(horizontal: true, vertical: false)
    }

    private var capacityBar: some View {
        GeometryReader { geometry in
            let usedWidth = geometry.size.width * CGFloat(Double(measurement.used) / Double(measurement.total))
            let selected = min(measurement.used, selection?.allocated ?? 0)
            let selectedWidth = geometry.size.width * CGFloat(Double(selected) / Double(measurement.total))
            ZStack(alignment: .leading) {
                Capsule().fill(contrast == .increased
                    ? DesignTokens.Colors.textSecondary.opacity(0.35) : DesignTokens.Colors.hoverFill)
                Capsule()
                    .fill(DesignTokens.Colors.disk)
                    .frame(width: usedWidth)
                if selectedWidth > 0 {
                    Capsule()
                        .fill(DesignTokens.Colors.accentFill)
                        .frame(width: selectedWidth)
                        .offset(x: usedWidth - selectedWidth)
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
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
