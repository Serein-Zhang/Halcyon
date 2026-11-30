import HalcyonCore
import HalcyonUI
import SwiftUI

struct AutomationRuleFootnote: View {
    let unit: TemperatureUnit

    var body: some View {
        let margin = AutomationRuleTracker.temperatureReleaseMargin
        let delta = DisplayFormat.number(
            unit == .fahrenheit ? margin * 9 / 5 : margin, fractionDigits: 0)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle")
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text(
                "排在前面的规则优先。CPU 低于阈值 10 个百分点、温度低于阈值 \(delta) \(unit.symbol)，并持续 30 秒后规则才结束；电源规则随电源切换立即开始或结束；读不到的数值既不会触发，也不会结束规则。规则结束后恢复你自己选择的模式；你手动切换后，满足中的规则暂停到条件结束。规则只在清晏运行、Pro 有效且后台助手就绪时生效，不会改变下次启动时恢复的模式。"
            )
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .frame(maxWidth: 720, alignment: .leading)
    }
}
