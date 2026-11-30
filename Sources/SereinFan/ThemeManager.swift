import AppKit
import Combine
import HalcyonCore
import HalcyonUI
import SwiftUI

/// Single source of truth for the active theme palette and day/night appearance mode.
@MainActor
final class ThemeManager: ObservableObject {
    @Published private(set) var themeID: AppThemeID
    @Published private(set) var mode: AppAppearanceMode

    private let defaults: UserDefaults
    private let applyAppearance: @MainActor (AppAppearanceMode) -> Void

    var descriptor: ThemeDescriptor {
        ThemeRegistry.descriptor(for: themeID)
    }

    init(
        defaults: UserDefaults = .standard,
        applyAppearance: (@MainActor (AppAppearanceMode) -> Void)? = nil
    ) {
        self.defaults = defaults
        let saved = ThemeSettings(defaults: defaults)
        self.themeID = saved.themeID
        self.mode = saved.mode
        self.applyAppearance =
            applyAppearance
            ?? { mode in
                NSApp.appearance = mode.nsAppearance
            }
        ThemeRegistry.activeThemeID = saved.themeID
    }

    func applyCurrent() {
        ThemeRegistry.activeThemeID = themeID
        applyAppearance(mode)
    }

    func setMode(_ next: AppAppearanceMode) {
        guard mode != next else { return }
        mode = next
        persist()
        applyAppearance(next)
    }

    func setTheme(_ next: AppThemeID) {
        guard themeID != next else { return }
        themeID = next
        ThemeRegistry.activeThemeID = next
        persist()
        applyAppearance(mode)
    }

    func toggleDayNight(currentIsDark: Bool) {
        setMode(mode.toggledDayNight(currentIsDark: currentIsDark))
    }

    func refreshFromDefaults() {
        let saved = ThemeSettings(defaults: defaults)
        var changed = false
        if themeID != saved.themeID {
            themeID = saved.themeID
            ThemeRegistry.activeThemeID = saved.themeID
            changed = true
        }
        if mode != saved.mode {
            mode = saved.mode
            changed = true
        }
        if changed {
            applyAppearance(mode)
        }
    }

    private func persist() {
        ThemeSettings(themeID: themeID, mode: mode).save(to: defaults)
    }
}

extension AppAppearanceMode {
    /// nil follows the system appearance.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    static func saved(in defaults: UserDefaults = .standard) -> Self {
        ThemeSettings(defaults: defaults).mode
    }
}
