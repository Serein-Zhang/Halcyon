import AppKit
import HalcyonCore

@MainActor
final class StatusItemsWidthMemory {
    static let shared = StatusItemsWidthMemory()

    struct Key: Hashable {
        let row: Int
        let column: Int
        let symbol: String
        let compact: Bool
        let showIcons: Bool
        private let shape: String

        init(row: Int, column: Int, part: StatusItemsPresentation.Part, compact: Bool, showIcons: Bool) {
            self.row = row
            self.column = column
            symbol = part.symbol
            self.compact = compact
            self.showIcons = showIcons
            var shape = part.value.filter { character in
                switch character {
                case ",", ".", " ", "\u{00A0}", "\u{202F}": false
                default: !character.isNumber
                }
            }
            if shape.hasSuffix("B/s"),
                let prefix = shape.index(shape.endIndex, offsetBy: -4, limitedBy: shape.startIndex),
                "KMGT".contains(shape[prefix])
            {
                shape.remove(at: prefix)
            }
            self.shape = shape
        }
    }

    private var maximums: [Key: CGFloat] = [:]

    func reserve(_ key: Key, width: CGFloat) -> CGFloat {
        if let previous = maximums[key], previous >= width { return previous }
        maximums[key] = width
        return width
    }
}

/// Produces a real multi-line template image rather than relying on NSStatusBarButton's single-line
/// title. All drawing is monochrome so AppKit adapts it to the menu bar's appearance and highlight.
@MainActor
enum StatusItemsRenderer {
    private struct Slot {
        let label: NSAttributedString
        let reading: NSAttributedString
        let symbol: NSImage?
        let width: CGFloat
        /// Where the reading starts: right-aligned in its reserved width, after the label.
        let readingInset: CGFloat
    }

    /// Splits a value into the label that stays beside its icon and the reading that keeps a
    /// stable, right-aligned width: "CPU 9%" → ("CPU ", "9%"), "F1 1,995 RPM" → ("F1 ",
    /// "1,995 RPM"), "↓2.4 MB/s" → ("↓", "2.4 MB/s"), "61°C" → ("", "61°C").
    static func split(_ value: String) -> (label: Substring, reading: Substring) {
        var index = value.startIndex
        // Leading words that carry a letter, such as "CPU " or "F1 ".
        while let space = value[index...].firstIndex(of: " "),
            value[index..<space].contains(where: \.isLetter)
        {
            index = value.index(after: space)
        }
        // A leading mark, such as the network arrows; the unavailable dash is a reading.
        while index < value.endIndex {
            let character = value[index]
            guard !character.isNumber, !character.isLetter, !character.isWhitespace,
                character != "—"
            else { break }
            index = value.index(after: index)
        }
        return (value[..<index], value[index...])
    }

    static func image(
        _ presentation: StatusItemsPresentation, brandImage: NSImage? = nil,
        widths: StatusItemsWidthMemory = .shared
    ) -> NSImage {
        let compact = presentation.lines.count > 1
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: compact ? 9 : 12, weight: compact ? .semibold : .medium)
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
        var widestLine: CGFloat = 0
        let lines = presentation.lines.enumerated().map { row, line in
            var lineWidth: CGFloat = 0
            let slots = line.enumerated().map { column, part in
                let (labelText, readingText) = split(part.value)
                let label = NSAttributedString(string: String(labelText), attributes: attributes)
                let reading = NSAttributedString(string: String(readingText), attributes: attributes)
                let measured = reading.size().width
                let key = StatusItemsWidthMemory.Key(
                    row: row, column: column, part: part, compact: compact, showIcons: presentation.showIcons)
                let reserved = widths.reserve(key, width: measured)
                let symbol = symbols[part.symbol]
                let lead = (symbol == nil ? 0 : iconSize + iconGap) + label.size().width
                let width = lead + reserved
                lineWidth += (column == 0 ? 0 : horizontalGap) + width
                return Slot(
                    label: label, reading: reading, symbol: symbol, width: width,
                    readingInset: lead + reserved - measured)
            }
            widestLine = max(widestLine, lineWidth)
            return slots
        }
        let width = max(1, ceil(logoWidth + logoGap + widestLine))
        let height = max(22, lineHeight * CGFloat(lines.count))
        let result = NSImage(size: NSSize(width: width, height: height), flipped: true) { rect in
            if let brandImage {
                let brandHeight = brandImage.size.height
                brandImage.draw(in: NSRect(x: 0, y: (rect.height - brandHeight) / 2,
                                           width: logoWidth, height: brandHeight))
            }
            let top = (rect.height - lineHeight * CGFloat(lines.count)) / 2
            for (row, line) in lines.enumerated() {
                var x = logoWidth + logoGap
                let y = top + CGFloat(row) * lineHeight
                for (index, slot) in line.enumerated() {
                    if index > 0 { x += horizontalGap }
                    if let symbol = slot.symbol {
                        symbol.draw(in: NSRect(x: x, y: y + (lineHeight - iconSize) / 2,
                                               width: iconSize, height: iconSize))
                    }
                    slot.label.draw(
                        at: NSPoint(x: x + (slot.symbol == nil ? 0 : iconSize + iconGap), y: y))
                    slot.reading.draw(at: NSPoint(x: x + slot.readingInset, y: y))
                    x += slot.width
                }
            }
            return true
        }
        result.isTemplate = true
        return result
    }
}
