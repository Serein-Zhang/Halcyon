import Foundation
import HalcyonPlatform

/// Display-only temperature: the reading the user chose in Settings › 温度与历史.
///
/// Status words, high-temperature alerts, fan curves, automatic rules and thermal assist keep using
/// the fixed chip reading `HardwareSnapshot.temperature`; never route those through this type.
package enum PrimaryTemperatureDisplay {
    /// The current primary reading in Celsius; unknown or non-finite readings stay `nil`, never zero.
    package static func celsius(_ snapshot: HardwareSnapshot?) -> Double? {
        guard let value = snapshot?.primaryTemperature?.celsius, value.isFinite else { return nil }
        return value
    }

    /// 「芯片最高温度 · PMU2 tdie2」: the selected source, then the sensor actually read when it adds
    /// information. `nil` before the first snapshot.
    package static func sourceDetail(_ snapshot: HardwareSnapshot?) -> String? {
        guard let snapshot else { return nil }
        let source = snapshot.primaryTemperatureSource.title
        guard let label = snapshot.primaryTemperature?.label, !label.isEmpty, label != source else {
            return source
        }
        return source + " · " + label
    }

    /// 「主温度 · 芯片最高温度 · PMU2 tdie2」; 「主温度 · —」 before the first snapshot.
    package static func title(_ snapshot: HardwareSnapshot?) -> String {
        String(localized: "主温度") + " · " + (sourceDetail(snapshot) ?? DisplayFormat.unavailable)
    }
}

/// The attention threshold (Celsius) shared by every temperature chart: the dashed line and the
/// below/above colouring of a curve use this one value, on the series the chart actually plots.
package enum TemperatureChartThreshold {
    package static let celsius = StatusWordCalculator.sustainedTemperatureThreshold
}
