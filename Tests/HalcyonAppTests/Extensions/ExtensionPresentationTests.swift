import Foundation
import HalcyonUI
import SwiftUI
import Testing

@testable import HalcyonApp
@testable import HalcyonCore

@Suite
struct ExtensionPresentationTests {
    @Test
    func unknownValuesAndInvalidMetersRemainUnavailable() {
        #expect(ExtensionPresentation.valueText(.unknown) == nil)
        #expect(ExtensionPresentation.meterFraction(.unknown) == nil)
        #expect(ExtensionPresentation.meterFraction(.number(-0.01)) == nil)
        #expect(ExtensionPresentation.meterFraction(.number(1.01)) == nil)
        #expect(ExtensionPresentation.meterFraction(.number(0)) == 0)
        #expect(ExtensionPresentation.meterFraction(.number(0.42)) == 0.42)
        #expect(ExtensionPresentation.meterFraction(.number(1)) == 1)
    }

    @Test
    func missingSymbolsFallBackToTheExtensionSymbol() {
        #expect(ExtensionPresentation.symbol(named: "halcyon.symbol.that.does.not.exist")
            == ExtensionPresentation.fallbackSymbol)
        #expect(ExtensionPresentation.symbol(named: nil) == ExtensionPresentation.fallbackSymbol)
        #expect(ExtensionPresentation.symbol(named: "house") == "house")
    }

    @Test
    func intervalsUseLocalizedPluralText() {
        let locale = SweepFormat.pluralLocale()
        #expect(ExtensionPresentation.intervalText(seconds: 0) == String(localized: "仅手动运行"))
        #expect(ExtensionPresentation.intervalText(seconds: 45)
            == String(localized: "每 45 秒", locale: locale))
        #expect(ExtensionPresentation.intervalText(seconds: 120)
            == String(localized: "每 2 分钟", locale: locale))
        #expect(ExtensionPresentation.intervalText(seconds: 3600)
            == String(localized: "每 1 小时", locale: locale))
    }

    @Test
    func everyExtensionStateHasItsContractTone() throws {
        let output = try ExtensionOutput.parse(Data(#"{"schema":1,"status":"ok"}"#.utf8))
        let states: [(ExtensionState, ExtensionStatusLine.Tone)] = [
            (.invalid([ExtensionValidationIssue("name", "缺少名称")]), .critical),
            (.untrusted, .attention),
            (.changed, .attention),
            (.disabled, .neutral),
            (.enabled(.idle), .neutral),
            (.enabled(.running), .running),
            (.enabled(.succeeded(output, at: Date(timeIntervalSince1970: 0), duration: 0.4)), .neutral),
            (.enabled(.failed("failed", at: Date(timeIntervalSince1970: 0))), .critical),
        ]

        for (state, expectedTone) in states {
            #expect(ExtensionPresentation.statusLine(for: record(state)).tone == expectedTone)
        }
    }

    @Test
    func filtersAndOverviewKeepCountsAndOrderAligned() {
        let disabledNext = Date(timeIntervalSince1970: 10)
        let earliestEnabledNext = Date(timeIntervalSince1970: 20)
        let queuedNext = Date(timeIntervalSince1970: 30)
        let runningNext = Date(timeIntervalSince1970: 40)
        let records = [
            record(.invalid([ExtensionValidationIssue("name", "缺少名称")]), id: "invalid"),
            record(.untrusted, id: "untrusted"),
            record(.changed, id: "changed"),
            record(
                .disabled, activity: ExtensionActivity(nextRunAt: disabledNext), id: "disabled"),
            record(
                .enabled(.idle),
                activity: ExtensionActivity(isQueued: true, nextRunAt: queuedNext),
                id: "idle"),
            record(
                .enabled(.failed("failed", at: earliestEnabledNext)),
                activity: ExtensionActivity(nextRunAt: earliestEnabledNext),
                id: "failed"),
            record(
                .enabled(.running),
                activity: ExtensionActivity(runReason: .manual, nextRunAt: runningNext),
                id: "running"),
        ]

        let overview = ExtensionOverview(records: records)
        #expect(overview.total == 7)
        #expect(overview.enabled == 3)
        #expect(overview.disabled == 1)
        #expect(overview.attention == 4)
        #expect(overview.running == 1)
        #expect(overview.queued == 1)
        #expect(overview.nextRunAt == earliestEnabledNext)

        let expectedIDs: [ExtensionFilter: [String]] = [
            .all: ["invalid", "untrusted", "changed", "disabled", "idle", "failed", "running"],
            .attention: ["invalid", "untrusted", "changed", "failed"],
            .enabled: ["idle", "failed", "running"],
            .disabled: ["disabled"],
        ]
        for filter in ExtensionFilter.allCases {
            let visible = ExtensionPresentation.visibleRecords(records, filter: filter, query: "")
            #expect(visible.map(\.candidate.source.lastPathComponent) == expectedIDs[filter])
            #expect(overview.count(for: filter) == visible.count)
        }
    }

    @Test
    func searchMatchesAllContractFieldsWithCaseAndDiacriticFolding() {
        let searchable = searchableRecord()
        #expect(ExtensionPresentation.matches(searchable, query: "cafe"))
        #expect(ExtensionPresentation.matches(searchable, query: "CAFÉ beacon"))
        #expect(ExtensionPresentation.matches(searchable, query: "cafe builder"))
        #expect(!ExtensionPresentation.matches(searchable, query: "cafe missing"))
        #expect(ExtensionPresentation.matches(searchable, query: "unique.plugin"))
        #expect(ExtensionPresentation.matches(searchable, query: "custom-folder"))
        #expect(ExtensionPresentation.matches(searchable, query: "zoe builder"))
        #expect(ExtensionPresentation.matches(searchable, query: "storage monitor"))

        let invalidWithoutDefinition = record(
            .invalid([ExtensionValidationIssue("name", "缺少名称")]), id: "invalid-folder")
        #expect(ExtensionPresentation.matches(invalidWithoutDefinition, query: "invalid-folder"))
        #expect(ExtensionPresentation.matches(searchable, query: " \n\t "))
        #expect(
            ExtensionPresentation.visibleRecords(
                [searchable, invalidWithoutDefinition], filter: .all, query: " \n\t ").count == 2)
    }

    @Test
    func attentionClassificationAndFilterTitlesMatchTheirContracts() {
        let cases: [(ExtensionState, Bool)] = [
            (.invalid([ExtensionValidationIssue("name", "缺少名称")]), true),
            (.untrusted, true),
            (.changed, true),
            (.disabled, false),
            (.enabled(.idle), false),
            (.enabled(.failed("failed", at: Date(timeIntervalSince1970: 0))), true),
            (.enabled(.running), false),
        ]

        for (state, expected) in cases {
            #expect(ExtensionPresentation.needsAttention(record(state)) == expected)
        }

        let locale = SweepFormat.pluralLocale()
        let (all, attention, enabled, disabled) = (12, 3, 7, 2)
        #expect(ExtensionPresentation.filterTitle(.all, count: all) == String(localized: "全部 \(all)", locale: locale))
        #expect(
            ExtensionPresentation.filterTitle(.attention, count: attention)
                == String(localized: "需要处理 \(attention)", locale: locale))
        #expect(
            ExtensionPresentation.filterTitle(.enabled, count: enabled)
                == String(localized: "已启用 \(enabled)", locale: locale))
        #expect(
            ExtensionPresentation.filterTitle(.disabled, count: disabled)
                == String(localized: "已停用 \(disabled)", locale: locale))
        #expect(
            ExtensionPresentation.attentionText(count: attention)
                == String(
                    localized:
                        "\(attention) 个扩展需要处理：尚未信任、内容已改动、无法载入或运行失败。",
                    locale: locale))
    }

    @Test
    func overviewTextOmitsEmptyItemsAndUsesAbsoluteRunTimes() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let nextRun = now.addingTimeInterval(60)
        #expect(ExtensionPresentation.overviewText(ExtensionOverview(records: []), now: now) == nil)

        let overview = ExtensionOverview(records: [
            record(
                .enabled(.running),
                activity: ExtensionActivity(isQueued: true, nextRunAt: nextRun),
                id: "active"),
        ])
        let text = ExtensionPresentation.overviewText(overview, now: now)
        let locale = SweepFormat.pluralLocale()
        let one = 1
        #expect(text?.contains(String(localized: "正在运行 \(one) 个", locale: locale)) == true)
        #expect(text?.contains(String(localized: "排队 \(one) 个", locale: locale)) == true)
        #expect(text?.contains(ExtensionPresentation.timeText(nextRun, now: now)) == true)

        let onlyNextRun = ExtensionOverview(records: [
            record(.enabled(.idle), activity: ExtensionActivity(nextRunAt: nextRun), id: "scheduled"),
        ])
        #expect(
            ExtensionPresentation.overviewText(onlyNextRun, now: now)
                == String(localized: "下次运行 \(ExtensionPresentation.timeText(nextRun, now: now))"))
    }

    @Test
    func queuedAndRunningStatusLinesDescribeSchedulerActivity() {
        let queued = ExtensionPresentation.statusLine(
            for: record(.enabled(.idle), activity: ExtensionActivity(isQueued: true)))
        #expect(queued.tone == .queued)
        #expect(queued.title == String(localized: "排队中"))
        #expect(queued.detail == String(localized: "等待空闲后运行"))

        let startedAt = Date(timeIntervalSince1970: 1_796_000_000)
        let cases: [(ExtensionActivity.RunReason, String)] = [
            (.initial, String(localized: "正在运行")),
            (.manual, String(localized: "手动运行中")),
            (.schedule, String(localized: "按计划运行中")),
            (.action(title: "Refresh now"), String(localized: "正在执行「Refresh now」")),
        ]
        for (reason, expectedTitle) in cases {
            let line = ExtensionPresentation.statusLine(
                for: record(
                    .enabled(.running),
                    activity: ExtensionActivity(runReason: reason, runStartedAt: startedAt)))
            #expect(line.title == expectedTitle)
            #expect(line.detail == String(localized: "开始于 \(ExtensionPresentation.timeText(startedAt))"))
        }

        let missingReason = ExtensionPresentation.statusLine(for: record(.enabled(.running)))
        #expect(missingReason.title == String(localized: "正在运行"))
        #expect(missingReason.detail == nil)
    }

    @Test
    func enabledIdleStatusUsesManualAndScheduledRunDetails() {
        let manualOnly = ExtensionPresentation.statusLine(for: searchableRecord(interval: 0))
        #expect(manualOnly.detail == String(localized: "只在手动运行时运行"))

        let nextRun = Date(timeIntervalSince1970: 1_796_000_060)
        let scheduled = ExtensionPresentation.statusLine(
            for: record(.enabled(.idle), activity: ExtensionActivity(nextRunAt: nextRun)))
        #expect(
            scheduled.detail
                == String(localized: "下次运行 \(ExtensionPresentation.timeText(nextRun))"))

        let waiting = ExtensionPresentation.statusLine(for: record(.enabled(.idle)))
        #expect(waiting.detail == String(localized: "等待下一次运行"))
    }

    @Test
    func succeededAndFailedLinesIncludeOptionalNextRunInformation() throws {
        let output = try ExtensionOutput.parse(Data(#"{"schema":1,"status":"ok"}"#.utf8))
        let lastRun = Date(timeIntervalSince1970: 1_796_000_000)
        let nextRun = lastRun.addingTimeInterval(60)
        let duration = 0.4
        let previousText = String(
            localized:
                "上次运行 \(ExtensionPresentation.timeText(lastRun)) · 耗时 \(ExtensionPresentation.durationText(duration))")
        let succeededWithoutNext = ExtensionPresentation.statusLine(
            for: record(.enabled(.succeeded(output, at: lastRun, duration: duration))))
        let succeededWithNext = ExtensionPresentation.statusLine(
            for: record(
                .enabled(.succeeded(output, at: lastRun, duration: duration)),
                activity: ExtensionActivity(nextRunAt: nextRun)))
        #expect(succeededWithoutNext.detail == previousText)
        #expect(succeededWithNext.detail?.hasPrefix(previousText) == true)
        #expect((succeededWithNext.detail?.count ?? 0) > previousText.count)

        let failedWithoutNext = ExtensionPresentation.statusLine(
            for: record(.enabled(.failed("failed", at: lastRun))))
        let failedWithNext = ExtensionPresentation.statusLine(
            for: record(
                .enabled(.failed("failed", at: lastRun)),
                activity: ExtensionActivity(nextRunAt: nextRun)))
        #expect(
            failedWithoutNext.detail
                == ExtensionPresentation.timeText(lastRun)
                    + String(localized: " · 可手动重试"))
        #expect(
            failedWithNext.detail
                == ExtensionPresentation.timeText(lastRun)
                    + String(
                        localized:
                            " · 将于 \(ExtensionPresentation.timeText(nextRun)) 按计划重试"))
        #expect(failedWithoutNext.detail != failedWithNext.detail)
    }

    @Test
    func runAvailabilityAndRetryLabelsFollowExtensionState() {
        #expect(ExtensionPresentation.canRunNow(record(.enabled(.idle))))
        #expect(
            !ExtensionPresentation.canRunNow(
                record(.enabled(.idle), activity: ExtensionActivity(isQueued: true))))
        #expect(!ExtensionPresentation.canRunNow(record(.enabled(.running))))
        #expect(!ExtensionPresentation.canRunNow(record(.disabled)))
        #expect(
            ExtensionPresentation.runNowTitle(
                for: record(.enabled(.failed("failed", at: Date(timeIntervalSince1970: 0))))
            ) == String(localized: "重试"))
        #expect(
            ExtensionPresentation.runNowTitle(for: record(.enabled(.idle)))
                == String(localized: "立即运行"))
    }

    @Test
    func normalOutputValuesUseNeutralTextColor() {
        #expect(ExtensionPresentation.valueColor(for: .ok) == DesignTokens.Colors.textPrimary)
    }


    @Test
    func changedAndSucceededStatesShowTheirContractText() throws {
        let changed = ExtensionPresentation.statusLine(for: record(.changed))
        #expect(changed.title == String(localized: "内容已改动"))
        #expect(changed.detail == String(localized: "已暂停运行，重新信任后恢复原先的启用状态"))

        let output = try ExtensionOutput.parse(Data(#"{"schema":1,"status":"ok"}"#.utf8))
        let date = Date(timeIntervalSince1970: 0)
        let duration = 0.4
        let succeeded = ExtensionPresentation.statusLine(
            for: record(.enabled(.succeeded(output, at: date, duration: duration))))
        #expect(succeeded.title == String(localized: "已启用"))
        #expect(
            succeeded.detail
                == String(
                    localized:
                        "上次运行 \(ExtensionPresentation.timeText(date)) · 耗时 \(ExtensionPresentation.durationText(duration))"))
    }

    @Test
    func normalOutputStatusDoesNotShowAStatusDot() {
        #expect(ExtensionPresentation.dotColor(for: .ok) == nil)
        #expect(ExtensionPresentation.dotColor(for: .warn) == DesignTokens.Colors.statusAttention)
        #expect(ExtensionPresentation.dotColor(for: .bad) == DesignTokens.Colors.statusCritical)
    }
    private func record(
        _ state: ExtensionState,
        activity: ExtensionActivity = .none,
        id: String = "example-extension"
    ) -> ExtensionRecord {
        let source = URL(fileURLWithPath: "/tmp/\(id)", isDirectory: true)
        let candidate = ExtensionCandidate(
            source: source,
            directory: source,
            declaredID: nil,
            definition: nil,
            issues: [])
        return ExtensionRecord(
            candidate: candidate, state: state, isIncludedInPanel: false, activity: activity)
    }

    private func searchableRecord(interval: Int = 60) -> ExtensionRecord {
        let source = URL(fileURLWithPath: "/tmp/custom-folder", isDirectory: true)
        let manifest = ExtensionManifest(
            schema: 1,
            id: "unique.plugin",
            name: "Café Beacon",
            version: "1",
            description: "Storage Monitor",
            author: "Zoë Builder",
            entry: "run.swift",
            arguments: [],
            interval: interval,
            timeout: 10,
            readings: true,
            symbol: nil)
        let definition = ExtensionDefinition(
            source: source,
            directory: source,
            executable: source.appendingPathComponent(manifest.entry),
            manifest: manifest,
            fingerprint: String(repeating: "a", count: 64),
            isQuarantined: false)
        let candidate = ExtensionCandidate(
            source: source,
            directory: source,
            declaredID: manifest.id,
            definition: definition,
            issues: [])
        return ExtensionRecord(candidate: candidate, state: .enabled(.idle), isIncludedInPanel: false)
    }
}
