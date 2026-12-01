// Sparkle 2 updates.
import AppKit
import Combine
import Foundation
import Sparkle

enum UpdateChannel: String {
    case stable
    case beta

    /// Sparkle always includes the default channel; only beta clients opt into beta releases.
    var allowedSparkleChannels: Set<String> {
        switch self {
        case .stable: []
        case .beta: ["beta"]
        }
    }
}

struct UpdateConfiguration {
    let feedURL: URL?
    let channel: UpdateChannel

    var isConfigured: Bool { feedURL != nil }

    init(infoDictionary: [String: Any]) {
        let channelValue = infoDictionary["HalcyonUpdateChannel"] as? String
        channel = channelValue.flatMap(UpdateChannel.init(rawValue:)) ?? .stable
        feedURL = Self.validHTTPSFeedURL(infoDictionary["SUFeedURL"] as? String)
    }

    private static func validHTTPSFeedURL(_ value: String?) -> URL? {
        guard let value,
            let components = URLComponents(string: value),
            components.scheme?.lowercased() == "https",
            let host = components.host, !host.isEmpty,
            components.user == nil,
            components.password == nil,
            components.query == nil,
            components.fragment == nil,
            let url = components.url
        else {
            return nil
        }
        return url
    }
}

@MainActor
private final class UpdatePolicyDelegate: NSObject, SPUUpdaterDelegate {
    private let configuration: UpdateConfiguration

    init(configuration: UpdateConfiguration) {
        self.configuration = configuration
        super.init()
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        configuration.channel.allowedSparkleChannels
    }

    /// Keep the signed bundle's feed authoritative, even if an old Sparkle preference exists.
    func feedURLString(for updater: SPUUpdater) -> String? {
        configuration.feedURL?.absoluteString
    }
}

@MainActor
final class Updater: ObservableObject {
    private let configuration: UpdateConfiguration
    private let channelDelegate: UpdatePolicyDelegate?
    private let controller: SPUStandardUpdaterController?

    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var isCheckingForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = false
    @Published private(set) var automaticallyDownloadsUpdates = false
    @Published private(set) var allowsAutomaticUpdates = false
    @Published private(set) var lastUpdateCheckDate: Date?

    var isConfigured: Bool { configuration.isConfigured }
    var channel: UpdateChannel { configuration.channel }

    init(infoDictionary: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        let configuration = UpdateConfiguration(infoDictionary: infoDictionary)
        self.configuration = configuration

        guard configuration.isConfigured else {
            channelDelegate = nil
            controller = nil
            return
        }

        let delegate = UpdatePolicyDelegate(configuration: configuration)
        channelDelegate = delegate
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: delegate, userDriverDelegate: nil)
        self.controller = controller

        let updater = controller.updater
        // Never send Sparkle's optional system profile, regardless of saved preferences.
        updater.sendsSystemProfile = false
        controller.startUpdater()
        // Remove feed URLs saved by older Sparkle APIs before its deferred first update cycle.
        updater.clearFeedURLFromUserDefaults()

        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
        updater.publisher(for: \.sessionInProgress).assign(to: &$isCheckingForUpdates)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .assign(to: &$automaticallyChecksForUpdates)
        updater.publisher(for: \.automaticallyDownloadsUpdates)
            .assign(to: &$automaticallyDownloadsUpdates)
        updater.publisher(for: \.allowsAutomaticUpdates).assign(to: &$allowsAutomaticUpdates)
        updater.publisher(for: \.lastUpdateCheckDate).assign(to: &$lastUpdateCheckDate)
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        controller?.updater.automaticallyChecksForUpdates = enabled
    }

    func setAutomaticallyDownloadsUpdates(_ enabled: Bool) {
        controller?.updater.automaticallyDownloadsUpdates = enabled
    }

    /// User-initiated check; Sparkle shows its own progress and result windows.
    func checkForUpdates() {
        guard isConfigured, canCheckForUpdates, !isCheckingForUpdates else { return }
        controller?.checkForUpdates(nil)
    }

    /// 「检查更新…」 for the app menu. Sparkle disables it while a check is already running.
    func makeMenuItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: String(localized: "检查更新…"),
            action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
            keyEquivalent: "")
        item.target = controller
        item.isEnabled = isConfigured
        return item
    }
}
