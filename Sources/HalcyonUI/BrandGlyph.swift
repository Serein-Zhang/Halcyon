import Brand
import SwiftUI

package struct BrandGlyph: Shape {
    package init() {}

    package func path(in rect: CGRect) -> Path {
        Path(BrandMark.glyphPath(fitting: rect))
    }
}
