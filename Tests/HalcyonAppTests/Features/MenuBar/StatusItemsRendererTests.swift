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
    let singleImage = StatusItemsRenderer.image(single, brandImage: brand)
    let doubleImage = StatusItemsRenderer.image(double, brandImage: brand)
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
    let plain = StatusItemsRenderer.image(presentation)
    #expect(plain.size.width == ceil(textWidth + 10))
    #expect(plain.size.height == 22)

    let withIcons = StatusItemsRenderer.image(
        StatusItemsPresentation(lines: presentation.lines, showIcons: true))
    #expect(withIcons.size.width == ceil(textWidth + 10 + 2 * (11 + 3)))

    let brand = NSImage(size: NSSize(width: 22, height: 14))
    let withBrand = StatusItemsRenderer.image(presentation, brandImage: brand)
    #expect(withBrand.size.width == plain.size.width + 22 + 6)
    #expect(presentation.accessibilityText == "Temperature 98°C, Fan 6,400 RPM")
}

@Test @MainActor func statusItemsRendererKeepsIconOnlyAndUnavailableReadingsLegible() {
    let brand = NSImage(size: NSSize(width: 22, height: 14))
    let iconOnly = StatusItemsRenderer.image(
        StatusItemsPresentation(lines: [], showIcons: false), brandImage: brand)
    #expect(iconOnly.size == NSSize(width: 22, height: 22))
    #expect(iconOnly.isTemplate)

    let unavailable = StatusItemsText.make(
        nil,
        configuration: .init(
            items: [.init(kind: .temperature), .init(kind: .fastestFan)],
            layout: .twoLines, showIcons: true),
        unit: .celsius, locale: statusLocale)
    let image = StatusItemsRenderer.image(unavailable)
    #expect(image.size.width > 8 + 3)
    #expect(image.size.height >= 22 && image.size.height <= 26)
    #expect(unavailable.text == "—\n—")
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
