import AppKit
import HalcyonCore
import SwiftUI
import os

/// A complete, contrast-verified color palette for one appearance variant (day or night).
package struct ThemeColorPalette: Equatable, Sendable {
    package let canvas: UInt32
    package let surface: UInt32
    package let surfaceRaised: UInt32
    /// Navigation column: the canvas hue one step toward `surface`, never a system material.
    package let sidebar: UInt32
    /// Menus, popovers and other layers that float above the window.
    package let floatingSurface: UInt32
    package let floatingShadowAlpha: CGFloat
    package private(set) var hairlineAlpha: CGFloat
    package let hairlineUsesWhite: Bool
    package private(set) var edgeHighlightAlpha: CGFloat
    package private(set) var lightShadowAlpha: CGFloat

    package let textPrimary: UInt32
    package private(set) var textSecondary: UInt32
    package private(set) var textTertiary: UInt32

    package let accentText: UInt32
    package let accentFill: UInt32
    package private(set) var accentSurfaceAlpha: CGFloat
    package private(set) var hoverFillAlpha: CGFloat
    package private(set) var pressFillAlpha: CGFloat
    package let primaryButtonFill: UInt32
    package let primaryButtonForeground: UInt32

    package let cpu: UInt32
    package let memory: UInt32
    package let gpu: UInt32
    package let disk: UInt32
    package let networkDownload: UInt32
    package let networkUpload: UInt32
    package let power: UInt32
    package let fan1: UInt32
    package let fan2: UInt32

    package let statusNormal: UInt32
    package let statusAttention: UInt32
    package let statusElevated: UInt32
    package let statusCritical: UInt32

    package func nsColor(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
    }

    package func color(_ hex: UInt32, alpha: CGFloat = 1) -> Color {
        Color(nsColor: nsColor(hex, alpha: alpha))
    }

    package func increasingContrast(for appearance: ResolvedThemeAppearance) -> ThemeColorPalette {
        var palette = self
        switch appearance {
        case .day:
            palette.hairlineAlpha = 0.18
            palette.hoverFillAlpha = 0.09
            palette.pressFillAlpha = 0.14
            palette.accentSurfaceAlpha = 0.18
            palette.lightShadowAlpha = 0.08
            palette.textSecondary = 0x434956
            palette.textTertiary = 0x5B6270
        case .night:
            palette.hairlineAlpha = 0.20
            palette.edgeHighlightAlpha = 0.12
            palette.hoverFillAlpha = 0.12
            palette.pressFillAlpha = 0.16
            palette.accentSurfaceAlpha = 0.20
            palette.textSecondary = 0xBCC3CD
            palette.textTertiary = 0x9BA3AF
        }
        return palette
    }

    package var hairlineNSColor: NSColor {
        (hairlineUsesWhite ? NSColor.white : NSColor.black).withAlphaComponent(hairlineAlpha)
    }

    package var edgeHighlightNSColor: NSColor {
        (hairlineUsesWhite ? NSColor.white : NSColor.black).withAlphaComponent(edgeHighlightAlpha)
    }

    package var hoverFillNSColor: NSColor {
        (hairlineUsesWhite ? NSColor.white : NSColor.black).withAlphaComponent(hoverFillAlpha)
    }

    package var pressFillNSColor: NSColor {
        (hairlineUsesWhite ? NSColor.white : NSColor.black).withAlphaComponent(pressFillAlpha)
    }

    package var accentSurfaceNSColor: NSColor {
        nsColor(accentFill, alpha: accentSurfaceAlpha)
    }
}

/// A named theme family pairing its day and night palettes.
package struct ThemeDescriptor: Identifiable, Equatable, Sendable {
    package let id: AppThemeID
    package let day: ThemeColorPalette
    package let night: ThemeColorPalette
    private let highContrastDay: ThemeColorPalette
    private let highContrastNight: ThemeColorPalette

    init(id: AppThemeID, day: ThemeColorPalette, night: ThemeColorPalette) {
        self.id = id
        self.day = day
        self.night = night
        highContrastDay = day.increasingContrast(for: .day)
        highContrastNight = night.increasingContrast(for: .night)
    }

    package var title: String { id.title }
    package var summary: String { id.summary }

    package func palette(for appearance: ResolvedThemeAppearance) -> ThemeColorPalette {
        switch appearance {
        case .day: day
        case .night: night
        }
    }

    func palette(for appearance: ResolvedThemeAppearance, increasedContrast: Bool) -> ThemeColorPalette {
        guard increasedContrast else { return palette(for: appearance) }
        switch appearance {
        case .day: return highContrastDay
        case .night: return highContrastNight
        }
    }
}

/// Central registry and thread-safe active theme store consulted by `DesignTokens.Colors`.
package enum ThemeRegistry {
    private static let activeIDLock = OSAllocatedUnfairLock(initialState: AppThemeID.halcyon)

    package static let halcyon = ThemeDescriptor(
        id: .halcyon,
        day: ThemeColorPalette(
            canvas: 0xF4F5F7,
            surface: 0xFFFFFF,
            surfaceRaised: 0xF8F9FB,
            sidebar: 0xF9FAFB,
            floatingSurface: 0xFFFFFF,
            floatingShadowAlpha: 0.14,
            hairlineAlpha: 0.07,
            hairlineUsesWhite: false,
            edgeHighlightAlpha: 0,
            lightShadowAlpha: 0.05,
            textPrimary: 0x0F1115,
            textSecondary: 0x5B6270,
            textTertiary: 0x777F8D,
            accentText: 0x076F91,
            accentFill: 0x0A8AB0,
            accentSurfaceAlpha: 0.12,
            hoverFillAlpha: 0.06,
            pressFillAlpha: 0.10,
            primaryButtonFill: 0x076F91,
            primaryButtonForeground: 0xFFFFFF,
            cpu: 0x076F91,
            memory: 0x7050CF,
            gpu: 0x4F63E0,
            disk: 0x556579,
            networkDownload: 0x1D70BE,
            networkUpload: 0xB13E7C,
            power: 0x85651F,
            fan1: 0x0F766E,
            fan2: 0x136F7E,
            statusNormal: 0x15803D,
            statusAttention: 0xA35F00,
            statusElevated: 0xB84608,
            statusCritical: 0xC31D34
        ),
        night: ThemeColorPalette(
            canvas: 0x0E1014,
            surface: 0x15181D,
            surfaceRaised: 0x1C2027,
            sidebar: 0x121519,
            floatingSurface: 0x20242B,
            floatingShadowAlpha: 0.45,
            hairlineAlpha: 0.07,
            hairlineUsesWhite: true,
            edgeHighlightAlpha: 0.06,
            // Preserve the token's normal opacity; dark surfaces do not use this shadow.
            lightShadowAlpha: 0.05,
            textPrimary: 0xECEFF3,
            textSecondary: 0x9BA3AF,
            textTertiary: 0x858D9B,
            accentText: 0x2FB8E0,
            accentFill: 0x38C5EC,
            accentSurfaceAlpha: 0.12,
            hoverFillAlpha: 0.08,
            pressFillAlpha: 0.12,
            primaryButtonFill: 0x38C5EC,
            primaryButtonForeground: 0x0E1014,
            cpu: 0x2FB8E0,
            memory: 0xA78BFA,
            gpu: 0x7B93FF,
            disk: 0x94A3B8,
            networkDownload: 0x5AB8FF,
            networkUpload: 0xF28DC4,
            power: 0xD9B26A,
            fan1: 0x5EEAD4,
            fan2: 0xA7F3E9,
            statusNormal: 0x32D583,
            statusAttention: 0xF5A524,
            statusElevated: 0xFF7A1A,
            statusCritical: 0xFF4D5E
        )
    )

    package static var all: [ThemeDescriptor] {
        AppThemeID.allCases.map(descriptor(for:))
    }

    package static func descriptor(for id: AppThemeID) -> ThemeDescriptor {
        switch id {
        case .halcyon: halcyon
        }
    }

    package static var activeThemeID: AppThemeID {
        get { activeIDLock.withLock { $0 } }
        set { activeIDLock.withLock { $0 = newValue } }
    }

    package static var activeDescriptor: ThemeDescriptor {
        descriptor(for: activeThemeID)
    }
}

private struct HalcyonThemeKey: EnvironmentKey {
    static let defaultValue = ThemeRegistry.halcyon
}

extension EnvironmentValues {
    package var halcyonTheme: ThemeDescriptor {
        get { self[HalcyonThemeKey.self] }
        set { self[HalcyonThemeKey.self] = newValue }
    }
}
