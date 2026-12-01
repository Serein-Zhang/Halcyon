@MainActor
final class LiveSnapshotCache<Key: Equatable, Value> {
    private var key: Key?
    private var cachedValue: Value?

    func value(for key: Key, active: Bool, make: (Value?) -> Value) -> Value {
        if let cachedValue, !active || self.key == key {
            return cachedValue
        }
        let value = make(cachedValue)
        self.key = key
        cachedValue = value
        return value
    }
}
