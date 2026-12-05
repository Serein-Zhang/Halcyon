import HalcyonCore
import HalcyonUI
import HalcyonPlatform
import SwiftUI

/// Actual readings lead; mode selection, exact targets and helper authorization stay separate.
struct FanControlView: View {
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var model: AppModel

    var body: some View {
        FanControlPage(
            snapshotUpdates: state.snapshotUpdates,
            historyUpdates: model.historyUpdates)
    }
}

private struct FanControlPage: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    let historyUpdates: SampledValue<TelemetryHistory>
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @Environment(\.thermalAssistController) private var thermalAssistController

    var body: some View {
        let snapshot = snapshotUpdates.value
        let fans = snapshot?.fanList ?? []
        let isFanless: Bool = if case .fanless = snapshot?.fans { true } else { false }
        let unsupportedReason: String? = {
            if case .unsupported(let reason) = state.controlSupport { return HelperReason.localized(reason) }
            return nil
        }()
        let locked = unsupportedReason != nil || helperInstalling || state.isBusy
        ScrollView {
            PageScaffold(
                title: String(localized: "折扇"), subtitle: subtitle(snapshot)
            ) {
                HStack(spacing: DesignTokens.Spacing.x2) {
                    if case .beta = state.controlSupport {
                        StatusCapsule(title: String(localized: "测试版"), color: DesignTokens.Colors.statusAttention)
                            .help("此机型的风扇控制尚在测试，请留意风扇状态。")
                            .accessibilityLabel("测试版")
                            .accessibilityHint("此机型的风扇控制尚在测试，请留意风扇状态")
                    }
                }
            } content: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
                    if !isFanless {
                        FanColumn(snapshotUpdates: snapshotUpdates)
                        FanControlControls(
                            inventory: FanControlInventory(fans: fans), locked: locked,
                            snapshotUpdates: snapshotUpdates
                        )
                        .equatable()
                    }
                    ThermalAssistCard(
                        snapshot: snapshot, controller: thermalAssistController ?? .shared,
                        showsReadings: isFanless)
                    if !isFanless {
                        AutomationRulesSection(snapshotUpdates: snapshotUpdates)
                        FanSpeedHistory(
                            snapshotUpdates: snapshotUpdates, historyUpdates: historyUpdates)
                        ControlFooter()
                    }
                }
            }
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .tint(DesignTokens.Colors.accentFill)
        .onAppear {
            draft.loadPresets()
            state.loadCurves()
            if let targets = state.mode.customTargets, draft.validatedTargets(for: fans) == nil {
                draft.loadDraft(from: targets)
            }
            if draft.curveDraft == nil, let id = state.mode.curveID {
                draft.curveDraft = state.curves.first { $0.id == id }
            }
        }
    }

    /// Installing the helper locks the mode controls.
    private var helperInstalling: Bool {
        state.helper == .installing
    }

    private func subtitle(_ snapshot: HardwareSnapshot?) -> String {
        guard let snapshot else { return String(localized: "正在读取风扇…") }
        switch snapshot.fans {
        case .available(let fans): return String(localized: "\(snapshot.model) · \(fans.count) 台风扇")
        case .fanless: return String(localized: "\(snapshot.model) · 没有风扇")
        case .unsupported, .unavailable, .notSampled: return String(localized: "\(snapshot.model) · 风扇读数不可用")
        }
    }
}

private struct FanControlControls: View, Equatable {
    let inventory: FanControlInventory
    let locked: Bool
    let snapshotUpdates: SampledValue<HardwareSnapshot?>
    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @State private var editingCustom = false
    @State private var naming: PresetNaming?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.inventory == rhs.inventory && lhs.locked == rhs.locked
            && lhs.snapshotUpdates === rhs.snapshotUpdates
    }

    var body: some View {
        let fans = inventory.fans
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
            ModeList(
                fans: fans, snapshotUpdates: snapshotUpdates, locked: locked,
                naming: $naming, editing: $editingCustom)
            ProControlNotice()
            EqualColumns(counts: [2, 1], minWidth: 300) {
                PresetList(fans: fans, locked: locked, naming: $naming)
                CurveList(locked: locked, snapshotUpdates: snapshotUpdates)
            }
            FanAutoTuneCard(locked: locked)
            if let curve = draft.curveDraft {
                DesignCard(hoverable: false) {
                    FanCurveEditor(
                        curve: Binding(
                            get: { draft.curveDraft ?? curve },
                            // A late write from a closed or replaced editor must not reopen it.
                            set: { edited in
                                if draft.curveDraft?.id == edited.id { draft.curveDraft = edited }
                            }),
                        fans: fans, locked: locked, snapshotUpdates: snapshotUpdates
                    )
                    .id(curve.id)
                }
            }
        }
        .sheet(item: $naming) { naming in
            PresetNameSheet(naming: naming, fans: fans)
                .environmentObject(draft)
        }
    }
}

private struct FanControlInventory: Equatable {
    let fans: [FanReading]

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.fans.count == rhs.fans.count else { return false }
        return zip(lhs.fans, rhs.fans).allSatisfy { pair in
            let (left, right) = pair
            return left.id == right.id
                && left.minimumRPM == right.minimumRPM
                && left.maximumRPM == right.maximumRPM
        }
    }
}

// MARK: - Footer

private struct ControlFooter: View {
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "checkmark.shield")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("切换立即生效。退出清晏、Mac 睡眠或芯片温度过高时，风扇会交回系统自动。")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            InfoPopoverButton(label: String(localized: "说明")) {
                ControlDetails()
            }
        }
    }
}

private struct ControlDetails: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            bullet(String(localized: "设定的是固定转速，可在最低到最高之间任选。"))
            bullet(String(localized: "后台助手每秒检查一次。系统热压力升高，或芯片温度持续 5 秒达到 95 °C 时（风扇已接近最高转速时除外），会交回系统自动。"))
            bullet(String(localized: "风扇模式被系统或其他风扇软件改动时，会重新设定一次；一分钟内再被改动就交回系统。"))
            bullet(String(localized: "曲线由清晏计算，退出清晏后交回系统自动。"))
            bullet(String(localized: "Apple 芯片且带风扇的 Mac 可使用控制；Mac17,9 经验证，其他机型为测试版。Intel Mac 仅提供监测。"))
        }
        .font(DesignTokens.TypeSize.bodyFont)
        .foregroundStyle(DesignTokens.Colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("•")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Actual RPM history

private struct FanSpeedHistory: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @ObservedObject var historyUpdates: SampledValue<TelemetryHistory>
    @AppStorage(SettingsKey.historyLength) private var historyLength = AppSettings.standard.historyLength
    @AppStorage(SettingsKey.chartRange) private var range = ChartRange.fifteenMinutes

    var body: some View {
        let history = historyUpdates.value
        let end = history.latest?.date ?? Date()
        let start = end.addingTimeInterval(-range.seconds(limitedBy: historyLength))
        let samples = history.samples(since: start)
        let gap = max(history.intervalSeconds * 3, 6)
        let fans = snapshotUpdates.value?.fanList ?? []
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "历史"), symbol: "chart.xyaxis.line") {
                SegmentedControl(
                    String(localized: "时间范围"),
                    options: ChartRange.allCases.map {
                        SegmentedControl<ChartRange>.Option($0.title, value: $0)
                    },
                    selection: $range)
                    .controlSize(.small)
                    .fixedSize()
            }
        } content: {
            if range.rawValue > historyLength.rawValue {
                Label(
                    String(localized: "历史长度设置为 \(historyLength.title)，图表最多显示这么长。"),
                    systemImage: "info.circle")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            if fans.isEmpty {
                EmptyStateView(
                    symbol: "fanblades", title: String(localized: "风扇读数不可用"),
                    message: String(localized: "首次采样完成后显示。"))
            } else {
                ForEach(0..<((fans.count + 2) / 3), id: \.self) { group in
                    LiveChart(
                        title: String(localized: "风扇实际转速"),
                        series: fans[(group * 3)..<min(group * 3 + 3, fans.count)].map { fan in
                            LiveChartSeries(
                                id: "fan\(fan.id)", name: String(localized: "风扇 \(fan.id + 1)"),
                                color: DesignTokens.Colors.fan(fan.id),
                                points: TelemetryHistory.downsample(
                                    TelemetryHistory.series(samples, maximumGap: gap) { $0.fanRPM[fan.id] },
                                    maximumCount: 240))
                        },
                        domain: start...end,
                        format: { DisplayFormat.rpm($0) },
                        axisFormat: { DisplayFormat.rpmValue($0) },
                        scale: .automatic(minimumSpan: 400, floor: 0), height: 200,
                        startLabel: String(localized: "−\(Int(range.seconds(limitedBy: historyLength) / 60)) 分"))
                }
            }
        }
    }
}

// MARK: - Layout

/// Equal columns: the first count in `counts` whose columns stay at least `minWidth` wide, never
/// more than there are children. A row is as tall as its tallest child and offers every child that
/// height, so the cards in a row end together.
struct EqualColumns: Layout {
    var counts: [Int]
    var minWidth: CGFloat
    var spacing: CGFloat = DesignTokens.Spacing.cardGap

    private struct Arrangement {
        var columns = 1
        var columnWidth: CGFloat = 0
        var rowHeights: [CGFloat] = []
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = resolvedWidth(proposal, count: subviews.count)
        let grid = arrangement(width: width, subviews: subviews)
        return CGSize(width: width, height: height(of: grid))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let grid = arrangement(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for (row, height) in grid.rowHeights.enumerated() {
            for column in 0..<grid.columns {
                let index = row * grid.columns + column
                guard index < subviews.count else { break }
                let x = bounds.minX + CGFloat(column) * (grid.columnWidth + spacing)
                subviews[index].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: grid.columnWidth, height: height))
            }
            y += height + spacing
        }
    }

    private func height(of arrangement: Arrangement) -> CGFloat {
        arrangement.rowHeights.reduce(0, +)
            + CGFloat(max(arrangement.rowHeights.count - 1, 0)) * spacing
    }

    private func resolvedWidth(_ proposal: ProposedViewSize, count: Int) -> CGFloat {
        if let width = proposal.width, width.isFinite { return width }
        let columns = CGFloat(max(1, min(counts.first ?? 1, count)))
        return columns * minWidth + (columns - 1) * spacing
    }

    private func arrangement(width: CGFloat, subviews: Subviews) -> Arrangement {
        var grid = Arrangement()
        let count = subviews.count
        guard count > 0 else { return grid }
        for choice in counts {
            let columns = max(1, min(choice, count))
            let columnWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
            if columns == 1 || columnWidth >= minWidth {
                grid.columns = columns
                break
            }
        }
        grid.columnWidth = max(0, (width - CGFloat(grid.columns - 1) * spacing) / CGFloat(grid.columns))
        var start = 0
        while start < count {
            let end = min(start + grid.columns, count)
            let proposal = ProposedViewSize(width: grid.columnWidth, height: nil)
            grid.rowHeights.append(
                subviews[start..<end].map { $0.sizeThatFits(proposal).height }.max() ?? 0)
            start = end
        }
        return grid
    }
}
