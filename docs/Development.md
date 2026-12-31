# Development and verification

[Home](../README.md) · [Architecture](Architecture.md) · [Install](Setup.md) · [Privacy](../SECURITY.md)

## Source map

| Source | Responsibility |
| --- | --- |
| `macOS/App/` | SwiftUI shell, menus, resource sampling, voice, Nexus, Sentinel, WebKit forms and Pocket host |
| `macOS/Saver/` | Private Orbit screen saver, built independently of dashboard state |
| `job_manager.py`, `cron_runner.py`, `process_state.py` | launchd and cron operations, process identity, run and archive handling |
| `macOS/build.py`, `engine.c` and `desktop.py` under `macOS/` | App packaging, embedded CPython and the structured job request interface |
| `macOS/forms.py` and `macOS/communication.py` | Bundle static controls and route permitted requests to isolated account and scheduler processes |
| `Integrations/WhatsAppConversationAssistant/` | Python worker, local capture and approvals, Go linked-device bridge, Swift visual helper and local controls |
| `Integrations/WhatsAppScheduler/` | SQLite queue, review codes, dispatch checks, receipt verification and local forms |
| `macOS/learner.py` | Numerical learning, scoring and optional offline routing |
| `Companion/` | iPhone app with the shared transport in `macOS/App/Link.swift` |

The Mac job engine uses local pipes. The app loads bundled forms through a custom WebKit scheme. Build again after changing those forms. The packaged app and the optional installed WhatsApp runtime have different lifecycles. Development does not require an active sender.

## Intelligence checks

The Swift history harness covers file boundaries, ranking, deadlines, calendar gaps, weather decoding, commute arithmetic and activity retention. Python tests include contradictory model answers and a fictional privacy marker. To check Vision without granting capture access, run the following against a synthetic bitmap.

```sh
work="$(mktemp -d)"
xcrun swiftc -D JOBDECK_TEST -swift-version 5 -parse-as-library macOS/App/*.swift tests/window_text.swift -o "$work/check"
"$work/check"
```

## Checks

Run from the top-level source directory on an Apple silicon development Mac. Build first to exercise the packaged engine checks. Use a disposable macOS user when testing the UI with actual job creation or linking.

```sh
bash scripts/build.sh
codesign --verify --deep --strict dist/Jobdeck.app
hdiutil verify dist/Jobdeck.dmg
PYTHON="$(bash scripts/python.sh -c 'import sys; print(sys.executable)')"
"$PYTHON" -B -m unittest discover -s tests -v
/bin/zsh macOS/check_sentinel.sh
"$PYTHON" -B tests/check_provider_fixtures.py
```

The Python tests use simulated commands and temporary data for the integration onboarding test. It creates two fictional accounts and a paused queue, checks a rejected review code, verifies a permitted draft in the local approval file and cancels it. No account login is required. The provider fixture uses a fake OneDrive response.

The synthetic speech test requires the installed English voice and compatible on-device recognition assets. It renders files without opening the microphone or playing the answer. The Pocket transport fixture uses disposable keys over loopback.

```sh
/bin/zsh macOS/check_voice.sh --planning
work="$(mktemp -d)"
xcrun swiftc -parse-as-library -swift-version 5 macOS/App/Link.swift tests/phone_transport.swift -o "$work/link"
"$work/link"
xcodebuild -project Companion/JobdeckPocket.xcodeproj -target JobdeckPocket -sdk iphonesimulator -configuration Release CODE_SIGNING_ALLOWED=NO SYMROOT="$work/sim" OBJROOT="$work/obj" build
```

To test Orbit in a graphical session, run the following separately. It opens
two temporary windows, focuses the second, requests full screen on Orbit
and checks that exiting restores the original size. It expands the island and briefly places all three board types on each connected screen. Avoid changing focus
during this test.

    work="$(mktemp -d)"
    xcrun swiftc -D JOBDECK_TEST -swift-version 5 -parse-as-library macOS/App/*.swift tests/ambient_window.swift -o "$work/orbit"
    "$work/orbit"

To refresh the six screenshots, run `bash scripts/screenshots.sh` in a graphical Mac session. It compiles the native views with the sample-data flags, renders to `docs/images/` and checks the Orbit frames. Inspect every image for personal details. Do not substitute a live account capture.

## Preparing a source release

1. Use a clean source checkout. Check the file list and inspect diffs, including hidden files and image metadata. Keep account setups and model downloads outside the tree. Review any Git history separately.
2. Run the checks above. Test a fresh user profile, OS permission prompts, a consented linked account and physical Pocket pairing before claiming those paths have been validated for a release. Do not send messages as part of an automated build.
3. Run `bash scripts/python.sh scripts/release.py`. The packager checks its source allowlist, refuses symlinks and unreviewed files and writes `Jobdeck-source.zip` in the parent directory. Review new source files before updating the list. A pattern check cannot guarantee the absence of sensitive information.
4. Publish only reviewed source. Build artifacts are excluded. Review licensing for this code and third-party components before redistributing binaries or model weights. The local build script does not provide Developer ID signing or notarization.

**Developed by Vikassh Dalal**
