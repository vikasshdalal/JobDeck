# Jobdeck 7.0 · Connected tools and workflows

Developed by Vikassh Dalal

## Start with a workspace

1. In **Nexus → Policies**, review permissions for workspace apps, Operations routines and approved workspace workflows. These are separate switches. Workflow permission starts off.
2. In **Mac insights**, list open apps and save the ones you want. A saved window position requires Accessibility permission to restore. Launch-only entries can work without it.
3. In **Operations → Routines**, choose **Assist** for individually confirmed runs. **Automate** and **Adaptive** also permit scheduled and meeting-triggered workflows. Check existing approved routines before raising the level.
4. In **Operations → Workflows**, choose a suggested goal or start a demonstration. Review the trigger, apps, prerequisite job and connection. Simulate and approve the exact workflow. Choose an on-demand trigger for a first test.
5. Check **Policies → Action history** for decisions. Each workflow has a short identifier. Suspend or revoke it in Workflows. Revoking a workflow does not quit apps.

| Feature | Behavior and limits |
| --- | --- |
| X6 · Teach by demonstration | Start a three-minute recording and switch to previously saved apps. Return to Jobdeck and finish to create a suggestion in first-use order. Each app appears once. No keystrokes, screenshots, clicks, document content or shell commands are recorded. Leaving the page discards the demonstration. |
| X7 · Simulation | The dependency view lists the trigger, required job, service and ordered app actions. Preflight checks permission, authority, saved app identity and position, availability, and relevant data freshness. Simulation does not launch anything. |
| X8 · Meeting end | Requires Calendar in Briefing and an observed busy meeting ending. Back-to-back busy meetings defer the event until the block ends. Missing calendar data, a removed meeting or a monitoring gap over a minute prevents that event. |
| X9 · Workspace goals | Choose a development morning or post-meeting workspace and adjust its apps. Morning runs use the selected local hour and a one-hour window. The Mac app must be running. A missed window is skipped. |
| X10 · Recovery | A failed preflight or partial layout records the reason. Correct the condition and review a single retry. An incomplete backup or inventory report also offers a reviewed retry in Routines. Existing single-use job recovery remains separate. |
| X11 · Dependency map | Each workflow can require one enabled job without a current exit issue and one connection, either a recent Pocket refresh or a verified first WhatsApp bridge. Prerequisites are checked only. Jobdeck never starts those services from a workflow. |
| X12 · Standing policies | Workflow and file transfer permissions are independent and off initially. Existing policy gates apply at approval and execution. Emergency controls suspend the new permissions. A changed workspace requires review again. |
| X13 · History and undo | Review up to 400 local receipts. Undo uses the latest saved window positions where available. Opened applications remain running. External activity, delivered files and sent messages cannot be recalled. |

Each workflow supports up to 12 saved apps. Up to 20 workflows may be approved. Adaptive mode holds a workspace attempt during a meeting or resource pressure for manual review. Opening an app can restore its previous session or trigger its own background work.

## Pocket 7.0

Use **⌘K → iPhone** to pair or reconnect. Keep Pocket in the foreground and the Mac awake on the paired network. Permissions for a sharing session are reset when sharing stops. The new controls require both ends to run 7.0.

| Feature | How to use it |
| --- | --- |
| P9 · Interactive widget | Enable **Widget and Siri summaries** on iPhone. Add the medium Jobdeck widget and tap its switch to alternate between priorities, issues and pending approvals, or CPU and memory. Tap the widget body to open Pocket. These are snapshots. iOS controls refresh timing. |
| P10 · Siri and Shortcuts | Try “Get my Jobdeck Pocket status” or “Refresh Jobdeck Pocket”. The first uses a recent opt-in summary with device authentication. Refresh opens Pocket. No execution, message or approval command is exposed to Siri. |
| P11 · Diagnostics | On the Mac allow fresh resource checks, then choose **Run fresh Mac diagnostics** on the phone. The paired connection returns a new CPU, memory, free space and thermal sample. Requests have a 15-second cooldown. |
| P12 · Watch command center | Enable Watch sharing in Pocket. Select up to four readings including pending approvals. Turn on Watch alerts to see a local notification when a fresh warning first arrives. Acknowledge locally or request review on an active, reachable phone. Refresh shows the available snapshot and requests a new one from active Pocket. Approvals stay on the iPhone. |
| P13 · Assistant continuity | On the Mac allow aggregate assistant topics. Start with memory, disk, jobs, Sentinel or quota. Continue in Pocket or on the Mac. With daily counts also enabled, ask about appointments, reminders, unread mail or tomorrow. Only four canonical exchanges are held for five minutes. Clear from either device. |
| P14 · Nearby privacy | On iPhone turn on **Nearby privacy signal**. On Mac expand **Nearby privacy and file handoff** and arm the cover. Allow Bluetooth on both. A missing or weak signal for 45 seconds triggers a one-time cover. Reveal manually and rearm when needed. Range is approximate. Backgrounding Pocket or losing permission can also trigger the cover. This is a convenience feature and cannot establish identity or lock macOS. |
| P15 · File handoff | In Mac Policies allow selected transfers. Offer one file on Mac or enable receipt of one file. Refresh Pocket, check the filename and size, and confirm the transfer. Save a copy through the recipient's file picker or discard. No file automatically opens. The Mac offer or receive window lasts five minutes. Phone downloads are discarded when Pocket backgrounds. |
| P16 · Morning briefing | On the Mac enable daily counts. Pocket shows upcoming appointments, reminders, unread mail and due local deadlines. Enable phone session alerts and the morning notice for a generic notification on the first connected refresh between 5 am and noon. This is a foreground refresh, with no push server. |

### Data and limits

- The widget reads an aggregate Keychain item shared with the extension. It contains a timestamp, percentages and counts, with a ten-minute freshness limit. The phone retains the separate pairing key. Turn off summaries to remove the cached item. Existing widget snapshots can remain visible until iOS reloads them.
- File handoff uses the existing paired TLS connection. Choose one regular file up to 512 KiB with a simple name and extension PDF, PNG, JPG, JPEG, TXT, MD, CSV, JSON or RTF. Check the contents and destination before sharing. A filename check cannot certify a file's contents. Saved copies may sync if you choose a cloud folder.
- The nearby signal uses a temporary Bluetooth service identifier. Jobdeck never uses that signal to reveal content or authorize actions.
- The routine recorder and demonstration controls are separate. Saved workflow definitions, receipts and undo positions use the existing local controls store. The new features do not train on message or file content.
