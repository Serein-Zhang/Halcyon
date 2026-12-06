import HalcyonUI
import SwiftUI

// MARK: - Settings layout

/// Geometry shared by every settings section.
enum SettingsLayout {
    /// Width of the column that names and explains a section beside its card.
    static let headerWidth: CGFloat = 224
    static let columnGap: CGFloat = 32
    /// Below this content width a section's name and explanation sit above its card.
    static let wideThreshold: CGFloat = 720
    /// Text that follows a 28-point icon tile in a row.
    static let iconTile: CGFloat = 28
}

private struct SettingsSectionLayout: Layout {
    typealias Cache = ()

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGSize {
        guard subviews.count == 2 else { return .zero }

        if let width = proposal.width, width < SettingsLayout.wideThreshold {
            let headerSize = subviews[0].sizeThatFits(
                ProposedViewSize(width: width, height: nil))
            let cardSize = subviews[1].sizeThatFits(
                ProposedViewSize(width: width, height: nil))
            return CGSize(width: width, height: headerSize.height + 10 + cardSize.height)
        }

        let cardWidth = proposal.width.map {
            max(0, $0 - SettingsLayout.headerWidth - SettingsLayout.columnGap)
        }
        let headerSize = subviews[0].sizeThatFits(
            ProposedViewSize(width: SettingsLayout.headerWidth, height: nil))
        let cardSize = subviews[1].sizeThatFits(
            ProposedViewSize(width: cardWidth, height: nil))
        let naturalWidth = SettingsLayout.headerWidth + SettingsLayout.columnGap + cardSize.width
        return CGSize(
            width: proposal.width.map { min($0, naturalWidth) } ?? naturalWidth,
            height: max(headerSize.height + 14, cardSize.height))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) {
        guard subviews.count == 2 else { return }

        if proposal.width.map({ $0 >= SettingsLayout.wideThreshold }) ?? true {
            let headerSize = subviews[0].sizeThatFits(
                ProposedViewSize(width: SettingsLayout.headerWidth, height: nil))
            let cardWidth = max(
                0, bounds.width - SettingsLayout.headerWidth - SettingsLayout.columnGap)
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + 14),
                proposal: ProposedViewSize(
                    width: SettingsLayout.headerWidth, height: headerSize.height))
            subviews[1].place(
                at: CGPoint(
                    x: bounds.minX + SettingsLayout.headerWidth + SettingsLayout.columnGap,
                    y: bounds.minY),
                proposal: ProposedViewSize(width: cardWidth, height: nil))
        } else {
            let headerSize = subviews[0].sizeThatFits(
                ProposedViewSize(width: bounds.width, height: nil))
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                proposal: ProposedViewSize(width: bounds.width, height: headerSize.height))
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + headerSize.height + 10),
                proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

/// A single settings group. Its name, a short explanation and any status sit in a column beside
/// the card on wide windows and above it on narrow ones, so the card holds only the settings and
/// the page uses its full width. `details` is fine print that belongs to the controls; it closes
/// the card under a hairline.
struct SettingsCard<Trailing: View, Content: View>: View {
    let title: String
    let symbol: String
    let note: String?
    let details: String?
    let trailing: Trailing
    let content: Content

    init(
        _ title: String, symbol: String, note: String? = nil, details: String? = nil,
        @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.symbol = symbol
        self.note = note
        self.details = details
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        SettingsSectionLayout {
            header
            card
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading
            noteText
            trailing
                .padding(.top, 2)
                .padding(.leading, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private var noteText: some View {
        if let note {
            Text(note)
                .font(.system(size: 12))
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 24)
        }
    }

    private var card: some View {
        DesignCard(hoverable: false) {
            VStack(alignment: .leading, spacing: 0) {
                content
                if let details {
                    HairlineDivider()
                        .padding(.top, 4)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                            .accessibilityHidden(true)
                        Text(details)
                            .font(.system(size: 12))
                            .foregroundStyle(DesignTokens.Colors.textSecondary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                }
            }
            // The rows carry their own vertical padding; trim the card's so the first and last
            // row sit as close to the edge as the gap between rows.
            .padding(.vertical, -6)
        }
    }
}

extension SettingsCard where Trailing == EmptyView {
    init(
        _ title: String, symbol: String, note: String? = nil, details: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title, symbol: symbol, note: note, details: details, trailing: { EmptyView() },
            content: content)
    }
}

/// One setting: its name, and an explanation beneath when there is one, on the left; its control
/// on the right. The control carries the same name for assistive technologies (its label is only
/// hidden from view), so the visible name is not read a second time.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    let control: Control

    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(DesignTokens.TypeSize.bodyFont)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .accessibilityHidden(true)
                if let detail {
                    Text(detail)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.vertical, 10)
        .frame(minHeight: 48)
    }
}

/// The hairline between rows of a card; `inset` lines it up with text that follows an icon.
struct SettingsDivider: View {
    var inset: CGFloat = 0

    var body: some View {
        HairlineDivider()
            .padding(.leading, inset)
            .accessibilityHidden(true)
    }
}

/// A problem or notice about the card it sits in: a warning mark in the tint on a trace of it.
struct SettingsMessage<Accessory: View>: View {
    let text: String
    var tint: Color
    var symbol: String
    let accessory: Accessory

    /// `accessory` is the one action that resolves the message, such as opening the System
    /// Settings pane it names; it sits at the trailing edge, or below the text when space is short.
    init(
        _ text: String, tint: Color = DesignTokens.Colors.statusCritical,
        symbol: String = "exclamationmark.triangle.fill",
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.text = text
        self.tint = tint
        self.symbol = symbol
        self.accessory = accessory()
    }

    var body: some View {
        let label = Label {
            Text(text)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                label.frame(maxWidth: .infinity, alignment: .leading)
                accessory
            }
            VStack(alignment: .leading, spacing: 8) {
                label
                accessory
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                .fill(tint.opacity(0.09))
        )
        .padding(.vertical, 8)
    }
}

extension SettingsMessage where Accessory == EmptyView {
    init(
        _ text: String, tint: Color = DesignTokens.Colors.statusCritical,
        symbol: String = "exclamationmark.triangle.fill"
    ) {
        self.init(text, tint: tint, symbol: symbol) { EmptyView() }
    }
}

/// A small heading that names the rows after it inside a card, with an optional action on its
/// trailing edge.
struct SettingsGroupHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(DesignTokens.TypeSize.metadataFont)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.top, 14)
        .padding(.bottom, 2)
    }
}

extension SettingsGroupHeader where Trailing == EmptyView {
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}

/// Removes one entry of a list. At rest a quiet cross in the tertiary ink; under the pointer it
/// takes the critical color on a faint fill. `visible` lets a row show it only while hovered —
/// it stays in place (and in the accessibility tree), so nothing shifts when it appears.
struct RemoveButton: View {
    let label: Text
    var visible = true
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(
                    isHovered && isEnabled
                        ? DesignTokens.Colors.statusCritical : DesignTokens.Colors.textTertiary)
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(DesignTokens.Colors.statusCritical.opacity(0.12))
                        .opacity(isHovered && isEnabled ? 1 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .opacity(visible || isHovered ? (isEnabled ? 1 : 0.4) : 0)
        .onHover { inside in
            withAnimation(
                DesignTokens.Motion.animation(
                    for: inside ? .hoverIn : .hoverOut, reduceMotion: reduceMotion)
            ) { isHovered = inside }
        }
        .help("删除")
        .accessibilityLabel(label)
    }
}

extension View {
    /// A switch at the trailing edge of a settings row; its label still names it for assistive
    /// technologies.
    func settingsSwitch() -> some View {
        labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        .tint(DesignTokens.Colors.accentFill)
    }
}
