import AppKit
import HalcyonCore

/// Produces a real multi-line template image rather than relying on NSStatusBarButton's single-line
/// title. All drawing is monochrome so AppKit adapts it to the menu bar's appearance and highlight.
@MainActor
enum StatusItemsRenderer {
    static func image(
        _ presentation: StatusItemsPresentation, brandImage: NSImage? = nil
    ) -> NSImage {
        let compact = presentation.lines.count > 1
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: compact ? 9 : 12, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let lineHeight = ceil(NSAttributedString(string: "0", attributes: attributes).size().height)
        let iconSize: CGFloat = compact ? 8 : 11
        let symbols: [String: NSImage] = {
            guard presentation.showIcons else { return [:] }
            var images: [String: NSImage] = [:]
            let symbolConfiguration = NSImage.SymbolConfiguration(pointSize: iconSize, weight: .medium)
            for part in presentation.lines.joined() where images[part.symbol] == nil {
                images[part.symbol] = NSImage(systemSymbolName: part.symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(symbolConfiguration)
            }
            return images
        }()
        let horizontalGap: CGFloat = compact ? 6 : 10
        let iconGap: CGFloat = 3
        let logoWidth = brandImage?.size.width ?? 0
        let logoGap: CGFloat = brandImage != nil && !presentation.lines.isEmpty ? 6 : 0
        let lineWidths = presentation.lines.map { line in
            line.enumerated().reduce(CGFloat.zero) { width, element in
                let (index, part) = element
                let textWidth = NSAttributedString(string: part.value, attributes: attributes).size().width
                let symbolWidth = presentation.showIcons && symbols[part.symbol] != nil ? iconSize + iconGap : 0
                return width + (index == 0 ? 0 : horizontalGap) + symbolWidth + textWidth
            }
        }
        let width = max(1, ceil(logoWidth + logoGap + (lineWidths.max() ?? 0)))
        let height = max(22, lineHeight * CGFloat(presentation.lines.count))
        let result = NSImage(size: NSSize(width: width, height: height), flipped: true) { rect in
            if let brandImage {
                let brandHeight = brandImage.size.height
                brandImage.draw(in: NSRect(x: 0, y: (rect.height - brandHeight) / 2,
                                           width: logoWidth, height: brandHeight))
            }
            let top = (rect.height - lineHeight * CGFloat(presentation.lines.count)) / 2
            for (row, line) in presentation.lines.enumerated() {
                var x = logoWidth + logoGap
                let y = top + CGFloat(row) * lineHeight
                for (index, part) in line.enumerated() {
                    if index > 0 { x += horizontalGap }
                    if presentation.showIcons, let symbol = symbols[part.symbol] {
                        symbol.draw(in: NSRect(x: x, y: y + (lineHeight - iconSize) / 2,
                                               width: iconSize, height: iconSize))
                        x += iconSize + iconGap
                    }
                    let text = NSAttributedString(string: part.value, attributes: attributes)
                    text.draw(at: NSPoint(x: x, y: y))
                    x += text.size().width
                }
            }
            return true
        }
        result.isTemplate = true
        return result
    }
}
