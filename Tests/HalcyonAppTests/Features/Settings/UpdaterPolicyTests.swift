import AppKit
import Testing
@testable import HalcyonApp

struct UpdaterPolicyTests {
    @Test func configuredFeedAndChannelFollowTheSignedBundle() {
        let stable = UpdateConfiguration(
            infoDictionary: [
                "SUFeedURL": "https://updates.example.test/appcast.xml",
                "HalcyonUpdateChannel": "stable",
            ])
        #expect(stable.isConfigured)
        #expect(stable.channel == .stable)
        #expect(stable.channel.allowedSparkleChannels.isEmpty)

        let beta = UpdateConfiguration(
            infoDictionary: [
                "SUFeedURL": "https://updates.example.test/appcast.xml",
                "HalcyonUpdateChannel": "beta",
            ])
        #expect(beta.isConfigured)
        #expect(beta.channel == .beta)
        #expect(beta.channel.allowedSparkleChannels == ["beta"])
    }

    @Test func onlyHTTPSFeedsWithoutCredentialsQueryOrFragmentAreAccepted() {
        let invalidFeeds = [
            "http://updates.example.test/appcast.xml",
            "https://user:secret@updates.example.test/appcast.xml",
            "https://updates.example.test/appcast.xml?token=secret",
            "https://updates.example.test/appcast.xml#fragment",
            "not a URL",
        ]

        for feed in invalidFeeds {
            let configuration = UpdateConfiguration(infoDictionary: ["SUFeedURL": feed])
            #expect(!configuration.isConfigured)
        }
    }

    @Test @MainActor
    func missingOrInvalidFeedDisablesUpdateControlsWithoutStartingSparkle() {
        let updater = Updater(
            infoDictionary: [
                "SUFeedURL": "http://updates.example.test/appcast.xml",
                "HalcyonUpdateChannel": "beta",
            ])

        #expect(!updater.isConfigured)
        #expect(updater.channel == .beta)
        #expect(!updater.canCheckForUpdates)
        #expect(!updater.isCheckingForUpdates)
        #expect(!updater.automaticallyChecksForUpdates)
        #expect(!updater.automaticallyDownloadsUpdates)
        #expect(!updater.allowsAutomaticUpdates)
        #expect(!updater.makeMenuItem().isEnabled)

        updater.checkForUpdates()
        #expect(!updater.isCheckingForUpdates)
    }
}
