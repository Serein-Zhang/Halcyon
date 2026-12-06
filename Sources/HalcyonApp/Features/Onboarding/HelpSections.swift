import HalcyonCore
import HalcyonUI
import SwiftUI

enum HelpLayout {
    static let sectionSpacing: CGFloat = 40
    /// Answers, shortcut tables and links keep a comfortable line length on wide windows.
    static let readableWidth = DesignTokens.Layout.formMaxWidth
}

// MARK: - Page structure

/// One section of the help page: a header row naming it, an optional trailing action, then its
/// content. The section is its identity, so the index can scroll to it.
struct HelpSectionBlock<Trailing: View, Content: View>: View {
    let section: HelpSection
    let trailing: Trailing
    let content: Content

    init(
        _ section: HelpSection, @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.section = section
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                Image(systemName: section.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(section.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: DesignTokens.Spacing.x3)
                trailing
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(section)
    }
}

extension HelpSectionBlock where Trailing == EmptyView {
    init(_ section: HelpSection, @ViewBuilder content: () -> Content) {
        self.init(section, trailing: { EmptyView() }, content: content)
    }
}

/// Links to the sections under the page title, on one line when they fit and two otherwise.
struct HelpSectionIndex: View {
    let jump: (HelpSection) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(HelpSection.allCases)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                row(Array(HelpSection.allCases.prefix(3)))
                row(Array(HelpSection.allCases.dropFirst(3)))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("本页目录")
    }

    private func row(_ sections: [HelpSection]) -> some View {
        HStack(spacing: DesignTokens.Spacing.x4 + 2) {
            ForEach(sections) { section in
                Button {
                    jump(section)
                } label: {
                    Text(section.title)
                        .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                }
                .buttonStyle(QuietButtonStyle(isLink: true))
                .accessibilityHint("跳到这一节")
            }
        }
        .fixedSize()
    }
}

/// A search with no match: say so, and offer the place to ask instead.
struct HelpNoResults: View {
    var body: some View {
        VStack(spacing: DesignTokens.Spacing.x2) {
            EmptyStateView(
                symbol: "magnifyingglass", title: String(localized: "没有找到相关帮助"),
                message: String(localized: "换个关键词试试，或者在 GitHub Issues 提问。"))
            Link(destination: HelpLinks.issues) {
                HStack(spacing: 4) {
                    Text("打开 GitHub Issues")
                    Image(systemName: "arrow.up.right")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(QuietButtonStyle(isLink: true))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignTokens.Spacing.x4)
    }
}

/// Fine print that closes a card under a hairline, as in Settings.
private struct HelpFootnote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x3) {
            HairlineDivider()
            HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Spacing.x2) {
                Image(systemName: "info.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, DesignTokens.Spacing.x1)
    }
}

// MARK: - Basics

/// The state words, then the readings they are made from.
struct HelpBasics: View {
    let statusWords: [HelpStatusWord]
    let readings: [HelpReading]

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
            if !statusWords.isEmpty {
                HelpStatusWordsCard(words: statusWords)
            }
            if !readings.isEmpty {
                HelpReadingsCard(readings: readings)
            }
        }
    }
}

/// The three words side by side, each in its own color, with the signals that raise it.
private struct HelpStatusWordsCard: View {
    let words: [HelpStatusWord]

    var body: some View {
        DesignCard(hoverable: false) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x1) {
                CardHeaderRow(String(localized: "状态词"), symbol: "circle.dotted")
                Text("概览和菜单栏面板的顶部会用一个词概括这台 Mac 当前的状况，并写明原因。")
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } content: {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.x6) { columns }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4 + 2) { columns }
            }
            .padding(.vertical, DesignTokens.Spacing.x1)
        } footer: {
            HelpFootnote(
                String(localized: "已知异常优先于缺测提示；多个信号按严重程度显示，危急热压力优先。风扇失败或异常交回时优先说明原因。异常消退后先显示「微澜」；关键读数齐全且无异常连续满 1 分钟，才回到「清晏」，期间缺测或异常会重置计时。"))
        }
    }

    private var columns: some View {
        ForEach(words) { word in
            HelpStatusWordColumn(word: word)
                .frame(minWidth: 220, idealWidth: 240, maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

private struct HelpStatusWordColumn: View {
    let word: HelpStatusWord

    var body: some View {
        let color = Self.color(for: word.level)
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
            HStack(spacing: 7) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(word.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(color)
            }
            Text(word.summary)
                .font(DesignTokens.TypeSize.bodyFont.weight(.medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(word.signals, id: \.self) { signal in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(verbatim: "·")
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .accessibilityHidden(true)
                        Text(signal)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 12))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The same colors the overview, sidebar and menu-bar panel give each level.
    static func color(for level: StatusWord.Level) -> Color {
        switch level {
        case .clear: DesignTokens.Colors.accent
        case .attention: DesignTokens.Colors.statusAttention
        case .elevated: DesignTokens.Colors.statusElevated
        case .critical: DesignTokens.Colors.statusCritical
        }
    }
}

/// Temperature, thermal pressure and fan speed stay apart; "—" stands for what cannot be read.
private struct HelpReadingsCard: View {
    let readings: [HelpReading]

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(String(localized: "读数的含义"), symbol: "gauge.with.dots.needle.33percent")
        } content: {
            LazyVGrid(
                columns: [
                    GridItem(
                        .adaptive(minimum: 300), spacing: DesignTokens.Spacing.x6,
                        alignment: .topLeading)
                ],
                alignment: .leading, spacing: DesignTokens.Spacing.x4
            ) {
                ForEach(readings) { reading in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: reading.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .frame(width: 18)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(reading.title)
                                .font(DesignTokens.TypeSize.cardTitleFont)
                                .foregroundStyle(DesignTokens.Colors.textPrimary)
                            Text(reading.detail)
                                .font(.system(size: 12))
                                .foregroundStyle(DesignTokens.Colors.textSecondary)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Settings actions offered only when the user can finish the task there.
enum HelpSettingsLink {
    case modules
    case hotkeys

    @MainActor
    static func forModule(_ page: SidebarPage, model: AppModel) -> Self? {
        model.isVisible(page) ? nil : .modules
    }

    static func forShortcut(_ row: HelpShortcut, hotkeys: HotkeysConfiguration?) -> Self? {
        guard let action = row.hotkey, let hotkeys, hotkeys[action] == nil else { return nil }
        return .hotkeys
    }

    @MainActor
    func open(in model: AppModel) {
        switch self {
        case .modules: model.openSettings(.modules)
        case .hotkeys: model.openSettings(.hotkeys)
        }
    }
}

// MARK: - Modules

/// Module cards in equal-height rows: three columns when they fit, then two, then one.
struct HelpModuleGrid: View {
    let guides: [HelpModuleGuide]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            rows(columns: 3)
            rows(columns: 2)
            rows(columns: 1)
        }
    }

    private func rows(columns: Int) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
            ForEach(Array(stride(from: 0, to: guides.count, by: columns)), id: \.self) { start in
                let row = guides[start..<min(start + columns, guides.count)]
                HStack(alignment: .top, spacing: DesignTokens.Spacing.cardGap) {
                    ForEach(row) { guide in
                        HelpModuleCard(guide: guide)
                            .frame(
                                minWidth: 220, idealWidth: 260, maxWidth: .infinity,
                                maxHeight: .infinity, alignment: .topLeading)
                    }
                    // Keeps a short last row's cards as wide as the ones above.
                    ForEach(row.count..<columns, id: \.self) { _ in
                        Color.clear
                            .frame(minWidth: 220, idealWidth: 260, maxWidth: .infinity, maxHeight: 0)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// What a page is for. The card opens the page; a module that is off says where to turn it on.
private struct HelpModuleCard: View {
    let guide: HelpModuleGuide

    @EnvironmentObject private var model: AppModel

    var body: some View {
        let page = guide.page
        let settingsLink = HelpSettingsLink.forModule(page, model: model)
        let isOn = settingsLink == nil
        let card = DesignCard(hoverable: isOn, action: isOn ? { model.selection = page } : nil) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                HStack(spacing: DesignTokens.Spacing.x2) {
                    Image(systemName: page.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(
                            isOn ? DesignTokens.Colors.textSecondary : DesignTokens.Colors.textTertiary)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    Text(page.title)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(
                            isOn ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textSecondary)
                    Spacer(minLength: DesignTokens.Spacing.x2)
                    if isOn {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .accessibilityHidden(true)
                    } else {
                        Text("已关闭")
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                }
                Text(guide.summary)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let settingsLink {
                    Button("可在「设置 › 模块」中打开。") { settingsLink.open(in: model) }
                        .buttonStyle(QuietButtonStyle(isLink: true))
                        .font(DesignTokens.TypeSize.metadataFont)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("打开模块设置：\(page.title)")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        if isOn {
            card
                .accessibilityLabel(Text("打开\(page.title)"))
                .accessibilityHint(Text(guide.summary))
        } else {
            card.accessibilityElement(children: .contain)
        }
    }
}

// MARK: - Questions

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
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(topics.enumerated()), id: \.element) { index, topic in
                let items = questions.filter { $0.topic == topic }
                Text(topic.title)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .padding(.top, index == 0 ? 0 : DesignTokens.Spacing.x6)
                    .padding(.bottom, DesignTokens.Spacing.x1)
                    .accessibilityAddTraits(.isHeader)
                ForEach(items) { question in
                    DisclosureGroup(isExpanded: expansion(question)) {
                        answer(question)
                    } label: {
                        label(question)
                    }
                    if question.id != items.last?.id {
                        HairlineDivider().padding(.leading, FAQLayout.textInset)
                    }
                }
            }
        }
        .disclosureGroupStyle(FAQDisclosureStyle())
        .frame(maxWidth: HelpLayout.readableWidth, alignment: .leading)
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
        self.font(DesignTokens.TypeSize.bodyFont)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .lineSpacing(5)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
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

// MARK: - Shortcuts

/// Shortcut groups in two columns where they fit. Page shortcuts of modules that are off are
/// already left out; global shortcuts show what the user recorded in Settings.
struct HelpShortcutTable: View {
    let shortcuts: [HelpShortcut]
    var hotkeysStore = HotkeysStore()

    /// The recorded global shortcuts; nil before loading or if the configuration is unreadable.
    @State private var hotkeys: HotkeysConfiguration?

    var body: some View {
        let groups = HelpShortcut.Group.allCases.filter { group in
            shortcuts.contains { $0.group == group }
        }
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 360), spacing: 32, alignment: .topLeading)],
            alignment: .leading, spacing: 28
        ) {
            ForEach(groups, id: \.self) { group in
                HelpShortcutGroup(
                    group: group, rows: shortcuts.filter { $0.group == group }, hotkeys: hotkeys)
            }
        }
        .frame(maxWidth: HelpLayout.readableWidth, alignment: .leading)
        .onAppear(perform: loadHotkeys)
        .onReceive(NotificationCenter.default.publisher(for: .hotkeysConfigurationDidChange)) { _ in
            loadHotkeys()
        }
    }

    private func loadHotkeys() {
        hotkeys = try? hotkeysStore.load()
    }
}

private struct HelpShortcutGroup: View {
    let group: HelpShortcut.Group
    let rows: [HelpShortcut]
    let hotkeys: HotkeysConfiguration?
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(group.title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .padding(.bottom, DesignTokens.Spacing.x1)
                .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                if let settingsLink = HelpSettingsLink.forShortcut(row, hotkeys: hotkeys) {
                    shortcutRow(row) {
                        HStack(spacing: DesignTokens.Spacing.x2) {
                            Text("未设置")
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                            Button("去设置") { settingsLink.open(in: model) }
                                .buttonStyle(QuietButtonStyle(isLink: true))
                                .accessibilityLabel("打开快捷键设置：\(row.title)")
                        }
                        .font(DesignTokens.TypeSize.metadataFont)
                        .fixedSize()
                    }
                } else {
                    shortcutRow(row) { keys(for: row) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(row.title))
                        .accessibilityValue(Text(spokenKeys(for: row)))
                }
                if row.id != rows.last?.id {
                    HairlineDivider()
                }
            }
            if let note = group.note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, DesignTokens.Spacing.x2)
            }
        }
    }

    private func shortcutRow<Trailing: View>(
        _ row: HelpShortcut, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: DesignTokens.Spacing.x3) {
            Text(row.title)
                .font(DesignTokens.TypeSize.bodyFont)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: DesignTokens.Spacing.x2)
            trailing()
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
    }

    @ViewBuilder private func keys(for row: HelpShortcut) -> some View {
        if let action = row.hotkey {
            if let shortcut = hotkeys?[action] {
                HelpKeyCombinations(combinations: [Self.caps(shortcut.displayName)])
            } else {
                Text(verbatim: DisplayFormat.unavailable)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
            }
        } else {
            HelpKeyCombinations(combinations: row.combinations)
        }
    }

    private func spokenKeys(for row: HelpShortcut) -> String {
        guard let action = row.hotkey else {
            let names = row.combinations.map(HelpKeys.spoken)
            guard names.count == 2 else { return names.first ?? "" }
            return String(localized: "\(names[0]) 或 \(names[1])")
        }
        guard let hotkeys else { return String(localized: "无法读取") }
        return hotkeys[action]?.accessibilityDescription ?? String(localized: "未设置")
    }

    /// "⌃⌥K" becomes one cap per modifier, then the key, which may be a word such as F12.
    private static func caps(_ display: String) -> [String] {
        let modifiers = display.prefix { "⌃⌥⇧⌘".contains($0) }
        let key = display.dropFirst(modifiers.count)
        return modifiers.map(String.init) + (key.isEmpty ? [] : [String(key)])
    }
}

/// Key caps for each combination, in the order the menus show the modifiers.
private struct HelpKeyCombinations: View {
    let combinations: [[String]]

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            ForEach(Array(combinations.enumerated()), id: \.offset) { index, keys in
                if index > 0 {
                    Text("或")
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textTertiary)
                }
                HStack(spacing: 3) {
                    ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                        cap(key)
                    }
                }
            }
        }
        .fixedSize()
    }

    private func cap(_ key: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.capsule, style: .continuous)
        return Text(verbatim: key)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .frame(minWidth: 12)
            .padding(.horizontal, 5)
            .frame(height: 20)
            .background(DesignTokens.Colors.hoverFill, in: shape)
            .overlay { shape.strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1) }
    }
}

// MARK: - Feedback and about

/// Where to report a problem, get a release, read the source or the privacy details.
struct HelpLinkList: View {
    let links: [HelpLink]
    let showPrivacy: () -> Void

    var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 280), spacing: 32, alignment: .topLeading)],
            alignment: .leading, spacing: DesignTokens.Spacing.x1
        ) {
            ForEach(links) { link in
                HelpLinkRow(link: link, showPrivacy: showPrivacy)
            }
        }
        .frame(maxWidth: HelpLayout.readableWidth, alignment: .leading)
    }
}

/// A quiet row whose surface appears only under the pointer. Web pages carry an outward arrow.
private struct HelpLinkRow: View {
    let link: HelpLink
    let showPrivacy: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            switch link.destination {
            case .web(let url): openURL(url)
            case .privacy: showPrivacy()
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.x3) {
                Image(systemName: link.symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.title)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(link.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DesignTokens.Spacing.x2)
                Image(systemName: webURL == nil ? "chevron.right" : "arrow.up.right")
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, DesignTokens.Spacing.x2)
        }
        .buttonStyle(SidebarRowButtonStyle())
        .padding(.horizontal, -DesignTokens.Spacing.x3)
        .help(webURL?.absoluteString ?? link.detail)
        .accessibilityLabel(Text(link.title))
        .accessibilityHint(webURL == nil ? Text(link.detail) : Text("在浏览器中打开"))
    }

    private var webURL: URL? {
        if case .web(let url) = link.destination { url } else { nil }
    }
}

/// The page's closing line: the app and its version, and who made it.
struct HelpColophon: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.x4) {
            HairlineDivider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DesignTokens.Spacing.x4) {
                    identity
                    Spacer(minLength: DesignTokens.Spacing.x4)
                    credit
                }
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                    identity
                    credit
                }
            }
        }
        .padding(.top, DesignTokens.Spacing.x2)
    }

    private var identity: some View {
        HStack(spacing: DesignTokens.Spacing.x2) {
            BrandGlyph()
                .fill(DesignTokens.Colors.accent)
                .frame(width: 14, height: 14)
                .accessibilityHidden(true)
            Text("清晏 · Halcyon")
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            Text("版本 \(AppVersion.current.display)")
                .font(DesignTokens.TypeSize.metadataFont.monospacedDigit())
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .textSelection(.enabled)
        }
        .fixedSize()
    }

    private var credit: some View {
        HStack(spacing: DesignTokens.Spacing.x1 + 2) {
            Text("作者")
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityHidden(true)
            Link(destination: HelpLinks.author) {
                HStack(spacing: 2) {
                    Text(verbatim: HelpLinks.authorName)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(QuietButtonStyle(isLink: true))
            .help("在浏览器中打开作者的 GitHub 主页")
            .accessibilityLabel(Text("作者 \(HelpLinks.authorName)"))
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .fixedSize()
    }
}
