import Foundation
import HalcyonPlatform

/// A part of Halcyon that can be turned off in Settings › Modules. A module that is off is hidden
/// from the sidebar, Overview, the menu-bar panel and the View menu, and data read only for it is
/// no longer sampled.
package enum AppModule: String, CaseIterable, Identifiable, Hashable, Sendable {
    case performance, sensors, batteryPower, fanControl, sweep = "spaceLens", dailyTools, extensions

    package var id: Self { self }

    /// What the module covers, under its switch in Settings.
    package var settingsDetail: String {
        switch self {
        case .performance: String(localized: "CPU、内存、GPU、磁盘与网络")
        case .sensors: String(localized: "温度传感器列表、收藏与原始 SMC 键")
        case .batteryPower: String(localized: "整机功耗、适配器与电池")
        case .fanControl: String(localized: "风扇模式、预设、曲线与自动规则")
        case .sweep: String(localized: "磁盘空间扫描、按大小浏览目录与受保护标记")
        case .dailyTools: String(localized: "保持唤醒、临时隐藏桌面图标与一次性系统动作")
        case .extensions: String(localized: "运行你编写的扩展程序，在「扩展」页与菜单栏面板显示结果")
        }
    }

    /// Hardware read for this module's own pages and cards.
    var samplingGroups: SamplingGroups {
        switch self {
        case .performance: [.systemMetrics]
        case .sensors: [.auxiliarySensors]
        case .batteryPower: [.smcPower, .battery]
        case .fanControl: [.fans]
        case .sweep, .dailyTools, .extensions: []
        }
    }
}

/// What one sample reads besides the values that are always read (see `SamplingGroups`).
package enum SamplingPlan {
    /// The groups of every module that is on, plus what menu-bar items and alerts still show or
    /// watch. `fanControl` holds the groups that curves and automation rules read; it counts only
    /// while Fan Control is on, because neither runs while it is off.
    package static func groups(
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
