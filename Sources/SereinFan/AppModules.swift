import Foundation
import MistCore

/// A part of Halcyon that can be turned off in Settings › Modules. A module that is off is hidden
/// from the sidebar, Overview, the menu-bar panel and the View menu, and data read only for it is
/// no longer sampled.
enum AppModule: String, CaseIterable, Identifiable, Hashable, Sendable {
    case performance, sensors, batteryPower, fanControl, spaceLens, dailyTools

    var id: Self { self }

    var page: SidebarPage {
        switch self {
        case .performance: .performance
        case .sensors: .sensors
        case .batteryPower: .batteryPower
        case .fanControl: .fanControl
        case .spaceLens: .spaceLens
        case .dailyTools: .dailyTools
        }
    }

    var title: String { page.title }
    var symbol: String { page.symbol }

    /// What the module covers, under its switch in Settings.
    var settingsDetail: String {
        switch self {
        case .performance: String(localized: "CPU、内存、GPU、磁盘与网络")
        case .sensors: String(localized: "温度传感器列表、收藏与原始 SMC 键")
        case .batteryPower: String(localized: "整机功耗、适配器与电池")
        case .fanControl: String(localized: "风扇模式、预设、曲线与自动规则")
        case .spaceLens, .dailyTools: String(localized: "开发中")
        }
    }

    /// Hardware read for this module's own pages and cards.
    var samplingGroups: SamplingGroups {
        switch self {
        case .performance: [.systemMetrics]
        case .sensors: [.auxiliarySensors]
        case .batteryPower: [.smcPower, .battery]
        case .fanControl: [.fans]
        case .spaceLens, .dailyTools: []
        }
    }
}

/// What one sample reads besides the values that are always read (see `SamplingGroups`).
enum SamplingPlan {
    /// The groups of every module that is on, plus what menu-bar items and alerts still show or
    /// watch. `fanControl` holds the groups that curves and automation rules read; it counts only
    /// while Fan Control is on, because neither runs while it is off.
    static func groups(
        modules: Set<AppModule>, settings: AppSettings, statusItems: StatusItemsConfiguration,
        fanControl: SamplingGroups
    ) -> SamplingGroups {
        var groups: SamplingGroups = []
        for module in modules { groups.formUnion(module.samplingGroups) }
        if modules.contains(.fanControl) { groups.formUnion(fanControl) }
        groups.formUnion(statusItems.samplingGroups)
        groups.formUnion(settings.alertSamplingGroups)
        return groups
    }
}
