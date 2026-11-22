import Foundation
import MistCore
import SwiftUI

struct MonitorPanel: View {
    let snapshot: HardwareSnapshot?
    let controlMessage: String
    let allowsApply: Bool
    let allowsRestore: Bool
    let apply: ([Int: Int], String?) -> Void
    let restore: () -> Void
    let quit: () -> Void

    @State private var contentHeight: CGFloat = 432
    @State private var editorIsExpanded = false
    @State private var draftRPM: [Int: String] = [:]
    @State private var presetName = ""
    @State private var selectedPresetID: UUID? = nil
    @State private var presets: [FixedRPMPreset] = []
    @State private var presetReadFailed = false
    @State private var presetWriteFailed = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    Divider()
                    thermalReadings
                    fanReadings
                    Divider()
                    control
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                    contentHeight = min(height, 432)
                }
            }
            .frame(height: contentHeight)

            Divider()
            footer
        }
        .frame(width: 332)
        .onAppear(perform: loadPresets)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("听岚")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let snapshot {
                Text(verbatim: snapshot.model)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("等待读取机型")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var thermalReadings: some View {
        let temperature = snapshot?.temperature
        let reading = temperature?.celsius.isFinite == true ? temperature : nil
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("温度").font(.subheadline.weight(.semibold))
                    if let reading {
                        Text(verbatim: reading.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if let reading {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(reading.celsius, format: .number.precision(.fractionLength(1)))
                            .font(.system(size: 32, weight: .semibold))
                            .monospacedDigit()
                        Text("°C").foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityElement(children: .combine)
                } else {
                    Text(snapshot == nil ? "等待读取" : "不可用")
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("系统热压力")
                Spacer()
                Text(pressureLabel).foregroundStyle(.secondary)
            }
        }
    }

    private var pressureLabel: LocalizedStringKey {
        switch snapshot?.pressure {
        case .nominal: "正常"
        case .fair: "轻度"
        case .serious: "严重"
        case .critical: "危急"
        case .unknown: "未知"
        case nil: "等待读取"
        }
    }

    private var fanReadings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("风扇实际转速").font(.subheadline.weight(.semibold))
            switch snapshot?.fans {
            case .unsupported: Text("不支持风扇监测").foregroundStyle(.secondary)
            case .unavailable: Text("风扇读数不可用").foregroundStyle(.secondary)
            case .fanless: Text("此机型没有风扇").foregroundStyle(.secondary)
            case .available(let fans) where !fans.isEmpty:
                ForEach(fans) { fan in
                    HStack(alignment: .firstTextBaseline) {
                        Text("风扇 \(fan.id + 1)")
                        Spacer()
                        if let rpm = fan.rpm, rpm.isFinite, rpm >= 0 {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                if rpm == 0 {
                                    Text("0")
                                } else if rpm < 0.01 {
                                    Text("<0.01")
                                } else {
                                    Text(rpm, format: .number.precision(.fractionLength(0...2)))
                                }
                                Text("RPM").font(.caption).foregroundStyle(.secondary)
                            }
                            .monospacedDigit()
                        } else {
                            Text("不可用").foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            case .available: Text("风扇读数不可用").foregroundStyle(.secondary)
            case nil: Text("等待读取").foregroundStyle(.secondary)
            }
        }
    }

    private var control: some View {
        let fans = currentFans
        return VStack(alignment: .leading, spacing: 8) {
            Text("风扇控制").font(.subheadline.weight(.semibold))
            if !controlMessage.isEmpty {
                Text(verbatim: controlMessage)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !allowsApply {
                Text("当前无法申请固定转速").foregroundStyle(.secondary)
            }
            if !fans.isEmpty || !presets.isEmpty || presetReadFailed {
                DisclosureGroup("固定转速与预设", isExpanded: $editorIsExpanded) {
                    if editorIsExpanded {
                        editor(fans: fans).padding(.top, 8)
                    }
                }
            }
        }
    }

    private func editor(fans: [FanReading]) -> some View {
        let preset = selectedPreset
        let fitsCurrentFans = preset.map { matchesFans($0, fans: fans) } ?? true
        let validDraft =
            !fans.isEmpty && fitsCurrentFans && fans.allSatisfy { validatedRPM(for: $0) != nil }
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicateName =
            !name.isEmpty
            && presets.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("预设", selection: Binding(get: { selectedPresetID }, set: { selectPreset($0) })) {
                    Text("手动输入").tag(nil as UUID?)
                    ForEach(presets) { preset in
                        Text(verbatim: preset.name).tag(Optional(preset.id))
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)

                Button("删除预设", role: .destructive) {
                    guard let preset = selectedPreset else { return }
                    if writePresets(presets.filter { $0.id != preset.id }) {
                        selectPreset(nil)
                    }
                }
                .disabled(preset == nil || presetReadFailed)
            }

            if presetReadFailed {
                Text("无法读取已保存的预设，未覆盖原有数据").font(.caption).foregroundStyle(.secondary)
            } else if presetWriteFailed {
                Text("无法更新已保存的预设").font(.caption).foregroundStyle(.secondary)
            }

            if fans.isEmpty {
                Text("当前没有可设置的风扇").foregroundStyle(.secondary)
            } else {
                if !fitsCurrentFans {
                    Text("此预设与当前风扇不匹配。请改用手动输入")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(fans) { fan in
                    targetField(for: fan)
                }
                HStack(spacing: 8) {
                    TextField("新预设名称", text: $presetName)
                        .textFieldStyle(.roundedBorder)
                    Button("保存预设") { savePreset(name: name, fans: fans) }
                        .disabled(!validDraft || name.isEmpty || duplicateName || presetReadFailed)
                }
                if duplicateName {
                    Text("已有同名预设").font(.caption).foregroundStyle(.secondary)
                }
                Text("选择或保存预设不会更改风扇转速")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("应用固定转速…") {
                    guard allowsApply, let targets = validatedTargets(for: fans) else { return }
                    apply(targets, selectedPreset?.name)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!allowsApply || !validDraft)
            }
        }
        .controlSize(.small)
    }

    private func targetField(for fan: FanReading) -> some View {
        let range = integerRange(for: fan)
        let text = draftRPM[fan.id] ?? ""
        let invalid = !text.isEmpty && range != nil && validatedRPM(for: fan) == nil
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("风扇 \(fan.id + 1) 目标转速")
                if let range {
                    Text("\(range.lowerBound.formatted())–\(range.upperBound.formatted()) RPM")
                        .monospacedDigit()
                } else {
                    Text("支持范围不可用")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                TextField(
                    "RPM",
                    text: Binding(
                        get: { draftRPM[fan.id] ?? "" },
                        set: { text in
                            draftRPM[fan.id] = text
                            selectedPresetID = nil
                        }
                    )
                )
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 88)
                .disabled(range == nil)
                .accessibilityLabel("风扇 \(fan.id + 1) 的目标转速，单位 RPM")
                .accessibilityHint(
                    Text(
                        verbatim: range.map {
                            "请输入 \($0.lowerBound) 至 \($0.upperBound) 的整数"
                        } ?? "支持范围不可用"))
                if invalid {
                    Text("请输入范围内的整数").font(.caption).foregroundStyle(.red)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("恢复系统自动控制") {
                guard allowsRestore else { return }
                restore()
            }
            .disabled(!allowsRestore)
            Spacer()
            Button("退出听岚", action: quit)
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var currentFans: [FanReading] {
        guard let snapshot, case .available(let fans) = snapshot.fans else { return [] }
        return fans
    }

    private var selectedPreset: FixedRPMPreset? {
        guard let id = selectedPresetID else { return nil }
        return presets.first { $0.id == id }
    }

    private func matchesFans(_ preset: FixedRPMPreset, fans: [FanReading]) -> Bool {
        preset.targets.count == fans.count && fans.allSatisfy { preset.targets[$0.id] != nil }
    }

    private func integerRange(for fan: FanReading) -> ClosedRange<Int>? {
        guard let minimum = fan.minimumRPM, let maximum = fan.maximumRPM,
            minimum >= 0,
            let lower = Int(exactly: minimum.rounded(.up)),
            let upper = Int(exactly: maximum.rounded(.down)), lower <= upper
        else { return nil }
        return lower...upper
    }

    private func validatedRPM(for fan: FanReading) -> Int? {
        guard let text = draftRPM[fan.id],
            let rpm = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)),
            let range = integerRange(for: fan), range.contains(rpm)
        else { return nil }
        return rpm
    }

    private func validatedTargets(for fans: [FanReading]) -> [Int: Int]? {
        guard !fans.isEmpty, selectedPreset.map({ matchesFans($0, fans: fans) }) ?? true else {
            return nil
        }
        var targets: [Int: Int] = [:]
        targets.reserveCapacity(fans.count)
        for fan in fans {
            guard let rpm = validatedRPM(for: fan), targets.updateValue(rpm, forKey: fan.id) == nil
            else { return nil }
        }
        return targets
    }

    private func selectPreset(_ id: UUID?) {
        selectedPresetID = id
        if let preset = selectedPreset {
            draftRPM = preset.targets.mapValues { String($0) }
        }
    }

    private func savePreset(name: String, fans: [FanReading]) {
        guard !name.isEmpty,
            !presets.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }),
            let targets = validatedTargets(for: fans)
        else { return }
        let preset = FixedRPMPreset(id: UUID(), name: name, targets: targets)
        guard writePresets(presets + [preset]) else { return }
        selectPreset(preset.id)
        presetName = ""
    }

    private func loadPresets() {
        guard let data = UserDefaults.standard.data(forKey: FixedRPMPreset.storageKey) else {
            return
        }
        do {
            presets = try JSONDecoder().decode([FixedRPMPreset].self, from: data)
            presetReadFailed = false
            if selectedPreset == nil { selectedPresetID = nil }
        } catch {
            presetReadFailed = true
        }
    }

    private func writePresets(_ updated: [FixedRPMPreset]) -> Bool {
        guard !presetReadFailed else { return false }
        do {
            let data = try JSONEncoder().encode(updated)
            UserDefaults.standard.set(data, forKey: FixedRPMPreset.storageKey)
            presets = updated
            presetWriteFailed = false
            return true
        } catch {
            presetWriteFailed = true
            return false
        }
    }
}

private struct FixedRPMPreset: Codable, Identifiable {
    static let storageKey = "mistwhisper.fixedRPMPresets.v1"
    let id: UUID
    let name: String
    let targets: [Int: Int]
}
