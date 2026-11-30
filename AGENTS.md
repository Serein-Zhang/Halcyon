# Repository Guidelines

## Project Overview

清晏 · Halcyon is a native macOS menu-bar toolbox (bundle `com.serein.halcyon`), migrated from SereinFan / 折扇 · Fanfold with full git history. Today it ships the Fanfold feature set: telemetry (temperature, fan RPM, thermal pressure, power, battery, CPU/GPU/memory/disk/network), fan control through a root helper, widget, Shortcuts, hotkeys, offline Pro license + 14-day trial, Sparkle updates, zh-Hans/en. The main sidebar is 概览/性能/散热/电源/折扇, with 设置/帮助 fixed at the bottom; unimplemented modules stay hidden. Status words are implemented; the process list, Space Lens and Daily Tools remain unfinished roadmap items (`docs/product/PRODUCT.md` §八, M0–M3). Plans are not evidence; behavior is defined by source, tests and recorded hardware verification. Project rules: `.omp/AGENTS.md`, `.omp/RULES.md`.
Repository structure, target responsibilities, naming, and branch conventions are defined by [docs/architecture/REPOSITORY.md](docs/architecture/REPOSITORY.md).

## Architecture & Data Flow

Target dependency direction (never invert): `CSMC → HalcyonPlatform → HalcyonCore (+LicenseCore) → HalcyonUI (+Brand) → HalcyonApp (+Sparkle)`; `HalcyonHelper → HalcyonPlatform`. Cross-target API uses `package`, not `public`.

- **HalcyonPlatform** — hardware: `SMCConnection`, `HardwareMonitor` → `HardwareSnapshot`, `SystemMetricsSampler`, `BatteryReadings`, `FanController` state machine, XPC wire protocol (`FanHelperProtocol`, version 2), `FanHelperClient` actor, `HelperInstallation`.
- **HalcyonCore** — app logic with no SwiftUI/AppKit/Charts/Sparkle/WidgetKit imports: `PanelState` (control state machine), fan curves, automation rules, settings, telemetry history, license access, `AppModules`.
- **HalcyonUI** — shared SwiftUI components: `Theme`, `Components`, `Motion`, `ValueLayers`, `HistoryCharts`.
- **HalcyonApp** — app shell: `AppDelegate`, `AppModel`, menu-bar popover (`MenuBarPanel`), main window (`MainWindowView` → `PageHost` → one view per `SidebarPage`), Intents, Sparkle.
- **HalcyonHelper** — root LaunchDaemon; the only process that writes SMC.

Read path: `AppDelegate` loop → `Sampler` actor → `HardwareMonitor.snapshot(groups:)` (groups chosen by enabled modules) → `@MainActor` `AppModel` / `PanelState` → SwiftUI; same loop feeds alerts, license enforcement, automation rules, `WidgetBridge.publish`, then `Task.sleep(samplingInterval)`.

Write path: UI → `PanelState.select` (serialized `controlQueue`) → `FanHelperClient` (NSXPC, JSON payload, 3 s timeout) → `HelperDaemon` serial queue → `FanController.apply` → SMC. Helper ticks every second, reconciles readback, and hands fans back to system auto on thermal pressure, ≥95 °C ×5, 20 s non-convergence, stall, client disconnect, sleep, or SIGTERM. Menu bar and main window share one `AppModel` + `PanelState`.

## Key Directories

| Path | Purpose |
| --- | --- |
| `Sources/HalcyonPlatform/` | SMC/IOKit reads, fan controller, helper XPC + installer |
| `Sources/HalcyonCore/` | UI-free state machines, settings (`halcyon.*` keys), history, licensing |
| `Sources/HalcyonUI/` | Design tokens and reusable views |
| `Sources/HalcyonApp/` | App entry, windows, pages, popover, intents |
| `Sources/HalcyonHelper/` | Privileged daemon |
| `Sources/HalcyonWidget/` | WidgetKit extension — **not** in `Package.swift`; built by `Scripts/build/build-widget.sh`, shares `Sources/HalcyonApp/Integrations/Widget/WidgetBridge.swift` |
| `Sources/CSMC/` | C bridges (SMC, `PrivilegedLaunch.c`) |
| `Resources/App/Localization/en.lproj/` | English tables; Chinese literals are the keys |
| `Resources/Widget/` | Widget Info.plist, entitlements, widget/intents/shortcuts strings |
| `Scripts/` | App/widget/intents build, localization check, release |

## Development Commands

```sh
make build                                   # compile
make test                                    # all tests
make check                                   # build, tests, localization, CSMC harness
make app                                     # → .build/Halcyon.app
swift build                                  # equivalent to make build
swift test                                   # equivalent to make test
swift test --filter HalcyonCoreTests         # one target / suite / test name
sh Scripts/check/check-localization.sh       # localization check
sh Scripts/dev/render-ui-snapshots.sh [dir]  # offscreen page/button gallery
sh Scripts/build/build-app.sh [debug|release]
HALCYON_SIGN_IDENTITY=- sh Scripts/build/build-app.sh debug
swift run Halcyon --diagnostics              # read-only, non-GUI hardware report
swift run Halcyon --smc-diagnostics
swift run IconRenderer Resources/App/AppIcon.icns
for s in Scripts/*/*.sh; do sh -n "$s"; done
```

`Scripts/build/build-app.sh` signs with the first Developer ID Application identity, then a local `Halcyon Local Signing` keychain, then ad-hoc. Ad-hoc or a different identity changes the designated requirement; the installed helper may show "needs update". The executable rename also causes the installed helper to show "needs update": the user must authorize one update in Settings on site, and the Agent must not trigger it. Every build deletes `.build/Halcyon.dSYMs`; only release regenerates it. `Scripts/release/make-release.sh` needs `HALCYON_DEVELOPER_ID` + `HALCYON_NOTARY_PROFILE` and is release-only (separate authorization).

## Code Conventions & Common Patterns

- Swift 6 language mode, tools 6.0, macOS 13 minimum (widget 14). 4-space indent, LF (`.editorconfig`). No SwiftFormat/SwiftLint.
- State: `ObservableObject` + `@Published` on `@MainActor` classes (no `@Observable`); injected via `.environmentObject`. Off-main work in actors (`Sampler`, `FanHelperClient`); helper uses one serial `DispatchQueue` (`@unchecked Sendable`).
- DI: protocols (`HelperControlling`, `HelperInstalling`, `LicenseStorage`) and closures (`FanController.IO`, `now:`, `controlAllowed:`) with `.standard`/`.live()` defaults. No container.
- Errors: typed enums (`FanControlError`, `FanHelperError`, `SMCError`). Unknown readings are `nil` / `.unavailable` / `.unsupported` — never `0`. Zero RPM, fanless, unsupported, unreadable are distinct states. Thermal pressure ≠ temperature ≠ RPM.
- `HelperInstallation` maps error strings back to localized text by regex; changing those messages breaks the mapping.
- Localization: zh-Hans is the source language. Write `String(localized: "中文")` / `Text("中文")`; add the English entry at the end of `Resources/App/Localization/en.lproj/Localizable.strings`. Bare Chinese literals outside localized APIs fail `check-localization.sh` unless marked `// localization-ignore:`.
- UI: follow `docs/product/DESIGN.md` (静奢精密仪表, semantic color roles, button hierarchy, interaction states). Use `HalcyonUI` design tokens and reusable components; do not add ad-hoc styling, module-specific color customization, or temperature-style preferences. Respect `Motion` presets and `accessibilityReduceMotion`. Page structure and colors follow the current `SidebarPage` and design-system semantics.
- Product deletions go through `FileManager.trashItem`. The only exception is Sweep (拂尘) "Delete Immediately": irreversible, confirmed separately every time (count and total size shown, no "don't ask again"), never offered for system-protected folders, running app bundles or paths Sweep has not scanned, and never an automatic fallback when a volume has no Trash. System-protected folders are read-only.
- Current SwiftPM targets are `HalcyonApp`, `HalcyonPlatform`, and `HalcyonHelper`; the widget executable is `HalcyonWidget`, and the app executable is `Halcyon`. Only explicitly historical references use the legacy names.
- Commits use Conventional Commits with a Chinese summary (e.g. `fix: 保留不可用传感器读数`). Branches: `main` is the only trunk; `ui/library` is the long-lived design-system branch, regularly synchronized with `main`; other work uses short-lived `<type>/<module>-<topic>` branches and merges by PR, then deletes the branch. There are no long-lived `module/*` branches; one writer per shared file.

## Important Files

- `Sources/HalcyonApp/App/HalcyonEntry.swift` — `@main`; modes: GUI (no args / `--background`, only when bundle ID is `com.serein.halcyon`), `--diagnostics`, `--smc-diagnostics`, `--install-helper`, `--uninstall-helper`.
- `Sources/HalcyonApp/App/AppDelegate.swift` — sampling loop, window/status-item wiring.
- `Sources/HalcyonCore/FanControl/PanelState.swift` — control status machine; `Sources/HalcyonCore/App/Settings.swift` — `SettingsKey` (`halcyon.*`).
- `Sources/HalcyonPlatform/FanControl/FanController.swift`, `Sources/HalcyonHelper/HelperDaemon.swift` — safety-critical control.
- `docs/product/DESIGN.md` — UI design system; `Tests/HalcyonAppTests/UISnapshotRenderer.swift` — env-gated offscreen page renderer.
- `Sources/HalcyonCore/Licensing/LicenseAccess.swift` — Pro/trial gate (Keychain `com.serein.halcyon.license`, `HALCYON1-` prefix, Ed25519).
- `Package.swift`, `Resources/App/Info.plist`, `.github/workflows/ci.yml`, `docs/architecture/ARCHITECTURE.md`, `docs/product/PRODUCT.md`, `docs/release/RELEASING.md`, `SECURITY.md`.

## Runtime/Tooling Preferences

- SwiftPM only; open `Package.swift` in Xcode. Single external dependency: Sparkle `exact: 2.10.1` (update `Package.resolved` with it). CI: macos-15, Xcode 16.4.
- Distribution is Developer ID + notarization + Sparkle via GitHub `Serein-Zhang/Halcyon`; no Mac App Store, no sandbox for the host app, no version branches.
- **Hard boundaries:** default build/test/run must not write SMC, change fan state, run `--install-helper` / `--uninstall-helper`, call sudo, request admin authorization, or install services. Never touch the legacy helper `com.serein.fanfold.helper`. Certificates, hardware writes and releases need separate explicit authorization. No credentials, signing keys or app bundles in the repo; no open-source license without the owner's choice.
- GUI automation of the running app follows the menu-bar rules in `.omp/AGENTS.md` (never click fan-mode, Apply, or helper install/update buttons during read-only checks).

## Testing & QA

- Framework: swift-testing only (`import Testing`, `@Test`, `@Suite`, `#expect`, `try #require`, `@Test(arguments:)`, `Issue.record`); no XCTest. Test names are camelCase sentences without a `test` prefix (`applyWritesModeThenTargetPerFanInIDOrder`). Files: `Tests/<Target>Tests/<Subject>Tests.swift`.
- Hardware is faked, never live: `FanController(io:)` with an in-memory rig (`FanControllerTests.swift`), `FakeHelperClient`/`FakeInstaller` actors + `TestClock` (`PanelStateTests.swift`), `MemoryLicenseStorage`, `DiagnosticSMCSpy`, per-test `UserDefaults(suiteName:)`. Never call `FanController.live()` or `SMCConnection` from tests.
- `HalcyonAppTests` uses `@testable import HalcyonApp`; `HalcyonUITests` exercises AppKit/SwiftUI on `@MainActor`.
- No coverage threshold. Add tests for decoding, state transitions, transactions and error handling. Passing unit tests do not prove GUI behavior or hardware control — those need real-surface / on-machine evidence.
- UI work: before changing views in `Sources/HalcyonUI` or `Sources/HalcyonApp`, read `docs/product/DESIGN.md` and `.omp/plans/archive/UI_HANDOFF.md` (open items, binding visual rules, and screenshot evidence).
