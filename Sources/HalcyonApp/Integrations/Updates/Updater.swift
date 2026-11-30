// Sparkle 2 updates.
import AppKit
import Combine
import Sparkle

/// Wraps `SPUStandardUpdaterController`. The feed URL, EdDSA public key and automatic-check
/// default come from Info.plist (`SUFeedURL`, `SUPublicEDKey`, `SUEnableAutomaticChecks`), which
/// `Scripts/build/build-app.sh` writes.
@MainActor
final class Updater: ObservableObject {
    private let controller: SPUStandardUpdaterController
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var isCheckingForUpdates = false

    init() {
        controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        // The privacy statement promises that no hardware data leaves the Mac. Sparkle's optional
        // system profile (model, CPU, memory) is switched off before the first check, overriding any
        // preference stored earlier; the setting persists in the app's user defaults.
        controller.updater.sendsSystemProfile = false
        controller.startUpdater()
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
        controller.updater.publisher(for: \.sessionInProgress).assign(to: &$isCheckingForUpdates)
    }

    /// Bind a Toggle to this. Sparkle stores the choice in the app's user defaults.
    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set {
            objectWillChange.send()
            controller.updater.automaticallyChecksForUpdates = newValue
        }
    }

    var lastUpdateCheckDate: Date? { controller.updater.lastUpdateCheckDate }

    /// User-initiated check; Sparkle shows its own progress and result windows.
    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    /// 「检查更新…」 for the app menu. Sparkle disables it while a check is already running.
    func makeMenuItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: String(localized: "检查更新…"),
            action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
            keyEquivalent: "")
        item.target = controller
        return item
    }
}
