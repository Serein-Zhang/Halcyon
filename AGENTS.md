# Halcyon contributor guidance

`Halcyon` is the engineering name (repository and Swift package); the app is 清晏 · Halcyon (bundle ID `com.serein.halcyon`). Source targets keep their historical names (`SereinFan`, `MistCore`, `SereinFanHelper`, `FanfoldWidget`) until after 1.0; see `.omp/AGENTS.md`.

- Build with `swift build`; run hardware-independent tests with `swift test`.
- Package a local app with `sh Scripts/build-app.sh`. It signs with the keychain's Developer ID Application identity when one is available; an ad-hoc build changes the code identity, so the installed helper then reports that it needs an update.
- Keep AppKit presentation in `Sources/SereinFan`, monitoring and control policy in `Sources/MistCore`, and C/IOKit bridges in `Sources/CSMC`.
- Default development and CI must not write SMC, change fan state, invoke `--install-helper` or `--uninstall-helper`, request administrator authorization, or install services. Hardware control validation needs a separate explicit request.
- Preserve unavailable sensor readings as unavailable; zero RPM, fanless, unsupported and unreadable are distinct states.
- Fan control is available on native Apple silicon Macs with 1 to 4 fans. `Mac17,9` has been tested on hardware; other eligible models are beta. Do not claim successful control without machine-specific evidence.
- Never commit credentials, signing identities, private diagnostics or generated app bundles.
- Record fixed upstream sources and applicable licenses when incorporating third-party code. Do not assign an open-source license to this project without the owner's choice.
- Use small reviewable changes. Update relevant docs and run the tests affected by each change. Keep one writer per shared file when delegating work.

`.omp/` holds the project's OMP configuration; `docs/PRODUCT.md` holds the product concept and roadmap. Plans are not evidence of implemented features; product behavior is defined by source, tests and the documented verification status.
