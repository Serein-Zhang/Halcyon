import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct SweepScanProgressPanel: View {
    let items: Int?
    let allocated: Int64?
    let logical: Int64?
    let startedAt: Date?
    let currentPath: String?
    let stage: SweepScanStage
    let focusedDirectory: URL?
    let cachedAt: Date?
    var dateLocalizationBundle: Bundle = .main

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var motion: SweepScanMotion = .automatic
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.locale) private var formattingLocale
    @Environment(\.surfaceIsActive) private var surfaceIsActive

    private var metadataColor: Color {
        contrast == .increased ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary
    }

    private var stageDescription: String {
        switch stage {
        case .shallow:
            String(localized: "正在读取文件夹结构…")
        case .deep:
            String(localized: "文件夹结构已读好，可以先浏览；正在计算项目大小…")
        }
    }
    private var stageAccessibilityValue: String {
        switch stage {
        case .shallow:
            String(localized: "读取文件夹结构")
        case .deep:
            String(localized: "计算项目大小")
        }
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "正在扫描"), symbol: "magnifyingglass") {
                if cachedAt != nil {
                    StatusCapsule(
                        title: String(localized: "上次扫描结果"),
                        color: DesignTokens.Colors.textSecondary)
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                SweepScanDeck(
                    activity: SweepScanActivity(
                        phase: stage == .shallow ? .structure : .measure,
                        fraction: nil,
                        pulseSeed: pulseSeed),
                    motion: motion
                ) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                        SweepScanStageTrack(
                            steps: [
                                String(localized: "读取文件夹结构"),
                                String(localized: "计算项目大小")
                            ],
                            current: stage == .shallow ? 0 : 1)

                        Text(stageDescription)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(metadataColor)
                            .fixedSize(horizontal: false, vertical: true)

                        readoutStrip

                        if let focusedDirectory {
                            let path = SweepFormat.displayPath(focusedDirectory)
                            HStack(spacing: DesignTokens.Spacing.x2) {
                                Text(String(localized: "优先扫描"))
                                    .font(DesignTokens.TypeSize.metadataFont)
                                    .foregroundStyle(DesignTokens.Colors.accentText)
                                    .padding(.horizontal, DesignTokens.Spacing.x2)
                                    .padding(.vertical, DesignTokens.Spacing.x1)
                                    .background(DesignTokens.Colors.accentSurface, in: Capsule())
                                Text(verbatim: path)
                                    .font(DesignTokens.TypeSize.metadataFont.monospaced())
                                    .foregroundStyle(metadataColor)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(String(localized: "正在优先扫描：\(path)"))
                        }

                        if let currentPath {
                            SweepScanPathLine(
                                label: String(localized: "正在读取"),
                                path: currentPath)
                        }
                    }
                }
                .background {
                    Color.clear
                        .accessibilityElement()
                        .accessibilityLabel(String(localized: "扫描进行中"))
                        .accessibilityValue(stageAccessibilityValue)
                        .accessibilityAddTraits(.updatesFrequently)
                }

                if let cachedAt {
                    Text(cachedNote(cachedAt, formattingLocale: formattingLocale))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(metadataColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(String(localized: "扫描完成后才能清理；中途取消不会保留这次扫描的部分结果。"))
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(metadataColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var pulseSeed: Int {
        var hasher = Hasher()
        hasher.combine(currentPath)
        hasher.combine(items)
        return hasher.finalize()
    }

    @ViewBuilder
    private var readoutStrip: some View {
        if surfaceIsActive, startedAt != nil {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                SweepScanReadoutStrip(readouts(now: context.date))
            }
        } else {
            SweepScanReadoutStrip(readouts(now: Date()))
        }
    }

    private func readouts(now: Date) -> [SweepScanReadout] {
        let elapsed = elapsedReadout(now: now)
        return [
            SweepScanReadout(
                id: "items",
                title: String(localized: "已发现项目"),
                value: items.map(SweepFormat.count)),
            SweepScanReadout(
                id: "allocated",
                title: String(localized: "已计量分配大小"),
                value: allocated.map(SweepFormat.bytes)),
            SweepScanReadout(
                id: "logical",
                title: String(localized: "逻辑大小"),
                value: logical.map(SweepFormat.bytes)),
            SweepScanReadout(
                id: "elapsed",
                title: String(localized: "已用时"),
                value: elapsed.value,
                spokenValue: elapsed.spokenValue)
        ]
    }

    private func elapsedReadout(now: Date) -> (value: String?, spokenValue: String?) {
        guard let startedAt else {
            return (nil, nil)
        }
        let seconds = max(0, Int(now.timeIntervalSince(startedAt)))
        let value = seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
        let spokenValue = seconds >= 3600
            ? String(localized: "\(seconds / 3600) 小时 \(seconds / 60 % 60) 分 \(seconds % 60) 秒")
            : String(localized: "\(seconds / 60) 分 \(seconds % 60) 秒")
        return (value, spokenValue)
    }

    func cachedNote(_ cachedAt: Date, formattingLocale: Locale) -> String {
        let locale = SweepFormat.pluralLocale(
            for: dateLocalizationBundle, formattingLocale: formattingLocale)
        let format = Date.FormatStyle(
            date: Calendar.current.isDateInToday(cachedAt) ? .omitted : .abbreviated,
            time: .shortened,
            locale: locale)
        let date = cachedAt.formatted(format)
        return String(
            localized: "当前显示的是上次扫描结果（\(date)）；大小可能已有变化。扫描完成前只能查看，不能选择或清理。",
            bundle: dateLocalizationBundle)
    }
}

