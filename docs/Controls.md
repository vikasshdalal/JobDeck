# Jobdeck 6.6.1 for Mac

For memory scopes, expiry, learned prompts and optional second opinions in 8.2, see [Chief of Staff](Chief.md).

Open **⌘K** and choose a page in the Nexus sidebar. You can also type “open Deep Clean” or “open Foresight” in Briefing. Start with **Policies** to check access. No cleaner runs at login.

## Deep Clean

1. Open **⌘K → Deep Clean**. Leave **Smart Scan** selected and choose **Scan**. On first use, **Enable inspection & scan** turns on the folder inspection permission in Policies. Scanning changes no files.
2. Check **Recommended**. Jobdeck preselects recognized rebuildable caches for closed apps. Deselect any category you want to keep or choose **Inspect** to adjust individual files. Finish all builds and package installs first. If a category says **Quit to include**, quit the app and choose **Select recommended**.
3. Choose **Review cleanup** to see the exact paths and sizes across all filters. Choose a destination.

| Action | What happens |
| --- | --- |
| **Move to Trash** | Enable the relevant move and restore permissions in the review sheet. They stay enabled until changed in Policies. Files stay on disk and can be restored while still in Trash. |
| **Free Space Now** | Available only for a selection entirely composed of recognized rebuildable caches. **Permanently delete** gives one-time approval for that selection. This action cannot be undone. It never empties Trash. |

Check **Cleanup results** for the operation total, observed free space change after permanent removal, and counts and reasons for skipped files. Jobdeck rechecks identity, location, file metadata and application status. Permanent removal also requires a nonblocking file lock. These checks cannot detect every command-line process. **Stop cleanup** stops further work. Completed changes remain in effect.

### Reviewing other files

**Review other files** clears the recommended selection. Use filters and **Reveal** to check files in Finder. The Trash icon opens a review for just that file. You can select installers, rotated logs and extra downloads individually. Adding any of these to a cache selection makes the entire selection Trash-only.

- **Caches** include supported Homebrew downloads, pip bodies and wheels, Xcode build and module caches, Chrome, Edge, Brave, Firefox, VS Code, Slack and Discord cache entries. The scan checks specific folders and file patterns. Caches, archived logs and downloaded DMG, PKG, XIP and ISO files must occupy at least 256 KiB and be at least 30 days old since modification. Caches can require downloads or rebuilding.
- **Compare duplicate downloads locally** is optional. Jobdeck reads same-size local downloads occupying at least 1 MiB and compares SHA-256 hashes on this Mac. Copies can be recent. It protects a matching copy and rechecks both files before a move. No file contents are uploaded.
- **Full Mac** adds a storage map across the accessible startup disk and **Personal** review for supported large or old files directly in Downloads, Desktop, Documents and Movies. Personal files may be unique. Review and back up anything important. **Review only** files, applications, protected libraries and backups are excluded from cleanup.

### Space and recovery

**Restore last batch** needs the matching permissions and skips changed files, missing parent folders and occupied destinations. Jobdeck saves Trash recovery records in checkpoints during large operations. Clearing history removes those records. If recovery fails, check Finder → Trash → Put Back. Review everything in Trash before emptying it in Finder.

**Scan coverage** explains denied paths and read errors. Full Mac skips other users’ home directories, other volumes, links and offline placeholders. You can optionally grant Jobdeck Full Disk Access in System Settings → Privacy & Security, relaunch and rescan. Some paths may stay protected. The map reflects the time of scanning. Allocated bytes are estimates. Clones, compression, snapshots and concurrent disk activity can affect the free space change.

## Foresight, Shadow AI and Briefing

| ID | How to use it |
| --- | --- |
| A18, A22 | Enable activity recording under Intelligence → Routine and adaptive suggestions in Policies. Local patterns and decision feedback inform the next hour. The recorder checks the same 15–60 minute window across the previous four weeks. Activity already underway counts. Each app gets at most one observation per day and needs three observed days. Results are reused until the minute, time zone or history changes. |
| A19, A20 | Run the offline Shadow AI test after setting up the local learner. See seven capabilities, local and API F1 scores, agreements, incorrect matches and available Briefing ratings. An offline pass and a pass with a paired comparison are labeled separately. For a paired run, turn off offline shadow routing and allow one-shot comparisons. Enter a temporary OpenAI API key, review the 42 fixed prompts and confirm. This incurs separate API usage. ChatGPT app sign-in alone does not supply this key. |
| A21, A24 | Approve a subject, relationship and object. The graph groups equivalent names and pages through eight links at a time. Saving the same relationship twice is blocked even if capitalization or spacing differs. Existing duplicates display once and Forget removes all equivalent copies. Ask “What do you remember about Project?” or type “remembered Project” in Briefing to search every part of a link. Only the lookup status is spoken. **Forget** removes a link. Never save credentials or conversation text. |
| A23, A25, A26 | Schedule, security, communications and Mac advisors use local rules. Their cards show the observations behind their priorities. Ask “What should I focus on next?” in Briefing. Foresight combines managed job starts with busy calendar periods and flags potential overlaps. Account data older than three minutes is excluded. **Useful** or **Less often** changes priority by five points, capped at 20 either way. A second choice for the same topic on the same local day replaces the first. Critical security cards stay above personalized suggestions. Reset ranking separately from the Local AI model. |
| A27 | Briefing uses on-device answers and local inference. A failed comparison service falls back to local scoring when local inference succeeds. The cloud permission affects only Shadow AI. No WhatsApp provider is automatically changed. |

Both routing checks are in Shadow AI. The standard 42 prompts support an optional API comparison. The 24 extended local prompts cover other topics and command refusals. A paired test uses a single OpenAI API request. It reuses synthetic local labels from this session for up to 15 minutes or runs local routing concurrently. **Retest locally** forces a fresh offline run. Clear test results removes those scores and cached labels. The API receives fixed questions, category names, instructions and authorization. It receives no personal questions, activity, files, memories, contacts or messages. The local record contains scores and an action receipt. The key is used in memory. The service can process request metadata under its own terms. Cancelling cannot retract an already transmitted request.

Local passes require all six examples for that topic, no false positives and a passing unsupported-action group. Repeating the same examples is not independent evidence. A pass is narrow routing evidence, not a measure of writing quality. Feedback changes rankings and numeric learner statistics, not base language-model weights. Typing previews never count as submissions or training feedback. WhatsApp training remains limited to numeric patterns and outcomes. A local fingerprint per account lets the adapter omit unchanged rows from the response after reading the journal. The fingerprint is used only within the local adapter and learner workflow.

## Mac insights

![Mac insights showing fictional process readings](images/mac-insights.png)

| ID | Behavior and limits |
| --- | --- |
| M18 | Select **Combined**, **CPU** or **Memory** for the top five groups. CPU and memory rankings retain their own top entries. Usage is summed by executable name before rounding. Check the sample time. Measurements ten minutes old, paused or missing are labeled. |
| M19 | Compare resident growth across six consecutive readings spanning 10–60 minutes. An increase of at least 200 MiB with every interval rising warrants a closer look in Activity Monitor. Missing or unordered readings cannot establish sustained growth. |
| M20 | **Next hour** uses the Foresight schedule calculation. It checks daily and weekly managed starts against busy intervals, including tomorrow’s calendar when the next hour crosses midnight. Partial coverage is labeled. It never moves jobs or appointments. |
| M21 | Allow workspace access in Policies. List running apps and select the ones to save. Accessibility permission enables positioning the first window per app. **Recapture saved windows** updates the available positions and keeps the others. Restore fits them to connected screens. Forget removes a saved app even while it is closed. Undo only repositions previously open windows. |
| M22 | With folder checks allowed, **Suggest organization** totals logical sizes by category and shows up to 120 Downloads, prioritizing files aged at least 60 days and then larger files. The scan skips hidden files and subfolders. No files move. |
| M23 | On battery, compare sampled CPU with charge drops. At least three drops with both readings unplugged and less than ten minutes apart are needed. The total covers declining intervals only. This cannot measure each app’s energy usage. |
| M24 | Choose **Inspect project** to review Git state, adjacent dependency locks and failure cues in small build.log or test.log files. Jobdeck reads bounded metadata and logs without running project code. Workspace layouts may place a shared lockfile elsewhere. |
| M25 | Review eight recent connection samples for low signal, packet loss and slow or failed name resolution. Enable packet tests in Operations and DNS timing in Policies for the fixed www.apple.com lookup. DNS matches the specific sample that requested it. Older unmatched timings stay blank. |
| M26 | **Jobdeck diagnostics** shows sampled CPU and resident memory, peak resident size across up to 20 recent samples, engine use, active worker count and crash report coverage. Reset peak delay restarts the main actor scheduling measurement. Timer coalescing affects the result. |
| M27 | Install the app in Applications. In Policies enable verified updates. Use a matching newer Jobdeck.app with a trusted full SHA-256 code fingerprint. Verify the app and explicitly confirm before switching. The helper makes a same-volume exchange after normal quit, checks the signature again and attempts recovery for detected launch failures. It runs without elevated privileges. |

Changing the fingerprint, disabling updates or concealing the dashboard invalidates a pending offer. Jobdeck rechecks eligibility after copying the candidate.

For a release you build yourself, record the full fingerprint from your trusted build before distribution.

```sh
codesign --verify --deep --strict dist/Jobdeck.app
codesign -d --verbose=4 dist/Jobdeck.app 2>&1 | grep CandidateCDHashFull
```

Only enter the 64 hex characters following the SHA-256 label. Obtain this value independently of any untrusted download. A local ad-hoc signature cannot authenticate a publisher. Do not replace a private configuration with another distribution accidentally. Check that no actions are in flight. The latest managed swap offers a return to its previous app under Policies. Previous bundles live in the private controls directory. If an exchange is interrupted, use Finder to inspect retained bundles and restore a trusted copy after quitting. Settings and service data are separate. A release installed manually has no managed rollback entry.

## Privacy desk

![Privacy desk with a fictional review queue](images/privacy-desk.png)

| ID | How to review the evidence |
| --- | --- |
| S20 | Expand **Review queue** for never reviewed, due and follow-up checks. The exposure timeline combines identity events, review dates and important Sentinel events. Turn on **Priority changes only** to focus on important events. |
| S21 | Process deviations compare CPU and memory with at least five earlier samples among the last 60 within 24 hours. **Compare visible connections** shows new and absent app, scope, protocol and port groups. Choose **Use snapshot as baseline** to save or **Discard** to leave the previous baseline unchanged. Capped, malformed or ten-minute-old results cannot replace it. |
| S22 | In Shield, choose an app for permission observation. Privacy desk shows changes in what is visible, including earlier entries that disappeared. Jobdeck camera and microphone permissions are logged separately. Visibility can change when macOS restricts access to records. |
| S23 | Choose **Personal data** and a folder. Inspect categories, redacted paths and skipped-file counts. The scan looks for common personal identifiers, credential assignments, private material, authorization headers and credentials embedded in URLs. Matches can be missed. |
| S24 | **GitHub review** also flags excluded directories and links. Review the actual archive and Git history separately. No changes are published by the scan. |
| S25 | **Cloud folder** uses names and local permission bits. It flags files readable by others and files or folders writable by a group or others. Remote sharing needs a separate authorized OneDrive Personal check. |
| S26 | Paste selected text without credentials into the suspicious-message panel. It checks the first 6,000 characters locally for link, impersonation, urgency, code-sharing and payment cues, including some Hindi terms. Links stay closed. Clear the text when finished. Leaving the page or concealing the dashboard clears it. |
| S27 | **Emergency pause and conceal** requires confirmation. It stops Pocket and provider checks, disables active packet, DNS and HTTPS tests, suspends routines and API comparisons and requests both WhatsApp reply pauses and a scheduler pause. Reveal Jobdeck and use **Recheck pause status**. Unconfirmed, stale or active services require separate verification. Existing jobs and previously submitted actions may continue. Restore desired permissions individually. |
| S28 | Check the last Mac assessment, timed Pocket status and device records. A paused or stale Mac scan hides the priority total. Manual records and imported snapshots are labeled, including dates over 30 days old. Do not rely on them as a live assessment. |
| S29, X12, X13 | **Policies → Action history** lets you search up to 400 receipts by text or destination. This covers selected Jobdeck actions and attempted connections. Clearing records also clears layout undo, network baselines and Trash recovery references. Message delivery and job execution cannot be reversed here. |

Folder checks cap work at 12,000 entries, 120 observation rows and a 25-second traversal budget. Text review skips files over 512 KiB, binary content, links and selected sensitive names, with a 16 MiB read budget. Inspect the coverage summary and any gaps. A cloud placeholder may download when opened. Filenames may still identify people or projects. Conceal the dashboard before sharing your screen.

## Local storage and boundaries

The private file `~/.local/share/mac-job-dashboard/controls/v1.json` stores approved memories, selections, policy choices, feedback, scores, up to 144 process snapshots, baselines, receipts and up to 1,000 restore references. Owner-only permissions do not encrypt data. Do not publish this directory. Clear diagnostic history in Policies and remove individual saved memories in Foresight. Existing model, Sentinel, Operations, provider and WhatsApp histories have their own controls.

Folder inspection, Trash moves, workspace restore, adaptive feedback, DNS timing, live shadow comparisons and updates start disabled. Existing provider, travel, Pocket and Operations preferences retain their separate opt-ins. Disabling the corresponding standing permission blocks new requests through these surfaces. Independent WhatsApp senders and existing launchd and cron schedules remain outside these controls.
