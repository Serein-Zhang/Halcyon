import HalcyonCore
import Testing
@testable import HalcyonApp

@Test func sensorAlertThresholdStepperAdvancesOneDisplayedDegree() {
    #expect(sensorAlertThresholdStepCelsius(for: .celsius) == 1)

    let step = sensorAlertThresholdStepCelsius(for: .fahrenheit)
    #expect(step == 5.0 / 9.0)

    for celsius in [-20.0, 0.0, 20.0, 21.0, 80.0] {
        let before = TemperatureUnit.fahrenheit.value(fromCelsius: celsius)
        let after = TemperatureUnit.fahrenheit.value(fromCelsius: celsius + step)
        #expect(abs((after - before) - 1) < 0.000_001)
        #expect(after.rounded() - before.rounded() == 1)
    }
}
