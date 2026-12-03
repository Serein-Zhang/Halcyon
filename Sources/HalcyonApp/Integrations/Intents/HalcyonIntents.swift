import AppIntents
import Foundation
import HalcyonCore

enum IntentFanMode: String, AppEnum {
    case automatic, balanced, strong, full, preset, curve

    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("风扇模式", table: "HalcyonIntents"))
    static let caseDisplayRepresentations: [IntentFanMode: DisplayRepresentation] = [
        .automatic: DisplayRepresentation(title: LocalizedStringResource("系统自动", table: "HalcyonIntents")),
        .balanced: DisplayRepresentation(title: LocalizedStringResource("均衡", table: "HalcyonIntents")),
        .strong: DisplayRepresentation(title: LocalizedStringResource("强劲", table: "HalcyonIntents")),
        .full: DisplayRepresentation(title: LocalizedStringResource("全速", table: "HalcyonIntents")),
        .preset: DisplayRepresentation(title: LocalizedStringResource("按名称选择预设", table: "HalcyonIntents")),
        .curve: DisplayRepresentation(title: LocalizedStringResource("按名称选择曲线", table: "HalcyonIntents")),
    ]
}

struct SetFanModeIntent: AppIntent {
    static let title = LocalizedStringResource("设置风扇模式", table: "HalcyonIntents")
    static let description = IntentDescription(
        LocalizedStringResource("切换到自动、均衡、强劲、全速或按名称选择预设或曲线。", table: "HalcyonIntents"))
    static let openAppWhenRun = true

    @Parameter(title: LocalizedStringResource("模式", table: "HalcyonIntents")) var mode: IntentFanMode
    @Parameter(title: LocalizedStringResource("预设或曲线名称", table: "HalcyonIntents"),
               description: LocalizedStringResource("仅在按名称选择预设或曲线时填写。", table: "HalcyonIntents"))
    var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("设置风扇模式为 \(\.$mode)", table: "HalcyonIntents")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let bridge = IntentBridgeRegistry.bridge else { throw HalcyonIntentError.appNotReady }
        try await bridge.selectMode(mode, named: name)
        return .result()
    }
}

struct GetChipTemperatureIntent: AppIntent {
    static let title = LocalizedStringResource("获取主温度", table: "HalcyonIntents")
    static let description = IntentDescription(
        LocalizedStringResource("获取设置中所选温度来源的最新读数，单位为摄氏度。", table: "HalcyonIntents"))
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        guard let bridge = IntentBridgeRegistry.bridge else { throw HalcyonIntentError.appNotReady }
        guard let snapshot = bridge.snapshot, let temperature = snapshot.primaryTemperature?.celsius,
            temperature.isFinite
        else { throw HalcyonIntentError.temperatureUnavailable }
        let reading = temperature.formatted(.number.precision(.fractionLength(0...1)))
        let source = snapshot.primaryTemperatureSource.title
        return .result(
            value: temperature,
            dialog: IntentDialog(LocalizedStringResource("主温度：\(reading) °C（\(source)）", table: "HalcyonIntents")))
    }
}

struct GetFanSpeedsIntent: AppIntent {
    static let title = LocalizedStringResource("获取风扇转速", table: "HalcyonIntents")
    static let description = IntentDescription(
        LocalizedStringResource("按风扇编号顺序获取最新实测转速，单位为 RPM。", table: "HalcyonIntents"))
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[Double]> {
        guard let bridge = IntentBridgeRegistry.bridge else { throw HalcyonIntentError.appNotReady }
        guard let snapshot = bridge.snapshot, case .available(let fans) = snapshot.fans,
            !fans.isEmpty else { throw HalcyonIntentError.fansUnavailable }
        let speeds = fans.sorted { $0.id < $1.id }.compactMap(\.rpm)
        guard speeds.count == fans.count, speeds.allSatisfy(\.isFinite) else {
            throw HalcyonIntentError.fansUnavailable
        }
        return .result(value: speeds)
    }
}

enum IntentKeepAwakeMode: String, AppEnum {
    case system, display

    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: LocalizedStringResource("保持唤醒模式", table: "HalcyonIntents"))
    static let caseDisplayRepresentations: [IntentKeepAwakeMode: DisplayRepresentation] = [
        .system: DisplayRepresentation(title: LocalizedStringResource("仅系统", table: "HalcyonIntents")),
        .display: DisplayRepresentation(title: LocalizedStringResource("系统与显示器", table: "HalcyonIntents")),
    ]

    var keepAwakeMode: KeepAwakeMode {
        switch self {
        case .system: .system
        case .display: .display
        }
    }
}

struct StartKeepAwakeIntent: AppIntent {
    static let title = LocalizedStringResource("开始保持唤醒", table: "HalcyonIntents")
    static let description = IntentDescription(
        LocalizedStringResource("让系统或系统与显示器保持唤醒。", table: "HalcyonIntents"))
    static let openAppWhenRun = true

    @Parameter(title: LocalizedStringResource("模式", table: "HalcyonIntents"), default: .system)
    var mode: IntentKeepAwakeMode
    @Parameter(title: LocalizedStringResource("持续时间（分钟）", table: "HalcyonIntents"),
               description: LocalizedStringResource("填写正整数分钟，留空表示不限时。", table: "HalcyonIntents"))
    var minutes: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("开始保持唤醒：\(\.$mode)", table: "HalcyonIntents") {
            \.$minutes
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let bridge = IntentBridgeRegistry.bridge else { throw HalcyonIntentError.appNotReady }
        try await bridge.dailyTools.startKeepAwake(mode.keepAwakeMode, minutes: minutes)
        return .result()
    }
}

struct StopKeepAwakeIntent: AppIntent {
    static let title = LocalizedStringResource("停止保持唤醒", table: "HalcyonIntents")
    static let description = IntentDescription(
        LocalizedStringResource("结束清晏的保持唤醒，让睡眠恢复由系统管理。", table: "HalcyonIntents"))
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let bridge = IntentBridgeRegistry.bridge else { throw HalcyonIntentError.appNotReady }
        try await bridge.dailyTools.stopKeepAwake()
        return .result()
    }
}

struct GetKeepAwakeStatusIntent: AppIntent {
    static let title = LocalizedStringResource("获取保持唤醒状态", table: "HalcyonIntents")
    static let description = IntentDescription(
        LocalizedStringResource("检查清晏是否正在保持唤醒。", table: "HalcyonIntents"))
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        guard let bridge = IntentBridgeRegistry.bridge else { throw HalcyonIntentError.appNotReady }
        return .result(value: try await bridge.dailyTools.isKeepingAwake())
    }
}

struct HalcyonShortcuts: AppShortcutsProvider {
    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SetFanModeIntent(),
            phrases: ["用 \(.applicationName) 设置风扇模式", "Set fan mode with \(.applicationName)"],
            shortTitle: LocalizedStringResource("设置风扇模式", table: "HalcyonIntents"), systemImageName: "fanblades")
        AppShortcut(
            intent: GetChipTemperatureIntent(),
            phrases: ["用 \(.applicationName) 获取主温度", "Get primary temperature with \(.applicationName)"],
            shortTitle: LocalizedStringResource("主温度", table: "HalcyonIntents"), systemImageName: "thermometer.medium")
        AppShortcut(
            intent: GetFanSpeedsIntent(),
            phrases: ["用 \(.applicationName) 获取风扇转速", "Get fan speed with \(.applicationName)"],
            shortTitle: LocalizedStringResource("风扇转速", table: "HalcyonIntents"), systemImageName: "fanblades")
        AppShortcut(
            intent: StartKeepAwakeIntent(),
            phrases: ["用 \(.applicationName) 开始保持唤醒", "Start Keep Awake with \(.applicationName)"],
            shortTitle: LocalizedStringResource("开始保持唤醒", table: "HalcyonIntents"), systemImageName: "cup.and.saucer")
        AppShortcut(
            intent: StopKeepAwakeIntent(),
            phrases: ["用 \(.applicationName) 停止保持唤醒", "Stop Keep Awake with \(.applicationName)"],
            shortTitle: LocalizedStringResource("停止保持唤醒", table: "HalcyonIntents"), systemImageName: "cup.and.saucer")
        AppShortcut(
            intent: GetKeepAwakeStatusIntent(),
            phrases: ["用 \(.applicationName) 获取保持唤醒状态", "Get Keep Awake status with \(.applicationName)"],
            shortTitle: LocalizedStringResource("保持唤醒状态", table: "HalcyonIntents"), systemImageName: "cup.and.saucer")
    }
}
