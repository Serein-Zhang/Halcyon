import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI
import UniformTypeIdentifiers

/// The section owns no observable model: UserDefaults is its single source of configuration.
struct MenuBarItemsSection: View {
    @EnvironmentObject private var state: PanelState
    @AppStorage(StatusItemsConfiguration.defaultsKey) private var storedConfiguration = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    /// The row being dragged, so the list can reorder live as it passes over other rows.
    @State private var dragging: UUID?

    private var configuration: StatusItemsConfiguration {
        StatusItemsConfiguration.decode(storedConfiguration)
            ?? StatusItemsConfiguration.migrated(from: .standard)
    }

    var body: some View {
        let configuration = configuration
        let presentation = StatusItemsText.make(state.snapshot, configuration: configuration, unit: unit)
        VStack(alignment: .leading, spacing: 28) {
            SettingsCard(
                String(localized: "菜单栏"), symbol: "menubar.rectangle",
                note: String(localized: "清晏在菜单栏里的样子，读数实时更新。")
            ) {
                MenuBarPreview(presentation: presentation)
                    .padding(.top, 16)
                    .padding(.bottom, 8)
                SettingsRow(String(localized: "排列方式")) {
                    SegmentedControl(
                        String(localized: "排列方式"),
                        options: StatusItemsConfiguration.Layout.allCases.map { .init($0.title, value: $0) },
                        selection: Binding(
                            get: { configuration.layout },
                            set: { layout in change { $0.layout = layout } })
                    )
                    .controlSize(.small)
                    .frame(width: SettingsView.choiceWidth)
                }
                SettingsDivider()
                SettingsRow(String(localized: "指标图标")) {
                    Toggle("指标图标", isOn: Binding(
                        get: { configuration.showIcons },
                        set: { enabled in change { $0.showIcons = enabled } }))
                    .settingsSwitch()
                }
                SettingsDivider()
                SettingsRow(String(localized: "显示单位")) {
                    Toggle("显示单位", isOn: Binding(
                        get: { configuration.showUnits },
                        set: { enabled in change { $0.showUnits = enabled } }))
                    .settingsSwitch()
                }
            }

            SettingsCard(
                String(localized: "菜单栏项目"), symbol: "list.bullet",
                note: String(localized: "拖动项目调整顺序；指针移到项目上时可以删除。"),
                details: String(localized: "顺序与菜单栏一致；无风扇和读数不可用分别显示。原始 SMC 温度键会在后台持续读取。")
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    if configuration.items.isEmpty {
                        emptyList
                    } else {
                        itemList(configuration)
                    }
                    HairlineDivider()
                        .padding(.top, 12)
                    addPalette(configuration)
                }
                .padding(.top, 14)
                .padding(.bottom, 8)
            }
        }
        .onAppear { _ = StatusItemsConfiguration.load() }
    }

    private var emptyList: some View {
        HStack(spacing: 10) {
            Image(systemName: "menubar.rectangle")
                .font(.system(size: 14))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Text("当前只显示清晏图标。添加项目后可在菜单栏查看实时读数。")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .strokeBorder(
                    DesignTokens.Colors.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    private func itemList(_ configuration: StatusItemsConfiguration) -> some View {
        let items = configuration.items
        return VStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                StatusItemRow(
                    item: item, snapshot: state.snapshot, isDragging: dragging == item.id,
                    canMoveUp: index > 0, canMoveDown: index + 1 < items.count,
                    update: update, move: move, remove: remove)
                    .onDrag {
                        dragging = item.id
                        return NSItemProvider(object: item.id.uuidString as NSString)
                    }
                    .onDrop(
                        of: [.text],
                        delegate: StatusItemDropDelegate(
                            target: item.id, dragging: $dragging,
                            reorder: { id in reorder(id, to: item.id) }))
            }
        }
        .animation(reduceMotion ? nil : DesignTokens.Motion.standard, value: items.map(\.id))
    }

    /// Every kind is offered as a chip. Kinds without a choice of sensor or fan appear once in the
    /// menu bar, so a chip already shown there is checked off instead of adding a duplicate.
    private func addPalette(_ configuration: StatusItemsConfiguration) -> some View {
        let present = Set(configuration.items.map(\.kind))
        return VStack(alignment: .leading, spacing: 10) {
            Text("添加到菜单栏")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: 6) {
                ForEach(StatusItemsConfiguration.Kind.allCases) { kind in
                    AddItemChip(
                        kind: kind,
                        added: present.contains(kind) && !kind.allowsSeveral
                    ) { add(kind) }
                }
            }
        }
        .padding(.top, 14)
    }

    private func change(_ edit: (inout StatusItemsConfiguration) -> Void) {
        var configuration = StatusItemsConfiguration.load()
        edit(&configuration)
        configuration.save()
    }

    private func add(_ kind: StatusItemsConfiguration.Kind) {
        let selectedSensor = UserDefaults.standard.string(forKey: SettingsKey.menuBarSensorID) ?? ""
        let firstFan = state.snapshot?.fanList.first?.id ?? 0
        change {
            $0.items.append(.init(kind: kind, sensorID: kind == .sensor ? selectedSensor : "", fanID: firstFan))
        }
    }

    private func update(_ item: StatusItemsConfiguration.Item) {
        change { configuration in
            guard let index = configuration.items.firstIndex(where: { $0.id == item.id }) else { return }
            configuration.items[index] = item
        }
    }

    private func move(_ id: UUID, _ offset: Int) {
        change { configuration in
            guard let index = configuration.items.firstIndex(where: { $0.id == id }) else { return }
            let destination = index + offset
            guard configuration.items.indices.contains(destination) else { return }
            configuration.items.swapAt(index, destination)
        }
    }

    /// Puts the dragged item where `target` is now; the rows between shift by one.
    private func reorder(_ id: UUID, to target: UUID) {
        change { configuration in
            guard let from = configuration.items.firstIndex(where: { $0.id == id }),
                let to = configuration.items.firstIndex(where: { $0.id == target }), from != to
            else { return }
            configuration.items.insert(configuration.items.remove(at: from), at: to)
        }
    }

    private func remove(_ id: UUID) {
        change { $0.items.removeAll { $0.id == id } }
    }
}

extension StatusItemsConfiguration.Kind {
    /// A specific sensor or fan can be shown more than once, each with its own choice.
    fileprivate var allowsSeveral: Bool { self == .sensor || self == .fan }
}

/// Reorders live while a row is dragged over the others; the drop itself only ends the drag.
private struct StatusItemDropDelegate: DropDelegate {
    let target: UUID
    @Binding var dragging: UUID?
    let reorder: (UUID) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target else { return }
        reorder(dragging)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// The menu bar as it will look: a strip of menu bar over a hint of desktop, with the system's
/// own menus and icons dimmed around 清晏's item, which is drawn by the same renderer as the real
/// status item and shown highlighted.
private struct MenuBarPreview: View {
    let presentation: StatusItemsPresentation

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let ink = dark ? Color.white : Color.black
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ZStack(alignment: .top) {
            LinearGradient(
                colors: dark
                    ? [DesignTokens.Colors.accentFill.opacity(0.32), DesignTokens.Colors.canvas]
                    : [DesignTokens.Colors.accentFill.opacity(0.28), DesignTokens.Colors.surfaceRaised],
                startPoint: .topTrailing, endPoint: .bottomLeading)
            HStack(spacing: 0) {
                HStack(spacing: 16) {
                    Image(systemName: "apple.logo")
                        .font(.system(size: 13, weight: .medium))
                    Text("访达").fontWeight(.bold)
                    Text("文件")
                    Text("编辑")
                    Text("显示")
                }
                .foregroundStyle(ink.opacity(0.5))
                .lineLimit(1)
                .layoutPriority(-1)
                Spacer(minLength: 16)
                HStack(spacing: 14) {
                    Image(nsImage: StatusItemsRenderer.image(presentation, brandImage: AppDelegate.statusImage))
                        .renderingMode(.template)
                        .foregroundStyle(ink)
                        .padding(.horizontal, 7)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(ink.opacity(dark ? 0.16 : 0.10)))
                    HStack(spacing: 14) {
                        Image(systemName: "wifi")
                        Image(systemName: "battery.75percent")
                        Image(systemName: "switch.2")
                        Text("周四 09:41").monospacedDigit()
                    }
                    .foregroundStyle(ink.opacity(0.5))
                    .fixedSize()
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: 30)
            .frame(maxWidth: .infinity)
            .background(dark ? Color.black.opacity(0.42) : Color.white.opacity(0.62))
            .overlay(alignment: .bottom) {
                Rectangle().fill(ink.opacity(0.08)).frame(height: 1)
            }
        }
        .frame(height: 72)
        .clipShape(shape)
        .overlay { shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("菜单栏预览")
        .accessibilityValue(
            presentation.accessibilityText.isEmpty
                ? String(localized: "仅图标") : presentation.accessibilityText)
    }
}

/// One reading in the menu bar. A grip and the whole row drag to reorder; removal appears under
/// the pointer. VoiceOver and the context menu offer moving and removing as named actions.
private struct StatusItemRow: View {
    let item: StatusItemsConfiguration.Item
    let snapshot: HardwareSnapshot?
    let isDragging: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let update: (StatusItemsConfiguration.Item) -> Void
    let move: (UUID, Int) -> Void
    let remove: (UUID) -> Void

    @State private var isHovered = false
    @State private var rawKey = ""
    @State private var showsRawKey = false

    private static let tileSize: CGFloat = 26
    /// Lines the raw-key editor up with the item's name.
    private static let detailInset: CGFloat = 14 + 8 + tileSize + 10

    private var sensors: [TemperatureSensor] {
        (snapshot?.sensors ?? []).sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private var validRawKey: Bool {
        rawKey.utf8.count == 4 && rawKey.utf8.first == 84
            && rawKey.utf8.allSatisfy { (32...126).contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .frame(width: 14)
                    .opacity(isHovered ? 1 : 0.55)
                    .accessibilityHidden(true)
                HStack(spacing: 10) {
                    Image(systemName: item.kind.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .frame(width: Self.tileSize, height: Self.tileSize)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(DesignTokens.Colors.hoverFill))
                        .accessibilityHidden(true)
                    Text(item.kind.title)
                        .font(DesignTokens.TypeSize.bodyFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if item.kind == .sensor { sensorChoice }
                if item.kind == .fan { fanChoice }
                RemoveButton(label: Text("删除 \(item.kind.title)"), visible: isHovered) {
                    remove(item.id)
                }
            }
            if item.kind == .sensor { rawKeyEditor }
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .fill(DesignTokens.Colors.hoverFill)
                .opacity(isHovered || isDragging ? 1 : 0))
        .opacity(isDragging ? 0.55 : 1)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("上移") { move(item.id, -1) }.disabled(!canMoveUp)
            Button("下移") { move(item.id, 1) }.disabled(!canMoveDown)
            Divider()
            Button("删除", role: .destructive) { remove(item.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.kind.title)
        .accessibilityAction(named: Text("上移 \(item.kind.title)")) {
            if canMoveUp { move(item.id, -1) }
        }
        .accessibilityAction(named: Text("下移 \(item.kind.title)")) {
            if canMoveDown { move(item.id, 1) }
        }
        .accessibilityAction(named: Text("删除 \(item.kind.title)")) { remove(item.id) }
        .onAppear { syncRawKey() }
        .onChange(of: item.sensorID) { _ in syncRawKey() }
    }

    private var sensorChoice: some View {
        var sections: [SelectMenu<String>.Section] = [
            .init(id: -1, options: [.init(String(localized: "未选择"), value: "")])
        ]
        if !item.sensorID.isEmpty && !sensors.contains(where: { $0.id == item.sensorID }) {
            sections[0] = .init(
                id: -1,
                options: sections[0].options + [
                    .init(String(localized: "\(item.sensorID)（暂不可读）"), value: item.sensorID)
                ])
        }
        for (index, group) in TemperatureSensorGroup.allCases.enumerated() {
            let members = sensors.filter { $0.group == group }
            guard !members.isEmpty else { continue }
            sections.append(
                .init(
                    group.title, id: index,
                    options: members.map {
                        .init($0.name, value: $0.id, detail: $0.source == $0.name ? nil : $0.source)
                    }))
        }
        return SelectMenu(
            String(localized: "选择传感器"),
            selection: Binding(
                get: { item.sensorID },
                set: { id in
                    var updated = item
                    updated.sensorID = id
                    update(updated)
                }),
            sections: sections
        )
        .controlSize(.small)
        .frame(width: 200)
    }

    private var fanChoice: some View {
        let fans = snapshot?.fanList.sorted { $0.id < $1.id } ?? []
        var options = fans.map { SelectMenu<Int>.Option(String(localized: "风扇 \(fanNumber($0.id))"), value: $0.id) }
        if !fans.contains(where: { $0.id == item.fanID }) {
            options.insert(
                .init(String(localized: "风扇 \(fanNumber(item.fanID))（暂不可读）"), value: item.fanID), at: 0)
        }
        return SelectMenu(
            String(localized: "风扇"),
            selection: Binding(
                get: { item.fanID },
                set: { id in
                    var updated = item
                    updated.fanID = id
                    update(updated)
                }),
            options: options
        )
        .controlSize(.small)
        .frame(width: 140)
    }

    /// A raw SMC key is the exception, so its editor stays behind a quiet link until asked for or
    /// already in use.
    @ViewBuilder private var rawKeyEditor: some View {
        if showsRawKey {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField("SMC 原始温度键，如 TC0P", text: $rawKey)
                        .textFieldStyle(.plain)
                        .font(DesignTokens.TypeSize.bodyFont.monospaced())
                        .padding(.horizontal, 8)
                        .frame(width: 200, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                                .fill(DesignTokens.Colors.hoverFill))
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                                .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1))
                        .accessibilityLabel("SMC 原始温度键")
                        .onSubmit { applyRawKey() }
                    Button("应用") { applyRawKey() }
                        .buttonStyle(SoftButtonStyle())
                        .controlSize(.small)
                        .disabled(!validRawKey || item.sensorID == "smc:" + rawKey)
                }
                Text("也可输入以 T 开头的四字符 SMC 温度键；名称按原始键显示。")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, Self.detailInset)
            .padding(.bottom, 2)
        } else {
            Button("改用 SMC 原始键…") { showsRawKey = true }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .font(DesignTokens.TypeSize.metadataFont)
                .padding(.leading, Self.detailInset)
        }
    }

    private func applyRawKey() {
        guard validRawKey else { return }
        var updated = item
        updated.sensorID = "smc:" + rawKey
        update(updated)
    }

    private func syncRawKey() {
        rawKey = item.sensorID.hasPrefix("smc:") ? String(item.sensorID.dropFirst(4)) : ""
        if !rawKey.isEmpty { showsRawKey = true }
    }

    private func fanNumber(_ id: Int) -> Int {
        id >= 0 && id < Int.max ? id + 1 : id
    }
}

/// Adds one kind of reading. Once a single-instance kind is in the menu bar the chip shows a
/// check and stays disabled, so the palette also reads as a summary of what is shown.
private struct AddItemChip: View {
    let kind: StatusItemsConfiguration.Kind
    let added: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = Capsule(style: .continuous)
        let active = isHovered && !added
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: added ? "checkmark" : "plus")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(
                        added ? DesignTokens.Colors.textTertiary
                            : (active ? DesignTokens.Colors.accentText : DesignTokens.Colors.textSecondary))
                Image(systemName: kind.symbol)
                    .font(.system(size: 11))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                Text(kind.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(added ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textPrimary)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(shape.fill(active ? DesignTokens.Colors.accentSurface : DesignTokens.Colors.hoverFill))
            .overlay(
                shape.strokeBorder(
                    active ? DesignTokens.Colors.accentFill.opacity(0.6) : DesignTokens.Colors.hairline,
                    lineWidth: 1))
            .contentShape(shape)
            .opacity(added ? 0.6 : 1)
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(added)
        .onHover { inside in
            withAnimation(
                DesignTokens.Motion.animation(
                    for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)
            ) { isHovered = inside }
        }
        .help(added ? String(localized: "已在菜单栏") : String(localized: "添加到菜单栏"))
        .accessibilityLabel(Text("添加\(kind.title)"))
        .accessibilityValue(added ? String(localized: "已在菜单栏") : "")
    }
}

/// Lays chips out in rows, wrapping to the next row when the width runs out.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}
