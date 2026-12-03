import Testing

@testable import HalcyonPlatform

@Suite struct SweepVisibleDepthPolicyTests {
    private let homeDirectory = "/Users/Alice"

    @Test func ruleAncestorsHaveEnoughDepthToReachTargets() {
        let policy = SweepVisibleDepthPolicy(homeDirectory: homeDirectory)

        #expect(policy.remainingDepth(at: homeDirectory) == 5)
        #expect(policy.remainingDepth(at: "\(homeDirectory)/Library") == 4)
        #expect(policy.remainingDepth(at: "\(homeDirectory)/go") == 3)
    }

    @Test func rootAndDataVolumeRootReachPolicyTargets() {
        let policy = SweepVisibleDepthPolicy(homeDirectory: homeDirectory)

        #expect(policy.remainingDepth(at: "/") == 7)
        #expect(policy.remainingDepth(at: "/System/Volumes/Data") == 7)
    }

    @Test func unrelatedSiblingIsNotExpandedForPolicyTargets() {
        let policy = SweepVisibleDepthPolicy(homeDirectory: homeDirectory)

        #expect(policy.remainingDepth(at: "\(homeDirectory)/Music") == 0)
    }

    @Test func cacheDepthDecreasesWithEachPathLevel() {
        let policy = SweepVisibleDepthPolicy(homeDirectory: homeDirectory)
        let cachePath = "\(homeDirectory)/Library/Caches"

        #expect(policy.remainingDepth(at: cachePath) == 2)
        #expect(policy.remainingDepth(at: "\(cachePath)/first") == 1)
        #expect(policy.remainingDepth(at: "\(cachePath)/first/second") == 0)
        #expect(policy.remainingDepth(at: "\(cachePath)/first/second/third") == 0)
    }

    @Test func dataVolumePathIsNormalizedBeforePolicyMatching() {
        let policy = SweepVisibleDepthPolicy(homeDirectory: homeDirectory)
        let cachePath = "/System/Volumes/Data\(homeDirectory)/Library/Caches"

        #expect(policy.remainingDepth(at: cachePath) == 2)
        #expect(policy.remainingDepth(at: "\(cachePath)/first") == 1)
    }

    @Test func cachePrefixDoesNotMatchSiblingName() {
        let policy = SweepVisibleDepthPolicy(homeDirectory: homeDirectory)

        #expect(policy.remainingDepth(at: "\(homeDirectory)/Library/CachesX") == 0)
    }

    @Test func unmatchedPathHasNoRemainingDepth() {
        let policy = SweepVisibleDepthPolicy(homeDirectory: homeDirectory)

        #expect(policy.remainingDepth(at: "\(homeDirectory)/Library/Preferences") == 0)
    }

    @Test func overlappingRulesUseTheMaximumDepth() {
        // The injected empty home makes the user and system cache rules share this prefix.
        let policy = SweepVisibleDepthPolicy(homeDirectory: "")

        #expect(policy.remainingDepth(at: "/Library/Caches") == 2)
    }
}
