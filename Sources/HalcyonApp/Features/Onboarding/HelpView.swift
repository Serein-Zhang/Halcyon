import HalcyonCore
import HalcyonUI
import SwiftUI

/// Help: what the state words and readings mean, what each page is for, answers, shortcuts and
/// where to go next. The search in the title row narrows every section at once; without a
/// search, a row of section links jumps down the page.
struct HelpView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query: String
    @State private var showingPrivacy = false
    /// Questions shown opposite to their default. While browsing only the first question starts
    /// open; while searching every match does. A new query starts from the defaults again.
    @State private var toggledQuestions: Set<String> = []

    private let content = HelpContent.shared

    init(initialQuery: String = "") {
        _query = State(initialValue: initialQuery)
    }

    var body: some View {
        let results = HelpResults(content, query: query, enabledModules: model.enabledModules)
        ScrollViewReader { reader in
            ScrollView {
                PageScaffold(
                    title: String(localized: "帮助"),
                    subtitle: String(localized: "读数的含义、模块的用法、常见问题与快捷键"),
                    actions: { HelpSearchField(query: $query) }
                ) {
                    VStack(alignment: .leading, spacing: HelpLayout.sectionSpacing) {
                        if !results.isSearching {
                            HelpSectionIndex { section in
                                withAnimation(reduceMotion ? nil : DesignTokens.Motion.standard) {
                                    reader.scrollTo(section, anchor: .top)
                                }
                            }
                        } else if results.isEmpty {
                            HelpNoResults()
                        } else {
                            Text("找到 \(results.count) 条结果")
                                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                        }
                        sections(results)
                        HelpColophon()
                    }
                }
            }
        }
        .background(DesignTokens.Colors.canvas)
        .tint(DesignTokens.Colors.accent)
        .onChange(of: query) { _ in toggledQuestions = [] }
        .sheet(isPresented: $showingPrivacy) {
            PrivacyDetailsView()
        }
    }

    @ViewBuilder private func sections(_ results: HelpResults) -> some View {
        if results.shows(.basics) {
            HelpSectionBlock(.basics) {
                if !results.isSearching {
                    Button("重新查看首次启动引导…") { model.showOnboarding = true }
                        .buttonStyle(QuietButtonStyle(isLink: true))
                }
            } content: {
                HelpBasics(statusWords: results.statusWords, readings: results.readings)
            }
        }
        if results.shows(.modules) {
            HelpSectionBlock(.modules) {
                HelpModuleGrid(guides: results.modules)
            }
        }
        if results.shows(.questions) {
            HelpSectionBlock(.questions) {
                HelpQuestionList(
                    questions: results.questions, numbers: content.questionNumbers,
                    expansion: { expansion(of: $0, searching: results.isSearching) },
                    showPrivacy: { showingPrivacy = true })
            }
        }
        if results.shows(.shortcuts) {
            HelpSectionBlock(.shortcuts) {
                HelpShortcutTable(shortcuts: results.shortcuts)
            }
        }
        if results.shows(.contact) {
            HelpSectionBlock(.contact) {
                HelpLinkList(links: results.links, showPrivacy: { showingPrivacy = true })
            }
        }
    }

    private func expansion(of question: HelpQuestion, searching: Bool) -> Binding<Bool> {
        let opensByDefault = searching || question.id == content.questions.first?.id
        return Binding(
            get: { opensByDefault != toggledQuestions.contains(question.id) },
            set: { isOpen in
                if isOpen == opensByDefault {
                    toggledQuestions.remove(question.id)
                } else {
                    toggledQuestions.insert(question.id)
                }
            })
    }
}

/// The page's search field, as tall as page actions elsewhere; it outlines while it has focus.
private struct HelpSearchField: View {
    @Binding var query: String
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            TextField("", text: $query, prompt: Text("搜索帮助"))
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityLabel("搜索帮助")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                .buttonStyle(.plain)
                .help("清除搜索")
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 220, height: 30)
        .background(DesignTokens.Colors.surfaceRaised, in: shape)
        .overlay {
            shape.strokeBorder(DesignTokens.Colors.accentFill.opacity(focused ? 0.7 : 0), lineWidth: 1)
        }
    }
}
