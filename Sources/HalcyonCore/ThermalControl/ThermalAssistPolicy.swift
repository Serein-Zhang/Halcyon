package struct ThermalAssistPolicy {
    package static let defaultThreshold = 85
    package static let thresholdRange = 70...100

    package private(set) var isHot = false

    package init() {}

    /// Updates the thermal state and returns whether it changed.
    /// Unusable readings or thresholds clear the state instead of carrying it forward.
    @discardableResult
    package mutating func update(celsius: Double?, threshold: Int) -> Bool {
        let wasHot = isHot

        guard let celsius, celsius.isFinite, Self.thresholdRange.contains(threshold) else {
            isHot = false
            return wasHot
        }

        isHot = wasHot
            ? celsius > Double(threshold - 5)
            : celsius >= Double(threshold)
        return wasHot != isHot
    }

    package mutating func reset() {
        isHot = false
    }
}
