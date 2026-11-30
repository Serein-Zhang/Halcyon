import Foundation
import HalcyonPlatform

/// Registered by the running app. Implementations must use PanelState's normal control path,
/// including helper availability, machine support and Pro-access checks.
@MainActor
protocol IntentBridge: AnyObject {
    var snapshot: HardwareSnapshot? { get }
    /// Resolve a preset/curve name without ambiguity, then await the actual selection. Throw if the
    /// request is refused, needs installation or is otherwise not confirmed by PanelState.
    func selectMode(_ mode: IntentFanMode, named: String?) async throws
}

@MainActor
enum IntentBridgeRegistry {
    /// Keep a strong reference: the bridge and its PanelState live for the app's lifetime.
    static var bridge: (any IntentBridge)?
}

enum HalcyonIntentError: LocalizedError {
    case appNotReady
    case temperatureUnavailable
    case fansUnavailable

    var errorDescription: String? {
        switch self {
        case .appNotReady: String(localized: "清晏尚未准备好，请先打开应用并等待采样。", table: "HalcyonIntents")
        case .temperatureUnavailable: String(localized: "当前无法读取芯片温度。", table: "HalcyonIntents")
        case .fansUnavailable: String(localized: "当前无法读取所有风扇的转速。", table: "HalcyonIntents")
        }
    }
}
