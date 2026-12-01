import AppKit
import Foundation
import HalcyonPlatform
import Testing

@testable import HalcyonCore
@testable import HalcyonApp

private let statusLocale = Locale(identifier: "en_US")

private func statusSnapshot(
    temperature: Double? = 62, fans: FanReadings = .fanless,
    sensors: [TemperatureSensor] = [], power: PowerReadings = PowerReadings(),
    cpu: Double? = nil, system: SystemMetrics? = nil
) -> HardwareSnapshot {
    HardwareSnapshot(
        model: "Mac", pressure: .nominal,
        temperature: temperature.map { TemperatureReading(label: "primary", celsius: $0) },
        fans: fans, sensors: sensors, power: power, cpuUsage: cpu, system: system)
}

private func statusFan(_ id: Int, _ rpm: Double?) -> FanReading {
    FanReading(id: id, rpm: rpm, minimumRPM: nil, maximumRPM: nil)
}

@Test @MainActor func statusItemsRendererBuildsTemplateImagesForBothLayouts() {
    let single = StatusItemsText.make(
        statusSnapshot(fans: .available([statusFan(0, 3000)])),
        configuration: .init(items: [.init(kind: .temperature), .init(kind: .fastestFan)], showIcons: true),
        unit: .celsius, locale: statusLocale)
    let double = StatusItemsText.make(
        statusSnapshot(fans: .available([statusFan(0, 3000)])),
        configuration: .init(items: [.init(kind: .temperature), .init(kind: .fastestFan)], layout: .twoLines, showIcons: true),
        unit: .celsius, locale: statusLocale)
    let brand = NSImage(size: NSSize(width: 22, height: 14))
    let singleImage = StatusItemsRenderer.image(single, brandImage: brand, widths: StatusItemsWidthMemory())
    let doubleImage = StatusItemsRenderer.image(double, brandImage: brand, widths: StatusItemsWidthMemory())
    #expect(singleImage.isTemplate && doubleImage.isTemplate)
    #expect(singleImage.size.width > doubleImage.size.width)
    #expect(doubleImage.size.width > brand.size.width)
    #expect(doubleImage.size.height >= 22)
}

@Test @MainActor func statusItemsRendererUsesMeasuredMediumDigitsAndOpticalSpacing() {
    let presentation = StatusItemsPresentation(
        lines: [[
            .init(symbol: "thermometer.medium", value: "98°C", accessibilityValue: "Temperature 98°C"),
            .init(symbol: "fan", value: "6,400 RPM", accessibilityValue: "Fan 6,400 RPM"),
        ]], showIcons: false)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    ]
    let textWidth = presentation.lines[0].reduce(CGFloat.zero) {
        $0 + NSAttributedString(string: $1.value, attributes: attributes).size().width
    }
    let plain = StatusItemsRenderer.image(presentation, widths: StatusItemsWidthMemory())
    #expect(plain.size.width == ceil(textWidth + 10))
    #expect(plain.size.height == 22)

    let withIcons = StatusItemsRenderer.image(
        StatusItemsPresentation(lines: presentation.lines, showIcons: true), widths: StatusItemsWidthMemory())
    #expect(withIcons.size.width == ceil(textWidth + 10 + 2 * (11 + 3)))

    let brand = NSImage(size: NSSize(width: 22, height: 14))
    let withBrand = StatusItemsRenderer.image(
        presentation, brandImage: brand, widths: StatusItemsWidthMemory())
    #expect(withBrand.size.width == plain.size.width + 22 + 6)
    #expect(presentation.accessibilityText == "Temperature 98°C, Fan 6,400 RPM")
}

@Test @MainActor func statusItemsRendererKeepsIconOnlyAndUnavailableReadingsLegible() {
    let brand = NSImage(size: NSSize(width: 22, height: 14))
    let iconOnly = StatusItemsRenderer.image(
        StatusItemsPresentation(lines: [], showIcons: false), brandImage: brand, widths: StatusItemsWidthMemory())
    #expect(iconOnly.size == NSSize(width: 22, height: 22))
    #expect(iconOnly.isTemplate)

    let unavailable = StatusItemsText.make(
        nil,
        configuration: .init(
            items: [.init(kind: .temperature), .init(kind: .fastestFan)],
            layout: .twoLines, showIcons: true),
        unit: .celsius, locale: statusLocale)
    let image = StatusItemsRenderer.image(unavailable, widths: StatusItemsWidthMemory())
    #expect(image.size.width > 8 + 3)
    #expect(image.size.height >= 22 && image.size.height <= 26)
    #expect(unavailable.text == "—\n—")
}

@MainActor
private func statusImageWidth(
    _ lines: [[String]], widths: StatusItemsWidthMemory, symbol: String = "cpu"
) -> CGFloat {
    let presentation = StatusItemsPresentation(lines: lines.map { line in
        line.map { .init(symbol: symbol, value: $0, accessibilityValue: $0) }
    }, showIcons: false)
    return StatusItemsRenderer.image(presentation, widths: widths).size.width
}

@Test @MainActor func statusItemsWidthDoesNotShrinkWhenDigitsFallBack() {
    let widths = StatusItemsWidthMemory()
    let oneDigit = statusImageWidth([["CPU 9%"]], widths: widths)
    let twoDigits = statusImageWidth([["CPU 10%"]], widths: widths)
    let threeDigits = statusImageWidth([["CPU 100%"]], widths: widths)
    #expect(oneDigit < twoDigits && twoDigits < threeDigits)
    #expect(statusImageWidth([["CPU 9%"]], widths: widths) == threeDigits)
}

@Test @MainActor func statusItemsWidthKeepsUnitlessAndUnavailableReadingsSeparate() {
    let widths = StatusItemsWidthMemory()
    let widest = statusImageWidth([["CPU 100%"]], widths: widths)
    let unitless = statusImageWidth([["CPU 9"]], widths: widths)
    #expect(unitless < widest)
    #expect(unitless == statusImageWidth([["CPU 9"]], widths: StatusItemsWidthMemory()))
    let unavailable = statusImageWidth([["CPU —"]], widths: widths)
    #expect(unavailable < widest)
    #expect(unavailable == statusImageWidth([["CPU —"]], widths: StatusItemsWidthMemory()))
    #expect(statusImageWidth([["CPU 9%"]], widths: widths) == widest)
}

@Test @MainActor func statusItemsWidthSharesNetworkUnitsAndNumberSeparators() {
    let widths = StatusItemsWidthMemory()
    let widest = statusImageWidth([["↓1\u{202F}000,0 MB/s"]], widths: widths, symbol: "arrow.down")
    for rate in ["↓1\u{00A0}B/s", "↓1.2 KB/s", "↓1.2 GB/s", "↓1.2 TB/s"] {
        #expect(statusImageWidth([[rate]], widths: widths, symbol: "arrow.down") == widest)
    }
}

@Test @MainActor func statusItemsWidthReservesEachSlotInBothLinesIndependently() {
    let widths = StatusItemsWidthMemory()
    let symbol = "fanblades"
    let short = "F1 0 RPM"
    let long = "F1 1,995 RPM"
    let initial = statusImageWidth([[long, short], [short, short]], widths: widths, symbol: symbol)
    // A long value in the other row and column must not be added to the first row's reserve.
    let otherRow = statusImageWidth([[short, short], [short, long]], widths: widths, symbol: symbol)
    #expect(otherRow == initial)
    #expect(statusImageWidth([[short, short], [short, short]], widths: widths, symbol: symbol) == initial)
    let wider = statusImageWidth([[short, short], [long, short]], widths: widths, symbol: symbol)
    #expect(wider > initial)
    #expect(statusImageWidth([[short, short], [short, short]], widths: widths, symbol: symbol) == wider)
}

@Test @MainActor func statusItemsKeepLabelsBesideIconsAndReserveOnlyTheReading() {
    let cases: [(value: String, label: String, reading: String)] = [
        ("CPU 9%", "CPU ", "9%"), ("MEM 56%", "MEM ", "56%"), ("F1 1,995 RPM", "F1 ", "1,995 RPM"),
        ("↓2.4 MB/s", "↓", "2.4 MB/s"), ("↑—", "↑", "—"), ("61°C", "", "61°C"),
        ("CPU —", "CPU ", "—"), ("—", "", "—"), ("1,995", "", "1,995"), ("无风扇", "", "无风扇"),
    ]
    for (value, label, reading) in cases {
        let split = StatusItemsRenderer.split(value)
        #expect(split.label == label && split.reading == reading, "\(value)")
    }
}

@Test @MainActor func panelHighestTemperatureUsesAllAvailableSensorsWithoutInventingZero() {
    let sensor = TemperatureSensor(
        id: "hid:die", name: "Die", source: "PMU tdie", group: .soc, celsius: 84)
    let invalid = TemperatureSensor(
        id: "invalid", name: "Invalid", source: "invalid", group: .other, celsius: .nan)
    let snapshot = statusSnapshot(temperature: 62, sensors: [sensor, invalid])
    let highest = MenuBarPanel.highestTemperature(in: snapshot)
    #expect(highest?.celsius == 84 && highest?.label == "Die")
    #expect(MenuBarPanel.highestTemperature(in: statusSnapshot(temperature: 90, sensors: [sensor]))?.celsius == 90)
    #expect(MenuBarPanel.highestTemperature(in: statusSnapshot(temperature: .nan, sensors: [invalid])) == nil)
    #expect(MenuBarPanel.highestTemperature(in: nil) == nil)
}
