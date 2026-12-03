import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct TelemetrySettingsSections: View {
    @EnvironmentObject private var model: AppModel

    @AppStorage(SettingsKey.primaryTemperatureSource)
    private var source = PrimaryTemperatureSource.chipMaximum
    @AppStorage(SettingsKey.longHistoryEnabled)
    private var longHistoryEnabled = false

    @State private var confirmingHistoryClear = false
    @State private var isClearingHistory = false
    @State private var clearFeedback: ClearFeedback?

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            temperatureSource
            longHistory
        }
        .confirmationDialog(
            String(localized: "清除已保存的长期历史？"),
            isPresented: $confirmingHistoryClear,
            titleVisibility: .visible
        ) {
            Button(String(localized: "移入废纸篓"), role: .destructive) {
                Task { await clearArchivedTelemetry() }
            }
            Button(String(localized: "取消"), role: .cancel) {}
        } message: {
            Text(
                String(localized: "只清除清晏的长期遥测历史；已保存文件会移入废纸篓，不清空废纸篓，也不影响其他数据。保存开关保持不变；若仍开启，之后会继续记录。")
            )
        }
    }

    private var temperatureSource: some View {
        SettingsCard(
            String(localized: "主温度来源"),
            symbol: "thermometer.medium",
            note: String(localized: "选择清晏用于主温度读数的统计口径。"),
            details: String(
                localized: "Apple 未公开 macOS 自动调速所依据的传感器或规则。此设置只改变主温度显示和历史记录；状态词、高温提醒、风扇曲线与规则的默认温度输入，以及高温辅助仍用固定芯片温度，不影响 macOS 调速。"
            )
        ) {
            SettingsRow(String(localized: "主温度来源")) {
                SelectMenu(
                    String(localized: "主温度来源"),
                    selection: $source,
                    options: PrimaryTemperatureSource.allCases.map { .init($0.title, value: $0) })
                    .frame(maxWidth: 220)
            }
        }
    }

    private var longHistory: some View {
        SettingsCard(
            String(localized: "长期保存"),
            symbol: "clock.arrow.circlepath",
            note: String(localized: "在本机保留汇总遥测，以查看更长时间的变化。")
        ) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        String(localized: "只保存汇总的温度、风扇、CPU、RAM、GPU、磁盘、网络、电池和功耗数字；不保存各个原始传感器读数、网络地址等明细。")
                    )
                    Text(
                        String(localized: "最近 24 小时通常每分钟保存一次，之后每小时保存一次，最长可查 365 天。文件保存在 ~/Library/Application Support/Halcyon/TelemetryArchive/，归档文件内容总量上限为 16 MiB（按逻辑文件大小计，不含文件系统额外占用）。")
                    )
                    Text(
                        String(localized: "关闭开关只停止新增记录，不会删除已保存数据；可在下方单独将其移入废纸篓。")
                    )
                }
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

                SettingsDivider()

                SettingsRow(
                    String(localized: "保存长期历史"),
                    detail: longHistoryEnabled
                        ? (model.longHistorySaveFailed
                            ? String(localized: "保存出错，已停止新增记录。关闭后重新开启可重试，或先清除长期历史。")
                            : String(localized: "已开启；会继续保存汇总记录。"))
                        : String(localized: "已关闭；停止新增记录，已保存数据仍保留。")
                ) {
                    Toggle("保存长期历史", isOn: $longHistoryEnabled)
                        .settingsSwitch()
                        .disabled(isClearingHistory)
                }

                SettingsDivider()

                SettingsRow(
                    String(localized: "清除已保存历史"),
                    detail: String(localized: "仅清除长期遥测历史；移入废纸篓后可在清空前恢复。")
                ) {
                    Button(String(localized: "清除…")) {
                        clearFeedback = nil
                        confirmingHistoryClear = true
                    }
                    .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusCritical))
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(isClearingHistory)
                }

                if isClearingHistory {
                    SettingsRow(String(localized: "正在清除长期历史")) {
                        BusyIndicator(label: String(localized: "正在清除长期历史"))
                    }
                }

                if let clearFeedback {
                    switch clearFeedback {
                    case .movedToTrash:
                        SettingsMessage(
                            movedToTrashMessage,
                            tint: DesignTokens.Colors.statusNormal,
                            symbol: "checkmark.circle.fill")
                    case .noData:
                        SettingsMessage(
                            noDataMessage,
                            tint: DesignTokens.Colors.textSecondary,
                            symbol: "info.circle")
                    case .failure(let message):
                        SettingsMessage(message)
                    }
                }
            }
        }
    }

    private var movedToTrashMessage: String {
        longHistoryEnabled
            ? String(localized: "长期历史清理完成；已保存文件已移入废纸篓，之后会继续记录。")
            : String(localized: "长期历史清理完成；已保存文件已移入废纸篓，保存已关闭，不会新增记录。")
    }

    private var noDataMessage: String {
        longHistoryEnabled
            ? String(localized: "没有可移除的长期历史；之后会继续记录。")
            : String(localized: "没有可移除的长期历史；保存已关闭，不会新增记录。")
    }

    @MainActor
    private func clearArchivedTelemetry() async {
        isClearingHistory = true
        clearFeedback = nil
        defer { isClearingHistory = false }

        do {
            let result = try await model.clearArchivedTelemetry()
            clearFeedback = result == .movedToTrash ? .movedToTrash : .noData
        } catch {
            clearFeedback = .failure(
                String(localized: "无法清除长期历史：\(error.localizedDescription)"))
        }
    }

    private enum ClearFeedback {
        case movedToTrash
        case noData
        case failure(String)
    }
}
