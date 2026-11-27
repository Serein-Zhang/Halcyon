# Repository Guidelines

## Project Overview

清晏 · Halcyon is a native macOS menu-bar toolbox (bundle `com.serein.halcyon`), migrated from SereinFan / 折扇 · Fanfold with full git history. Today it ships the Fanfold feature set: telemetry (temperature, fan RPM, thermal pressure, power, battery, CPU/GPU/memory/disk/network), fan control through a root helper, widget, Shortcuts, hotkeys, offline Pro license + 14-day trial, Sparkle updates, zh-Hans/en. Status words, process list, Space Lens and Daily Tools are roadmap items (`docs/PRODUCT.md` §八, M0–M3) — `ModulePlaceholderView` stands in for unbuilt modules. Plans are not evidence; behavior is defined by source, tests and recorded hardware verification. Project rules: `.omp/AGENTS.md`, `.omp/RULES.md`.

## Architecture & Data Flow

Target dependency direction (never invert): `CSMC → MistCore → HalcyonCore (+LicenseCore) → HalcyonUI (+Brand) → SereinFan (+Sparkle)`; `SereinFanHelper → MistCore`. Cross-target API uses `package`, not `public`.

- **MistCore** — hardware: `SMCConnection`, `HardwareMonitor` → `HardwareSnapshot`, `SystemMetricsSampler`, `BatteryReadings`, `FanController` state machine, XPC wire protocol (`FanHelperProtocol`, version 2), `FanHelperClient` actor, `HelperInstallation`.
- **HalcyonCore** — app logic with no SwiftUI/AppKit/Charts/Sparkle/WidgetKit imports: `PanelState` (control state machine), fan curves, automation rules, settings, telemetry history, license access, `AppModules`.
- **HalcyonUI** — shared SwiftUI components: `Theme`, `Components`, `Motion`, `ValueLayers`, `HistoryCharts`.
- **SereinFan** — app shell: `AppDelegate`, `AppModel`, menu-bar popover (`MenuBarPanel`), main window (`MainWindowView` → `PageHost` → one view per `SidebarPage`), Intents, Sparkle.
- **SereinFanHelper** — root LaunchDaemon; the only process that writes SMC.

Read path: `AppDelegate` loop → `Sampler` actor → `HardwareMonitor.snapshot(groups:)` (groups chosen by enabled modules) → `@MainActor` `AppModel` / `PanelState` → SwiftUI; same loop feeds alerts, license enforcement, automation rules, `WidgetBridge.publish`, then `Task.sleep(samplingInterval)`.

Write path: UI → `PanelState.select` (serialized `controlQueue`) → `FanHelperClient` (NSXPC, JSON payload, 3 s timeout) → `HelperDaemon` serial queue → `FanController.apply` → SMC. Helper ticks every second, reconciles readback, and hands fans back to system auto on thermal pressure, ≥95 °C ×5, 20 s non-convergence, stall, client disconnect, sleep, or SIGTERM. Menu bar and main window share one `AppModel` + `PanelState`.

## Key Directories

| Path | Purpose |
| --- | --- |
| `Sources/MistCore/` | SMC/IOKit reads, fan controller, helper XPC + installer |
| `Sources/HalcyonCore/` | UI-free state machines, settings (`halcyon.*` keys), history, licensing |
| `Sources/HalcyonUI/` | Design tokens and reusable views |
| `Sources/SereinFan/` | App entry, windows, pages, popover, intents |
| `Sources/SereinFanHelper/` | Privileged daemon |
| `Sources/FanfoldWidget/` | WidgetKit extension — **not** in `Package.swift`; built by `Scripts/build-widget.sh` with `-D FANFOLD_WIDGET`, shares `Sources/SereinFan/WidgetBridge.swift` |
| `Sources/CSMC/` | C bridges (SMC, `PrivilegedLaunch.c`) |
| `Resources/Localization/en.lproj/` | English tables; Chinese literals are the keys |
| `Resources/Widget/` | Widget Info.plist, entitlements, widget/intents/shortcuts strings |
| `Scripts/` | App/widget/intents build, localization check, release |

## Development Commands

```sh
swift build                                   # compile
swift test                                    # all tests (CI: --configuration debug)
swift test --filter HalcyonCoreTests          # one target / suite / test name
sh Scripts/check-localization.sh              # required before merge
sh Scripts/render-ui-snapshots.sh [dir]       # offscreen PNGs of every page, light/dark, + button-state gallery (no GUI, no hardware)
sh Scripts/build-app.sh [debug|release]       # → .build/Halcyon.app (default release)
HALCYON_SIGN_IDENTITY=- sh Scripts/build-app.sh debug   # force ad-hoc
swift run SereinFan --diagnostics             # read-only, non-GUI hardware report
swift run SereinFan --smc-diagnostics
swift run IconRenderer Resources/AppIcon.icns
for s in Scripts/*.sh; do sh -n "$s"; done    # script syntax (CI)
```

`build-app.sh` signs with the first Developer ID Application identity, then a local `Halcyon Local Signing` keychain, then ad-hoc. Ad-hoc or a different identity changes the designated requirement, so the installed helper shows "needs update" — do not reinstall the helper for that. Every build deletes `.build/Halcyon.dSYMs`; only release regenerates it. `Scripts/make-release.sh` needs `HALCYON_DEVELOPER_ID` + `HALCYON_NOTARY_PROFILE` and is release-only (separate authorization).

## Code Conventions & Common Patterns

- Swift 6 language mode, tools 6.0, macOS 13 minimum (widget 14). 4-space indent, LF (`.editorconfig`). No SwiftFormat/SwiftLint.
- State: `ObservableObject` + `@Published` on `@MainActor` classes (no `@Observable`); injected via `.environmentObject`. Off-main work in actors (`Sampler`, `FanHelperClient`); helper uses one serial `DispatchQueue` (`@unchecked Sendable`).
- DI: protocols (`HelperControlling`, `HelperInstalling`, `LicenseStorage`) and closures (`FanController.IO`, `now:`, `controlAllowed:`) with `.standard`/`.live()` defaults. No container.
- Errors: typed enums (`FanControlError`, `FanHelperError`, `SMCError`). Unknown readings are `nil` / `.unavailable` / `.unsupported` — never `0`. Zero RPM, fanless, unsupported, unreadable are distinct states. Thermal pressure ≠ temperature ≠ RPM.
- `HelperInstallation` maps error strings back to localized text by regex; changing those messages breaks the mapping.
- Localization: zh-Hans is the source language. Write `String(localized: "中文")` / `Text("中文")`; add the English entry at the end of `Resources/Localization/en.lproj/Localizable.strings`. Bare Chinese literals outside localized APIs fail `check-localization.sh` unless marked `// localization-ignore:`.
- UI: follow `docs/DESIGN.md` (墨与天青 visual language, button hierarchy, interaction states). Use `Theme` tokens (`Theme.accent` is the app tint), `Font.app(_:)` (system style +2 pt), `Motion` presets (respect `accessibilityReduceMotion`), and the `HalcyonUI` components (`PageHeader(symbol:tint:)`, `CardHeader`, `instrumentCard()`, `SegmentedChoice`, `MeterBar`, `PrimaryButtonStyle` / `SoftButtonStyle` / `QuietButtonStyle` / `CardButtonStyle` / `RowButtonStyle`) rather than ad-hoc styling or `.borderedProminent`. Each page's icon and color come from `SidebarPage.symbol` / `.tint`.
- Product deletions go through `FileManager.trashItem`; system-protected folders are read-only.
- Target names (`SereinFan`, `MistCore`, `FanfoldWidget`, …) stay until after 1.0.
- Commits: `fix:` / `feat:` / `refactor:` / `docs:` / `chore:` prefixes (e.g. `fix: preserve unavailable sensor readings`); never imitate the auto-generated "保存本机更新 <timestamp>" commits. Branches: `main`, `module/*`, short-lived `feat/…`, merged by PR; one writer per shared file.

## Important Files

- `Sources/SereinFan/Fanfold.swift` — `@main`; modes: GUI (no args / `--background`, only when bundle ID is `com.serein.halcyon`), `--diagnostics`, `--smc-diagnostics`, `--install-helper`, `--uninstall-helper`.
- `Sources/SereinFan/AppDelegate.swift` — sampling loop, window/status-item wiring.
- `Sources/HalcyonCore/PanelState.swift` — control status machine; `Settings.swift` — `SettingsKey` (`halcyon.*`).
- `Sources/MistCore/FanController.swift`, `Sources/SereinFanHelper/HelperDaemon.swift` — safety-critical control.
- `docs/DESIGN.md` — UI design system; `Tests/SereinFanTests/UISnapshotRenderer.swift` — env-gated offscreen page renderer.
- `Sources/HalcyonCore/LicenseAccess.swift` — Pro/trial gate (Keychain `com.serein.halcyon.license`, `HALCYON1-` prefix, Ed25519).
- `Package.swift`, `Resources/Info.plist`, `.github/workflows/ci.yml`, `docs/ARCHITECTURE.md`, `docs/PRODUCT.md`, `docs/RELEASING.md`, `SECURITY.md`.

## Runtime/Tooling Preferences

- SwiftPM only; open `Package.swift` in Xcode. Single external dependency: Sparkle `exact: 2.10.1` (update `Package.resolved` with it). CI: macos-15, Xcode 16.4.
- Distribution is Developer ID + notarization + Sparkle via GitHub `Serein-Zhang/Halcyon`; no Mac App Store, no sandbox for the host app, no version branches.
- **Hard boundaries:** default build/test/run must not write SMC, change fan state, run `--install-helper` / `--uninstall-helper`, call sudo, request admin authorization, or install services. Never touch the legacy helper `com.serein.fanfold.helper`. Certificates, hardware writes and releases need separate explicit authorization. No credentials, signing keys or app bundles in the repo; no open-source license without the owner's choice.
- GUI automation of the running app follows the menu-bar rules in `.omp/AGENTS.md` (never click fan-mode, Apply, or helper install/update buttons during read-only checks).

## Testing & QA

- Framework: swift-testing only (`import Testing`, `@Test`, `@Suite`, `#expect`, `try #require`, `@Test(arguments:)`, `Issue.record`); no XCTest. Test names are camelCase sentences without a `test` prefix (`applyWritesModeThenTargetPerFanInIDOrder`). Files: `Tests/<Target>Tests/<Subject>Tests.swift`.
- Hardware is faked, never live: `FanController(io:)` with an in-memory rig (`FanControllerTests.swift`), `FakeHelperClient`/`FakeInstaller` actors + `TestClock` (`PanelStateTests.swift`), `MemoryLicenseStorage`, `DiagnosticSMCSpy`, per-test `UserDefaults(suiteName:)`. Never call `FanController.live()` or `SMCConnection` from tests.
- `SereinFanTests` uses `@testable import SereinFan`; `HalcyonUITests` exercises AppKit/SwiftUI on `@MainActor`.
- No coverage threshold. Add tests for decoding, state transitions, transactions and error handling. Passing unit tests do not prove GUI behavior or hardware control — those need real-surface / on-machine evidence.
- UI work: before changing views in `Sources/HalcyonUI` or `Sources/SereinFan`, read `docs/DESIGN.md` and `.omp/plans/UI_HANDOFF.md` (open items, binding visual rules, and the screenshot review every UI change must go through).
