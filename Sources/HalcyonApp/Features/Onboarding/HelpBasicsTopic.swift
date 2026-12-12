import HalcyonCore
import HalcyonUI
import SwiftUI

struct HelpBasicsTopic: View {
    let statusWords: [HelpStatusWord]
    let readings: [HelpReading]

    var body: some View {
        VStack(alignment: .leading, spacing: HelpLayout.groupSpacing) {
            if !statusWords.isEmpty {
                statusWordsSection
            }
            if !readings.isEmpty {
                readingsSection
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusWordsSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            HelpGroupHeading(String(localized: "状态词"))
                .id(HelpAnchor.basicsStatus)
            Text("概览和菜单栏面板的顶部会用一个词概括这台 Mac 当前的状况，并写明原因。")
                .helpProse()
            VStack(spacing: 0) {
                ForEach(statusWords) { word in
                    HelpStatusWordRow(word: word)
                        .padding(.vertical, DesignTokens.Spacing.x3)
                    if word.id != statusWords.last?.id {
                        HairlineDivider()
                    }
                }
            }
            HelpFootnote(
                String(localized: "已知异常优先于缺测提示；多个信号按严重程度显示，危急热压力优先。风扇失败或异常交回时优先说明原因。异常消退后先显示「微澜」；关键读数齐全且无异常连续满 1 分钟，才回到「清晏」，期间缺测或异常会重置计时。"))
        }
    }

    private var readingsSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            HelpGroupHeading(String(localized: "读数的含义"))
                .id(HelpAnchor.basicsReadings)
            VStack(spacing: 0) {
                ForEach(readings) { reading in
                    HelpReadingRow(reading: reading)
                        .padding(.vertical, DesignTokens.Spacing.x3)
                    if reading.id != readings.last?.id {
                        HairlineDivider()
                    }
                }
            }
        }
    }
}

private struct HelpStatusWordRow: View {
    let word: HelpStatusWord

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x4) {
                HelpStatusWordTitle(word: word)
                    .frame(width: 96, alignment: .leading)
                definition
                    .frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                HelpStatusWordTitle(word: word)
                    .frame(maxWidth: .infinity, alignment: .leading)
                definition
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var definition: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text(word.summary)
                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(word.signals, id: \.self) { signal in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: "·")
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .accessibilityHidden(true)
                        Text(signal)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12))
                }
            }
        }
    }
}

private struct HelpStatusWordTitle: View {
    let word: HelpStatusWord

    var body: some View {
        let color = Self.color(for: word.level)
        HStack(alignment: .top, spacing: 7) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
                .padding(.top, 6)
                .accessibilityHidden(true)
            Text(word.title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Matches the colors used for each state level elsewhere in the app.
    static func color(for level: StatusWord.Level) -> Color {
        switch level {
        case .clear: DesignTokens.Colors.accent
        case .attention: DesignTokens.Colors.statusAttention
        case .elevated: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        }
    }
}

private struct HelpReadingRow: View {
    let reading: HelpReading

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x3) {
                Image(systemName: reading.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(reading.title)
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            Text(reading.detail)
                .helpProse()
                .padding(.leading, DesignTokens.Spacing.x4_5 + DesignTokens.Spacing.x2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
