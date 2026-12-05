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
/// A row's size against its largest sibling, drawn as a faint wash in the item's hue from the
/// leading edge. Measured against the largest sibling rather than the whole level, the list reads
/// as a bar chart whose top row spans the row; the exact share stays in the share column.
struct SweepShareWash: View {
    let share: Double?
    /// The largest sibling's share; nil or zero leaves the wash out.
    let largest: Double?
    let tint: Color
    var isEmphasized = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Narrower than this the wash reads as a stray mark rather than a bar.
    private static let minimumWidth: CGFloat = 14

    private var opacity: Double {
        let base = colorScheme == .dark ? 0.16 : 0.11
        return base + (isEmphasized ? 0.06 : 0) + (contrast == .increased ? 0.08 : 0)
    }

    var body: some View {
        GeometryReader { geometry in
            if let share, let largest, largest > 0, share > 0 {
                let width = geometry.size.width * min(1, share / largest)
                if width >= Self.minimumWidth {
                    RoundedRectangle(cornerRadius: DesignTokens.Corner.control, style: .continuous)
                        .fill(tint.opacity(opacity))
                        .frame(width: width)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
