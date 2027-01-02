# WhatsApp in Jobdeck

[Life planning, conversation radar and weekly review](Life.md) · Setup, data boundaries and all 19 additions in 6.9.

[Operations, Shield and WhatsApp conversation tools](Operations.md) · Includes routine approval, local privacy settings and optional language support.

[Home](../README.md) · [Mac installation](Setup.md) · [Data boundaries](../SECURITY.md)

![Account controls with two fictional linked numbers](images/whatsapp.png)

This optional integration uses the unofficial whatsmeow linked-device library. Availability depends on WhatsApp and the linked account. Check the service terms before use. Only link accounts you control and automate conversations where you have permission. A second running sender can cause duplicate messages. Keep the Mac awake, online and logged in.

The native dashboard hosts local conversation and schedule forms in WebKit. Each account uses a separate process, private account directory, token and loopback bridge. The app uses pipes to reach those controls. No legacy HTTP dashboard needs to be started.

## Conversation pulse

1. Open **WhatsApp → Conversations**, select the correct account and choose a verified direct chat. Both accounts are supported. Group and pending chats are excluded.
2. Choose **Conversation pulse → Enable for this chat**. After processing, the button shows the score or **Building** if there is too little evidence. Open the report to see counts, typical reply time, interactions and the recent 30-day comparison when history spans at least 60 days.
3. Use **Refresh** for a new calculation or **Turn off** to clear the report and stop analysis. Jobdeck refreshes an enabled report as the open chat receives new history. Settings persist separately for each account and contact. The existing local journal keeps opt-in and opt-out events. Reports are calculated in memory.

The report reads the latest version of each available message from the local archive, including imported history, independent of search and pagination. It never downloads attachments or requests missing messages. Dates, gaps, unsupported items and unknown senders can limit coverage. The feature uses no cloud model, sends no messages, supplies no training data and cannot change reply settings or schedules. Updating the Mac app is sufficient for existing 10.0.1 installations.

### Reading the score

This is a descriptive participation index with fixed weights. A score cannot establish attachment, romantic interest, intentions or a relationship type.

| Component | Weight | Calculation |
| --- | ---: | --- |
| Replies | 35% | Share of eligible outgoing turns followed by their text in under six hours |
| Initiative | 25% | Share of observed conversations they started after a break of at least six hours |
| Depth | 20% | Share of two-way conversations containing at least four alternating turns |
| Shared days | 20% | Share of their active days when both sides wrote |

The weighted sum of the fractions is multiplied by ten. The report withholds the number until there are three days with incoming texts, three observable openings, five reply opportunities and three two-way exchanges. The first captured opening is unknown. Consecutive texts from one side are one turn. An outstanding turn less than six hours old is excluded. The median measures replies that happened within that window. Times use the account zone.

Identified Jobdeck sends, including assisted drafts, are excluded from the outgoing side of the score. They still separate turns so an answer to a scheduled greeting does not count as a spontaneous opening. Other automation may be unmarked. Their tone and topic counts cover available incoming text, including replies to automation. Phrase and emoji matches support English and some Hinglish. A message may match several categories. Positive phrases are counted separately from plain mentions. Irony, quotations, negation and language differences can cause mistakes.

## Daily greetings and follow-ups

1. In **WhatsApp → Conversations**, choose the account and a direct chat with automatic replies enabled. Open **Reply settings → Daily greetings & follow-ups**. Groups are excluded.
2. Choose **Their time zone**, **Wake time** and **Bedtime**. An overnight shift works too. The awake period must last at least one hour. Leave the Mac awake, the account connected and the assistant running.
3. Turn on any combination of the three options and select **Save settings**. This authorizes automatic messages for just this chat. All three start off. Changing the schedule replaces any older check-in timer for this person. To stop, uncheck all three and save. Ordinary replies and separate scheduled messages keep their existing settings.

| Option | When it can send |
| --- | --- |
| Good morning | Within 20 minutes of wake time |
| Good night | In the last 15 minutes before bedtime |
| Conversation starter | After at least six hours since the last activity, including reactions, and six hours after changing the schedule. It skips the final 45 minutes before bed and the first hour after waking if a morning greeting is on. |

For example, with a 07:00 wake time and 23:00 bedtime, the greeting windows are 07:00–07:19 and 22:45–22:59 in the selected time zone. Sleep hours are quiet for these three options. Missed greetings are skipped. The writer uses this chat's context to revisit a light topic or pick up a shared interest. Repetitive drafts and unsuitable topics can result in silence.

### How the controls work together

The saved schedule replaces the older three-hour timer for this contact. A queued send within one hour, a similar greeting in the previous two hours or activity in the last five minutes can suppress a greeting. The assistant skips missed windows. It never catches up with an overnight batch.

* **Scheduled greetings** can follow a reaction or a message already set aside for owner review. When a personal answer is pending or the recent context is sensitive, a short local greeting goes out independently. It uses no private details, answers no questions and leaves the review open. A new unprocessed text gets priority over a greeting.
* **Conversation starters** still require an answered text exchange. They do not follow an unanswered check-in. Only the configured writer receives conversation context for generated messages.
* **Shared limits** include a verified connection, an incoming text in the previous 48 hours, at most two unanswered check-ins, daily limits, quiet hours, away mode, contact opt-outs, pauses and safety holds. The bridge checks the current chat and time again before sending.
* **Delivery history** appears in the conversation and Reply settings. Each enabled greeting shows the latest recorded date and outcome when available. Sent means the bridge received a server acknowledgement. It does not confirm the recipient read the message.

### Upgrade an existing portable installation

For a new setup follow the installation instructions below. For an existing installation, wait for deliveries to finish, stop running assistants and bridges, then quit Jobdeck. Keep your account directories and pause settings. Install the updated Mac app. From the new repository root, update the runtime source and rebuild both bridges.

```sh
(
  set -eu
  runtime="$HOME/.local/share/mac-job-dashboard/integrations/WhatsAppConversationAssistant"
  src=Integrations/WhatsAppConversationAssistant
  test -d "$runtime/headless" && test -d "$runtime/conversation_assistant/control_web" || exit 1
  cp "$src"/conversation_assistant/*.py "$runtime/conversation_assistant/"
  cp "$src"/conversation_assistant/control_web/{index.html,app.js} "$runtime/conversation_assistant/control_web/"
  cp "$src"/headless/{*.go,go.mod,go.sum} "$runtime/headless/"
  bash scripts/python.sh scripts/whatsapp.py build
)
```

After the build succeeds, open Jobdeck. Restart only the previously running bridges, then their assistants. Verify account pauses before enabling a schedule. Older bridges reject these scheduled messages.

## Describe what someone values

1. Choose the account and direct conversation. Open **Reply settings → What this person values**. Personal guidance is hidden for group chats.
2. Select useful priorities. A choice such as **Listening first** asks the writer to hear the person out before offering solutions. Add up to 500 characters in each of the “feel heard” and “avoid” fields. Describe how to respond, without identifying details or secrets.
3. Choose **Follow the conversation**, **Keep it platonic**, **Mirror light flirting only when clearly mutual** or **Leave flirty and intimate requests to me**. A saved impression is never evidence of age, interest or consent. The last option also routes recognized flirting cues to the owner. Explicit intimate topics require review. The local keyword checks can miss indirect wording and other languages.
4. Select **Save settings**. The next generated reply or contextual draft uses that chat’s current preferences. Assistant identity mode stays non-flirty. **Ask assistant** uses the saved guidance by default when available. Turn off its switch to omit it for a particular draft. Standalone drafts cannot establish reciprocity from chat history.
5. To stop using the profile, choose **Clear preferences** in this section and save. This leaves tone, personal voice, limits, delays and style learning alone. Previous revisions remain in the local journal. The setting does not change global instructions, automatically enroll a contact or enable sending.

**Example**
Under what helps, write “If they’re upset, acknowledge the feeling and ask what would help. Keep it brief.” Under what to avoid, write “No sarcasm, unsolicited advice or pet names.” Saved notes are shared as style guidance with the configured writer, separate from personal facts. They are excluded from the local learner.

## Draft, edit and send in Conversations

Select the sending account and an enrolled chat. **Ask assistant** opens a native sheet for that conversation. Choose Natural, Warm, Professional, Brief or Playful. Your instructions can specify a language, a time or a question to include. The writer receives your description, tone and any enabled contact guidance with opaque bindings. It does not receive the displayed message preview, contact name or conversation archive from this feature. Leave private details out of prompts. Writing uses your existing cloud authorization and generation allowance.

- **Draft again** replaces the editor contents using your latest instructions. **Restore draft** undoes your manual edits. **Copy** places the wording on the system clipboard. Closing the sheet discards the unsent text.
- You can skip the writer and type directly. Sendable text is limited to 240 characters and two lines under the existing message policy. A paused or held chat, stale context, personal question requiring you, unverified sender or recent duplicate can block sending.
- **Review & send** checks the live conversation. Read the account, destination and exact text. **Back to edit** returns without sending. **Send now** submits once. A review expires after 90 seconds. A new message or changed chat requires reopening the editor.
- If an incoming message is pending, the normal reply rules apply. An empty history or a last outgoing message uses a separate owner-approved path. Neither option enables automatic replies. A missing acknowledgment is uncertain. Inspect WhatsApp before taking further action.

## Catch up on conversations

1. Choose **WhatsApp → Catch-up**, then select **First number** or **Second number**. The account switch clears the old view. By default you see the last 24 hours. **Today** starts at midnight in the account’s time zone. The 7 and 30 day options use rolling windows.
2. Search for a contact or group by label. **Assistant sent** shows chats with verified automated messages, including away replies. **Needs review** shows current owner handoffs and requests after the most recent outgoing message. **Commitments** finds possible agreements in outgoing text. Multiple matching names stay separate.
3. Read the short recap. Expand **Key messages and times** for the selected passages, or **Assistant sends** for up to 20 recent automated messages when several were sent. Use **Open chat** for full context. **Refresh** checks the local journal again.
4. From **Briefing**, try “Catch me up on WhatsApp today”, “What did my assistant say on WhatsApp?” or “Summarize WhatsApp with Test Group for the last 7 days”. Commands start with the last selected account. If **Speak answers** is enabled and quiet settings allow it, a voice request reads only totals.

**How to read the evidence**
An assistant attribution requires a verified send receipt. A response is linked to an incoming message only when the receipt names its target. Other outbound messages are labelled **Outgoing** because their author is unverified. A send record does not establish delivery, a read receipt or an agreement. Excerpts can be shortened. English keyword cues suggest topics, requests and commitments. They can miss things, especially in other languages. Check the full chat before acting.

**Coverage and privacy**
The recap covers locally captured conversations for enrolled contacts and groups. Missing history, transient visitors, media without text and messages with unknown times can leave gaps. Drafts, reactions, deleted entries and unverified send attempts are excluded from assistant totals. Reviewing a recap does not send messages or mark chats read. No recap is added to chat history or used to train a model. Switching away from Jobdeck or concealing the dashboard clears the visible result. Refresh to show it again.

## 1. Install without enabling replies

Use the same checkout and Python as the [Mac build](Setup.md). Install Go 1.26 or later with support for cgo, plus Xcode. The first build downloads the modules listed in the Go manifest. If you use Homebrew, `brew install go` installs the toolchain.

```sh
go version
bash scripts/python.sh scripts/whatsapp.py install
bash scripts/python.sh scripts/whatsapp.py init
```

**Install** copies only runtime source into `~/.local/share/mac-job-dashboard/integrations/`, creates a separate Python environment and builds two bridges and the Swift image analysis helper. **Init** prompts privately for the primary account number twice. Include a leading plus and country code, without punctuation or spaces. Do not put a number, token or pairing code in a terminal command.

The new account is paused. There are no selected chats, saved messages or scheduled recipients. Cloud writing, automatic replies, away mode, bridge sending and queue execution start off. The installer refuses an existing runtime. Do not point the public build at another installation’s private files.

## 2. Link and verify

1. Reopen Jobdeck. Choose **WhatsApp → Status → First number → Bridge**. Use the QR or relink control. On a fresh setup the relink flow establishes the first connection.
2. From **Linked Devices** in WhatsApp on the intended phone, scan the code. Keep it private. Choose **Verify linked account and contacts** in Jobdeck. Wait for the persistent bridge to reconnect. Check the account ending and verified state in Status.
3. If you need a second account, choose **Accounts**, add its different international number, open its Bridge and repeat the scan and verification. The second number has separate reply settings, quotas and away rules.
4. In **Conversations**, select a linked contact or eligible group, verify its identity and confirm enrollment. Syncing a contact book by itself does not enroll chats. Check each conversation’s pause state. Initial history is a baseline, so do not expect automatic answers to old messages.

**Start WhatsApp bridge** reconnects an existing linked device. **Start assistant** enables eligible replies. Start the bridge first if both are stopped. Reconnecting a previously active account can resume existing rules and schedules. Pause both before troubleshooting. Loopback ports 8769 and 8770 must be free for the corresponding bridges. Never expose them to the network.

## 3. Optional ChatGPT writer

The writer requires an authenticated ChatGPT desktop installation that supplies the compatible CLI at `/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex`. This is an external dependency. If it is missing, leave the writer off. Account pairing and the fixed-message scheduler are separate from cloud generation.

Run only the command for the account you want to authorize, before starting its assistant.

```sh
bash scripts/python.sh scripts/whatsapp.py writer --account 1
bash scripts/python.sh scripts/whatsapp.py writer --account 2
```

Review the prompt and enter the requested confirmation if you agree to cloud processing. Leave the model field empty for the CLI default or supply a supported model ID. **Authorization allows selected conversation context to be sent to the provider.** Relaunch the dashboard to refresh cached settings.

- **Conversations** provides captured history, contact and group controls, draft generation, editing, sending, owner review, tone and voice profiles, introduction settings, reactions, read receipts and optional check-ins. Captured history may be partial. Private exports can contain message text.
- **Automatic replies** require separate activation. Review the selected contacts, per-chat pauses and pending holds before using **Start assistant** or Resume. Eligible replies can send without another click. Reply generation attempts can consume quota even if a reply is withheld. The default limits are 120 attempts per account and 30 per chat daily. Send limits can apply separately.
- **Sassy** is the away assistant. Select the account, preview a public greeting and availability, choose the time window and audience, then enable deliberately. Account-wide mode can include unsaved direct senders and groups that explicitly address the assistant. Keep private information out of public replies. Saving a greeting alone does not activate it.
- **Insights & pause** summarizes day, week or month activity, send confirmations and observed interruptions. Use emergency pause to target workers, schedules or both. Check each result. Actions already in flight can finish.

## 4. Optional fixed-message scheduler

The queue uses **one verified recipient on the first account**. It is independent of the writer. The integration uses **America/Toronto** for schedule entry and default daily limits, even if your Mac uses another time zone. Check daylight saving transitions and review every displayed time.

1. Keep replies and the queue paused. If also enrolling the same person in Conversations, enroll them first with the exact label `Scheduled recipient` so the two bindings can be checked. Otherwise use a different number for the queue.
2. Run the commands below. The first asks for the destination twice and refuses the owner number or replacement of an existing binding. The second installs the per-user `local.jobdeck.dispatch` LaunchAgent with a 20-second interval. This is optional background automation.

```sh
bash scripts/python.sh scripts/whatsapp.py recipient
bash scripts/python.sh scripts/whatsapp.py dispatcher
```

3. Reopen **Schedules**. Confirm the sender and destination, then use **Verify bridge and re-enable · no send**. Verify that the queue still shows paused. Use **Dry-run queue** to inspect readiness.
4. Create a draft with an exact body and future time. Use Review to inspect the recipient, message and time. Enter its review code to arm only if you intend to send. Editing clears approval. Cancel an unwanted waiting message before it starts.
5. **Resume scheduler** permits armed messages to send. Leave it paused for a dry run. A sleeping Mac, missed window or disconnected bridge can prevent a send. Check the receipt before considering a new draft. A server acknowledgment alone cannot confirm delivery or reading. Never automatically repeat an uncertain send.

## Stopping and updating

Quitting Jobdeck leaves independent WhatsApp services running. Pause schedules, disable sending, stop the reply workers and check **Status**. To remove the optional dispatcher installed above, run

```sh
bash scripts/python.sh scripts/whatsapp.py remove-dispatcher
```

When retiring the integration, unlink each device on its phone. Use the Mac job inventory to inspect the matching user LaunchAgents. The primary worker uses `local.codex.whatsapp.conversations`, the second adds `.second` and each bridge adds `.headless`. Check the program paths against this runtime before disabling or archiving any of these jobs. Preserve account data privately until you have checked that nothing is active.

If installation stopped during compilation, correct the dependency and run `bash scripts/python.sh scripts/whatsapp.py build` to rebuild the installed source before initialization. It does not refresh that source from another checkout. There is no automated in-place account migration. For a fresh installation, retain a private backup, retire the old services first and pair again. Never merge private account directories into a checkout.
