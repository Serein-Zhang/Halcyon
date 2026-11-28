import AppKit
import SwiftUI

extension Font {
    /// System text styles mapped to the shared design-system hierarchy.
    package static func app(_ style: Font.TextStyle) -> Font {
        switch style {
        case .largeTitle: DesignTokens.TypeSize.pageTitleFont
        case .title: .system(size: DesignTokens.TypeSize.cardReadout, weight: .semibold)
        case .title2: .system(size: 20, weight: .semibold)
        case .title3: .system(size: 17, weight: .semibold)
        case .headline: DesignTokens.TypeSize.cardTitleFont
        case .caption, .caption2, .footnote: DesignTokens.TypeSize.metadataFont
        default: DesignTokens.TypeSize.bodyFont
        }
    }
}

