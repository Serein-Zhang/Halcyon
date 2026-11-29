import Foundation

/// Built-in theme identifiers. New palettes register in `ThemeRegistry` under a new case.
package enum AppThemeID: String, CaseIterable, Codable, Identifiable, Sendable {
    case halcyon

    package var id: Self { self }

    package var title: String {
        switch self {
        case .halcyon: String(localized: "清晏 · 静奢精密")
        }
    }

    package var summary: String {
        switch self {
        case .halcyon: String(localized: "翠羽强调色配中性灰阶，日间与夜间均满足 AA 文字对比度。")
        }
    }
}

/// The resolved concrete appearance variant rendered by a theme.
package enum ResolvedThemeAppearance: String, CaseIterable, Codable, Equatable, Sendable {
    case day
    case night

    package var isDark: Bool { self == .night }

    package var title: String {
        switch self {
        case .day: String(localized: "日间")
        case .night: String(localized: "夜间")
        }
    }
}

/// Persisted theme selection combining the palette family and day/night appearance mode.
package struct ThemeSettings: Equatable, Codable, Sendable {
    package static let standard = Self(themeID: .halcyon, mode: .system)

    package var themeID: AppThemeID
    package var mode: AppAppearanceMode

    package init(themeID: AppThemeID = .halcyon, mode: AppAppearanceMode = .system) {
        self.themeID = themeID
        self.mode = mode
    }

    package init(defaults: UserDefaults) {
        let rawTheme = defaults.string(forKey: SettingsKey.themeID)
        self.themeID = rawTheme.flatMap(AppThemeID.init(rawValue:)) ?? .halcyon
        let rawMode = defaults.string(forKey: SettingsKey.appearanceMode)
        self.mode = rawMode.flatMap(AppAppearanceMode.init(rawValue:)) ?? .system
    }

    package func save(to defaults: UserDefaults) {
        defaults.set(themeID.rawValue, forKey: SettingsKey.themeID)
        defaults.set(mode.rawValue, forKey: SettingsKey.appearanceMode)
    }

    package func resolvedAppearance(systemIsDark: Bool) -> ResolvedThemeAppearance {
        mode.resolvedAppearance(systemIsDark: systemIsDark)
    }
}
