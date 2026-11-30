import HalcyonPlatform
import Testing
@testable import HalcyonCore

@Test func selectedMenuSensorShowsUnavailableWithoutSubstitutingZero() {
    let sensor = TemperatureSensor(id: "smc:TB0T", name: "TB0T", source: "TB0T", group: .smcRaw, celsius: 42.1)
    let snapshot = HardwareSnapshot(model: "Mac", pressure: .nominal, temperature: nil, fans: .fanless, sensors: [sensor])
    let selected = StatusItemsConfiguration(items: [.init(kind: .sensor, sensorID: sensor.id)])
    let missing = StatusItemsConfiguration(items: [.init(kind: .sensor, sensorID: "missing")])
    #expect(StatusItemsText.make(snapshot, configuration: selected, unit: .celsius).text == "42°C")
    #expect(StatusItemsText.make(snapshot, configuration: missing, unit: .celsius).text == "—")
    #expect(StatusItemsText.make(nil, configuration: selected, unit: .celsius).text == "—")
}
