import Foundation
import Testing

/// Every offscreen pass in the English table: main-window pages, shared extras, extension
/// page/trust/menu-bar scenarios, and each feature's state gallery.
///
/// `Bundle.main` switches process-wide and some strings are cached on first use, so this suite
/// must be the only one in its `swift test` process:
/// `HALCYON_UI_SNAPSHOT_LANGUAGE=en HALCYON_UI_SNAPSHOT_DIR=<folder> HALCYON_EXTENSION_SNAPSHOT_DIR=<folder> swift test --filter EnglishUISnapshots`.
/// File names match the Chinese pass, so give it a folder of its own.
@Suite(.serialized)
struct EnglishUISnapshots {
    @Test(
        .enabled(
            if: ProcessInfo.processInfo.environment["HALCYON_UI_SNAPSHOT_DIR"] != nil
                && (try? SnapshotLanguage.requested()) == .english))
    @MainActor
    func renderEveryPageInEnglish() async throws {
        try await SnapshotLanguage.english.rendering {
            try await UISnapshotRenderer().renderPages(in: .english)
            if ProcessInfo.processInfo.environment["HALCYON_EXTENSION_SNAPSHOT_DIR"] != nil {
                try ExtensionsSnapshotTests().render(in: .english)
            }
            try OverviewStateSnapshots().renderOverviewStates()
            try PerformancePageSnapshots().renderPerformancePage()
            try SensorsPageSnapshots().renderSensorsPage()
            try await FanControlSnapshots().renderFanControlPagesAndInstallSheets()
            try await FanControlSnapshots().renderLongSensorNarrow()
            try await SweepSnapshotTests().renderSweepStates()
            try SettingsSnapshotTests().renderSettings()
            try HelpSnapshotTests().renderHelpAndOnboarding()
            try await MenuBarSnapshots().renderPanels()
            try MenuBarSnapshots().renderStatusItems()
        }
    }
}
