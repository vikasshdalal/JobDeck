# Jobdeck for Mac

**Developed by Vikassh Dalal** · Version 10.1 · Apple silicon · macOS 14+

Jobdeck brings scheduled work, Mac health, security reviews and optional WhatsApp tools into one native dashboard. Find out why a job stopped, check your next free hour or leave a live system display on a second screen. The Mac job manager runs locally with its own Python runtime. No dashboard server or account is required.

[Install and configure](docs/Setup.md) · [Architecture](docs/Architecture.md) · [Feature guide](docs/Guide.md) · [WhatsApp setup](docs/WhatsApp.md) · [Privacy](SECURITY.md) · [Build and test](docs/Development.md)

![Jobdeck Overview showing demo jobs, a day summary, security review counts and two example accounts](docs/images/overview.png)

*Screenshots show the Mac interface rendered with fictional data. Your own jobs appear on first launch. The two account slots start empty.*

## Architecture

Explore the [logical map](docs/Architecture.md#logical-map), [technical connections](docs/Architecture.md#technical-map) and [Smart Home paths](docs/Architecture.md#smart-home). The guide traces a spoken question, a scheduled job, a WhatsApp delivery and a Pocket approval to the code that handles each one.

## Build and install

Use an Apple silicon Mac, a recent full Xcode with the macOS 26 SDK or newer and [uv](https://docs.astral.sh/uv/). Open Xcode once to finish setup. Download and extract the source, open Terminal in the folder containing this README, then run

```sh
bash scripts/build.sh
open dist/Jobdeck.dmg
```

The build obtains a managed Python 3.11 if necessary. Drag **Jobdeck** to **Applications**, eject the image and open the app from Applications. Keep it there so cron jobs can find the bundled runner. The local build is ad hoc signed and has no Apple notarization. The script leaves existing installations alone. [Detailed instructions and troubleshooting](docs/Setup.md) cover prerequisites, optional modules, updates and removal.

**Try it first** — Click a job to inspect its schedule and logs. Press **⌘K** and ask “How much memory do I have?” in **Briefing**. Press **⇧⌘D** to open Orbit. These steps work without linking accounts, enabling automation or downloading model weights.

## Conversation pulse in 10.1

Open **WhatsApp → Conversations**, choose a direct chat and select **Conversation pulse → Enable for this chat**. The optional local report shows a participation score, initiation and reply patterns, tone cues and recurring topics from available history. It leaves automated replies and schedules unchanged. [What the score measures](docs/WhatsApp.md#conversation-pulse)

## WhatsApp routines in 10.0.1

Choose a direct chat under **WhatsApp → Conversations → Reply settings → Daily greetings & follow-ups**. Set the person's time zone, wake time and bedtime. Enable morning greetings, bedtime wishes or a single contextual follow-up after six quiet hours. Each option starts off. A scheduled greeting can go out independently while a question waits for a personal answer. The conversation shows the latest greeting outcomes. [Timing, limits and upgrading both bridges](docs/WhatsApp.md#daily-greetings-and-follow-ups)

## Deep Clean in 9.9

Open **⌘K → Deep Clean → Smart Scan → Scan**. Review recommended caches by app, then select **Review cleanup**. Move files to Trash for recovery or choose **Free Space Now** for a cache-only selection. Permanent removal requires a second confirmation. **Full Mac** remains available for mapping the startup disk and reviewing other files.

[Scan and restore files](docs/Controls.md#deep-clean) · [Preview Deep Clean with sample data](docs/images/deep-clean.png)

## Contact expectations in 9.6

Open **WhatsApp → Conversations**, select a direct chat and choose **Reply settings → What this person values**. Pick priorities such as emotional intelligence, respect or maturity. Describe what helps the person feel heard and what to avoid. Choose how to handle flirting and save. These optional settings stay separate for each contact and account.

For example, “Acknowledge their frustration first. Ask if they want advice. Avoid jokes during disagreements.” The guidance applies to generated replies and drafts. In **Ask assistant**, you can switch it off for a single draft. The configured writer receives the guidance when used. Keep private facts out of these notes.

## Draft a WhatsApp message in 9.5

Open **WhatsApp → Conversations**, select a contact or group and choose **Ask assistant**. Describe what to say, choose a tone and select **Draft message**. For example, “Let them know I’m running ten minutes late and ask whether that still works.” Edit the text, ask for another version or write it yourself. Choose **Review & send**, verify both numbers or the group and the exact wording, then click **Send now**.

Drafting sends your instructions, tone and any enabled contact guidance to the configured ChatGPT writer. It does not attach chat history. A new message needs the updated local bridge. Existing pause, hold, identity and quota checks still apply.

## WhatsApp Catch-up in 9.4

Open **WhatsApp → Catch-up**, choose your number and review the last 24 hours. Each chat has a short recap with direct excerpts, possible commitments and any new questions since the last outgoing message. Select **Assistant sent** to see where automation spoke for you. Expand **Key messages and times** for context or **Open chat** for the conversation.

In **Briefing**, type or say “Summarize WhatsApp”, “Summarize WhatsApp with Test Group today” or “What did my assistant say on WhatsApp?” Spoken answers give counts only. The review uses captured messages on this Mac. It does not request a new sync, send messages or feed excerpts to the local learner.

## Home Pilot and startup audio in 9.3

Open **Smart Home → Pilot** to assign new devices, set voice aliases, review permissions, create scenes and check unusual activity or power demand. Try “status of the study lights” in Briefing. Physical actions require biometrics. An optional biometric grant lets one approved light respond directly to explicit voice requests for this session. Keep critical loads off this list.

In **Studio → Startup**, choose **Step by step** or **Summary only** for spoken startup. The new sound switch, last playback status and **Replay current briefing** are in the same panel. Jobdeck waits for foreground and calendar readiness, retries interrupted speech and reserves time for the summary. Privacy, focus, meeting silence, Mute and Skip still apply.

## Automatic voice replies in 9.2.1

In **Briefing**, click **Speak**, ask a question and pause. Jobdeck listens for about 0.9 seconds of quiet, then submits the final transcript once. **Finish now** is optional. Choose **Studio → Assistant → Pause before replying** for a quicker response or more thinking time. **Speak answers** and quiet mode still control playback.

## Local neural voice in 9.2

Open **⌘K → Briefing → Voice** to preview eight English voices with the optional [Kokoro pack](docs/NeuralVoice.md). It runs on the Mac and keeps your Apple voice preferences for fallback. The same selection handles spoken answers, startup narration and recaps.

## Smart Home

[Find a missing device](docs/SmartHome.md#missing-devices) · [Voice queries and physical controls](docs/SmartHome.md#home-voice-and-control)

Jobdeck can reconnect to a verified Home Assistant server through Mac Keychain. Saved equipment stays visible offline, and switching hubs preserves separate device assignments. Existing users need to enter the previously session-only token once under **Smart Home → Sources**.

Draw your rooms or import a local floor plan. View the whole house in 2D and 3D, place device pins and select a room to check temperature, openings, locks, lights and available cameras. See [Smart Home setup and privacy](docs/SmartHome.md) for supported devices and limitations.

![Fictional home with six rooms and sample readings](docs/images/habitat.png)

## Flight Deck in 9.0

Open **Studio → Flight Deck** for availability, departure planning, room and network displays, incident replay and automation safety checks. Try “network readiness” or “overnight report” in Briefing. See the [Flight Deck guide](docs/Flight.md) for R10–R19, F11–F22 and G1–G8, including opt-in settings and device requirements.

![Flight Deck display controls with fictional data](docs/images/flight-deck.png)

## Chief of Staff in 8.2

Open **Assistant → Chief of Staff** for a daily plan, monthly and annual goals, what-if simulations, evidence-backed memory, optional routine suggestions and five specialist reviews. Ask Briefing for a “morning plan” or “evening review”. See the [N1–N12 guide](docs/Chief.md) for setup, limitations and model permissions.

## Orbit Home in 8.1

Open **Nexus → Studio → Smart Home**. Explore the fictional house, create your room layout, review a snapshot from Apple Home, or connect Home Assistant. Check devices before leaving, review changes on return and track appliance cycles and maintenance. See [setup, device compatibility and privacy](docs/SmartHome.md).

![Jobdeck Orbit Home with fictional rooms and sensor readings](docs/images/smart-home.png)

## New in 8.0

Open **Nexus → Today** to plan work across the Mac and Pocket. Review **Needs you** in Messages, scrub through Orbit, or try the private outcome review in **Safety → Policies**. Use **⌘K** to jump to any page.

The [8.0 feature guide and component manifest](docs/Release8.md) covers the work inbox, optional connectors, reply safeguards, skill checks and recovery controls. Earlier screenshots show previous layouts with fictional data.

## Daily tools in 7.3

Open **Nexus → Task planner** to compare three schedules for today's work. Use **⌘K → Briefing** and ask “What if my meeting runs over by 15 minutes?” or “Find 30 free minutes.”

![Task planner comparing sample schedules and explaining priority scores](docs/images/planner.png)

**Mac history** shows when heavy work might fit. **Redact text** checks a paste before you share it. In **Nexus → WhatsApp → Triage**, select **Analyze 30 days** to organize a reply shift. No messages are sent by triage.

[See the 54 features, all ten voice examples and privacy limits](docs/Guide.md#daily-tools)

## Horizon in 7.2

Press **⇧⌘J** or open **Nexus → Horizon**. Choose a focus duration, preview an overrun and see which deadlines still fit. If you get interrupted, pause with a private bookmark and review what changed before resuming. Use **Speak recap** for a short, on-demand summary.

![Horizon showing sample openings, a meeting extension and a return briefing](docs/images/horizon.png)

[Set up Horizon and explore F1–F10](docs/Guide.md#horizon)

## Narrated startup in 7.1

Open **Nexus → Studio → Startup** and choose **Step by step**, **Summary only** or **Screen only**. Quit and relaunch Jobdeck to try it. Fresh installations start with visual checks. Spoken modes use the assistant voice selected in Briefing.

![Jobdeck startup checking two fictional WhatsApp accounts alongside sample system and day counts](docs/images/startup.png)

The animated dial follows Mac resources, Calendar, Mail, Reminders, WhatsApp, jobs and Sentinel. Unavailable or paused checks stay labeled. The dashboard opens after the final briefing. **Mute** silences this launch and **Skip** or **Escape** opens the dashboard immediately.

## Connected tools and workflows in 7.0

Use **Operations → Workflows** to demonstrate a workspace, simulate dependencies and approve a morning or post-meeting routine. Review failed steps and restore prior window positions where available. New automation permissions start off.

![Sample workflow dependencies and paired assistant controls](docs/images/workflows.png)

**Jobdeck Pocket 7.0** adds interactive widget views, Siri shortcuts, fresh Mac diagnostics, Watch responses, shared briefing follow-ups, optional Bluetooth privacy cover and selected file transfers.

<img src="docs/images/pocket70.png" width="290" alt="Pocket connected tools with sample readings">

[Set up P9–P16 and X6–X13](docs/Connected.md) · [Build and pair Pocket](docs/Pocket.md)

## Personal planning and WhatsApp review in 6.9

Open **⌘K → Intelligence → Life** to build a day around your calendar. Review proposed meeting moves, approve tasks from selected sources, track deadlines and run a quiet work session. Use **Day** for travel preparation and **Library** for answers with file references.

![Daily plan with example tasks and an alternative meeting time](docs/images/life.png)

In **Nexus → WhatsApp**, select **Radar → Analyze 30 days**. Review unusually long waits, choose reconnect intervals and catch up on a selected chat. The weekly report compares response patterns, draft changes and remaining quota. Follow-ups require approval.

![Radar and weekly communication report with fictional contacts and quota usage](docs/images/radar.png)

Read the [guide to all 19 features, optional permissions and limitations](docs/Life.md).

## Mac and privacy improvements in 6.6.1

- **⌘K → Mac insights** separates CPU and memory rankings, shows upcoming workload conflicts and helps recover layouts after disconnecting a display.
- **Privacy desk** shows overdue reviews, changes in permission visibility, connection comparisons and inspection coverage. Saving a new connection baseline is a separate action.
- **Policies** lets you search the local action history by destination. Emergency pause reports both reply accounts and the scheduler separately.

[Explore M18–M27](docs/Controls.md#mac-insights) · [Review S20–S29](docs/Controls.md#privacy-desk)

## Voice and displays in 6.6

- Open **⌘K → Studio** to set a recognition language, enable hands-free follow-ups or silence replies during calendar meetings.
- Try **Start briefing**, ask a follow-up or review a multi-step request. Ask about a single reviewed window in **Intelligence → Screen**.
- Explore **Devices**, **Timeline** and **Network** for the command galaxy, 48-hour timeline and world clocks. Studio also controls the desktop HUD and per-display dashboards.
- Open **⇧⌘D** for adaptive Orbit, priority alerts and optional hand gestures. The separate device-only screen saver adds scene selection and low-power behavior.

[Try all 19 features and review their permissions](docs/VoiceDisplays.md)

## AI improvements in 6.5.1

- Ask Briefing **What should I focus on next?** for the same prioritized next-hour advice shown in Foresight. Check the evidence and see how your preferences affect each suggestion.
- Save an approved fact once, then ask **What do you remember about my project?** using a project name. Results stay on the Mac screen. The map now pages through all connected links.
- Use **⌘K → Shadow AI** for both routing checks. A paired run can reuse the last local run. The learner also skips transferring unchanged WhatsApp outcome rows.
- See the [A18–A27 guide](docs/Controls.md) for scope, permissions and limits.

## New in 6.5

Open **⌘K → Policies** to review access. The [6.5 setup and feature guide](docs/Controls.md) covers all six new Nexus pages.

- **Deep Clean** recommends rebuildable caches and explains skipped files. Free Space Now permanently removes confirmed cache selections. Other eligible files can go to Trash for recovery.
- **Foresight** ranks next-hour advice and links approved memories. **Shadow AI** compares local routing with fixed labels and optionally the OpenAI API using fictional questions.
- **Mac insights** brings together process growth, battery and internet history, developer checks, workspace restoration and Jobdeck diagnostics.
- **Privacy desk** covers exposure history, device status, folder and publication reviews, suspicious messages and emergency pause. **Policies** includes access receipts, supported undo actions, verified updates and rollback.

## Stability update in 6.4.1

- Jobdeck checks jobs less often in the background. Manual refresh stays available. The WhatsApp workspace and Pocket share status checks, without changing message delivery or schedule timing.
- Hardware sampling and history writes run off the main thread. The overview dial pauses when the app is inactive, in Low Power Mode or with Reduce Motion enabled.
- Invalid launchd files produce a warning while healthy jobs stay visible. If an inventory request fails, the last successful list remains on screen.
- The local learner skips repeat training when the ordered numeric inputs and outcomes match for that account. It stores a fingerprint alongside the model. Reset clears it. Message text stays out of training.
- A local adapter reply over 32 MiB closes the control connection. Check the current state before repeating a command after a disconnect or timeout. Jobdeck never automatically resends that command.

## New in 6.4

[Jobdeck Pocket setup and controls](docs/Pocket.md) covers P1–P8. Select Mac status for Live Activities and Apple Watch, approve an action with biometrics or run a previously allowed task. Continue a read-only briefing between devices. Share selected daily Apple Health totals, review Home power controls or reconnect over your own private network. These options start off.

## New in 6.3

Open **⌘K** and select **Operations**, **Shield** or **WhatsApp**. The [26-feature guide](docs/Operations.md) covers setup, permissions and limits.

- **Operations** combines resource forecasts, battery and internet trends, cleanup candidates and changes since yesterday. Simulate a plain-English routine before approval. Automation starts off.
- **Shield** brings together account reviews, app and device changes, offline phishing checks, selected-folder monitoring, presentation privacy and isolated backup sample tests.
- **Conversation desk** ranks unanswered chats, suggests follow-ups and away windows, checks saved drafts, transcribes selected audio and translates text on supported Macs.

![Operations with simulated Mac health and resource data](docs/images/operations.png)

## New in 6.1

Open **⌘K → Intelligence** for the [personal intelligence guide](docs/Guide.md#personal-intelligence). Start with the daily view and enable only the sources you want.

- **Day** combines morning and evening summaries, weather, five-minute meeting preparation, travel estimates, proactive alerts and focus suggestions.
- **Library** searches selected documents and highlights possible commitments, deadlines and replies in imported messages and notes.
- **Screen** reads a single window on request. Review the text before asking the optional offline model for help.
- **Routine** shows patterns and a searchable timeline from optional active app sampling.
- **Shadow AI** tests skills with fictional challenges. Fixed examples remain diagnostics only.

![Jobdeck Intelligence displaying a fictional morning briefing and meeting preparation](docs/images/intelligence.png)

## Studio and displays

Open **Studio** on Overview or press **⌘K → Studio**. [Choose a context](docs/Guide.md#studio-and-context), adjust the theme and enable the floating command island. Automatic mode follows your day, meetings, time zone, developer apps and security priorities.

- **Displays** — A responsive 3D energy sphere, translucent panels, optional startup greeting, five visual themes, adaptive Orbit and separate boards for health, daily planning and security.
- **[Voice](docs/Guide.md#voice-commands-and-follow-ups)** — Ask a follow-up, see a live waveform, choose a personality or enable a custom wake phrase for a session. Review proposed reminders and managed job actions before approval.
- **[Connection globe](docs/Guide.md#offline-connection-globe)** — Count external connections and optionally map approximate regions using a local CSV index.

![Studio with a fictional morning schedule and display preferences](docs/images/studio.png)

## Also in this release

- **Orbit full screen** — press **⇧⌘D**, then double-click the instrument or use **Full screen**. The controls fade while you watch. Move the pointer to bring them back.
- **[Assistant voice](docs/Guide.md#assistant-voice)** — open **⌘K → Briefing → Voice** to preview installed English accents, choose a voice and adjust speed, pitch and volume. Spoken summaries use conversational wording and leave private lists on screen.

## Explore the dashboard

| Area | What you can do |
| --- | --- |
| [Jobs](docs/Guide.md#jobs) | Search launchd and cron, inspect runs, create schedules, pin entries, follow logs, pause, duplicate, archive and restore. |
| [Overview](docs/Guide.md#overview) | See what runs next, today’s appointments and reminders, messages, verified sends, remaining AI attempts and outstanding security reviews. |
| [Menu bar and Orbit](docs/Guide.md#mac-resources-and-orbit) | Track CPU, thermal state, RAM, swap, disks, network and free space. Switch to a private display or install the separate screen saver. |
| [Nexus](docs/Guide.md#nexus) | Ask by voice or keyboard, hear spoken answers, inspect the activity timeline and review trends, storage forecasts, app trust and network activity. |
| [Sentinel](docs/Guide.md#sentinel) | Inspect Mac protections, new startup items and access, track manual password and account reviews, optionally check reported breaches and compare device reports. |
| [Local AI](docs/Guide.md#local-learning) | Compare six prediction strategies against observed outcomes, inspect errors and calibration, give feedback and optionally route questions offline. |
| [WhatsApp](docs/WhatsApp.md) | Link up to two accounts, select chats, review drafts and replies, configure Sassy away windows, manage one scheduled recipient and pause automation. |
| [Jobdeck Pocket](docs/Guide.md#jobdeck-pocket-for-iphone) | Pair an iPhone over local Wi-Fi for aggregate status, opt-in device health and session-authorized emergency pause. |

![Orbit ambient display with an illuminated globe, resource traces and local insights](docs/images/orbit.png)

| [Briefing](docs/Guide.md#nexus) | [Sentinel](docs/Guide.md#sentinel) | [WhatsApp](docs/WhatsApp.md) |
| --- | --- | --- |
| ![Briefing with sample data](docs/images/briefing.png) | ![Sample security findings](docs/images/sentinel.png) | ![Two example WhatsApp accounts](docs/images/whatsapp.png) |

## Before connecting anything

- Calendar, Reminders, Apple Mail, voice, network checks, online providers and iPhone sharing each have their own setup. Connect only the sources you want.
- The optional [WhatsApp runtime](Integrations/) includes both the conversation bridge and scheduler. It uses an unofficial linked-device client. It needs your own numbers, approvals, Go toolchain and, for cloud writing, a compatible authenticated ChatGPT desktop installation. Replies and schedules have independent controls and can outlive the app.
- The local learner uses event categories and outcome features. Message text stays out of that training. A linked account can still store messages locally, and authorized cloud writing sends selected context to the writer. Read [the data boundaries](SECURITY.md) before enrolling a chat.

The source contains no preconfigured sender or personal schedule. It includes the [iPhone project](Companion/JobdeckPocket.xcodeproj/), [screen saver](macOS/Saver/), setup scripts and tests. Build outputs, model weights and account data stay outside version control.
