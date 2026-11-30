package enum LiveChartScale: Equatable, Sendable {
    case percentage
    case automatic(minimumSpan: Double, floor: Double? = nil)
}