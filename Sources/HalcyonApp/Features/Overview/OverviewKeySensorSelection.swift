import HalcyonPlatform

/// A favorite remains visible when its current reading is temporarily unavailable.
struct KeySensorItem: Identifiable {
    let id: String
    let sensor: TemperatureSensor?
    let name: String

    var detail: String {
        guard let source = sensor?.source, source != name else { return name }
        return "\(name) (\(source))"
    }
}

enum KeySensorSelection {
    static func items(
        sensors: [TemperatureSensor], favoriteIDs: [String], catalog: [String: TemperatureSensor]
    ) -> [KeySensorItem] {
        if !favoriteIDs.isEmpty {
            return favoriteIDs.map { id in
                let current = sensors.first { $0.id == id }
                return KeySensorItem(
                    id: id, sensor: current, name: current?.name ?? catalog[id]?.name ?? id)
            }
        }
        return TemperatureSensorGroup.allCases.filter { $0 != .smcRaw }.compactMap { group in
            sensors.filter { $0.group == group && $0.celsius.isFinite }
                .max { $0.celsius < $1.celsius }
                .map { KeySensorItem(id: $0.id, sensor: $0, name: $0.name) }
        }
    }
}
