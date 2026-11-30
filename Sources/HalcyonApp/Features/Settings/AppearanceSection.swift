import HalcyonCore
import HalcyonUI
import SwiftUI

struct AppearanceSection: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let activeVariant: ResolvedThemeAppearance = colorScheme == .dark ? .night : .day
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.cardGap) {
            SettingsCard(
                String(localized: "日间与夜间"), symbol: "circle.lefthalf.filled",
                note: String(localized: "也可在侧栏底部、菜单栏面板或使用快捷键 ⇧⌘D 快速切换日间与夜间主题。")
            ) {
                StatusCapsule(
                    title: String(localized: "当前：\(activeVariant.title)"),
                    color: DesignTokens.Colors.accent)
            } content: {
                LazyVGrid(
                    columns: [
                        GridItem(.adaptive(minimum: 180), spacing: DesignTokens.Spacing.x3),
                    ],
                    spacing: DesignTokens.Spacing.x3
                ) {
                    ForEach(AppAppearanceMode.allCases) { option in
                        AppearanceModeCard(
                            mode: option,
                            theme: themeManager.descriptor,
                            selected: themeManager.mode == option
                        ) {
                            withAnimation(
                                DesignTokens.Motion.animation(
                                    for: .standard, reduceMotion: reduceMotion)
                            ) {
                                themeManager.setMode(option)
                            }
                        }
                    }
                }
                .padding(.top, DesignTokens.Spacing.x1)
            }

            SettingsCard(
                String(localized: "主题方案"), symbol: "paintpalette",
                note: String(localized: "图表颜色区分类别，温度与状态颜色表达读数含义；日间与夜间色板均保持对比度达标。")
            ) {
                VStack(spacing: DesignTokens.Spacing.x2) {
                    ForEach(ThemeRegistry.all) { descriptor in
                        ThemeFamilyRow(
                            descriptor: descriptor,
                            selected: themeManager.themeID == descriptor.id
                        ) {
                            themeManager.setTheme(descriptor.id)
                        }
                    }
                }
                .padding(.top, DesignTokens.Spacing.x1)
            }
        }
    }
}

private struct AppearanceModeCard: View {
    let mode: AppAppearanceMode
    let theme: ThemeDescriptor
    let selected: Bool
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.x2) {
                ThemeMiniPreview(mode: mode, theme: theme)
                    .frame(height: 82)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(DesignTokens.Colors.hairline, lineWidth: 1)
                    }
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: mode.symbol)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(
                            selected
                                ? DesignTokens.Colors.accentText
                                : DesignTokens.Colors.textSecondary)
                        .accessibilityHidden(true)
                    Text(mode.title)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Spacer(minLength: 4)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(DesignTokens.Colors.accentFill)
                            .accessibilityHidden(true)
                    }
                }
                Text(mode.subtitle)
                    .font(DesignTokens.TypeSize.metadataFont)
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(
                    selected
                        ? DesignTokens.Colors.accentSurface
                        : DesignTokens.Colors.surfaceRaised
                )
                .overlay {
                    shape.fill(DesignTokens.Colors.hoverFill)
                        .opacity(isHovering && !selected ? 1 : 0)
                }
            }
            .overlay {
                shape.strokeBorder(
                    selected ? DesignTokens.Colors.accentFill : DesignTokens.Colors.hairline,
                    lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(shape)
            .onHover { isHovering = $0 }
            .animation(
                DesignTokens.Motion.animation(
                    for: isHovering ? .hoverIn : .hoverOut, reduceMotion: reduceMotion),
                value: isHovering)
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(mode.title)
        .accessibilityValue(selected ? String(localized: "已选") : "")
    }
}

/// Miniature instrument-window thumbnail rendered directly from the theme's day and night palettes.
private struct ThemeMiniPreview: View {
    let mode: AppAppearanceMode
    let theme: ThemeDescriptor

    var body: some View {
        switch mode {
        case .light:
            MiniWindowMock(palette: theme.day)
        case .dark:
            MiniWindowMock(palette: theme.night)
        case .system:
            GeometryReader { geometry in
                let half = geometry.size.width / 2
                ZStack(alignment: .leading) {
                    MiniWindowMock(palette: theme.night)
                    MiniWindowMock(palette: theme.day)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: half)
                        }
                    Rectangle()
                        .fill(DesignTokens.Colors.hairline)
                        .frame(width: 1)
                        .offset(x: half)
                }
            }
        }
    }
}

private struct MiniWindowMock: View {
    let palette: ThemeColorPalette

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    Circle().fill(palette.color(palette.textTertiary, alpha: 0.45)).frame(width: 4, height: 4)
                    Circle().fill(palette.color(palette.textTertiary, alpha: 0.45)).frame(width: 4, height: 4)
                    Circle().fill(palette.color(palette.textTertiary, alpha: 0.45)).frame(width: 4, height: 4)
                }
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(palette.color(palette.accentFill, alpha: 0.22))
                    .frame(height: 8)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(palette.color(palette.textTertiary, alpha: 0.22))
                    .frame(width: 24, height: 5)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(palette.color(palette.textTertiary, alpha: 0.16))
                    .frame(width: 20, height: 5)
                Spacer(minLength: 0)
            }
            .padding(7)
            .frame(width: 44, alignment: .leading)
            .background(palette.color(palette.surfaceRaised))

            Rectangle()
                .fill(Color(nsColor: palette.hairlineNSColor))
                .frame(width: 1)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(palette.color(palette.accentText))
                        .frame(width: 24, height: 7)
                    Spacer(minLength: 0)
                    Circle()
                        .strokeBorder(palette.color(palette.accentFill), lineWidth: 2)
                        .frame(width: 16, height: 16)
                }
                HStack(spacing: 5) {
                    miniTile(accent: palette.color(palette.cpu))
                    miniTile(accent: palette.color(palette.memory))
                    miniTile(accent: palette.color(palette.power))
                }
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(palette.color(palette.surface))
                    .overlay(alignment: .bottomLeading) {
                        Capsule()
                            .fill(palette.color(palette.accentFill, alpha: 0.85))
                            .frame(height: 2)
                            .padding(.horizontal, 6)
                            .padding(.bottom, 5)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color(nsColor: palette.hairlineNSColor), lineWidth: 0.5)
                    }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.color(palette.canvas))
        }
        .accessibilityHidden(true)
    }

    private func miniTile(accent: Color) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(palette.color(palette.surface))
            .frame(height: 20)
            .overlay(alignment: .bottomLeading) {
                Capsule()
                    .fill(accent)
                    .frame(width: 16, height: 2)
                    .padding(.leading, 4)
                    .padding(.bottom, 4)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color(nsColor: palette.hairlineNSColor), lineWidth: 0.5)
            }
    }
}

private struct ThemeFamilyRow: View {
    let descriptor: ThemeDescriptor
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    swatchPair(descriptor.day)
                    swatchPair(descriptor.night)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(descriptor.title)
                        .font(DesignTokens.TypeSize.cardTitleFont)
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(descriptor.summary)
                        .font(DesignTokens.TypeSize.metadataFont)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(DesignTokens.Colors.accentFill)
                        .accessibilityHidden(true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? DesignTokens.Colors.accentSurface : DesignTokens.Colors.surfaceRaised,
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    selected ? DesignTokens.Colors.accentFill : DesignTokens.Colors.hairline,
                    lineWidth: selected ? 1.5 : 1)
            }
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(descriptor.title)
    }

    private func swatchPair(_ palette: ThemeColorPalette) -> some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(palette.color(palette.canvas))
                .frame(width: 24, height: 24)
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color(nsColor: palette.hairlineNSColor), lineWidth: 1)
                }
            Circle()
                .fill(palette.color(palette.accentFill))
                .frame(width: 8, height: 8)
                .padding(3)
        }
    }
}
