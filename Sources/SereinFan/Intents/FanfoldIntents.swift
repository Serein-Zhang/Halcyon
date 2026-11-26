import AppIntents
import Foundation

#if !APP_STORE
enum IntentFanMode: String, AppEnum {
    case automatic, balanced, strong, full, preset, curve

    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("风扇模式", table: "FanfoldIntents"))
    static let caseDisplayRepresentations: [IntentFanMode: DisplayRepresentation] = [
        .automatic: DisplayRepresentation(title: LocalizedStringResource("系统自动", table: "FanfoldIntents")),
        .balanced: DisplayRepresentation(title: LocalizedStringResource("均衡", table: "FanfoldIntents")),
        .strong: DisplayRepresentation(title: LocalizedStringResource("强劲", table: "FanfoldIntents")),
        .full: DisplayRepresentation(title: LocalizedStringResource("全速", table: "FanfoldIntents")),
        .preset: DisplayRepresentation(title: LocalizedStringResource("按名称选择预设", table: "FanfoldIntents")),
        .curve: DisplayRepresentation(title: LocalizedStringResource("按名称选择曲线", table: "FanfoldIntents")),
    ]
}

struct SetFanModeIntent: AppIntent {
    static let title = LocalizedStringResource("设置风扇模式", table: "FanfoldIntents")
    static let description = IntentDescription(
        LocalizedStringResource("切换到自动、均衡、强劲、全速或按名称选择预设或曲线。", table: "FanfoldIntents"))
    static let openAppWhenRun = true

    @Parameter(title: LocalizedStringResource("模式", table: "FanfoldIntents")) var mode: IntentFanMode
    @Parameter(title: LocalizedStringResource("预设或曲线名称", table: "FanfoldIntents"),
               description: LocalizedStringResource("仅在按名称选择预设或曲线时填写。", table: "FanfoldIntents"))
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("设置风扇模式为 \(\.$mode)", table: "FanfoldIntents")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let bridge = IntentBridgeRegistry.bridge else { throw FanfoldIntentError.appNotReady }
        try await bridge.selectMode(mode, named: name)
        return .result()
    }
}
#endif

struct GetChipTemperatureIntent: AppIntent {
    static let title = LocalizedStringResource("获取芯片温度", table: "FanfoldIntents")
    static let description = IntentDescription(
        LocalizedStringResource("获取最新采样的芯片温度，单位为摄氏度。", table: "FanfoldIntents"))
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> {
        guard let bridge = IntentBridgeRegistry.bridge else { throw FanfoldIntentError.appNotReady }
        guard let temperature = bridge.snapshot?.temperature?.celsius, temperature.isFinite else {
            throw FanfoldIntentError.temperatureUnavailable
        }
        return .result(value: temperature)
    }
}

struct GetFanSpeedsIntent: AppIntent {
    static let title = LocalizedStringResource("获取风扇转速", table: "FanfoldIntents")
    static let description = IntentDescription(
        LocalizedStringResource("按风扇编号顺序获取最新实测转速，单位为 RPM。", table: "FanfoldIntents"))
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[Double]> {
        guard let bridge = IntentBridgeRegistry.bridge else { throw FanfoldIntentError.appNotReady }
        guard let snapshot = bridge.snapshot, case .available(let fans) = snapshot.fans,
            !fans.isEmpty else { throw FanfoldIntentError.fansUnavailable }
        let speeds = fans.sorted { $0.id < $1.id }.compactMap(\.rpm)
        guard speeds.count == fans.count, speeds.allSatisfy(\.isFinite) else {
            throw FanfoldIntentError.fansUnavailable
        }
        return .result(value: speeds)
    }
}

struct FanfoldShortcuts: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        #if !APP_STORE
        AppShortcut(
            intent: SetFanModeIntent(),
            phrases: ["用 \(.applicationName) 设置风扇模式", "Set fan mode with \(.applicationName)"],
            shortTitle: LocalizedStringResource("设置风扇模式", table: "FanfoldIntents"), systemImageName: "fanblades")
        #endif
        AppShortcut(
            intent: GetChipTemperatureIntent(),
            phrases: ["用 \(.applicationName) 获取芯片温度", "Get chip temperature with \(.applicationName)"],
            shortTitle: LocalizedStringResource("芯片温度", table: "FanfoldIntents"), systemImageName: "thermometer.medium")
        AppShortcut(
            intent: GetFanSpeedsIntent(),
            phrases: ["用 \(.applicationName) 获取风扇转速", "Get fan speed with \(.applicationName)"],
            shortTitle: LocalizedStringResource("风扇转速", table: "FanfoldIntents"), systemImageName: "fanblades")
    }
}
