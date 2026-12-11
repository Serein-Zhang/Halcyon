import AppKit
import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

enum ExtensionPresentation {
    static let fallbackSymbol = "puzzlepiece.extension"
    static let guideURL = URL(string: "https://github.com/Serein-Zhang/Halcyon/blob/main/docs/development/EXTENSIONS.md")!

    static func symbol(named name: String?) -> String {
        guard let name,
            NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        else {
            return fallbackSymbol
        }
        return name
    }

    static func displayName(of candidate: ExtensionCandidate) -> String {
        candidate.definition?.manifest.name ?? candidate.declaredID ?? candidate.source.lastPathComponent
    }

    static func valueText(_ value: ExtensionOutputValue, locale: Locale = .current) -> String? {
        switch value {
        case .unknown:
            return nil
        case .string(let text):
            return text
        case .number(let number):
            return number.formatted(
                .number.grouping(.automatic).precision(.fractionLength(0...2)).locale(locale))
        }
    }

    static func meterFraction(_ value: ExtensionOutputValue) -> Double? {
        guard case .number(let fraction) = value, (0...1).contains(fraction) else { return nil }
        return fraction
    }

    static func percentText(_ fraction: Double?) -> String? {
        fraction?.formatted(.percent.precision(.fractionLength(0)).locale(.current))
    }

    static func dotColor(for status: ExtensionOutputStatus?) -> Color? {
        guard let status else { return nil }
        switch status {
        case .ok:
            return nil
        case .warn:
            return DesignTokens.Colors.statusAttention
        case .bad:
            return DesignTokens.Colors.statusCritical
        case .unknown:
            return nil
        }
    }

    static func valueColor(for status: ExtensionOutputStatus?) -> Color {
        switch status {
        case .warn:
            return DesignTokens.Colors.statusAttention
        case .bad:
            return DesignTokens.Colors.statusCritical
        case .ok, .unknown, nil:
            return DesignTokens.Colors.textPrimary
        }
    }

    static func intervalText(seconds: Int) -> String {
        if seconds == 0 {
            return String(localized: "仅手动运行")
        }
        if seconds >= 3600, seconds.isMultiple(of: 3600) {
            let hours = seconds / 3600
            return String(localized: "每 \(hours) 小时", locale: SweepFormat.pluralLocale())
        }
        if seconds >= 60, seconds.isMultiple(of: 60) {
            let minutes = seconds / 60
            return String(localized: "每 \(minutes) 分钟", locale: SweepFormat.pluralLocale())
        }
        return String(localized: "每 \(seconds) 秒", locale: SweepFormat.pluralLocale())
    }

    static func durationText(_ seconds: TimeInterval) -> String {
        if seconds < 0.1 {
            return String(localized: "不到 0.1 秒")
        }
        if seconds < 10 {
            let formatted = seconds.formatted(.number.precision(.fractionLength(1)))
            return String(localized: "\(formatted) 秒")
        }
        let formatted = seconds.formatted(.number.precision(.fractionLength(0)))
        return String(localized: "\(formatted) 秒")
    }

    static func timeText(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(
            calendar.isDate(date, inSameDayAs: now) ? "jm" : "MMMd jm")
        return formatter.string(from: date)
    }

    static func skippedText(_ count: Int) -> String {
        String(localized: "跳过 \(count) 项", locale: SweepFormat.pluralLocale())
    }

    static func issueText(_ issue: ExtensionValidationIssue) -> String {
        String(localized: "\(issue.field)：\(issue.reason)")
    }

    static func statusLine(for record: ExtensionRecord) -> ExtensionStatusLine {
        switch record.state {
        case .invalid(let issues):
            return ExtensionStatusLine(
                tone: .critical,
                title: String(localized: "无法载入"),
                detail: String(localized: "\(issues.count) 处问题", locale: SweepFormat.pluralLocale()))
        case .untrusted:
            return ExtensionStatusLine(
                tone: .attention,
                title: String(localized: "尚未信任"),
                detail: String(localized: "确认信任后才会运行"))
        case .changed:
            return ExtensionStatusLine(
                tone: .attention,
                title: String(localized: "内容已改动"),
                detail: String(localized: "已暂停运行，重新信任后恢复原先的启用状态"))
        case .disabled:
            return ExtensionStatusLine(tone: .neutral, title: String(localized: "已停用"), detail: nil)
        case .enabled(.idle):
            let detail = record.candidate.definition?.manifest.interval == 0
                ? String(localized: "只在手动运行时运行")
                : String(localized: "等待下一次运行")
            return ExtensionStatusLine(tone: .neutral, title: String(localized: "已启用"), detail: detail)
        case .enabled(.running):
            return ExtensionStatusLine(tone: .running, title: String(localized: "正在运行"), detail: nil)
        case .enabled(.succeeded(_, at: let date, duration: let duration)):
            return ExtensionStatusLine(
                tone: .neutral,
                title: String(localized: "已启用"),
                detail: String(localized: "上次运行 \(timeText(date)) · 耗时 \(durationText(duration))"))
        case .enabled(.failed(_, at: let date)):
            return ExtensionStatusLine(
                tone: .critical,
                title: String(localized: "运行失败"),
                detail: timeText(date))
        }
    }
}

struct ExtensionStatusLine: Equatable {
    enum Tone: Equatable { case neutral, running, attention, critical }
    let tone: Tone
    let title: String
    let detail: String?
}
