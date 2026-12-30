# Operations, Shield and Conversation desk

Open **⌘K** and choose **Operations**, **Shield** or **WhatsApp** in the Nexus sidebar. You can also type “open Shield” in Briefing. Keep Jobdeck running for the monitors and scheduled checks. All screenshots use fictional data.

## Try a routine

1. In **Operations → Routines**, choose **Example** or type “Every Friday evening, check my backups, identify unnecessary files, prepare a weekly system health report and notify me on my iPhone.” You can also start a request with “Every” or “Daily” in Briefing.
2. Select **Simulate**. Review the time, steps and permissions. The preview shows current job issues and describes the proposed reads. No steps run during simulation.
3. To receive alerts, allow notifications. Pair Pocket for the iPhone notice. When requested, Pocket retrieves a report-ready indicator on a paired refresh within 24 hours. Enable session alerts in the updated Pocket client for a local notification. The report stays on the Mac. There is no remote push service.
4. Choose **Assist** and confirm **Run once** for a trial. **Automate** adds **Approve schedule**. The latest report appears below the approvals. Revoke any schedule there.

**X3** uses an English parser and a fixed set of steps. Choose daily or one weekday and a clock time, morning (08:00), noon or evening (18:00). It understands backup status, cache and app inventory, health reports and notifications. It cannot create arbitrary shell commands. Check the preview for omitted or ambiguous phrases. A scheduled run may start within the hour following its local time. Missed windows are skipped.

**X5** governs new Operations routines, recovery and backup sample tests. Existing job schedules, Sentinel controls, user-directed inspections and WhatsApp automation remain independent.

| Level | Authority |
| --- | --- |
| 0 Observe | Suspend routine execution and automatic retries. View telemetry. |
| 1 Advise, initial setting | Preview recommendations without execution. |
| 2 Assist | Confirm individual runs and sample tests. |
| 3 Automate | Allow explicitly approved recurring runs, weekly tests and a separately armed retry. |
| 4 Adaptive | Also defer a routine for up to 30 minutes during a meeting, high CPU or memory pressure. |

Lowering the level pauses retained schedules. Raising it can resume them. Revoke an approval to remove it. A retry expires when the app quits, the agent definition changes or the level falls below Automate.

## Mac management

![Operations forecast with demo measurements](images/operations.png)

| Feature | Where to look and how to interpret it |
| --- | --- |
| M10 Forecast | Review disk runway, 90% memory usage projection and repeated diagnostics. The short memory trend uses at least six measurements over 20 minutes. Usage is a proxy for pressure. Estimates depend on continued trends. |
| M11 App health | Readable crash report filenames over seven days and a sample of the 20 busiest processes grouped by executable name. CPU crossing one core or resident memory crossing 2 GiB produces a review signal. |
| M12 Approved recovery | In Routines select a managed user LaunchAgent, inspect its command and arm one retry. After two minutes of observed failure, Jobdeck checks the current configuration digest and failure state before requesting a single launch. Never arm a sender, destructive operation or other job with unsafe repeat effects. Changes inside an external script are outside the plist check. |
| M13 Cleanup | Choose Downloads or another folder. Review old files and possible duplicate savings. The separate inventory estimates developer caches and looks for apps with recorded last use over 90 days ago. Nothing is removed. |
| M14 Battery | Review capacity, charging state, cycles and external-power samples. The 80% capacity estimate needs more than 30 days and a measurable decline. Verify any service decision in System Settings. |
| M15 Internet quality | Review Wi-Fi signal and noise where available. HTTPS and four-packet ICMP tests to Apple are optional. A filtered probe may appear as packet loss. |
| M16 Routines | Use the preview and approval flow above. |
| M17 Changes | Since yesterday, inspect local events and the closest earlier non-warning event within 30 minutes. Timing alone cannot identify cause. |

## Shield

![Shield exposure dashboard with demo data](images/shield.png)

- **S11 Exposure** combines provider session status, recent identity results, review dates, flags and priorities. Use **Authorized checks** for account reviews and optional provider setup. No breach check occurs solely from opening Shield.
- **S12–S13 Devices & apps** reports default sensor activity when available, changes in Jobdeck permissions and visible permission records for one app you select. Review network observations and sampled resource changes. Restricted records may be missing. Use macOS Control Center to check active sensor access.
- **S14 Link review** checks pasted text locally for common warning signs. It never opens URLs. Avoid pasting passwords or live codes. A clean result cannot prove authenticity.
- **S15 Files & recovery** reviews filenames and shared read bits. The scan cannot determine file contents or effective access through every ACL.
- **S16 Devices & apps** checks mounted volumes about every five seconds and USB devices with the machine sample about every three minutes. The first USB sample is a baseline. Identifiers can change with ports or device firmware. Trust suppresses notices only. Enable alerts to receive notifications.
- **S17 Files & recovery** can monitor one folder for bursts of 30 or more metadata changes between samples about 20 seconds apart. File sync and builds can trigger alerts. This is a warning, with no blocking or rollback. Pausing Sentinel suspends periodic sampling. Resume to collect a new baseline.
- **S18 Exposure** offers automatic concealment on external and mirrored displays, including a sole external monitor. Press **⇧⌘P** before sharing a single window or recording on the built-in display. **Reveal Jobdeck** reveals all covered Jobdeck views until that display condition ends. System dialogs, separate apps, the screen saver and previously captured frames are outside the cover.
- **S19 Files & recovery** lets you select a regular backup file up to 128 MiB. Confirm a test in Assist or higher. Jobdeck copies it to temporary storage, reads both files back, compares bytes and cleans up. Automate or higher allows a repeat seven days after the last test. This checks one readable sample, without proving that an entire backup can restore the Mac.

Directory scans skip symlinks, application bundles, Git metadata and Trash. Up to 12,000 entries are sampled. Duplicate checks compare ordinary non-hidden files up to 32 MiB each with a 256 MiB read budget, skipping sensitive name matches. Results are capped. Opening cloud-backed files can trigger downloads.

## WhatsApp conversation desk

Use [WhatsApp setup](WhatsApp.md) first. Choose an account in **⌘K → WhatsApp**. Review suggestions before acting.

| Feature | Use |
| --- | --- |
| W10 Attention | Select **Analyze 30 days**. Ranking considers waiting time, open turns, question cues and possible commitments. Open a conversation to check context. |
| W11 Follow-up | Choose **Remind**, inspect the contact label and due time and confirm **Add reminder**. The default Reminders list may sync through your account. |
| W12 Analytics | Review two-way contacts, answered turns and median minutes from first pending incoming message to next outgoing reply. Automated replies count. The existing period controls apply to the separate totals below. |
| W13 Availability | Review Calendar availability, meeting windows and focus suggestions. Open Away settings to make any change yourself. |
| W14 Reply review | Compare a draft to selected text in Reply lab. Sending a saved web draft through the Mac controls requires review of the matching draft revision. Keyword overlap, emphasis, links and risk cues are heuristics. Independent background senders retain their own policies. |
| W15 Voice note | Save an audio note locally. Select the language and choose the file. Grant Speech Recognition access. The on-device recognizer produces text and an extract of opening and action sentences. Use a supported language and audio format such as M4A or WAV. No server fallback. |
| W16 Reply lab | Analyze, choose a conversation and load incoming text from the latest captured page. Select one message or paste a draft, choose a target language and select Incoming or Draft. Apple Translation needs macOS 15 or later and supported language packs. Review and copy the output yourself. |

Captured history may be incomplete. English question and commitment cues can miss intent. Message bodies, drafts, notes and translations are excluded from model training. The optional bridge has its own [storage and privacy settings](../SECURITY.md).
