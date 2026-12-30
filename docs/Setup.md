# Installing and configuring Jobdeck

[Operations, Shield and WhatsApp conversation tools](Operations.md) · Includes routine approval, local privacy settings and optional language support.

[Home](../README.md) · [Guide](Guide.md) · [WhatsApp](WhatsApp.md) · [Privacy](../SECURITY.md)

## Prepare the Mac

The app targets Apple silicon on macOS 14 or later. Building requires a Mac that can run the full Xcode toolchain with a macOS 26 or newer SDK, including the newer speech APIs. An older deployment target alone does not guarantee that Xcode will run on the target Mac. Use a native arm64 terminal.

1. Install Xcode, open it once, finish component installation and select it in **Xcode → Settings → Locations → Command Line Tools**.
2. Install [uv](https://docs.astral.sh/uv/) for its managed standalone Python. If you use Homebrew, `brew install uv` provides the command. A compatible standalone distribution can also be provided directly.
3. Extract the repository or clone it and open Terminal at its root. Verify the following commands before building.

```sh
uname -m
xcrun --sdk macosx --show-sdk-version
xcodebuild -version
uv --version
bash scripts/build.sh
```

The build downloads Python 3.11 if needed, packages a subset of its standard library and the native engine, compiles the SwiftUI app and Orbit saver, signs them locally and verifies the image. Rebuilding replaces outputs in `dist/`. It does not copy anything into Applications, register a service, pair a phone or enroll an account.

| Output | Use |
| --- | --- |
| `dist/Jobdeck.dmg` | Open and drag Jobdeck into Applications. The saver is optional. |
| `dist/Jobdeck-Mac.zip` | The same app, packaged without the disk image. |
| `dist/Jobdeck.app` | The built app bundle. Its main executable is `Contents/MacOS/Jobdeck`. |

Open **/Applications/Jobdeck.app** after ejecting the disk image. Review any macOS security warning before proceeding. Build from reviewed source on your own Mac. Keep Gatekeeper enabled. Apple distribution signing and notarization are separate release steps.

If you already have a standalone arm64 CPython 3.11 with built-in extension modules, set `JOBDECK_PYTHON` to its absolute installation directory. It must contain `bin/python3.11`, `include/python3.11/Python.h`, `lib/libpython3.11.dylib` and the standard library with its license. A normal virtual environment cannot supply those files. Use the same setting when running optional setup commands.

## Personal intelligence settings

Open [Intelligence](Guide.md#personal-intelligence) with **⌘K → Intelligence**. The dashboard can use existing Calendar, Reminders and Mail permissions. Click **Connect day sources** to change them. Meeting title matching, alerts, spoken summaries, activity sampling, weather and Maps lookup have separate controls. To try the library without any permissions, add a sample note such as “I will confirm the invoice by Friday” and review the suggestion. Screen Help also accepts pasted text. The optional local AI setup below enables model comparisons and Qwen explanations.

## First run

1. Check the **Overview** totals and press **⌘R**. A blank account panel or dash is expected for sources you have yet to configure.
2. Press **⌘N**. For a harmless first job, choose launchd, name it “Clock check”, set the command to `/bin/date`, select your home folder and choose a daily time. Save, choose **Run now** and open its output log. Archive the job once finished. Jobs run with your user permissions.
3. In **⌘K → Briefing**, type “How much memory do I have?” and press Return. Use **Speak** for one question or start **Hands-free** for a local listening session. Both require microphone access. Enable **Speak answers** to hear the reply. For a silent typed response use **Read aloud** when needed.
4. Open [Studio](Guide.md#studio-and-context) for display assignments, themes, the island and voice preferences. Click the lightning bolt to choose the menu bar readout. Open Orbit with **⇧⌘D**, choose **Private** for a shared screen or select **Screen saver**. Select the installed saver in System Settings and set the lock delay separately.
5. Check **Sentinel → Assessment**. Follow the specific steps shown for findings. Use **Reviews** for password and provider checks and **Monitoring** for reminders. Optional login is in the gear menu.

## Optional permissions and connections

| Feature | Enable it | Scope |
| --- | --- | --- |
| Day summary | Briefing → connect each source individually | Calendar and Reminders require EventKit full access. Mail needs Automation permission and the Apple Mail app running. Jobdeck reads counts and timing. A separately approved reminder goes to your default list. |
| Voice | Briefing → Speak | Select an input, grant Microphone and, if requested, Speech Recognition. On-device US English support depends on installed speech assets. |
| Monitoring | Sentinel → Monitoring | Allow notifications for new issues and reminders. Review protected settings manually if the app reports Unknown. |
| Identity | Nexus → Identity | Optional breach checks need your email and a Have I Been Pwned subscription key. Start a session only if you want to send both to the provider. Review passwords directly in Passwords. |
| Network | Nexus → Network | Optional Apple connectivity probe. Local peer observations are sampled. |
| OneDrive | Nexus → Storage | Optional remote metadata check needs a public client ID with device flow for personal accounts and Files.Read consent. Confirm the account in Microsoft’s sign-in page. Never paste a client secret into Jobdeck. |
| Messaging | [WhatsApp setup](WhatsApp.md) | Separate, optional local runtime, linking, writer authorization and dispatch. |
| iPhone | [Pocket setup](#iphone) | Same Wi-Fi, a signed Pocket build, Local Network and Camera. |

Disconnect day sources in the card menu. Revoke the corresponding OS permission in **System Settings → Privacy & Security**. Jobs needing access to protected folders may require separate permission. Check the log before granting more access.

## Local AI

The standard questions in Briefing work with local rules. For event learning, install the runtime. For offline topic routing, also install the model. From the source root, run these in order with internet access and several GB of disk space.

```sh
bash scripts/python.sh macOS/install_local.py runtime
bash scripts/python.sh macOS/install_local.py
```

The first command installs MLX and MLX LM into a dedicated environment. The second downloads an MLX community Qwen3 4B Instruct 4-bit snapshot from Hugging Face and checks the weight file against its pinned digest. Keep the underlying managed Python installed.

Relaunch Jobdeck, open **⌘K → Local AI** and run **Test routing locally**. Use Pause or Erase to control learning. The learner measures outcomes and suggestions. It cannot take over the WhatsApp writer. See [metrics and data limits](Guide.md#local-learning).

## iPhone

1. Open `Companion/JobdeckPocket.xcodeproj` in Xcode. Keep the project next to `macOS/` because it shares `Link.swift`.
2. Set **POCKET_ID** at project level and use the same development team for all three targets. See [Pocket setup and controls](Pocket.md) for the watchOS SDK, signing, HomeKit and HealthKit requirements. No signing team or certificate is bundled.
3. Select your iPhone running iOS 17 or later, enable development access if requested and run the scheme. Provisioning must stay valid.
4. With Jobdeck running on your Mac, follow the [two-minute pairing procedure](Guide.md#jobdeck-pocket-for-iphone). Test aggregate counts before enabling remote pause. Keep the QR private.

## Optional Developer mirror

`developer_mirror.py` is an advanced one-way utility. No backup job is installed. It mirrors **all** of `~/Developer`, including hidden files, into `~/OneDrive/Developer`. The OneDrive root must resolve to `~/Library/CloudStorage/OneDrive-Personal`. It **deletes destination-only entries** and may upload credentials to a cloud-synced folder. Skip this feature unless the entire tree is safe to sync and the destination is dedicated to this mirror.

After reviewing the script and making an independent backup, its explicit switch is `--confirm-mirror-and-deletions`. To schedule it, create a daily job with the absolute path to your Python 3.11 executable and to the script, followed by that switch. Use a stable source path. Local completion cannot establish cloud upload or recoverability. Files with unchanged size and modification time may be skipped.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Swift cannot find a speech type | Check the SDK version and selected full Xcode installation. |
| Missing Python files or engine probe failure | Use the standalone managed Python. Unset an incompatible `JOBDECK_PYTHON` override. |
| The job list fails to refresh | Check that the app and its bundled JobdeckEngine came from the same build. Refresh after moving the complete bundle into Applications. |
| The meter stays flat or voice stops | Check mute, Sound → Input, permissions and installed language support. Try a typed question to isolate the microphone path. |
| Missing chip temperature or battery | Hardware and OS support varies. Thermal state can still appear on a Mac without readable sensors. |
| Local worker unavailable | Check the learning environment, disk space and model download. Restart after installation. |
| Account unavailable | Complete [the integration steps](WhatsApp.md), verify the selected slot and keep its Python environment installed. |
| Pocket cannot connect | Use the same non-isolated network, check Local Network access and restart pairing with a new code. |

## Updating and removal

For an update, back up private state, download a fresh source directory, build it, quit Jobdeck and replace the app in the same location. Reinstall the saver separately if changed. The WhatsApp runtime has its own private state. Its installer refuses to overwrite an existing installation. See [service lifecycle](WhatsApp.md#stopping-and-updating) before moving any part of it.

Before removal, archive or migrate active Jobdeck cron entries that depend on its bundled runner. Review launchd schedules separately. Stop optional services, unlink WhatsApp devices, forget Pocket, disable Open at Login, deselect the saver and quit the app. Move the app and any installed Jobdeck Orbit saver to Trash. Check Login Items and privacy permissions. Removing the app alone leaves schedules, logs and local data intact. See [private storage](../SECURITY.md) before deleting anything.
