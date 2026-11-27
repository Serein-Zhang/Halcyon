import AppKit
import Foundation
import MistCore
import Testing

@testable import HalcyonCore
@testable import SereinFan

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
