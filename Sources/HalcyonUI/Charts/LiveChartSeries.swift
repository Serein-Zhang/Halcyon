import HalcyonCore
import SwiftUI

package struct LiveChartSeries: Identifiable, Equatable {
    package let id: String
    package let name: String
    package let color: Color
    package let points: [SeriesPoint]
    package let dashed: Bool
    package let coloring: ChartThresholdColoring?
    package let latestSample: SeriesLatestSample?

    package init(
        id: String, name: String, color: Color, points: [SeriesPoint], dashed: Bool = false,
        coloring: ChartThresholdColoring? = nil, latestSample: SeriesLatestSample? = nil
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.points = points
        self.dashed = dashed
        self.coloring = coloring
        self.latestSample = latestSample ?? points.last?.latestSample
    }
}
