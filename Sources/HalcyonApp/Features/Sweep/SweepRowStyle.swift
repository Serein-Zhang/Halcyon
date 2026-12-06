import HalcyonUI
import SwiftUI

/// Shared measurements for the browse lists (level list, group list and their expanded rows), so
/// sizes, shares and chevrons line up in one column whichever list a row belongs to.
enum SweepRowMetrics {
    static let compactHeight: CGFloat = 34
    static let regularHeight: CGFloat = 40
    /// Wide enough for "≥ 999.9 GB" in the row's size font.
    static let sizeColumnWidth: CGFloat = 72
    /// Wide enough for "100%".
    static let shareColumnWidth: CGFloat = 36
    /// Reserved on every row, drillable or not, so the size column never shifts.
    static let chevronWidth: CGFloat = 12
    static let sizeFont = Font.system(size: 13, weight: .medium).monospacedDigit()
    static let shareFont = Font.system(size: 11, weight: .regular).monospacedDigit()

    /// The item's share of `reference`, clamped to 0...1; nil when either size is unknown or the
    /// reference is empty, so an unknown size never reads as an empty share.
    static func share(of allocated: Int64?, in reference: Int64?) -> Double? {
        guard let allocated, let reference, reference > 0, allocated >= 0 else { return nil }
        return min(1, Double(allocated) / Double(reference))
    }

    /// "37%", "<1%" for a sliver, nil when the share is unknown.
    static func shareText(_ share: Double?) -> String? {
        guard let share else { return nil }
        if share > 0, share < 0.01 { return "<1%" }
        return share.formatted(.percent.precision(.fractionLength(0)))
    }
}

/// Keeps disabled rows readable; their status is conveyed by explicit icons and copy.
struct SweepNodeRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
/// A compact comparison bar for the share column, normalized to the largest visible sibling.
struct SweepShareBar: View {
    let share: Double?
    let largest: Double?
    let tint: Color
    private static let height: CGFloat = 3

    var body: some View {
        GeometryReader { geometry in
            if let share, let largest, largest > 0 {
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(DesignTokens.Colors.hoverFill)
                    Capsule()
                        .fill(tint)
                        .frame(width: geometry.size.width * min(1, share / largest))
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }
}
