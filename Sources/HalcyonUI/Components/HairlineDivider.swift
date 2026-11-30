import SwiftUI

package struct HairlineDivider: View {
    package enum Axis: Equatable { case horizontal, vertical }

    let axis: Axis
    @Environment(\.displayScale) private var displayScale

    package init(_ axis: Axis = .horizontal) { self.axis = axis }

    package var body: some View {
        Rectangle()
            .fill(DesignTokens.Colors.hairline)
            .frame(
                width: axis == .vertical ? 1 / max(displayScale, 1) : nil,
                height: axis == .horizontal ? 1 / max(displayScale, 1) : nil
            )
            .accessibilityHidden(true)
    }
}

