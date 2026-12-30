# Jobdeck 6.9 · Personal planning and WhatsApp review

Developed by Vikassh Dalal

## Plan a day

Open **⌘K → Intelligence → Life**. Start with **New task** and set a deadline and duration. Use **Briefing** to connect the optional Calendar, Reminders and Mail counters. A missing feed appears as unavailable. The planner can run without Calendar, but cannot see conflicts in that case.

| Tool | How it works |
| --- | --- |
| L1 · Plan | Set a daily start and end hour in local time. The shared Task planner chooses gaps using your current priority and splitting settings. The resulting list follows the clock. A warning identifies late or unscheduled work. |
| L2 · Conflict resolution | Check busy timed appointments today and tomorrow. Each overlapping meeting gets the next available gap of equal length when one exists. Suggested moves reserve space in the proposed plan. Check all-day commitments separately. Only you can move the event in Calendar. |
| L3 · Time accounting | Enable optional app sampling in **Routine**, then open **Life → Week**. Working-hour totals cover today and the prior six days, including weekends. Meeting minutes overlap app minutes. Unobserved intervals have no activity classification. |
| L4 · Meeting notes | Paste a transcript you have permission to use, one statement per line. **Extract notes** uses English cues for decisions and actions. Review a candidate, edit the title and due date and explicitly save it as a task. The first 40,000 characters are considered. No recording starts. |
| L5 · Deadlines | Add tasks, bills, subscriptions, renewals and important dates. Each entry has one due date. Edit, complete, reopen or delete it here. Entries do not cause payments, renewals or automatic reminders. |
| L6 · Travel | In **Intelligence → Day**, set a trip with a manual estimate or request a Maps estimate. Check the leave time, buffer and packing list. Weather refers to the configured coordinates and may differ from the destination. Personal alerts require opt-in. The separate departure reminder writes “Time to leave” to the default Reminders list when approved. |
| L7 · Week | Review completed items, outstanding deadlines, today's completed reminder count and app switches. Frequent switches can be a prompt to batch work. They cannot establish intent or productivity. |
| L8 · Focus | Start a 10–180 minute quiet session. Jobdeck pauses speech and routine personal notifications while preserving travel and meeting alerts. End early or let it expire. Preview and separately approve restoring a saved window layout. This leaves macOS Focus and other applications' alerts unchanged. |
| L9 · Document answers | In **Intelligence → Library**, choose files and enter a question. Search returns a matching sentence with the source name when enough terms match. Check the ranked excerpts and **Reveal** the file to verify context. Results are local extracts and can miss paraphrases. |
| L10 · Inbox | Import selected Mail or files through Library. Review suggested actions alongside upcoming appointments. Appointment titles depend on meeting context consent. Read up to 50 due reminder titles only on request. Review and save a copy as a local task. Completion of a copy leaves the original unchanged. |

## Review conversations

Open **Nexus → WhatsApp**, pick the account, choose **Radar** and click **Analyze 30 days**. Link the optional WhatsApp integration first. All activity reflects captured history. An incomplete history, deleted entries or a disconnected bridge can change the result.

| Tool | How it works |
| --- | --- |
| W17 · Conversation radar | Compares two seven-day windows. Activity must fall by at least half from four or more messages. A slow response must wait at least two hours and twice the median of three or more previous replies. With fewer examples the threshold is one day. |
| W18 · Reconnect | Choose a conversation and set a cadence of 3, 7, 14, 30 or 60 days. The indicator counts from the last captured activity, including older history. **Off** removes the preference. **Plan reminder** opens a review step. |
| W19 · Quota forecast | See remaining AI attempts and today's projected exhaustion time or midnight balance. With at least three active prior days in the last fourteen, compare the median attempts after the current account-local time against the remaining limit. Generation failures can consume quota. |
| W20 · Reply outcomes | Inspect draft revisions, verified sends, average time to answer and how many replies received a subsequent message within a day. The latter denominator excludes replies less than 24 hours old. Continued conversation does not measure satisfaction. |
| W21 · Catch up | Select a contact and click **Catch up**. Review counts since the last captured reply, up to five possible open questions and three recent updates. Excerpts are capped at 200 characters. A reply can leave earlier questions unresolved. |
| W22 · Commitments | Review up to twelve recent outgoing promise candidates, including automated text. Mark resolved, reopen, or choose **Follow up** to review an editable generic reminder. Check who actually made the promise. |
| W23 · Availability | Check **Availability** for suggestions based on a planned trip, quiet session, working hours or Calendar. Open Away settings to make any change yourself. |
| W24 · Duplicate checks | Jobdeck serializes draft sends and queue approvals in its interface. Before sending a reviewed draft, it checks captured outgoing text from the last ten minutes and matching active or recent scheduled messages within ten minutes. Arming a schedule checks the queue for other matches. Matching ignores case and whitespace and uses the same account and recipient. Independent senders, paraphrases and events missing from history may evade these checks. Review uncertain sends before retrying. |
| W25 · Communication health | The rolling report uses today and six prior account days regardless of the chart period. Compare answered turns with the preceding week and inspect backoffs, holds, failures and attempt consumption. Each run of incoming messages counts as one turn until an outgoing reply. |

## Data and permissions

- Approved task details, reconnect preferences and up to 500 resolved promise identifiers persist in the existing owner-only controls file under `~/.local/share/mac-job-dashboard/controls/`. These are local files. Protect the account and any backups. The app stores opaque conversation keys for these new preferences.
- WhatsApp catch-up excerpts and pasted meeting text stay in the active review. The existing bridge manages its own history. The new views do not feed WhatsApp text, transcripts or documents into training. Library imports keep their existing session lifetime of up to eight hours after the latest import. Clear them in Library when finished.
- The default Apple Reminders list may sync through the account configured in macOS. Check the title and date before approving. Working hours default to 09:00–17:00. A quiet session ends when the app quits.
- The release adds no background sender, recurring payment, automatic calendar edit or additional cloud model. Existing optional Maps, weather, provider and communication settings continue to apply.
