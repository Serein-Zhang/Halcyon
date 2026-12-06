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

private func statusFan(_ id: Int, _ rpm: Double?, maximum: Double? = nil) -> FanReading {
    FanReading(id: id, rpm: rpm, minimumRPM: nil, maximumRPM: maximum)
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
    let presentation = StatusItemsText.make(
        statusSnapshot(temperature: 98.4, fans: .available([statusFan(0, 6400, maximum: 6400)])),
        configuration: .init(items: [.init(kind: .temperature), .init(kind: .fastestFan)]),
        unit: .celsius, locale: statusLocale)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    ]
    let textWidth = ["125.0°C", "6,400 RPM"].reduce(CGFloat.zero) {
        $0 + NSAttributedString(string: $1, attributes: attributes).size().width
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
    #expect(presentation.text == "98°C  6,400 RPM")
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

@Test @MainActor func statusItemsWidthIsStableAcrossMissingAndNormalReadingsInBothLayouts() {
    for layout in StatusItemsConfiguration.Layout.allCases {
        var configuration = StatusItemsConfiguration(
            items: [.init(kind: .temperature), .init(kind: .fan), .init(kind: .cpu)], layout: layout)
        let initial = StatusItemsText.make(nil, configuration: configuration, unit: .celsius, locale: statusLocale)
        let rated = StatusItemsText.make(
            statusSnapshot(temperature: -20, fans: .available([statusFan(0, 0, maximum: 9200)]), cpu: 0.09),
            configuration: configuration, unit: .celsius, locale: statusLocale, previous: initial)
        let higher = StatusItemsText.make(
            statusSnapshot(temperature: 124.9, fans: .available([statusFan(0, 9199)]), cpu: 1),
            configuration: configuration, unit: .celsius, locale: statusLocale, previous: rated)
        let missing = StatusItemsText.make(
            nil, configuration: configuration, unit: .celsius, locale: statusLocale, previous: higher)

        #expect(missing.text == initial.text && missing != initial)
        #expect(rated.lines[0][0].reading == "−20°C")
        #expect(higher.text.contains("CPU 100%"))
        let ratedWidth = StatusItemsRenderer.image(rated).size.width
        let initialWidth = StatusItemsRenderer.image(initial).size.width
        #expect(ratedWidth < initialWidth)
        #expect(StatusItemsRenderer.image(higher).size.width == initialWidth)
        #expect(StatusItemsRenderer.image(missing).size.width == initialWidth)

        configuration.showUnits = false
        let unitless = StatusItemsText.make(
            nil, configuration: configuration, unit: .celsius, locale: statusLocale, previous: missing)
        #expect(unitless.text == missing.text && unitless != missing)
        #expect(StatusItemsRenderer.image(unitless).size.width < initialWidth)
    }
}

@Test @MainActor func statusItemsWidthKeepsObservedMaximumAfterOverflow() {
    let configuration = StatusItemsConfiguration(items: [.init(kind: .fan)])
    func presentation(_ rpm: Double, maximum: Double? = nil, previous: StatusItemsPresentation? = nil)
        -> StatusItemsPresentation
    {
        StatusItemsText.make(
            statusSnapshot(fans: .available([statusFan(0, rpm, maximum: maximum)])),
            configuration: configuration, unit: .celsius, locale: statusLocale, previous: previous)
    }
    let initial = presentation(0.5, maximum: 9500)
    let overflow = presentation(1_234_567, previous: initial)
    let restored = presentation(8300, previous: overflow)
    #expect(initial.text == "F1 <1 RPM")
    #expect(overflow.text == "F1 1,234,567 RPM")
    #expect(restored.text == "F1 8,300 RPM")
    let width = StatusItemsRenderer.image(initial).size.width
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)]
    let fullWidth = ["F1 ", "1,234,567 RPM"].reduce(CGFloat.zero) {
        $0 + NSAttributedString(string: $1, attributes: attributes).size().width
    }
    let overflowWidth = StatusItemsRenderer.image(overflow).size.width
    #expect(overflowWidth > width && overflowWidth == ceil(fullWidth))
    #expect(StatusItemsRenderer.image(restored).size.width == overflowWidth)
}

@Test @MainActor func statusItemsWidthReservationResetsWhenConfigurationChanges() {
    var configuration = StatusItemsConfiguration(items: [.init(kind: .fan)])
    func presentation(_ rpm: Double, previous: StatusItemsPresentation? = nil)
        -> StatusItemsPresentation
    {
        StatusItemsText.make(
            statusSnapshot(fans: .available([statusFan(0, rpm)])),
            configuration: configuration, unit: .celsius, locale: statusLocale, previous: previous)
    }

    let initial = presentation(8300)
    let initialWidth = StatusItemsRenderer.image(initial).size.width
    let overflow = presentation(1_234_567, previous: initial)
    let overflowWidth = StatusItemsRenderer.image(overflow).size.width
    let returned = presentation(8300, previous: overflow)
    #expect(overflowWidth > initialWidth)
    #expect(StatusItemsRenderer.image(returned).size.width == overflowWidth)

    configuration.showUnits = false
    let changed = presentation(8300, previous: returned)
    #expect(StatusItemsRenderer.image(changed).size.width < overflowWidth)
}

@Test @MainActor func statusItemsNetworkWidthCoversAllUnitsAndBothRoundingBoundaries() {
    for locale in [statusLocale, Locale(identifier: "fr_FR")] {
        for showUnits in [true, false] {
            let configuration = StatusItemsConfiguration(items: [.init(kind: .networkDownload)], showUnits: showUnits)
            let initial = StatusItemsText.make(nil, configuration: configuration, unit: .celsius, locale: locale)
            let width = StatusItemsRenderer.image(initial).size.width
            #expect(initial.text == "↓—")
            for rate in [0.0, 999.7, 1_000, 9_999, 10_000, 999_999, 1e6, 1e9, 1e12, 1e15] {
                var system = SystemMetrics()
                system.networkDownloadBytesPerSecond = rate
                let measured = StatusItemsText.make(
                    statusSnapshot(system: system), configuration: configuration, unit: .celsius, locale: locale)
                #expect(StatusItemsRenderer.image(measured).size.width == width, "rate \(rate), locale \(locale)")
                if locale == statusLocale && showUnits {
                    if rate == 999.7 { #expect(measured.text == "↓1,000 B/s") }
                    if rate == 9_999 { #expect(measured.text == "↓10.0 KB/s") }
                }
            }
        }
    }
}

@Test @MainActor
func networkDirectionIsShownAsEitherAnIconOrATextArrow() {
    let download = StatusItemsText.make(
        statusSnapshot(),
        configuration: .init(items: [.init(kind: .networkDownload)], showIcons: true),
        unit: .celsius, locale: statusLocale)
    let downloadPart = download.lines[0][0]
    #expect(downloadPart.symbol == "arrow.down")
    #expect(StatusItemsRenderer.labelText(for: downloadPart, iconVisible: true).isEmpty)
    #expect(StatusItemsRenderer.labelText(for: downloadPart, iconVisible: false) == "↓")

    let upload = StatusItemsText.make(
        statusSnapshot(),
        configuration: .init(items: [.init(kind: .networkUpload)], showIcons: true),
        unit: .celsius, locale: statusLocale)
    let uploadPart = upload.lines[0][0]
    #expect(uploadPart.symbol == "arrow.up")
    #expect(StatusItemsRenderer.labelText(for: uploadPart, iconVisible: true).isEmpty)
    #expect(StatusItemsRenderer.labelText(for: uploadPart, iconVisible: false) == "↑")
}
