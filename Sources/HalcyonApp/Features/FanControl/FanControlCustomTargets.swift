import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - Custom targets

struct CustomSection: View {
    let fans: [FanReading]
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let locked: Bool
    @Binding var naming: PresetNaming?
    @Binding var editing: Bool
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let current = state.mode.customTargets
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            ModeRow(
                title: String(localized: "固定转速"),
                detail: String(localized: "设定每台风扇的固定转速"),
                selected: current != nil,
                applying: current != nil && state.status == .applying(state.mode)
            ) {
                if let current { draft.loadDraft(from: current) }
                editing = true
            }
            .disabled(locked)
            if editing || current != nil {
                CustomEditor(fans: fans, snapshotUpdates: snapshotUpdates, locked: locked, naming: $naming)
            }
        }
    }
}

private struct CustomEditor: View {
    let fans: [FanReading]
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let locked: Bool
    @Binding var naming: PresetNaming?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let targets = draft.validatedTargets(for: fans)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            Text("为每台风扇设定目标转速")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            if fans.isEmpty {
                EmptyListNote(symbol: "fanblades", text: String(localized: "读不到风扇信息，暂时无法设定。"))
            }
                ForEach(fans) { fan in
                    FanTargetRow(fan: fan, fans: fans, snapshotUpdates: snapshotUpdates)
                if fan.id != fans.last?.id { HairlineDivider() }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignTokens.Spacing.x3) {
                    synchronization
                    Spacer(minLength: DesignTokens.Spacing.x3)
                    buttons(targets: targets)
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                    synchronization
                    HStack { Spacer(minLength: 0); buttons(targets: targets) }
                }
            }
        }
    }

    @ViewBuilder private var synchronization: some View {
        if fans.count > 1 {
            Toggle(
                "同步所有风扇",
                isOn: Binding(
                    get: { draft.syncAllFans },
                    set: { draft.setSyncAllFans($0, among: fans) })
            )
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private func buttons(targets: [Int: Int]?) -> some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Button("存为预设…") { naming = .save }
                .buttonStyle(SoftButtonStyle())
                .disabled(targets == nil || draft.presetReadFailed)
            Button("应用") {
                guard let targets else { return }
                Task { await state.select(.custom(targets), presets: draft.presets) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(targets == nil || locked)
        }
    }
}

private struct FanTargetRow: View {
    let fan: FanReading
    let fans: [FanReading]
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        let range = FixedRPMPresetEditing.range(for: fan)
        let value = draft.validatedRPM(for: fan)
        let tint = DesignTokens.Colors.fan(fan.id)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.x2) {
                Circle().fill(tint).frame(width: 7, height: 7).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text("风扇 \(fan.id + 1)")
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    FanActualRPM(fanID: fan.id, snapshotUpdates: snapshotUpdates)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                AccessibleDraftTextField(
                    placeholder: String(localized: "未设置"),
                    text: Binding(
                        get: { draft.text(for: fan) },
                        set: { draft.setText($0, for: fan, among: fans) }),
                    monospacedDigits: true,
                    alignment: .right,
                    accessibilityLabel: String(localized: "风扇 \(fan.id + 1) 的目标转速，单位 RPM"),
                    accessibilityHint: range.map { String(localized: "请输入 \($0.lowerBound) 至 \($0.upperBound) 的整数") }
                        ?? String(localized: "支持范围不可用")
                )
                .frame(width: 92)
                .disabled(range == nil)
                Text("RPM")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if let range, range.lowerBound < range.upperBound {
                Slider(
                    value: Binding(
                        get: { Double(value ?? range.lowerBound) },
                        set: {
                            draft.setText(
                                String(FanTargetMath.rounded($0, in: range)), for: fan, among: fans)
                        }),
                    in: Double(range.lowerBound)...Double(range.upperBound)
                ) {
                    Text("风扇 \(fan.id + 1) 目标转速")
                } minimumValueLabel: {
                    Text(DisplayFormat.rpm(range.lowerBound))
                } maximumValueLabel: {
                    Text(DisplayFormat.rpm(range.upperBound))
                }
                .labelsHidden()
                .tint(DesignTokens.Colors.accentFill)
                .font(DesignTokens.TypeSize.metadataFont)
                .monospacedDigit()
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .opacity(value == nil ? 0.55 : 1)
                .accessibilityHidden(true)
            } else if range == nil {
                Text("支持范围不可用")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if draft.isInvalid(fan), let range {
                Label(
                    "请输入 \(DisplayFormat.rpm(range.lowerBound))–\(DisplayFormat.rpm(range.upperBound)) 的整数",
                    systemImage: "exclamationmark.circle.fill"
                )
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.statusCritical)
            }
        }
        .padding(.vertical, DesignTokens.Spacing.x2)
    }
}
private struct FanActualRPM: View {
    let fanID: Int
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>

    var body: some View {
        Text("实测 \(DisplayFormat.rpm(snapshotUpdates.value?.fanList.first { $0.id == fanID }?.rpm))")
    }
}

