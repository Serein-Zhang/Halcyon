import SwiftUI

/// Content-sized navigation for settings. The rail keeps its identity while the page changes.
package struct CategoryTabs<Value: Hashable>: View {
    package struct Option: Identifiable {
        package let id: Value
        package let title: String
        package let symbol: String?

        package init(_ title: String, value: Value, symbol: String? = nil) {
            self.id = value
            self.title = title
            self.symbol = symbol
        }
    }

    let title: String
    let options: [Option]
    let accessibilityOptions: [SegmentedControl<Value>.Option]
    @Binding var selection: Value

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.surfaceIsActive) private var surfaceIsActive
    @Namespace private var indicator
    @StateObject private var nativeFocus = SelectionControlFocus()
    @State private var optionFrames: [Int: CGRect] = [:]
    @State private var hovered: Value?
    @State private var focusRing = FocusRingState<Value>()

    package init(
        _ title: String, options: [SegmentedControl<Value>.Option], selection: Binding<Value>
    ) {
        self.title = title
        self.options = options.map { Option($0.title, value: $0.id) }
        self.accessibilityOptions = options
        self._selection = selection
    }

    package init(
        _ title: String, iconOptions: [Option], selection: Binding<Value>
    ) {
        self.title = title
        self.options = iconOptions
        self.accessibilityOptions = iconOptions.map {
            SegmentedControl<Value>.Option($0.title, value: $0.id)
        }
        self._selection = selection
    }

    private var selectionAnimation: Animation? {
        guard surfaceIsActive else { return nil }
        return reduceMotion ? .easeInOut(duration: 0.15) : DesignTokens.Motion.standard
    }

    private var animatedSelection: Binding<Value> {
        Binding(
            get: { selection },
            set: { value in
                guard value != selection else { return }
                withAnimation(selectionAnimation) { selection = value }
            })
    }
    package var body: some View {
        AnyLayout(CategoryTabsFlow(spacing: 2)) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let isSelected = option.id == selection
                let isHovered = hovered == option.id

                Button {
                    guard isEnabled else { return }
                    focusRing.pointerDidChoose(option.id)
                    nativeFocus.requestFocus()
                    animatedSelection.wrappedValue = option.id
                } label: {
                    HStack(spacing: 6) {
                        if let symbol = option.symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(
                                    isSelected
                                        ? DesignTokens.Colors.accentText
                                        : (isHovered
                                            ? DesignTokens.Colors.textPrimary
                                            : DesignTokens.Colors.textSecondary))
                                .accessibilityHidden(true)
                                .transaction { if reduceMotion { $0.animation = nil } }
                        }
                        Text(option.title)
                            .font(.system(
                                size: 13, weight: isSelected ? .medium : .regular))
                            .foregroundStyle(
                                isSelected || isHovered
                                    ? DesignTokens.Colors.textPrimary
                                    : DesignTokens.Colors.textSecondary)
                            .transaction { if reduceMotion { $0.animation = nil } }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                    .overlay(alignment: .bottom) {
                        if isSelected {
                            GeometryReader { geometry in
                                let indicatorWidth = max(0, geometry.size.width - 28)
                                let underline = Capsule()
                                    .fill(DesignTokens.Colors.accentFill)
                                    .frame(width: indicatorWidth, height: 2)
                                    .position(
                                        x: geometry.size.width / 2,
                                        y: geometry.size.height - 1)
                                if reduceMotion {
                                    underline.transition(.opacity)
                                } else {
                                    underline.matchedGeometryEffect(
                                        id: "selected-indicator", in: indicator)
                                }
                            }
                        }
                    }
                    .overlay {
                        RoundedRectangle(
                            cornerRadius: DesignTokens.Corner.control, style: .continuous)
                            .strokeBorder(
                                DesignTokens.Focus.ring, lineWidth: DesignTokens.Focus.ringWidth)
                            .opacity(focusRing.showsRing(
                                isFocused: nativeFocus.isFocused && isSelected,
                                isEnabled: isEnabled) ? 1 : 0)
                            .allowsHitTesting(false)
                    }
                }
                .buttonStyle(SelectionOptionButtonStyle())
                .focusable(false)
                .onHover { inside in
                    guard isEnabled else { return }
                    guard surfaceIsActive else {
                        hovered = nil
                        return
                    }
                    let animation = reduceMotion
                        ? nil
                        : (inside
                            ? DesignTokens.Motion.hoverIn : DesignTokens.Motion.hoverOut)
                    withAnimation(animation) {
                        if inside { hovered = option.id }
                        else if hovered == option.id { hovered = nil }
                    }
                }
                .id(option.id)
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: SelectionOptionFramesKey.self,
                            value: [index: geometry.frame(in: .named(indicator))])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottom) {
            Rectangle()
                .fill(DesignTokens.Colors.hairline)
                .frame(height: 1)
        }
        .coordinateSpace(name: indicator)
        .onPreferenceChange(SelectionOptionFramesKey.self) { optionFrames = $0 }
        .onChange(of: isEnabled) { enabled in
            if !enabled { hovered = nil }
        }
        .onChange(of: surfaceIsActive) { active in
            if !active { hovered = nil }
        }
        .onChange(of: nativeFocus.isFocused) { focused in
            focusRing.focusDidChange(isFocused: focused)
        }
        .onChange(of: selection) { value in
            focusRing.selectionDidChange(to: value)
        }
        .accessibilityHidden(true)
        .overlay {
            SelectionAccessibilityBridge(
                title: title, options: accessibilityOptions, selection: animatedSelection,
                optionFrames: optionFrames,
                isEnabled: isEnabled, isRightToLeft: layoutDirection == .rightToLeft,
                focus: nativeFocus)
                .allowsHitTesting(false)
        }
    }
}

/// Chooses row breaks that keep the remaining space balanced instead of isolating the last tab.
enum CategoryTabsRowBalancer {
    static func endIndices(
        itemWidths: [CGFloat], availableWidth: CGFloat, spacing: CGFloat
    ) -> [Int] {
        guard !itemWidths.isEmpty else { return [] }
        guard availableWidth.isFinite else { return [itemWidths.count] }

        let availableWidth = max(0, availableWidth)
        let itemSpacing = max(0, spacing)
        var minimumSlack = Array(repeating: CGFloat.infinity, count: itemWidths.count + 1)
        var nextEnd = Array(repeating: 0, count: itemWidths.count)
        minimumSlack[itemWidths.count] = 0

        for start in stride(from: itemWidths.count - 1, through: 0, by: -1) {
            var rowWidth: CGFloat = 0
            for end in start..<itemWidths.count {
                let candidateWidth =
                    rowWidth + (end == start ? 0 : itemSpacing) + max(0, itemWidths[end])
                guard candidateWidth <= availableWidth || end == start else { break }

                let slack = max(0, availableWidth - min(candidateWidth, availableWidth))
                let cost = slack * slack + minimumSlack[end + 1]
                if cost < minimumSlack[start] {
                    minimumSlack[start] = cost
                    nextEnd[start] = end + 1
                }
                rowWidth = candidateWidth
            }
        }

        var endIndices: [Int] = []
        var start = 0
        while start < itemWidths.count {
            start = nextEnd[start]
            endIndices.append(start)
        }
        return endIndices
    }
}

/// Balances whole category labels across rows; an oversized label wraps within its own row.
private struct CategoryTabsFlow: Layout {
    var spacing: CGFloat
    typealias Cache = ()

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGSize {
        arrange(subviews: subviews, width: proposal.width)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) {
        _ = arrange(subviews: subviews, width: bounds.width, in: bounds)
    }

    private func arrange(
        subviews: Subviews, width: CGFloat?, in bounds: CGRect? = nil
    ) -> CGSize {
        let availableWidth = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? .infinity
        let sizes = subviews.map { subview in
            let idealSize = subview.sizeThatFits(.unspecified)
            return idealSize.width > availableWidth
                ? subview.sizeThatFits(ProposedViewSize(width: availableWidth, height: nil))
                : idealSize
        }
        let rowEnds = CategoryTabsRowBalancer.endIndices(
            itemWidths: sizes.map(\.width), availableWidth: availableWidth, spacing: spacing)

        var rowStart = 0
        var y: CGFloat = 0
        var usedWidth: CGFloat = 0
        for rowEnd in rowEnds {
            var x: CGFloat = 0
            var rowHeight: CGFloat = 0
            for index in rowStart..<rowEnd {
                let size = sizes[index]
                let itemGap = index == rowStart ? 0 : spacing
                if let bounds {
                    subviews[index].place(
                        at: CGPoint(x: bounds.minX + x + itemGap, y: bounds.minY + y),
                        anchor: .topLeading, proposal: ProposedViewSize(size))
                }
                x += itemGap + size.width
                rowHeight = max(rowHeight, size.height)
            }
            usedWidth = max(usedWidth, x)
            y += rowHeight
            if rowEnd < sizes.count { y += spacing }
            rowStart = rowEnd
        }
        return CGSize(width: usedWidth, height: y)
    }
}
