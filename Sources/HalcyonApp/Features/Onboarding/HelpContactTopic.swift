import HalcyonCore
import HalcyonUI
import SwiftUI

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

/// Where to report a problem, get a release, read the source or the privacy details.
struct HelpLinkList: View {
    let links: [HelpLink]
    let showPrivacy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(links) { link in
                HelpLinkRow(link: link, showPrivacy: showPrivacy)
                if link.id != links.last?.id {
                    HairlineDivider()
                }
            }
        }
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
