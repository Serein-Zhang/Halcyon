import HalcyonCore
import HalcyonUI
import SwiftUI

/// A preset range selector with a validated integer-and-unit editor for arbitrary durations.
struct TelemetryRangeControl: View {
    @Binding var selection: TelemetryRange
    let title: String

    @State private var isEditingCustomRange = false

    private enum Choice: Hashable {
        case range(TelemetryRange)
        case edit
    }
    static let storageKey = "halcyon.sensors.telemetryRangeSeconds"

    private var sections: [SelectMenu<Choice>.Section] {
        let presets = TelemetryRange.presets.map { range in
            SelectMenu<Choice>.Option(range.title, value: .range(range))
        }
        var additional: [SelectMenu<Choice>.Option] = []
        if !TelemetryRange.presets.contains(selection) {
            additional.append(.init(String(localized: "自定义：\(selection.title)"), value: .range(selection)))
        }
        additional.append(.init(String(localized: "自定义…"), value: .edit))
        return [
            .init(String(localized: "实时"), options: Array(presets.prefix(2))),
            .init(String(localized: "预设范围"), id: 1, options: Array(presets.dropFirst(2))),
            .init(String(localized: "其他"), id: 2, options: additional),
        ]
    }

    var body: some View {
        SelectMenu(
            title,
            selection: Binding(
                get: { .range(selection) },
                set: choose),
            sections: sections)
            .controlSize(.small)
            .fixedSize()
            .help(String(localized: "选择预设范围，或输入自定义时长。"))
            .sheet(isPresented: $isEditingCustomRange) {
                TelemetryRangeEditor(range: selection) { selection = $0 }
            }
    }

    private func choose(_ choice: Choice) {
        switch choice {
        case .range(let range): selection = range
        case .edit: isEditingCustomRange = true
        }
    }
}

private struct TelemetryRangeEditor: View {
    private enum Unit: String, CaseIterable, Hashable {
        case seconds
        case minutes
        case hours
        case days

        var seconds: Int {
            switch self {
            case .seconds: 1
            case .minutes: 60
            case .hours: 3_600
            case .days: 86_400
            }
        }

        var title: String {
            switch self {
            case .seconds: String(localized: "秒")
            case .minutes: String(localized: "分钟")
            case .hours: String(localized: "小时")
            case .days: String(localized: "天")
            }
        }
    }

    private static let minimumSeconds = 30
    private static let maximumSeconds = 365 * 24 * 60 * 60

    @Environment(\.dismiss) private var dismiss
    @State private var amount: String
    @State private var unit: Unit
    let onApply: (TelemetryRange) -> Void

    init(range: TelemetryRange, onApply: @escaping (TelemetryRange) -> Void) {
        self.onApply = onApply
        let initial = Self.components(for: range.seconds)
        _amount = State(initialValue: String(initial.amount))
        _unit = State(initialValue: initial.unit)
    }

    private var seconds: Int? {
        guard let value = Int(amount), value > 0,
            value <= Self.maximumSeconds / unit.seconds
        else { return nil }
        let result = value * unit.seconds
        return (Self.minimumSeconds...Self.maximumSeconds).contains(result) ? result : nil
    }

    private var validationMessage: String? {
        guard let entered = Int(amount), entered > 0 else {
            return String(localized: "请输入正整数。")
        }
        return seconds == nil ? String(localized: "范围必须在 30 秒至 365 天之间。") : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                Text(String(localized: "自定义时间范围"))
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                Text(String(localized: "输入整数并选择单位；有效范围为 30 秒至 365 天。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: DesignTokens.Spacing.x3) {
                TextField(
                    String(localized: "时长整数"),
                    text: $amount,
                    prompt: Text(String(localized: "例如 45")))
                    .textFieldStyle(.plain)
                    .font(DesignTokens.TypeSize.bodyFont.monospacedDigit())
                    .padding(.horizontal, 10)
                    .frame(width: 110, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                            .fill(DesignTokens.Colors.hoverFill))
                    .overlay {
                        RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                            .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                    }
                    .accessibilityLabel(String(localized: "时长整数"))
                    .accessibilityValue(amount)

                SelectMenu(
                    String(localized: "单位"),
                    selection: $unit,
                    options: Unit.allCases.map { .init($0.title, value: $0) })
                    .controlSize(.small)
                    .fixedSize()
            }

            if let validationMessage {
                Text(validationMessage)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusAttention)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            HStack {
                Spacer()
                Button(String(localized: "取消")) { dismiss() }
                    .buttonStyle(SoftButtonStyle())
                Button(String(localized: "应用")) {
                    guard let seconds else { return }
                    onApply(TelemetryRange(seconds: seconds))
                    dismiss()
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(seconds == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignTokens.Spacing.cardPadding)
        .frame(width: 420)
        .background(DesignTokens.Colors.canvas)
    }

    private static func components(for seconds: Int) -> (amount: Int, unit: Unit) {
        for unit in [Unit.days, .hours, .minutes] where seconds.isMultiple(of: unit.seconds) {
            return (seconds / unit.seconds, unit)
        }
        return (seconds, .seconds)
    }
}
