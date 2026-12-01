import Foundation

/// Formats a remaining time without displaying zero-valued units.
package enum DailyToolsCountdownFormatter {
    package static func label(seconds: Int) -> String {
        guard seconds > 0 else { return String(localized: "正在确认恢复") }

        let hours = seconds / 3_600
        let minutes = seconds % 3_600 / 60
        let remainder = seconds % 60
        return switch (hours > 0, minutes > 0, remainder > 0) {
        case (true, true, true):
            String(localized: "剩余 \(hours) 小时 \(minutes) 分 \(remainder) 秒")
        case (true, true, false):
            String(localized: "剩余 \(hours) 小时 \(minutes) 分")
        case (true, false, true):
            String(localized: "剩余 \(hours) 小时 \(remainder) 秒")
        case (true, false, false):
            String(localized: "剩余 \(hours) 小时")
        case (false, true, true):
            String(localized: "剩余 \(minutes) 分 \(remainder) 秒")
        case (false, true, false):
            String(localized: "剩余 \(minutes) 分")
        case (false, false, true):
            String(localized: "剩余 \(remainder) 秒")
        case (false, false, false):
            String(localized: "正在确认恢复")
        }
    }
}
