import Brand
import SwiftUI

struct BrandGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        Path(BrandMark.glyphPath(fitting: rect))
    }
}
