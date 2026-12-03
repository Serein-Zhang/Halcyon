import Testing

@testable import HalcyonCore

@Test func thermalAssistPolicyDefaultsAndEntersAtTheInclusiveThreshold() {
    var policy = ThermalAssistPolicy()

    #expect(ThermalAssistPolicy.defaultThreshold == 85)
    #expect(ThermalAssistPolicy.thresholdRange.lowerBound == 70)
    #expect(ThermalAssistPolicy.thresholdRange.upperBound == 100)
    #expect(!policy.isHot)
    let didChangeBelowThreshold = policy.update(celsius: 84.99, threshold: 85)
    #expect(!didChangeBelowThreshold)
    let didEnterHotAtThreshold = policy.update(celsius: 85, threshold: 85)
    #expect(didEnterHotAtThreshold)
    #expect(policy.isHot)
    let didChangeWhileStillHot = policy.update(celsius: 85, threshold: 85)
    #expect(!didChangeWhileStillHot)
}

@Test func thermalAssistPolicyUsesAnInclusiveFiveDegreeRecoveryBoundary() {
    var policy = ThermalAssistPolicy()

    let didEnterHot = policy.update(celsius: 85, threshold: 85)
    #expect(didEnterHot)
    let didChangeAboveRecoveryBoundary = policy.update(celsius: 80.01, threshold: 85)
    #expect(!didChangeAboveRecoveryBoundary)
    #expect(policy.isHot)
    let didRecoverAtBoundary = policy.update(celsius: 80, threshold: 85)
    #expect(didRecoverAtBoundary)
    #expect(!policy.isHot)
}

@Test func thermalAssistPolicyAcceptsBothThresholdRangeEndpoints() {
    var policy = ThermalAssistPolicy()

    let didEnterAtLowerBound = policy.update(celsius: 70, threshold: 70)
    #expect(didEnterAtLowerBound)
    let didRecoverAtLowerBound = policy.update(celsius: 65, threshold: 70)
    #expect(didRecoverAtLowerBound)
    let didEnterAtUpperBound = policy.update(celsius: 100, threshold: 100)
    #expect(didEnterAtUpperBound)
}

@Test func missingAndNonFiniteReadingsClearHotState() {
    let unusableReadings: [Double?] = [nil, Double.nan, .infinity, -.infinity]

    for reading in unusableReadings {
        var policy = ThermalAssistPolicy()
        let didEnterHot = policy.update(celsius: 85, threshold: 85)
        #expect(didEnterHot)
        let didClearForUnusableReading = policy.update(celsius: reading, threshold: 85)
        #expect(didClearForUnusableReading)
        #expect(!policy.isHot)
    }
}

@Test func invalidThresholdsClearHotState() {
    for threshold in [69, 101] {
        var policy = ThermalAssistPolicy()
        let didEnterHot = policy.update(celsius: 85, threshold: 85)
        #expect(didEnterHot)
        let didClearForInvalidThreshold = policy.update(celsius: 85, threshold: threshold)
        #expect(didClearForInvalidThreshold)
        #expect(!policy.isHot)
    }
}

@Test func aReadingAfterMissingDataDoesNotInheritThePreviousHotState() {
    var policy = ThermalAssistPolicy()

    let didEnterHot = policy.update(celsius: 85, threshold: 85)
    #expect(didEnterHot)
    let didClearForMissingReading = policy.update(celsius: nil, threshold: 85)
    #expect(didClearForMissingReading)
    let didChangeBelowThresholdAfterMissingReading = policy.update(celsius: 84, threshold: 85)
    #expect(!didChangeBelowThresholdAfterMissingReading)
    #expect(!policy.isHot)
}

@Test func changingTheThresholdAppliesToEntryAndRecovery() {
    var policy = ThermalAssistPolicy()

    let didChangeBelowRaisedThreshold = policy.update(celsius: 85, threshold: 86)
    #expect(!didChangeBelowRaisedThreshold)
    let didEnterAtLoweredThreshold = policy.update(celsius: 85, threshold: 85)
    #expect(didEnterAtLoweredThreshold)
    let didChangeAboveAdjustedRecoveryBoundary = policy.update(celsius: 80, threshold: 80)
    #expect(!didChangeAboveAdjustedRecoveryBoundary)
    #expect(policy.isHot)
    let didRecoverAtAdjustedBoundary = policy.update(celsius: 75, threshold: 80)
    #expect(didRecoverAtAdjustedBoundary)
    #expect(!policy.isHot)
}

@Test func resetReturnsThePolicyToTheOrdinaryState() {
    var policy = ThermalAssistPolicy()

    let didEnterHot = policy.update(celsius: 85, threshold: 85)
    #expect(didEnterHot)
    policy.reset()
    #expect(!policy.isHot)
    policy.reset()
    #expect(!policy.isHot)
}
