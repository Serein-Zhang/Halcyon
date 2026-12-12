import HalcyonCore
import HalcyonUI
import SwiftUI

struct HelpStartTopic: View {
    let steps: [HelpStartStep]
    let tasks: [HelpQuestion]
    let shortcuts: [HelpShortcut]
    let openQuestion: (HelpQuestion) -> Void
    let showAllShortcuts: () -> Void
    var hotkeysStore = HotkeysStore()

    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: HelpLayout.groupSpacing) {
            if !steps.isEmpty {
                startStepsGroup
            }
            if !tasks.isEmpty {
                tasksGroup
            }
            if !shortcuts.isEmpty {
                shortcutsGroup
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var startStepsGroup: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            HelpGroupHeading(String(localized: "开始使用"))
                .id(HelpAnchor.startSteps)

            VStack(spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { item in
                    HelpStartStepRow(
                        step: item.element,
                        number: item.offset + 1,
                        isLast: item.offset == steps.count - 1,
                        open: open
                    )
                }
            }

            Button {
                model.showOnboarding = true
            } label: {
                Text("重新查看首次启动引导…")
            }
            .buttonStyle(QuietButtonStyle(isLink: true))
            .padding(.leading, 20 + DesignTokens.Spacing.x3)
        }
    }

    private var tasksGroup: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            HelpGroupHeading(String(localized: "常用任务"))
                .id(HelpAnchor.startTasks)

            VStack(spacing: 0) {
                ForEach(Array(tasks.enumerated()), id: \.element.id) { item in
                    HelpStartTaskRow(question: item.element, openQuestion: openQuestion)
                    if item.offset < tasks.count - 1 {
                        HairlineDivider()
                    }
                }
            }
        }
    }

    private var shortcutsGroup: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            HStack(spacing: DesignTokens.Spacing.x2) {
                HelpGroupHeading(String(localized: "常用快捷键"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: showAllShortcuts) {
                    Text("全部快捷键")
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .fixedSize()
            }
            .id(HelpAnchor.startShortcuts)

            HelpHotkeysReader(store: hotkeysStore) { hotkeys in
                HelpShortcutRows(rows: shortcuts, hotkeys: hotkeys)
            }
        }
    }

    private func open(_ destination: HelpStartStep.Destination) {
        switch destination {
        case let .page(page):
            model.selection = page
        case let .settings(category):
            model.openSettings(category)
        }
    }
}

private struct HelpStartStepRow: View {
    let step: HelpStartStep
    let number: Int
    let isLast: Bool
    let open: (HelpStartStep.Destination) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
            VStack(spacing: 0) {
                Text(verbatim: String(number))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(DesignTokens.Colors.accentText)
                    .frame(width: 20, height: 20)
                    .background(DesignTokens.Colors.accentSurface, in: Circle())
                    .accessibilityLabel(Text("第 \(number) 步"))

                if !isLast {
                    Rectangle()
                        .fill(DesignTokens.Colors.hairline)
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 20)
            .frame(maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: .combine)

            // Title, explanation, then the place to do it: the link never squeezes the prose.
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                stepCopy
                actionButton
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, isLast ? 0 : DesignTokens.Spacing.x4)
        }
        // The connector fills the row only once the row's height is fixed by its text.
        .fixedSize(horizontal: false, vertical: true)
    }

    private var stepCopy: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
            Text(step.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            Text(step.detail)
                .helpProse()
        }
    }

    private var actionButton: some View {
        Button {
            open(step.destination)
        } label: {
            Text(step.actionTitle)
        }
        .buttonStyle(QuietButtonStyle(isLink: true))
        .fixedSize()
    }
}

private struct HelpStartTaskRow: View {
    let question: HelpQuestion
    let openQuestion: (HelpQuestion) -> Void

    var body: some View {
        Button {
            openQuestion(question)
        } label: {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.x3) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                    Text(question.question)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(question.topic.title)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }

                Spacer(minLength: DesignTokens.Spacing.x2)

                Image(systemName: "chevron.right")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, DesignTokens.Spacing.x2)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(SidebarRowButtonStyle())
        .padding(.horizontal, -DesignTokens.Spacing.x3)
        .accessibilityHint(Text("查看回答"))
    }
}
