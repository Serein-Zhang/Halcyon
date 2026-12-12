import HalcyonCore
import HalcyonUI
import SwiftUI

struct HelpTopicBar: View {
    @Binding var topic: HelpTopic

    var body: some View {
        CategoryTabs(
            String(localized: "帮助主题"),
            iconOptions: HelpTopic.allCases.map { topic in
                CategoryTabs<HelpTopic>.Option(topic.title, value: topic, symbol: topic.symbol)
            },
            selection: $topic
        )
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct HelpResultsSummary: View {
    let results: HelpResults
    let jump: (HelpSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text("找到 \(results.count) 条结果")
                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                .foregroundStyle(DesignTokens.Colors.textSecondary)

            if results.count > 0 {
                HelpFlowLayout(spacing: DesignTokens.Spacing.x2, lineSpacing: DesignTokens.Spacing.x2) {
                    ForEach(HelpSection.allCases) { section in
                        if results.shows(section) {
                            HelpResultsSectionButton(
                                section: section,
                                count: results.count(in: section),
                                action: { jump(section) }
                            )
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("搜索结果分组")
            }
        }
    }
}

/// A filled lozenge per section with matches: the section and how many matched.
private struct HelpResultsSectionButton: View {
    let section: HelpSection
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.x1 + 2) {
                Text(section.title)
                Text(verbatim: String(count))
                    .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        }
        .buttonStyle(SoftButtonStyle())
        .accessibilityLabel(Text(section.title))
        .accessibilityValue(Text(verbatim: String(count)))
        .accessibilityHint("跳到这一组结果")
    }
}

struct HelpOutlineItem: Identifiable {
    let id: HelpAnchor
    let title: String
}

enum HelpOutline {
    static func items(for topic: HelpTopic, results: HelpResults) -> [HelpOutlineItem] {
        switch topic {
        case .start:
            var items = [
                HelpOutlineItem(id: .startSteps, title: String(localized: "开始使用"))
            ]
            if !results.featuredQuestions.isEmpty {
                items.append(HelpOutlineItem(id: .startTasks, title: String(localized: "常用任务")))
            }
            if !results.featuredShortcuts.isEmpty {
                items.append(
                    HelpOutlineItem(id: .startShortcuts, title: String(localized: "常用快捷键")))
            }
            return items

        case .basics:
            var items: [HelpOutlineItem] = []
            if !results.statusWords.isEmpty {
                items.append(HelpOutlineItem(id: .basicsStatus, title: String(localized: "状态词")))
            }
            if !results.readings.isEmpty {
                items.append(
                    HelpOutlineItem(id: .basicsReadings, title: String(localized: "读数的含义")))
            }
            return items

        case .questions:
            return HelpQuestion.Topic.allCases.compactMap { topic in
                guard results.questions.contains(where: { $0.topic == topic }) else { return nil }
                return HelpOutlineItem(id: .questions(topic), title: topic.title)
            }

        case .shortcuts:
            return HelpShortcut.Group.allCases.compactMap { group in
                guard results.shortcuts.contains(where: { $0.group == group }) else { return nil }
                return HelpOutlineItem(id: .shortcuts(group), title: group.title)
            }

        case .modules, .contact:
            return []
        }
    }
}

struct HelpOutlineColumn: View {
    let items: [HelpOutlineItem]
    let jump: (HelpAnchor) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            Text("本页内容")
                .font(.system(size: 12))
                .foregroundStyle(DesignTokens.Colors.textTertiary)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                ForEach(items) { item in
                    HelpOutlineLink(item: item, jump: jump)
                }
            }
            .padding(.leading, DesignTokens.Spacing.x3)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(DesignTokens.Colors.hairline)
                    .frame(width: 1)
            }
        }
        .frame(width: HelpLayout.outlineWidth, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("本页目录")
    }
}

private struct HelpOutlineLink: View {
    let item: HelpOutlineItem
    let jump: (HelpAnchor) -> Void

    var body: some View {
        Button {
            jump(item.id)
        } label: {
            Text(item.title)
                .font(.system(size: 12))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(QuietButtonStyle())
        .accessibilityHint("跳到这一节")
    }
}
