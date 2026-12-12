import HalcyonCore
import HalcyonUI
import SwiftUI

/// Questions grouped by topic. Numbers stay with their questions while a search hides others.
struct HelpQuestionList: View {
    let questions: [HelpQuestion]
    let numbers: [String: Int]
    let expansion: (HelpQuestion) -> Binding<Bool>
    let showPrivacy: () -> Void

    var body: some View {
        let topics = HelpQuestion.Topic.allCases.filter { topic in
            questions.contains { $0.topic == topic }
        }
        VStack(alignment: .leading, spacing: HelpLayout.groupSpacing) {
            ForEach(topics, id: \.self) { topic in
                let items = questions.filter { $0.topic == topic }
                VStack(alignment: .leading, spacing: 0) {
                    HelpGroupHeading(topic.title)
                        .id(HelpAnchor.questions(topic))
                        .padding(.bottom, DesignTokens.Spacing.x1)
                    ForEach(items) { question in
                        DisclosureGroup(isExpanded: expansion(question)) {
                            answer(question)
                        } label: {
                            label(question)
                        }
                        .id(HelpAnchor.question(question.id))
                        if question.id != items.last?.id {
                            HairlineDivider().padding(.leading, FAQLayout.textInset)
                        }
                    }
                }
            }
        }
        .disclosureGroupStyle(FAQDisclosureStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func label(_ question: HelpQuestion) -> some View {
        HStack(spacing: FAQLayout.indexSpacing) {
            Text(verbatim: numbers[question.id].map { String(format: "%02d", $0) } ?? "")
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .frame(width: FAQLayout.indexWidth, alignment: .leading)
                .accessibilityHidden(true)
            Text(question.question)
                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func answer(_ question: HelpQuestion) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            ForEach(question.answer, id: \.self) { paragraph in
                Text(paragraph)
            }
            switch question.action {
            case let .web(title, url):
                Link(destination: url) {
                    HStack(spacing: 4) {
                        Text(title)
                        Image(systemName: "arrow.up.right")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .accessibilityHidden(true)
                    }
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .padding(.top, 2)
            case .privacy:
                Button("隐私说明…", action: showPrivacy)
                    .buttonStyle(QuietButtonStyle(isLink: true))
                    .padding(.top, 2)
            case nil:
                EmptyView()
            }
        }
        .faqAnswer()
    }
}

private enum FAQLayout {
    static let indexWidth: CGFloat = 24
    static let indexSpacing: CGFloat = 12
    /// Answers and dividers align with the question text.
    static let textInset = indexWidth + indexSpacing
}

private extension View {
    func faqAnswer() -> some View {
        helpProse()
    }
}

/// A question row the whole width of the list: it lights up under the pointer, its chevron
/// turns as the answer opens beneath the question text.
private struct FAQDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        FAQDisclosure(configuration: configuration)
    }
}

private struct FAQDisclosure: View {
    let configuration: DisclosureGroupStyleConfiguration

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let expanded = configuration.isExpanded
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(DesignTokens.Motion.animation(for: .standard, reduceMotion: reduceMotion)) {
                    configuration.isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    configuration.label
                    Spacer(minLength: 8)
                    Image(systemName: reduceMotion && expanded ? "chevron.down" : "chevron.right")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                        .rotationEffect(.degrees(reduceMotion ? 0 : expanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, DesignTokens.Spacing.x2)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(SidebarRowButtonStyle())
            .padding(.horizontal, -DesignTokens.Spacing.x3)
            .accessibilityValue(expanded ? String(localized: "已展开") : String(localized: "已收起"))
            if expanded {
                configuration.content
                    .padding(.leading, FAQLayout.textInset)
                    .padding(.trailing, 28)
                    .padding(.bottom, DesignTokens.Spacing.x4)
                    .transition(.opacity)
            }
        }
    }
}
