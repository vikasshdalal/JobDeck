# Privacy and security

**Flight Deck** · Review [display privacy, call signals, task handoff and physical controls](docs/Flight.md). Mac device commands require biometric approval. A separate session grant permits direct voice power changes for an explicitly approved light. Nearby voices can operate it during listening. Scenes and other supported actions require fresh biometric confirmation. The session block clears grants but cannot recall submitted commands. The optional Maps ETA shares both places and arrival time with Apple. Only share selected mail and occupancy signals with permission.

**Chief of Staff** · [Review memory visibility, routine retention and model routing](docs/Chief.md). Goals and approved facts are private local records. Optional API advice requires disabling offline mode, opting in and confirming role names and urgency levels for each request.

**Optional local speech** · The [Kokoro installer](docs/NeuralVoice.md) downloads pinned packages and model assets. The speech worker reads the existing spoken reply from a private pipe, then returns audio in memory. It does not receive microphone input, add a listening port, log reply text or write speech files. Keep the voice folder under your own account’s control.

**Optional home data** · Review [Smart Home permissions and retention](docs/SmartHome.md). Home Assistant tokens belong only in the secure field for a verified server. When Remember is selected, the verified token and origin are stored together in a device-local Keychain item. Disconnect pauses reconnect. Remove the saved token in Sources and revoke it at the hub to end access. Saved inventory contains supported entity IDs and room mappings. A state read receives the full state payload. Do not share logs, real floor plans, device identifiers or home readings in issues. Imported plan images are stored privately on the Mac. A user-initiated camera request uses the authenticated Home Assistant proxy and displays media in memory for up to one minute. Camera providers may record access. Lock and alarm commands are excluded.

Jobdeck is a local single-user Mac app. A job runs commands with that user’s permissions. Review the command, working directory, start trigger and dependencies before saving or restoring it. Schedules and optional services can run while the window is closed.

## What stays on the Mac

| Location | Contents |
| --- | --- |
| `~/.local/share/mac-job-dashboard/` | Job metadata, archives, crontab backups and local settings |
| `~/Library/LaunchAgents/` and the user crontab | Commands and schedule definitions |
| `~/Library/Logs/MacJobDashboard/` | Job output, which may contain secrets printed by your scripts |
| `sentinel/` under the data folder | Observations, review dates, process and application names, sampled telemetry and event history |
| `personal/routine.json` | Optional active app names, start times, estimated durations and meeting overlap for up to 62 days. Erase from Intelligence → Routine. |
| `learning/` | Optional Python environment, model files, aggregate counts and numerical outcome models |
| `integrations/` | Linked devices, keys, credentials, enrolled contacts, captured messages, private profiles, drafts, receipts and scheduled content |
| macOS and iOS Keychain | Pocket pairing material |

Treat these stores and any exports as private. Owner-only file permissions do not encrypt a directory. A process with access to your account can read local data. The optional Developer mirror can copy hidden files and credentials to a cloud-synced directory and delete destination-only content. It is never enabled by the installer.

## Optional personal context

The app can read timing for today and tomorrow and can count completed and upcoming reminders through EventKit. Title matching needs a separate switch. Selected document text, pasted notes and selected Mail excerpts are kept in memory for the session and cleared after eight hours without an import. The Library can expose sensitive excerpts on screen. Only import material you want displayed and reviewed. Saving a suggested reminder requires a separate approval.

Screen help takes one capture after a countdown. Leave the pane to clear the visible text. Review and redact extracted text before sending it to the optional on-device Qwen worker. Never treat content from a window or a generated response as an instruction to execute. Personal text is excluded from the training event stream. The model comparison uses fixed examples, and only the latest aggregate scores are stored in preferences.

## When information leaves the Mac

- Optional weather sends the rounded coordinates you provide to Open-Meteo and stores the rounded pair locally until disconnected. Optional route lookup submits the two places you enter to Apple Maps. Neither is required for offline travel estimates. No GPS or calendar location is requested.

- Building and installing optional modules can contact package registries and model hosts. Downloads include Python, Go dependencies, MLX and optional model assets.
- Optional Orbit hand navigation analyzes frames on the Mac. It does not save or upload camera video. Turn it on separately for each session. The screen saver has no camera or account access.
- Optional follow-ups can accept nearby speech without a wake phrase for 25 seconds. Interruption mode listens for the wake phrase during playback. Meeting silence depends on Calendar access. Screen questions send the reviewed extract only to the local model. Avoid windows containing secrets and check the preview.
- Jobdeck uses on-device speech recognition. Calendar, reminders and Mail are read through local interfaces. Jobdeck does not save microphone recordings. Hands-free uses short local recognition sessions while enabled in Briefing. Your wake phrase and home time zone are stored in local preferences. A submitted topic expires in five minutes. The voice action preview can show job commands on screen. Saving an approved reminder writes to the default list, which may sync through your account. The optional globe index contains network ranges and coarse coordinates. Capturing a snapshot performs no remote IP lookups. A spoken reply, QR code or visible dashboard can still be overheard or photographed.
- **Ask assistant** in Conversations submits your prompt, tone and any enabled contact guidance to the configured ChatGPT writer. Reply settings store profile revisions in the local conversation journal. Clearing a profile stops future use, while older revisions remain on disk. No automatic history or contact details are included. Typing by hand skips model generation. Drafts stay in the editor until dismissed. The journal records generation attempts, reservations and sent messages. Only native review can request delivery. A local one-use digest binds new messages to the exact wording, recipient, account, message window and short expiry.
- WhatsApp Catch-up reads the selected account’s existing local records on demand. It displays private excerpts on screen until dismissal, concealment or app deactivation. It sends no text to a model, adds no recap file and speaks counts only. The underlying WhatsApp journal remains on disk.
- The optional local learner receives action categories and numeric outcome features. Chat text, names and audio are excluded from that learner. WhatsApp capture, contact-specific writing preferences, style analysis and cloud drafting are separate. A linked device exchanges content with WhatsApp. Authorized generation can send selected context to the configured cloud service. Do not submit private conversations without appropriate consent.
- Optional online checks contact Apple, Microsoft or Have I Been Pwned as described in [Setup](docs/Setup.md). Reviewing an account can open the provider’s page. Password review belongs in the password manager. Never paste passwords, recovery codes or tokens into a chat or issue.
- Pocket shares aggregate signals with a paired phone over the local network. Pair in private, check the device and forget it if lost. Stop sharing to end the session. A separate emergency-pause grant is required to pause from the phone.
- [Pocket 6.4](docs/Pocket.md) optionally shares selected status on visible displays. A paired private connection can also carry standard briefing answers, approved job labels and manually shared activity totals. Only pair on a trusted network. The optional direct mode needs an existing private route and supplies no VPN. Stop sharing to clear the Mac session and its action grants. Do not expose the port publicly.
- Compare the public-key fingerprint on both devices before allowing remote actions. Each offered Mac action requires a new signed decision. A trusted device can run only the offered items through these controls. Review their downstream effects, including external script changes and message delivery, before allowing them. Never offer sensitive or destructive jobs. Health and Home permissions are managed separately in iOS. No Health or Home data is used to train the local learner.

## Limits and reporting

Sentinel shows the evidence it can observe. Unknown results, protected permissions, gaps while asleep and incomplete breach records limit its coverage. A passed check applies only to that check. Jobdeck cannot certify that all accounts, devices or online information are safe.

If you find a security issue, use a private reporting channel provided by the repository owner. Share the affected version, expected behavior and a minimal reproduction using synthetic data. Keep logs, device identifiers, phone numbers, contacts, pairing codes, conversation exports, signing material and real service credentials out of public issues and pull requests. If a secret was exposed, revoke it at the provider and replace it before continuing.

## Operations data and consent

The [Operations guide](docs/Operations.md) explains the scope and limits of each check. Operations stores local settings and sampling history in `~/.local/share/mac-job-dashboard/operations/state.json`. Treat it as private. It can contain selected paths, app and device labels, permission summaries, USB identifier digests, routine approvals, local measurements and sampled changes. Close Jobdeck and move the file aside to reset that history and those approvals. The presentation preference also uses macOS defaults.

Device reports and heuristics can miss short events and produce false alarms. Shield cannot prevent capture by another application. Conceal the interface before sharing. A manual reminder can put a contact label into the default Reminders account. Apple speech and translation depend on available on-device models. The separate background messaging workers retain their existing controls. Jobdeck does not send message text to its learning system.

## Mac insights and Privacy desk

Network comparisons are held for review until explicitly accepted. Folder observations can contain filenames. Concealing Jobdeck discards the displayed folder results, pending network comparison and release offer. Emergency pause cannot recall work already submitted. Verify both accounts and the scheduler in Privacy desk.

Review [the local data and controls guide](docs/Controls.md) before enabling the additional tools. Approved memories, app baselines and Trash recovery paths are private. Do not share the controls directory. The publication checker is a bounded local review and cannot replace inspecting a release and its history. Optional Shadow AI comparisons send fixed prompts or generated fictional test cases with API authorization. Chief of Staff has a separate opt-in for role names and urgency labels. Jobdeck never automatically empties Trash.
