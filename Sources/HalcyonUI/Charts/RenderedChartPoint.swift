import Foundation

struct RenderedChartPoint: Identifiable {
    var id: Date { date }
    let date: Date
    let value: Double
    let segmentKey: String
}
