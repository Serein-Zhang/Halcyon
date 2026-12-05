import AppKit
import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct FanAutoTuneCard: View {
    let locked: Bool

    @EnvironmentObject private var state: PanelState
    @EnvironmentObject private var draft: FanControlDraft
    @EnvironmentObject private var model: AppModel
    @State private var isPresentingSheet = false
    @State private var quitAfterSheetDismissal = false

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "自动调优"), symbol: "sparkles")
        } content: {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                Text(String(localized: "根据本机的温度历史和可选校准，生成适合这台 Mac 的曲线。先预览，保存后才会出现在曲线列表中。"))
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    isPresentingSheet = true
                } label: {
                    Label(String(localized: "开始调优…"), systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .disabled(locked || availabilityReason != nil)

                if let availabilityReason {
                    Label {
                        Text(availabilityReason)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DesignTokens.Colors.statusAttention)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .sheet(isPresented: $isPresentingSheet, onDismiss: {
            // AppKit can ignore a quit request while a modal sheet is attached.
            guard quitAfterSheetDismissal else { return }
            quitAfterSheetDismissal = false
            NSApp.terminate(nil)
        }) {
            FanAutoTuneSheet(makeController: makeController()) {
                quitAfterSheetDismissal = true
                isPresentingSheet = false
            }
            .environmentObject(state)
            .environmentObject(draft)
            .environmentObject(model)
        }
    }

    private func makeController() -> FanAutoTuneController {
        let model = model
        let draft = draft
        var archived: (@MainActor (Date, Date) async throws -> [TelemetryArchivePoint])?
        if model.longHistoryEnabled {
            archived = { @MainActor since, before in
                try await model.archivedTelemetry(since: since, before: before)
            }
        }
        return FanAutoTuneController(
            state: state,
            presets: { draft.presets },
            recentHistory: { model.history.samples(since: .distantPast) },
            archivedHistory: archived)
    }

    private var availabilityReason: String? {
        if case .unsupported(let reason) = state.controlSupport {
            return HelperReason.localized(reason)
        }
        guard let fans = state.snapshot?.fanList, !fans.isEmpty else {
            return String(localized: "尚未读取到风扇读数，暂不能进行自动调优。")
        }
        return nil
    }
}
