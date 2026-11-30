import SwiftUI

/// A themed replacement for a pop-up button, for choices with too many options for a
/// `SegmentedControl`. The trigger is a quiet field showing the current choice; the list opens in a
/// popover drawn with the design tokens instead of the system menu's accent highlight.
///
/// Keyboard: the trigger opens with Space (Full Keyboard Access) or a click; in the list the arrow
/// keys move, Return chooses and Escape closes. VoiceOver reads the trigger as the setting's name
/// with the current choice as its value, and each option as a button that is selected or not.
package struct SelectMenu<Value: Hashable>: View {
    package struct Option: Identifiable {
        package let id: Value
        package let title: String
        package let detail: String?

        package init(_ title: String, value: Value, detail: String? = nil) {
            self.id = value
            self.title = title
            self.detail = detail
        }
    }

    package struct Section: Identifiable {
        package let id: Int
        package let title: String?
        package let options: [Option]

        package init(_ title: String? = nil, id: Int = 0, options: [Option]) {
            self.id = id
            self.title = title
            self.options = options
        }
    }

    let title: String
    let sections: [Section]
    let placeholder: String?
    @Binding var selection: Value

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPresented = false
    @State private var isHovered = false
    @State private var triggerWidth: CGFloat = 0

    package init(
        _ title: String, selection: Binding<Value>, options: [Option], placeholder: String? = nil
    ) {
        self.init(title, selection: selection, sections: [Section(options: options)], placeholder: placeholder)
    }

    package init(
        _ title: String, selection: Binding<Value>, sections: [Section], placeholder: String? = nil
    ) {
        self.title = title
        self.sections = sections
        self.placeholder = placeholder
        self._selection = selection
    }

    private var selectedTitle: String {
        sections.lazy.flatMap(\.options).first { $0.id == selection }?.title
            ?? placeholder ?? "—"
    }

    package var body: some View {
        Button {
            guard isEnabled else { return }
            isPresented.toggle()
        } label: {
            SelectMenuTrigger(
                text: selectedTitle, isOpen: isPresented, isHovered: isHovered && isEnabled,
                compact: controlSize == .small || controlSize == .mini)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { inside in
            withAnimation(
                DesignTokens.Motion.animation(
                    for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)
            ) { isHovered = inside }
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { triggerWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { triggerWidth = $0 }
            }
        }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            SelectMenuList(
                title: title, sections: sections, selection: selection,
                width: min(max(triggerWidth, 220), 380),
                choose: { value in
                    if value != selection { selection = value }
                    isPresented = false
                },
                dismiss: { isPresented = false })
        }
        .accessibilityLabel(title)
        .accessibilityValue(selectedTitle)
        .accessibilityHint(String(localized: "打开选项列表"))
    }
}

/// The closed control: the current choice and the up-and-down chevrons of a pop-up button, on the
/// same quiet fill and hairline as the segmented rails.
struct SelectMenuTrigger: View {
    let text: String
    let isOpen: Bool
    let isHovered: Bool
    let compact: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: compact ? 12 : DesignTokens.TypeSize.body, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: compact ? 8 : 9, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: compact ? 24 : 28)
        .background {
            ZStack {
                shape.fill(DesignTokens.Colors.hoverFill)
                shape.fill(DesignTokens.Colors.hoverFill).opacity(isHovered || isOpen ? 1 : 0)
            }
        }
        .overlay {
            shape.strokeBorder(
                isOpen ? DesignTokens.Colors.accentFill.opacity(0.7) : DesignTokens.Colors.hairline,
                lineWidth: 1)
        }
        .contentShape(shape)
    }
}

/// The open list. Hover and the arrow keys move one highlight; the chosen option keeps a check
/// mark, so the highlight and the current value never compete.
struct SelectMenuList<Value: Hashable>: View {
    let title: String
    let sections: [SelectMenu<Value>.Section]
    let selection: Value
    let width: CGFloat
    let choose: (Value) -> Void
    let dismiss: () -> Void

    @State private var highlighted: Value?
    @FocusState private var focused: Bool

    static var rowHeight: CGFloat { 28 }
    static var detailRowHeight: CGFloat { 40 }
    static var headerHeight: CGFloat { 24 }
    static var maxHeight: CGFloat { 340 }

    private var options: [SelectMenu<Value>.Option] { sections.flatMap(\.options) }

    /// The list's natural height, capped so long lists scroll inside the popover.
    var contentHeight: CGFloat {
        let rows = options.reduce(CGFloat.zero) {
            $0 + ($1.detail == nil ? Self.rowHeight : Self.detailRowHeight) + 2
        }
        let headers = CGFloat(sections.filter { $0.title != nil }.count) * Self.headerHeight
        return min(rows + headers + 12, Self.maxHeight)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(sections) { section in
                        if let header = section.title {
                            Text(header)
                                .font(DesignTokens.TypeSize.metadataFont)
                                .foregroundStyle(DesignTokens.Colors.textTertiary)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(height: Self.headerHeight, alignment: .bottomLeading)
                                .accessibilityAddTraits(.isHeader)
                        }
                        ForEach(section.options) { option in
                            row(option).id(option.id)
                        }
                    }
                }
                .padding(6)
            }
            .frame(width: width, height: contentHeight)
            .focusable()
            .focused($focused)
            .selectMenuFocusEffectDisabled()
            .onMoveCommand { direction in
                switch direction {
                case .up: move(-1, proxy: proxy)
                case .down: move(1, proxy: proxy)
                default: break
                }
            }
            .onExitCommand { dismiss() }
            .background {
                // Return chooses the highlighted option; the button itself is never seen.
                Button {
                    if let highlighted { choose(highlighted) }
                } label: {
                    EmptyView()
                }
                .keyboardShortcut(.defaultAction)
                .opacity(0)
                .accessibilityHidden(true)
            }
            .onAppear {
                highlighted = selection
                focused = true
                proxy.scrollTo(selection, anchor: .center)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func row(_ option: SelectMenu<Value>.Option) -> some View {
        let selected = option.id == selection
        let active = option.id == highlighted
        return Button {
            choose(option.id)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(DesignTokens.Colors.accentText)
                    .frame(width: 12)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.system(size: DesignTokens.TypeSize.body, weight: selected ? .semibold : .regular))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let detail = option.detail {
                        Text(detail)
                            .font(DesignTokens.TypeSize.metadataFont)
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(
                height: option.detail == nil ? Self.rowHeight : Self.detailRowHeight,
                alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(DesignTokens.Colors.accentSurface)
                    .opacity(active ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { highlighted = option.id } }
        .accessibilityLabel(option.title)
        .accessibilityValue(option.detail ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func move(_ step: Int, proxy: ScrollViewProxy) {
        let ids = options.map(\.id)
        guard !ids.isEmpty else { return }
        let current = highlighted.flatMap { ids.firstIndex(of: $0) }
        let next = current.map { min(max($0 + step, 0), ids.count - 1) } ?? (step > 0 ? 0 : ids.count - 1)
        highlighted = ids[next]
        proxy.scrollTo(ids[next])
    }
}

extension View {
    /// The list draws its own highlight; the system focus ring would outline the whole popover.
    @ViewBuilder
    fileprivate func selectMenuFocusEffectDisabled() -> some View {
        if #available(macOS 14.0, *) {
            focusEffectDisabled()
        } else {
            self
        }
    }
}
