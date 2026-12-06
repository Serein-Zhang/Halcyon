import AppKit
import HalcyonCore

/// Produces a real multi-line template image rather than relying on NSStatusBarButton's single-line
/// title. All drawing is monochrome so AppKit adapts it to the menu bar's appearance and highlight.
@MainActor
enum StatusItemsRenderer {
    private static let standardFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static let compactFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)

    private struct SampleKey: Hashable {
        let font: NSFont
        let sample: String
    }

    private static var sampleWidths: [SampleKey: CGFloat] = [:]
    private struct ReservationSlot: Hashable {
        let line: Int
        let column: Int
    }

    private static var activeReservationContext: StatusItemsPresentation.ReservationContext?
    private static var reservedReadingWidths: [ReservationSlot: CGFloat] = [:]

    private static func sampleWidth(
        _ sample: String, font: NSFont, attributes: [NSAttributedString.Key: Any]
    ) -> CGFloat {
        let key = SampleKey(font: font, sample: sample)
        if let width = sampleWidths[key] { return width }
        let width = NSAttributedString(string: sample, attributes: attributes).size().width
        // Cache only the deterministic templates, never measurements of live readings.
        if sampleWidths.count >= 128 { sampleWidths.removeAll(keepingCapacity: true) }
        sampleWidths[key] = width
        return width
    }

    private struct Slot {
        let label: NSAttributedString
        let reading: NSAttributedString
        let symbol: NSImage?
        let width: CGFloat
        /// Where the reading starts: right-aligned in its reserved width, after the label.
        let readingInset: CGFloat
    }

    static func image(
        _ presentation: StatusItemsPresentation, brandImage: NSImage? = nil
    ) -> NSImage {
        if let context = presentation.reservationContext {
            if activeReservationContext != context {
                activeReservationContext = context
                reservedReadingWidths.removeAll(keepingCapacity: true)
            }
        } else {
            activeReservationContext = nil
            reservedReadingWidths.removeAll(keepingCapacity: true)
        }
        let compact = presentation.lines.count > 1
        let font = compact ? compactFont : standardFont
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
                let symbol = symbols[part.symbol]
                let label = NSAttributedString(
                    string: labelText(for: part, iconVisible: symbol != nil), attributes: attributes)
                let reading = NSAttributedString(string: part.reading, attributes: attributes)
                let measured = reading.size().width
                let template: CGFloat
                switch part.reservation {
                case .sample(let sample):
                    template = sampleWidth(sample, font: font, attributes: attributes)
                case .alternatives(let samples):
                    template = samples.reduce(0) {
                        max($0, sampleWidth($1, font: font, attributes: attributes))
                    }
                }
                let slotKey = ReservationSlot(line: row, column: column)
                let reserved = max(template, max(measured, reservedReadingWidths[slotKey] ?? 0))
                if presentation.reservationContext != nil { reservedReadingWidths[slotKey] = reserved }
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

    static func labelText(
        for part: StatusItemsPresentation.Part, iconVisible: Bool
    ) -> String {
        guard iconVisible && (part.symbol == "arrow.down" || part.symbol == "arrow.up") else {
            return part.label
        }
        return ""
    }
}
