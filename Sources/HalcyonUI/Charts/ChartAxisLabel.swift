import Foundation

enum ChartAxisLabel {
    static func compact(_ formatted: String) -> String {
        // Keep caller-selected units and locale; strip only an all-zero decimal fraction.
        let separator = NSLocale.current.decimalSeparator ?? "."
        return formatted.replacingOccurrences(
            of: NSRegularExpression.escapedPattern(for: separator) + "0+(?![0-9])",
            with: "", options: .regularExpression)
    }
}
