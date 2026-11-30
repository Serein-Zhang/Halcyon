import HalcyonUI
import SwiftUI

// MARK: - Settings layout

/// A single settings group; categories, rather than persistent disclosures, keep the page short.
struct SettingsCard<Trailing: View, Content: View>: View {
    let title: String
    let symbol: String
    let note: String?
    let trailing: Trailing
    let content: Content

    init(
        _ title: String, symbol: String, note: String? = nil,
        @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.symbol = symbol
        self.note = note
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        DesignCard(hoverable: false) {
            CardHeaderRow(title, symbol: symbol) { trailing }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                content
                if let note {
                    HairlineDivider()
                        .padding(.top, 8)
                    Text(note)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
            }
        }
    }
}

extension SettingsCard where Trailing == EmptyView {
    init(
        _ title: String, symbol: String, note: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.init(title, symbol: symbol, note: note, trailing: { EmptyView() }, content: content)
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
        .frame(minHeight: 46)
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
struct SettingsMessage: View {
    let text: String
    var tint: Color

    init(_ text: String, tint: Color = DesignTokens.Colors.statusCritical) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Label {
            Text(text)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(tint)
        }
        .font(DesignTokens.TypeSize.metadataFont)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.09))
        )
        .padding(.vertical, 8)
    }
}

/// Removes one entry of a list: the white minus on red that macOS uses for removal, with the
/// quiet highlight under the pointer.
struct RemoveButton: View {
    let label: Text
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(DesignTokens.Colors.statusCritical.opacity(isEnabled ? 1 : 0.4))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(PressScaleButtonStyle())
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
    }
}
