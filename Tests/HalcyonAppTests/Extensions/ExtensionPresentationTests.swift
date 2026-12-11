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
    private func record(_ state: ExtensionState) -> ExtensionRecord {
        let source = URL(fileURLWithPath: "/tmp/example-extension", isDirectory: true)
        let candidate = ExtensionCandidate(
            source: source,
            directory: source,
            declaredID: nil,
            definition: nil,
            issues: [])
        return ExtensionRecord(candidate: candidate, state: state, isIncludedInPanel: false)
    }
}
