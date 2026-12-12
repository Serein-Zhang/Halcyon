import Foundation
import HalcyonCore
import HalcyonUI
import SwiftUI

/// 帮助页：固定页头、按主题阅读，并可在宽屏上通过目录跳转。
struct HelpView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var query: String
    @State private var topic: HelpTopic
    @State private var showingPrivacy = false
    /// 浏览时只有第一题默认展开，搜索时全部展开；每次查询变化都恢复默认状态。
    @State private var toggledQuestions: Set<String> = []
    @State private var scrollRequest: HelpAnchor?

    private let content = HelpContent.shared
    private let hotkeysStore: HotkeysStore

    init(
        initialQuery: String = "", initialTopic: HelpTopic = .start,
        hotkeysStore: HotkeysStore = HotkeysStore()
    ) {
        _query = State(initialValue: initialQuery)
        _topic = State(initialValue: initialTopic)
        self.hotkeysStore = hotkeysStore
    }

    var body: some View {
        let results = HelpResults(content, query: query, enabledModules: model.enabledModules)

        VStack(spacing: 0) {
            PageScaffold(
                title: String(localized: "帮助"),
                subtitle: String(localized: "读数的含义、模块的用法、常见问题与快捷键"),
                actions: { HelpSearchField(query: $query) }
            ) {
                if results.isSearching {
                    HelpResultsSummary(results: results) { section in
                        scrollRequest = .section(section)
                    }
                } else {
                    HelpTopicBar(topic: $topic)
                }
            }

            HairlineDivider()

            GeometryReader { geometry in
                let outlineItems = HelpOutline.items(for: topic, results: results)
                let showsOutline = geometry.size.width >= HelpLayout.wideThreshold
                    && !results.isSearching && outlineItems.count >= 3
                let readingLeading = max(
                    DesignTokens.Spacing.pagePadding,
                    (geometry.size.width - DesignTokens.Layout.pageMaxWidth) / 2
                )

                ScrollViewReader { reader in
                    ZStack(alignment: .topLeading) {
                        ScrollView {
                            readingContent(results)
                        }

                        if showsOutline {
                            HelpOutlineColumn(items: outlineItems) { anchor in
                                scrollRequest = anchor
                            }
                            .frame(width: HelpLayout.outlineWidth, alignment: .leading)
                            .offset(
                                x: readingLeading + HelpLayout.readingWidth + HelpLayout.outlineGap,
                                y: DesignTokens.Spacing.x6
                            )
                        }
                    }
                    .onChange(of: topic) { _ in
                        if topic == .questions, case .some(.question(_)) = scrollRequest {
                            return
                        }
                        scrollRequest = .top
                    }
                    .onChange(of: scrollRequest) { anchor in
                        guard let anchor else { return }
                        DispatchQueue.main.async {
                            guard scrollRequest == anchor else { return }
                            withAnimation(reduceMotion ? nil : DesignTokens.Motion.standard) {
                                reader.scrollTo(anchor, anchor: .top)
                            }
                            scrollRequest = nil
                        }
                    }
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accent)
        .onChange(of: query) { _ in
            toggledQuestions = []
        }
        .sheet(isPresented: $showingPrivacy) {
            PrivacyDetailsView()
        }
    }

    @ViewBuilder
    private func readingContent(_ results: HelpResults) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            Color.clear
                .frame(height: 1)
                .id(HelpAnchor.top)

            if results.isSearching {
                if results.isEmpty {
                    HelpNoResults()
                } else {
                    ForEach(HelpSection.allCases.filter { results.shows($0) }) { section in
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
                            searchSectionHeading(section, results: results)
                            searchSectionContent(section, results: results)
                        }
                        .id(HelpAnchor.section(section))
                    }
                }
            } else {
                HelpTopicHeading(topic)
                topicContent(results)
            }

            HelpColophon()
        }
        .frame(maxWidth: HelpLayout.readingWidth, alignment: .leading)
        .frame(maxWidth: DesignTokens.Layout.pageMaxWidth, alignment: .leading)
        .padding(.horizontal, DesignTokens.Spacing.pagePadding)
        .padding(.vertical, DesignTokens.Spacing.x6)
        .frame(maxWidth: .infinity, alignment: .center)
        .id(topic)
    }

    private func searchSectionHeading(_ section: HelpSection, results: HelpResults) -> some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            Image(systemName: section.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
            Text(section.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(verbatim: String(results.count(in: section)))
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textTertiary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func topicContent(_ results: HelpResults) -> some View {
        switch topic {
        case .start:
            HelpStartTopic(
                steps: content.startSteps,
                tasks: results.featuredQuestions,
                shortcuts: results.featuredShortcuts,
                openQuestion: openQuestion,
                showAllShortcuts: { topic = .shortcuts },
                hotkeysStore: hotkeysStore
            )
        case .basics:
            HelpBasicsTopic(statusWords: results.statusWords, readings: results.readings)
        case .modules:
            HelpModuleList(guides: results.modules)
        case .questions:
            questionList(results)
        case .shortcuts:
            HelpShortcutTable(shortcuts: results.shortcuts, hotkeysStore: hotkeysStore)
        case .contact:
            HelpLinkList(links: results.links, showPrivacy: { showingPrivacy = true })
        }
    }

    @ViewBuilder
    private func searchSectionContent(_ section: HelpSection, results: HelpResults) -> some View {
        switch section {
        case .basics:
            HelpBasicsTopic(statusWords: results.statusWords, readings: results.readings)
        case .modules:
            HelpModuleList(guides: results.modules)
        case .questions:
            questionList(results)
        case .shortcuts:
            HelpShortcutTable(shortcuts: results.shortcuts, hotkeysStore: hotkeysStore)
        case .contact:
            HelpLinkList(links: results.links, showPrivacy: { showingPrivacy = true })
        }
    }

    private func questionList(_ results: HelpResults) -> some View {
        HelpQuestionList(
            questions: results.questions,
            numbers: content.questionNumbers,
            expansion: { expansion(of: $0, searching: results.isSearching) },
            showPrivacy: { showingPrivacy = true }
        )
    }

    private func expansion(of question: HelpQuestion, searching: Bool) -> Binding<Bool> {
        let opensByDefault = searching || question.id == content.questions.first?.id
        return Binding(
            get: { opensByDefault != toggledQuestions.contains(question.id) },
            set: { isExpanded in
                if isExpanded == opensByDefault {
                    toggledQuestions.remove(question.id)
                } else {
                    toggledQuestions.insert(question.id)
                }
            }
        )
    }

    private func openQuestion(_ question: HelpQuestion) {
        let opensByDefault = question.id == content.questions.first?.id
        if opensByDefault {
            toggledQuestions.remove(question.id)
        } else {
            toggledQuestions.insert(question.id)
        }
        topic = .questions
        scrollRequest = .question(question.id)
    }
}
