import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

// MARK: - Modes

struct ModeList: View {
    let fans: [FanReading]
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    let locked: Bool
    @Binding var naming: PresetNaming?
    @Binding var editing: Bool
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "风扇模式"), symbol: "slider.horizontal.3") {
                HelperStatusIndicator()
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                SegmentedControl<FanMode?>(
                    String(localized: "风扇模式"),
                    options: [
                        .init(String(localized: "系统自动"), value: .automatic),
                        .init(BoostLevel.balanced.title, value: .boost(.balanced)),
                        .init(BoostLevel.strong.title, value: .boost(.strong)),
                        .init(BoostLevel.full.title, value: .boost(.full)),
                    ],
                    selection: Binding(
                        get: { state.status.highlightedSegment },
                        set: { mode in
                            guard let mode else { return }
                            Task { await state.select(mode, presets: draft.presets) }
                        }))
                    .help(
                        BoostLevel.allCases.map { level in
                            let targets = level.targets(for: fans).map { DisplayFormat.targets($0) }
                                ?? DisplayFormat.unavailable
                            return "\(level.title) · \(level.rawValue)% · \(targets)"
                        }.joined(separator: "\n"))
                    .disabled(locked)
                ControlStatusContent(snapshotUpdates: snapshotUpdates)
                HairlineDivider()
                CustomSection(
                    fans: fans, snapshotUpdates: snapshotUpdates, locked: locked,
                    naming: $naming, editing: $editing)
            }
        }
    }
}

extension ControlStatus {
    /// The fan-mode segment to highlight: only a mode the helper is applying or holding. After a
    /// hand-back, a failure, or while the helper cannot be reached, the requested mode is not in
    /// effect, so no segment is, and choosing any segment (System Auto included) still acts.
    var highlightedSegment: FanMode? {
        switch self {
        case .automatic: .automatic
        case .applying(let mode), .controlling(let mode, _):
            switch mode {
            case .automatic, .boost: mode
            case .preset, .custom, .curve: nil
            }
        case .fallback, .failed, .unavailable: nil
        }
    }
}

struct ModeRowIcon: View {
    static let width: CGFloat = 18
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: Self.width, height: Self.width)
            .accessibilityHidden(true)
    }
}

/// Saved selections use inline radio rows, with a separate, always-visible actions menu.
struct ModeRow: View {
    let title: String
    let detail: String
    var detailSuffix: String? = nil
    var selected = false
    var applying = false
    var symbol: String?
    var editing = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                ModeRowIcon(
                    symbol: symbol ?? (selected ? "largecircle.fill.circle" : "circle"),
                    tint: selected || symbol != nil
                        ? DesignTokens.Colors.accent : DesignTokens.Colors.textTertiary)
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    HStack(spacing: DesignTokens.Spacing.x2) {
                        Text(title)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(
                                symbol == nil ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.accent)
                        if editing {
                            Image(systemName: "pencil")
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.accent)
                                .accessibilityHidden(true)
                        }
                    }
                    detailContent
                        .font(DesignTokens.TypeSize.metadataFont)
                        .monospacedDigit()
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: DesignTokens.Spacing.x1)
                if applying { BusyIndicator(label: String(localized: "正在切换")) }
            }
            .padding(.vertical, DesignTokens.Spacing.x1)
        }
        .buttonStyle(SidebarRowButtonStyle(selected: selected))
        .accessibilityLabel(title)
        .accessibilityValue(
            applying ? String(localized: "正在切换") : detail + (detailSuffix.map { " \($0)" } ?? ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var detailContent: some View {
        if let detailSuffix {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x1) {
                    Text(verbatim: detail).fixedSize(horizontal: true, vertical: false)
                    Text(verbatim: detailSuffix).fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: detail).fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: detailSuffix).fixedSize(horizontal: true, vertical: false)
                }
            }
        } else {
            Text(verbatim: detail)
        }
    }
}

private struct RowMenu<Items: View>: View {
    @ViewBuilder let items: () -> Items

    var body: some View {
        Menu {
            items()
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 14, weight: .regular))
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .tint(DesignTokens.Colors.textSecondary)
        .help("更多…")
        .accessibilityLabel("更多…")
    }
}

struct EmptyListNote: View {
    let symbol: String
    let text: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, DesignTokens.Spacing.x2)
    }
}

@MainActor private func storageProblem(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle.fill")
        .font(DesignTokens.TypeSize.metadataFont)
        .foregroundStyle(DesignTokens.Colors.statusCritical)
}

struct PresetList: View {
    let fans: [FanReading]
    let locked: Bool
    @Binding var naming: PresetNaming?
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "预设"), symbol: ModeSymbol.preset)
        } content: {
            if draft.presets.isEmpty {
                EmptyListNote(
                    symbol: "tray", text: String(localized: "尚无预设。可在「固定转速」中设定后存为预设。"))
            } else {
                VStack(spacing: DesignTokens.Spacing.x1) {
                    ForEach(draft.presets) { preset in presetRow(preset) }
                }
            }
            if draft.presetReadFailed {
                storageProblem(String(localized: "无法读取已保存的预设，未覆盖原有数据。"))
            } else if draft.presetWriteFailed {
                storageProblem(String(localized: "无法更新已保存的预设。"))
            }
        }
    }

    private func presetRow(_ preset: FixedRPMPreset) -> some View {
        let mode = FanMode.preset(preset.id)
        let matches = FixedRPMPresetEditing.matchesFans(preset, fans: fans)
        let detail =
            matches || fans.isEmpty ? DisplayFormat.targets(preset.targets) : String(localized: "与当前风扇不匹配")
        return HStack(spacing: DesignTokens.Spacing.x1) {
            ModeRow(
                title: preset.name, detail: detail, selected: state.mode == mode,
                applying: state.status == .applying(mode)
            ) {
                Task { await state.select(mode, presets: draft.presets) }
            }
            .disabled(locked)
            .disabled(!matches)
            RowMenu { actions(preset, matches: matches) }
        }
        .contextMenu { actions(preset, matches: matches) }
    }

    @ViewBuilder private func actions(_ preset: FixedRPMPreset, matches: Bool) -> some View {
        Button("重命名…") { naming = .rename(preset) }
        Button("用自定义值更新") { draft.updatePreset(id: preset.id, fans: fans) }
            .disabled(!matches || draft.validatedTargets(for: fans) == nil)
        Divider()
        Button("删除", role: .destructive) { delete(preset) }
    }

    private func delete(_ preset: FixedRPMPreset) {
        Task {
            if state.mode == .preset(preset.id) {
                await state.select(.automatic, presets: draft.presets)
            }
            guard state.mode != .preset(preset.id) else { return }
            draft.deletePreset(id: preset.id)
        }
    }
}

struct CurveList: View {
    let locked: Bool
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "曲线"), symbol: ModeSymbol.curve)
        } content: {
            VStack(spacing: DesignTokens.Spacing.x1) {
                ForEach(state.curves) { curve in curveRow(curve) }
                ModeRow(
                    title: String(localized: "新建曲线…"), detail: String(localized: "按传感器温度自动调整转速"),
                    symbol: "plus"
                ) {
                    draft.curveDraft = FanCurve.template(name: FanCurveEditing.newName(in: state.curves))
                }
                .disabled(state.curveReadFailed || locked)
            }
            if state.curveReadFailed {
                storageProblem(String(localized: "无法读取已保存的曲线，未覆盖原有数据。"))
            } else if state.curveWriteFailed {
                storageProblem(String(localized: "无法更新已保存的曲线。"))
            }
        }
    }

    private func curveRow(_ curve: FanCurve) -> some View {
        let mode = FanMode.curve(curve.id)
        let snapshot = snapshotUpdates.value
        let sensor = FanCurve.sensorName(curve.sensorID, in: snapshot)
        let output = state.outputCelsius(for: curve).map {
            DisplayFormat.number(curve.percent(at: $0), fractionDigits: 0)
        }
        let reading = curve.reading(in: snapshot).map { celsius in
            let temperature = DisplayFormat.temperature(celsius, unit: unit, fractionDigits: 0)
            return "\(temperature) → \(output ?? DisplayFormat.unavailable)%"
        }
        return HStack(spacing: DesignTokens.Spacing.x1) {
            ModeRow(
                title: curve.name, detail: "\(sensor) ·", detailSuffix: reading ?? DisplayFormat.unavailable,
                selected: state.mode == mode, applying: state.status == .applying(mode),
                editing: draft.curveDraft?.id == curve.id
            ) {
                if draft.curveDraft?.id != curve.id { draft.curveDraft = curve }
                guard state.mode != mode || !state.status.isHalcyonControlling else { return }
                Task { await state.select(mode, presets: draft.presets) }
            }
            .disabled(locked)
            RowMenu { actions(curve) }
        }
        .contextMenu { actions(curve) }
    }

    @ViewBuilder private func actions(_ curve: FanCurve) -> some View {
        Button("编辑…") {
            if draft.curveDraft?.id != curve.id { draft.curveDraft = curve }
        }
        Divider()
        Button("删除", role: .destructive) {
            Task {
                guard await state.deleteCurve(id: curve.id, presets: draft.presets) else { return }
                if draft.curveDraft?.id == curve.id { draft.curveDraft = nil }
            }
        }
    }
}

