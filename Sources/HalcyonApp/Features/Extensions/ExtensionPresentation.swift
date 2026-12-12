import AppKit
import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

enum ExtensionFilter: Hashable, CaseIterable, Sendable {
    case all
    case attention
    case enabled
    case disabled
}

struct ExtensionOverview: Equatable {
    var total = 0
    var enabled = 0
    var disabled = 0
    var attention = 0
    var running = 0
    var queued = 0
    var nextRunAt: Date?

    init(records: [ExtensionRecord]) {
        var enabled = 0
        var disabled = 0
        var attention = 0
        var running = 0
        var queued = 0
        var nextRunAt: Date?

        for record in records {
            switch record.state {
            case .enabled(let runState):
                enabled += 1
                if case .running = runState {
                    running += 1
                }
                if record.activity.isQueued {
                    queued += 1
                }
                if let scheduled = record.activity.nextRunAt,
                    nextRunAt.map({ scheduled < $0 }) ?? true
                {
                    nextRunAt = scheduled
                }
            case .disabled:
                disabled += 1
            case .invalid, .untrusted, .changed:
                break
            }

            if ExtensionPresentation.needsAttention(record) {
                attention += 1
            }
        }

        self.total = records.count
        self.enabled = enabled
        self.disabled = disabled
        self.attention = attention
        self.running = running
        self.queued = queued
        self.nextRunAt = nextRunAt
    }

    func count(for filter: ExtensionFilter) -> Int {
        switch filter {
        case .all: total
        case .attention: attention
        case .enabled: enabled
        case .disabled: disabled
        }
    }
}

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

    static func needsAttention(_ record: ExtensionRecord) -> Bool {
        switch record.state {
        case .invalid, .untrusted, .changed, .enabled(.failed):
            true
        case .disabled, .enabled(.idle), .enabled(.running), .enabled(.succeeded):
            false
        }
    }

    static func matches(_ record: ExtensionRecord, filter: ExtensionFilter) -> Bool {
        switch filter {
        case .all:
            true
        case .attention:
            needsAttention(record)
        case .enabled:
            if case .enabled = record.state { true } else { false }
        case .disabled:
            if case .disabled = record.state { true } else { false }
        }
    }

    static func matches(_ record: ExtensionRecord, query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }

        let definition = record.candidate.definition
        let fields = [
            displayName(of: record.candidate),
            record.candidate.declaredID,
            record.candidate.source.lastPathComponent,
            definition?.manifest.author,
            definition?.manifest.description,
        ].compactMap { $0 }

        return words.allSatisfy { word in
            let term = String(word)
            return fields.contains { $0.localizedStandardContains(term) }
        }
    }

    static func visibleRecords(
        _ records: [ExtensionRecord], filter: ExtensionFilter, query: String
    ) -> [ExtensionRecord] {
        records.filter { matches($0, filter: filter) && matches($0, query: query) }
    }

    static func filterTitle(_ filter: ExtensionFilter, count: Int) -> String {
        let locale = SweepFormat.pluralLocale()
        return switch filter {
        case .all:
            String(localized: "全部 \(count)", locale: locale)
        case .attention:
            String(localized: "需要处理 \(count)", locale: locale)
        case .enabled:
            String(localized: "已启用 \(count)", locale: locale)
        case .disabled:
            String(localized: "已停用 \(count)", locale: locale)
        }
    }

    static func overviewText(_ overview: ExtensionOverview, now: Date = .now) -> String? {
        var parts: [String] = []
        let locale = SweepFormat.pluralLocale()
        if overview.running > 0 {
            parts.append(String(localized: "正在运行 \(overview.running) 个", locale: locale))
        }
        if overview.queued > 0 {
            parts.append(String(localized: "排队 \(overview.queued) 个", locale: locale))
        }
        if let nextRunAt = overview.nextRunAt {
            parts.append(String(localized: "下次运行 \(timeText(nextRunAt, now: now))"))
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ")
    }

    static func attentionText(count: Int) -> String {
        String(
            localized: "\(count) 个扩展需要处理：尚未信任、内容已改动、无法载入或运行失败。",
            locale: SweepFormat.pluralLocale())
    }

    static func canRunNow(_ record: ExtensionRecord) -> Bool {
        switch record.state {
        case .enabled(.running):
            false
        case .enabled:
            !record.activity.isQueued
        case .invalid, .untrusted, .changed, .disabled:
            false
        }
    }

    static func runNowTitle(for record: ExtensionRecord) -> String {
        if case .enabled(.failed) = record.state {
            return String(localized: "重试")
        }
        return String(localized: "立即运行")
    }

    static func statusLine(for record: ExtensionRecord) -> ExtensionStatusLine {
        if record.activity.isQueued {
            switch record.state {
            case .enabled(.running):
                break
            case .enabled:
                return ExtensionStatusLine(
                    tone: .queued,
                    title: String(localized: "排队中"),
                    detail: String(localized: "等待空闲后运行"))
            case .invalid, .untrusted, .changed, .disabled:
                break
            }
        }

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
            let detail: String
            if record.candidate.definition?.manifest.interval == 0 {
                detail = String(localized: "只在手动运行时运行")
            } else if let nextRunAt = record.activity.nextRunAt {
                detail = String(localized: "下次运行 \(timeText(nextRunAt))")
            } else {
                detail = String(localized: "等待下一次运行")
            }
            return ExtensionStatusLine(
                tone: .neutral, title: String(localized: "已启用"), detail: detail)
        case .enabled(.running):
            let title: String
            switch record.activity.runReason {
            case .some(.manual):
                title = String(localized: "手动运行中")
            case .some(.schedule):
                title = String(localized: "按计划运行中")
            case .some(.action(let actionTitle)):
                title = String(localized: "正在执行「\(actionTitle)」")
            case .some(.initial), .none:
                title = String(localized: "正在运行")
            }
            let detail = record.activity.runStartedAt.map {
                String(localized: "开始于 \(timeText($0))")
            }
            return ExtensionStatusLine(tone: .running, title: title, detail: detail)
        case .enabled(.succeeded(_, at: let date, duration: let duration)):
            let detail = String(
                localized:
                    "上次运行 \(timeText(date)) · 耗时 \(durationText(duration))")
            let nextRun = record.activity.nextRunAt.map {
                String(localized: " · 下次运行 \(timeText($0))")
            }
            return ExtensionStatusLine(
                tone: .neutral,
                title: String(localized: "已启用"),
                detail: detail + (nextRun ?? ""))
        case .enabled(.failed(_, at: let date)):
            let detail: String
            if let nextRunAt = record.activity.nextRunAt {
                detail = timeText(date)
                    + String(localized: " · 将于 \(timeText(nextRunAt)) 按计划重试")
            } else {
                detail = timeText(date) + String(localized: " · 可手动重试")
            }
            return ExtensionStatusLine(
                tone: .critical,
                title: String(localized: "运行失败"),
                detail: detail)
        }
    }
}

struct ExtensionStatusLine: Equatable {
    enum Tone: Equatable { case neutral, running, queued, attention, critical }
    let tone: Tone
    let title: String
    let detail: String?
}
