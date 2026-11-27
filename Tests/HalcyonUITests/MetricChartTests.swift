import Foundation
import Testing

@testable import HalcyonUI

@Test func chartTicksFallOnWholeStepsAwayFromTheEdges() {
    func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
    #expect(
        MetricChart.timeTicks(in: date(3030)...date(3930)).map(\.timeIntervalSinceReferenceDate)
            == [3300, 3600])
    #expect(
        MetricChart.timeTicks(in: date(0)...date(300)).map(\.timeIntervalSinceReferenceDate)
            == [60, 120, 180, 240])
    #expect(MetricChart.timeTicks(in: date(10)...date(10)).isEmpty)
}
