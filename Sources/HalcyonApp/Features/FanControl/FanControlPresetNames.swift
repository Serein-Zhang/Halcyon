import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - Preset names

enum PresetNaming: Identifiable {
    case save
    case rename(FixedRPMPreset)

    var id: String { presetID?.uuidString ?? "save" }

    var presetID: UUID? {
        guard case .rename(let preset) = self else { return nil }
        return preset.id
    }
}

struct PresetNameSheet: View {
    let naming: PresetNaming
    let fans: [FanReading]
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var problem: String?

    init(naming: PresetNaming, fans: [FanReading]) {
        self.naming = naming
        self.fans = fans
        if case .rename(let preset) = naming {
            _name = State(initialValue: preset.name)
        } else {
            _name = State(initialValue: "")
        }
    }

    var body: some View {
        let renaming = naming.presetID != nil
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            CardHeaderRow(
                renaming ? String(localized: "重命名预设") : String(localized: "存为预设"),
                symbol: ModeSymbol.preset)
            AccessibleDraftTextField(
                placeholder: String(localized: "预设名称"), text: $name, accessibilityLabel: String(localized: "预设名称"))
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.statusCritical)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(SoftButtonStyle())
                Button(renaming ? String(localized: "重命名") : String(localized: "保存")) { commit() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(20)
        .frame(width: 390)
        .font(DesignTokens.TypeSize.bodyFont)
        .tint(DesignTokens.Colors.accentFill)
    }

    private func commit() {
        let normalized = FixedRPMPresetEditing.normalizedName(name)
        guard !normalized.isEmpty else {
            problem = String(localized: "请输入名称。")
            return
        }
        guard
            !FixedRPMPresetEditing.hasName(
                normalized, in: draft.presets, excluding: naming.presetID)
        else {
            problem = String(localized: "已有同名预设。")
            return
        }
        let saved: Bool
        switch naming {
        case .save: saved = draft.savePreset(named: normalized, fans: fans) != nil
        case .rename(let preset): saved = draft.renamePreset(id: preset.id, to: normalized)
        }
        guard saved else {
            problem = draft.presetReadFailed
                ? String(localized: "无法读取已保存的预设，未覆盖原有数据。")
                : String(localized: "无法保存预设。")
            return
        }
        dismiss()
    }
}

