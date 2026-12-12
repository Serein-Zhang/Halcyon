import Foundation
import Testing

@testable import HalcyonApp

@Suite struct SweepTreemapLayoutTests {
    @Test func squarifyPreservesOrderFillsBoundsWithoutOverlap() {
        let bounds = CGRect(x: 17, y: 23, width: 720, height: 410)
        let weights = [60.0, 25, 12, 8, 3, 1]
        let rects = SweepTreemapLayout.squarify(weights, in: bounds)
        #expect(rects.count == weights.count)
        #expect(rects.allSatisfy { bounds.contains($0) && $0.width > 0 && $0.height > 0 })
        for index in rects.indices {
            for other in rects.indices where other > index {
                #expect(rects[index].intersection(rects[other]).width * rects[index].intersection(rects[other]).height < 0.01)
            }
        }
        let area = rects.reduce(0.0) { $0 + Double($1.width * $1.height) }
        #expect(abs(area - Double(bounds.width * bounds.height)) < 1)
        #expect(rects[0].width * rects[0].height > rects[1].width * rects[1].height)
    }

    @Test func zeroAndInvalidWeightsHaveZeroRectanglesWithoutBreakingCoverage() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 80)
        let weights = [0.0, 4, -1, .nan, .infinity, 6]
        let rects = SweepTreemapLayout.squarify(weights, in: bounds)
        #expect(rects.count == weights.count)
        #expect(rects[0] == .zero)
        #expect(rects[2] == .zero)
        #expect(rects[3] == .zero)
        #expect(rects[4] == .zero)
        #expect(abs(rects[1].width * rects[1].height + rects[5].width * rects[5].height - 8_000) < 0.1)
    }

    @Test func zeroWidthAndHeightReturnDegenerateRectangles() {
        let weights = [1.0, 2, 3]
        let expected = Array(repeating: CGRect.zero, count: weights.count)
        #expect(SweepTreemapLayout.squarify(
            weights, in: CGRect(x: 5, y: 7, width: 0, height: 80)) == expected)
        #expect(SweepTreemapLayout.squarify(
            weights, in: CGRect(x: 5, y: 7, width: 80, height: 0)) == expected)
    }

    @Test func extremelyNarrowBoundsStayFiniteContainedAndNonOverlapping() {
        let bounds = CGRect(x: 3, y: 7, width: 720, height: 1)
        let weights = Array(repeating: 1.0, count: 8)
        let rects = SweepTreemapLayout.squarify(weights, in: bounds)

        #expect(rects.count == weights.count)
        #expect(rects.allSatisfy {
            $0.minX.isFinite && $0.minY.isFinite && $0.width.isFinite && $0.height.isFinite
                && $0.width >= 0 && $0.height >= 0 && bounds.contains($0)
        })
        for index in rects.indices {
            for other in rects.indices where other > index {
                let intersection = rects[index].intersection(rects[other])
                #expect(
                    intersection.isNull
                        || intersection.width * intersection.height < 0.01)
            }
        }
        let area = rects.reduce(0.0) { $0 + Double($1.width * $1.height) }
        #expect(abs(area - 720) < 0.01)
        #expect(rects == SweepTreemapLayout.squarify(weights, in: bounds))
    }
}
