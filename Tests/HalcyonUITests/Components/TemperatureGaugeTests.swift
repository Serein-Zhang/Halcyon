import SwiftUI
import Testing

@testable import HalcyonUI

@MainActor
@Test func temperatureGaugePreservesTheSelectedDisplayUnit() {
    let gauge = TemperatureGauge(celsius: 50, unit: .fahrenheit)
    #expect(gauge.celsius == 50)
    #expect(gauge.unit.value(fromCelsius: 50) == 122)
    #expect(gauge.unit.symbol == "°F")
    #expect(TemperatureGauge(celsius: nil).celsius == nil)
}
