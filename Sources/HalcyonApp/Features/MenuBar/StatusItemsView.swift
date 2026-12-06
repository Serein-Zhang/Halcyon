import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI
import UniformTypeIdentifiers

enum StatusItemsOrdering {
    static func moving(
        _ items: [StatusItemsConfiguration.Item], id: UUID, by offset: Int
    ) -> [StatusItemsConfiguration.Item]? {
        guard let (source, destination) = indices(of: id, in: items, offset: offset) else { return nil }
        var reordered = items
        reordered.swapAt(source, destination)
        return reordered
    }

    static func neighbor(
        of id: UUID, in items: [StatusItemsConfiguration.Item], offset: Int
    ) -> UUID? {
        guard let (_, destination) = indices(of: id, in: items, offset: offset) else { return nil }
        return items[destination].id
    }

    private static func indices(
        of id: UUID, in items: [StatusItemsConfiguration.Item], offset: Int
    ) -> (Int, Int)? {
        guard offset != 0, let source = items.firstIndex(where: { $0.id == id }),
            offset >= -source, offset < items.count - source
        else { return nil }
        return (source, source + offset)
    }
}

enum StatusItemFocusRing {
    static func isVisible(focusedID: UUID?, rowID: UUID, keyboardFocused: Bool) -> Bool {
        focusedID == rowID && keyboardFocused
    }
}

/// The section owns no observable model: UserDefaults is its single source of configuration.
struct MenuBarItemsSection: View {
    @EnvironmentObject private var state: PanelState

    var body: some View {
        MenuBarItemsContent(snapshotUpdates: state.snapshotUpdates)
    }
}

private struct MenuBarItemsContent: View {
    @ObservedObject var snapshotUpdates: SampledValue<HardwareSnapshot?>
    @AppStorage(StatusItemsConfiguration.defaultsKey) private var storedConfiguration = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit
    @State private var previousFanPresentation: StatusItemsPresentation?
    /// The row being dragged, so the list can reorder live as it passes over other rows.
    @State private var dragging: UUID?
    @FocusState private var focusedItemID: UUID?

    private var configuration: StatusItemsConfiguration {
        StatusItemsConfiguration.decode(storedConfiguration)
            ?? StatusItemsConfiguration.migrated(from: .standard)
    }

    var body: some View {
        let configuration = configuration
        let presentation = StatusItemsText.make(
            snapshotUpdates.value, configuration: configuration, unit: unit, locale: locale,
            language: locale.identifier == Locale.current.identifier ? nil : locale,
            previous: previousFanPresentation)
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
                note: String(localized: "拖动项目，或选中后按 ⌥↑ / ⌥↓ 调整顺序；指向项目点 ×，或选中后按 ⌫ 删除。"),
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
        .overlay(alignment: .topLeading) {
            HStack(spacing: 0) {
                Button("上移") {
                    if let focusedItemID { move(focusedItemID, -1) }
                }
                .keyboardShortcut(.upArrow, modifiers: .option)
                .focusable(false)
                .disabled(focusedItemID == nil)
                Button("下移") {
                    if let focusedItemID { move(focusedItemID, 1) }
                }
                .keyboardShortcut(.downArrow, modifiers: .option)
                .focusable(false)
                .disabled(focusedItemID == nil)
            }
            .frame(width: 0, height: 0)
            .clipped()
            .accessibilityHidden(true)
        }
        .onAppear {
            _ = StatusItemsConfiguration.load()
            if presentation.fanRatings != nil { previousFanPresentation = presentation }
        }
        .onChange(of: presentation.fanRatings) { ratings in
            previousFanPresentation = ratings == nil ? nil : presentation
        }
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
    }

    private func itemList(_ configuration: StatusItemsConfiguration) -> some View {
        let items = configuration.items
        return VStack(spacing: 2) {
            ForEach(items) { item in
                StatusItemRow(
                    item: item, snapshot: snapshotUpdates.value, isDragging: dragging == item.id,
                    canMoveUp: items.first?.id != item.id, canMoveDown: items.last?.id != item.id,
                    update: update, move: move, remove: remove,
                    focusedItemID: $focusedItemID, moveFocus: moveFocus)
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
            FlowLayout(spacing: 8) {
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
        let firstFan = snapshotUpdates.value?.fanList.first?.id ?? 0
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
        var configuration = StatusItemsConfiguration.load()
        guard let items = StatusItemsOrdering.moving(configuration.items, id: id, by: offset) else { return }
        configuration.items = items
        configuration.save()
        focusedItemID = id
    }

    private func moveFocus(_ id: UUID, _ offset: Int) {
        guard let next = StatusItemsOrdering.neighbor(of: id, in: configuration.items, offset: offset)
        else { return }
        focusedItemID = next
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

/// A compact desktop scene with an adaptive menu strip; the live status image stays at its
/// intrinsic size while surrounding system chrome gives way on narrower cards.
private struct MenuBarPreview: View {
    private enum MenuGroup {
        case full, compact, appleOnly
    }

    let presentation: StatusItemsPresentation

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        let ink = DesignTokens.Colors.textPrimary
        let statusImage = Image(nsImage: StatusItemsRenderer.image(presentation, brandImage: AppDelegate.statusImage))
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)

        ZStack(alignment: .top) {
            dark ? DesignTokens.Colors.canvas : DesignTokens.Colors.surfaceRaised
            LinearGradient(
                colors: [
                    DesignTokens.Colors.accentFill.opacity(dark ? 0.19 : 0.13),
                    DesignTokens.Colors.accentFill.opacity(dark ? 0.10 : 0.055),
                    .clear,
                ],
                startPoint: .topTrailing, endPoint: .bottomLeading)

            VStack(spacing: 0) {
                ViewThatFits(in: .horizontal) {
                    menuBarRow(.full, compactSystem: false, statusImage: statusImage, ink: ink, dark: dark)
                    menuBarRow(.full, compactSystem: true, statusImage: statusImage, ink: ink, dark: dark)
                    menuBarRow(.compact, compactSystem: true, statusImage: statusImage, ink: ink, dark: dark)
                    menuBarRow(.appleOnly, compactSystem: true, statusImage: statusImage, ink: ink, dark: dark)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(DesignTokens.Colors.floatingSurface.opacity(dark ? 0.72 : 0.84))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(DesignTokens.Colors.hairline).frame(height: 1)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 62)
        .clipShape(shape)
        .overlay { shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("菜单栏预览")
        .accessibilityValue(
            presentation.accessibilityText.isEmpty
                ? String(localized: "仅图标") : presentation.accessibilityText)
    }

    private func menuBarRow(
        _ menu: MenuGroup, compactSystem: Bool, statusImage: Image, ink: Color, dark: Bool
    ) -> some View {
        HStack(spacing: 0) {
            menuGroup(menu, ink: ink)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            HStack(spacing: 11) {
                statusBadge(statusImage, ink: ink, dark: dark)
                systemItems(compact: compactSystem, ink: ink)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private func menuGroup(_ group: MenuGroup, ink: Color) -> some View {
        Group {
            switch group {
            case .full:
                HStack(spacing: 11) {
                    Image(systemName: "apple.logo")
                    Text("访达").fontWeight(.semibold)
                    Text("文件")
                    Text("编辑")
                    Text("显示")
                }
            case .compact:
                HStack(spacing: 11) {
                    Image(systemName: "apple.logo")
                    Text("访达").fontWeight(.semibold)
                    Text("文件")
                }
            case .appleOnly:
                Image(systemName: "apple.logo")
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(ink.opacity(0.56))
        .lineLimit(1)
    }

    private func statusBadge(_ image: Image, ink: Color, dark: Bool) -> some View {
        image
            .renderingMode(.template)
            .foregroundStyle(ink)
            .fixedSize()
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(ink.opacity(dark ? 0.17 : 0.105)))
            .overlay(alignment: .bottom) {
                Image(systemName: "triangle.fill")
                    .font(.system(size: 5, weight: .medium))
                    .rotationEffect(.degrees(180))
                    .foregroundStyle(ink.opacity(dark ? 0.18 : 0.14))
                    .offset(y: 3)
                    .accessibilityHidden(true)
            }
            .frame(height: 30)
            .fixedSize(horizontal: true, vertical: false)
    }

    private func systemItems(compact: Bool, ink: Color) -> some View {
        HStack(spacing: 11) {
            if !compact { Image(systemName: "wifi") }
            Image(systemName: "battery.75percent")
            if !compact { Image(systemName: "switch.2") }
            Text("周四 09:41").monospacedDigit()
        }
        .foregroundStyle(ink.opacity(0.50))
        .fixedSize()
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
    @FocusState.Binding var focusedItemID: UUID?
    let moveFocus: (UUID, Int) -> Void

    @State private var isHovered = false
    @State private var isKeyboardFocused = false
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
        let row = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .frame(width: 14)
                    .opacity(isHovered || isDragging ? 1 : 0.65)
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
                if item.kind == .sensor {
                    sensorChoice
                } else if item.kind == .fan {
                    fanChoice
                }
                // Tab skips it: a focused row deletes with ⌫, and the mark shows that it can.
                RemoveButton(
                    label: Text("删除 \(item.kind.title)"),
                    visible: isHovered || focusedItemID == item.id
                ) { remove(item.id) }
                .focusable(false)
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
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .strokeBorder(DesignTokens.Focus.ring, lineWidth: DesignTokens.Focus.ringWidth)
                .opacity(StatusItemFocusRing.isVisible(
                    focusedID: focusedItemID, rowID: item.id, keyboardFocused: isKeyboardFocused
                ) ? 1 : 0)
                .allowsHitTesting(false)
        }
        .opacity(isDragging ? 0.55 : 1)
        .contentShape(Rectangle())

        focusableRow(row)
        .focused($focusedItemID, equals: item.id)
        .onMoveCommand { direction in
            switch direction {
            case .up: moveFocus(item.id, -1)
            case .down: moveFocus(item.id, 1)
            default:
                break
            }
        }
        // Only the row itself: ⌫ in its sensor menu or raw-key field must not remove the item.
        .onDeleteCommand { if focusedItemID == item.id { remove(item.id) } }
        .onChange(of: focusedItemID) { focusedItemID in
            isKeyboardFocused = focusedItemID == item.id
        }
        .simultaneousGesture(TapGesture().onEnded { isKeyboardFocused = false })
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("上移") { move(item.id, -1) }
                .disabled(!canMoveUp)
            Button("下移") { move(item.id, 1) }
                .disabled(!canMoveDown)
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

    @ViewBuilder
    private func focusableRow<Content: View>(_ content: Content) -> some View {
        if #available(macOS 14.0, *) {
            // Click and Tab both focus the row (⌥↑/⌥↓ then move it); only Tab draws the ring.
            content.focusable().focusEffectDisabled()
        } else {
            content.focusable()
        }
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
                        .init($0.name, value: $0.id, detail: sourceDetail(for: $0))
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
        .frame(width: 200)
    }

    private func sourceDetail(for sensor: TemperatureSensor) -> String? {
        let source = sensor.source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return nil }
        guard !sensor.name.isEmpty else { return source }
        guard
            let range = source.range(
                of: sensor.name, options: [.caseInsensitive, .diacriticInsensitive])
        else { return source }
        let remainder = source.replacingCharacters(in: range, with: "")
            .trimmingCharacters(
                in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "·•,;:()[]{}-–—")))
        return remainder.isEmpty ? nil : remainder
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
        if added {
            // A disabled button fades to 40 % and becomes unreadable, so an added kind is shown
            // as a plain, full-contrast summary chip instead.
            label
                .help(String(localized: "已在菜单栏"))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(kind.title))
                .accessibilityValue(Text("已添加"))
        } else {
            Button(action: action) { label }
                .buttonStyle(PressScaleButtonStyle())
                .onHover { inside in
                    withAnimation(
                        DesignTokens.Motion.animation(
                            for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)
                    ) { isHovered = inside }
                }
                .help(String(localized: "添加到菜单栏"))
                .accessibilityLabel(Text("添加\(kind.title)"))
        }
    }

    private var label: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule, style: .continuous)
        let active = isHovered && !added
        return HStack(spacing: 5) {
            Image(systemName: added ? "checkmark" : "plus")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(
                    active || added ? DesignTokens.Colors.accentText : DesignTokens.Colors.textSecondary)
            Text(kind.title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            if added {
                Text("已添加")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(shape.fill(active ? DesignTokens.Colors.accentSurface : DesignTokens.Colors.hoverFill))
        .contentShape(shape)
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
