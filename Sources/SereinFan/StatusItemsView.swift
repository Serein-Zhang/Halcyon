import HalcyonCore
import HalcyonUI
import MistCore
import SwiftUI

/// The section owns no observable model: UserDefaults is its single source of configuration.
struct MenuBarItemsSection: View {
    @EnvironmentObject private var state: PanelState
    @AppStorage(StatusItemsConfiguration.defaultsKey) private var storedConfiguration = ""
    @AppStorage(SettingsKey.temperatureUnit) private var unit = AppSettings.standard.temperatureUnit

    private var configuration: StatusItemsConfiguration {
        StatusItemsConfiguration.decode(storedConfiguration)
            ?? StatusItemsConfiguration.migrated(from: .standard)
    }

    var body: some View {
        let configuration = configuration
        let presentation = StatusItemsText.make(state.snapshot, configuration: configuration, unit: unit)
        SettingsCard(
            String(localized: "菜单栏"), symbol: "menubar.rectangle",
            disclosureID: SettingsDisclosureID.menuBar,
            note: String(localized: "顺序与菜单栏一致；无风扇和读数不可用分别显示。原始 SMC 温度键会在后台持续读取。")
        ) {
            MenuBarPreview(presentation: presentation)
                .padding(.top, 6)
                .padding(.bottom, 6)
            SettingsRow(String(localized: "排列方式")) {
                SegmentedChoice(
                    String(localized: "排列方式"),
                    options: StatusItemsConfiguration.Layout.allCases.map { .init($0, title: $0.title) },
                    selection: Binding(
                        get: { configuration.layout },
                        set: { layout in
                            if let layout { change { $0.layout = layout } }
                        }),
                    fills: false)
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
            SettingsDivider()
            HStack(spacing: 12) {
                Text("菜单栏项目")
                    .font(.app(.body))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Menu {
                    ForEach(StatusItemsConfiguration.Kind.allCases) { kind in
                        Button { add(kind) } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                } label: {
                    Label {
                        HStack(spacing: 5) {
                            Text("添加项目")
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8 + Theme.fontIncrease, weight: .bold))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    } icon: {
                        Image(systemName: "plus")
                    }
                }
                .menuStyle(.button)
                .buttonStyle(SoftButtonStyle())
                .controlSize(.small)
                .fixedSize()
            }
            .padding(.top, 12)
            .padding(.bottom, 10)
            if configuration.items.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.dashed")
                        .font(.system(size: 13 + Theme.fontIncrease))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Text("当前只显示清晏图标。添加项目后可在菜单栏查看实时读数。")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Theme.rule, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                )
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(configuration.items.enumerated()), id: \.element.id) { index, item in
                        StatusItemsRow(
                            item: item, snapshot: state.snapshot,
                            canMoveUp: index > 0, canMoveDown: index + 1 < configuration.items.count,
                            update: update, move: move, remove: remove)
                    }
                }
                .motion(Motion.thumb, value: configuration.items.map(\.id))
            }
        }
        .onAppear { _ = StatusItemsConfiguration.load() }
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

    private func remove(_ id: UUID) {
        change { $0.items.removeAll { $0.id == id } }
    }
}

/// The menu bar as it will look: 清晏's icon followed by the configured readings, on a strip
/// that stands in for the menu bar itself.
private struct MenuBarPreview: View {
    let presentation: StatusItemsPresentation

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 6) {
            Text("预览")
                .font(.app(.caption).weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Image(systemName: "fanblades")
                .font(.system(size: 13 + Theme.fontIncrease))
                .accessibilityHidden(true)
            if !presentation.lines.isEmpty {
                Image(nsImage: StatusItemsRenderer.image(presentation))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(shape.fill(Color.primary.opacity(0.05)))
        .overlay(shape.strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("菜单栏预览")
        .accessibilityValue(
            presentation.accessibilityText.isEmpty
                ? String(localized: "仅图标") : presentation.accessibilityText)
    }
}

private struct StatusItemsRow: View {
    let item: StatusItemsConfiguration.Item
    let snapshot: HardwareSnapshot?
    let canMoveUp: Bool
    let canMoveDown: Bool
    let update: (StatusItemsConfiguration.Item) -> Void
    let move: (UUID, Int) -> Void
    let remove: (UUID) -> Void
    @State private var rawKey = ""

    private static let badgeSize: CGFloat = 26
    private static let detailInset: CGFloat = badgeSize + 10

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
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                SymbolBadge(item.kind.symbol, tint: Theme.ink, size: Self.badgeSize)
                Text(item.kind.title).font(.app(.callout).weight(.medium))
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Button { move(item.id, -1) } label: { arrow("chevron.up") }
                        .disabled(!canMoveUp)
                        .help("上移")
                        .accessibilityLabel(Text("上移 \(item.kind.title)"))
                    Button { move(item.id, 1) } label: { arrow("chevron.down") }
                        .disabled(!canMoveDown)
                        .help("下移")
                        .accessibilityLabel(Text("下移 \(item.kind.title)"))
                }
                .buttonStyle(QuietButtonStyle())
                RemoveButton(label: Text("删除 \(item.kind.title)")) { remove(item.id) }
            }
            if item.kind == .sensor {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("选择传感器", selection: Binding(
                        get: { item.sensorID },
                        set: { id in
                            var updated = item
                            updated.sensorID = id
                            update(updated)
                        }
                    )) {
                        Text("未选择").tag("")
                        if !item.sensorID.isEmpty && !sensors.contains(where: { $0.id == item.sensorID }) {
                            Text("\(item.sensorID)（暂不可读）").tag(item.sensorID)
                        }
                        ForEach(sensors) { sensor in
                            Text("\(sensor.name) · \(sensor.source)").tag(sensor.id)
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("SMC 原始温度键，如 TC0P", text: $rawKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.app(.body).monospaced())
                            .accessibilityLabel("SMC 原始温度键")
                            .onSubmit { applyRawKey() }
                            .frame(maxWidth: 300)
                        Button("应用") { applyRawKey() }
                            .buttonStyle(SoftButtonStyle())
                            .controlSize(.small)
                            .disabled(!validRawKey || item.sensorID == "smc:" + rawKey)
                    }
                    Text("也可输入以 T 开头的四字符 SMC 温度键；名称按原始键显示。")
                        .font(.app(.caption))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, Self.detailInset)
            }
            if item.kind == .fan {
                let fans = snapshot?.fanList.sorted { $0.id < $1.id } ?? []
                Picker("风扇", selection: Binding(
                    get: { item.fanID },
                    set: { id in
                        var updated = item
                        updated.fanID = id
                        update(updated)
                    }
                )) {
                    if !fans.contains(where: { $0.id == item.fanID }) {
                        Text("风扇 \(fanNumber(item.fanID))（暂不可读）").tag(item.fanID)
                    }
                    ForEach(fans) { fan in
                        Text("风扇 \(fanNumber(fan.id))").tag(fan.id)
                    }
                }
                .fixedSize()
                .padding(.leading, Self.detailInset)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 9)
        .background(shape.fill(Theme.panel))
        .overlay(shape.strokeBorder(Color.primary.opacity(0.05), lineWidth: 0.5))
        .onAppear { syncRawKey() }
        .onChange(of: item.sensorID) { _ in syncRawKey() }
    }

    private func arrow(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 11 + Theme.fontIncrease, weight: .semibold))
            .frame(width: 22, height: 22)
    }

    private func applyRawKey() {
        guard validRawKey else { return }
        var updated = item
        updated.sensorID = "smc:" + rawKey
        update(updated)
    }

    private func syncRawKey() {
        rawKey = item.sensorID.hasPrefix("smc:") ? String(item.sensorID.dropFirst(4)) : ""
    }

    private func fanNumber(_ id: Int) -> Int {
        id >= 0 && id < Int.max ? id + 1 : id
    }
}
