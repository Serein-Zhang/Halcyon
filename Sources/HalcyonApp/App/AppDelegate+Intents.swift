import Foundation
import HalcyonCore
import HalcyonPlatform

private enum IntentSelectionFailure: LocalizedError {
    case fanControlDisabled, busy, needsHelper, missingName, ambiguousName
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .fanControlDisabled: String(localized: "风扇控制已在清晏设置中关闭。")
        case .busy: String(localized: "风扇控制正在处理其他请求，请稍后再试。")
        case .needsHelper: String(localized: "请先在清晏中安装并启用后台助手。")
        case .missingName: String(localized: "找不到指定名称的预设或曲线。")
        case .ambiguousName: String(localized: "有多个同名预设或曲线，请先改用不同名称。")
        case .failed(let reason): reason
        }
    }
}

extension AppDelegate: IntentBridge {
    var snapshot: HardwareSnapshot? { state.snapshot }
    var dailyTools: DailyToolsCommands { dailyToolsCommands }

    func selectMode(_ selection: IntentFanMode, named name: String?) async throws {
        guard model.isEnabled(.fanControl) else { throw IntentSelectionFailure.fanControlDisabled }
        guard !state.isBusy else { throw IntentSelectionFailure.busy }
        guard state.installRequest == nil else { throw IntentSelectionFailure.needsHelper }
        let mode: FanMode
        switch selection {
        case .automatic: mode = .automatic
        case .balanced: mode = .boost(.balanced)
        case .strong: mode = .boost(.strong)
        case .full: mode = .boost(.full)
        case .preset, .curve:
            guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty
            else {
                throw IntentSelectionFailure.missingName
            }
            let matches: [UUID]
            if selection == .preset {
                matches = draft.presets.filter {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                }.map(\.id)
            } else {
                matches = state.curves.filter {
                    $0.name.caseInsensitiveCompare(name) == .orderedSame
                }.map(\.id)
            }
            guard !matches.isEmpty else { throw IntentSelectionFailure.missingName }
            guard matches.count == 1, let id = matches.first else {
                throw IntentSelectionFailure.ambiguousName
            }
            mode = selection == .preset ? .preset(id) : .curve(id)
        }
        await state.select(mode, presets: draft.presets)
        if state.installRequest != nil { throw IntentSelectionFailure.needsHelper }
        if let message = state.message { throw IntentSelectionFailure.failed(message) }
        guard state.mode == mode,
            mode == .automatic ? state.status == .automatic : state.status.isHalcyonControlling
        else {
            throw IntentSelectionFailure.failed(
                state.status.detail(presets: draft.presets, curves: state.curves))
        }
    }
}

