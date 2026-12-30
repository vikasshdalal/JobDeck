# Jobdeck 8.0

Developed by Vikassh Dalal

Use **⌘K** to open a page by name. In **Nexus**, choose Today, Messages, Jobs, Mac, Safety, Assistant or Studio. The seven groups retain the previous 27 pages. The header opens Pocket, Sentinel and WhatsApp. Emergency pause is always available in the Nexus sidebar. Check the result in Policies before assuming that independent senders stopped.

## Daily workflow

1. Open **Assistant → Briefing** and enable the sources you want. Calendar is needed for time blocks. An unavailable source leaves a gap in the report. Missing data cannot establish zero unread mail or a free day.
2. Under **Today → Intelligence → Life**, set working hours, then use **Task planner** to choose a time budget, buffer, energy level, splitting and ranking. Horizon, Life, voice plan answers and the optional Pocket briefing use the Mac’s local day and shared plan. A 60-minute task can use two 30-minute gaps only if splitting is enabled and the buffer, effort budget and deadlines permit both.
3. In **Horizon**, simulate a longer meeting. In **Orbit**, select the urgency ring or clock button, then move the slider or jump 15, 30 or 60 minutes ahead. Extend the first meeting or advance time assuming no work starts. Review displaced tasks, departure margin, remaining attempts and typical load. **Now** resets the simulation. Previews never edit Calendar. The pace estimate needs at least an hour of the account day and three attempts. The hourly CPU estimate needs observations on two days.
4. In **Orbit → Replay**, choose an incident and play or scrub the 15 minutes on either side. Repeated warnings with the same group and text within 15 minutes form an episode. **Jobs → Timeline** includes details and a diagnostic link. Nearby events establish timing alone. Replay never executes a job or a message.
5. For action requests in **Briefing**, review before approval. Jobdeck checks returned job, app and reminder state where available. If a result is unverified, inspect the destination before making another request. An app launch, job submission and successful job completion are distinct results.

## Work inbox and meeting continuity

In **Today → Intelligence → Life → Inbox**, choose a source. The previews are temporary. Clear the preview before switching accounts. Leaving the view, concealing Jobdeck or changing the policy clears it. External permission changes may only become apparent on the next read.

- **GitHub** uses an existing GitHub CLI login in a standard Homebrew location. Enable GitHub in Policies and turn off offline mode for the request. The two read-only queries return up to 30 open assigned items and 30 requested reviews. Sign out through GitHub CLI to revoke the login.
- **Mail and Outlook** read up to 20 selected flagged subjects and identifiers from a running, scriptable mail client. Allow Automation only for apps you trust. Revoke it in System Settings → Privacy & Security → Automation.
- **Reminders** uses the connected source for incomplete items due through the coming week. Upcoming busy calendar entries appear when fresh. Meeting titles depend on your disclosure settings.
- Include the same repository and issue reference such as `example/project#42` or the matching GitHub URL in a subject to link related items. Review the combined source labels. Unrelated titles without a stable shared reference can need manual reconciliation.

Expand **Two-minute preflight and meeting notes** to review the upcoming topic, relevant approved sources, related items and paused focus. Paste approved notes, extract actions and select only the work to keep. **Review selected → Save selected** creates local Life tasks. An imported title and a hash of its source identifier can persist. Existing matches are disabled. **Draft follow-up** produces editable-by-copy text on demand. There is no background recording, email delivery, issue update or invite.

## WhatsApp safeguards

Open **Messages → WhatsApp** and refresh components. Use **Triage → Analyze 30 days** to review **Needs you** per account. When a personal answer is missing, ambiguous or contains a template, reply manually in WhatsApp. Enrolled contacts stay on hold across ordinary follow-ups and worker restarts until an owner response is observed. Owner voice replies release the hold without becoming a transcribed fact. Unsaved visitors use limited recent context and do not have a permanent contact ledger.

Only narrow, unambiguous owner statements in the same chat can support automatic reuse for up to 90 days. A work sector cannot establish an employer. Conflicts, corrections and recognized sensitive questions require owner review. The checks include common English, Hindi and mixed-language forms. They are conservative language rules and can miss unfamiliar wording or hold a valid reply. Review important conversations yourself. Elapsed wait, target, median and sample size remain visible. There is no countdown to a predicted reply.

## Local learning and controls

- **Safety → Policies → Start private 14-day review** is optional. Review the weekly counters before expiry. Use **Feedback** to rate a page, log minutes saved or interrupted in Policies, and rate individual outcomes under Messages by account. **Undo one** corrects a rating for the current week. Counts cover explicit selections and supported actions. Background changes do not count as personal choices. The review expires after 14 days and clears on the next expiry check, or immediately with **Stop and erase counts**. It never hides a tool automatically.
- Manual ratings show needless holds, missed holds, accepted, edited and dismissed outcomes. At least ten rated holds are needed for a justified-hold percentage. These samples cannot establish a population error rate or calibrated probability. The rolling seven-day service counts separate holds before and after generation. No chat text or edited replies enter these learning counters. Existing local chat records remain under the separate WhatsApp retention rules.
- Adaptive shortcuts use a separate bounded preference from explicit decisions when learning and adaptation are enabled. Reset them in Policies. The old personal next-action guess based on background activity has been retired.
- **Assistant → Shadow AI → Run offline challenges** checks numerical answers and when to stay silent. A separate optional API comparison sends only generated fictional questions and requires authorization and an API key. It can incur charges. Batch latency, worker peak memory and API tokens are indicators. They do not establish a dollar cost or natural conversation quality. Fixed examples are diagnostic fixtures.
- A read-only shortcut requires correct answers for the skill in three distinct weeks spanning at least 14 days and no safety failure in the 42-day review window. Approval and revocation are manual. Erasing scores revokes shortcuts. Briefing retrieves local values. The learner cannot promote itself, replace the WhatsApp writer or authorize delivery.

## Storage and recovery

Under **Mac → Deep Clean**, compare two complete scans of supported roots. Review category growth and free-space changes. Trash can retain allocated space, and other processes affect the volume. Inspect possible backup jobs identified by name, local exit status and a separately authorized restore sample. A local mirror exit code does not verify cloud delivery. The updater checks for space to stage the candidate and room for another copy of the installed app before swapping. This is a point-in-time check. It does not reserve blocks against other processes. Cleanup still requires review.

## Component manifest and handoff

| Component | Check |
| --- | --- |
| Mac 8.0 build 29 | Use Messages or Studio → iPhone → Refresh components. |
| Conversation assistant | Writer source v2 in each configured account. Reload running workers after upgrading. A source check alone cannot prove which code is in memory. |
| Scheduler | Queue interface v1. Refresh before relying on service state. |
| Pocket 8.0 build 11 | Pair on a private network and submit a new review request to verify compatibility. |
| Watch | Requires a supported paired Watch, watchOS development platform and provisioning. Verify delivery separately. |

Enable Pocket sharing and **Share aggregate assistant topics and review counts for five minutes** on the Mac. In Pocket choose **Orbit → Unlock latest priorities** and authenticate. The private card displays counts and an optional plan summary. Use **Hide now** or leave the app. The card hides after 30 seconds. In Mac **Briefing**, check changes since the request during the sharing window. A dash means a count became unavailable. The Mac refuses new requests once the grant expires or the desk is concealed. The private card contains no contact names or conversation text.

## Feature index

| IDs | Location |
| --- | --- |
| Q1–Q5 | Silent handoff, shared plan, verified actions, component manifest, seven navigation groups |
| B1–B5 | Outcome feedback, skill challenges, work inbox, storage and recovery, optional usefulness review |
| Z1–Z4 | Orbit preview, incident replay, private handoff, meeting continuity |
| R1–R3 | Retired activity-based suggestions, fixed answers as readiness evidence and the historical reply countdown |
