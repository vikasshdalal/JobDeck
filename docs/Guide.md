# Using Jobdeck

[Flight Deck · awareness, displays, automation safety and recovery](Flight.md)

[Chief of Staff · N1–N12, daily planning, approved memory and model routing](Chief.md)

[Orbit Home · H1–H12, supported sources, pairing and controls](SmartHome.md)

[Jobdeck 8.0 workflows, compatibility and safeguards](Release8.md)

[Connected tools and approved workflows](Connected.md) · Pocket 7.0 and Mac workflow setup

[Life planning, conversation radar and weekly review](Life.md) · Setup, data boundaries and all 19 additions in 6.9.

[Operations, Shield and WhatsApp conversation tools](Operations.md) · Includes routine approval, local privacy settings and optional language support.

[Start here](../README.md) · [Configuration](Setup.md) · [WhatsApp](WhatsApp.md) · [Privacy](../SECURITY.md)

## Daily tools

### Task planner

Add tasks and set working hours in **Intelligence → Life → Plan**. Connect Calendar in **Briefing**. Open **Nexus → Task planner** to compare today's schedules. Without Calendar, Jobdeck can rank tasks but leaves their times unassigned. The planner never edits your calendar or task dates.

| Feature | How to use it |
| --- | --- |
| A28 · Priority | Scores combine urgency, short-task points and a learned adjustment. Equal scores favor earlier deadlines. |
| A29 · Reasons | Each task shows the three score components, its proposed blocks or a reason why it was held. |
| A30 · Budget | Select 15–720 minutes of work. Watch planned and unused minutes as you change the limits. |
| A31 · Energy | Choose a maximum effort. Defaults are low through 20 minutes, moderate through 60, then high. Override effort on individual tasks. |
| A32 · Splitting | Split into chunks up to 45 minutes across calendar gaps. A final piece can be shorter than ten minutes. A task is placed only if every piece fits. |
| A33 · Buffer | Reserve up to 30 minutes after blocks within each free interval. Breaks consume calendar space outside the work budget. |
| A34 · Risk | Review overdue tasks, blocks finishing late and items due today that could not be scheduled. Future work is outside today's risk estimate. |
| A35 · Alternatives | Compare Priority, Earliest due and Quick wins. Select a strategy to apply its order. |
| A36 · Pins | Prioritize a task within the current budget, effort and calendar limits. |
| A37 · Defer | Exclude a task until local midnight or restore it early. The original deadline stays visible. |
| A38 · Feedback | Enable learning from feedback in Policies. Thumbs adjust the score for the task type by three points per vote, bounded at ±15. Disable learning to ignore the adjustments or reset them in the planner. |
| A39 · Brief | Review the planned count, workload, risks and earliest block. Ask for the task plan in Briefing to hear the totals. |

### Spoken planning commands

Open **⌘K → Briefing → Planning and focus commands** for examples. Type a request or use **Speak** with English recognition. Spoken replies use the existing voice and quiet settings. Focus changes wait for **Approve**. They check the current state again and leave macOS Focus unchanged.

| ID | Example | Result |
| --- | --- | --- |
| V28 | My task plan | Hear the current planner totals without task titles. |
| V29 | Find 30 free minutes | Find the first matching opening in working hours. |
| V30 | What if my meeting runs over by 15 minutes? | Preview lost time and overlaps for the first ongoing or upcoming busy event. |
| V31 | Start focus for 25 minutes | Review a 10–180 minute quiet block if it fits now. |
| V32 | Please pause my focus | Pause the active timer with a new count-only bookmark. Clear any previous bookmark first. |
| V33 | Resume focus | Review resuming the remaining time and clearing the bookmark. If it does not fit, review Horizon. |
| V34 | Return briefing | Compare available counts with the bookmark. The private note stays off voice. |
| V35 | Deadlines at risk | Hear the shared plan’s deadline estimate with your chosen split and deferral settings. |
| V36 | Mac workload | Check present resource readings before a heavy task. |
| V37 | WhatsApp pace | Hear current account totals and estimates when available. |

### Mac history

Open **Nexus → Mac history**. Compare rolling 24-hour, 7-day and 14-day periods. History depends on the Mac being awake and collecting samples. A gap is unknown usage. The busiest and quietest bars describe observed periods only.

![Example CPU use by hour and calendar opening](images/history.png)

| ID | Reading |
| --- | --- |
| M28 | Peak CPU and the sample time. |
| M29 | Longest span of readings at or above 80% CPU with at most seven minutes between samples. |
| M30 | Difference in memory use between the first and last groups of up to six readings, in percentage points. |
| M31 | Change in free storage from first to last available reading. |
| M32, M33 | Busiest and quietest local hour by average CPU. Hours need at least three samples. |
| M34 | Average CPU compared with the preceding period of equal length. |
| M35 | Share of five-minute intervals with CPU samples and the two period counts. |
| M36 | Newest high CPU, high memory or low disk readings. Show more to see older samples. |
| M37 | Current idle CPU, unused memory percentage, disk space and load advice. |
| M38 | Choose **Export CSV** and a private destination. Only UTC time, CPU, memory and free bytes are exported. Files may reveal activity patterns. |
| M39 | Match a 30-minute calendar gap today to a historically quiet hour averaging below 50% CPU, with readings from at least two days. |

### Redact text

Open **Nexus → Redact text** and choose **Try example** or **Paste and check**. Paste accepts plain text through 32 KiB. There is no background clipboard reader. This local check cannot guarantee anonymity. Review names, international formats and any remaining sensitive content manually.

![Fictional redaction preview](images/redact.png)

S30 checks emails, S31 phone numbers, S32 common English street addresses, S33 labeled account identifiers and IBAN-like strings, S34 card-like digit sequences, S35 common token patterns and credential labels, S36 private key blocks and S37 common local paths. Detection is heuristic. Number-like strings may be masked even if they are invalid. Overlaps merge and some patterns mask the rest of a line.

S38 shows the normalized, masked preview. For S39, review the entire preview and check the confirmation box to copy it. If anything remains sensitive, edit your original and check again. **Clear**, leaving the view or activating the privacy cover clears the in-app review. Clipboard history and system clipboard sharing may retain copies. Jobdeck never sends the paste or uses it for training.

### WhatsApp triage

In **Nexus → WhatsApp**, choose the account and **Triage → Analyze 30 days**. The list uses already captured turns, including automated replies. Analyze again after receiving or sending messages. The global reporting period for charts does not change this 30-day snapshot.

![Sample WhatsApp triage and aggregate handoff](images/triage.png)

| ID | How to use it |
| --- | --- |
| W26, W27 | Set a 15–1440 minute wait target per account. Filter overdue chats measured from the first unanswered incoming message. |
| W28, W29 | Filter likely questions. Compare the total message backlog and chat count, including snoozed chats. |
| W30 | Compare the current wait with the contact’s median from at least three observed replies. Review sample size and elapsed wait. The historical countdown has been retired. |
| W31 | Choose batches of 1–20 and page through the filtered list. **Review** opens the selected chat. |
| W32 | Snooze for 15, 60 or 240 minutes. **Snoozed** shows hidden chats and lets you wake one early. Snoozing also hides new activity from that contact during the interval. |
| W33 | Prioritize contacts within the account. Reset priority and snoozes separately for each account. |
| W34 | Set a shift length and expected minutes per chat to estimate capacity and remaining work. |
| W35 | Review an aggregate, selectable handoff without names or messages. Handoff totals cover the full snapshot across filters. |

Triage never sends messages or changes the bridge, scheduler or reply permissions. Planning preferences, type weights, targets and opaque contact references for priority and snoozing use the existing local controls file. Message text stays out of training.

## Horizon

Open **Nexus → Horizon** or press **⇧⌘J**. Choose your working hours in **Intelligence → Life → Plan**. Enable Calendar in **Briefing** for availability, and optionally connect Mail and Reminders for counts. Existing access choices stay in effect.

| Feature | How to use it |
| --- | --- |
| F1 · Day dial | The arc runs clockwise from the start to the end of your working hours. White marks the current time, cyan shows openings, violet marks busy events, amber dots show deadlines and the green arc marks the first matching block. All-day items are counted separately. |
| F2 · Free-time finder | Change the duration from 10 to 180 minutes in five-minute steps. Expand the list for more than four openings. Busy timed appointments block time. Check all-day plans and unscheduled tasks separately. |
| F3 · Meeting overrun | Choose an ongoing or upcoming busy event. Add 5–120 minutes to preview the new end, working minutes lost, overlaps and remaining matching gaps today. The calendar stays unchanged. |
| F4 · Focus countdown | Start a quiet session to see remaining time on the dial. This shares the Life timer and silences routine Jobdeck notices and speech. Meeting and travel alerts retain their existing settings. Check conflicts before using **Start anyway**. |
| F5 · Interruption bookmark | Enter an optional note of up to 180 characters. **Pause & bookmark** holds the remaining time. Outside focus, use **Bookmark now** to record the current counts. One bookmark is kept in memory until cleared, resumed or Jobdeck quits. |
| F6 · Return briefing | Compare counts since the bookmark. A dash means a reading was unavailable. Upcoming meetings fall as time passes. Combined attempts require two fresh, active accounts and can reset at local midnight. Resume the paused time or clear the bookmark. |
| F7 · Deadline radar | Manage tasks in Life. Check the shared schedule against deadlines with the current split, buffer, energy and time-budget settings. |
| F8 · WhatsApp quota | Compare today's pace or comparable-day estimate with an hourly allowance after reserving attempts per account. The reserve changes this view only. Refresh for readings older than five minutes. Estimates use each account’s time zone and include no message content. |
| F9 · Mac workload | Check CPU spikes and recent average, memory use, free storage and thermal conditions before heavy work. These rules give suggestions only. No process is stopped or file removed. |
| F10 · Spoken recap | Select **Speak recap** to hear available totals and a workload suggestion using the Briefing voice. Review the text below. Speech stops within about a minute, when leaving Horizon or when the app loses focus. Quiet mode, privacy cover and active voice input suppress it. Titles, message text and bookmark notes are excluded. |

## Jobs

- Use the lightning bolt menu bar item to reopen the dashboard or jump
  to running and pinned jobs. The gear menu offers **Open at Login** and
  shortcuts to logs and LaunchAgents. Login is optional.
- **⌘N** opens the editor, **⌘F** focuses search, and **⌘R** refreshes.
  Select a status next to the dial to filter the table. Right-click a
  job to pin it. **My jobs** groups entries created through Jobdeck.
- **Up next** shows the next local occurrence of up to three enabled
  daily or weekly Jobdeck agents. macOS controls actual start times.
  Interval, cron and custom triggers remain visible in the inventory.
- Open a job to inspect the command, process, last exit when available,
  and logs. Follow refreshes the tail. Filtering and copying are local.
  Duplicating creates a new schedule from the visible command, directory
  and timing. It does not copy hidden environment variables or session hooks.
- Run now on a disabled launchd job enables its schedule. Login jobs
  can run immediately when created or reloaded. Review commands before
  saving. Select **WhatsApp** in Jobdeck to work with either linked account.

### Schedules, logs and recovery

- Lists user LaunchAgents, shared LaunchAgents, system LaunchDaemons, and the
  current user's crontab. System jobs are visible but read-only.
- Creates launchd jobs with interval, daily, weekly, or login schedules. New
  jobs are saved in `~/Library/LaunchAgents` and registered with launchctl.
- Creates cron jobs with five-field expressions in the current user's crontab.
- Runs jobs immediately, pauses and enables schedules, and edits or removes
  dashboard-created jobs. A paused cron entry stops future runs, not a command
  already in progress.
- **Stop run** sends a termination request to the running job while keeping
  its schedule. Cron runners stop their command and child processes, allowing
  up to 45 seconds for cleanup. A launchd KeepAlive agent may restart. Use
  Pause to disable it. Existing cron jobs started outside Jobdeck are not
  tracked. Their schedules can still be paused or archived.
- **Archive** stops the tracked run and removes its native schedule. The
  Archived jobs view keeps its original configuration and logs. **Restore job**
  brings back its previous schedule and paused/enabled state. Conflicting
  LaunchAgent files or cron entries are never overwritten.
- Reads the last 60 KB of a job's configured stdout or stderr log. Existing
  jobs without log paths show that no log file is configured. Dashboard-created
  logs are in `~/Library/Logs/MacJobDashboard`.

Before changing an existing crontab, Jobdeck saves a private copy in
`~/.local/share/mac-job-dashboard/crontab-backups`. Removed launchd plists are
saved in the dashboard trash directory beside those backups.

New launchd jobs run their command through /bin/zsh -lc with the selected
working directory. Dashboard-created cron jobs use a small Python runner so
their output is logged. Existing cron lines are preserved when a dashboard
cron job changes.

## Overview

Select **Sentinel** for the assessment, or its review count to open the
privacy checklist. Flagged items are included in reviews due. The local
check total includes informational observations.

Select **WhatsApp** for account status, either number for its chats, or
the calendar for the queue. Chats counts enrolled conversations. The
message total covers captured history. Today's messages count incoming
and outgoing records with known message times. Verified counts recorded send confirmations, including approved drafts,
reactions and check-ins. AI attempts left shows each account’s remaining daily
generation attempts and configured limit. Attempts can fail or be withheld
and still consume quota. Each number resets at midnight in the integration’s time zone (America/Toronto by default). Per-chat limits, pauses and safety holds still apply. Scheduled
messages use a separate queue.

WhatsApp summaries refresh while Jobdeck is running, approximately every
30 seconds in the foreground. ⌘R on Overview refreshes the jobs, WhatsApp
and active Sentinel monitoring. Unavailable counts display a dash.

## Personal intelligence

Open **⌘K → Intelligence**. Connect Calendar, Reminders and Apple Mail individually in Briefing. All are optional. The daily cards refresh in the running Mac app. A missing feed is unavailable, and an observation count only covers what Jobdeck actually saw.

![Intelligence with a fictional day and focus suggestion](images/intelligence.png)

### Day, preparation and travel

- **Morning and evening (D1, D6)** — Select either briefing or choose Read aloud. Morning includes weather when enabled, appointments, unread counts, due tasks and warnings observed since 22:00 the previous evening through the morning start. Evening includes ended appointments, completed reminders, remaining work and tomorrow’s counts. Future job coverage is limited to the next known daily or weekly managed run.
- **Meeting preparation (D2)** — The next meeting card shows timing and concurrent starts. Turn on title matching for local context from Library. Related excerpts appear on this Mac. With alerts enabled, the app checks every 20 seconds for an appointment starting within five minutes. Calendar refresh, sleep and notification settings affect timing.
- **Commute (D3)** — Select an arrival time or Next meeting. Enter distance and average speed, then choose a buffer. The offline estimate rounds travel time up to the next minute. Alternatively enter two places and explicitly request a one-time driving estimate from Apple Maps. It uses the first match. The departure is based on the chosen time and does not follow later calendar changes. Clear the trip after use.
- **Focus (D7)** — Recommendations use gaps of at least 25 minutes between busy appointments. Workload can increase the target to 45 minutes. Several recent Jobdeck alerts or warnings shorten it and add a ten-minute settling period. Jobdeck does not read notifications from other apps or change macOS Focus.
- **Alerts (A10, X4)** — Turn on notifications for meeting preparation, departure, briefings, low storage, unusual resource peaks, schedule overlaps and recurring failures. Jobdeck limits repeated risk reminders to once per four hours per running session. Morning starts at 08:00 or the observed median first-active hour, limited to 05:00–11:00. Evening starts at 18:00. Automatic spoken morning summaries require a separate switch, an active Jobdeck window and no ongoing appointment. Shared spaces can hear them.
- **Weather** — Enter decimal latitude and longitude separated by a comma, then enable weather. Jobdeck remembers a rounded pair and retrieves current conditions about hourly from [Open-Meteo](https://open-meteo.com/). Disconnect to remove it. Network calls are optional. Check provider terms before deploying an integration commercially.

Try “Morning briefing”, “Meeting prep”, “When should I leave?”, “Focus plan”, “Personal alerts” or “Evening debrief” in Briefing.

### Session library and commitments

**Library (A15)** accepts pasted notes or selected files and folders. Ask “Which invoice mentions the renewal deadline?” The search ranks matching terms, related words and filenames and shows source excerpts. Reveal opens the file location. This is local text retrieval. It does not generate an answer from the web.

Only choose folders whose contents you want to review. Use UTF-8 TXT or Markdown, RTF or text PDFs. A file import examines up to 1,500 entries, keeps up to 150 items and reads up to 40,000 characters per file or 2 million characters per batch. PDFs use up to 40 pages. Hidden directory entries, symlinks, unreadable files and files over 6 MB are skipped.

**Mail and commitments (D4, D5)** use only material you bring into the session. In Apple Mail, highlight messages, switch to Jobdeck, click Import selected Mail and confirm. A separate Automation permission may appear. Up to 20 selected subjects and excerpts of up to 4,000 characters each are returned to Jobdeck. This import does not run during routine inbox counts. You can paste a note instead. English language cues flag possible requests, deadlines and promises. A flagged message may already be resolved. Review or dismiss it. Edit the reminder and its due time, then approve to save it to your default list.

Clear library removes imported sources and suggestions. They also expire eight hours after the last import or when you quit. Approved reminders are independent and can sync through the account that owns the list.

### Screen help and activity history

**Screen (A16)** reads just one window. Click Capture and switch to the target app within five seconds. Return to Jobdeck to see text recognized by Vision. macOS may require Screen & System Audio Recording permission. Avoid private windows. You can paste an error instead. Review or redact the text before choosing Explain with local Qwen. The optional worker receives at most 2,400 characters. It has no action tools. Clear or leave the pane to discard its visible results. Treat model advice as unverified.

**Routine (D8, X1)** starts off. Enable it to sample the active app approximately once a minute during recent keyboard or pointer activity. The local timeline records app names, time ranges and whether they overlap a timed appointment. It does not record typed text, URLs, window titles or screen contents. Search today, yesterday, the previous calendar week or month, or all retained samples. Review the most-used app, frequent app switches, recurring time blocks and meeting patterns. These are observed habits, not proof of preference or attendance. Pause to stop new collection. Erase history stops collection and removes the journal. Samples older than 62 days are pruned while running and at startup.

### Model comparison

**Shadow AI** uses [fictional skill challenges](Release8.md) with an optional API comparison. The fixed examples in diagnostics are regression fixtures. They do not qualify a skill or change the writer.

## Studio and context

See the [6.6 voice and display guide](VoiceDisplays.md) for conversation controls, camera navigation and the interactive displays.

Open **Studio** from Overview or **⌘K → Studio**. The command strip follows the selected context in Briefing, the island and adaptive Ambient. Choose a mode to pin it. Return to **Automatic** to follow local signals.

| Mode | What triggers it in Automatic | What the strip shows |
| --- | --- | --- |
| Security | Current, active Sentinel scan with priorities | Priorities, reviews, scan status and job issues |
| Meeting | An appointment in progress or starting within ten minutes | Current and pending meetings, next start and network speed |
| Travel | The Mac time zone differs from the home zone stored at first launch | Power, traffic and next appointment |
| Developer | A running, unhidden Xcode, VS Code, Terminal or iTerm2 | CPU, memory, thermal reading and free disk |
| Morning | 05:00 to 08:59 | Next appointment, starts left, due reminders and unread count |
| Work | 09:00 to 16:59 | Next start, running jobs, issues and reminders |
| Evening | 17:00 to 21:59 | Reminders, unread count, job issues and free space |
| Night | 22:00 to 04:59 | Thermal state, disk capacity and job status |

The first matching row wins. A mode changes what appears on screen. It never changes a schedule, a reply setting or a security control. Use **Use current zone** to reset the home zone. Travel needs no location permission. Missing data is marked with a dash.

- **Visuals** — Choose Orbital, Cyberpunk, Deep Space, Minimalist or Tactical. The palette changes panel highlights, the projected energy sphere and the Orbit instrument. The sphere responds to listening, processing, replies, resource pressure and Sentinel priorities. Reduce Motion and Reduce Transparency in macOS adjust the effects.
- **Command island** — Enable the floating panel in Studio. Click the CPU and memory strip at the top of the primary display for two context readings and shortcuts. The × button turns it off. The island can appear over other apps and full-screen spaces.
- **Dedicated displays** — Assign Adaptive, Travel and network, System health, Daily intelligence or Security to a connected monitor. Choose Off or Close display to dismiss a board. Assignments end on quit or disconnection. Displays show aggregate information. Hide the island and close boards before sharing sensitive screens.
- **Startup** — In Studio choose whether to show the animated startup checks. **Step by step** speaks each stage followed by a summary, **Summary only** reads just the briefing and **Screen only** leaves narration off. The optional greeting has its own switch. Changes take effect on the next app launch. Reopening an existing window skips startup.
- **What you hear** — The briefing uses the configured Mac assistant voice. It can announce memory usage, aggregate calendar, unread mail and reminder counts, the next appointment time, verified WhatsApp links and current quota, job issues and Sentinel priorities. It excludes meeting titles, email subjects, message text, account identifiers, job names and raw errors. People nearby may hear the counts. Enable only the feeds you want in Briefing. Apple Mail must already be open.
- **Playback** — Studio shows the last startup audio result and can replay a current summary. Optional start and finish sounds use the normal media output. A brief interruption can resume once Jobdeck regains focus.\n- **Privacy and timing** — Startup reuses the normal app refreshes. Checks may finish in parallel. After the initial wait a slow service can remain marked as updating while the dashboard opens. A stalled voice has a timeout. Startup speech respects privacy cover, focus sessions, microphone activity, app focus and the meeting quiet setting. If a connected calendar cannot confirm meeting status, meeting quiet mode defaults to silence. In Studio → Startup choose **If Calendar is unavailable** to allow a greeting or continue narration instead. Only opt in if people nearby may hear the briefing. Calendar access is separate. Click **Retry Calendar** in Briefing to request it again. **Mute** applies once. Press **Escape** or click **Skip** to end the sequence. System Reduce Motion stops rotation.

### Offline connection globe

Open **⌘K → Network → Capture snapshot**. The snapshot counts visible external socket entries. Drag the globe to rotate it or choose a region. The separate globe in Orbit is illustrative.

To display approximate regions, supply a licensed offline IPv4 or IPv6 City Blocks CSV with the columns `network`, `latitude` and `longitude`. In the extracted source folder run the following, substituting your paths. You can pass one file or both in the same import.

```sh
bash scripts/python.sh macOS/import_atlas.py "/path/to/Blocks-IPv4.csv" "/path/to/Blocks-IPv6.csv"
```

The importer replaces the previous local index at `~/.local/share/mac-job-dashboard/regions.sqlite` after validating the input. Keep the data files outside the repository. Reopen Network and capture again. Remove the index to disable mapping. The app uses the longest matching prefix and rounds coordinates to five degrees. Unknown endpoints stay unmapped. Locations can represent a network gateway, proxy or hosting provider. No IP address is sent to a lookup service or saved in the index by capturing a snapshot.

### Voice commands and follow-ups

Choose **Professional**, **Friendly**, **Witty** or **Executive** in Studio for local response phrasing. Voice selection and speed are in Briefing. Pitch is adjustable for Apple voices. The waveform shows microphone level during capture and audio level or word timing during playback. Click it to submit or stop.

**Hands-free** is off at launch. Configure a two-to-five-word wake phrase in Studio, then enable Hands-free in Briefing. Say “Hello Orbit, how much memory do I have?” or say the phrase alone and follow with a question within twelve seconds. The app runs short on-device recognition sessions while armed. Pauses between sessions can miss speech. Disarm, switch away from Briefing or leave the app to stop. A wake phrase is not identity verification.

The last supported topic stays in memory for five minutes after a submitted question. Try “How much is left?” after asking about memory or “And account two?” after WhatsApp quota. Say “Forget context” or leave Briefing to clear it. This context stores only the topic. Repeat requests can retrieve fresh readings, never repeat a write.

| Request | Expected behavior |
| --- | --- |
| Open Mac health | Navigate immediately on submission. Calendar, Mail and Reminders also have direct navigation. |
| Open Safari | Review the app before launch. Other supported names include Notes, Calculator, Finder, Music, Xcode, Messages, Maps, Terminal and System Settings. |
| Remind me to stretch in 15 minutes | Review the title and due time. Approve to save in the default Reminders list. You can also say “tomorrow at 9 AM”. |
| Schedule job Report daily at 9 AM | Approve to open the job editor with a name and time. Enter the command yourself and confirm the schedule before saving. |
| Run job Report | Review a unique, controllable managed job. Pause job and Resume job also require explicit approval. Run may enable a schedule. |

Typing a partial request never authorizes a change. Review the action on screen, especially the name, time and command. Cancel to discard. Jobdeck never treats speech as shell code. These controls do not send WhatsApp messages.

## Mac resources and Orbit

![Orbit display in the sample environment](images/orbit.png)

Jobdeck adds a live resource readout next to its lightning bolt menu.
Click the numbers or press **⇧⌘U** in Jobdeck for 60-sample graphs, disk I/O, swap, capacity and
network rates. The menu bar can show the combined readout, CPU alone,
network rates or available space. The bolt menu can hide or show it.
Sampling normally runs every three seconds. Disk rates aggregate visible
block storage drivers. Network totals cover en interfaces. Chip peak
uses the maximum plausible temperature from readable AppleSMC Tp0 sensors.
Their availability and meaning can vary by chip and OS. Jobdeck falls
back to macOS thermal state if readings are unavailable.

**⇧⌘D** opens Orbit. Move the window onto your preferred display and choose
**Full screen** or double-click the instrument. Native full screen applies to
Orbit alone. After three seconds the controls fade away. Move the pointer
to restore them and choose **Exit full screen**, or double-click again.
The controls remain visible with VoiceOver.

The illustrated globe, stars and orbital markers
are decorative. The cyan, violet and mint arcs track CPU, estimated memory
and disk use. The clock shows local time with seconds, UTC in the header
and progress through the local day. Graphs show up to 60 recent samples.
Processor, memory and free space use fixed percentage scales. Network and
temperature graphs scale to their recent peaks. A dash means no reading.

In the Orbit sliders menu, turn off **Adaptive** for the original layouts. **Operations** shows running jobs, live WhatsApp accounts and their
combined remaining attempts, Sentinel checks and local training examples.
**Today** switches the lower strip to appointments, the next start,
unread Apple Mail and due reminders. If connected, timed events can
highlight an approaching appointment, an overlap or a 25-minute opening.
Only counts and timing reach the display. Connect sources in Briefing.

The insight strip uses local rules and existing Jobdeck history. Severe
thermal pressure or less than 10 GB free takes priority. Five consecutive
samples at or above 85% CPU or 90% memory trigger a review. Other insights
include unusual loads, recurring job warnings, quota projections, recent
transfer rates and local prediction performance. Projections depend on
the available history. No action runs automatically.

- The arrows step through insights. Pause holds the current insight.
  Automatic rotation runs every 14 seconds. Urgent device readings take
  precedence. **Inspect** opens the relevant panel in Jobdeck.
- **Motion** and macOS Reduce Motion control the animation and automatic
  rotation. The clock and readings still update.
- **Private** excludes dashboard information, calendar and account signals
  from the display. Disk reads, writes, swap and uptime replace the usual
  strip. Inspect is hidden in this mode.

**Screen saver** opens installation and settings options. The separate
`Jobdeck Orbit.saver` bundle ships in the disk image and application.
Select Jobdeck Orbit under System Settings → Wallpaper → Screen Saver.
The saver runs its own aggregate resource sampler without the Jobdeck
data files, messages, accounts, learner, chip sensor calls or network
requests. It always uses the private layout. Choosing it as a screen
saver and setting the lock delay are separate macOS preferences.

## Nexus

![Briefing with fictional day counts](images/briefing.png)

Open **Nexus** with **⌘K**. **⇧⌘D** opens a separate ambient display that can
move to another monitor and enter full screen. The Overview dial shows the
job count. Its glow turns red for a Sentinel priority, serious thermal state
or low storage. Amber signals other job, bridge or monitoring issues.

- **Briefing** displays a local response when you pause after typing a
  recognized question. Return or **Ask** submits the question immediately.
  Try “How much memory do I have?”, “When am I free?”, “My day”, “Which jobs
  failed in the last 24 hours?” or “WhatsApp quota”. Memory usage and
  remaining capacity are estimates from macOS VM page statistics.
  Explicit commands like “Open Mac health”, “Show Storage” and “Open Calendar”
  navigate to a Jobdeck panel or the corresponding local app. These navigation commands run on submit or completed voice input.
  Other supported actions have a separate review step.
- Click **Speak** and wait for the input name and level meter, then ask
  your question. Jobdeck detects a pause in the audio, finishes recognition
  and submits the final words once. **Finish now** ends the question early.
  In **Studio → Assistant → Pause before replying**, choose **Quick** (0.6 s),
  **Natural** (0.9 s, default) or **Relaxed** (1.5 s) for your next question.
  This also applies to hands-free questions. Quiet speech and steady background
  noise can take longer. Empty recordings do not send a question.
  **Speak answers** controls automatic read-aloud for spoken questions.
  Typed answers are silent unless you choose **Read aloud**. Private lists
  stay on screen. **Stop audio** interrupts playback. Capture ends after 18
  seconds, on leaving the page or on losing focus. If the meter stays
  flat, check mute and System Settings → Sound → Input. Allow Jobdeck
  microphone access in Privacy & Security. Jobdeck uses the selected on-device
  speech model on macOS 26 and later when available. The older
  on-device recognizer also requires Speech Recognition access.
  Audio is never saved by Jobdeck.
- **Today** on Overview opens Briefing. Connect Calendar, Mail or Reminders
  individually and approve the corresponding macOS prompt. Calendar and
  Reminders use EventKit full access. Calendar is read only. Jobdeck saves
  new reminders only after you approve the specific request. Apple Mail requires
  Automation access and must be running. Automatic updates ask only for the combined
  inbox unread count. Importing selected messages is a separate manual action. Other email apps are outside this count.
  Use the menu on a card to disconnect it. To revoke the underlying grant,
  use System Settings → Privacy & Security.
- Today counts timed events overlapping the local day, including past
  appointments. “Left” counts future starts. In-progress and all-day events
  appear separately. Declined and canceled events are excluded. The green
  line marks the next gap of at least 25 minutes between busy timed events.
  Reminders count incomplete tasks due by the end of today, including overdue
  items. The app polls connected sources about once per minute. Refresh
  manually with the circular arrow. A dash means no reading.
- Connected counts also appear in the Mac resources popover. Enable **Today**
  in Orbit to show them there. **Private** suppresses them, and the separate
  screen saver remains device-only. The day panel holds timing and counts
  in memory. Optional title matching also holds meeting titles while enabled. No subjects, titles or message text are recorded for training.
- **Timeline** combines sampled job transitions, Sentinel activity, bridge
  changes, daily message totals and system events. Select a row to inspect
  observations within ten minutes and the closest telemetry sample. This
  also compares CPU and storage before and after, repeated events and
  overlapping network, bridge, trust and job changes. Timing alone cannot establish cause. Short jobs and events during sleep may be missed.
- **Mac health** shows estimated memory, swap, CPU, aggregate en interface
  rates, thermal pressure, uptime, battery where available and process
  snapshots. CPU and memory spikes use a baseline of at least 12 samples.
  **Storage** estimates days to 10 GB free from observed net change once
  12 samples span a day. Repeated observed nonzero exits in seven days
  flag a job for review. Quota estimates extrapolate the current local
  day's pace after three attempts and one elapsed hour. After at least three
  comparable days the app shows a median and range from prior usage.
- **Storage** distinguishes the latest local Developer mirror log event
  from Time Machine history. On-demand checks inspect Xcode, Docker,
  simulator storage, large files and sensitive-looking filenames under
  Developer. The inventory is bounded and does not follow project symlinks.
  Cleanup offers to move individual Xcode build directories older than
  30 days to Trash with confirmation. Close Xcode and stop builds first.
  Local OneDrive checks compare a bounded sample of names and file sizes.
  For a separate remote check, supply a Microsoft public client ID with
  device-code flow enabled for personal accounts, sign in at Microsoft
  and approve Files.Read. Jobdeck samples up to 100 remote Developer files
  and counts visible anonymous links on that folder. Matching sizes do
  not prove that a backup is complete or recoverable.
- **Network** samples visible TCP and UDP peers by process, local or
  external scope and port while Sentinel is active. Peer IPs are discarded.
  Missing samples can conceal disconnects. Optional internet checks make
  an HTTPS HEAD request to www.apple.com about once a minute. This sends
  ordinary request metadata to Apple and can be turned off here.
- **Identity** uses your provider reviews, flags and optional alert counts.
  For optional daily Have I Been Pwned checks, enter an email and a
  subscription key directly in Jobdeck. Both are sent to that provider
  during the session. Only counts are logged. Password review stays
  in Passwords. **App trust** verifies bundle signatures progressively.
  Select an app for Gatekeeper, declared access purposes and any grants
  visible to Jobdeck. macOS may consult Apple. Review protected grants
  directly in System Settings. **Devices** differentiates manual records,
  imported Mac reports and the local connections.
- **Remediation** supports confirmed review completion and undo. You can approve
  owner-only Unix mode on the Jobdeck settings directory, either
  assistant's private directory and scheduler runtime folder. Undo is available in that panel
  while the same folder and mode are present. Other system settings remain
  manual. **Security history** charts fresh check totals alongside drift.
- **WhatsApp** displays aggregate counts over today, seven or thirty local
  calendar days for either number. Unmatched outgoing messages may include
  manual replies. Receipts separate assistant, scheduled and other bridge
  messages. Watchdog history covers known interruptions, verified time
  and unaccounted periods separately from the dashboard's link samples. Emergency
  pause can target both reply workers, schedules or both services. It
  requires confirmation and reports each result separately. Already
  committed actions can finish. Check the individual controls to resume.

Jobdeck stores bounded, owner-only data in
`~/.local/share/mac-job-dashboard/sentinel/pulse.json` alongside Sentinel.
It includes up to 8,640 telemetry samples, 1,200 events, one day of bridge
samples, alert counts, job state and process names. It contains no message
bodies, pairing keys or voice recordings. Leave Jobdeck running to collect
history. Optional internet checks and companion sharing start off.

### Assistant voice

![Assistant voice controls](images/voice.png)

Open **⌘K → Briefing → Voice**. With the [local neural speech pack](NeuralVoice.md) installed, choose **Kokoro · Neural** and preview an English voice. Adjust speed and volume. Pitch is controlled by the neural voice itself.

For **Apple voices**, select a type and English region, then choose
a named voice. **Other** lists voices for which macOS does not specify a
gender. Changing one filter can clear the other if the combination is
unavailable. **Automatic** prefers Premium, then Enhanced voices among
the matches. The active selection is displayed under the menus.

Adjust **Speed**, **Pitch** and **Volume**, then click **Preview voice**.
The sample sentence contains no live data. Changes are saved on this Mac
and used for spoken answers and **Read aloud**. **Reset** restores automatic
selection and the default playback settings. To add more voices, open
System Settings → Accessibility, search for system voices, download an
English voice and reopen the panel. Available voices vary by Mac.
If a voice is removed, Jobdeck falls back to an available one.

**Speak answers** controls automatic playback for voice questions.
A voice choice affects only playback. Choose the recognition language separately in Studio.
Jobdeck expands units and speaks aggregate summaries. Job names, phone
numbers, meeting titles, message bodies and mail subjects stay out of
these spoken answers. These preferences are separate from WhatsApp
writing profiles.

## Local learning

**⌘K → Local AI** shows learning status, separate account metrics, a pause
switch and an erase control. Learning defaults to on when the optional [runtime is installed](Setup.md#local-ai).
The worker lives alongside Jobdeck while the Mac app runs. Closing the app
stops the worker. Start Jobdeck at login if you want it running after sign-in.
The WhatsApp services keep their own schedules and reply rules. The optional ChatGPT writer runs separately. The local worker has no control or send interface.

- Jobdeck forwards fixed event categories for jobs, WhatsApp controls,
  Sentinel, device and system activity. The learner counts transitions
  between categories, including background events. It cannot observe
  actions in unrelated apps or other ChatGPT sessions.
- At startup and about every three minutes the account adapters match
  generation starts to recorded results. They pass only integer codes
  for a six-hour time window, capped recent activity, previous outcome,
  check-in flag, weekday, gap since the preceding outcome, capped counts
  of reviews and problems in the previous eight outcomes, and the result. Unmatched attempts are excluded.
  Each model uses up to 20,000 matched outcomes per account. The worker
  saves aggregate counts, model weights, transitions and evaluation totals to
  `~/.local/share/mac-job-dashboard/learning/policy.json` with mode 0600.
  It does not save conversations, contact IDs, questions, audio or commands.
  Erasing pauses learning. Re-enabling rebuilds from the existing journals.
- Compare six strategies by account or pool their evaluation counts.
  Frequency, hierarchical context, recency and online softmax feed a
  weighted blend. A sixth strategy adjusts the owner-review threshold.
  The first 60% seeds the models and the next 20% tunes weights and
  thresholds. The newest fifth is scored before each update, in outcome
  order, after ten examples. Tuned thresholds require three validation
  reviews and enough tuning examples. Runs with overlapping data are
  not independent. There is no universal score for intelligence.
- The dashboard reports balanced accuracy, macro F1, precision, recall,
  false alerts, missed reviews, probability error and calibration. The
  next-event model measures top-one and top-three hits against a frequency
  baseline after five prior transitions. Helpful and Missed it record
  per-topic feedback. Use **Shadow AI → Check extended topics** for a repeatable routing
  regression test with 24 synthetic prompts, including four unsupported
  requests. These checks cannot validate writing or authorize a change
  of WhatsApp provider.
- In **Briefing**, direct questions use current Mac data. **Ask** routes
  other questions through local rules and, when needed, an offline
  Qwen3 4B model on this Mac. It chooses
  a read-only topic and Jobdeck supplies current facts. This model's weights
  stay fixed. Nothing in this workflow trains on message text.

The optional runtime and model files live alongside policy.json outside
the project. To provision another compatible Apple silicon Mac from this
project, run these once using Python 3.11 with internet access.

    bash scripts/python.sh macOS/install_local.py runtime
    bash scripts/python.sh macOS/install_local.py

The installer uses MLX, a pinned Qwen snapshot and a SHA-256 check on the
weights. The downloads are separate from the disk image.

## Sentinel

![Example Mac assessment](images/sentinel.png)

Choose **Sentinel** from the Jobs sidebar or menu bar. **Assessment** shows
checks on this Mac. Select a status or a category to filter. Expand a row for
evidence, scope and next steps. Priority and Review call for attention.
Unknown means a check could not be verified. Observed is informational.
Passed covers only the specific observation. No total safety score is implied.

While Jobdeck runs on an awake Mac, the app watches the local Applications
and launch folders that were available at startup. Around every 15 minutes
it rechecks top-level app and launch metadata, a digest of any readable user
crontab, visible TCP services and selected local permissions. A full check
runs on startup and daily, adding Mac protections, backup history and a
limited developer directory review. **Run assessment** also requests a full
check. No separate privileged helper, web server or startup agent is installed.
Pause automatic checks under **Monitoring**. Enable optional notifications
there for new issues and reminders. Quitting Jobdeck stops Sentinel checks.

**Reviews** opens Apple settings, Passwords or a provider site when selected.
You decide what to enter on each site. The optional Identity session runs only after you start it. Only mark a review complete after checking the provider.
Follow-up items remain due. Reviews recur after seven or thirty days.
**Activity** includes changes since the first baseline, weekly reminders and
a monthly summary. A change alone does not identify malicious activity.

**Report** exports a JSON summary of local check IDs, statuses and times.
Transfer the file privately. On another Mac, use **Devices → Import Mac
report** with a nickname. Reports are unverified snapshots. Enter a device
nickname and add a manual device to track a phone or other system separately.
The optional live iPhone session is separate from these records.

History is kept in `~/.local/share/mac-job-dashboard/sentinel/history.json`
with owner-only permissions. It includes the latest local findings and
metadata, review dates and outcomes, device summaries and up to 250 events.
It may contain app, process and launch file names and local port numbers.
Reports omit these details. Keep history private. The checks do not inspect
password vaults, private messages or key contents. No external service
receives results automatically. Restricted system settings, unobserved
connections, malware and undisclosed leaks can remain undetected.

## Jobdeck Pocket for iPhone

Build and sign the iPhone app first using the [setup guide](Setup.md#iphone). See the [Pocket feature guide](Pocket.md) for P1–P8 and the per-session grants.

1. On the Mac open **Nexus → iPhone → Pair iPhone** on a trusted local
   network. Keep the code private. The first successful scan can pair.
2. On the same Wi-Fi open **Jobdeck Pocket → Scan private pairing code**.
   Allow Camera and Local Network access as needed. Scan within two minutes.
3. Pairing uses Bonjour and TLS with a random bootstrap key. A successful
   exchange replaces it with a fresh key stored in each Keychain. The Mac
   accepts one paired phone. Use **Reconnect saved iPhone** after relaunch,
   **Stop sharing** to end the session or **Forget iPhone** to revoke access.
4. Pocket polls for aggregate status while open. Optional session alerts
   require notification permission. There is no cloud push or internet
   relay. Remote pause also requires enabling it on the Mac for the session
   and approving with biometrics in Pocket. The pause control has no resume or send option. Remote job permissions are separate and can have all the effects of the script you offer.

5. **Share device health for this session** optionally reports iOS version,
   battery, charging status, availability of device authentication and
   biometrics, and watch pairing. The Mac holds this in memory, labels it
   stale after 65 seconds and clears it when sharing stops. Watch pairing
   alone cannot establish the watch's security.

The iPhone development build uses `Companion/JobdeckPocket.xcodeproj`
and shares `macOS/App/Link.swift`. Build the JobdeckPocket scheme with
your development team for iOS 17 or later. Provisioning must remain valid.
