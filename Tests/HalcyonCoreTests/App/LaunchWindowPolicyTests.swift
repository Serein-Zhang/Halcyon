import Foundation
import HalcyonTestSupport
import Testing
@testable import HalcyonCore

@Suite
struct LaunchWindowPolicyTests {
    /// Written out row by row so the test does not restate the rule it checks.
    @Test(arguments: [
        (LaunchOrigin.manual, false, false, true),
        (LaunchOrigin.manual, false, true, true),
        (LaunchOrigin.manual, true, false, true),
        (LaunchOrigin.manual, true, true, true),
        (LaunchOrigin.backgroundArgument, false, false, false),
        (LaunchOrigin.backgroundArgument, false, true, false),
        (LaunchOrigin.backgroundArgument, true, false, false),
        (LaunchOrigin.backgroundArgument, true, true, false),
        (LaunchOrigin.loginItem, false, false, true),
        (LaunchOrigin.loginItem, false, true, true),
        // Unfinished onboarding still opens the window so the first-run sheet appears.
        (LaunchOrigin.loginItem, true, false, true),
        (LaunchOrigin.loginItem, true, true, false),
    ])
    func launchWindowPolicyMatchesEveryOriginAndPreferenceCombination(
        origin: LaunchOrigin, menuBarOnlyAtLogin: Bool, onboardingCompleted: Bool, shows: Bool
    ) {
        #expect(
            LaunchWindowPolicy.showsWindowAtLaunch(
                origin: origin, menuBarOnlyAtLogin: menuBarOnlyAtLogin,
                onboardingCompleted: onboardingCompleted) == shows)
    }

    @Test
    func menuBarOnlyPreferenceDefaultsOnForMissingAndNonBoolValues() {
        let isolatedDefaults = IsolatedDefaults(prefix: "halcyon.tests.launch-window-policy")
        defer { isolatedDefaults.remove() }
        let defaults = isolatedDefaults.defaults

        #expect(LaunchWindowPolicy.menuBarOnlyAtLogin(in: defaults))

        defaults.set(false, forKey: SettingsKey.loginMenuBarOnly)
        #expect(!LaunchWindowPolicy.menuBarOnlyAtLogin(in: defaults))

        defaults.set("off", forKey: SettingsKey.loginMenuBarOnly)
        #expect(LaunchWindowPolicy.menuBarOnlyAtLogin(in: defaults))
    }
}
