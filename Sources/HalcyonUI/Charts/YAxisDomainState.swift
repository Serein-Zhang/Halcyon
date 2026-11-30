import Foundation

/// Serializable state for the pure y-domain updater. Pending shrink contains the envelope of
/// continuously eligible smaller ranges, so ordinary sample jitter does not restart its clock.
package struct YAxisDomainState: Equatable, Sendable {
    package let range: ClosedRange<Double>
    package let shrinkRange: ClosedRange<Double>?
    package let shrinkStartedAt: Date?

    package init(
        range: ClosedRange<Double>, shrinkRange: ClosedRange<Double>? = nil,
        shrinkStartedAt: Date? = nil
    ) {
        self.range = range
        self.shrinkRange = shrinkRange
        self.shrinkStartedAt = shrinkStartedAt
    }
}
