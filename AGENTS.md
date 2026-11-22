# SereinFan contributor guidance

SereinFan is the engineering name; the app is 听岚 · Mistwhisper.

- Build with `swift build`; run hardware-independent tests with `swift test`.
- Package a local app with `sh Scripts/build-app.sh release`. The signature is ad-hoc, not a Developer ID distribution signature.
- Keep AppKit presentation in `Sources/SereinFan`, monitoring and control policy in `Sources/MistCore`, and C/IOKit bridges in `Sources/CSMC`.
- Default development and CI must not write SMC, change fan state, invoke `--fan-worker`, request administrator authorization, or install services. Hardware control validation needs a separate explicit request.
- Preserve unavailable sensor readings as unavailable; zero RPM, fanless, unsupported and unreadable are distinct states.
- Fixed RPM control is experimental and gated to native arm64 Mac17,9. Do not broaden support or claim successful control without machine-specific evidence.
- Never commit credentials, signing identities, private diagnostics or generated app bundles.
- Record fixed upstream sources and applicable licenses when incorporating third-party code. Do not assign an open-source license to this project without the owner's choice.
- Use small reviewable changes. Update relevant docs and run the tests affected by each change. Keep one writer per shared file when delegating work.

`.omp/` contains optional local-agent configuration and historical plans; plans are not evidence of implemented features. Product behavior is defined by source, tests and the documented verification status.
