# Jobdeck 6.5.1 for Mac

Open **⌘K** and choose a page in the Nexus sidebar. You can also type “open Deep Clean” or “open Foresight” in Briefing. Start with **Policies** to check access. No cleaner runs at login.

## Deep Clean

1. Enable **Inspect selected folders** under **Policies**. Select **Deep Clean → Scan storage**. The scan reads metadata in the current user's Downloads and specific cache locations. It does not read file contents. macOS may ask for folder access.
2. Check **Scan coverage**, expand a category and reveal individual paths. Large downloads and uv archive entries (100 MiB or larger) are review only. Estimates use allocated blocks, so clones, compression and snapshots can change actual savings.
3. For eligible caches, close the relevant apps and finish command-line installs or builds. Enable **Move and restore reviewed cache files** under **Policies**. Select up to 200 files, inspect the final list and confirm **Move reviewed files to Trash**. Nothing starts selected.
4. Use **Restore last batch** before emptying Trash. If access is denied, check Finder → Trash → Put Back. Restore skips changed files, missing parent directories and occupied destinations. A failed move confirmation may mean the file is already in Trash. Check there before repeating the operation.
5. After testing your apps, you decide when to empty Trash in Finder. Moving files on the same disk does not itself release their blocks. Jobdeck has no permanent deletion action. Clearing history removes its restore records. Finder may still have the files.

Only ordinary user-owned files with one link, at least 30 days old and at least 256 KiB allocated qualify. Eligible categories include Homebrew download archives, pip HTTP bodies and wheels, Xcode build intermediates and matching Chrome cache entries. The app skips Xcode and Chrome moves when it sees the respective GUI app open at the start. It cannot detect every active command-line tool. Rebuilding caches can require downloads. It rechecks file metadata before each move. The scan is bounded to 40,000 entries per root, 30 seconds and 3,000 displayed results. A stopped or partial scan is not a storage total. No admin password is needed. No system cleanup scripts, package uninstalls or automatic emptying of Trash.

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

| ID | Behavior and limits |
| --- | --- |
| M18–M20 | Inspect ranked CPU and memory use, resource warnings, rising memory and managed starts or meetings expected in the next hour. Six rising samples and 200 MiB growth are a lead to investigate, not proof of a leak. Names may group multiple processes. |
| M21 | List running apps, select the ones to save and enable workspace restore. Accessibility permission is optional for capturing and positioning each app's first window. Save the selection again after granting access. Undo only repositions previously open windows. It cannot close apps or restore unsaved documents. |
| M22, M24 | Enable folder checks. Suggest Download categories and flag 60-day-old items, or inspect a selected project for Git state, nearby dependency locks and small build or test logs. No files move and no project code runs. Missing adjacent locks are prompts for review. |
| M23, M25 | Compare CPU observed during battery drops with connection history. Optional DNS timing requires both packet tests in Operations and DNS permission in Policies. The fixed name is www.apple.com. A cached lookup may be fast even during an outage. |
| M26 | Review Jobdeck CPU, resident memory, active adapter count, readable crash reports and main actor timer delay. Timer delay includes normal scheduling effects. Monitoring uses the existing measurement cycle. Pausing Sentinel stops new machine snapshots. |
| M27 | Install the app in Applications. In Policies enable verified updates. Use a matching newer Jobdeck.app with a trusted full SHA-256 code fingerprint. Verify the app and explicitly confirm before switching. The helper makes a same-volume exchange after normal quit, checks the signature again and attempts recovery for detected launch failures. It runs without elevated privileges. |

For a release you build yourself, record the full fingerprint from your trusted build before distribution.

```sh
codesign --verify --deep --strict dist/Jobdeck.app
codesign -d --verbose=4 dist/Jobdeck.app 2>&1 | grep CandidateCDHashFull
```

Only enter the 64 hex characters following the SHA-256 label. Obtain this value independently of any untrusted download. A local ad-hoc signature cannot authenticate a publisher. Do not replace a private configuration with another distribution accidentally. Check that no actions are in flight. The latest managed swap offers a return to its previous app under Policies. Previous bundles live in the private controls directory. If an exchange is interrupted, use Finder to inspect retained bundles and restore a trusted copy after quitting. Settings and service data are separate. A release installed manually has no managed rollback entry.

## Privacy desk

- **S20, S28** combine identity events, account review dates, priority changes, imported device summaries and live Pocket information when shared. Follow up in Identity, Devices or Sentinel. Imported reports, stale readings and manual reviews are not fresh security assessments.
- **S21, S22** compare sampled resource usage with at least five earlier observations. Use **Compare and update network baseline** to compare visible connections by application, scope, protocol and port. Permission history covers Jobdeck camera and microphone changes and observable grants for the selected app in Shield. Missing permission records are inconclusive.
- **S23, S24** inspect a selected folder before sharing. Text checks look for common credential forms, email and phone patterns, signing identifiers and home paths. Results show categories and relative paths without matching text. Filenames themselves can be sensitive. The GitHub review also identifies excluded directories and links. It does not publish, inspect Git history or prove an archive safe.
- **S25** uses local file names and permission bits. Use the separate authorized OneDrive Personal check for limited remote sharing information. Cloud placeholders may fetch data during content checks.
- **S26** checks up to 6,000 characters of selected pasted text for impersonation, payment changes, urgency and unsafe link cues. Do not paste passwords or codes. Links are not opened.
- **S27** requires confirmation. It covers Jobdeck, stops Pocket and provider checks, disables selected permissions, places Operations in Observe and asks both reply adapters and the scheduler to pause. Reveal the app, verify each result and restore only desired permissions. External jobs and already submitted actions can continue.
- **S29, X12, X13** show up to 400 receipts in Policies. Entries describe selected accesses, attempted external destinations and supported changes. They are not a system network log. Reversals cover reviewed cache moves, prior window geometry and managed release changes. Message delivery and job execution cannot be reversed here.

Folder checks cap work at 12,000 entries, 120 observations and a 25-second traversal budget. Text review skips files over 512 KiB, binary data, links and selected sensitive names, with a 16 MiB read budget. Check skipped content separately. A clean summary does not guarantee there are no secrets.

## Local storage and boundaries

The private file `~/.local/share/mac-job-dashboard/controls/v1.json` stores approved memories, selections, policy choices, feedback, scores, up to 144 process snapshots, baselines, receipts and up to 1,000 restore references. Owner-only permissions do not encrypt data. Do not publish this directory. Clear diagnostic history in Policies and remove individual saved memories in Foresight. Existing model, Sentinel, Operations, provider and WhatsApp histories have their own controls.

Folder inspection, Trash moves, workspace restore, adaptive feedback, DNS timing, live shadow comparisons and updates start disabled. Existing provider, travel, Pocket and Operations preferences retain their separate opt-ins. Disabling the corresponding standing permission blocks new requests through these surfaces. Independent WhatsApp senders and existing launchd and cron schedules remain outside these controls.
