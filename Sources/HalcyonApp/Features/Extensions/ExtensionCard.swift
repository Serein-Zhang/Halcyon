import HalcyonCore
import HalcyonPlatform
import HalcyonUI
import SwiftUI

struct ExtensionCardActions {
    var review: () -> Void
    var setEnabled: (Bool) -> Void
    var runNow: () -> Void
    var setInPanel: (Bool) -> Void
    var revealInFinder: () -> Void
    var performAction: (ExtensionOutputAction) -> Void
    var dismissMessage: () -> Void
}

struct ExtensionCard: View, Equatable {
    let record: ExtensionRecord
    let isBusy: Bool
    let message: String?
    let actions: ExtensionCardActions

    private var candidate: ExtensionCandidate { record.candidate }
    private var definition: ExtensionDefinition? { candidate.definition }
    private var displayName: String { ExtensionPresentation.displayName(of: candidate) }
    private var statusLine: ExtensionStatusLine { ExtensionPresentation.statusLine(for: record) }

    private var metadataText: String {
        guard let manifest = definition?.manifest else {
            return String(localized: "文件夹「\(candidate.source.lastPathComponent)」")
        }

        var parts = [String(localized: "版本 \(manifest.version)")]
        if let author = manifest.author, !author.isEmpty {
            parts.append(String(localized: "作者 \(author)"))
        }
        parts.append(ExtensionPresentation.intervalText(seconds: manifest.interval))
        return parts.joined(separator: " · ")
    }

    private var statusAccessibilityLabel: String {
        guard let detail = statusLine.detail else { return statusLine.title }
        return "\(statusLine.title)，\(detail)"
    }

    private var isEnabled: Bool {
        if case .enabled(_) = record.state { return true }
        return false
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(
                displayName,
                symbol: ExtensionPresentation.symbol(named: definition?.manifest.symbol)
            ) {
                headerTrailing
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(verbatim: displayName))
            .accessibilityAddTraits(.isHeader)
        } content: {
            cardContent
        } footer: {
            cardFooter
        }
    }

    @ViewBuilder
    private var headerTrailing: some View {
        switch record.state {
        case .disabled, .enabled(_):
            Toggle(
                isOn: Binding(
                    get: { isEnabled },
                    set: { actions.setEnabled($0) }
                )
            ) {
                Text(verbatim: String(localized: "启用「\(displayName)」"))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .disabled(isBusy)
            .accessibilityLabel(Text(verbatim: String(localized: "启用「\(displayName)」")))
        case .untrusted, .changed:
            Button(action: actions.review) {
                Text("检查并信任…")
            }
            .buttonStyle(SoftButtonStyle())
            .controlSize(.small)
        case .invalid(_):
            EmptyView()
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            Text(verbatim: metadataText)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if let description = definition?.manifest.description, !description.isEmpty {
                Text(verbatim: description)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            trustMessage
            statusRow

            switch record.state {
            case .invalid(let issues):
                if !issues.isEmpty {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                        ForEach(Array(issues.enumerated()), id: \.offset) { item in
                            HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
                                Text("•")
                                    .accessibilityHidden(true)
                                Text(verbatim: ExtensionPresentation.issueText(item.element))
                                    .textSelection(.enabled)
                            }
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                    }
                }
            case .enabled(.failed(let reason, _)):
                ExtensionFailureDetail(reason: reason)
            case .enabled(.succeeded(let output, _, _)):
                Rectangle()
                    .fill(DesignTokens.Colors.hairline)
                    .frame(height: 1)
                    .accessibilityHidden(true)

                ExtensionOutputView(
                    output: output,
                    actionsDisabled: isBusy || record.activity.isQueued,
                    onAction: actions.performAction
                )
            case .enabled(.running):
                switch record.activity.previous {
                case .succeeded(let output, _, _):
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
                        Rectangle()
                            .fill(DesignTokens.Colors.hairline)
                            .frame(height: 1)
                            .accessibilityHidden(true)

                        ExtensionOutputView(
                            output: output,
                            actionsDisabled: true,
                            onAction: actions.performAction
                        )
                    }
                    .opacity(0.6)
                case .failed(let reason, _):
                    ExtensionFailureDetail(reason: reason)
                        .opacity(0.6)
                case .idle, .running, nil:
                    EmptyView()
                }
            case .untrusted, .changed, .disabled, .enabled(.idle):
                EmptyView()
            }

            if let message {
                operationMessage(message)
            }
        }
    }

    private var statusRow: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            statusIndicator

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(verbatim: statusLine.title)
                    .font(DesignTokens.TypeSize.cardTitleFont)
                    .foregroundStyle(statusTitleColor)

                if let detail = statusLine.detail {
                    Text(verbatim: " · \(detail)")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: statusAccessibilityLabel))
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch statusLine.tone {
        case .neutral:
            EmptyView()
        case .running:
            BusyIndicator(size: 10, label: statusLine.title)
        case .queued:
            Image(systemName: "clock")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
        case .attention:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.statusAttention)
                .accessibilityHidden(true)
        case .critical:
            Image(systemName: "xmark.octagon.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.statusCritical)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var trustMessage: some View {
        switch record.state {
        case .untrusted:
            SettingsMessage(
                String(localized: "确认信任前不会运行。请先检查它会运行什么。"),
                tint: DesignTokens.Colors.statusAttention
            ) {
                Button(action: actions.review) {
                    Text("检查并信任…")
                }
                .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusAttention))
                .controlSize(.small)
            }
        case .changed:
            SettingsMessage(
                String(localized: "manifest.json 或入口文件已改动，已暂停运行。检查改动后重新信任即可恢复。"),
                tint: DesignTokens.Colors.statusAttention
            ) {
                Button(action: actions.review) {
                    Text("检查并信任…")
                }
                .buttonStyle(SoftButtonStyle(tint: DesignTokens.Colors.statusAttention))
                .controlSize(.small)
            }
        case .invalid(_), .disabled, .enabled(_):
            EmptyView()
        }
    }

    private var statusTitleColor: Color {
        switch statusLine.tone {
        case .neutral, .running, .queued:
            return DesignTokens.Colors.textSecondary
        case .attention:
            return DesignTokens.Colors.statusAttention
        case .critical:
            return DesignTokens.Colors.statusCritical
        }
    }

    @ViewBuilder
    private var cardFooter: some View {
        switch record.state {
        case .disabled, .enabled(_):
            ViewThatFits(in: .horizontal) {
                footerHorizontal
                footerStacked
            }
        case .invalid(_), .untrusted, .changed:
            HStack {
                Spacer(minLength: 0)
                revealButton
            }
        }
    }

    private var footerHorizontal: some View {
        HStack(spacing: DesignTokens.Spacing.x3) {
            footerPrimaryActions
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: DesignTokens.Spacing.x3)
            revealButton
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var footerStacked: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            footerPrimaryActions
            HStack {
                Spacer(minLength: 0)
                revealButton
            }
        }
    }

    private var footerPrimaryActions: some View {
        HStack(spacing: DesignTokens.Spacing.x3) {
            HStack(spacing: DesignTokens.Spacing.x2) {
                Button(action: actions.runNow) {
                    Text(ExtensionPresentation.runNowTitle(for: record))
                }
                .buttonStyle(SoftButtonStyle())
                .controlSize(.small)
                .disabled(isBusy || !ExtensionPresentation.canRunNow(record))

                if isBusy {
                    BusyIndicator(size: 10, label: String(localized: "正在运行"))
                }
            }

            Toggle(
                isOn: Binding(
                    get: { record.isIncludedInPanel },
                    set: { actions.setInPanel($0) }
                )
            ) {
                Text("在菜单栏面板显示")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private var revealButton: some View {
        Button(action: actions.revealInFinder) {
            Label("在访达中显示", systemImage: "folder")
        }
        .buttonStyle(QuietButtonStyle())
        .controlSize(.small)
        .accessibilityLabel(Text("在访达中显示"))
    }

    private func operationMessage(_ message: String) -> some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x2) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(DesignTokens.Colors.statusAttention)
                .accessibilityHidden(true)

            Text(verbatim: message)
                .font(.system(size: 12))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DesignTokens.Spacing.x2)

            Button(action: actions.dismissMessage) {
                Image(systemName: "xmark")
            }
            .buttonStyle(QuietButtonStyle())
            .controlSize(.small)
            .accessibilityLabel(Text("关闭提示"))
        }
    }
}

extension ExtensionCard {
    nonisolated static func == (lhs: ExtensionCard, rhs: ExtensionCard) -> Bool {
        lhs.record == rhs.record && lhs.isBusy == rhs.isBusy && lhs.message == rhs.message
    }
}
