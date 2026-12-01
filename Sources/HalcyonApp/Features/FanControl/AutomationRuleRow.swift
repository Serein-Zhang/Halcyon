import HalcyonCore
import HalcyonUI
import SwiftUI

struct AutomationRuleRow: View {
    let rule: AutomationRule
    let index: Int
    let count: Int
    let conditionTitle: String
    let actionTitle: String
    let summary: String
    let detail: String?
    let badge: (title: String, color: Color)?
    let holding: Bool
    let canEdit: Bool
    let toggleEnabled: (Bool) -> Void
    let moveUp: () -> Void
    let moveDown: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private enum FocusedControl: Hashable { case toggle, up, down, edit, remove }
    @FocusState private var focused: FocusedControl?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(index + 1)")
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: 16, alignment: .trailing)
                .padding(.top, 4)
                .accessibilityHidden(true)
            Toggle(
                "启用",
                isOn: Binding(get: { rule.isEnabled }, set: toggleEnabled)
            )
            .toggleStyle(.switch)
            .tint(DesignTokens.Colors.accentFill)
            .controlSize(.mini)
            .labelsHidden()
            .disabled(!canEdit)
            .focused($focused, equals: .toggle)
            .padding(.top, 2)
            .accessibilityLabel(String(localized: "启用规则 \(String(index + 1))"))
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: conditionSymbol(rule.condition))
                        .frame(width: ModeRowIcon.width)
                        .foregroundStyle(
                            holding && rule.isEnabled
                                ? DesignTokens.Colors.accentText
                                : (rule.isEnabled
                                    ? DesignTokens.Colors.textSecondary
                                    : DesignTokens.Colors.textTertiary))
                        .accessibilityHidden(true)
                    Text(conditionTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(
                            rule.isEnabled
                                ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Label(actionTitle, systemImage: "arrow.turn.down.right")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(
                        rule.isEnabled
                            ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let badge {
                    StatusCapsule(title: badge.title, color: badge.color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                iconButton("chevron.up", label: String(localized: "上移（提高优先级）"), action: moveUp)
                    .disabled(!canEdit || index == 0)
                    .focused($focused, equals: .up)
                iconButton("chevron.down", label: String(localized: "下移（降低优先级）"), action: moveDown)
                    .disabled(!canEdit || index == count - 1)
                    .focused($focused, equals: .down)
                iconButton("pencil", label: String(localized: "编辑规则"), action: edit)
                    .disabled(!canEdit)
                    .focused($focused, equals: .edit)
                RemoveButton(label: Text("删除规则"), visible: hovered || focused != nil, action: delete)
                    .disabled(!canEdit)
                    .focused($focused, equals: .remove)
            }
            .foregroundStyle(
                hovered || focused != nil
                    ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 14)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
                    .fill(DesignTokens.Colors.accentSurface)
                    .opacity(holding ? 1 : 0)
                RoundedRectangle(cornerRadius: DesignTokens.Corner.control)
                    .fill(DesignTokens.Colors.hoverFill)
                    .opacity(!holding && hovered ? 1 : 0)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(
            DesignTokens.Motion.animation(
                for: hovered ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
            value: hovered)
        .contextMenu {
            Button("编辑规则", action: edit)
                .disabled(!canEdit)
            Button("上移（提高优先级）", action: moveUp)
                .disabled(!canEdit || index == 0)
            Button("下移（降低优先级）", action: moveDown)
                .disabled(!canEdit || index == count - 1)
            Divider()
            Button("删除规则", role: .destructive, action: delete)
                .disabled(!canEdit)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "规则 \(String(index + 1))：\(summary)"))
        .accessibilityAction(named: Text("删除规则")) {
            if canEdit { delete() }
        }
    }

    private func conditionSymbol(_ condition: AutomationCondition) -> String {
        switch condition {
        case .externalPower: "powerplug"
        case .battery: "battery.50percent"
        case .cpu: "cpu"
        case .temperature: "thermometer.medium"
        }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(PressScaleButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}
